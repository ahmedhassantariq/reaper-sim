"""Road graph for traffic and pedestrians (ground life, M6 / missions step 1).

    python -P tools/world/build_road_graph.py data/world

roads.json holds polylines that cross without sharing vertices (the town's
ring streets and lanes cross the highway; village lanes cross their through
road). This finds every crossing and T-junction, splits the polylines there
and writes data/world/road_graph.json:

  nodes  [{"id", "p": [east, north], "kind": "junction" | "end" | "exit"}]
         exit = a road leaving the map (through traffic enters/leaves here)
  edges  [{"id", "a", "b", "road", "class", "width_m", "veh": bool,
           "length_m", "points": [[east, north], ...]}]  (a -> b along points)

Vehicles use edges with veh = true (paved, gravel, streets >= 4.5 m wide);
alleys (3-4 m) are for people only. Run after build_roads / build_town /
build_villages (any change to roads.json).
"""
import json
import math
import os
import sys
from collections import defaultdict

import numpy as np

SNAP_M = 3.0          # nodes closer than this merge
T_JOIN_M = 7.0        # a road end this close to another road joins it (T-junction)
CELL = 40.0
VEH_MIN_WIDTH = 4.5


def seg_intersect(p, p2, q, q2):
    r = p2 - p
    s = q2 - q
    den = r[0] * s[1] - r[1] * s[0]
    if abs(den) < 1e-9:
        return None
    qp = q - p
    t = (qp[0] * s[1] - qp[1] * s[0]) / den
    u = (qp[0] * r[1] - qp[1] * r[0]) / den
    if 0.0 <= t <= 1.0 and 0.0 <= u <= 1.0:
        return t, u
    return None


def project(pt, a, b):
    ab = b - a
    L2 = float(ab @ ab)
    t = 0.0 if L2 < 1e-12 else float(np.clip((pt - a) @ ab / L2, 0.0, 1.0))
    return t, float(np.hypot(*(a + ab * t - pt)))


def main():
    world = sys.argv[1]
    roads = json.load(open(os.path.join(world, "roads.json")))["roads"]
    half = None
    tj = os.path.join(os.path.dirname(os.path.abspath(world)), "terrain", "terrain.json")
    if os.path.exists(tj):
        half = json.load(open(tj))["size_m"] / 2.0
    lines = [np.array(r["points"], float) for r in roads]

    # Spatial hash of segments.
    grid = defaultdict(list)
    for li, pts in enumerate(lines):
        for si in range(len(pts) - 1):
            a, b = pts[si], pts[si + 1]
            lo = np.floor(np.minimum(a, b) / CELL).astype(int)
            hi = np.floor(np.maximum(a, b) / CELL).astype(int)
            for cx in range(lo[0], hi[0] + 1):
                for cy in range(lo[1], hi[1] + 1):
                    grid[(cx, cy)].append((li, si))

    # Split points per line: (segment index, t). Every line keeps its ends.
    splits = defaultdict(set)
    for li, pts in enumerate(lines):
        splits[li].add((0, 0.0))
        splits[li].add((len(pts) - 2, 1.0))
    seen = set()
    for cell, segs in grid.items():
        for i in range(len(segs)):
            for j in range(i + 1, len(segs)):
                (la, sa), (lb, sb) = segs[i], segs[j]
                if la == lb:
                    continue
                key = (la, sa, lb, sb)
                if key in seen:
                    continue
                seen.add(key)
                hit = seg_intersect(lines[la][sa], lines[la][sa + 1], lines[lb][sb], lines[lb][sb + 1])
                if hit:
                    splits[la].add((sa, hit[0]))
                    splits[lb].add((sb, hit[1]))
    # T-junctions: a road end close to another road (not crossing it).
    for li, pts in enumerate(lines):
        for end in (pts[0], pts[-1]):
            c = tuple(np.floor(end / CELL).astype(int))
            best = None
            for dx in (-1, 0, 1):
                for dy in (-1, 0, 1):
                    for (lb, sb) in grid.get((c[0] + dx, c[1] + dy), []):
                        if lb == li:
                            continue
                        t, d = project(end, lines[lb][sb], lines[lb][sb + 1])
                        if d < T_JOIN_M and (best is None or d < best[0]):
                            best = (d, lb, sb, t)
            if best:
                splits[best[1]].add((best[2], best[3]))

    # Nodes: all split positions, merged within SNAP_M.
    node_pts = []
    node_of = {}
    ngrid = defaultdict(list)

    def node_at(p):
        c = tuple(np.floor(p / SNAP_M).astype(int))
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                for ni in ngrid.get((c[0] + dx, c[1] + dy), []):
                    if np.hypot(*(node_pts[ni] - p)) < SNAP_M:
                        return ni
        node_pts.append(p.copy())
        ngrid[c].append(len(node_pts) - 1)
        return len(node_pts) - 1

    edges = []
    for li, pts in enumerate(lines):
        r = roads[li]
        sp = sorted(splits[li])
        # Positions along the line in (segment + t) order.
        cuts = []
        for (si, t) in sp:
            p = pts[si] + (pts[si + 1] - pts[si]) * t
            cuts.append((si + t, node_at(p), p))
        cuts.sort(key=lambda c: c[0])
        # Drop duplicates (same node consecutively).
        dedup = []
        for c in cuts:
            if dedup and dedup[-1][1] == c[1] and abs(dedup[-1][0] - c[0]) < 1e-6:
                continue
            dedup.append(c)
        for k in range(len(dedup) - 1):
            s0, n0, p0 = dedup[k]
            s1, n1, p1 = dedup[k + 1]
            if n0 == n1 and s1 - s0 < 1e-6:
                continue
            poly = [p0]
            for vi in range(int(math.floor(s0)) + 1, int(math.ceil(s1))):
                if s0 < vi < s1:
                    poly.append(pts[vi])
            poly.append(p1)
            poly = np.array(poly)
            length = float(np.hypot(*np.diff(poly, axis=0).T).sum())
            if length < 0.5:
                continue
            veh = r["class"] in ("paved", "gravel") or (r["class"] == "street" and float(r["width_m"]) >= VEH_MIN_WIDTH)
            edges.append({"id": len(edges), "a": n0, "b": n1, "road": r["id"], "class": r["class"],
                          "width_m": float(r["width_m"]), "veh": bool(veh), "length_m": round(length, 2),
                          "points": [[round(float(x), 2), round(float(y), 2)] for x, y in poly]})

    deg = defaultdict(int)
    for e in edges:
        deg[e["a"]] += 1
        deg[e["b"]] += 1
    nodes = []
    for ni, p in enumerate(node_pts):
        kind = "junction" if deg[ni] > 2 else "end"
        if half is not None and (abs(p[0]) > half - 30 or abs(p[1]) > half - 30):
            kind = "exit"
        nodes.append({"id": ni, "p": [round(float(p[0]), 2), round(float(p[1]), 2)], "kind": kind})

    # Connectivity report (vehicle network and full network).
    def components(use_veh):
        adj = defaultdict(set)
        for e in edges:
            if use_veh and not e["veh"]:
                continue
            adj[e["a"]].add(e["b"])
            adj[e["b"]].add(e["a"])
        seen_n, comps = set(), []
        for n in adj:
            if n in seen_n:
                continue
            stack, comp = [n], 0
            seen_n.add(n)
            while stack:
                x = stack.pop()
                comp += 1
                for y in adj[x]:
                    if y not in seen_n:
                        seen_n.add(y)
                        stack.append(y)
            comps.append(comp)
        return sorted(comps, reverse=True)

    out = {"comment": "Road graph (tools/world/build_road_graph.py). Points are [east, north]; edges run a -> b.",
           "nodes": nodes, "edges": edges}
    json.dump(out, open(os.path.join(world, "road_graph.json"), "w"))
    vc, ac = components(True), components(False)
    print(f"road graph: {len(nodes)} nodes ({sum(1 for n in nodes if n['kind'] == 'junction')} junctions, "
          f"{sum(1 for n in nodes if n['kind'] == 'exit')} exits), {len(edges)} edges "
          f"({sum(1 for e in edges if e['veh'])} for vehicles, {sum(e['length_m'] for e in edges if e['veh']) / 1000:.1f} km)")
    print(f"components: vehicles {vc[:5]} (largest of {len(vc)}), all {ac[:5]} (largest of {len(ac)})")


if __name__ == "__main__":
    main()
