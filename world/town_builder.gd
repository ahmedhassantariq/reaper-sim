class_name TownBuilder
extends Node3D
## Builds the town from data/world/town.json (tools/world/build_town.py),
## and the villages of the 49 km map stored in the same file
## (tools/world/build_villages.py). Each settlement gets its own merged
## meshes and house MultiMeshes, so frustum culling drops the ones out of
## view (one MultiMesh spanning 40 km would always be drawn whole).
##
## Every element is an oriented box; boxes are grouped by material and merged
## into one mesh per material (a handful of draw calls for ~3,600 boxes).
## Houses and the prayer hall get a roof parapet here, so the data stays
## compact. A hand-made glTF kit can later replace any "kind" without
## touching the layout data.
##
## Look: earth plaster (pise / mud-brick render) in ochre-pink tones that
## vary per compound; the mosque and minaret whitewashed; dark timber doors and
## gates; faded awnings; black and white plastic water tanks.

const DATA := "res://data/world/town.json"
## House models: "Desert Mud Concrete House Lowpoly" by 00amza, CC-BY-4.0
## (see CREDITS.md), split into 6 shapes x 2 skins by tools/models/prepare_house.py.
const HOUSE_MODELS := "res://assets/models/house/houses.glb"
const HOUSE_INFO := "res://assets/models/house/houses.json"
## Box kinds that belong to the old box houses (faces / roofs); skipped where
## model houses replace them.
const HOUSE_DETAIL := ["door", "window", "roof_stair"]

const PLASTER := ["wall", "house", "roof_stair", "stall"]
const WHITE := ["mosque_hall", "mosque_wall", "minaret", "minaret_lantern", "merlon"]
const DARK := ["door", "gate", "window"]
const FABRIC := ["awning"]
const TANK := ["tank"]
const PARAPET := {"house": true, "mosque_hall": true, "roof_stair": false}

var town: Dictionary = {}
var box_count := 0
var house_instances := 0      ## model houses placed (MultiMesh counts read 0 headless)
## Every model house, for strikes and people: {variant, shape, skin, xform,
## index (in its variant's MultiMesh), alive}. xform = model space -> world.
var houses: Array = []
var house_mm := {}            ## "<settlement>/<variant>" -> MultiMeshInstance3D (house record "mm")
var settlements: Array = []   ## {name, centre (world), radius_m}: the town first, then villages
var _mats := {}
var _settlement := ""
var _house_meshes := {}       ## variant name -> Mesh
var _house_sizes := {}        ## variant name -> Vector3 (x, y, z) size
var _one_storey: Array = []   ## shape ids
var _two_storey: Array = []
var _house_xf := {}           ## variant name -> Array[Transform3D]


func build(world: Node3D) -> void:
	if not FileAccess.file_exists(DATA):
		return
	town = JSON.parse_string(FileAccess.get_file_as_string(DATA))
	var use_models := _load_house_models()
	var tex := "res://data/textures/3_earth_albedo_height.png"
	var nrm := "res://data/textures/3_earth_normal_rough.png"
	_mats = {
		# IR classes: mud-brick walls with roofs on top; the mosque's lime
		# render behaves like concrete; doors/gates are mostly sheet metal;
		# rooftop tanks too (sim/thermal_model.gd).
		"plaster": MeshKit.triplanar_material(tex, nrm, 2.5, ThermalModel.Cls.MUD_WALL, ThermalModel.Cls.ROOF),
		# Smoother lime render on the mosque (separate material: textures are shared).
		"white": WorldMaterial.triplanar(tex, nrm, 2.5, ThermalModel.Cls.CONCRETE, ThermalModel.Cls.ROOF, 0.25),
		"dark": WorldMaterial.flat(0.85, ThermalModel.Cls.METAL),
		"fabric": WorldMaterial.flat(0.9, ThermalModel.Cls.AWNING),
		"tank": WorldMaterial.flat(0.4, ThermalModel.Cls.METAL),
	}
	var c: Array = town.get("centre_east_north", [0.0, 0.0])
	settlements.append({"name": "Town", "centre": Vector3(float(c[0]), 0.0, -float(c[1])), "radius_m": 350.0})
	_build_settlement(world, "Town", town.boxes, use_models)
	for v: Dictionary in town.get("villages", []):
		var vc: Array = v.centre_east_north
		settlements.append({"name": v.name, "centre": Vector3(float(vc[0]), 0.0, -float(vc[1])), "radius_m": float(v.radius_m)})
		_build_settlement(world, String(v.name), v.boxes, use_models)


func _build_settlement(world: Node3D, sname: String, boxes: Array, use_models: bool) -> void:
	_settlement = sname
	_house_xf.clear()
	var groups := {"plaster": SurfaceTool.new(), "white": SurfaceTool.new(), "dark": SurfaceTool.new(),
		"fabric": SurfaceTool.new(), "tank": SurfaceTool.new()}
	for st: SurfaceTool in groups.values():
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var parapet := float(town.get("parapet_m", 0.5))
	var awnings := [Color(0.62, 0.30, 0.24), Color(0.30, 0.36, 0.48), Color(0.70, 0.64, 0.52), Color(0.42, 0.48, 0.30)]
	for b: Dictionary in boxes:
		var kind: String = b.kind
		var e := float(b.c[0])
		var n := float(b.c[1])
		var yaw := float(b.yaw)
		# (east, north) axes -> world: x = east, z = -north.
		var ax := Vector3(cos(yaw), 0.0, -sin(yaw))
		var ay := Vector3(-sin(yaw), 0.0, -cos(yaw))
		var base := Vector3(e, float(world.ground_height(e, -n)) + float(b.z0), -n)
		var size := Vector3(float(b.size[0]), float(b.size[1]), float(b.size[2]))
		var tone := float(b.tone)
		if use_models and kind == "house":
			_place_house_models(base, ax, ay, size, tone, e, n)
			continue
		if use_models and kind in HOUSE_DETAIL:
			continue
		var group := "plaster"
		var col := Color.WHITE
		if kind in WHITE:
			group = "white"
			col = Color(0.92, 0.90, 0.85)
		elif kind in DARK:
			group = "dark"
			col = Color(0.10, 0.08, 0.07) if kind == "window" else Color(0.30, 0.20, 0.13)
		elif kind in FABRIC:
			group = "fabric"
			col = awnings[int(tone * 97.0) % awnings.size()]
		elif kind in TANK:
			group = "tank"
			col = Color(0.12, 0.12, 0.13) if tone < 0.6 else Color(0.85, 0.86, 0.86)
		else:
			# Earth render: ochre to pinkish, per-compound tone.
			col = Color(0.72, 0.55, 0.42).lerp(Color(0.84, 0.68, 0.53), tone)
			if kind == "stall":
				col = col.darkened(0.15)
		var top := col.darkened(0.06)
		MeshKit.box(groups[group], base, ax, ay, size, col, top)
		box_count += 1
		if PARAPET.get(kind, false):
			_parapet(groups["white" if group == "white" else "plaster"], base + Vector3.UP * size.z, ax, ay, size, parapet, col)
	for v: String in _house_xf:
		var xfs: Array = _house_xf[v]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _house_meshes[v]
		mm.instance_count = xfs.size()
		for i in xfs.size():
			mm.set_instance_transform(i, xfs[i])
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Houses_%s_%s" % [sname, v]
		mmi.multimesh = mm
		mmi.material_override = _house_material(v)
		house_mm[sname + "/" + v] = mmi
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(mmi)
		house_instances += xfs.size()
	for g: String in groups:
		var mesh: ArrayMesh = groups[g].commit()
		if mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "%s_%s" % [sname, g]
		mi.mesh = mesh
		mi.material_override = _mats[g]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(mi)


## House model surfaces keep their texture but use the IR-aware world
## shader: desert skin = mud brick, concrete skin = concrete; roofs separate.
var _house_mats := {}
## Remove a model house from its MultiMesh (destroyed: its fractured chunks
## take over). Returns the house record.
func remove_house(i: int) -> Dictionary:
	var h: Dictionary = houses[i]
	if h.alive:
		h.alive = false
		var mm: MultiMesh = (house_mm[h.mm] as MultiMeshInstance3D).multimesh
		mm.set_instance_transform(h.index, Transform3D(Basis().scaled(Vector3.ONE * 1e-4), (h.xform as Transform3D).origin - Vector3(0, 50, 0)))
	return h


func house_material(variant: String) -> Material:
	return _house_material(variant)


func _house_material(variant: String) -> Material:
	var skin := "concrete" if variant.ends_with("concrete") else "desert"
	if not _house_mats.has(skin):
		var src: Material = (_house_meshes[variant] as Mesh).surface_get_material(0)
		var tex: Texture2D = (src as BaseMaterial3D).albedo_texture if src is BaseMaterial3D else null
		_house_mats[skin] = WorldMaterial.textured(tex, ThermalModel.Cls.CONCRETE if skin == "concrete" else ThermalModel.Cls.MUD_WALL, ThermalModel.Cls.ROOF, false)
	return _house_mats[skin]


func _load_house_models() -> bool:
	if not (ResourceLoader.exists(HOUSE_MODELS) and FileAccess.file_exists(HOUSE_INFO)):
		return false
	var scene: Node = (load(HOUSE_MODELS) as PackedScene).instantiate()
	for n in scene.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var key := String(mi.name)
		if not key.begins_with("h"):
			key = String(mi.get_parent().name)
		_house_meshes[key] = mi.mesh
	scene.free()
	var info: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(HOUSE_INFO))
	for v: Dictionary in info.variants:
		_house_sizes[v.name] = Vector3(float(v.size_xyz[0]), float(v.size_xyz[1]), float(v.size_xyz[2]))
		var shape := int(v.shape)
		var lst: Array = _one_storey if float(v.size_xyz[1]) < 5.0 else _two_storey
		if not (shape in lst):
			lst.append(shape)
	return not _house_meshes.is_empty()


## Fill one house row (box: size.x along `ax`, depth along `ay`) with model
## houses of the right storey class, side by side. Widths are picked to fill
## the row, then stretched together by the small remainder (typically
## within +-20 %); depth is scaled to the row depth (the layout already uses
## the models' 7.5-9 m depths). Skin per compound: mostly mud render, about a
## quarter rendered concrete (newer houses). Deterministic per position.
func _place_house_models(base: Vector3, ax: Vector3, ay: Vector3, size: Vector3, tone: float, e: float, n: float) -> void:
	var shapes: Array = _two_storey if size.z > 5.0 else _one_storey
	var skin := "concrete" if tone < 0.25 else "desert"
	var h := absi(hash(Vector2i(roundi(e * 10.0), roundi(n * 10.0))))
	var tiles: Array = []
	var remaining := size.x
	var guard := 0
	while remaining > 2.5 and guard < 12:
		guard += 1
		var fits: Array = []
		for sh: int in shapes:
			if _house_sizes["h%d_%s" % [sh, skin]].x <= remaining + 1.0:
				fits.append(sh)
		if fits.is_empty():
			break
		var pick: int = fits[(h >> (guard * 3)) % fits.size()]
		tiles.append(pick)
		remaining -= _house_sizes["h%d_%s" % [pick, skin]].x
	if tiles.is_empty():
		var smallest: int = shapes[0]
		for sh: int in shapes:
			if _house_sizes["h%d_%s" % [sh, skin]].x < _house_sizes["h%d_%s" % [smallest, skin]].x:
				smallest = sh
		tiles.append(smallest)
	var total := 0.0
	for sh: int in tiles:
		total += _house_sizes["h%d_%s" % [sh, skin]].x
	var sx := size.x / total
	var cursor := -size.x * 0.5
	for k in tiles.size():
		var v := "h%d_%s" % [tiles[k], skin]
		var sz: Vector3 = _house_sizes[v]
		var w := sz.x * sx
		var centre := base + ax * (cursor + w * 0.5)
		cursor += w
		var flip := -1.0 if ((h >> k) & 1) == 1 else 1.0          # face either way along the row
		# Right-handed basis: X along the row, Y up, Z = X x Y (= -ay).
		var b := Basis(ax * sx * flip, Vector3.UP, -ay * (size.y / sz.z) * flip)
		if not _house_xf.has(v):
			_house_xf[v] = []
		houses.append({"variant": v, "shape": "h%d" % tiles[k], "skin": skin, "xform": Transform3D(b, centre),
			"index": (_house_xf[v] as Array).size(), "alive": true, "size": sz, "mm": _settlement + "/" + v,
			"settlement": _settlement})
		(_house_xf[v] as Array).append(Transform3D(b, centre))


## Low wall around the roof edge, inset 0.15 m.
func _parapet(st: SurfaceTool, roof: Vector3, ax: Vector3, ay: Vector3, size: Vector3, h: float, col: Color) -> void:
	var t := 0.3
	var hx := size.x * 0.5 - 0.15
	var hy := size.y * 0.5 - 0.15
	MeshKit.box(st, roof + ay * (hy - t * 0.5), ax, ay, Vector3(hx * 2.0, t, h), col, col)
	MeshKit.box(st, roof - ay * (hy - t * 0.5), ax, ay, Vector3(hx * 2.0, t, h), col, col)
	MeshKit.box(st, roof + ax * (hx - t * 0.5), ax, ay, Vector3(t, hy * 2.0 - 2.0 * t, h), col, col)
	MeshKit.box(st, roof - ax * (hx - t * 0.5), ax, ay, Vector3(t, hy * 2.0 - 2.0 * t, h), col, col)


