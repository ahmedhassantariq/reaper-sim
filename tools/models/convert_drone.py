"""Convert the user's CAD drone (SolidWorks STEP assembly) into a game model.

    python -P tools/models/convert_drone.py <Assem1.STEP> assets/models/drone

Needs: pip install --user cascadio trimesh   (cascadio = OpenCASCADE STEP reader)

The assembly is an MQ-1 Predator (14.6 m span) with MTS ball + turret, two
launchers and four Hellfires. The flight model simulates an MQ-9-class
airframe (20.1 m span), so the model is scaled uniformly to that span (user
decision) so the chase view, shadows and the sensor mount stay consistent
with the physics.

Steps:
  1. Mesh the B-rep twice: the airframe fine, the small parts coarse (the
     four Hellfires were 90k of 142k triangles at the fine setting).
  2. Find the CG: 30 % of the mean wing chord behind the leading edge, on
     the fuselage centreline (an estimate; the CAD carries no mass data).
  3. Move the CG to the origin, turn the nose from CAD +Z to Godot -Z
     (180 deg about Y keeps it right-handed), scale to the target span.
  4. Write drone.glb (one node per part, names kept) and drone.json with the
     points the game needs: sensor ball centre, propeller hub, wing tips,
     tail strobe - all in Godot body axes (X right, Y up, -Z nose), metres.
"""
import json
import os
import sys

import numpy as np
import trimesh

TARGET_SPAN = 20.1


def mesh_step(step, glb, lin, ang):
    import cascadio
    cascadio.step_to_glb(step, glb, lin, ang)
    s = trimesh.load(glb)
    parts = {}
    for n in s.graph.nodes_geometry:
        T, g = s.graph[n]
        m = s.geometry[g].copy()
        m.apply_transform(T)
        parts[g] = m
    return parts


def main():
    step, out_dir = sys.argv[1], sys.argv[2]
    os.makedirs(out_dir, exist_ok=True)
    tmp = os.path.join(out_dir, "_tmp.glb")
    fine = mesh_step(step, tmp, 4.0, 0.6)     # tolerances in CAD units (mm), rad
    coarse = mesh_step(step, tmp, 6.0, 1.2)
    os.remove(tmp)
    parts = {}
    for name, m in fine.items():
        parts[name] = m if "Predator" in name or "Ball" in name else coarse[name]

    air = parts["MQ1 Predator_Default"]
    v = air.vertices
    xc = (v[:, 0].min() + v[:, 0].max()) / 2.0
    span = np.ptp(v[:, 0])
    # Outer wing panel (2-6 m from the centreline): leading edge = max z (nose is +z).
    w = v[(np.abs(v[:, 0] - xc) > 2.0) & (np.abs(v[:, 0] - xc) < 6.0)]
    le, te = w[:, 2].max(), w[:, 2].min()
    cg_z = le - 0.30 * (le - te)
    f = v[(np.abs(v[:, 0] - xc) < 0.35) & (np.abs(v[:, 2] - cg_z) < 0.4)]
    cg = np.array([xc, (f[:, 1].min() + f[:, 1].max()) / 2.0, cg_z])
    s = TARGET_SPAN / span

    # CAD -> Godot body: translate CG to origin, rotate 180 deg about Y, scale.
    M = np.eye(4)
    M[:3, 3] = -cg
    R = np.diag([-1.0, 1.0, -1.0, 1.0])
    S = np.diag([s, s, s, 1.0])
    X = S @ R @ M

    scene = trimesh.Scene()
    names = {}
    for name, m in parts.items():
        m = m.copy()
        m.apply_transform(X)
        node = name.replace(" ", "_").replace("_Default", "")
        names[name] = node
        scene.add_geometry(m, node_name=node, geom_name=node)
    scene.export(os.path.join(out_dir, "drone.glb"))

    def centre(name):
        b = parts[name].copy()
        b.apply_transform(X)
        return b.bounds.mean(0)

    a = air.copy()
    a.apply_transform(X)
    va = a.vertices
    tail = va[np.abs(va[:, 0]) < 0.3]
    prop_hub = [0.0, float(tail[tail[:, 2].argmax(), 1]), float(tail[:, 2].max())]   # aft-most point on the centreline
    tips = [va[va[:, 0].argmin()], va[va[:, 0].argmax()]]
    info = {
        "source": os.path.basename(step) + " (SolidWorks 2011 STEP, provided by the user): MQ-1 Predator assembly",
        "scale": float(s),
        "span_m": float(np.ptp(va[:, 0])),
        "length_m": float(np.ptp(va[:, 2])),
        "triangles": int(sum(len(m.faces) for m in parts.values())),
        "cg_note": "origin = estimated CG (30 % chord, fuselage centreline)",
        "sensor_ball": [float(x) for x in centre("MTS Ball_Default")],
        "prop_hub": prop_hub,
        "wing_tip_left": [float(x) for x in tips[0]],
        "wing_tip_right": [float(x) for x in tips[1]],
        "tail_low": [float(x) for x in va[va[:, 1].argmin()]],
        "parts": sorted(names.values()),
    }
    json.dump(info, open(os.path.join(out_dir, "drone.json"), "w"), indent=1)
    print(json.dumps({k: info[k] for k in ("scale", "span_m", "length_m", "triangles", "sensor_ball", "prop_hub")}, indent=1))


if __name__ == "__main__":
    main()
