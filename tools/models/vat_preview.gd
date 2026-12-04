extends SceneTree
## The baked clips through the game's crowd material: walk, idle, down, dig
## side by side (down is drawn upright here: the game lays the figure down).
##   godot --path . --resolution 1200x600 --script res://tools/models/vat_preview.gd -- <out dir>

var _f := 0
var _out := ""
var _mm: MultiMesh


func _initialize() -> void:
	_out = OS.get_cmdline_user_args()[0] if OS.get_cmdline_user_args().size() > 0 else "D:/drone/.fx_cache"
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.6, 0.65)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.6, 0.6, 0.6)
	get_root().add_child(env)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45, 40, 0)
	get_root().add_child(sun)
	var pm := PeopleManager.new()
	pm.vat_meta = JSON.parse_string(FileAccess.get_file_as_string("res://assets/models/people/vat/vat.json"))
	var mesh := pm._variant_mesh("man_work")
	var anims: Dictionary = pm.vat_meta.variants.man_work.anims
	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_3D
	_mm.use_custom_data = true
	_mm.mesh = mesh
	_mm.instance_count = 4
	var k := 0
	for a: String in ["walk", "idle", "down", "dig"]:
		# Turned 70 deg so the figure is seen from the side-front.
		_mm.set_instance_transform(k, Transform3D(Basis(Vector3.UP, deg_to_rad(70)), Vector3(-2.4 + k * 1.6, 0, 0)))
		_mm.set_instance_custom_data(k, Color(float(anims[a].row), float(anims[a].rows), 0.0, 1.0))
		k += 1
	var mmi := MultiMeshInstance3D.new()
	mmi.multimesh = _mm
	get_root().add_child(mmi)
	var cam := Camera3D.new()
	cam.fov = 40
	get_root().add_child(cam)
	cam.look_at_from_position(Vector3(0, 1.4, 6.5), Vector3(0, 0.7, 0))
	cam.current = true
	pm.free()


func _process(_d: float) -> bool:
	_f += 1
	var t := [0.0, 0.0, 0.0, 0.3, 0.3, 0.3, 0.8, 0.8, 0.8]
	if _f > t.size():
		return true
	RenderingServer.global_shader_parameter_set("crowd_time", float(t[_f - 1]))
	if _f % 3 == 0:
		var p := _out.path_join("vat_t%.1f.png" % float(t[_f - 1]))
		get_root().get_texture().get_image().save_png(p)
		print("saved ", p)
	return false
