"""Lay out the villages of the 49 km map (phase B).

    python -P tools/world/build_villages.py data/world

Reads villages.json (sites, extend_world.py) and roads.json, writes each
village's boxes into town.json under "villages" and appends its lanes to
roads.json ("street" / "alley", so M6 traffic and pedestrians can use them).
Run after build_town.py (which rewrites town.json and strips all streets)
and before the final build_heightmap.py.

A village is a small version of the town (build_town.py, same box kinds and
the same compound rules): the through-road as its main street, a ring lane
and a few wandering lanes, a small mosque with a short minaret on the side
away from the road, and walled family compounds packed along the lanes.
No market. Sizes are typical values for Draa-valley hamlets (estimates).
"""
import json
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_town as bt           # noqa: E402  (Rect, Streets, box; bt.RNG is reseeded per village)


def layout(site, roads, seed):
    bt.RNG = np.random.default_rng(seed)
    rng = bt.RNG
    C = np.array(site["centre_east_north"], float)
    R = site["radius_m"] - 12.0
    st = bt.Streets()
    out = []
    road_dirs = []
    for r in roads:
        if r["class"] not in ("paved", "gravel"):
            continue
        pts = np.array(r["points"], float)
        inside = pts[np.hypot(*(pts - C).T) < R + 40.0]
        if len(inside) > 1:
            st.add(inside, r["width_m"] + 3.0, "main")
            for end in (inside[0], inside[-1]):
                v = end - C
                road_dirs.append(math.atan2(v[1], v[0]))
    new_streets = []
    ring = []
    ph = rng.uniform(0, 2 * math.pi)
    rad = R * 0.55
    for k in range(49):
        a = 2 * math.pi * k / 48
        rr = rad + 6.0 * math.sin(3 * a + ph)
        ring.append(C + rr * np.array([math.cos(a), math.sin(a)]))
    st.add(ring, 4.0, "alley")
    new_streets.append((ring, 4.0, "alley"))
    for a in np.sort(rng.uniform(0, 2 * math.pi, 7)):
        if any(abs((a - d + math.pi) % (2 * math.pi) - math.pi) < math.radians(20) for d in road_dirs):
            continue
        cls, width = ("street", 4.5) if rng.uniform() < 0.4 else ("alley", 3.0)
        r1 = R + 8.0 if rng.uniform() < 0.6 else rng.uniform(0.65, 0.9) * R
        ph = rng.uniform(0, 2 * math.pi)
        lane = []
        for r in np.linspace(15.0, r1, 12):
            aa = a + (7.0 * math.sin(r / 35.0 + ph)) / max(r, 1.0)
            lane.append(C + r * np.array([math.cos(aa), math.sin(aa)]))
        st.add(lane, width, cls)
        new_streets.append((lane, width, cls))

    # Small mosque on the side away from the road(s), hall facing the qibla.
    best_a = max(np.linspace(0, 2 * math.pi, 36, endpoint=False), key=lambda a: min(
        abs((a - d + math.pi) % (2 * math.pi) - math.pi) for d in road_dirs) if road_dirs else 0)
    mc = C + 34.0 * np.array([math.cos(best_a), math.sin(best_a)])
    qibla = math.radians(90.0 - bt.QIBLA_BEARING)
    yaw = qibla + math.pi / 2
    ax = np.array([math.cos(yaw), math.sin(yaw)])
    ay = np.array([-math.sin(yaw), math.cos(yaw)])
    out.append(bt.box("mosque_hall", mc, (14.0, 11.0, 5.2), yaw, tone=0.9))
    mpos = mc + ay * 7.5 - ax * 5.5
    out.append(bt.box("minaret", mpos, (3.2, 3.2, 13.0), yaw, tone=0.9))
    out.append(bt.box("minaret_lantern", mpos, (1.8, 1.8, 2.4), yaw, z0=13.0, tone=0.9))
    blocked = [bt.Rect(C, 14.0, 14.0, 0.0), bt.Rect(mc + ay * 2.0, 9.0, 10.0, yaw)]

    lots = []
    grid = np.arange(-R, R + 1, 12.0)
    cand = [(C + np.array([x, y]) + rng.uniform(-4, 4, 2)) for x in grid for y in grid]
    rng.shuffle(cand)
    for p in cand:
        if np.hypot(*(p - C)) > R - 10.0 or rng.uniform() < 0.25:    # looser than the town
            continue
        d, edge = st.nearest_dir(p)
        if edge > 50.0:
            continue
        w, dd = rng.uniform(12, 22), rng.uniform(13, 24)
        lot = bt.Rect(p, w / 2, dd / 2, math.atan2(d[1], d[0]))
        if any(np.hypot(*(q - C)) > R for q in lot.corners()):
            continue
        if min(st.clearance(q) for q in lot.samples()) < 1.0:
            continue
        if any(lot.overlaps(o, 0.6) for o in blocked + lots):
            continue
        lots.append(lot)

    n_house = 0
    for lot in lots:
        best_side, best_d = 0, 1e9
        sides = [(lot.ay, lot.hy, lot.hx, lot.ax), (-lot.ay, lot.hy, lot.hx, lot.ax), (lot.ax, lot.hx, lot.hy, lot.ay), (-lot.ax, lot.hx, lot.hy, lot.ay)]
        for k, (nrm, h_n, h_t, tan) in enumerate(sides):
            dist = st.clearance(lot.c + nrm * h_n)
            if dist < best_d:
                best_side, best_d = k, dist
        ruin = rng.uniform() < 0.1
        wall_h = rng.uniform(2.4, 3.0) * (0.5 if ruin else 1.0)
        tone = rng.uniform(0, 1)
        for k, (nrm, h_n, h_t, tan) in enumerate(sides):
            yaw_w = math.atan2(tan[1], tan[0])
            mid = lot.c + nrm * (h_n - 0.25)
            if k == best_side:
                g = rng.uniform(-h_t * 0.4, h_t * 0.4)
                for a0, a1 in ((-h_t, g - 1.5), (g + 1.5, h_t)):
                    if a1 - a0 > 0.4:
                        out.append(bt.box("wall", mid + tan * (a0 + a1) / 2, (a1 - a0, 0.5, wall_h), yaw_w, tone=tone))
                out.append(bt.box("gate", mid + tan * g + nrm * 0.05, (3.0, 0.15, wall_h - 0.3), yaw_w))
            else:
                out.append(bt.box("wall", mid, (2 * h_t, 0.5, wall_h), yaw_w, tone=tone))
        if ruin:
            continue
        nrm, h_n, h_t, tan = sides[best_side ^ 1]
        depth = rng.uniform(7.5, 9.0)
        two = rng.uniform() < 0.15
        hgt = 6.6 if two else 3.4
        c = lot.c + nrm * (h_n - 0.5 - depth / 2)
        yaw_h = math.atan2(tan[1], tan[0])
        out.append(bt.box("house", c, (2 * h_t - 1.0, depth, hgt), yaw_h, tone=tone))
        n_house += 1
        if rng.uniform() < 0.3:
            tp = c + tan * rng.uniform(-h_t * 0.5, h_t * 0.5) - nrm * 1.0
            out.append(bt.box("tank", tp, (1.2, 1.2, 1.4), yaw_h, z0=hgt + 0.4))
    village = {"name": site["name"], "centre_east_north": [float(C[0]), float(C[1])], "radius_m": site["radius_m"],
               "ground_m": site["pad_height_m"], "boxes": out,
               "mosque": {"c": [float(mc[0]), float(mc[1])], "minaret": [float(mpos[0]), float(mpos[1])], "minaret_top_m": 15.4}}
    return village, new_streets, len(lots), n_house


def main():
    world_dir = sys.argv[1]
    sites = json.load(open(os.path.join(world_dir, "villages.json")))["villages"]
    roads_doc = json.load(open(os.path.join(world_dir, "roads.json")))
    town_path = os.path.join(world_dir, "town.json")
    town = json.load(open(town_path))
    # Re-runnable: drop earlier village lanes (ids start with "V") first.
    roads_doc["roads"] = [r for r in roads_doc["roads"] if not str(r["id"]).startswith("V")]
    town["villages"] = []
    for i, site in enumerate(sites):
        v, lanes, n_lots, n_house = layout(site, roads_doc["roads"], 100 + i)
        town["villages"].append(v)
        for k, (pts, width, cls) in enumerate(lanes):
            roads_doc["roads"].append({"id": f"V{i + 1}{cls[0].upper()}{k}", "class": cls, "width_m": width,
                                       "points": [[round(float(x), 1), round(float(y), 1)] for x, y in pts]})
        print(f"{site['name']}: {n_lots} compounds, {n_house} houses, {len(v['boxes'])} boxes, {len(lanes)} lanes")
    json.dump(town, open(town_path, "w"))
    json.dump(roads_doc, open(os.path.join(world_dir, "roads.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
