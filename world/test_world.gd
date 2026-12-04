class_name TestWorld
extends Node3D
## M1 placeholder world: flat ground (20 km play area) with a procedural landscape,
## a few villages, tree belts, a runway, sky, sun and haze. Exists to give
## the flight model visual reference; M2 replaces it with real terrain.

## Ground extends well past the 20 km play area so the horizon is haze, not an edge.
const SIZE := 160000.0
const TOWNS := [
	Vector3(1500.0, -2500.0, 420.0),   # (x, z, radius) - main town north of spawn
	Vector3(-4200.0, -6800.0, 260.0),
	Vector3(5200.0, 3500.0, 300.0),
	Vector3(-6500.0, 4800.0, 200.0),
]

var sun: DirectionalLight3D
var environment: Environment


func _ready() -> void:
	_build_environment()
	_build_ground()
	_build_towns()
	_build_trees()


## Terrain height at world (x, z). Flat for M1.
func ground_height(_x: float, _z: float) -> float:
	return 0.0


func _build_environment() -> void:
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.45, 0.66)
	sky_mat.sky_horizon_color = Color(0.70, 0.72, 0.74)
	sky_mat.ground_horizon_color = Color(0.62, 0.60, 0.56)
	sky_mat.ground_bottom_color = Color(0.35, 0.32, 0.28)
	sky_mat.sun_angle_max = 20.0
	var sky := Sky.new()
	sky.sky_material = sky_mat

	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_energy = 0.6
	environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	environment.tonemap_exposure = 0.95
	# Haze: what makes 5-10 km slant ranges read as distance.
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.70, 0.73, 0.76)
	environment.fog_density = 0.00003
	environment.fog_aerial_perspective = 0.6
	environment.fog_sky_affect = 0.25
	var we := WorldEnvironment.new()
	we.environment = environment
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38.0, 140.0, 0.0)
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 2500.0
	add_child(sun)


func _build_ground() -> void:
	var plane := PlaneMesh.new()
	plane.size = Vector2(SIZE, SIZE)
	var mat := ShaderMaterial.new()
	mat.shader = load("res://world/ground.gdshader")
	var towns_param := PackedVector4Array()
	for t: Vector3 in TOWNS:
		towns_param.append(Vector4(t.x, t.y, t.z, 0.0))
	mat.set_shader_parameter("towns", towns_param)
	var mi := MeshInstance3D.new()
	mi.mesh = plane
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


## Flat-roofed compounds on a jittered street grid: the typical look of
## villages in arid regions, and good targets for camera practice later.
func _build_towns() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var xforms: Array[Transform3D] = []
	var colors: Array[Color] = []
	for t: Vector3 in TOWNS:
		var centre := Vector2(t.x, t.y)
		var radius := t.z
		var spacing := 24.0
		var n := int(radius / spacing)
		for gx in range(-n, n + 1):
			for gz in range(-n, n + 1):
				# Leave every 5th row/column empty as a street.
				if gx % 5 == 0 or gz % 5 == 0:
					continue
				var pos := centre + Vector2(gx, gz) * spacing + Vector2(rng.randf_range(-3, 3), rng.randf_range(-3, 3))
				var d := pos.distance_to(centre)
				if d > radius * rng.randf_range(0.75, 1.1) or rng.randf() < 0.18:
					continue
				var w := rng.randf_range(9.0, 18.0)
				var l := rng.randf_range(9.0, 18.0)
				var h := rng.randf_range(3.0, 4.0) * (2.0 if rng.randf() < 0.18 else 1.0)
				var b := Basis.from_euler(Vector3(0, rng.randf_range(-0.05, 0.05), 0)).scaled(Vector3(w, h, l))
				xforms.append(Transform3D(b, Vector3(pos.x, h * 0.5, pos.y)))
				var shade := rng.randf_range(0.72, 0.92)
				colors.append(Color(shade, shade * 0.95, shade * 0.86))
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_colors = true
	mm.mesh = BoxMesh.new()
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
		mm.set_instance_color(i, colors[i])
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(0.78, 0.72, 0.62)
	mat.roughness = 0.9
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	add_child(mmi)


## Tree belts along a few meandering lines (watercourses) and orchard blocks.
func _build_trees() -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 7
	var xforms: Array[Transform3D] = []
	for belt in 6:
		var start := Vector2(rng.randf_range(-15000, 15000), rng.randf_range(-15000, 15000))
		var dir := Vector2.from_angle(rng.randf() * TAU)
		var pos := start
		for _i in 900:
			dir = dir.rotated(rng.randf_range(-0.08, 0.08))
			pos += dir * 9.0
			for _k in 2:
				var off := Vector2(rng.randf_range(-12, 12), rng.randf_range(-12, 12))
				var s := rng.randf_range(3.0, 6.5)
				xforms.append(Transform3D(Basis().scaled(Vector3(s, s * 1.2, s)), Vector3(pos.x + off.x, s * 0.55, pos.y + off.y)))
	var tree_mesh := SphereMesh.new()
	tree_mesh.radial_segments = 8
	tree_mesh.rings = 4
	tree_mesh.radius = 0.5
	tree_mesh.height = 1.0
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = tree_mesh
	mm.instance_count = xforms.size()
	for i in xforms.size():
		mm.set_instance_transform(i, xforms[i])
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.17, 0.23, 0.11)
	mat.roughness = 1.0
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = mm
	mmi.material_override = mat
	add_child(mmi)
