extends SceneTree
## Bakes the people's skinned animations (assets/models/people/person_*.glb,
## made by make_people.py) into vertex animation textures (VAT), so the crowd
## renders as MultiMeshes with no AnimationPlayer or Skeleton3D per person
## (110 animated people cost ~5.7 ms of CPU a frame; CLAUDE.md perf pass).
##
## Run WITH a GPU (lesson 49: skinned meshes can't be baked headless):
##   godot --path . --script res://tools/models/bake_people_vat.gd
##
## Per variant, writes assets/models/people/vat/<variant>_pos.res and
## _nrm.res (Image, RGBAH): one column per vertex (all mesh instances and
## surfaces of the model, in find_children order), one row per baked frame;
## positions and normals in the model root's space. Rows: the walk and idle
## cycles at BAKE_FPS (looping), then the last frame of "down" (lying pose,
## one row), then the "dig" cycle (kneeling, posed in Godot by
## tools/models/people_poses.gd, not in the glTF; shifted so its lowest
## vertex is on the ground like the standing clips). vat.json records the rows per animation and the vertex counts
## per surface, which world/people.gd checks against the model it loads.
##
## Godot does the skinning itself (bake_mesh_from_current_skeleton_pose), so
## the baked shapes match the skinned models exactly.

const MODELS := "res://assets/models/people/person_%s.glb"
const OUT := "res://assets/models/people/vat/"
const VARIANTS := ["man_work", "man_casual_a", "man_casual_b", "man_old", "woman_a", "woman_b"]
const BAKE_FPS := 20.0            ## at sensor range 20 vs 30 fps is invisible; the shader interpolates between rows


var _frame := 0
var _roots := {}
var _started := false
var _done := false


## The models go into the tree on the first frame and are baked two frames
## later: during _initialize() the root isn't in the tree, and a skin is
## only registered with its skeleton a frame after entering it.
func _process(_delta: float) -> bool:
	_frame += 1
	if _frame == 1:
		for v: String in VARIANTS:
			var root: Node3D = (load(MODELS % v) as PackedScene).instantiate()
			get_root().add_child(root)
			_roots[v] = root
		return false
	if _frame < 4:
		return false
	if not _started:
		_started = true
		_run()                     # a coroutine: it waits frames between rows
	return _done


func _run() -> void:
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(OUT))
	var meta := {"bake_fps": BAKE_FPS, "variants": {}}
	for v: String in VARIANTS:
		var t0 := Time.get_ticks_msec()
		var info: Dictionary = await _bake(v)
		meta.variants[v] = info
		print("VAT %s: %d vertices, %d rows, %d ms" % [v, info.vertices, info.rows, Time.get_ticks_msec() - t0])
	var f := FileAccess.open(OUT + "vat.json", FileAccess.WRITE)
	f.store_string(JSON.stringify(meta, " "))
	f.close()
	_done = true


func _bake(variant: String) -> Dictionary:
	var root: Node3D = _roots[variant]
	var ap: AnimationPlayer = root.find_children("*", "AnimationPlayer", true, false)[0]
	var meshes: Array = root.find_children("*", "MeshInstance3D", true, false)
	var surf_counts: Array = []
	var nverts := 0
	for mi: MeshInstance3D in meshes:
		for s in mi.mesh.get_surface_count():
			var n: int = (mi.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
			surf_counts.append(n)
			nverts += n
	# Frame list: [animation, time]
	var frames: Array = []
	var anims := {}
	for a: String in ["walk", "idle"]:
		var length := ap.get_animation(a).length
		var count := maxi(int(round(length * BAKE_FPS)), 1)
		anims[a] = {"row": frames.size(), "rows": count, "length_s": length}
		for i in count:
			frames.append([a, float(i) / BAKE_FPS])
	anims["down"] = {"row": frames.size(), "rows": 1, "length_s": ap.get_animation("down").length}
	frames.append(["down", ap.get_animation("down").length])
	var dig_rows := int(round(PeoplePoses.DIG_S * BAKE_FPS))
	anims["dig"] = {"row": frames.size(), "rows": dig_rows, "length_s": PeoplePoses.DIG_S}
	for i in dig_rows:
		frames.append(["dig", float(i) / BAKE_FPS])
	var sk: Skeleton3D = root.find_children("*", "Skeleton3D", true, false)[0]
	var signs := {}
	# The player must not advance while frames pass: it is stepped by seek().
	ap.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL

	var pos := PackedFloat32Array()
	var nrm := PackedFloat32Array()
	pos.resize(nverts * frames.size() * 4)
	nrm.resize(nverts * frames.size() * 4)
	var root_inv := root.global_transform.affine_inverse()
	for r in frames.size():
		var fr: Array = frames[r]
		if fr[0] == "dig":
			if signs.is_empty():
				ap.stop()
				ap.active = false        # the posed skeleton must not be overwritten
				signs = PeoplePoses.signs(sk)
			PeoplePoses.apply(sk, PeoplePoses.dig(sk, signs, float(fr[1])), PeoplePoses.DIG_DROP)
		else:
			ap.play(fr[0])
			ap.seek(float(fr[1]), true)
		# The skin follows its skeleton a frame later (deferred update): baking
		# in the same frame gave the previous or the rest pose, every row alike
		# (lesson 72).
		await process_frame
		await process_frame
		var col := 0
		for mi: MeshInstance3D in meshes:
			var xf := root_inv * mi.global_transform
			var nb := xf.basis.inverse().transposed()
			var baked: ArrayMesh = mi.bake_mesh_from_current_skeleton_pose()
			for s in baked.get_surface_count():
				var arr := baked.surface_get_arrays(s)
				var vv: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				var nn: PackedVector3Array = arr[Mesh.ARRAY_NORMAL]
				for i in vv.size():
					var p := xf * vv[i]
					var n := (nb * nn[i]).normalized() if i < nn.size() else Vector3.UP
					var o := (r * nverts + col + i) * 4
					pos[o] = p.x
					pos[o + 1] = p.y
					pos[o + 2] = p.z
					pos[o + 3] = 1.0
					nrm[o] = n.x
					nrm[o + 1] = n.y
					nrm[o + 2] = n.z
					nrm[o + 3] = 0.0
				col += vv.size()
	# Ground the dig rows: the same lowest point as the first idle row.
	var lowest := func(row: int) -> float:
		var m := INF
		for i in nverts:
			m = minf(m, pos[(row * nverts + i) * 4 + 1])
		return m
	var dy: float = lowest.call(int(anims.idle.row)) - lowest.call(int(anims.dig.row))
	for r in range(int(anims.dig.row), frames.size()):
		for i in nverts:
			pos[(r * nverts + i) * 4 + 1] += dy
	anims.dig["ground_shift_m"] = dy
	for pair: Array in [[pos, "_pos"], [nrm, "_nrm"]]:
		var img := Image.create_from_data(nverts, frames.size(), false, Image.FORMAT_RGBAF, (pair[0] as PackedFloat32Array).to_byte_array())
		img.convert(Image.FORMAT_RGBAH)
		ResourceSaver.save(img, OUT + variant + str(pair[1]) + ".res", ResourceSaver.FLAG_COMPRESS)
	root.queue_free()
	return {"vertices": nverts, "rows": frames.size(), "surfaces": surf_counts, "anims": anims}
