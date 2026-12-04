"""Extend the world data from the 28.7 km map to the 49 km map (40 km play area).

    python -P tools/world/extend_world.py <uncarved 49 km terrain dir> data/world

Phase B (CLAUDE.md): the original river, town and roads were built on the
28.7 km map (trace_river.py, build_roads.py, build_town.py), whose outer
3 km were eased down to a flat base level. Inside the old 20 km play area
the terrain is identical on the new map, so everything there is KEPT exactly;
beyond it the old data ran over the artificial eased margin, so it is cut at
the old play-area edge and continued on the real terrain:

  river.json        kept to where it leaves the 20 km area, then traced on:
                    D8 flow routing (pit-filled, 32 m grid) from the cut point
                    to the map edge, smoothed and meandered like the original,
                    bed strictly non-increasing (2.5 m under the lowest bank
                    so far, never above the kept bed), oasis strip narrowing
                    to 120 m.
  villages.json     three village sites (centre, radius, pad height): the
                    flattest ground in a search box, one beside the river
                    extension (500-900 m from every river point, like the
                    town: lesson 20), one on the eastern highway corridor,
                    one at the end of the western piste.
  roads.json        R1S / R1E / T1W cut at the old play-area edge and routed
                    on (least-cost, same costs as build_roads.py) through
                    their village to the new map edge. Streets are kept.

Run on the UNCARVED 49 km terrain (build_heightmap.py with an empty --world
dir). Then build_villages.py, then the final build_heightmap.py. Settlement
placement and costs are judgement values, not survey data.
"""
import heapq
import json
import math
import os
import sys

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import build_roads as br          # noqa: E402  (cost model, smoothing helpers)
import trace_river as tr          # noqa: E402  (flow routing, smoothing helpers)

OLD_PLAY_HALF = 10000.0
CUT_HALF = 9500.0                 # cut a little inside the old play area: its edge is still real terrain
SAMPLE = 20.0
VILLAGE_R = 180.0
VILLAGE_BLEND = 100.0
# Search boxes (east, north, metres) for the three villages; picked by eye
# from the 49 km hillshade: the downstream plain, the eastern corridor
# between the massifs, the western plain below the ridge. Kept >= 1 km
# inside the 40 km play area so a whole village is in play.
VILLAGE_BOXES = {
    "V1_SOUTH": (-15000.0, -6000.0, -18800.0, -13000.0),
    "V2_EAST": (14000.0, 18800.0, 0.0, 6000.0),
    "V3_WEST": (-18800.0, -14000.0, -5000.0, 2000.0),
}


def main():
    terrain_dir, world_dir = sys.argv[1], sys.argv[2]
    h, meta = tr.load_heights(terrain_dir)
    half = meta["size_m"] / 2
    n = h.shape[0]
    step = meta["step_m"]
    off = meta.get("sample_offset_m", step * 0.5)

    def height_at(e, nn):
        x = (e + half - off) / step
        y = (half - nn - off) / step
        x0, y0 = int(np.clip(math.floor(x), 0, n - 2)), int(np.clip(math.floor(y), 0, n - 2))
        tx, ty = x - x0, y - y0
        return float((h[y0, x0] * (1 - tx) + h[y0, x0 + 1] * tx) * (1 - ty) + (h[y0 + 1, x0] * (1 - tx) + h[y0 + 1, x0 + 1] * tx) * ty)

    river = json.load(open(os.path.join(world_dir, "river.json")))
    town = json.load(open(os.path.join(world_dir, "town_site.json")))
    roads_doc = json.load(open(os.path.join(world_dir, "roads.json")))
    if "extended_to_m" in river:
        sys.exit("river.json is already extended: run this on the original 28.7 km world data")

    # ------------------------------------------------------------- river ---
    old = np.array(river["points"], float)
    inside = (np.abs(old[:, 0]) < CUT_HALF) & (np.abs(old[:, 1]) < CUT_HALF)
    cut = int(np.argmin(inside)) if not inside.all() else len(old)
    keep = old[:cut]
    ohw_keep = np.array(river["oasis_half_width_m"], float)[:cut]
    start = keep[-1, :2]

    f = int(tr.STEP / step)
    z = h.reshape(n // f, f, n // f, f).mean((1, 3))
    m = z.shape[0]
    # On the flat plain the pit-filled surface routes water in dead-straight
    # lines for kilometres (a priority-flood artefact). A gentle low-frequency
    # undulation (+-1.5 m over ~1.5 km, an ESTIMATE of alluvial-fan relief
    # below the DEM's noise) lets the channel wander there; on real slopes
    # (> ~0.2 %) it changes nothing.
    rng0 = np.random.default_rng(11)
    cn = m // 48 + 2
    coarse = rng0.normal(0.0, 1.0, (cn, cn))
    xi = np.linspace(0, cn - 1, m)
    rows = np.array([np.interp(xi, np.arange(cn), coarse[i]) for i in range(cn)])
    wobble = np.array([np.interp(xi, np.arange(cn), rows[:, j]) for j in range(m)]).T
    wobble *= 1.5 / max(wobble.std(), 1e-6)
    print(f"flow routing on {m}x{m} cells ...", flush=True)
    rec, acc = tr.flow_routing((z + wobble).astype(np.float32))
    to_en = lambda r, c: (-half + (c + 0.5) * tr.STEP, half - (r + 0.5) * tr.STEP)
    r0 = int((half - start[1]) / tr.STEP)
    c0 = int((start[0] + half) / tr.STEP)
    k = r0 * m + c0
    cells = [tuple(start)]
    while k >= 0:
        cells.append(to_en(*divmod(int(k), m)))
        k = rec[k]
    e_last, n_last = cells[-1]
    cells.append((e_last, math.copysign(half, n_last)) if abs(n_last) > abs(e_last) else (math.copysign(half, e_last), n_last))
    pts = np.array(cells)
    pts, s = tr.resample(tr.smooth(tr.resample(pts, 10.0)[0], 60), SAMPLE)
    tang = np.gradient(pts, axis=0)
    tang /= np.linalg.norm(tang, axis=1, keepdims=True)
    normal = np.column_stack([-tang[:, 1], tang[:, 0]])
    ground = np.array([height_at(e, nn) for e, nn in pts])
    slope = np.abs(np.gradient(ground, SAMPLE))
    damp = 1.0 / (1.0 + (slope / 0.01) ** 2)
    fade = np.clip(s / 1500.0, 0, 1) * np.clip((s[-1] - s) / 1500.0, 0, 1)
    rng = np.random.default_rng(8)
    phase = np.cumsum(rng.normal(1.0, 0.25, len(s))) * (2 * math.pi * SAMPLE / tr.MEANDER_WAVELENGTH)
    pts = tr.smooth(pts + normal * (tr.MEANDER_AMPLITUDE * damp * fade * np.sin(phase))[:, None], 8)
    pts, s = tr.resample(pts, SAMPLE)
    pts = np.clip(pts, -half, half)
    pts = pts[1:]                                 # the joint point is the kept river's last point
    bank = np.array([height_at(e, nn) for e, nn in pts])
    bed = np.minimum(np.minimum.accumulate(bank) - tr.BED_DEPTH, keep[-1, 2])
    bed = np.minimum.accumulate(bed)
    ohw_new = np.interp(s[1:], [0, s[-1]], [ohw_keep[-1], 120.0])

    ext_len = s[-1]
    river["points"] = [[round(float(a), 1), round(float(b), 1), round(float(c), 2)] for a, b, c in keep] + \
                      [[round(float(e), 1), round(float(nn), 1), round(float(b), 2)] for (e, nn), b in zip(pts, bed)]
    river["oasis_half_width_m"] = [round(float(v), 1) for v in np.concatenate([ohw_keep, ohw_new])]
    river["extended_to_m"] = meta["size_m"]
    river["comment"] += " Extended past the old 20 km play area by tools/world/extend_world.py."
    json.dump(river, open(os.path.join(world_dir, "river.json"), "w"), indent=1)
    allp = np.array(river["points"])
    carve =np.concatenate([np.zeros(len(keep)), bank - bed])
    print(f"river: kept {cut} pts ({cut * SAMPLE / 1000:.1f} km), added {len(pts)} pts ({ext_len / 1000:.1f} km), "
          f"bed {keep[-1, 2]:.0f} -> {bed[-1]:.0f} m, new carve median {np.median(bank - bed):.1f} / max {carve.max():.1f} m, "
          f"ends at ({allp[-1, 0]:.0f}, {allp[-1, 1]:.0f})")

    # ---------------------------------------------------------- villages ---
    rp = allp[:, :2]
    tc = np.array(town["centre_east_north"])
    villages = []
    for name, (e0, e1, n0, n1) in VILLAGE_BOXES.items():
        best = None
        for e in np.arange(e0, e1 + 1, 100.0):
            for nn in np.arange(n0, n1 + 1, 100.0):
                d_riv = float(np.min(np.hypot(rp[:, 0] - e, rp[:, 1] - nn)))
                if d_riv < 500.0 or np.hypot(e - tc[0], nn - tc[1]) < 3000.0:
                    continue
                if name == "V1_SOUTH" and d_riv > 900.0:
                    continue                      # the oasis village sits by the water
                ring = [height_at(e + r * math.cos(a), nn + r * math.sin(a)) for r in (0, 100, 200) for a in np.linspace(0, 2 * math.pi, 9)[:-1]]
                score = float(np.std(ring))
                if best is None or score < best[0]:
                    best = (score, e, nn, float(np.mean(ring)), d_riv)
        villages.append({"name": name, "centre_east_north": [best[1], best[2]], "radius_m": VILLAGE_R,
                         "blend_m": VILLAGE_BLEND, "pad_height_m": round(best[3], 2),
                         "height_std_before_m": round(best[0], 2)})
        print(f"village {name}: ({best[1]:.0f}, {best[2]:.0f}), pad {best[3]:.0f} m, std {best[0]:.1f} m, river {best[4]:.0f} m")
    json.dump({"comment": "Village sites (extend_world.py); layouts in town.json 'villages' (build_villages.py).",
               "villages": villages}, open(os.path.join(world_dir, "villages.json"), "w"), indent=1)

    # ------------------------------------------------------------- roads ---
    rs = br.STEP
    fr = int(rs / step)
    nr = n // fr
    zr = h[: nr * fr, : nr * fr].reshape(nr, fr, nr, fr).mean((1, 3))
    ee = -half + off + (np.arange(nr) * fr + (fr - 1) / 2) * step
    nnn = half - off - (np.arange(nr) * fr + (fr - 1) / 2) * step
    E, N = np.meshgrid(ee, nnn)
    gy, gx = np.gradient(zr, rs)
    grade = np.hypot(gx, gy)
    cost = 1.0 + 400.0 * grade ** 2
    cost[grade > 0.25] += 1000.0
    d_riv, ohw = br.river_distance(river, E, N)
    cost += np.where(d_riv < 60.0, 40.0, 0.0)
    cost += np.where((d_riv >= 60.0) & (d_riv < ohw), 2.0, 0.0)
    cost *= np.where((d_riv >= ohw) & (d_riv < ohw + 250.0), 0.6, 1.0)
    for site in [town] + villages:
        se, sn = site["centre_east_north"]
        cost *= np.where(np.hypot(E - se, N - sn) < site["radius_m"], 0.5, 1.0)
    # The kept road network inside the old play area is not re-entered.
    old_box = (np.abs(E) < CUT_HALF - 300.0) & (np.abs(N) < CUT_HALF - 300.0)
    cost[old_box] += 50.0

    def dijkstra(rc0):
        dist = np.full((nr, nr), np.inf)
        prev = np.full((nr, nr), -1, np.int64)
        dist[rc0] = 0.0
        pq = [(0.0, rc0[0], rc0[1])]
        nb = [(-1, -1), (-1, 0), (-1, 1), (0, -1), (0, 1), (1, -1), (1, 0), (1, 1)]
        while pq:
            dv, a, b = heapq.heappop(pq)
            if dv > dist[a, b]:
                continue
            for da, db in nb:
                x, y = a + da, b + db
                if 0 <= x < nr and 0 <= y < nr:
                    nd = dv + 0.5 * (cost[a, b] + cost[x, y]) * math.hypot(da, db)
                    if nd < dist[x, y]:
                        dist[x, y] = nd
                        prev[x, y] = a * nr + b
                        heapq.heappush(pq, (nd, x, y))
        return dist, prev

    def cell_of(p):
        return int(np.argmin(np.abs(nnn - p[1]))), int(np.argmin(np.abs(ee - p[0])))

    def path(prev, src, cell):
        out = [cell]
        while out[-1] != src:
            out.append(divmod(int(prev[out[-1]]), nr))
        return np.array([[ee[c], nnn[r]] for r, c in out])   # cell -> src

    edges = {"R1S": [(nr - 1, c) for c in range(nr)], "R1E": [(r, nr - 1) for r in range(nr)], "T1W": [(r, 0) for r in range(nr)]}
    via = {"R1S": "V1_SOUTH", "R1E": "V2_EAST", "T1W": "V3_WEST"}
    vmap = {v["name"]: v for v in villages}
    for r in roads_doc["roads"]:
        if r["id"] not in edges:
            continue
        p_old = np.array(r["points"], float)
        ins = (np.abs(p_old[:, 0]) < CUT_HALF) & (np.abs(p_old[:, 1]) < CUT_HALF)
        cut_i = int(np.argmin(ins))
        p_keep = p_old[:cut_i]
        v = vmap[via[r["id"]]]
        vc = cell_of(v["centre_east_north"])
        dist, prev = dijkstra(vc)
        # path() runs from a cell back to the village: cut -> village as is,
        # village -> edge reversed.
        leg1 = path(prev, vc, cell_of(p_keep[-1]))
        edge_cell = min(edges[r["id"]], key=lambda rc: dist[rc])
        leg2 = path(prev, vc, edge_cell)[::-1]                          # village -> edge
        last = leg2[-1].copy()
        if r["id"] == "R1S":
            last[1] = -half
        elif r["id"] == "R1E":
            last[0] = half
        else:
            last[0] = -half
        # Each leg is smoothed on its own (end points are kept by simplify and
        # Chaikin), so the road always runs through the village centre; smoothed
        # as one line, a turn at the village was cut off 120 m wide.
        vcen = np.array(v["centre_east_north"], float)
        a1 = np.vstack([p_keep[-1:], leg1[1:-1], [vcen]])
        a2 = np.vstack([[vcen], leg2[1:], [last]])
        s1 = br.resample(br.chaikin(br.simplify(a1, 40.0)), 8.0)
        s2 = br.resample(br.chaikin(br.simplify(a2, 40.0)), 8.0)
        s1[0], s1[-1], s2[0] = p_keep[-1], vcen, vcen
        pts_all = np.vstack([p_keep, s1[1:], s2[1:]])
        r["points"] = [[round(float(x), 1), round(float(y), 1)] for x, y in pts_all]
        L = np.hypot(*np.diff(pts_all, axis=0).T).sum()
        hh = np.array([height_at(x, y) for x, y in pts_all])
        kk = 25
        g = np.abs(hh[kk:] - hh[:-kk]) / (kk * 8.0)
        print(f"road {r['id']}: kept {len(p_keep)} pts, now {L / 1000:.1f} km via {v['name']}, max grade over 200 m {g.max() * 100:.1f} %")
    roads_doc["comment"] = roads_doc.get("comment", "") + " R1S/R1E/T1W extended to the 49 km map by tools/world/extend_world.py."
    json.dump(roads_doc, open(os.path.join(world_dir, "roads.json"), "w"), indent=1)


if __name__ == "__main__":
    main()
