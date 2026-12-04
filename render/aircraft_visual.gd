class_name AircraftVisual
extends Node3D
## The aircraft as seen from outside: the user's CAD model (an MQ-1 Predator
## assembly converted from STEP by tools/models/convert_drone.py), scaled to
## the simulated MQ-9-class span (20.1 m). Origin = estimated CG, Godot body
## axes (-Z nose, +Y up, +X right wing), so the flight model drives it as is.
##
## Added here because the CAD has no propeller or lights: a two-blade pusher
## prop that spins with engine power, red/green wing-tip nav lights and a
## white strobe, all placed from the points in drone.json.
##
## External stores follow the flight model's Stores (sim/stores.gd): the CAD's
## own Hellfire launcher is lifted out and reused (scaled back to real size,
## the CAD is scaled up by ~1.37 with the airframe), bombs and the ER pod are
## simple procedural shapes. Rebuilt whenever the loadout changes.

const MODEL := "res://assets/models/drone/drone.glb"
const INFO := "res://assets/models/drone/drone.json"

var aircraft: Aircraft
var info: Dictionary = {}
var _prop: Node3D
var _strobe: MeshInstance3D
var _t := 0.0
## CAD Hellfire launcher, as [mesh, transform relative to the rail attach
## point, is_missile, material, x] parts; taken from the right-hand launcher.
var _hf_parts: Array = []
var _stores_root: Node3D
var _stores_seen: Stores
var _stores_rev := -1
var _mats := {}


## Points from drone.json (body axes, metres). Used by the sensor turret too.
static func load_info() -> Dictionary:
	if FileAccess.file_exists(INFO):
		return JSON.parse_string(FileAccess.get_file_as_string(INFO))
	return {}


static func _v(a: Array) -> Vector3:
	return Vector3(float(a[0]), float(a[1]), float(a[2]))


func _ready() -> void:
	info = load_info()
	var scene: PackedScene = load(MODEL)
	var model := scene.instantiate()
	add_child(model)
	_apply_materials(model)
	_extract_hellfire_launcher(model)
	_stores_root = Node3D.new()
	_stores_root.name = "Stores"
	add_child(_stores_root)
	_add_pylons()

	_prop = Node3D.new()
	_prop.position = _v(info.get("prop_hub", [0, 0, 5.75])) + Vector3(0, 0, 0.12)
	add_child(_prop)
	var blade_mat := StandardMaterial3D.new()
	blade_mat.albedo_color = Color(0.14, 0.14, 0.15)
	blade_mat.roughness = 0.6
	for i in 2:
		var blade := BoxMesh.new()
		blade.size = Vector3(0.16, 1.4, 0.04)   # ~2.8 m disc at this scale
		var mi := MeshInstance3D.new()
		mi.mesh = blade
		mi.material_override = blade_mat
		mi.transform = Transform3D(Basis(Vector3.BACK, PI * i), Vector3.ZERO) * Transform3D(Basis(), Vector3(0, 0.7, 0))
		_prop.add_child(mi)

	_add(_light_mesh(), _emissive(Color(1, 0.1, 0.1)), _v(info.get("wing_tip_left", [-10.05, 0.45, 0])))
	_add(_light_mesh(), _emissive(Color(0.1, 1, 0.2)), _v(info.get("wing_tip_right", [10.05, 0.45, 0])))
	_strobe = _add(_light_mesh(), _emissive(Color(1, 1, 1)), _v(info.get("tail_low", [0, -1.75, 4.5])))


## The STEP carries no usable materials: assign by part name. Predator light
## grey airframe, dark sensor ball, olive weapons (visual only: weapons are
## out of scope in phase 1).
func _apply_materials(root: Node) -> void:
	var skin := _mat(Color(0.46, 0.48, 0.50), 0.55, 0.1)   # medium grey; 0.62 read near-white in desert sun
	var ball := _mat(Color(0.20, 0.21, 0.23), 0.3, 0.2)
	var store := _mat(Color(0.34, 0.37, 0.27), 0.6, 0.0)
	var rail := _mat(Color(0.45, 0.46, 0.47), 0.5, 0.2)
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var name := String(mi.name).to_lower() + " " + String(mi.get_parent().name).to_lower()
		if "ball" in name:
			mi.material_override = ball
		elif "hellfire" in name:
			mi.material_override = store
		elif "launcher" in name:
			mi.material_override = rail
		else:
			mi.material_override = skin
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _mat(c: Color, rough: float, metal: float) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = rough
	m.metallic = metal
	return m


func _process(delta: float) -> void:
	_t += delta
	if aircraft and aircraft.fm and (aircraft.fm.stores != _stores_seen or aircraft.fm.stores.revision != _stores_rev):
		_stores_seen = aircraft.fm.stores
		_stores_rev = _stores_seen.revision
		_build_stores(_stores_seen)
	if aircraft and aircraft.fm:
		# ~2000 rpm at full power; visually it just needs to spin convincingly.
		var rps := 8.0 + 25.0 * aircraft.fm.power_fraction
		_prop.rotate_z(TAU * rps * delta)
	_strobe.visible = fmod(_t, 1.2) < 0.08


func _add(mesh: Mesh, mat: Material, pos: Vector3) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	return mi


func _light_mesh() -> SphereMesh:
	var m := SphereMesh.new()
	m.radius = 0.09
	m.height = 0.18
	return m


func _emissive(c: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.emission_enabled = true
	m.emission = c
	m.emission_energy_multiplier = 4.0
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m


# ------------------------------------------------------------------ stores ---

## Lift the right-hand CAD launcher (Launcher_1 + its two missiles, x > 0)
## out of the model as a reusable part list, then remove every CAD launcher
## and missile: what hangs under the wing now comes from the loadout only.
func _extract_hellfire_launcher(model: Node3D) -> void:
	var attach := Vector3(3.16, -1.06, -0.23)     # CAD right launcher rail top (Stores STA 6)
	var k := 1.0 / float(info.get("scale", 1.0))  # CAD weapons back to real size
	var remove: Array = []
	for n in model.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var name := String(mi.name).to_lower() + " " + String(mi.get_parent().name).to_lower()
		if not ("hellfire" in name or "launcher" in name):
			continue
		remove.append(mi)
		# Transform relative to this node (body axes), independent of where
		# the aircraft is in the world.
		var xf: Transform3D = global_transform.affine_inverse() * mi.global_transform
		var centre := xf * mi.get_aabb().get_center()
		if centre.x <= 0.0:
			continue
		var rel := Transform3D(Basis.from_scale(Vector3.ONE * k), Vector3.ZERO) * Transform3D(Basis(), -attach) * xf
		_hf_parts.append([mi.mesh, rel, "hellfire" in name, mi.material_override, centre.x])
	for mi: Node in remove:
		mi.get_parent().remove_child(mi)
		mi.queue_free()


## A weapon in flight, nose to -Z, centred on its own body (weapons
## tracking: the round the crew watches fall is the same model that hung on
## the rail). HF: one CAD missile from the launcher; bombs: the procedural
## bodies. Returns null if the kind is unknown.
func round_model(store_type: String) -> Node3D:
	var root := Node3D.new()
	match store_type:
		"HF2", "HF1":
			for part: Array in _hf_parts:
				if part[2]:
					var mi := MeshInstance3D.new()
					mi.mesh = part[0]
					mi.material_override = part[3]
					var xf: Transform3D = part[1]
					var c := xf * (part[0] as Mesh).get_aabb().get_center()
					mi.transform = Transform3D(xf.basis, xf.origin - c)
					root.add_child(mi)
					break
		"GBU12":
			_bomb(root, 3.27, true, false)
		"GBU49":
			_bomb(root, 3.30, true, true)
		"GBU38":
			_bomb(root, 2.36, false, true)
		_:
			root.free()
			return null
	for c in root.find_children("*", "MeshInstance3D", true, false):
		(c as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		if store_type.begins_with("GBU"):
			(c as MeshInstance3D).position.y += 0.197      # _bomb hangs it below the rail: centre it
	return root


## Wing pylons. The CAD has pylons at the middle stations only (x = +-3.16);
## the MQ-9's other wing stations get simple ones.
func _add_pylons() -> void:
	var skin := _store_mat("skin")
	for st: Dictionary in Stores.STATIONS:
		var pos: Vector3 = st.pos
		if absf(pos.x) < 0.1 or absf(absf(pos.x) - 3.16) < 0.1:
			continue
		var top := -0.62                      # wing lower surface (CAD, approx.)
		var b := BoxMesh.new()
		b.size = Vector3(0.08, top - pos.y, 1.0)
		_add(b, skin, Vector3(pos.x, (top + pos.y) * 0.5, pos.z)).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func _build_stores(st: Stores) -> void:
	for c in _stores_root.get_children():
		c.queue_free()
	for i in Stores.STATIONS.size():
		var t: String = st.loaded[i]
		if t == "":
			continue
		var node := _store_node(t, int(st.rounds[i]))
		node.position = Stores.STATIONS[i].pos
		node.name = "STA%d_%s" % [i + 1, t]
		_stores_root.add_child(node)


func _store_mat(key: String) -> StandardMaterial3D:
	if not _mats.has(key):
		match key:
			"olive": _mats[key] = _mat(Color(0.30, 0.33, 0.24), 0.65, 0.0)    # bomb body
			"band": _mats[key] = _mat(Color(0.80, 0.66, 0.12), 0.6, 0.0)     # yellow band: live HE fill
			"kit": _mats[key] = _mat(Color(0.40, 0.42, 0.40), 0.55, 0.2)      # guidance / tail kits
			"glass": _mats[key] = _mat(Color(0.08, 0.09, 0.10), 0.15, 0.4)    # laser seeker window
			_: _mats[key] = _mat(Color(0.46, 0.48, 0.50), 0.55, 0.1)          # pod: airframe grey
	return _mats[key]


## A store hanging from its rail attach point (origin), nose to -Z.
func _store_node(type_id: String, rounds: int) -> Node3D:
	var root := Node3D.new()
	match type_id:
		"HF2", "HF1":
			# HF2: launcher + both missiles. HF1: the same rail with the outer
			# missile only (single-rail adapter, visual approximation).
			var shown := 0
			var parts := _hf_parts.duplicate()
			parts.sort_custom(func(a: Array, b: Array) -> bool: return a[4] > b[4])   # outer missile first
			for part: Array in parts:
				if part[2]:
					if shown >= rounds or (type_id == "HF1" and shown >= 1):
						continue
					shown += 1
				var mi := MeshInstance3D.new()
				mi.mesh = part[0]
				mi.material_override = part[3]
				mi.transform = part[1]
				root.add_child(mi)
		"GBU12":
			_bomb(root, 3.27, true, false)
		"GBU49":
			_bomb(root, 3.30, true, true)
		"GBU38":
			_bomb(root, 2.36, false, true)
		"TANK":
			var r := 0.25
			var y := -(r + 0.06)
			_seg(root, 0.0, 2.6, r, r, _store_mat("skin"), y)
			for e: float in [-1.0, 1.0]:
				var cap := SphereMesh.new()
				cap.radius = r
				cap.height = 1.0
				var mi := MeshInstance3D.new()
				mi.mesh = cap
				mi.material_override = _store_mat("skin")
				mi.transform = Transform3D(Basis(Vector3.RIGHT, PI * 0.5).scaled(Vector3(1, 1, 1)), Vector3(0, y, 1.3 * e))
				root.add_child(mi)
	for c in root.find_children("*", "MeshInstance3D", true, false):
		(c as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	return root


## A 500 lb-class bomb body (Mk 82: 0.273 m diameter) with either a laser
## seeker + canards (Paveway II / laser JDAM) or a plain ogive nose, and
## either Paveway folding wings or a JDAM tail kit with strakes.
func _bomb(root: Node3D, length: float, laser_nose: bool, jdam_tail: bool) -> void:
	var r := 0.137
	var y := -(r + 0.06)                       # hangs below the sway braces
	var z0 := -length * 0.5
	var olive := _store_mat("olive")
	var kit := _store_mat("kit")
	var z := z0
	if laser_nose:
		_seg(root, z + 0.06, 0.12, 0.05, 0.05, _store_mat("glass"), y)      # seeker window
		_seg(root, z + 0.40, 0.56, 0.06, 0.10, kit, y)                     # seeker head
		_seg(root, z + 0.85, 0.34, 0.10, 0.10, kit, y)                     # computer group
		for k in 4:
			_fin(root, Vector3(0, y, z + 0.85), k * PI * 0.5 + PI * 0.25, 0.20, 0.18, kit, 0.10)
		z += 1.02
	else:
		_seg(root, z + 0.30, 0.60, 0.04, r, olive, y)                      # ogive nose
		z += 0.60
	var tail := 0.70 if jdam_tail else 0.45
	var body_len := length - (z - z0) - tail
	_seg(root, z + 0.25, 0.50, 0.11, r, olive, y)                          # forward taper
	_seg(root, z + 0.50 + (body_len - 0.5) * 0.5, body_len - 0.5, r, r, olive, y)
	_seg(root, z + 0.42, 0.06, r + 0.003, r + 0.003, _store_mat("band"), y)  # live-fill band
	z += body_len
	if jdam_tail:
		_seg(root, z + tail * 0.5, tail, r, 0.10, kit, y)
		for k in 4:
			_fin(root, Vector3(0, y, z + tail - 0.15), k * PI * 0.5 + PI * 0.25, 0.26, 0.28, kit, 0.11)
			_fin(root, Vector3(0, y, z - 0.6), k * PI * 0.5 + PI * 0.25, 0.05, 0.9, kit, r)  # strakes
	else:
		_seg(root, z + tail * 0.5, tail, r, 0.11, olive, y)
		for k in 4:
			_fin(root, Vector3(0, y, z + tail - 0.25), k * PI * 0.5 + PI * 0.25, 0.42, 0.50, kit, 0.11)


## Cylinder (or cone frustum) along Z centred at z; r_front at the -Z end.
func _seg(root: Node3D, z: float, length: float, r_front: float, r_back: float, mat: Material, y: float) -> MeshInstance3D:
	var c := CylinderMesh.new()
	c.top_radius = r_front
	c.bottom_radius = r_back
	c.height = length
	c.radial_segments = 16
	c.rings = 1
	var mi := MeshInstance3D.new()
	mi.mesh = c
	mi.material_override = mat
	# CylinderMesh's axis is +Y with the top at +Y: rotate +Y onto -Z (nose).
	mi.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(0, y, z))
	root.add_child(mi)
	return mi


## A thin fin sticking out radially at angle `ang` around the store axis,
## starting at radius r_root.
func _fin(root: Node3D, at: Vector3, ang: float, span: float, chord: float, mat: Material, r_root: float) -> void:
	var b := BoxMesh.new()
	b.size = Vector3(span, 0.012, chord)
	var mi := MeshInstance3D.new()
	mi.mesh = b
	mi.material_override = mat
	var dir := Vector3(cos(ang), sin(ang), 0.0)
	mi.transform = Transform3D(Basis(Vector3.BACK, ang), at + dir * (r_root + span * 0.5))
	root.add_child(mi)
