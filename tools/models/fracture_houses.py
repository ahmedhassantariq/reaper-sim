"""Pre-fracture the town house models for destruction (Reaper Sim).

Run headless:  blender -b --python tools/models/fracture_houses.py -- [probe]
Voronoi fracture implemented here with bmesh (the same method as Blender's
Cell Fracture add-on, which isn't installed): each seed point's cell is the
building clipped by the bisector planes to its neighbouring seeds, every cut
capped with the interior material. Reads assets/models/house/houses.glb, writes
assets/models/house/fractured/<shape>.glb: one mesh per chunk (named
chunk_###), original UVs/material on the outside, a second "interior"
material on the cut faces (raw mud brick / concrete core).
"""
import bpy, bmesh, sys, os, json, math, random
from mathutils import Vector

ROOT = "D:/drone"
SRC = ROOT + "/assets/models/house/houses.glb"
OUT = ROOT + "/assets/models/house/fractured"
args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
PROBE = "probe" in args

bpy.ops.wm.read_homefile(use_empty=True)
bpy.ops.import_scene.gltf(filepath=SRC)
meshes = [o for o in bpy.data.objects if o.type == "MESH"]
info = {}
for o in meshes:
    bm = bmesh.new()
    bm.from_mesh(o.data)
    nm = sum(1 for e in bm.edges if not e.is_manifold)
    bnd = sum(1 for e in bm.edges if e.is_boundary)
    info[o.name] = {"tris": sum(len(p.vertices) - 2 for p in o.data.polygons), "non_manifold_edges": nm, "boundary_edges": bnd,
        "dims": [round(x, 2) for x in o.dimensions], "mats": [m.name for m in o.data.materials if m]}
    bm.free()
print("HOUSES", json.dumps(info))
if PROBE:
    sys.exit(0)

def voronoi_fracture(obj, seeds, interior_index, neighbours=14):
    """Split obj into Voronoi cells around `seeds` (world points). Returns
    the new chunk objects (one per connected island), origins at their
    centres. Each cell: copy the mesh, clip by the bisector plane to each of
    the nearest other seeds (keeping the side toward its own seed), cap the
    cut with faces of the interior material."""
    out = []
    mw = obj.matrix_world
    inv = mw.inverted()
    loc_seeds = [inv @ p for p in seeds]
    for i, si in enumerate(loc_seeds):
        bm = bmesh.new()
        bm.from_mesh(obj.data)
        others = sorted((p for k, p in enumerate(loc_seeds) if k != i), key=lambda p: (p - si).length)[:neighbours]
        for sj in others:
            n = (sj - si).normalized()
            mid = (si + sj) * 0.5
            geom = bm.verts[:] + bm.edges[:] + bm.faces[:]
            res = bmesh.ops.bisect_plane(bm, geom=geom, plane_co=mid, plane_no=n, clear_outer=True, dist=1e-5)
            cut_edges = [e for e in res["geom_cut"] if isinstance(e, bmesh.types.BMEdge)]
            if cut_edges:
                filled = bmesh.ops.holes_fill(bm, edges=cut_edges, sides=0)
                for f in filled["faces"]:
                    f.material_index = interior_index
            if not bm.faces:
                break
        if len(bm.faces) < 4:
            bm.free()
            continue
        bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
        # One object per connected island (a cell can cut two separate walls).
        islands = []
        seen = set()
        for f in bm.faces:
            if f.index in seen:
                continue
            stack = [f]
            isl = []
            seen.add(f.index)
            while stack:
                g = stack.pop()
                isl.append(g)
                for e in g.edges:
                    for h in e.link_faces:
                        if h.index not in seen:
                            seen.add(h.index)
                            stack.append(h)
            islands.append(isl)
        bm.faces.ensure_lookup_table()
        for isl in islands:
            keep = set(isl)
            bm2 = bm.copy()
            bm2.faces.ensure_lookup_table()
            drop = [bm2.faces[f.index] for f in bm.faces if f not in keep]
            bmesh.ops.delete(bm2, geom=drop, context="FACES")
            if len(bm2.faces) < 4:
                bm2.free()
                continue
            me = bpy.data.meshes.new("cell")
            bm2.to_mesh(me)
            bm2.free()
            for m in obj.data.materials:
                me.materials.append(m)
            ob = bpy.data.objects.new("cell", me)
            bpy.context.scene.collection.objects.link(ob)
            ob.matrix_world = mw
            # Origin at the chunk's centre (rigid bodies rotate about it).
            c = sum((v.co for v in me.vertices), Vector()) / max(len(me.vertices), 1)
            me.transform(__import__("mathutils").Matrix.Translation(-c))
            ob.location = mw @ c
            out.append(ob)
        bm.free()
    return out


# ---------------------------------------------------------------- fracture ---
# The models are single-sided shells (every edge a boundary). Cell Fracture
# needs closed solids, so: weld, give the walls/roofs thickness (mud brick
# walls ~0.35 m, an estimate), then fracture with Voronoi cells whose seed
# points are scattered through the building (more, smaller chunks toward the
# top, where blast and fall break things up more).
WALL_T = 0.35
DENSITY = {"desert": 1600.0, "concrete": 2300.0}   # kg/m^3: adobe, concrete (approx.)
MIN_DIM = 0.35          # m: smaller bits are dust (the effect, not rigid bodies)
MAX_HULL_PTS = 24       # collision hull points per chunk (Jolt convex hulls)
os.makedirs(OUT, exist_ok=True)
interior = bpy.data.materials.new("Interior")
interior.use_nodes = True
interior.node_tree.nodes["Principled BSDF"].inputs["Base Color"].default_value = (0.42, 0.33, 0.24, 1.0)
summary = {}
random.seed(7)
shapes = sorted({o.name.split("_")[0] for o in meshes})
for shape in shapes:
    src = bpy.data.objects[shape + "_desert"]
    for o in bpy.context.scene.objects:
        o.select_set(False)
    house = src.copy()
    house.data = src.data.copy()
    house.name = shape + "_solid"
    bpy.context.scene.collection.objects.link(house)
    bpy.context.view_layer.objects.active = house
    house.select_set(True)
    bm = bmesh.new()
    bm.from_mesh(house.data)
    bmesh.ops.remove_doubles(bm, verts=bm.verts, dist=0.01)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    bm.to_mesh(house.data)
    bm.free()
    sol = house.modifiers.new("Solidify", "SOLIDIFY")
    sol.thickness = WALL_T
    sol.offset = -1.0
    sol.use_even_offset = False   # even thickness spikes vertices out at the model's bad corners
    sol.use_rim = True
    bpy.ops.object.modifier_apply(modifier="Solidify")
    house.data.materials.append(interior)
    # Seed points: random in the bounding box, biased upward.
    lo = Vector([min((house.matrix_world @ v.co)[i] for v in house.data.vertices) for i in range(3)])
    hi = Vector([max((house.matrix_world @ v.co)[i] for v in house.data.vertices) for i in range(3)])
    # 24-40 seeds: enough to read as a collapse at sensor range while a
    # 500-lb class hit on a row of houses stays a few hundred rigid bodies.
    n_pts = int(max(24, min(40, (hi - lo).x * (hi - lo).y * (hi - lo).z * 0.12)))
    pts = []
    for k in range(n_pts):
        u = random.random() ** 0.7
        pts.append(Vector((lo.x + random.random() * (hi.x - lo.x), lo.y + random.random() * (hi.y - lo.y), lo.z + u * (hi.z - lo.z))))
    chunks = voronoi_fracture(house, pts, len(house.data.materials) - 1)
    # Drop dust-sized bits; record volume (mass) per chunk.
    keep = []
    for c in chunks:
        if max(c.dimensions) < MIN_DIM:
            bpy.data.objects.remove(c, do_unlink=True)
            continue
        keep.append(c)
    data = []
    for i, c in enumerate(keep):
        c.name = "chunk_%03d" % i
        bm = bmesh.new()
        bm.from_mesh(c.data)
        vol = abs(bm.calc_volume(signed=True))
        bm.free()
        # A few chunks of the welded-but-imperfect source aren't watertight
        # and report nonsense volumes: cap at 60 % of the bounding box.
        d = c.dimensions
        vol = min(vol, d.x * d.y * d.z * 0.6)
        # Collision hull, precomputed here (computing ~1,000 hulls in Godot
        # at the moment of impact froze the game for seconds). Godot axes:
        # glTF export maps Blender (x, y, z) -> (x, z, -y).
        bmh = bmesh.new()
        bmh.from_mesh(c.data)
        hull = bmesh.ops.convex_hull(bmh, input=bmh.verts)
        hv = [v for v in hull["geom"] if isinstance(v, bmesh.types.BMVert)] or list(bmh.verts)
        pts = [v.co.copy() for v in hv]
        if len(pts) > MAX_HULL_PTS:
            # Keep the extremes along a spread of directions.
            dirs = [Vector((math.cos(a) * math.sin(b), math.sin(a) * math.sin(b), math.cos(b)))
                    for a in [i * math.tau / 6 for i in range(6)] for b in (0.5, 1.57, 2.64)] + [Vector((0, 0, 1)), Vector((0, 0, -1))]
            keep_pts = []
            for d in dirs:
                best = max(pts, key=lambda p: p.dot(d))
                if all((best - q).length > 1e-4 for q in keep_pts):
                    keep_pts.append(best)
            pts = keep_pts[:MAX_HULL_PTS]
        bmh.free()
        data.append({"name": c.name, "centre": [round(v, 3) for v in c.location], "volume_m3": round(vol, 4),
            "tris": sum(len(p.vertices) - 2 for p in c.data.polygons),
            "hull": [[round(p.x, 3), round(p.z, 3), round(-p.y, 3)] for p in pts]})
    # Export the chunks only.
    for o in bpy.context.scene.objects:
        o.select_set(o in keep)
    path = os.path.join(OUT, shape + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_apply=True, export_yup=True,
        export_image_format="NONE")   # Godot reuses the house texture (UVs kept)
    summary[shape] = {"chunks": len(keep), "seeds": n_pts, "tris": sum(d["tris"] for d in data),
        "volume_m3": round(sum(d["volume_m3"] for d in data), 2), "bytes": os.path.getsize(path), "chunk_data": data}
    for o in keep + [house]:
        bpy.data.objects.remove(o, do_unlink=True)
meta = {"wall_thickness_m": WALL_T, "density_kg_m3": DENSITY, "min_chunk_m": MIN_DIM,
    "note": "Godot axes after glTF export: chunk centres are Blender (x, y, z) -> Godot (x, z, -y)", "shapes": summary}
json.dump(meta, open(os.path.join(OUT, "fractured.json"), "w"), indent=1)
print("FRACTURED", json.dumps({k: {kk: vv for kk, vv in v.items() if kk != "chunk_data"} for k, v in summary.items()}))
