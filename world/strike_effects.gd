class_name StrikeEffects
extends Node3D
## What an impact does to the world (weapons are gameplay abstractions,
## CLAUDE.md; the numbers marked ESTIMATE are tuned for a believable picture,
## not weapons-effects data):
##   - fireball, base surge and dust: the Mantaflow bake (tools/fx/
##     bake_explosion.py) as an upright flipbook billboard, thermal twin in IR
##   - a buoyant plume that keeps rising and drifts with the sim's wind
##     (GPUParticles3D), hot at first in IR, cooling
##   - dirt and stones thrown ballistically
##   - a scorch mark with fresh heat decaying over minutes (IR)
##   - every model house inside the blast reach is swapped for its
##     pre-fractured chunks (tools/models/fracture_houses.py) as Jolt rigid
##     bodies, thrown with a speed falling off with distance; chunks too far
##     from the burst to be thrown start asleep, so whatever loses its support
##     falls, and the rest stands. A heightfield collision patch of the
##     terrain under the impact and boxes for neighbouring houses catch them.
##     No node per chunk (performance pass): the bodies live only in the
##     PhysicsServer, and a destroyed house is ONE mesh (all its chunks,
##     UV2.x = chunk index) whose vertex shader places each chunk from a
##     small transform texture written once per physics tick (current and
##     previous tick, blended by the interpolation fraction). A settled house
##     simply stops updating: it stays one mesh, so no merge step is needed.
##   - people react (PeopleManager.blast)

const FX := "res://assets/fx/"
## Held for the whole game: a Shader (and a ParticleProcessMaterial's
## generated shader) is freed and recompiled when its last user goes away,
## which put ~70 ms of compiles into every impact frame.
const EXPLOSION_SHADER := preload("res://render/explosion.gdshader")
const EXPLOSION_LEGACY_SHADER := preload("res://render/explosion_legacy.gdshader")
const PUFF_SHADER := preload("res://render/smoke_puff.gdshader")
const SCORCH_SHADER := preload("res://render/scorch.gdshader")
const SHOCK_SHADER := preload("res://render/shockwave.gdshader")
const SOUND_NEAR := preload("res://assets/sfx/explosion_near.wav")
const SOUND_FAR := preload("res://assets/sfx/explosion_far.wav")
## Shock visuals: the refraction shell is drawn while the overpressure is
## above SHOCK_VISIBLE_KPA, at full strength from SHOCK_FULL_KPA; ground dust
## is lifted where it exceeded DUST_LIFT_KPA. ESTIMATES (a few kPa is about
## where a shock stops being visible in footage; ~7 kPa breaks windows and
## lifts loose soil).
const SHOCK_VISIBLE_KPA := 2.0
const SHOCK_FULL_KPA := 40.0
const DUST_LIFT_KPA := 7.0
const FRACTURED := "res://assets/models/house/fractured/"
## Debris cost control (measured, CLAUDE.md "Strike performance"): each
## chunk is frozen (static) as soon as it has been still for DEBRIS_STILL_S,
## and at DEBRIS_FREEZE_S at the latest.
const DEBRIS_STILL_S := 1.0
const DEBRIS_STILL_V := 0.3         ## m/s and rad/s under which a chunk counts as still
const DEBRIS_FREEZE_S := 12.0
const TINY_CHUNK_M3 := 0.1          ## smaller chunks are not spawned (see _queue_chunks)
const SMALL_CHUNK_M3 := 0.4         ## smaller chunks don't collide with each other
const SPAWN_PER_FRAME := 60         ## chunks created per frame (spreads the impact's cost)
const GROUND_PATCH_M := 160.0
const GROUND_STEP_M := 4.0          ## the town pad is flat; 2 m cost 30 ms of ground_height() calls
## Collision layers (bit values): 1 ground patch, 2 big
## chunks, 4 small chunks. Every chunk masks only 1 | 2, so small-small
## pairs (most of the contacts in a rubble pile) are never tested.
const LAYER_BIG := 2
const LAYER_SMALL := 4

## Per weapon: fireball scale (1 = the 500-lb class bake), house reach (m),
## throw speed at 6 m (m/s), fresh ground heat time constant (s). ESTIMATES.
const KIND := {
	"HF": {"scale": 0.45, "reach": 6.0, "v6": 18.0, "heat_tau": 40.0, "plume": 0.4, "tnt_kg": 10.0},
	"GBU12": {"scale": 1.0, "reach": 15.0, "v6": 45.0, "heat_tau": 120.0, "plume": 1.0, "tnt_kg": 93.0},
	"GBU38": {"scale": 1.0, "reach": 15.0, "v6": 45.0, "heat_tau": 120.0, "plume": 1.0, "tnt_kg": 93.0},
	"GBU49": {"scale": 1.0, "reach": 15.0, "v6": 45.0, "heat_tau": 120.0, "plume": 1.0, "tnt_kg": 93.0},
	# A roadside bomb (missions: the director's blast action), ~20 kg: an estimate.
	"IED": {"scale": 0.55, "reach": 5.0, "v6": 20.0, "heat_tau": 60.0, "plume": 0.5, "tnt_kg": 20.0},
}

var world: Node3D
var town: TownBuilder
var people: PeopleManager
var traffic: TrafficManager       ## vehicles in reach are wrecked (TrafficManager.blast)
var wind_func: Callable           ## (pos) -> Vector3 world wind, m/s
var thermal: ThermalController
var _meta := {}
var _frac_meta := {}
var _views := {}                  ## "20"/"45"/"70" -> {vis, ir, flow} flipbook atlases (explosion.json views)
var _times: PackedFloat32Array    ## flipbook frame -> seconds after the burst
var _legacy := {}                 ## old flipbook textures, when the multi-angle bake isn't installed
var _puff: Texture2D
var _chunk_scenes := {}           ## shape -> PackedScene
var _shape_cache := {}            ## shape -> Array of {mesh, local, volume, hull}
var _inner_mats := {}
var _spawn_queue: Array = []      ## pending chunk spawns: [debris house, burst, v6, chunk index]
var _fireballs: Array = []        ## [ShaderMaterial, frame, MeshInstance3D]
var _houses_debris: Array = []    ## one Dictionary per destroyed house (see _debris_house)
var _shape_mesh := {}             ## shape -> ArrayMesh of all chunks (UV2.x = chunk index)
var _rigid_mats := {}             ## base material id -> RIGID variant (template, duplicated per house)
var debris_bodies := 0            ## chunk bodies created (perf log)
var debris_awake := 0             ## chunk bodies still simulated (perf log)
var debris_script_ms := 0.0       ## last tick's debris readback + upload time (perf log)
var _impact_frame := -1
var warm_turret: Node             ## SensorTurret: its camera is used for the shader warm-up (GcsScreen sets it)
var _warmed := false
var _keep: Array = []             ## warm-up materials kept alive (their shaders stay compiled)
var _rng := RandomNumberGenerator.new()
var events: Array = []            ## BDA records
var _scorches: Array = []         ## [ShaderMaterial, impact time]: heat age driven here
var _shocks: Array = []           ## {blast: Blast, shell: MeshInstance3D, ring: ShaderMaterial, lift, age}
var _flashes: Array = []          ## {light: OmniLight3D, age, peak}
## Who hears it: a Callable returning the listener's world position (the
## aircraft; GcsScreen sets it). Nothing on a real GCS is heard over the
## satellite link: the sound is a gameplay choice (CLAUDE.md, weapons).
var listener_func: Callable
## Delay the sound by the slant range / speed of sound (an observer at the
## aircraft). Off: heard as the explosion appears on the video.
var sound_delay_by_distance := false
var sound_volume_db := 0.0


func _ready() -> void:
	_rng.randomize()
	_meta = JSON.parse_string(FileAccess.get_file_as_string(FX + "explosion.json"))
	for v: Dictionary in _meta.get("views", []):
		var name := String(v.view)                      # el20 / el45 / el70
		_views[name.trim_prefix("el")] = {
			"vis": load(FX + "explosion_%s_vis.png" % name),
			"ir": load(FX + "explosion_%s_ir.png" % name),
			"flow": load(FX + "explosion_%s_flow.png" % name)}
	for t: float in _meta.get("times_s", []):
		_times.append(t)
	# Old single-angle flipbook (explosion.json without "views"): play it
	# with the legacy shader rather than the new one with no textures (that
	# drew a white square).
	if _views.is_empty() and ResourceLoader.exists(FX + "explosion_vis.png"):
		_legacy = {"vis": load(FX + "explosion_vis.png"), "ir": load(FX + "explosion_ir.png")}
		var nf := int(_meta.get("frames", 48))
		var fps := float(_meta.get("fps", 12.0))
		for i in nf:
			_times.append(i / fps)
	_puff = load(FX + "smoke_puff.png")
	if FileAccess.file_exists(FRACTURED + "fractured.json"):
		_frac_meta = JSON.parse_string(FileAccess.get_file_as_string(FRACTURED + "fractured.json"))
		# Load every fractured shape now: loading the .glb files at the
		# moment of impact cost ~30 ms of the impact frame.
		for shape: String in (_frac_meta.get("shapes", {}) as Dictionary).keys():
			_shape_data(shape)


func _now() -> float:
	return Time.get_ticks_msec() / 1000.0


func _air_value() -> float:
	if thermal and thermal.sky:
		return ThermalModel.to_unit(thermal.model.air_temp_c(thermal.sky.utc) + 273.15)
	return 0.55


## Main entry: a weapon of `kind` detonates at `pos` (ground point).
func impact(pos: Vector3, kind: String) -> Dictionary:
	var k: Dictionary = KIND.get(kind, KIND["GBU12"])
	var t0 := Time.get_ticks_usec()
	_fireball(pos, float(k.scale))
	_plume(pos, float(k.plume))
	_dirt(pos, float(k.scale))
	_scorch(pos, float(k.reach) * 0.55, float(k.heat_tau))
	_shock(pos, float(k.tnt_kg))
	_flash_light(pos, float(k.scale))
	_play_sound(pos, float(k.scale))
	var destroyed := _destroy_houses(pos, float(k.reach), float(k.v6))
	var wrecked: Array = traffic.blast(pos, float(k.reach)) if traffic else []
	var hit := {"casualties": 0, "knocked": 0}
	if people:
		hit = people.blast(pos, float(k.reach) * 0.9, destroyed, wrecked)
	_impact_frame = Engine.get_process_frames()
	var rec := {"kind": kind, "pos": pos, "houses": destroyed.size(), "vehicles": wrecked.size(), "casualties": hit.casualties, "knocked": hit.knocked,
		"time": _now(), "cpu_ms": (Time.get_ticks_usec() - t0) / 1000.0}
	events.append(rec)
	return rec


# ------------------------------------------------------------- fireball ---

func _fireball(pos: Vector3, s: float) -> void:
	# Tile size in metres: the bakes' orthographic framing (130 m at the
	# 500-lb class scale), scaled for smaller warheads.
	var vm: Dictionary = (_meta.views as Array)[0] if not (_meta.get("views", []) as Array).is_empty() else {}
	var size: float = float(vm.get("ortho_m", 130.0)) * s
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)                 # unit quad, scaled by the node (shader reads the scale)
	var mat := ShaderMaterial.new()
	if _views.is_empty():
		size = float(_meta.get("tile_m", 44.0)) * s
		mat.shader = EXPLOSION_LEGACY_SHADER
		mat.set_shader_parameter("atlas_vis", _legacy.get("vis"))
		mat.set_shader_parameter("atlas_ir", _legacy.get("ir"))
		mat.set_shader_parameter("ground_v", float(_meta.get("ground_v", 0.8)))
		mat.set_shader_parameter("push_m", size * 0.5)
	else:
		mat.shader = EXPLOSION_SHADER
	for k: String in _views:
		mat.set_shader_parameter("vis" + k, _views[k].vis)
		mat.set_shader_parameter("ir" + k, _views[k].ir)
		mat.set_shader_parameter("flow" + k, _views[k].flow)
	mat.set_shader_parameter("columns", int(_meta.columns))
	mat.set_shader_parameter("rows", int(_meta.rows))
	mat.set_shader_parameter("frames", int(_meta.frames))
	mat.set_shader_parameter("flow_max", float(_meta.get("flow_max", 0.12)))
	mat.set_shader_parameter("air_value", _air_value())
	if not _views.is_empty():
		mat.set_shader_parameter("ground_v", float(vm.get("ground_v", 0.82)))
		mat.set_shader_parameter("push_m", size * 0.35)
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.extra_cull_margin = size            # the shader moves the quad (billboard, push): don't cull it
	add_child(mi)
	mi.global_transform = Transform3D(Basis().scaled(Vector3.ONE * size), pos)
	# Time advances in _process, each step capped, so a hitch (first use of
	# a shader, the debris spawn) can't skip the fireball; shader TIME's
	# epoch isn't the engine clock (lesson 42).
	_fireballs.append([mat, 0.0, mi])


## Bake time (s) -> fractional flipbook frame (frames are not evenly spaced:
## every sim frame for 2 s, every second one after).
func _frame_at(t: float) -> float:
	var n := _times.size()
	if n == 0:
		return 0.0
	if t <= _times[0]:
		return 0.0
	for i in range(1, n):
		if t < _times[i]:
			return float(i - 1) + (t - _times[i - 1]) / maxf(_times[i] - _times[i - 1], 1e-4)
	return float(n - 1)


# ----------------------------------------------------------------- plume ---

## The long smoke column after the bake: starts as the flipbook fades
## (PLUME_START_S), where the baked column leaves off (~35-55 m up), soot
## black like the bake, rising slowly and drifting/leaning with the wind,
## and lingers for a minute and a half (estimate; real smoke from a burning
## strike site can last much longer).
const PLUME_START_S := 5.5


func _plume(pos: Vector3, s: float) -> void:
	var gp := GPUParticles3D.new()
	gp.amount = int(90 * maxf(s, 0.3))
	gp.lifetime = 90.0
	gp.one_shot = true
	gp.explosiveness = 0.75
	gp.fixed_fps = 15
	gp.visibility_aabb = AABB(Vector3(-400, -20, -400), Vector3(800, 500, 800))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	pm.emission_sphere_radius = 16.0 * s
	pm.direction = Vector3.UP
	pm.spread = 30.0
	pm.initial_velocity_min = 3.0 * s
	pm.initial_velocity_max = 7.0 * s
	# Buoyant rise that tapers, plus the wind (sampled at the plume's mean
	# height; a column drifts and leans downwind). Damping pulls particle
	# velocity toward this terminal drift.
	var w: Vector3 = wind_func.call(pos + Vector3(0, 80, 0)) if wind_func.is_valid() else Vector3.ZERO
	pm.gravity = Vector3(w.x * 0.18, 0.35, w.z * 0.18)
	pm.damping_min = 0.15
	pm.damping_max = 0.3
	pm.scale_min = 18.0 * s
	pm.scale_max = 30.0 * s
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.5))
	sc.add_point(Vector2(0.3, 1.6))
	sc.add_point(Vector2(1, 3.5))
	var sct := CurveTexture.new()
	sct.curve = sc
	pm.scale_curve = sct
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 0.0))
	grad.add_point(0.03, Color(1, 1, 1, 0.85))
	grad.add_point(0.35, Color(1, 1, 1, 0.5))
	grad.set_color(grad.get_point_count() - 1, Color(1, 1, 1, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	pm.angle_min = -180
	pm.angle_max = 180
	gp.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	var mat := ShaderMaterial.new()
	mat.shader = PUFF_SHADER
	mat.set_shader_parameter("puff", _puff)
	mat.set_shader_parameter("tint", Color(0.11, 0.105, 0.10))   # soot, as in the bake
	mat.set_shader_parameter("hot_k", 0.2)
	if thermal and thermal.sun:
		mat.set_shader_parameter("sun_dir", thermal.sun.global_transform.basis.z)
	mat.set_shader_parameter("air_value", _air_value())
	q.material = mat
	gp.draw_pass_1 = q
	gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(gp)
	gp.global_position = pos + Vector3(0, 45.0 * s, 0)
	gp.emitting = false
	# Bound to the node itself (not a lambda capturing it), so a freed plume
	# just drops the connection.
	get_tree().create_timer(PLUME_START_S).timeout.connect(gp.set.bind("emitting", true))
	get_tree().create_timer(PLUME_START_S + gp.lifetime + 2.0).timeout.connect(gp.queue_free)


func _dirt(pos: Vector3, s: float) -> void:
	var gp := GPUParticles3D.new()
	gp.amount = int(240 * s)
	gp.lifetime = 6.0
	gp.one_shot = true
	gp.explosiveness = 0.95
	gp.visibility_aabb = AABB(Vector3(-200, -20, -200), Vector3(400, 200, 400))
	var pm := ParticleProcessMaterial.new()
	pm.direction = Vector3.UP
	pm.spread = 55.0
	pm.initial_velocity_min = 12.0 * s
	pm.initial_velocity_max = 45.0 * s
	pm.gravity = Vector3(0, -9.8, 0)
	pm.scale_min = 0.25
	pm.scale_max = 0.9
	pm.collision_mode = ParticleProcessMaterial.COLLISION_DISABLED
	gp.process_material = pm
	var b := BoxMesh.new()
	b.size = Vector3(0.5, 0.4, 0.45)
	var m := WorldMaterial.solid(Color(0.30, 0.25, 0.20), 1.0, 0.3, ThermalModel.Cls.EARTH)
	b.material = m
	gp.draw_pass_1 = b
	add_child(gp)
	gp.global_position = pos + Vector3(0, 0.5, 0)
	gp.emitting = true
	get_tree().create_timer(gp.lifetime + 1.0).timeout.connect(gp.queue_free)


func _scorch(pos: Vector3, radius: float, heat_tau: float) -> void:
	var q := QuadMesh.new()
	q.size = Vector2(radius * 2.0, radius * 2.0)
	q.orientation = PlaneMesh.FACE_Y
	var mat := ShaderMaterial.new()
	mat.shader = SCORCH_SHADER
	mat.set_shader_parameter("tau_s", heat_tau)
	_scorches.append([mat, _now()])
	mat.set_shader_parameter("seed", _rng.randf() * 100.0)
	var mi := MeshInstance3D.new()
	mi.mesh = q
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = Vector3(pos.x, float(world.ground_height(pos.x, pos.z)) + 0.35, pos.z)


# ---------------------------------------------------------------- shock ---

## The blast's shock front (sim/blast.gd): a refraction shell (hemisphere at
## the front radius) and a ground dust ring. Both are driven each frame from
## the integrated front radius and its overpressure.
func _shock(pos: Vector3, tnt_kg: float) -> void:
	var b := Blast.new(tnt_kg)
	var shell := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 1.0
	sm.height = 1.0
	sm.is_hemisphere = true
	sm.radial_segments = 48
	sm.rings = 16
	shell.mesh = sm
	var mat := ShaderMaterial.new()
	mat.shader = SHOCK_SHADER
	shell.material_override = mat
	shell.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	shell.extra_cull_margin = 50.0
	add_child(shell)
	var gh := float(world.ground_height(pos.x, pos.z))
	shell.global_position = Vector3(pos.x, gh, pos.z)
	# Dust is lifted out to where the overpressure drops below DUST_LIFT_KPA.
	var lift := 1.0
	while Blast.overpressure_kpa(lift, tnt_kg) > DUST_LIFT_KPA and lift < 400.0:
		lift += 1.0
	_shocks.append({"blast": b, "shell": shell, "mat": mat, "lift": lift, "age": 0.0})


func _update_shocks(delta: float) -> void:
	var keep: Array = []
	for sh: Dictionary in _shocks:
		var b: Blast = sh.blast
		var dt := minf(delta, 0.05)           # a hitch must not teleport the front
		b.step(dt)
		sh.age = float(sh.age) + dt
		var dp := b.overpressure_now()
		var shell_v: Variant = sh.shell
		if is_instance_valid(shell_v):
			var shell := shell_v as MeshInstance3D
			if dp < SHOCK_VISIBLE_KPA:
				shell.queue_free()
				sh.shell = null
			else:
				shell.scale = Vector3.ONE * b.radius
				(sh.mat as ShaderMaterial).set_shader_parameter("strength",
					clampf((dp - SHOCK_VISIBLE_KPA) / (SHOCK_FULL_KPA - SHOCK_VISIBLE_KPA), 0.0, 1.0))
		if is_instance_valid(sh.shell):
			keep.append(sh)
	_shocks = keep


## Base surge: soil lifted by the shock and carried outward by the blast
## wind behind it, a low brown skirt that stops near the radius where the
## overpressure fell below DUST_LIFT_KPA, then hangs and settles. Particles
## start radially at blast-wind speed and decelerate (linear damping) to rest
## at ~lift radius: stop distance = v^2 / (2 damping).
func _dust_surge(ground: Vector3, lift: float) -> void:
	var gp := GPUParticles3D.new()
	gp.amount = int(clampf(lift * 2.2, 40.0, 220.0))
	gp.lifetime = 14.0
	gp.one_shot = true
	gp.explosiveness = 0.97
	gp.fixed_fps = 30
	gp.visibility_aabb = AABB(Vector3(-lift * 1.6, -10, -lift * 1.6), Vector3(lift * 3.2, 60, lift * 3.2))
	var pm := ParticleProcessMaterial.new()
	pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
	pm.emission_ring_axis = Vector3.UP
	pm.emission_ring_radius = 4.0
	pm.emission_ring_inner_radius = 1.0
	pm.emission_ring_height = 1.0
	pm.direction = Vector3.UP
	pm.spread = 0.0
	pm.initial_velocity_min = 0.0
	pm.initial_velocity_max = 2.0
	var damp := 45.0
	var v0 := sqrt(2.0 * damp * lift)
	pm.radial_velocity_min = v0 * 0.75
	pm.radial_velocity_max = v0 * 1.05
	pm.damping_min = damp * 0.9
	pm.damping_max = damp * 1.1
	pm.gravity = Vector3(0, 0.25, 0)                 # the warm dust drifts up a little
	pm.scale_min = 5.0
	pm.scale_max = 9.0
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.6))
	sc.add_point(Vector2(0.15, 1.3))
	sc.add_point(Vector2(1, 2.4))
	var sct := CurveTexture.new()
	sct.curve = sc
	pm.scale_curve = sct
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 0.0))
	grad.add_point(0.02, Color(1, 1, 1, 0.75))
	grad.add_point(0.3, Color(1, 1, 1, 0.45))
	grad.set_color(grad.get_point_count() - 1, Color(1, 1, 1, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	pm.angle_min = -180
	pm.angle_max = 180
	gp.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	var mat := ShaderMaterial.new()
	mat.shader = PUFF_SHADER
	mat.set_shader_parameter("puff", _puff)
	mat.set_shader_parameter("tint", Color(0.46, 0.39, 0.31))     # desert soil, a little lighter than the soot
	mat.set_shader_parameter("hot_k", 0.08)                      # barely warm in IR
	if thermal and thermal.sun:
		mat.set_shader_parameter("sun_dir", thermal.sun.global_transform.basis.z)
	mat.set_shader_parameter("air_value", _air_value())
	q.material = mat
	gp.draw_pass_1 = q
	gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(gp)
	gp.global_position = ground + Vector3(0, 1.5, 0)
	gp.emitting = true
	get_tree().create_timer(gp.lifetime + 1.0).timeout.connect(gp.queue_free)


# ---------------------------------------------------------------- flash ---

## The fireball lights its surroundings for about a second (strong at
## night, a warm flicker by day). Energy follows the bake's flame: up in
## ~0.1 s, gone by ~1.5 s (ESTIMATE matched to the flipbook).
func _flash_light(pos: Vector3, s: float) -> void:
	var l := OmniLight3D.new()
	l.light_color = Color(1.0, 0.62, 0.30)
	l.omni_range = 160.0 * s
	l.omni_attenuation = 1.2
	l.shadow_enabled = false
	l.light_energy = 0.0
	add_child(l)
	l.global_position = pos + Vector3(0, 12.0 * s, 0)
	_flashes.append({"light": l, "age": 0.0, "peak": 24.0 * s})


func _update_flashes(delta: float) -> void:
	var keep: Array = []
	for f: Dictionary in _flashes:
		f.age = float(f.age) + minf(delta, 0.05)
		var t := float(f.age)
		var e := clampf(t / 0.08, 0.0, 1.0) * exp(-maxf(t - 0.08, 0.0) / 0.45)
		e *= 0.85 + 0.15 * sin(t * 47.0) * sin(t * 13.0)       # flicker of the burning gas
		(f.light as OmniLight3D).light_energy = float(f.peak) * e
		if t < 2.5:
			keep.append(f)
		else:
			(f.light as Node).queue_free()
	_flashes = keep


# ---------------------------------------------------------------- sound ---

## Near (< 1.5 km) or far recording-style sound, attenuated with distance
## (spherical spreading, -6 dB per doubling from 300 m), optionally delayed
## by the slant range at the speed of sound.
func _play_sound(pos: Vector3, s: float) -> void:
	var d := 1500.0
	if listener_func.is_valid():
		d = (listener_func.call() as Vector3).distance_to(pos)
	var player := AudioStreamPlayer.new()
	player.stream = SOUND_NEAR if d < 1500.0 else SOUND_FAR
	var ref := 300.0 if d < 1500.0 else 5000.0
	player.volume_db = sound_volume_db - 20.0 * log(maxf(d, 50.0) / ref) / log(10.0) + 20.0 * log(maxf(s, 0.2)) / log(10.0)
	player.volume_db = clampf(player.volume_db, -40.0, 6.0)
	add_child(player)
	var delay := d / Blast.C0 if sound_delay_by_distance else 0.0
	if delay > 0.0:
		get_tree().create_timer(delay).timeout.connect(player.play)
	else:
		player.play()
	player.finished.connect(player.queue_free)


# ---------------------------------------------------- buildings & debris ---

## Houses whose footprint lies within `reach` of the burst are destroyed.
## Returns their indices in town.houses.
func _destroy_houses(pos: Vector3, reach: float, v6: float) -> Array:
	var out: Array = []
	if town == null:
		return out
	var near: Array = []
	for i in town.houses.size():
		var h: Dictionary = town.houses[i]
		if not h.alive:
			continue
		var xf: Transform3D = h.xform
		var half: float = (h.size as Vector3).length() * 0.5
		var d := Vector2(xf.origin.x - pos.x, xf.origin.z - pos.z).length()
		if d < reach + half:
			out.append(i)
		elif d < 90.0:
			near.append(i)
	if out.is_empty():
		_ground_patch(pos, near)
		return out
	_ground_patch(pos, near)
	for i in out:
		var h := town.remove_house(i)
		_queue_chunks(_debris_house(h), pos, v6)
	return out


func _chunks_for(shape: String) -> PackedScene:
	if not _chunk_scenes.has(shape):
		var path := FRACTURED + shape + ".glb"
		_chunk_scenes[shape] = load(path) if ResourceLoader.exists(path) else null
	return _chunk_scenes[shape]


## Per shape, once: chunk meshes, local transforms, volumes and collision
## hulls (precomputed in Blender into fractured.json; computing ~1,000 hulls
## here at the moment of impact froze the game for seconds).
func _shape_data(shape: String) -> Array:
	if _shape_cache.has(shape):
		return _shape_cache[shape]
	var out: Array = []
	var ps := _chunks_for(shape)
	if ps:
		var meta := {}
		var shapes_meta: Dictionary = _frac_meta.get("shapes", {})
		if shapes_meta.has(shape):
			for c: Dictionary in shapes_meta[shape].chunk_data:
				meta[c.name] = c
		var src: Node3D = ps.instantiate()
		for n in src.find_children("*", "MeshInstance3D", true, false):
			var mi := n as MeshInstance3D
			var m: Dictionary = meta.get(String(mi.name), meta.get(String(mi.get_parent().name), {}))
			var hull := PackedVector3Array()
			for p: Array in m.get("hull", []):
				hull.append(Vector3(float(p[0]), float(p[1]), float(p[2])))
			if hull.size() < 4:
				hull = (mi.mesh.create_convex_shape(true, true) as ConvexPolygonShape3D).points
			# The surface arrays are read once here: reading them back from the
			# RenderingServer at merge time stalled the main thread (~100 ms).
			var arrays: Array = []
			for sidx in mi.mesh.get_surface_count():
				arrays.append(mi.mesh.surface_get_arrays(sidx))
			out.append({"mesh": mi.mesh, "local": _local_xf(src, mi), "volume": float(m.get("volume_m3", 0.5)), "hull": hull,
				"arrays": arrays})
		src.free()
	_shape_cache[shape] = out
	_shape_mesh[shape] = _build_shape_mesh(out)
	return out


## All chunks of a shape in one mesh: surface 0 the house's outside, surface
## 1 the raw inside faces; vertices stay in each chunk's own mesh space and
## UV2.x is the chunk index (the shader's row into the transform texture).
## Packed arrays are values (lesson 29): built in locals.
func _build_shape_mesh(chunks: Array) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	for surf in 2:
		var v := PackedVector3Array()
		var n := PackedVector3Array()
		var uv := PackedVector2Array()
		var uv2 := PackedVector2Array()
		var ix := PackedInt32Array()
		for k in chunks.size():
			var arrays: Array = chunks[k].arrays
			if surf >= arrays.size():
				continue
			var a: Array = arrays[surf]
			var verts: PackedVector3Array = a[Mesh.ARRAY_VERTEX]
			var base := v.size()
			v.append_array(verts)
			var nrm: Variant = a[Mesh.ARRAY_NORMAL]
			if nrm is PackedVector3Array and (nrm as PackedVector3Array).size() == verts.size():
				n.append_array(nrm)
			else:
				var up := PackedVector3Array()
				up.resize(verts.size())
				up.fill(Vector3.UP)
				n.append_array(up)
			var tuv: Variant = a[Mesh.ARRAY_TEX_UV]
			var z := PackedVector2Array()
			z.resize(verts.size())
			uv.append_array(tuv if tuv is PackedVector2Array and (tuv as PackedVector2Array).size() == verts.size() else z)
			z.fill(Vector2(k, 0.0))
			uv2.append_array(z)
			var idx: Variant = a[Mesh.ARRAY_INDEX]
			var start := ix.size()
			if idx is PackedInt32Array and (idx as PackedInt32Array).size() > 0:
				var src := idx as PackedInt32Array
				ix.resize(start + src.size())
				for i in src.size():
					ix[start + i] = src[i] + base
			else:
				ix.resize(start + verts.size())
				for i in verts.size():
					ix[start + i] = base + i
		if v.is_empty():
			break
		var arr: Array = []
		arr.resize(Mesh.ARRAY_MAX)
		arr[Mesh.ARRAY_VERTEX] = v
		arr[Mesh.ARRAY_NORMAL] = n
		arr[Mesh.ARRAY_TEX_UV] = uv
		arr[Mesh.ARRAY_TEX_UV2] = uv2
		arr[Mesh.ARRAY_INDEX] = ix
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
	return mesh


## A destroyed house's debris: its mesh instance, transform texture and the
## per-chunk body state. Every chunk starts at its place in the house, so the
## house looks whole until the bodies (created SPAWN_PER_FRAME a frame) move.
func _debris_house(h: Dictionary) -> Dictionary:
	var cd := _shape_data(h.shape)
	var n := cd.size()
	var xf: Transform3D = h.xform
	var scale_v := xf.basis.get_scale()
	var rot := xf.basis.orthonormalized()
	var origin := xf.origin
	if not _inner_mats.has(h.skin):
		_inner_mats[h.skin] = WorldMaterial.solid(Color(0.42, 0.33, 0.24) if h.skin == "desert" else Color(0.55, 0.55, 0.53),
			1.0, 0.2, ThermalModel.Cls.MUD_WALL if h.skin == "desert" else ThermalModel.Cls.CONCRETE)
	var d := {"h": h, "n": n, "origin": origin, "scale": Basis.from_scale(scale_v), "bodies": [], "shapes": [],
		"still": PackedFloat32Array(), "born": _now(), "live": 0, "active": true, "frozen": []}
	(d.bodies as Array).resize(n)
	var still := PackedFloat32Array()
	still.resize(n)
	d.still = still
	var cur := PackedFloat32Array()
	cur.resize(n * 12)
	var inv := Transform3D(Basis(), -origin)
	for k in n:
		var local: Transform3D = cd[k].local
		var body_xf := Transform3D(rot * local.basis.orthonormalized(), xf * local.origin)
		d.bodies[k] = null
		_put_xf(cur, n, k, inv * body_xf * Transform3D(d.scale, Vector3.ZERO))
	d.cur = cur
	d.prev = cur
	var tex := ImageTexture.create_from_image(_xf_image(d))
	d.tex = tex
	var mi := MeshInstance3D.new()
	mi.name = "Debris"
	mi.mesh = _shape_mesh[h.shape]
	mi.set_surface_override_material(0, _rigid(town.house_material(h.variant), tex))
	if mi.mesh.get_surface_count() > 1:
		mi.set_surface_override_material(1, _rigid(_inner_mats[h.skin], tex))
	# Chunks fly tens of metres: a fixed box round the house for culling.
	mi.custom_aabb = AABB(Vector3(-60, -20, -60), Vector3(120, 80, 120))
	add_child(mi)
	mi.global_transform = Transform3D(Basis(), origin)
	d.mi = mi
	_houses_debris.append(d)
	return d


## Per-house copy of a world material's RIGID variant (its own transform
## texture). The variant shader is made once per base shader.
func _rigid(base: Material, tex: Texture2D) -> ShaderMaterial:
	var bm := base as ShaderMaterial
	var key := bm.shader.get_instance_id()
	if not _rigid_mats.has(key):
		var sh := Shader.new()
		# Double-sided: the fractured chunks (Blender export) are wound the other
		# way round, so back-face culling drew the houses' insides (dark, unlit)
		# instead of their walls. The house shader's FIX_NORMALS turns normals
		# to the camera, and Godot flips back-face normals for the others.
		sh.code = bm.shader.code.replace("#include", "#define RIGID\n#include").replace("cull_back", "cull_disabled")
		_rigid_mats[key] = sh
	# A new material with the RIGID shader and the base's parameter values
	# copied over by name. (Duplicating the base and then swapping its shader
	# dropped the parameters: the debris house rendered black, untextured.)
	var m := ShaderMaterial.new()
	m.shader = _rigid_mats[key]
	for u: Dictionary in bm.shader.get_shader_uniform_list():
		var nm := String(u.name)
		var val: Variant = bm.get_shader_parameter(nm)
		if val != null:
			m.set_shader_parameter(nm, val)
	m.set_shader_parameter("chunk_xf", tex)
	return m


## Row-major 3x4 rows of chunk k into the current-transform block (3 rows of
## n texels, RGBA = one matrix row).
static func _put_xf(buf: PackedFloat32Array, n: int, k: int, t: Transform3D) -> void:
	var b := t.basis
	var o := t.origin
	var i := k * 4
	buf[i] = b.x.x
	buf[i + 1] = b.y.x
	buf[i + 2] = b.z.x
	buf[i + 3] = o.x
	i += n * 4
	buf[i] = b.x.y
	buf[i + 1] = b.y.y
	buf[i + 2] = b.z.y
	buf[i + 3] = o.y
	i += n * 4
	buf[i] = b.x.z
	buf[i + 1] = b.y.z
	buf[i + 2] = b.z.z
	buf[i + 3] = o.z


## Transform texture: rows 0-2 current tick, rows 3-5 previous tick.
func _xf_image(d: Dictionary) -> Image:
	var bytes := (d.cur as PackedFloat32Array).to_byte_array()
	bytes.append_array((d.prev as PackedFloat32Array).to_byte_array())
	return Image.create_from_data(int(d.n), 6, false, Image.FORMAT_RGBAF, bytes)


## Chunks under TINY_CHUNK_M3 (a quarter of them, 0.5 % of the volume) get no
## body and vanish (their matrix is zeroed): at sensor range they are lost in
## the dust, and the dirt particles stand in for them.
func _queue_chunks(d: Dictionary, burst: Vector3, v6: float) -> void:
	var h: Dictionary = d.h
	var sv: Vector3 = (h.xform as Transform3D).basis.get_scale()
	var cd := _shape_data(h.shape)
	var cur: PackedFloat32Array = d.cur
	for k in cd.size():
		if float(cd[k].volume) * sv.x * sv.y * sv.z >= TINY_CHUNK_M3:
			_spawn_queue.append([d, burst, v6, k])
		else:
			_put_xf(cur, int(d.n), k, Transform3D(Basis().scaled(Vector3.ZERO), Vector3.ZERO))
	d.cur = cur
	d.prev = cur
	(d.tex as ImageTexture).update(_xf_image(d))


func _spawn_chunk(d: Dictionary, burst: Vector3, v6: float, k: int) -> void:
	var h: Dictionary = d.h
	var cd: Dictionary = _shape_data(h.shape)[k]
	var xf: Transform3D = h.xform
	var scale_v := xf.basis.get_scale()
	var rot := xf.basis.orthonormalized()
	var density: float = 2300.0 if h.skin == "concrete" else 1600.0
	var local: Transform3D = cd.local
	var centre_world := xf * local.origin
	var vol: float = float(cd.volume) * scale_v.x * scale_v.y * scale_v.z
	var ps := PhysicsServer3D
	var body := ps.body_create()
	ps.body_set_mode(body, PhysicsServer3D.BODY_MODE_RIGID)
	ps.body_set_space(body, get_world_3d().space)
	var hull := ConvexPolygonShape3D.new()
	var pts: PackedVector3Array = (cd.hull as PackedVector3Array).duplicate()
	for i in pts.size():
		pts[i] = pts[i] * scale_v
	hull.points = pts
	(d.shapes as Array).append(hull)          # keep the shape resource alive
	ps.body_add_shape(body, hull.get_rid())
	ps.body_set_param(body, PhysicsServer3D.BODY_PARAM_MASS, maxf(vol * density, 20.0))
	ps.body_set_collision_layer(body, LAYER_SMALL if vol < SMALL_CHUNK_M3 else LAYER_BIG)
	ps.body_set_collision_mask(body, 1 | LAYER_BIG)
	ps.body_set_state(body, PhysicsServer3D.BODY_STATE_TRANSFORM, Transform3D(rot * local.basis.orthonormalized(), centre_world))
	# Throw: speed falls with distance from the burst (~R^-1.4, ESTIMATE
	# standing in for blast impulse), outward and up. Far chunks start
	# asleep: they stay unless something knocks them or their support goes
	# (Jolt wakes them on contact).
	var r := maxf(centre_world.distance_to(burst), 2.0)
	var v := v6 * pow(6.0 / r, 1.4)
	var dir := ((centre_world - burst).normalized() + Vector3(0, 0.6, 0)).normalized()
	if v > 2.5:
		ps.body_set_state(body, PhysicsServer3D.BODY_STATE_LINEAR_VELOCITY, dir * v * _rng.randf_range(0.7, 1.2))
		ps.body_set_state(body, PhysicsServer3D.BODY_STATE_ANGULAR_VELOCITY,
			Vector3(_rng.randf_range(-1, 1), _rng.randf_range(-1, 1), _rng.randf_range(-1, 1)) * minf(v * 0.25, 8.0))
	else:
		ps.body_set_state(body, PhysicsServer3D.BODY_STATE_SLEEPING, true)
	d.bodies[k] = body
	d.live = int(d.live) + 1
	debris_bodies += 1


func _local_xf(root: Node3D, n: Node3D) -> Transform3D:
	var xf := Transform3D()
	var cur: Node = n
	while cur and cur != root:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


## Terrain collision under the impact (Terrain3D collision is off, CLAUDE.md)
## and boxes for the intact houses around it, so debris lands and piles.
func _ground_patch(pos: Vector3, near_houses: Array) -> void:
	var sb := StaticBody3D.new()
	var n := int(GROUND_PATCH_M / GROUND_STEP_M) + 1
	var hm := HeightMapShape3D.new()
	hm.map_width = n
	hm.map_depth = n
	var data := PackedFloat32Array()
	data.resize(n * n)
	var half := GROUND_PATCH_M * 0.5
	for j in n:
		for i in n:
			var x := pos.x - half + i * GROUND_STEP_M
			var z := pos.z - half + j * GROUND_STEP_M
			data[j * n + i] = float(world.ground_height(x, z))
	hm.map_data = data
	var cs := CollisionShape3D.new()
	cs.shape = hm
	cs.scale = Vector3(GROUND_STEP_M, 1.0, GROUND_STEP_M)
	sb.add_child(cs)
	for i: int in near_houses:
		var h: Dictionary = town.houses[i]
		var xf: Transform3D = h.xform
		var bcs := CollisionShape3D.new()
		var box := BoxShape3D.new()
		var sz: Vector3 = (h.size as Vector3) * xf.basis.get_scale()
		box.size = sz
		bcs.shape = box
		bcs.transform = Transform3D(xf.basis.orthonormalized(), xf.origin + Vector3(0, sz.y * 0.5, 0))
		sb.add_child(bcs)
	add_child(sb)
	# The heightmap is centred on its node.
	cs.global_position = Vector3(pos.x, 0.0, pos.z)


func _process(delta: float) -> void:
	if not _warmed and warm_turret and Engine.get_process_frames() > 30:
		var cam: Camera3D = warm_turret.get("camera")
		if cam and cam.is_inside_tree():
			_warm_up(cam)
	var now := _now()
	var t_end: float = _times[_times.size() - 1] if _times.size() > 0 else 8.0
	for fb: Array in _fireballs:
		fb[1] = float(fb[1]) + minf(delta, 0.05)
		var mat: ShaderMaterial = fb[0]
		mat.set_shader_parameter("frame", _frame_at(float(fb[1])))
		# The bake thins out by itself; the last second hands over to the
		# long-lived particle column (_plume).
		mat.set_shader_parameter("fade", clampf((t_end - float(fb[1])) / 1.0, 0.0, 1.0))
		if float(fb[1]) >= t_end:
			(fb[2] as Node).queue_free()
	_fireballs = _fireballs.filter(func(fb: Array) -> bool: return float(fb[1]) < t_end)
	# Chunks start the frame after the impact: the impact frame already
	# carries the effects and the ground patch.
	if Engine.get_process_frames() != _impact_frame:
		var n := 0
		while not _spawn_queue.is_empty() and n < SPAWN_PER_FRAME:
			var q: Array = _spawn_queue.pop_front()
			_spawn_chunk(q[0], q[1], q[2], q[3])
			n += 1
	_update_shocks(delta)
	_update_flashes(delta)
	for sc: Array in _scorches:
		(sc[0] as ShaderMaterial).set_shader_parameter("age_s", now - float(sc[1]))
	RenderingServer.global_shader_parameter_set("debris_frac", Engine.get_physics_interpolation_fraction())


## Once per physics tick, per house still moving: read every live chunk's
## transform from the PhysicsServer into the current block (the old one
## becomes the previous block), freeze chunks that have been still for
## DEBRIS_STILL_S (or are DEBRIS_FREEZE_S old), upload the texture. A house
## whose chunks are all frozen gets one last upload and is left alone.
func _physics_process(delta: float) -> void:
	if _houses_debris.is_empty():
		return
	var t_us := Time.get_ticks_usec()
	var now := _now()
	var v2 := DEBRIS_STILL_V * DEBRIS_STILL_V
	var awake := 0
	var ps := PhysicsServer3D
	for d: Dictionary in _houses_debris:
		if not bool(d.active):
			continue
		var n := int(d.n)
		var bodies: Array = d.bodies
		var still: PackedFloat32Array = d.still
		var cur: PackedFloat32Array = (d.cur as PackedFloat32Array).duplicate()
		var inv := Transform3D(Basis(), -(d.origin as Vector3))
		var sc: Basis = d.scale
		var old := now - float(d.born) > DEBRIS_FREEZE_S
		var live := 0
		for k in n:
			var body: Variant = bodies[k]
			if body == null:
				continue
			var st := ps.body_get_direct_state(body)
			var t := st.transform
			_put_xf(cur, n, k, inv * t * Transform3D(sc, Vector3.ZERO))
			if st.sleeping or (st.linear_velocity.length_squared() < v2 and st.angular_velocity.length_squared() < v2):
				still[k] += delta
			else:
				still[k] = 0.0
			if still[k] > DEBRIS_STILL_S or old:
				ps.body_set_mode(body, PhysicsServer3D.BODY_MODE_STATIC)
				bodies[k] = null
				(d.frozen as Array).append(body)
			else:
				live += 1
		d.still = still
		d.prev = d.cur
		d.cur = cur
		var spawning := false
		for q: Array in _spawn_queue:
			if q[0] == d:
				spawning = true
				break
		if live == 0 and not spawning:
			d.prev = cur
			d.active = false
		(d.tex as ImageTexture).update(_xf_image(d))
		awake += live
	debris_awake = awake
	debris_script_ms = (Time.get_ticks_usec() - t_us) / 1000.0


func _exit_tree() -> void:
	for d: Dictionary in _houses_debris:
		for body: Variant in (d.bodies as Array) + (d.frozen as Array):
			if body != null:
				PhysicsServer3D.free_rid(body)


# ------------------------------------------------------- shader warm-up ---

## The effect shaders (fireball, plume and dirt particles, scorch) were
## compiled inside the impact frame (~70 ms of a 172 ms hitch), and again
## at every impact, because nothing held them in between. Shortly after
## start, one of each is drawn for half a second far down the sensor's line
## of sight, beyond the ground (the terrain hides it, the camera still
## renders it, so its pipelines are built), then removed; its materials are
## kept in _keep, so the shaders stay compiled for the whole game. Chunk
## materials are the houses' and WorldMaterial.solid, already in use.
func _warm_up(camera: Camera3D) -> void:
	_warmed = true
	var cam := camera.global_transform
	var p := cam.origin - cam.basis.z * minf(12000.0, camera.far * 0.9)
	var before := get_children()
	var nf := _fireballs.size()
	var ns := _scorches.size()
	_fireball(p, 1.0)
	_plume(p, 1.0)
	_dirt(p, 1.0)
	_scorch(p, 8.0, 100.0)
	var ws := MeshInstance3D.new()                     # shock shell, strength 0
	var wsm := SphereMesh.new()
	wsm.is_hemisphere = true
	ws.mesh = wsm
	var wmat := ShaderMaterial.new()
	wmat.shader = SHOCK_SHADER
	ws.material_override = wmat
	add_child(ws)
	ws.global_position = p
	(_fireballs[nf][0] as ShaderMaterial).set_shader_parameter("fade", 0.0)
	_fireballs.resize(nf)
	_scorches.resize(ns)
	# Debris: the RIGID variants of the house and inner materials (each skin),
	# on a whole-house debris mesh, so their shaders and shadow pipelines are
	# built now (the first impact took 2.7 s compiling them).
	var shapes := _shape_mesh.keys()
	if town and not shapes.is_empty():
		var dummy := ImageTexture.create_from_image(Image.create(1, 6, false, Image.FORMAT_RGBAF))
		var seen := {}
		for h: Dictionary in town.houses:
			if seen.has(h.skin):
				continue
			seen[h.skin] = true
			if not _inner_mats.has(h.skin):
				_inner_mats[h.skin] = WorldMaterial.solid(Color(0.42, 0.33, 0.24) if h.skin == "desert" else Color(0.55, 0.55, 0.53),
					1.0, 0.2, ThermalModel.Cls.MUD_WALL if h.skin == "desert" else ThermalModel.Cls.CONCRETE)
			var wm := MeshInstance3D.new()
			wm.mesh = _shape_mesh[shapes[0]]
			wm.set_surface_override_material(0, _rigid(town.house_material(h.variant), dummy))
			if wm.mesh.get_surface_count() > 1:
				wm.set_surface_override_material(1, _rigid(_inner_mats[h.skin], dummy))
			wm.custom_aabb = AABB(Vector3(-60, -20, -60), Vector3(120, 80, 120))
			add_child(wm)
			wm.global_position = p
	var added: Array = get_children().filter(func(c: Node) -> bool: return not before.has(c))
	for c: Node in added:
		if c is GeometryInstance3D:
			_keep.append((c as GeometryInstance3D).material_override)
		if c is GPUParticles3D:
			var gp := c as GPUParticles3D
			_keep.append(gp.process_material)
			_keep.append(gp.draw_pass_1.surface_get_material(0))
		if c is MeshInstance3D:
			var mi := c as MeshInstance3D
			for si in mi.get_surface_override_material_count():
				_keep.append(mi.get_surface_override_material(si))
	get_tree().create_timer(0.5).timeout.connect(func() -> void:
		for c: Node in added:
			if is_instance_valid(c):
				c.queue_free())
