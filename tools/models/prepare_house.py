"""Split the "Desert Mud Concrete House Lowpoly" pack into placeable variants.

    python -P tools/models/prepare_house.py <dir with scene.gltf> assets/models/house

Source: "Desert Mud Concrete House Lowpoly" by 00amza on Sketchfab, CC-BY-4.0
(credit in CREDITS.md). The pack holds 6 house shapes, each twice: a "Desert"
(mud render) and a "Concrete" skin, laid out side by side in centimetres.

Output: houses.glb with 12 nodes "h<k>_desert" / "h<k>_concrete", each in
metres, base centred on its own origin (footprint centred, floor at y = 0),
Godot axes; houses.json with each variant's footprint (x, z) and height, and
which skin it uses. The town builder picks variants by height class and
tiles them along the town layout's house rows.
"""
import json
import os
import shutil
import sys

import numpy as np
import trimesh


def main():
    src, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    s = trimesh.load(os.path.join(src, "scene.gltf"))
    scene = trimesh.Scene()
    variants = []
    shapes = {}
    for n in s.graph.nodes_geometry:
        T, g = s.graph[n]
        m = s.geometry[g].copy()
        m.apply_transform(T)          # node chain: cm -> m, Z-up -> Y-up
        lo, hi = m.bounds
        m.apply_translation([-(lo[0] + hi[0]) / 2, -lo[1], -(lo[2] + hi[2]) / 2])
        skin = "concrete" if g.lower().startswith("concrete") else "desert"
        size = np.round(m.extents, 2)
        key = tuple(np.round(m.extents, 1))
        shapes.setdefault(key, len(shapes))
        name = f"h{shapes[key]}_{skin}"
        scene.add_geometry(m, node_name=name, geom_name=name)
        variants.append({"name": name, "shape": shapes[key], "skin": skin,
                         "size_xyz": [float(x) for x in size], "triangles": int(len(m.faces))})
    scene.export(os.path.join(out, "houses.glb"))
    variants.sort(key=lambda v: v["name"])
    json.dump({"source": "Desert Mud Concrete House Lowpoly by 00amza (Sketchfab), CC-BY-4.0",
               "variants": variants}, open(os.path.join(out, "houses.json"), "w"), indent=1)
    shutil.copy(os.path.join(src, "license.txt"), os.path.join(out, "LICENSE_CC-BY-4.0.txt"))
    for v in variants:
        print(v)


if __name__ == "__main__":
    main()
