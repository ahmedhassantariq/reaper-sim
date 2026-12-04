"""Route the inter-town road network over the terrain.

    python -P tools/world/build_roads.py data/terrain data/world

Writes data/world/roads.json. Run after trace_river.py (it needs river.json
and town_site.json) and before build_town.py (which adds the town streets to
the same file) and before the final build_heightmap.py (which paints road
verges into the control map).

Roads are least-cost paths (Dijkstra on a 64 m grid) from the town centre:
  R1 south   paved highway to the south map edge
  R1 east    the same highway onward through the pass to the east map edge
  T1 west    gravel piste into the western desert
Cost per cell (dimensionless, ~1 = flat open desert):
  grade      1 + 400 g^2         5 % -> 2, 10 % -> 5; > 25 % is effectively blocked
  river bed  +40                 cross it once, not along it (a ford/causeway)
  fields     +2                  roads skirt the irrigated plots...
  oasis edge x0.6                ...and like to run along their desert edge,
                                  as the real valley roads do
These are judgement values for believable routing, not engineering rules.

Output format (world metres, east / north; height is looked up at runtime):
  {"roads": [{"id", "class": "paved"|"gravel"|"street"|"alley", "width_m",
              "points": [[east, north], ...]}, ...]}
Roads that meet share an exact end point (the town centre), so M6 can build
a graph by matching end points.
"""
import heapq
import json
import math
import os
import sys

import numpy as np

STEP = 64.0
WIDTH = {"paved": 7.0, "gravel": 5.0}


def load_heights(terrain_dir):
    meta = json.load(open(os.path.join(terrain_dir, "terrain.json")))
    n = meta["samples"]
    h = np.fromfile(os.path.join(terrain_dir, "terrain.r16"), "<u2").reshape(n, n).astype(np.float32)
    return h / 65535.0 * (meta["height_max_m"] - meta["height_min_m"]) + meta["height_min_m"], meta


def river_distance(river, E, N):
    pts = np.array(river["points"])[:, :2]
    ohw = np.array(river["oasis_half_width_m"])
    d = np.full(E.shape, 1e9)
    w = np.zeros(E.shape)
    for i in range(0, len(pts) - 1):
        a, b = pts[i], pts[i + 1]
        ab = b - a
        t = np.clip(((E - a[0]) * ab[0] + (N - a[1]) * ab[1]) / max(ab @ ab, 1e-9), 0, 1)
        dist = np.hypot(E - (a[0] + t * ab[0]), N - (a[1] + t * ab[1]))
        upd = dist < d
        d = np.where(upd, dist, d)
        w = np.where(upd, ohw[i], w)
    return d, w


def simplify(p, tol):
    """Douglas-Peucker: drops the 64 m grid's stair steps so smoothing makes
    long straights and gentle curves instead of wobbly jogs."""
    if len(p) < 3:
        return p
    a, b = p[0], p[-1]
    ab = b - a
    L = np.hypot(*ab)
    if L < 1e-9:
        d = np.hypot(*(p - a).T)
    else:
        d = np.abs(ab[0] * (p[:, 1] - a[1]) - ab[1] * (p[:, 0] - a[0])) / L
    i = int(np.argmax(d))
    if d[i] <= tol:
        return np.array([a, b])
    return np.vstack([simplify(p[: i + 1], tol)[:-1], simplify(p[i:], tol)])


def chaikin(p, it=4):
    for _ in range(it):
        q = 0.75 * p[:-1] + 0.25 * p[1:]
        r = 0.25 * p[:-1] + 0.75 * p[1:]
        p = np.vstack([p[:1], np.column_stack([q, r]).reshape(-1, 2), p[-1:]])
    return p


def resample(p, spacing):
    seg = np.hypot(*np.diff(p, axis=0).T)
    s = np.concatenate([[0], np.cumsum(seg)])
    t = np.arange(0, s[-1], spacing)
    t = np.append(t, s[-1])
    return np.column_stack([np.interp(t, s, p[:, 0]), np.interp(t, s, p[:, 1])])


def main():
    terrain_dir, world_dir = sys.argv[1], sys.argv[2]
    h, meta = load_heights(terrain_dir)
    river = json.load(open(os.path.join(world_dir, "river.json")))
    town = json.load(open(os.path.join(world_dir, "town_site.json")))
    half = meta["size_m"] / 2
    off = meta.get("sample_offset_m", meta["step_m"] / 2)
    f = int(STEP / meta["step_m"])
    n = h.shape[0] // f
    z = h[: n * f, : n * f].reshape(n, f, n, f).mean((1, 3))
    # Cell centres in world metres.
    e = -half + off + (np.arange(n) * f + (f - 1) / 2) * meta["step_m"]
    nn = half - off - (np.arange(n) * f + (f - 1) / 2) * meta["step_m"]
    E, N = np.meshgrid(e, nn)

    gy, gx = np.gradient(z, STEP)
    grade = np.hypot(gx, gy)
    cost = 1.0 + 400.0 * grade ** 2
    cost[grade > 0.25] += 1000.0
    d_riv, ohw = river_distance(river, E, N)
    cost += np.where(d_riv < 60.0, 40.0, 0.0)
    cost += np.where((d_riv >= 60.0) & (d_riv < ohw), 2.0, 0.0)
    cost *= np.where((d_riv >= ohw) & (d_riv < ohw + 250.0), 0.6, 1.0)
    te, tn = town["centre_east_north"]
    cost *= np.where(np.hypot(E - te, N - tn) < town["radius_m"], 0.5, 1.0)

    # Dijkstra from the town centre cell (8-neighbour, cost x step length).
    r0 = int(np.argmin(np.abs(nn - tn)))
    c0 = int(np.argmin(np.abs(e - te)))
    dist = np.full((n, n), np.inf)
    prev = np.full((n, n), -1, np.int64)
    dist[r0, c0] = 0.0
    pq = [(0.0, r0, c0)]
    nb = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)]
    while pq:
        dv, a, b = heapq.heappop(pq)
        if dv > dist[a, b]:
            continue
        for da, db in nb:
            x, y = a + da, b + db
            if 0 <= x < n and 0 <= y < n:
                nd = dv + 0.5 * (cost[a, b] + cost[x, y]) * math.hypot(da, db)
                if nd < dist[x, y]:
                    dist[x, y] = nd
                    prev[x, y] = a * n + b
                    heapq.heappush(pq, (nd, x, y))

    def path_to(cell):
        out = [cell]
        while out[-1] != (r0, c0):
            out.append(divmod(int(prev[out[-1]]), n))
        out.reverse()
        return np.array([[e[c], nn[r]] for r, c in out])

    def best_on(edge_cells):
        return min(edge_cells, key=lambda rc: dist[rc])

    targets = {
        ("R1S", "paved"): best_on([(n - 1, c) for c in range(n)]),        # south edge
        ("R1E", "paved"): best_on([(r, n - 1) for r in range(n)]),        # east edge
        ("T1W", "gravel"): best_on([(r, 0) for r in range(n)]),           # west edge
    }
    roads = []
    for (rid, cls), cell in targets.items():
        p = path_to(cell)
        p[0] = [te, tn]                                       # exact shared junction
        last = p[-1]                                           # run out to the map edge
        if cell[0] == n - 1:
            last = [last[0], -half]
        elif cell[1] == n - 1:
            last = [half, last[1]]
        elif cell[1] == 0:
            last = [-half, last[1]]
        p = np.vstack([p, [last]])
        p = resample(chaikin(simplify(p, 40.0)), 8.0)
        p[0] = [te, tn]
        roads.append({"id": rid, "class": cls, "width_m": WIDTH[cls],
                      "points": [[round(float(x), 1), round(float(y), 1)] for x, y in p]})

        # Report length, play-area share and the steepest 200 m of grade.
        hh = np.array([h[int(np.clip((half - y - off) / meta["step_m"], 0, h.shape[0] - 1)),
                         int(np.clip((x + half - off) / meta["step_m"], 0, h.shape[0] - 1))] for x, y in p])
        seg = np.hypot(*np.diff(p, axis=0).T)
        L = seg.sum()
        k = 25   # 25 x 8 m = 200 m window
        g = np.abs(hh[k:] - hh[:-k]) / (k * 8.0) if len(hh) > k else np.array([0.0])
        inplay = (np.abs(p[:, 0]) < 10000) & (np.abs(p[:, 1]) < 10000)
        print(f"{rid:4s} {cls:6s} {L / 1000:5.1f} km ({inplay.sum() * 8 / 1000:4.1f} km in play area), "
              f"max grade over 200 m {g.max() * 100:4.1f} %, {hh[0]:.0f} -> {hh[-1]:.0f} m")

    json.dump({"comment": "Road network, world metres [east, north]. Built by tools/world/build_roads.py; "
                          "build_town.py appends town streets.", "roads": roads},
              open(os.path.join(world_dir, "roads.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
