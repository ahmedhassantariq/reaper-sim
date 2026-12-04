"""Scatter vegetation and boulders over the map.

    python -P tools/world/scatter_vegetation.py data/terrain data/world

Run last (after build_heightmap.py): placement reads the final control map
(the same per-vertex ground materials the 3D terrain shows), the river,
roads and town. Writes:
  data/world/vegetation.bin   float32 LE records [type, x, y, z, yaw, scale]
                              (world metres, Godot axes: z = -north; y = ground)
  data/world/vegetation.json  type names and counts

Types and rules (densities are plausible estimates, not survey data):
  0 palm     date palms in the oasis: fields, fallow and banks. Jittered 9 m
             grid; probability falls from 0.8 near the water to 0.35 at the
             oasis edge, modulated by ~300 m noise so groves alternate with
             open plots. Height 9-16 m.
  1 acacia   umbrella acacias in dry wadi beds (sand), sparse. 4-7 m.
  2 bush     low scrub on plains and wadi edges. 0.6-1.4 m.
  3 boulder  rock fall on and below steep slopes, a few on the plain. 0.6-2.5 m.
Nothing is placed on roads (half width + 3 m), inside the town or village sites, or in
the river bed. Heights come from the 16 m heightmap with the same Catmull-Rom
kernel family the game's upsampling uses (sub-metre agreement; the game
sinks trunks a little so small differences never show as floating).
"""
import json
import math
import os
import sys
import zlib

import numpy as np

sys.path.insert(0, os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "dem"))
from build_heightmap import catmull_rom  # noqa: E402

TYPES = ["palm", "acacia", "bush", "boulder"]
RNG = np.random.default_rng(31)
PLAIN, ROCK, SAND, EARTH, SOIL, BANK, CROP = range(7)


def value_noise(x, y, cell, seed):
    """Smooth 2D value noise in [0, 1] at world positions (bilinear lattice)."""
    r = np.random.default_rng(seed)
    lat = r.uniform(0, 1, (512, 512))
    fx, fy = x / cell, y / cell
    x0, y0 = np.floor(fx).astype(int), np.floor(fy).astype(int)
    tx, ty = fx - x0, fy - y0
    tx, ty = tx * tx * (3 - 2 * tx), ty * ty * (3 - 2 * ty)
    g = lambda i, j: lat[i % 512, j % 512]
    return (g(x0, y0) * (1 - tx) + g(x0 + 1, y0) * tx) * (1 - ty) + (g(x0, y0 + 1) * (1 - tx) + g(x0 + 1, y0 + 1) * tx) * ty


def poly_dist(points, x, y, chunk=200000):
    """Distance from (x, y) arrays to a polyline (world east/north)."""
    p = np.asarray(points, float)[:, :2]
    a, b = p[:-1], p[1:]
    out = np.full(x.shape, np.inf)
    # Keep the (points x segments) temporaries near 20 M elements: the 49 km
    # map's roads have 3,000+ segments.
    chunk = max(1000, min(chunk, int(2e7 / max(len(a), 1))))
    for s in range(0, len(x), chunk):
        xs, ys = x[s:s + chunk, None], y[s:s + chunk, None]
        ab = b - a
        t = np.clip(((xs - a[:, 0]) * ab[:, 0] + (ys - a[:, 1]) * ab[:, 1]) / np.maximum((ab * ab).sum(1), 1e-9), 0, 1)
        d = np.hypot(xs - (a[:, 0] + t * ab[:, 0]), ys - (a[:, 1] + t * ab[:, 1]))
        out[s:s + chunk] = d.min(1)
    return out


def main():
    terrain_dir, world_dir = sys.argv[1], sys.argv[2]
    meta = json.load(open(os.path.join(terrain_dir, "terrain.json")))
    n = meta["samples"]
    h16 = np.fromfile(os.path.join(terrain_dir, "terrain.r16"), "<u2").reshape(n, n).astype(np.float64)
    h16 = h16 / 65535.0 * (meta["height_max_m"] - meta["height_min_m"]) + meta["height_min_m"]
    half = meta["size_m"] / 2
    step = meta["step_m"]
    off = meta.get("sample_offset_m", step / 2)
    vs = meta["vertex_spacing_m"]
    m = int(round(meta["size_m"] / vs))
    ctrl = np.frombuffer(zlib.decompress(open(os.path.join(terrain_dir, "control.bin.z"), "rb").read()), "<u4").reshape(m, m)
    base_id = (ctrl >> 27) & 31
    river = json.load(open(os.path.join(world_dir, "river.json")))
    roads = json.load(open(os.path.join(world_dir, "roads.json")))["roads"]
    site = json.load(open(os.path.join(world_dir, "town_site.json")))
    tc = np.array(site["centre_east_north"])
    vpath = os.path.join(world_dir, "villages.json")
    villages = json.load(open(vpath))["villages"] if os.path.exists(vpath) else []

    def material(e, nn):
        col = np.clip(np.round((e + half) / vs).astype(int), 0, m - 1)
        row = np.clip(np.round((half - nn) / vs).astype(int), 0, m - 1)
        return base_id[row, col]

    def ground(e, nn):
        return catmull_rom(h16, (half - nn - off) / step, (e + half - off) / step)

    def grid(spacing, jitter, lo, hi):
        g = np.arange(lo, hi, spacing)
        E, N = np.meshgrid(g, g)
        E = E.ravel() + RNG.uniform(-jitter, jitter, E.size)
        N = N.ravel() + RNG.uniform(-jitter, jitter, N.size)
        return E, N

    play = meta.get("play_area_m", 20000.0) / 2 + 1000.0   # the play area plus 1 km; the margin stays bare
    records = []

    # Exclusion: town site, roads, river bed.
    def keep_mask(E, N, road_margin=3.0):
        ok = np.hypot(E - tc[0], N - tc[1]) > site["radius_m"] + 10.0
        for v in villages:
            vc = v["centre_east_north"]
            ok &= np.hypot(E - vc[0], N - vc[1]) > v["radius_m"] + 10.0
        for r in roads:
            if r["class"] in ("paved", "gravel"):
                pts = np.array(r["points"], float)
                lo, hi = pts.min(0) - 60, pts.max(0) + 60
                sel = ok & (E > lo[0]) & (E < hi[0]) & (N > lo[1]) & (N < hi[1])
                idx = np.nonzero(sel)[0]
                if idx.size:
                    d = poly_dist(pts, E[idx], N[idx])
                    ok[idx[d < r["width_m"] * 0.5 + road_margin]] = False
        return ok

    # --- palms (oasis)
    rp = np.array(river["points"])[:, :2]
    lo, hi = rp.min(0) - 500, rp.max(0) + 500
    E, N = grid(9.0, 3.8, min(lo[0], lo[1]) - 0, max(hi[0], hi[1]))
    sel = (E > lo[0]) & (E < hi[0]) & (N > lo[1]) & (N < hi[1]) & (np.abs(E) < play) & (np.abs(N) < play)
    E, N = E[sel], N[sel]
    mat = material(E, N)
    sel = np.isin(mat, [EARTH, SOIL, CROP, BANK])
    E, N, mat = E[sel], N[sel], mat[sel]
    d_r = poly_dist(river["points"], E, N)
    near = np.clip(1.0 - (d_r - 40.0) / 380.0, 0.0, 1.0)
    p = (0.35 + 0.45 * near) * (0.35 + 0.9 * value_noise(E, N, 300.0, 1))
    p = np.where(d_r < 26.0, 0.0, p)                  # not in the bed itself
    # Only in the oasis strip: earth is also painted on village pads and road
    # verges, which on the 49 km map fall inside the river's bounding box.
    p = np.where(d_r > max(river["oasis_half_width_m"]) + 60.0, 0.0, p)
    p = np.where(mat == BANK, p * 1.1, p)
    sel = (RNG.uniform(0, 1, len(E)) < p) & keep_mask(E, N)
    E, N = E[sel], N[sel]
    s = RNG.uniform(0.75, 1.3, len(E))
    records.append(np.column_stack([np.zeros(len(E)), E, N, RNG.uniform(0, 2 * math.pi, len(E)), s]))

    # --- desert: acacias, bushes, boulders over the play area
    E, N = grid(14.0, 6.5, -play, play)
    mat = material(E, N)
    km = keep_mask(E, N, 2.0)
    u = RNG.uniform(0, 1, len(E))
    clump = value_noise(E, N, 180.0, 2)
    p_acacia = np.where(mat == SAND, 0.035, 0.0) * (0.3 + 1.4 * clump)
    p_bush = np.where(mat == SAND, 0.18, np.where(mat == PLAIN, 0.025, np.where(mat == BANK, 0.2, 0.0))) * (0.2 + 1.6 * clump)
    p_rock = np.where(mat == ROCK, 0.30, np.where(mat == PLAIN, 0.012, 0.0)) * (0.4 + 1.2 * value_noise(E, N, 120.0, 3))
    for t, lo_p, hi_p, smin, smax in ((1, 0.0, p_acacia, 0.8, 1.3), (2, p_acacia, p_acacia + p_bush, 0.6, 1.4),
                                      (3, p_acacia + p_bush, p_acacia + p_bush + p_rock, 0.6, 2.5)):
        sel = km & (u >= lo_p) & (u < hi_p)
        k = int(sel.sum())
        records.append(np.column_stack([np.full(k, t), E[sel], N[sel], RNG.uniform(0, 2 * math.pi, k), RNG.uniform(smin, smax, k)]))

    allr = np.vstack(records)
    y = ground(allr[:, 1], allr[:, 2])
    # Output in Godot axes: x = east, z = -north.
    out = np.column_stack([allr[:, 0], allr[:, 1], y, -allr[:, 2], allr[:, 3], allr[:, 4]]).astype("<f4")
    out.tofile(os.path.join(world_dir, "vegetation.bin"))
    counts = {TYPES[i]: int((allr[:, 0] == i).sum()) for i in range(len(TYPES))}
    json.dump({"comment": "float32 LE records [type, x, y, z, yaw, scale], Godot axes. Built by tools/world/scatter_vegetation.py.",
               "types": TYPES, "counts": counts, "stride": 6}, open(os.path.join(world_dir, "vegetation.json"), "w"), indent=1)
    print("vegetation:", counts, f"{out.nbytes / 1e6:.1f} MB")


if __name__ == "__main__":
    main()
