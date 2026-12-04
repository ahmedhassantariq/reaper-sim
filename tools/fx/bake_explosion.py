"""Explosion for Reaper Sim: a Mantaflow fire + smoke simulation in Blender,
rendered to flipbooks for the game (visible + thermal, three look-down
angles) and to a side view for checking against the user's reference
footage (docs/240092_medium.mp4, docs/240684_medium.mp4).

Run headless (Blender 5.2; never touches an open .blend):
  blender -b --python tools/fx/bake_explosion.py -- sim <cache_dir> [res] [noise]
  blender -b --python tools/fx/bake_explosion.py -- render <cache_dir> <view> <pass> [size] [first] [last] [step]
      view: side | el20 | el45 | el70      pass: vis | ir
Then:  python -P tools/fx/pack_flipbook.py <cache_dir> assets/fx

What the references show (both clips, ~8 s), and how the set-up gets there:
  0-0.2 s  a small white-hot dome flash on the ground
           -> a 3 m source near the ground emits fuel and heat for 0.125 s
              with an outward velocity, so the burning gas balloons out
  0.2-1 s  a billowing fireball, yellow-white core, orange edges, dark
           outer billows; a low surge races along the ground
           -> fuel-rich combustion with strong flame vorticity (cauliflower
              billows); a ground ring throws dark smoke outward
  1-2 s    the fire quenches, dense jet-black smoke takes over
           -> burning rate tuned so the flame lives ~1 s; burnt fuel makes
              near-black smoke (flame_smoke, flame_smoke_color)
  2-5 s    a turbulent black column rises and leans
           -> heat buoyancy + vorticity; adaptive domain 100 x 100 x 130 m
  5-8 s    thins to grey haze
           -> logarithmic smoke dissolve
All values are ESTIMATES tuned to match the footage, not weapons-effects
data (CLAUDE.md: weapons are gameplay abstractions). Real HE ground bursts
seen through targeting pods are mostly flash + grey-brown dust; the user
chose the fuel-rich film look.
"""
import bpy, sys, os, math, json

args = sys.argv[sys.argv.index("--") + 1:] if "--" in sys.argv else []
MODE = args[0] if args else "sim"
CACHE = args[1] if len(args) > 1 else "C:/tmp/reaper_fx_cache"
FPS = 24
FRAMES = 192                      # 8 s
DOMAIN = (100.0, 100.0, 130.0)    # x, y, height (m); ground at z = 0

os.makedirs(CACHE, exist_ok=True)
cfg_path = os.path.join(CACHE, "sim.json")
if MODE == "sim":
    RES = int(args[2]) if len(args) > 2 else 128
    NOISE = int(args[3]) if len(args) > 3 else 2
    json.dump({"res": RES, "noise": NOISE}, open(cfg_path, "w"))
else:
    cfg = json.load(open(cfg_path))
    RES, NOISE = cfg["res"], cfg["noise"]

BLEND = os.path.join(CACHE, "explosion.blend")
if MODE == "render":
    # Render from the saved bake. Rebuilding the scene and setting domain
    # properties frees an existing cache (Blender invalidates it on any
    # domain change), which silently deleted the first test bake.
    bpy.ops.wm.open_mainfile(filepath=BLEND)
else:
    bpy.ops.wm.read_homefile(use_empty=True)
sc = bpy.context.scene
sc.render.fps = FPS
sc.frame_start = 1
sc.frame_end = FRAMES


def keyframes(owner, values_by_frame):
    """Constant-interpolated keys: {frame: {prop: value}}."""
    for f, vals in values_by_frame.items():
        for p, v in vals.items():
            setattr(owner, p, v)
            owner.keyframe_insert(p, frame=f)


def all_fcurves(idblock):
    ad = idblock.animation_data
    if not (ad and ad.action):
        return []
    act = ad.action
    if hasattr(act, "fcurves"):
        try:
            return list(act.fcurves)
        except Exception:
            pass
    out = []
    for layer in getattr(act, "layers", []):
        for strip in layer.strips:
            for bag in strip.channelbags:
                out += list(bag.fcurves)
    return out


if MODE == "sim":
    # Buoyancy: Blender clamps alpha/beta to +-5 (asking for more is silently
    # cut). Measured at this 100 m scale: beta 0 vs 5, and even scene or
    # domain gravity x10, change the rise of the cloud's mass by < 10 %;
    # the footage's look comes from resolution and lighting, not more lift.
    # --- domain
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=(0, 0, DOMAIN[2] / 2))
    dom = bpy.context.active_object
    dom.name = "Domain"
    dom.scale = DOMAIN
    bpy.ops.object.transform_apply(scale=True)
    m = dom.modifiers.new("Fluid", "FLUID")
    m.fluid_type = "DOMAIN"
    ds = m.domain_settings
    ds.domain_type = "GAS"
    ds.resolution_max = RES
    ds.cache_directory = CACHE
    ds.cache_type = "ALL"
    ds.cache_frame_start = 1
    ds.cache_frame_end = FRAMES
    ds.use_adaptive_domain = True          # only the cells with gas are simulated
    ds.adapt_threshold = 0.005
    ds.adapt_margin = 6
    ds.vorticity = 0.35
    ds.alpha = 2.0                          # density buoyancy: the hot sooty cloud keeps climbing as a column
    ds.beta = 5.0                           # heat buoyancy: the fireball climbs into billows, then a column
    ds.burning_rate = 0.18                  # flame lives ~1-1.5 s
    ds.flame_smoke = 6.0                    # burnt fuel -> lots of smoke...
    ds.flame_smoke_color = (0.11, 0.10, 0.095)    # ...near black (fuel-rich film look); light still shapes it
    ds.flame_vorticity = 0.6                # cauliflower billows in the fireball
    ds.flame_ignition = 1.1
    ds.flame_max_temp = 6.0
    ds.use_dissolve_smoke = True
    ds.use_dissolve_smoke_log = True
    ds.dissolve_speed = 160                 # frames: thins over the last 3-4 s (log dissolve)
    # Mantaflow at 100 m scale behaves like slow motion (the rise and spread
    # of a 1 m cell grid); running its clock 1.8x matches the footage's pace.
    ds.time_scale = 2.0
    ds.cfl_condition = 4.0
    ds.timesteps_max = 6
    ds.timesteps_min = 1
    for side in ("use_collision_border_front", "use_collision_border_back", "use_collision_border_right",
                 "use_collision_border_left", "use_collision_border_top"):
        if hasattr(ds, side):
            setattr(ds, side, False)
    if hasattr(ds, "use_collision_border_bottom"):
        ds.use_collision_border_bottom = True
    # Tuning experiments: FX_OVERRIDE='{"beta": 50}' sets domain properties.
    for k, v in json.loads(os.environ.get("FX_OVERRIDE", "{}")).items():
        setattr(ds, k, v)
    if NOISE > 1:
        ds.use_noise = True
        ds.noise_scale = NOISE
        ds.noise_strength = 1.4
        ds.noise_pos_scale = 2.0
        ds.noise_time_anim = 0.25

    # --- blast source: fuel + heat, thrown outward
    bpy.ops.mesh.primitive_uv_sphere_add(radius=5.5, location=(0, 0, 5.0), segments=24, ring_count=12)
    src = bpy.context.active_object
    src.name = "Source"
    src.hide_render = True
    fm = src.modifiers.new("Fluid", "FLUID")
    fm.fluid_type = "FLOW"
    fs = fm.flow_settings
    fs.flow_type = "BOTH"
    fs.flow_behavior = "INFLOW"
    fs.flow_source = "MESH"
    fs.surface_distance = 1.5
    fs.use_initial_velocity = True
    fs.velocity_coord = (0.0, 0.0, 26.0)      # the blast vents upward off the ground
    fs.smoke_color = (0.06, 0.055, 0.05)
    keyframes(fs, {
        1: {"fuel_amount": 10.0, "density": 0.1, "temperature": 9.0, "velocity_normal": 45.0},
        6: {"fuel_amount": 0.0, "density": 0.0, "temperature": 0.0, "velocity_normal": 0.0},
    })

    # --- base surge: dark smoke and dust thrown along the ground
    bpy.ops.mesh.primitive_torus_add(major_radius=5.0, minor_radius=1.0, location=(0, 0, 0.7))
    ring = bpy.context.active_object
    ring.name = "Surge"
    ring.hide_render = True
    rm = ring.modifiers.new("Fluid", "FLUID")
    rm.fluid_type = "FLOW"
    rs = rm.flow_settings
    rs.flow_type = "SMOKE"
    rs.flow_behavior = "INFLOW"
    rs.flow_source = "MESH"
    rs.surface_distance = 1.0
    rs.use_initial_velocity = True
    rs.smoke_color = (0.06, 0.055, 0.05)
    keyframes(rs, {
        2: {"density": 1.0, "temperature": 0.8, "velocity_normal": 30.0},
        5: {"density": 0.0, "temperature": 0.0, "velocity_normal": 0.0},
    })
    for ob in (src, ring):
        for fc in all_fcurves(ob):
            for kp in fc.keyframe_points:
                kp.interpolation = "CONSTANT"

    # --- burning fragments: emissive bits on ballistic arcs (rendered, not simulated as gas)
    bpy.ops.mesh.primitive_ico_sphere_add(radius=0.5, location=(0, 0, 1.5), subdivisions=1)
    emitter = bpy.context.active_object
    emitter.name = "Fragments"
    emitter.hide_render = True
    psys_mod = emitter.modifiers.new("Frag", "PARTICLE_SYSTEM")
    ps = psys_mod.particle_system.settings
    ps.count = 70
    ps.frame_start = 2
    ps.frame_end = 3
    ps.lifetime = 60
    ps.lifetime_random = 0.6
    ps.emit_from = "FACE"
    ps.normal_factor = 28.0
    ps.factor_random = 22.0
    ps.object_align_factor = (0.0, 0.0, 14.0)
    ps.mass = 1.0
    ps.drag_factor = 0.15
    ps.render_type = "OBJECT"
    bpy.ops.mesh.primitive_ico_sphere_add(radius=0.18, location=(0, 0, -50), subdivisions=1)
    frag = bpy.context.active_object
    frag.name = "Fragment"
    ps.instance_object = frag
    ps.particle_size = 1.0
    ps.size_random = 0.6
    fmat = bpy.data.materials.new("Fragment")
    fmat.use_nodes = True
    fnt = fmat.node_tree
    for n in list(fnt.nodes):
        fnt.nodes.remove(n)
    fo = fnt.nodes.new("ShaderNodeOutputMaterial")
    fe = fnt.nodes.new("ShaderNodeEmission")
    fe.inputs["Color"].default_value = (1.0, 0.45, 0.12, 1)
    fe.inputs["Strength"].default_value = 60.0
    fnt.links.new(fe.outputs[0], fo.inputs["Surface"])
    frag.data.materials.append(fmat)


else:
    dom = bpy.data.objects["Domain"]
    frag = bpy.data.objects["Fragment"]
    emitter = bpy.data.objects["Fragments"]

if MODE == "sim":
    sc.frame_set(1)
    for o in sc.objects:
        o.select_set(False)
    bpy.context.view_layer.objects.active = dom
    dom.select_set(True)
    print("BAKE start res", RES, "noise", NOISE, flush=True)
    bpy.ops.fluid.bake_all()
    print("BAKE done", flush=True)
    bpy.ops.wm.save_as_mainfile(filepath=BLEND)
    sys.exit(0)

# ======================================================================= render
VIEW = args[2]
PASS = args[3]
SIZE = int(args[4]) if len(args) > 4 else 384
FIRST = int(args[5]) if len(args) > 5 else 1
LAST = int(args[6]) if len(args) > 6 else FRAMES
STEP = int(args[7]) if len(args) > 7 else 1


def volume_material(name, thermal):
    mat = bpy.data.materials.new(name)
    mat.use_nodes = True
    nt = mat.node_tree
    for n in list(nt.nodes):
        nt.nodes.remove(n)
    outn = nt.nodes.new("ShaderNodeOutputMaterial")
    dens = nt.nodes.new("ShaderNodeAttribute"); dens.attribute_name = "density"
    flame = nt.nodes.new("ShaderNodeAttribute"); flame.attribute_name = "flame"
    temp = nt.nodes.new("ShaderNodeAttribute"); temp.attribute_name = "temperature"
    col = nt.nodes.new("ShaderNodeAttribute"); col.attribute_name = "color"
    # Soot opacity over time. The sim's dissolve thins the smoke too slowly:
    # the references go from jet-black (1.5-3 s) to grey haze (5-7 s) to
    # nearly gone (8 s). A keyframed multiplier on the smoke density does
    # that at render time, without re-baking (frames at 24 fps).
    soot = nt.nodes.new("ShaderNodeValue")
    for f, k in ((1, 1.0), (60, 1.0), (96, 0.55), (132, 0.28), (168, 0.14), (192, 0.08)):
        soot.outputs[0].default_value = k
        soot.outputs[0].keyframe_insert("default_value", frame=f)
    soot_k = soot.outputs[0]

    def math_node(op, a, b):
        n = nt.nodes.new("ShaderNodeMath"); n.operation = op
        if isinstance(a, float):
            n.inputs[0].default_value = a
        else:
            nt.links.new(a, n.inputs[0])
        if isinstance(b, float):
            n.inputs[1].default_value = b
        else:
            nt.links.new(b, n.inputs[1])
        return n.outputs[0]

    if not thermal:
        pv = nt.nodes.new("ShaderNodeVolumePrincipled")
        # Soot: the smoke colour attribute (near black), dense and absorbing.
        nt.links.new(col.outputs["Color"], pv.inputs["Color"])
        pv.inputs["Absorption Color"].default_value = (0.0, 0.0, 0.0, 1)
        # Flame is opaque too (a fireball is a dense glowing gas, not a
        # translucent glow): density = soot + burning gas.
        nt.links.new(math_node("ADD", math_node("MULTIPLY", math_node("MULTIPLY", dens.outputs["Fac"], 7.0), soot_k),
                               math_node("MULTIPLY", flame.outputs["Fac"], 6.0)), pv.inputs["Density"])
        pv.inputs["Anisotropy"].default_value = 0.3
        # Flame: blackbody, hotter = whiter. Temperature attribute 0..~1+
        # mapped to ~900-2600 K; intensity strong enough to blow the core out.
        # Colour from the burn: thin flame ~900 K (deep orange), dense flame
        # ~1900 K (yellow); only the densest core blows out to white.
        nt.links.new(math_node("MULTIPLY", flame.outputs["Fac"], 1.6), pv.inputs["Blackbody Intensity"])
        nt.links.new(math_node("ADD", math_node("MULTIPLY", math_node("MINIMUM", flame.outputs["Fac"], 1.0), 1100.0), 1000.0), pv.inputs["Temperature"])
        nt.links.new(pv.outputs[0], outn.inputs["Volume"])
    else:
        # Thermal: radiance ~ temperature (+ flame); soot absorbs.
        em = nt.nodes.new("ShaderNodeEmission")
        em.inputs["Color"].default_value = (1, 1, 1, 1)
        heat = math_node("ADD", temp.outputs["Fac"], math_node("MULTIPLY", flame.outputs["Fac"], 2.0))
        nt.links.new(math_node("MULTIPLY", heat, 3.0), em.inputs["Strength"])
        ab = nt.nodes.new("ShaderNodeVolumeAbsorption")
        ab.inputs["Color"].default_value = (0, 0, 0, 1)
        nt.links.new(math_node("MULTIPLY", math_node("MULTIPLY", dens.outputs["Fac"], 10.0), soot_k), ab.inputs["Density"])
        sh = nt.nodes.new("ShaderNodeAddShader")
        nt.links.new(em.outputs[0], sh.inputs[0])
        nt.links.new(ab.outputs[0], sh.inputs[1])
        nt.links.new(sh.outputs[0], outn.inputs["Volume"])
    return mat


dom.data.materials.clear()
dom.data.materials.append(volume_material("Explosion_" + PASS, PASS == "ir"))
frag.hide_render = PASS == "ir"
emitter.show_instancer_for_render = False

# Camera. Look-down views are orthographic (the sensor at 5-10 km is nearly
# parallel projection), framed so the ground point sits at GROUND_V of the
# tile and the 130 m column fits. The side view mimics the reference clips:
# a camera near the ground, ~250 m away.
cam = bpy.data.objects.new("Cam", bpy.data.cameras.new("Cam"))
sc.collection.objects.link(cam)
sc.camera = cam
cam.data.clip_end = 2000.0
views = {"el20": 20.0, "el45": 45.0, "el70": 70.0}
ORTHO = 110.0      # m across the tile: el20 cloud reaches 73 m up, +-40 m wide; its near side projects ~30 m below the ground point at el45-70
GROUND_V = 0.72
meta = {}
if VIEW == "side":
    cam.data.type = "PERSP"
    cam.data.lens = 35.0
    cam.data.sensor_width = 36.0
    # Like the reference clips: ground near the bottom edge, ~170 m away.
    cam.location = (0, -170.0, 8.0)
    cam.rotation_euler = (math.radians(90 + 9.0), 0, 0)
    sc.render.resolution_x = SIZE * 16 // 9
    sc.render.resolution_y = SIZE
else:
    el = math.radians(views[VIEW])
    cam.data.type = "ORTHO"
    cam.data.ortho_scale = ORTHO
    # Ground point at GROUND_V down the frame: shift the look-at point up
    # along the image's vertical, which is (0, sin el, cos el) on the ground plane.
    up_world = (0.0, math.sin(el), math.cos(el))
    off = (GROUND_V - 0.5) * ORTHO
    target = (0.0, up_world[1] * off, up_world[2] * off)
    d = 600.0
    cam.location = (target[0], target[1] - d * math.cos(el), target[2] + d * math.sin(el))
    cam.rotation_euler = (math.pi / 2 - el, 0, 0)
    sc.render.resolution_x = SIZE
    sc.render.resolution_y = SIZE
    meta = {"view": VIEW, "elevation_deg": views[VIEW], "ortho_m": ORTHO, "ground_v": GROUND_V}

sun = bpy.data.objects.new("Sun", bpy.data.lights.new("Sun", "SUN"))
sc.collection.objects.link(sun)
sun.data.energy = 9.0
sun.data.angle = math.radians(1.0)
sun.rotation_euler = (math.radians(35), 0, math.radians(30))
sun.hide_render = PASS == "ir"
world = bpy.data.worlds.new("W")
sc.world = world
world.use_nodes = True
bg = world.node_tree.nodes["Background"]
bg.inputs["Color"].default_value = (0.55, 0.62, 0.72, 1)
bg.inputs["Strength"].default_value = 0.0 if PASS == "ir" else 0.8

sc.render.engine = "BLENDER_EEVEE"
for attr, val in (("volumetric_tile_size", "2"), ("volumetric_samples", 128), ("volumetric_end", 2000.0),
                  ("volumetric_ray_depth", 16), ("use_volumetric_shadows", True), ("volumetric_shadow_samples", 32),
                  ("taa_render_samples", 32), ("use_motion_blur", PASS == "vis"), ("motion_blur_shutter", 0.5)):
    if hasattr(sc.eevee, attr):
        try:
            setattr(sc.eevee, attr, val)
        except Exception as e:
            print("eevee", attr, e)
sc.render.film_transparent = True
sc.render.image_settings.file_format = "PNG"
sc.render.image_settings.color_mode = "RGBA"
sc.render.image_settings.color_depth = "8"
# Standard keeps the flame saturated (AgX desaturated it to pink); the
# flame intensity is set so only the densest core clips to white.
sc.view_settings.view_transform = "Standard"
sc.view_settings.look = "None"

out_dir = os.path.join(CACHE, "render", VIEW)
os.makedirs(out_dir, exist_ok=True)
if meta:
    json.dump(meta, open(os.path.join(out_dir, "view.json"), "w"))
for f in range(FIRST, LAST + 1, STEP):
    sc.frame_set(f)
    sc.render.filepath = os.path.join(out_dir, "%s_%03d.png" % (PASS, f))
    bpy.ops.render.render(write_still=True)
print("RENDER", VIEW, PASS, "done", flush=True)
