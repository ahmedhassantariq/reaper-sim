"""Lay out the oasis town on the reserved site.

    python -P tools/world/build_town.py data/world

Reads town_site.json and roads.json (the highway and piste meet at the town
centre), writes data/world/town.json and appends the town streets to
roads.json (classes "street" and "alley"), so M6 traffic and pedestrians use
the same network.

The town follows the pattern of Saharan-margin oasis settlements (Draa
valley ksour and their newer extensions): walled family compounds of
earth-plaster buildings around courtyards, flat roofs with parapets, roof
stairwells and water tanks, a market along the through-road, and a mosque
with a square minaret on the central square. Dimensions are typical values
from that building tradition, chosen for plausibility, not surveyed data.

Everything is an oriented box: {"kind", "c": [east, north], "size": [x, y, h],
"yaw": radians CCW from east, "z0": base above ground, "tone": 0..1}. The
game builds and merges the meshes (world/town_builder.gd); a hand-made glTF
kit can later replace kinds one by one without changing this file.
"""
import json
import math
import os
import sys

import numpy as np

RNG = np.random.default_rng(21)
QIBLA_BEARING = 90.0   # deg true from this region toward Mecca (~E); mihrab wall faces it (estimate)


class Rect:
    def __init__(self, c, hx, hy, yaw):
        self.c = np.array(c, float)
        self.hx, self.hy, self.yaw = hx, hy, yaw
        self.ax = np.array([math.cos(yaw), math.sin(yaw)])
        self.ay = np.array([-math.sin(yaw), math.cos(yaw)])

    def corners(self):
        return [self.c + sx * self.hx * self.ax + sy * self.hy * self.ay for sx, sy in ((-1, -1), (1, -1), (1, 1), (-1, 1))]

    def samples(self):
        """Corners, edge midpoints and centre: enough to test street clearance."""
        cs = self.corners()
        return cs + [(cs[i] + cs[(i + 1) % 4]) * 0.5 for i in range(4)] + [self.c]

    def overlaps(self, o, margin=0.0):
        # Separating axis test for two oriented rectangles.
        for axis in (self.ax, self.ay, o.ax, o.ay):
            pa = [float(p @ axis) for p in self.corners()]
            pb = [float(p @ axis) for p in o.corners()]
            if max(pa) + margin <= min(pb) or max(pb) + margin <= min(pa):
                return False
        return True


def seg_dist(p, a, b):
    ab = b - a
    t = np.clip(((p - a) @ ab) / max(ab @ ab, 1e-9), 0, 1)
    return float(np.hypot(*(p - (a + t * ab))))


class Streets:
    """All street segments flattened into arrays, so a distance query is one
    vectorised numpy expression instead of a Python loop over segments."""

    def __init__(self):
        self.lines = []   # (points array, half width, class)
        self._a = self._b = self._hw = None

    def add(self, pts, width, cls):
        self.lines.append((np.array(pts, float), width * 0.5, cls))
        self._a = None

    def _arrays(self):
        if self._a is None:
            a, b, hw = [], [], []
            for pts, h, _ in self.lines:
                a.append(pts[:-1])
                b.append(pts[1:])
                hw.append(np.full(len(pts) - 1, h))
            self._a, self._b, self._hw = np.vstack(a), np.vstack(b), np.concatenate(hw)
        return self._a, self._b, self._hw

    def _edge_dists(self, p):
        a, b, hw = self._arrays()
        ab = b - a
        t = np.clip(((p - a) * ab).sum(1) / np.maximum((ab * ab).sum(1), 1e-9), 0, 1)
        q = a + ab * t[:, None]
        return np.hypot(*(p - q).T) - hw, ab

    def clearance(self, p):
        """Distance from p to the nearest street EDGE (negative = on the street)."""
        return float(self._edge_dists(np.asarray(p, float))[0].min())

    def nearest_dir(self, p):
        d, ab = self._edge_dists(np.asarray(p, float))
        i = int(np.argmin(d))
        return ab[i] / max(np.hypot(*ab[i]), 1e-9), float(d[i])


def box(kind, c, size, yaw, z0=0.0, tone=None):
    return {"kind": kind, "c": [round(float(c[0]), 2), round(float(c[1]), 2)],
            "size": [round(float(size[0]), 2), round(float(size[1]), 2), round(float(size[2]), 2)],
            "yaw": round(float(yaw), 4), "z0": round(float(z0), 2),
            "tone": round(float(RNG.uniform(0, 1) if tone is None else tone), 3)}


def main():
    world_dir = sys.argv[1]
    site = json.load(open(os.path.join(world_dir, "town_site.json")))
    roads_doc = json.load(open(os.path.join(world_dir, "roads.json")))
    roads_doc["roads"] = [r for r in roads_doc["roads"] if r["class"] not in ("street", "alley")]
    C = np.array(site["centre_east_north"], float)
    R = site["radius_m"] - 15.0
    st = Streets()
    out = []

    # --- Through-roads become the main streets inside the town.
    road_dirs = []
    for r in roads_doc["roads"]:
        pts = np.array(r["points"], float)
        inside = pts[np.hypot(*(pts - C).T) < R + 40.0]
        if len(inside) > 1:
            st.add(inside, r["width_m"] + 4.0, "main")      # + footways / parking strip
            v = inside[min(6, len(inside) - 1)] - inside[0]
            road_dirs.append(math.atan2(v[1], v[0]))

    def far_from_roads(ang, min_sep):
        return all(abs((ang - a + math.pi) % (2 * math.pi) - math.pi) > min_sep for a in road_dirs)

    # --- Ring street (r ~ 200 m) and an inner alley ring (r ~ 110 m), slightly irregular.
    new_streets = []
    for rad, width, cls in ((200.0, 6.0, "street"), (110.0, 3.5, "alley")):
        ring = []
        ph = RNG.uniform(0, 2 * math.pi)
        for k in range(73):
            a = 2 * math.pi * k / 72
            rr = rad + 10.0 * math.sin(3 * a + ph) + 5.0 * math.sin(7 * a)
            ring.append(C + rr * np.array([math.cos(a), math.sin(a)]))
        st.add(ring, width, cls)
        new_streets.append((ring, width, cls))
    # --- Lanes: irregular angles, wandering lines, varied extent (organic
    # growth, not a planned spider-web). Streets start at the square, alleys
    # at the inner ring, and some stop short of the edge (dead ends).
    angles = np.sort(RNG.uniform(0, 2 * math.pi, 16))
    for k, a in enumerate(angles):
        if not far_from_roads(a, math.radians(16)):
            continue
        cls, width, r0 = ("street", 5.0, 35.0) if k % 3 == 0 else ("alley", 3.0, RNG.choice([110.0, 200.0]))
        r1 = R + 10.0 if RNG.uniform() < 0.6 else RNG.uniform(0.6, 0.85) * R
        ph = RNG.uniform(0, 2 * math.pi)
        lane = []
        for r in np.linspace(r0, r1, 16):
            aa = a + (9.0 * math.sin(r / 45.0 + ph)) / max(r, 1.0)    # ~+-9 m lateral wander
            lane.append(C + r * np.array([math.cos(aa), math.sin(aa)]))
        st.add(lane, width, cls)
        new_streets.append((lane, width, cls))

    # --- Central square (kept clear) and the mosque on its quietest side.
    plaza = Rect(C, 32.0, 32.0, 0.0)
    best_a = max(np.linspace(0, 2 * math.pi, 36, endpoint=False), key=lambda a: min(
        abs((a - d + math.pi) % (2 * math.pi) - math.pi) for d in road_dirs) if road_dirs else 0)
    mc = C + 58.0 * np.array([math.cos(best_a), math.sin(best_a)])
    # Prayer hall: its long (mihrab) wall faces the qibla bearing.
    qibla = math.radians(90.0 - QIBLA_BEARING)      # bearing -> math angle (CCW from east)
    yaw = qibla + math.pi / 2                         # local x runs along the mihrab wall
    ax = np.array([math.cos(yaw), math.sin(yaw)])
    ay = np.array([-math.sin(yaw), math.cos(yaw)])    # = -qibla direction (into the hall from the mihrab)
    hall_c = mc - ay * 6.0
    out.append(box("mosque_hall", hall_c, (26.0, 20.0, 6.5), yaw, tone=0.9))
    sahn_c = hall_c + ay * (10.0 + 7.0)
    for side, (o, sz) in {"n": (ay * 7.0, (26.0, 0.6, 3.2)), "w": (-ax * 12.7, (0.6, 14.0, 3.2)), "e": (ax * 12.7, (0.6, 14.0, 3.2))}.items():
        out.append(box("mosque_wall", sahn_c + o, sz, yaw, tone=0.9))
    mpos = sahn_c + ay * 4.5 - ax * 10.0                # minaret on the far corner of the courtyard
    out.append(box("minaret", mpos, (4.6, 4.6, 22.0), yaw, tone=0.9))
    out.append(box("minaret_lantern", mpos, (2.6, 2.6, 3.4), yaw, z0=22.0, tone=0.9))
    for i in range(4):                                   # stepped merlons on the minaret top
        for j in range(4):
            if i in (0, 3) or j in (0, 3):
                p = mpos + ax * (-1.8 + i * 1.2) + ay * (-1.8 + j * 1.2)
                out.append(box("merlon", p, (0.6, 0.6, 0.9), yaw, z0=22.0, tone=0.9))
    mosque_zone = Rect((hall_c + sahn_c) / 2, 15.0, 22.0, yaw)

    # --- Market: stall rows both sides of the main street, 40-170 m out on the longest road.
    market_zones = []
    main_lines = [l for l in st.lines if l[2] == "main"]
    if main_lines:
        pts = max(main_lines, key=lambda l: len(l[0]))[0]
        hw = max(main_lines, key=lambda l: len(l[0]))[1]
        seg = np.hypot(*np.diff(pts, axis=0).T)
        s = np.concatenate([[0], np.cumsum(seg)])
        for side in (-1, 1):
            for d in np.arange(40.0, 170.0, 4.2):
                i = int(np.searchsorted(s, d)) - 1
                if i < 0 or i >= len(pts) - 1:
                    continue
                t = (d - s[i]) / max(seg[i], 1e-9)
                p = pts[i] + t * (pts[i + 1] - pts[i])
                v = (pts[i + 1] - pts[i]) / max(seg[i], 1e-9)
                nrm = np.array([-v[1], v[0]]) * side
                if RNG.uniform() < 0.12:
                    continue                              # gaps between stall groups
                sc = p + nrm * (hw + 1.8)
                yaw_s = math.atan2(v[1], v[0])
                out.append(box("stall", sc, (3.8, 3.2, 2.5), yaw_s))
                out.append(box("awning", sc - nrm * 1.2, (4.0, 2.2, 0.08), yaw_s, z0=2.5 - 0.25))
                market_zones.append(Rect(sc, 2.2, 2.0, yaw_s))
                if RNG.uniform() < 0.7:                   # shop houses behind the stalls
                    out.append(box("house", sc + nrm * 6.5, (4.0, 6.0, 3.4 if RNG.uniform() < 0.6 else 6.6), yaw_s))
                    market_zones.append(Rect(sc + nrm * 6.5, 2.1, 3.1, yaw_s))

    # --- Family compounds on a jittered grid, aligned to the nearest street.
    lots = []
    blocked = [plaza, mosque_zone] + market_zones
    # Dense: real ksour are contiguous compounds sharing walls, so a fine
    # jittered grid and lots allowed to abut (0.2 m gap).
    grid = np.arange(-R, R + 1, 12.0)
    cand = [(C + np.array([x, y]) + RNG.uniform(-4, 4, 2)) for x in grid for y in grid]
    RNG.shuffle(cand)
    for p in cand:
        if np.hypot(*(p - C)) > R - 12.0:
            continue
        d, edge = st.nearest_dir(p)
        if edge > 90.0:
            continue                                      # keep the town contiguous along streets
        w, dd = RNG.uniform(13, 24), RNG.uniform(14, 26)
        lot = Rect(p, w / 2, dd / 2, math.atan2(d[1], d[0]))
        if any(np.hypot(*(q - C)) > R for q in lot.corners()):
            continue
        if min(st.clearance(q) for q in lot.samples()) < 1.0:
            continue
        if any(lot.overlaps(o, 0.2) for o in blocked + lots):
            continue
        lots.append(lot)

    n_house = 0
    for lot in lots:
        # Gate on the side facing the nearest street edge.
        best_side, best_d = 0, 1e9
        sides = [(lot.ay, lot.hy, lot.hx, lot.ax), (-lot.ay, lot.hy, lot.hx, lot.ax), (lot.ax, lot.hx, lot.hy, lot.ay), (-lot.ax, lot.hx, lot.hy, lot.ay)]
        for k, (nrm, h_n, h_t, tan) in enumerate(sides):
            dist = st.clearance(lot.c + nrm * h_n)
            if dist < best_d:
                best_side, best_d = k, dist
        ruin = RNG.uniform() < 0.08
        wall_h = RNG.uniform(2.6, 3.2) * (0.5 if ruin else 1.0)
        tone = RNG.uniform(0, 1)
        for k, (nrm, h_n, h_t, tan) in enumerate(sides):
            yaw_w = math.atan2(tan[1], tan[0])
            mid = lot.c + nrm * (h_n - 0.25)
            if k == best_side:                            # two wall pieces with a 3 m gate between
                g = RNG.uniform(-h_t * 0.4, h_t * 0.4)
                for a0, a1 in ((-h_t, g - 1.5), (g + 1.5, h_t)):
                    if a1 - a0 > 0.4:
                        out.append(box("wall", mid + tan * (a0 + a1) / 2, (a1 - a0, 0.5, wall_h), yaw_w, tone=tone))
                out.append(box("gate", mid + tan * g + nrm * 0.05, (3.0, 0.15, wall_h - 0.3), yaw_w))
            else:
                out.append(box("wall", mid, (2 * h_t, 0.5, wall_h), yaw_w, tone=tone))
        if ruin:
            continue
        # Houses along the back wall (opposite the gate), sometimes an L along a side.
        back = sides[best_side ^ 1]
        for k in ([best_side ^ 1] + ([2 if best_side < 2 else 0] if RNG.uniform() < 0.55 else [])):
            nrm, h_n, h_t, tan = sides[k]
            depth = RNG.uniform(7.5, 9.0)      # matches the house model pack (7.8-9.6 m deep)
            two = RNG.uniform() < 0.3
            hgt = 6.6 if two else 3.4
            c = lot.c + nrm * (h_n - 0.5 - depth / 2)
            yaw_h = math.atan2(tan[1], tan[0])
            length = 2 * h_t - 1.0
            out.append(box("house", c, (length, depth, hgt), yaw_h, tone=tone))
            n_house += 1
            # Door into the courtyard and a couple of small windows on that face.
            face = c - nrm * (depth / 2 + 0.05)
            out.append(box("door", face + tan * RNG.uniform(-length * 0.3, length * 0.3), (1.0, 0.12, 2.1), yaw_h))
            for wx in RNG.uniform(-length * 0.4, length * 0.4, 2 if two else 1):
                out.append(box("window", face + tan * wx, (0.7, 0.1, 0.8), yaw_h, z0=hgt - 1.6))
            if RNG.uniform() < 0.5:
                sp = c + tan * (length / 2 - 1.6) * RNG.choice([-1, 1]) + nrm * 0.5
                out.append(box("roof_stair", sp, (2.4, 2.4, 2.3), yaw_h, z0=hgt, tone=tone))
            if RNG.uniform() < 0.35:
                tp = c + tan * RNG.uniform(-length * 0.3, length * 0.3) - nrm * 1.0
                out.append(box("tank", tp, (1.2, 1.2, 1.4), yaw_h, z0=hgt + 0.4))

    town = {
        "comment": "Town layout, built by tools/world/build_town.py. Boxes: kind, c=[east,north], size=[x,y,h], yaw (rad CCW from east), z0, tone.",
        "centre_east_north": [float(C[0]), float(C[1])],
        "ground_m": site["pad_height_m"],
        "parapet_m": 0.5,
        "boxes": out,
        "mosque": {"c": [float(mc[0]), float(mc[1])], "minaret": [float(mpos[0]), float(mpos[1])], "minaret_top_m": 25.4},
    }
    json.dump(town, open(os.path.join(world_dir, "town.json"), "w"))
    for pts, width, cls in new_streets:
        roads_doc["roads"].append({"id": f"{cls[0].upper()}{len(roads_doc['roads'])}", "class": cls, "width_m": width,
                                   "points": [[round(float(x), 1), round(float(y), 1)] for x, y in pts]})
    json.dump(roads_doc, open(os.path.join(world_dir, "roads.json"), "w"), indent=1)
    kinds = {}
    for b in out:
        kinds[b["kind"]] = kinds.get(b["kind"], 0) + 1
    print(f"town: {len(lots)} compounds, {n_house} houses, {len(out)} boxes; " + ", ".join(f"{k} {v}" for k, v in sorted(kinds.items())))
    print(f"streets added: {len(new_streets)}")


if __name__ == "__main__":
    main()
