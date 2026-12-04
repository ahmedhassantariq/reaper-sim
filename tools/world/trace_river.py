"""Trace the oasis river and pick the town site from the game heightmap.

    python -P tools/world/trace_river.py data/terrain data/world

Pipeline order: build_heightmap.py (with no data/world yet, or --world pointing
at an empty dir) -> trace_river.py -> build_heightmap.py again. The tracer
must see the UNCARVED terrain: on an already-carved terrain.r16 its routing,
bed profile and town choice drift slightly (the bed is already there).

Why this course (see CLAUDE.md, M2): the corridor between the two massifs
rises to a ~950 m saddle and every map edge is eased to 735 m, so no river can
cross the map downhill. Water leaving the gap westward flows SW along the
escarpment foot, then S across the plain to the south edge: that natural
drainage line (pit-filled D8 flow routing on a 32 m grid) is the river. In the
fiction it is spring-fed where the pass opens, like many small Saharan-margin
oases.

Outputs (world metres, east = +x, north = -z in Godot):
  river.json      centreline [[east, north, bed_m], ...] every ~20 m, source
                  first; bed heights strictly non-increasing (2.5 m below the
                  running-minimum bank height), plus widths for bed/bank/oasis.
  town_site.json  centre, radius, pad height: flattest bank land near the
                  river's first 2.5 km, on the side away from the channel.
"""
import heapq
import json
import math
import os
import sys

import numpy as np

STEP = 32.0                 # routing grid (m): 2x the 16 m heightmap, plenty for a 30 m DEM
SOURCE_EN = (-500.0, -500.0)  # near the gap mouth; snapped to the strongest channel
BED_DEPTH = 2.5             # m below the lowest bank seen so far
MEANDER_WAVELENGTH = 700.0  # m; ~10-15 channel widths for a ~50 m wadi bed
MEANDER_AMPLITUDE = 60.0    # m, on flat ground; damped where the valley is steep
SAMPLE = 20.0               # output vertex spacing along the centreline (m)


def load_heights(terrain_dir):
    meta = json.load(open(os.path.join(terrain_dir, "terrain.json")))
    n = meta["samples"]
    h = np.fromfile(os.path.join(terrain_dir, "terrain.r16"), "<u2").reshape(n, n).astype(np.float32)
    h = h / 65535.0 * (meta["height_max_m"] - meta["height_min_m"]) + meta["height_min_m"]
    return h, meta


def flow_routing(z):
    """Priority-flood (Barnes et al. 2014) + D8. Returns receiver index per cell
    (-1 = drains off the map) and catchment area in cells."""
    m = z.shape[0]
    filled = z.copy()
    closed = np.zeros(z.shape, bool)
    pq = []
    for i in range(m):
        for a, b in ((i, 0), (i, m - 1), (0, i), (m - 1, i)):
            if not closed[a, b]:
                closed[a, b] = True
                heapq.heappush(pq, (float(filled[a, b]), a, b))
    nb = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)]
    order = []
    while pq:
        v, a, b = heapq.heappop(pq)
        order.append(a * m + b)
        for da, db in nb:
            x, y = a + da, b + db
            if 0 <= x < m and 0 <= y < m and not closed[x, y]:
                closed[x, y] = True
                filled[x, y] = max(filled[x, y], v + 1e-3)   # epsilon: flats still drain
                heapq.heappush(pq, (float(filled[x, y]), x, y))
    I, J = np.indices(z.shape)
    pad = np.pad(filled, 1, constant_values=-1e9)
    best = np.full(z.shape, -np.inf)
    rec = np.full(z.shape, -1, np.int64)
    for da, db in nb:
        drop = (filled - pad[1 + da:1 + da + m, 1 + db:1 + db + m]) / math.hypot(da, db)
        upd = drop > best
        best[upd] = drop[upd]
        inside = (I + da >= 0) & (I + da < m) & (J + db >= 0) & (J + db < m)
        rec[upd] = np.where(inside, (I + da) * m + (J + db), -1)[upd]
    rec = rec.ravel()
    acc = np.ones(m * m)
    for k in reversed(order):        # high to low
        t = rec[k]
        if t >= 0:
            acc[t] += acc[k]
    return rec, acc.reshape(m, m)


def resample(pts, spacing):
    seg = np.hypot(*np.diff(pts, axis=0).T)
    s = np.concatenate([[0], np.cumsum(seg)])
    t = np.arange(0, s[-1], spacing)
    return np.column_stack([np.interp(t, s, pts[:, 0]), np.interp(t, s, pts[:, 1])]), t


def smooth(pts, passes):
    p = pts.copy()
    for _ in range(passes):
        p[1:-1] = 0.25 * p[:-2] + 0.5 * p[1:-1] + 0.25 * p[2:]
    return p


def main():
    terrain_dir, out_dir = sys.argv[1], sys.argv[2]
    h, meta = load_heights(terrain_dir)
    half = meta["size_m"] / 2
    n = h.shape[0]
    f = int(STEP / meta["step_m"])
    z = h.reshape(n // f, f, n // f, f).mean((1, 3))
    m = z.shape[0]
    to_en = lambda r, c: (-half + (c + 0.5) * STEP, half - (r + 0.5) * STEP)

    def height_at(e, nn):  # bilinear on the 16 m heightmap
        off = meta.get("sample_offset_m", meta["step_m"] * 0.5)   # sample k at edge + k*step + off
        x = (e + half - off) / meta["step_m"]
        y = (half - nn - off) / meta["step_m"]
        x0, y0 = int(np.clip(math.floor(x), 0, n - 2)), int(np.clip(math.floor(y), 0, n - 2))
        tx, ty = x - x0, y - y0
        return float((h[y0, x0] * (1 - tx) + h[y0, x0 + 1] * tx) * (1 - ty) + (h[y0 + 1, x0] * (1 - tx) + h[y0 + 1, x0 + 1] * tx) * ty)

    rec, acc = flow_routing(z)
    r0, c0 = int((half - SOURCE_EN[1]) / STEP), int((SOURCE_EN[0] + half) / STEP)
    w = 12
    sub = acc[r0 - w:r0 + w, c0 - w:c0 + w]
    dr, dc = np.unravel_index(np.argmax(sub), sub.shape)
    k = (r0 - w + dr) * m + (c0 - w + dc)
    cells = []
    while k >= 0:
        cells.append(to_en(*divmod(int(k), m)))
        k = rec[k]
    # Run the last cell out to the map edge it drains across.
    e_last, n_last = cells[-1]
    if abs(n_last) > abs(e_last):
        cells.append((e_last, math.copysign(half, n_last)))
    else:
        cells.append((math.copysign(half, e_last), n_last))
    pts = np.array(cells)

    # D8 lines are stair-stepped and dead straight on flat plains: smooth, then
    # add meanders. Amplitude is damped where the valley is steep or narrow
    # (a confined channel can't wander) and faded in/out at both ends.
    pts, s = resample(smooth(resample(pts, 10.0)[0], 60), SAMPLE)
    tang = np.gradient(pts, axis=0)
    tang /= np.linalg.norm(tang, axis=1, keepdims=True)
    normal = np.column_stack([-tang[:, 1], tang[:, 0]])
    ground = np.array([height_at(e, nn) for e, nn in pts])
    slope = np.abs(np.gradient(ground, SAMPLE))
    damp = 1.0 / (1.0 + (slope / 0.01) ** 2)            # 1 % valley slope halves the amplitude
    fade = np.clip(s / 1500.0, 0, 1) * np.clip((s[-1] - s) / 1500.0, 0, 1)
    rng = np.random.default_rng(7)
    phase = np.cumsum(rng.normal(1.0, 0.25, len(s))) * (2 * math.pi * SAMPLE / MEANDER_WAVELENGTH)
    offset = MEANDER_AMPLITUDE * damp * fade * np.sin(phase)
    pts = smooth(pts + normal * offset[:, None], 8)
    pts, s = resample(pts, SAMPLE)
    pts = np.clip(pts, -half, half)

    bank = np.array([height_at(e, nn) for e, nn in pts])
    bed = np.minimum.accumulate(bank) - BED_DEPTH
    carve = bank - bed

    # Oasis width: wide at the springs, narrowing downstream (water is used up).
    oasis_half_width = np.interp(s, [0, 3000, s[-1]], [420.0, 330.0, 200.0])

    os.makedirs(out_dir, exist_ok=True)
    river = {
        "comment": "Oasis river centreline, source first. [east, north, bed height m MSL]. Built by tools/world/trace_river.py.",
        "points": [[round(float(e), 1), round(float(nn), 1), round(float(b), 2)] for (e, nn), b in zip(pts, bed)],
        "bed_half_width_m": 22.0,      # flat wadi-bed floor carved into the terrain
        "bank_half_width_m": 55.0,     # carve blends back to the land over 22..55 m
        "water_half_width_m": 3.5,     # low-flow stream ribbon inside the bed
        "oasis_half_width_m": [round(float(v), 1) for v in oasis_half_width],
    }
    json.dump(river, open(os.path.join(out_dir, "river.json"), "w"), indent=1)

    # Town site: near the springs (within 1.2 km of the river's first 2.5 km)
    # but 500-900 m from EVERY part of the river, so the levelled pad (radius
    # 350 m + 150 m blend) can't bury the bed where the river bends back past
    # it. Flattest ground wins (std of height over a 300 m disc).
    head = pts[s < 2500]
    best = None
    for e in np.arange(-6000, 4000, 100.0):
        for nn in np.arange(-6000, 4000, 100.0):
            d_all = np.min(np.hypot(pts[:, 0] - e, pts[:, 1] - nn))
            d_head = np.min(np.hypot(head[:, 0] - e, head[:, 1] - nn))
            if not (500 <= d_all <= 900 and d_head <= 1200):
                continue
            ring = [height_at(e + r * math.cos(a), nn + r * math.sin(a)) for r in (0, 150, 300) for a in np.linspace(0, 2 * math.pi, 9)[:-1]]
            score = float(np.std(ring))
            if best is None or score < best[0]:
                best = (score, e, nn, float(np.mean(ring)))
    town = {
        "comment": "Reserved site for the hand-built town (M2 step 3). The build flattens it and paints packed earth.",
        "centre_east_north": [best[1], best[2]],
        "radius_m": 350.0,
        "blend_m": 150.0,
        "pad_height_m": round(best[3], 2),
        "height_std_before_m": round(best[0], 2),
    }
    json.dump(town, open(os.path.join(out_dir, "town_site.json"), "w"), indent=1)

    inplay = (np.abs(pts[:, 0]) < 10000) & (np.abs(pts[:, 1]) < 10000)
    print(f"river: {s[-1]/1000:.1f} km ({inplay.sum() * SAMPLE / 1000:.1f} km in play area), "
          f"{bed[0]:.0f} -> {bed[-1]:.0f} m bed, carve median {np.median(carve):.1f} / max {carve.max():.1f} m, "
          f"source catchment {acc[r0 - w + dr, c0 - w + dc] * STEP * STEP / 1e6:.1f} km2")
    print(f"town site: east {best[1]:.0f} m, north {best[2]:.0f} m, pad {best[3]:.0f} m MSL, height std over 300 m {best[0]:.1f} m")


if __name__ == "__main__":
    main()
