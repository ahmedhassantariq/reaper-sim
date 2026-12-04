"""Build the game heightmap from a Copernicus GLO-30 tile.

    python -P tools/dem/build_heightmap.py <tile.tif> <out_dir> [--lat 30.425 --lon -5.595]
                                           [--size 49152 --play 40000 --step 16]

Output (all in <out_dir>):
  terrain.r16    little-endian uint16, row-major, N x N. Row 0 = NORTH edge
                 (Godot -Z), column 0 = WEST edge (-X). Matches Terrain3D image
                 import, where pixel (x, y) -> world (x, z).
  terrain.json   size, step, min/max height (metres MSL) to decode the r16, plus
                 the source lat/lon so the map can be traced back.
  control.bin.z  Terrain3D control map at the vertex spacing (ground material per vertex).
  colormap.png   macro colour variation (a darkening ratio, see below).
  preview.png    hillshade for eyeballing.

Projection: local equirectangular about the map centre. Over 28 km the scale
error is ~0.01 %, far below the 30 m DEM resolution, so a real map projection
buys nothing here. Heights are kept as true MSL metres because the ISA
atmosphere (and therefore engine power, TAS) depends on altitude.

Edge: the outer --edge-blend metres are eased down (smoothstep) to a base
level (10th percentile height = the desert plain). The world puts a flat skirt
at that level beyond the map, so there is no cliff at the map edge. This is a
fictional map, so reshaping the margin is fine; the play area inside is
untouched as long as edge-blend <= (size - play) / 2.

Resampling: Catmull-Rom bicubic. Bilinear leaves faint creases along the
30 m source grid, which show up as a lattice in low-sun shading.
"""
import argparse
import json
import math
import os
import sys
import zlib

import numpy as np
from PIL import Image

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from glo30 import read_glo30  # noqa: E402


def metres_per_degree(lat_deg):
    """WGS84 metres per degree of latitude / longitude at a latitude."""
    p = math.radians(lat_deg)
    m_lat = 111132.92 - 559.82 * math.cos(2 * p) + 1.175 * math.cos(4 * p)
    m_lon = 111412.84 * math.cos(p) - 93.5 * math.cos(3 * p)
    return m_lat, m_lon


def catmull_rom(img, r, c):
    """Sample img at fractional (row, col) arrays with a Keys a=-0.5 kernel."""
    r0 = np.floor(r).astype(np.int64)
    c0 = np.floor(c).astype(np.int64)
    fr = r - r0
    fc = c - c0

    def w(t):
        # weights for taps at -1, 0, +1, +2
        t2, t3 = t * t, t * t * t
        return (
            -0.5 * t3 + t2 - 0.5 * t,
            1.5 * t3 - 2.5 * t2 + 1.0,
            -1.5 * t3 + 2.0 * t2 + 0.5 * t,
            0.5 * t3 - 0.5 * t2,
        )

    wr, wc = w(fr), w(fc)
    out = np.zeros(r.shape, np.float64)
    h, wd = img.shape
    for i in range(4):
        rr = np.clip(r0 + i - 1, 0, h - 1)
        for j in range(4):
            cc = np.clip(c0 + j - 1, 0, wd - 1)
            out += wr[i] * wc[j] * img[rr, cc]
    return out


def srgb_to_linear(c):
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)


def linear_to_srgb(c):
    return np.where(c <= 0.0031308, c * 12.92, 1.055 * np.power(c, 1 / 2.4) - 0.055)


def load_json(path):
    return json.load(open(path)) if os.path.exists(path) else None


def river_field(river, E, N, step, reach=520.0):
    """Nearest-centreline fields on the heightmap grid: signed distance d,
    along-river distance s, bed height, oasis half-width. Each segment only
    visits grid points within `reach` m of it (bounding box), so this is cheap."""
    pts = np.array(river["points"], np.float64)
    ohw = np.array(river["oasis_half_width_m"], np.float64)
    seg_len = np.hypot(*np.diff(pts[:, :2], axis=0).T)
    s_cum = np.concatenate([[0], np.cumsum(seg_len)])
    n = E.shape[0]
    x0, y0 = E[0, 0], N[0, 0]          # centre of sample (0, 0): west, north
    best = np.full(E.shape, np.inf)
    out = {k: np.zeros(E.shape, np.float32) for k in ("d", "s", "bed", "oasis_hw")}
    out["d"][:] = 1e5
    for i in range(len(pts) - 1):
        (ax, ay, ab), (bx, by, bb) = pts[i], pts[i + 1]
        c0 = int(max(0, (min(ax, bx) - reach - x0) / step))
        c1 = int(min(n, (max(ax, bx) + reach - x0) / step + 2))
        r0 = int(max(0, (y0 - max(ay, by) - reach) / step))
        r1 = int(min(n, (y0 - min(ay, by) + reach) / step + 2))
        if c0 >= c1 or r0 >= r1:
            continue
        e = E[r0:r1, c0:c1]
        nn = N[r0:r1, c0:c1]
        vx, vy = bx - ax, by - ay
        t = np.clip(((e - ax) * vx + (nn - ay) * vy) / (vx * vx + vy * vy), 0, 1)
        dist = np.hypot(e - (ax + t * vx), nn - (ay + t * vy))
        side = np.sign(vx * (nn - ay) - vy * (e - ax))   # + = left of the flow direction
        upd = dist < best[r0:r1, c0:c1]
        best[r0:r1, c0:c1] = np.where(upd, dist, best[r0:r1, c0:c1])
        for key, val in (("d", dist * np.where(side == 0, 1, side)), ("s", s_cum[i] + t * seg_len[i]),
                         ("bed", ab + t * (bb - ab)), ("oasis_hw", ohw[i] + t * (ohw[i + 1] - ohw[i]))):
            out[key][r0:r1, c0:c1] = np.where(upd, val, out[key][r0:r1, c0:c1])
    return out


def hash01(a, b, seed):
    """Deterministic per-cell random in [0, 1) from integer cell coordinates."""
    x = (a.astype(np.int64) * 73856093) ^ (b.astype(np.int64) * 19349663) ^ (seed * 83492791)
    x = (x ^ (x >> 13)) * 1274126177
    return ((x ^ (x >> 16)) & 0xFFFF).astype(np.float32) / 65536.0


def oasis_weights(rf, river, town, up, edge_noise, slope_v, wgt_v, m, size):
    """Material weights for the river corridor on the vertex grid:
    bed = sand, banks = damp mud (5), then irrigated plots: a patchwork of
    crops (6), bare tilled soil (4) and fallow packed earth (3), with dirt
    tracks (3) every ~300 m across the strip and along its outer edge.
    Plot size (~44 x 32 m) is an estimate for small-holder oasis gardens."""
    d = up(rf["d"])
    s = up(rf["s"])
    ohw = up(rf["oasis_hw"])
    da = np.abs(d)
    bed_hw, bank_hw = river["bed_half_width_m"], river["bank_half_width_m"]
    # Ragged outer edge (+-50 m); no fields on steep ground or in the edge margin.
    edge = ohw + 50.0 * edge_noise
    field_zone = (smoothstep(bank_hw - 5, bank_hw + 10, da) * smoothstep(edge + 25, edge - 25, da)
                  * smoothstep(0.10, 0.05, slope_v) * smoothstep(0.3, 0.6, wgt_v))
    # Plots in (along, across) space, staggered row to row like brickwork.
    row = np.floor(d / 32.0)
    col = np.floor((s + 17.0 * row) / 44.0)
    r = hash01(col, row, 1)
    crop = (r < 0.5).astype(np.float32)
    soil = ((r >= 0.5) & (r < 0.82)).astype(np.float32)
    fallow = (r >= 0.82).astype(np.float32)
    # Tracks: across the strip every ~300 m, and along the outer edge (~6 m wide).
    track = ((np.abs(((s + 150.0) % 300.0) - 150.0) < 3.0) | (np.abs(da - (edge - 15.0)) < 3.0)).astype(np.float32)
    track *= smoothstep(bank_hw, bank_hw + 20, da) * smoothstep(edge + 40, edge - 10, da) * smoothstep(0.3, 0.6, wgt_v)
    return {
        2: lambda: smoothstep(bed_hw + 4, bed_hw - 6, da) * (0.9 + 0.3 * np.clip(edge_noise, -0.5, 0.5)),
        5: lambda: smoothstep(bed_hw - 8, bed_hw + 2, da) * smoothstep(bank_hw + 10, bank_hw - 5, da) * 1.2,
        6: lambda: field_zone * crop * (1 - track) * 1.3,
        4: lambda: field_zone * soil * (1 - track) * 1.3,
        3: lambda: np.maximum(field_zone * fallow * (1 - track) * 1.3, track * 1.5),
    }


def smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0.0, 1.0)
    return t * t * (3.0 - 2.0 * t)


def blur(img, sigma):
    """Separable Gaussian blur (numpy only)."""
    r = int(3 * sigma + 0.5)
    k = np.exp(-0.5 * (np.arange(-r, r + 1) / sigma) ** 2)
    k /= k.sum()
    out = np.apply_along_axis(lambda v: np.convolve(np.pad(v, r, mode="edge"), k, "valid"), 0, img)
    return np.apply_along_axis(lambda v: np.convolve(np.pad(v, r, mode="edge"), k, "valid"), 1, out)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("tile")
    ap.add_argument("out_dir")
    ap.add_argument("--lat", type=float, default=30.425, help="map centre latitude")
    ap.add_argument("--lon", type=float, default=-5.595, help="map centre longitude")
    ap.add_argument("--size", type=float, default=49152.0, help="map edge length, metres (whole 2048 m Terrain3D regions each side of the origin)")
    ap.add_argument("--step", type=float, default=16.0, help="output sample spacing, metres")
    ap.add_argument("--vertex-spacing", type=float, default=4.0, help="Terrain3D vertex spacing for the control map, metres")
    ap.add_argument("--edge-blend", type=float, default=3000.0, help="margin eased to base level, metres")
    ap.add_argument("--world", default=None, help="dir with river.json / town_site.json (default: <out_dir>/../world)")
    ap.add_argument("--play", type=float, default=40000.0, help="play area edge length, metres (recorded in terrain.json)")
    a = ap.parse_args()
    world_dir = a.world or os.path.join(os.path.dirname(os.path.abspath(a.out_dir)), "world")
    river = load_json(os.path.join(world_dir, "river.json"))
    town = load_json(os.path.join(world_dir, "town_site.json"))
    roads = load_json(os.path.join(world_dir, "roads.json"))
    # Settlements with a levelled, earth-painted pad: the town plus the
    # villages of the 49 km map (tools/world/extend_world.py).
    vdoc = load_json(os.path.join(world_dir, "villages.json"))
    sites = ([town] if town else []) + (vdoc["villages"] if vdoc else [])

    dem, lon0, lat0, dlon, dlat = read_glo30(a.tile)
    m_lat, m_lon = metres_per_degree(a.lat)

    n = int(round(a.size / a.step))
    half = a.size * 0.5
    # Sample centres: column j at east = -half + (j + 0.5) * step, row i at north = half - (i + 0.5) * step.
    # Sample k sits at  edge + k * step + offset. The game upsamples this grid
    # to the vertex grid with Godot's Image.resize (and the control map with
    # PIL's resize), which both map PIXEL CENTRES: vertex j reads source
    # coordinate (j + 0.5) / f - 0.5 (f = step / vertex spacing). With the
    # usual half-cell offset that put every vertex 2 m east and 2 m south of
    # the height it showed. offset = (step - vertex_spacing) / 2 lands vertex j
    # exactly on edge + j * vertex_spacing.
    offset = 0.5 * (a.step - a.vertex_spacing)
    east = -half + np.arange(n) * a.step + offset
    north = half - np.arange(n) * a.step - offset
    E, N = np.meshgrid(east, north)
    lon = a.lon + E / m_lon
    lat = a.lat + N / m_lat
    # GLO-30 is PixelIsPoint: the tiepoint is the centre of pixel (0, 0).
    col = (lon - lon0) / dlon
    row = (lat - lat0) / dlat
    if col.min() < 1 or row.min() < 1 or col.max() > dem.shape[1] - 3 or row.max() > dem.shape[0] - 3:
        sys.exit("crop runs off the tile edge; pick another centre or merge tiles")

    h = catmull_rom(dem.astype(np.float64), row, col).astype(np.float32)
    base = float(np.percentile(h, 10))
    wgt = np.ones_like(h)
    if a.edge_blend > 0:
        edge_dist = half - np.maximum(np.abs(E), np.abs(N))  # metres to the nearest map edge
        t = np.clip(edge_dist / a.edge_blend, 0.0, 1.0)
        wgt = t * t * (3.0 - 2.0 * t)
        h = (base + (h - base) * wgt).astype(np.float32)

    # ---- Authored world features (data/world/, from tools/world/trace_river.py)
    # River: d = signed distance to the centreline (+ = left bank looking
    # downstream), s = distance from the source, bed = carved floor height.
    rf = river_field(river, E, N, a.step) if river else None
    if rf is not None:
        d_abs = np.abs(rf["d"])
        # Flat wadi floor inside bed_half_width, easing back to the land by
        # bank_half_width. Only ever cuts down. Faded out in the edge margin,
        # where the map is eased to the flat base level anyway.
        wc = smoothstep(river["bank_half_width_m"], river["bed_half_width_m"], d_abs) * wgt
        h = np.minimum(h, (h * (1 - wc) + rf["bed"] * wc)).astype(np.float32)
    wt = None
    for site in sites:
        te, tn = site["centre_east_north"]
        dt = np.hypot(E - te, N - tn)
        ws = smoothstep(site["radius_m"] + site["blend_m"], site["radius_m"], dt)
        # Level pad for the hand-built town / village; also removes the DSM's real-building bumps.
        h = (h * (1 - ws) + site["pad_height_m"] * ws).astype(np.float32)
        wt = ws if wt is None else np.maximum(wt, ws)
    hmin, hmax = float(h.min()), float(h.max())
    q = np.round((h - hmin) / (hmax - hmin) * 65535.0).astype("<u2")

    os.makedirs(a.out_dir, exist_ok=True)
    q.tofile(os.path.join(a.out_dir, "terrain.r16"))

    gy, gx = np.gradient(h, a.step)
    shade = np.clip(0.65 - (gx * 0.7 - gy * 0.7) * 0.9, 0.15, 1.0)
    e = (h - hmin) / (hmax - hmin)
    rgb = np.stack([shade * (0.75 + 0.25 * e), shade * (0.68 + 0.2 * e), shade * (0.55 + 0.15 * e)], -1)
    Image.fromarray((np.clip(rgb, 0, 1) * 255).astype(np.uint8)).save(os.path.join(a.out_dir, "preview.png"))

    # ---- Ground materials --------------------------------------------------
    # Material ids = texture slots in tools/textures/pack.py (and, later, the
    # M4 heat model's material classes).
    #   0 plain  varnished gravel      1 rock   slopes
    #   2 sand   concave wadi floors   3-5 earth/soil/bank: authored later
    # Weights are computed on the 16 m grid (the DEM is 30 m: finer slope or
    # concavity would be invented), blurred so thresholds don't stair-step,
    # broken up with noise so edges look like scattered gravel/sand rather
    # than smooth blobs, then upsampled to the vertex grid.
    slope = np.hypot(gx, gy)
    lap = (np.roll(h, 1, 0) + np.roll(h, -1, 0) + np.roll(h, 1, 1) + np.roll(h, -1, 1) - 4 * h) / (a.step ** 2)
    rng = np.random.default_rng(3)
    # tan(slope) 0.27..0.55 = 15..29 deg: talus/gravel gives way to bare rock.
    w_rock = smoothstep(0.27, 0.55, blur(slope, 1.0))
    w_sand = smoothstep(0.0, 0.0025, blur(lap, 2.0)) * smoothstep(0.20, 0.08, slope)
    w_rock *= wgt   # margin fades to plain: matches the Terrain3D background (slot 0)
    w_sand *= wgt

    m = int(round(a.size / a.vertex_spacing))
    up = lambda x: np.asarray(Image.fromarray(x.astype(np.float32), "F").resize((m, m), Image.BILINEAR))
    # Mid-frequency noise (~50-100 m) on the vertex grid to roughen edges.
    edge_noise = up(rng.standard_normal((n // 4, n // 4)).astype(np.float32))
    # Material id -> weight on the vertex grid, computed lazily one at a time.
    weights = {
        1: lambda: np.clip(up(w_rock) * 1.4 + 0.2 * edge_noise - 0.2, 0, None),
        2: lambda: np.clip(up(w_sand) * 1.1 + 0.15 * edge_noise - 0.1, 0, None),
    }
    if rf is not None:
        oasis = oasis_weights(rf, river, town, up, edge_noise, up(slope), up(wgt), m, a.size)
        for k, f in oasis.items():
            weights[k] = (lambda f0, f1: (lambda: np.maximum(f0(), f1())))(weights[k], f) if k in weights else f
    if roads:
        # Dusty verges either side of the highway and pistes: the ribbon mesh
        # is the road itself, this is the disturbed ground along it, which is
        # what makes a road readable from altitude.
        d_road = np.full(E.shape, 1e5, np.float32)
        hw_road = np.zeros(E.shape, np.float32)
        for r in roads["roads"]:
            if r["class"] not in ("paved", "gravel"):
                continue
            pts = [[x, y, 0.0] for x, y in r["points"]]
            f = river_field({"points": pts, "oasis_half_width_m": [0.0] * len(pts)}, E, N, a.step, reach=60.0)
            dr = np.abs(f["d"])
            upd = dr < d_road
            d_road = np.where(upd, dr, d_road)
            hw_road = np.where(upd, r["width_m"] * 0.5, hw_road)
        verge = smoothstep(hw_road + 9.0, hw_road + 2.0, d_road) * wgt
        vv = up(verge)
        prev_e = weights.get(3)
        weights[3] = (lambda f0, v: (lambda: np.maximum(f0(), v * 1.1)))(prev_e, vv) if prev_e else (lambda: vv * 1.1)
    if wt is not None:
        # Paint (not height): fray the edge by +-60 m of ~100 m noise and let
        # the earth fade 80 m before the levelled radius, so the town doesn't
        # sit on a perfect light disc.
        fray = np.asarray(Image.fromarray(rng.standard_normal((n // 6, n // 6)).astype(np.float32)).resize((n, n), Image.BICUBIC))
        wt_paint = np.zeros_like(E, dtype=np.float32)
        for site in sites:
            te2, tn2 = site["centre_east_north"]
            # Villages fray less and fade sooner (their pads are small).
            fr, fade = (60.0, 80.0) if site is town else (35.0, 50.0)
            dt2 = np.hypot(E - te2, N - tn2) + fr * fray
            wt_paint = np.maximum(wt_paint, smoothstep(site["radius_m"] + 20.0, site["radius_m"] - fade, dt2))
        tw = up(wt_paint)
        for k in (1, 2, 4, 5, 6):
            if k in weights:
                weights[k] = (lambda f0: (lambda: f0() * (1 - tw)))(weights[k])
        prev = weights.get(3)
        weights[3] = (lambda: np.maximum(prev(), tw * 1.2)) if prev else (lambda: tw * 1.2)
    # Streaming top-2 selection (base = strongest, overlay = runner-up). An
    # argsort over 7 stacked materials at 4 m would need ~3 GB.
    total = np.zeros((m, m), np.float32)
    b1 = np.zeros((m, m), np.float32)
    i1 = np.zeros((m, m), np.uint8)
    b2 = np.zeros((m, m), np.float32)
    i2 = np.zeros((m, m), np.uint8)

    def offer(wk, k):
        nonlocal b1, b2, i1, i2
        beat1 = wk > b1
        beat2 = ~beat1 & (wk > b2)
        b2 = np.where(beat1, b1, np.where(beat2, wk, b2))
        i2 = np.where(beat1, i1, np.where(beat2, k, i2)).astype(np.uint8)
        b1 = np.where(beat1, wk, b1)
        i1 = np.where(beat1, k, i1).astype(np.uint8)

    for k in sorted(weights):
        wk = weights[k]().astype(np.float32)
        total += wk
        offer(wk, k)
        del wk
    offer(np.clip(1.0 - total, 0, None), 0)   # plain: whatever the others leave
    base_id = i1.astype(np.uint32)
    over_id = i2.astype(np.uint32)
    blend = np.round(255.0 * b2 / np.maximum(b1 + b2, 1e-6)).astype(np.uint32)
    # Terrain3D control bits: base 27-31, overlay 22-26, blend 14-21 (angle,
    # scale, hole, nav, auto left 0). Ids <= 7 keep the float32 the map is
    # stored in away from NaN/Inf bit patterns.
    control = (base_id << 27) | (over_id << 22) | (blend << 14)
    raw = control.astype("<u4").tobytes()
    with open(os.path.join(a.out_dir, "control.bin.z"), "wb") as f:
        f.write(zlib.compress(raw, 9))
    share = [float((base_id == k).mean()) for k in range(7)]
    del b1, b2, i1, i2, total, edge_noise

    # ---- Macro colour map ----------------------------------------------------
    # Material tone now comes from the textures (pack.py). The colour map only
    # adds what tiled textures can't: km-scale variation (soil-colour blotches,
    # slightly darker uplands). Terrain3D multiplies by it, and its background
    # outside the map has none, so it is a darkening ratio <= 1 (linear light,
    # re-encoded sRGB) that fades to 1 over the edge margin.
    blot = rng.standard_normal((n // 32 + 2, n // 32 + 2))
    blot = np.array(Image.fromarray(blot.astype(np.float32)).resize((n, n), Image.BICUBIC))  # ~500 m blotches
    w_up = np.clip((h - base - 150.0) / 300.0, 0, 1)
    # Darken-only, mean ~0.95: the margin fades to exactly 1 (the background
    # has no colour map), so a lower interior mean shows as a lighter frame
    # around the map. Finer 10-100 m variation comes from Terrain3D's macro
    # variation noise, which the background shares.
    ratio = 1.0 - 0.06 * np.clip(blot + 0.6, 0.0, 2.5) - 0.06 * w_up
    if rf is not None:
        # Irrigated land reads darker (moist soil, crop canopy) from altitude.
        ratio -= 0.10 * smoothstep(rf["oasis_hw"] + 60.0, rf["oasis_hw"] - 60.0, np.abs(rf["d"])) * wgt
    ratio = 1.0 + (ratio - 1.0) * wgt
    warm = np.stack([ratio, ratio * 0.99, ratio * 0.97], -1)   # darker patches lean slightly warm
    cm = linear_to_srgb(np.clip(warm, 0, 1))
    Image.fromarray((cm * 255 + 0.5).astype(np.uint8)).save(os.path.join(a.out_dir, "colormap.png"))

    meta = {
        "source": os.path.basename(a.tile),
        "dem": "Copernicus GLO-30 DSM (surface model: includes canopy/buildings)",
        "centre_lat": a.lat,
        "centre_lon": a.lon,
        "size_m": a.size,
        "step_m": a.step,
        "samples": n,
        "height_min_m": hmin,
        "height_max_m": hmax,
        "base_height_m": base,
        "edge_blend_m": a.edge_blend,
        "play_area_m": a.play,
        "vertex_spacing_m": a.vertex_spacing,
        "control": "control.bin.z: zlib(uint32 LE, M x M, M = size / vertex_spacing), Terrain3D control-map bits",
        "material_share": dict(zip(["plain", "rock", "sand", "earth", "soil", "bank", "crop"], [round(v, 4) for v in share])),
        "sample_offset_m": offset,
        "layout": "uint16 LE, row 0 = north edge, col 0 = west edge, sample k at k*step + sample_offset_m from the edge",
    }
    with open(os.path.join(a.out_dir, "terrain.json"), "w") as f:
        json.dump(meta, f, indent=2)
    print(f"{n}x{n} samples @ {a.step} m, heights {hmin:.1f}..{hmax:.1f} m MSL, "
          f"quantum {(hmax - hmin) / 65535 * 100:.2f} cm")


if __name__ == "__main__":
    main()
