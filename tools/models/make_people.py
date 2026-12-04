"""People for Reaper Sim, built with MakeHuman (MPFB 2) inside Blender.

Run in a Blender that has the MPFB extension and its asset packs (clothes,
skins, hair, proxy741), e.g. from the Scripting tab or through the
blender-mcp socket. Works in a scene called "ReaperHumans" (created if
missing); it never saves the .blend. Writes assets/models/people/
person_<variant>.glb + people.json. Animations come from people_anim.py.

Choices (for sensor range: a person is <= ~30 px tall even at 0.5 deg FOV):
  - 741-vertex proxy body, clothes decimated to 35 %, hair to 50 %
  - textures downscaled to 512 px
  - game_engine rig (53 bones), walk / idle / down actions authored in code
  - adults only; MakeHuman's wardrobe is Western casual/work clothing
"""
import bpy, importlib, os, json, math
B = "bl_ext.blender_org.mpfb.services."
HS = importlib.import_module(B + "humanservice").HumanService
LS = importlib.import_module(B + "locationservice").LocationService
TS = importlib.import_module(B + "targetservice").TargetService
UD = LS.get_user_data()
OUT = "D:/drone/assets/models/people"
ANIM = os.path.join(os.path.dirname(os.path.abspath(__file__)) if "__file__" in globals() else "D:/drone/tools/models", "people_anim.py")
os.makedirs(OUT, exist_ok=True)

VARIANTS = [
    # name, gender, age, weight, muscle, height, clothes, skin, hair
    ("man_work", 1.0, 0.45, 0.5, 0.6, 0.5, ["male_worksuit01", "shoes01"], "middleage_african_male", "short02"),
    ("man_casual_a", 1.0, 0.30, 0.45, 0.5, 0.55, ["male_casualsuit02", "shoes02"], "young_caucasian_male", "short01"),
    ("man_casual_b", 1.0, 0.55, 0.6, 0.45, 0.45, ["male_casualsuit04", "shoes03"], "middleage_caucasian_male", "short03"),
    ("man_old", 1.0, 0.85, 0.5, 0.35, 0.4, ["male_casualsuit06", "shoes04"], "old_caucasian_male", "short04"),
    ("woman_a", 0.0, 0.35, 0.5, 0.45, 0.45, ["female_casualsuit01", "shoes05"], "young_african_female", "ponytail01"),
    ("woman_b", 0.0, 0.55, 0.55, 0.4, 0.4, ["female_casualsuit02", "shoes06"], "middleage_caucasian_female", "bob02"),
]
DECIMATE = {"Clothes": 0.35, "Hair": 0.5}


def mhfile(kind, name, ext):
    d = os.path.join(UD, kind, name)
    return os.path.join(d, [x for x in os.listdir(d) if x.endswith(ext)][0])


def simple_material(obj, alpha_clip=False):
    """Replace MPFB's node materials with a plain Principled + the diffuse
    texture, which the glTF exporter understands."""
    img = None
    for slot in obj.material_slots:
        m = slot.material
        if not (m and m.use_nodes):
            continue
        for n in m.node_tree.nodes:
            if n.type == "TEX_IMAGE" and n.image:
                nm = n.image.name.lower()
                if not any(k in nm for k in ("normal", "bump", "rough", "spec", "ao", "displ")):
                    img = n.image
                    break
        if img:
            break
    mat = bpy.data.materials.new(obj.name + "_mat")
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    bsdf.inputs["Roughness"].default_value = 0.85
    if img:
        # Sensor range: a person is <= ~30 px tall even at 0.5 deg FOV, so
        # 512 px textures are plenty (the MakeHuman originals are 2-4K).
        small = bpy.data.images.get(img.name + "_512")
        if small is None:
            small = img.copy()
            small.name = img.name + "_512"
            w, h = small.size
            f = 512.0 / max(w, h, 1)
            if f < 1.0:
                small.scale(max(int(w * f), 1), max(int(h * f), 1))
            small.pack()
        img = small
        tex = mat.node_tree.nodes.new("ShaderNodeTexImage")
        tex.image = img
        mat.node_tree.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])
        if alpha_clip:
            mat.node_tree.links.new(tex.outputs["Alpha"], bsdf.inputs["Alpha"])
            try:
                mat.blend_method = "CLIP"
            except Exception:
                pass
    obj.data.materials.clear()
    obj.data.materials.append(mat)
    return img.name if img else None


sc = bpy.data.scenes.get("ReaperHumans") or bpy.data.scenes.new("ReaperHumans")
bpy.context.window.scene = sc
if "PrevCam" not in sc.objects:
    _cam = bpy.data.objects.new("PrevCam", bpy.data.cameras.new("PrevCam"))
    sc.collection.objects.link(_cam)
    sc.camera = _cam
    _sun = bpy.data.objects.new("PrevSun", bpy.data.lights.new("PrevSun", "SUN"))
    sc.collection.objects.link(_sun)
    _sun.rotation_euler = (math.radians(50), 0, math.radians(30))
report = {}
for (name, gender, age, weight, muscle, height, clothes, skin, hair) in VARIANTS:
    for o in list(sc.objects):
        if o.name not in ("PrevCam", "PrevSun"):
            bpy.data.objects.remove(o, do_unlink=True)
    macro = TS.get_default_macro_info_dict()
    macro.update({"gender": gender, "age": age, "weight": weight, "muscle": muscle, "height": height})
    basemesh = HS.create_human(macro_detail_dict=macro, scale=0.1)
    HS.add_builtin_rig(basemesh, "game_engine")
    HS.add_mhclo_asset(mhfile("proxymeshes", "proxy741", ".proxy"), basemesh, asset_type="Proxymeshes", subdiv_levels=0)
    for c in clothes:
        HS.add_mhclo_asset(mhfile("clothes", c, ".mhclo"), basemesh, asset_type="Clothes", subdiv_levels=0)
    HS.add_mhclo_asset(mhfile("hair", hair, ".mhclo"), basemesh, asset_type="Hair", subdiv_levels=0)
    proxy = [o for o in sc.objects if o.name.endswith("proxy741")][0]
    HS.set_character_skin(mhfile("skins", skin, ".mhmat"), basemesh, bodyproxy=proxy, skin_type="MAKESKIN")
    arm = [o for o in sc.objects if o.type == "ARMATURE"][0]
    # Animations (same generator as the prototype).
    exec(open(ANIM, encoding="utf-8").read(), {"__name__": "anim"})
    # Export set: rig + proxy body + clothes + hair, not the 13k basemesh.
    tris = 0
    bpy.ops.object.select_all(action="DESELECT")
    arm.select_set(True)
    for o in sc.objects:
        if o.type != "MESH" or o is basemesh:
            continue
        kind = "Hair" if o.name.endswith(hair) else ("Clothes" if any(o.name.endswith(c) for c in clothes) else "Body")
        simple_material(o, alpha_clip=(kind == "Hair"))
        if kind in DECIMATE:
            md = o.modifiers.new("Decimate", "DECIMATE")
            md.ratio = DECIMATE[kind]
            bpy.context.view_layer.objects.active = o
            while o.modifiers.find("Decimate") > 0:
                bpy.ops.object.modifier_move_up(modifier="Decimate")
        o.select_set(True)
        ev = o.evaluated_get(bpy.context.evaluated_depsgraph_get())
        m = ev.to_mesh()
        tris += sum(len(p.vertices) - 2 for p in m.polygons)
        ev.to_mesh_clear()
    bpy.context.view_layer.objects.active = arm
    path = os.path.join(OUT, "person_%s.glb" % name)
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", use_selection=True, export_apply=True,
        export_animations=True, export_animation_mode="ACTIONS", export_skins=True, export_yup=True)
    # Preview render (front, 3/4) for the record.
    cam = sc.objects["PrevCam"]
    cam.location = (2.6, -3.6, 1.0)
    cam.rotation_euler = (math.radians(88), 0, math.radians(36))
    basemesh.hide_render = True
    arm.animation_data.action = bpy.data.actions["idle"]
    sc.frame_set(1)
    sc.render.filepath = ros.path.join(OUT, "_preview_%s.png") % name
    bpy.ops.render.render(write_still=True, scene=sc.name)
    report[name] = {"tris": tris, "bytes": os.path.getsize(path), "height_m": round(max((arm.matrix_world @ b.tail_local).z for b in arm.data.bones), 2)}
json.dump({"variants": report, "source": "MakeHuman (MPFB 2) via tools/models/make_people.py; CC0 base mesh/assets per MakeHuman license",
    "animations": ["walk", "idle", "down"], "walk_speed_mps": 1.36, "forward": "-Y in Blender = +Z in Godot"},
    open(os.path.join(OUT, "people.json"), "w"), indent=1)
print(report)
