class_name RoadNetwork
extends Node3D
## Roads from data/world/roads.json as ribbons draped on the terrain.
##
## Each ribbon vertex sits on ground_height() at its own position plus a small
## lift, so roads follow cross-slopes without a cut-and-fill bed. Ribbons are
## subdivided to the 4 m terrain vertex spacing; with the finest terrain LOD
## centred on the sensor's look point (lesson 17) the road never sinks into
## the ground where anyone is looking. One merged mesh per surface class.
## The same data is the road graph M6 traffic will drive on.

const DATA := "res://data/world/roads.json"
const LIFT := {"paved": 0.25, "gravel": 0.18, "street": 0.15, "alley": 0.12}
## Surface tint (multiplies the packed "earth" texture). Paved = worn grey
## asphalt with sand blown onto it; the rest are compacted earth.
const TINT := {
	"paved": Color(0.42, 0.41, 0.40),
	"gravel": Color(1.05, 1.0, 0.92),
	"street": Color(0.98, 0.93, 0.85),
	"alley": Color(0.92, 0.87, 0.80),
}

var roads: Array = []


func build(world: Node3D) -> void:
	if not FileAccess.file_exists(DATA):
		return
	roads = (JSON.parse_string(FileAccess.get_file_as_string(DATA)) as Dictionary).roads
	var sts := {}
	for cls: String in LIFT:
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		sts[cls] = st
	for r: Dictionary in roads:
		_ribbon(sts[r["class"]], world, r.points, float(r.width_m) * 0.5, float(LIFT[r["class"]]), TINT[r["class"]])
	var tex := "res://data/textures/3_earth_albedo_height.png"
	var nrm := "res://data/textures/3_earth_normal_rough.png"
	# Same look for all; in IR the paved highway is asphalt, the rest compacted earth.
	var mats := {"paved": MeshKit.triplanar_material(tex, nrm, 3.0, ThermalModel.Cls.ASPHALT),
		"other": MeshKit.triplanar_material(tex, nrm, 3.0, ThermalModel.Cls.GRAVEL_ROAD)}
	for cls: String in sts:
		var mesh: ArrayMesh = sts[cls].commit()
		if mesh.get_surface_count() == 0:
			continue
		var mi := MeshInstance3D.new()
		mi.name = "Roads_" + cls
		mi.mesh = mesh
		mi.material_override = mats["paved" if cls == "paved" else "other"]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)


## Draped ribbon: centreline resampled to <= 4 m, three vertices across
## (edge, centre, edge) each on the ground. Sides are slightly darker (wheel
## ruts / blown sand at the edges read better from the air).
func _ribbon(st: SurfaceTool, world: Node3D, pts: Array, hw: float, lift: float, tint: Color) -> void:
	var line := PackedVector2Array()
	for i in pts.size():
		var p := Vector2(float(pts[i][0]), -float(pts[i][1]))   # (x, z)
		if i > 0:
			var prev := line[line.size() - 1]
			var n := ceili(prev.distance_to(p) / 4.0)
			for k in range(1, n):
				line.append(prev.lerp(p, float(k) / n))
		line.append(p)
	if line.size() < 2:
		return
	var rows: Array = []
	for i in line.size():
		var a := line[maxi(i - 1, 0)]
		var b := line[mini(i + 1, line.size() - 1)]
		var t := (b - a).normalized()
		var side := Vector2(-t.y, t.x) * hw
		var row := []
		for s: float in [-1.0, 0.0, 1.0]:
			var q := line[i] + side * s
			row.append(Vector3(q.x, float(world.ground_height(q.x, q.y)) + lift, q.y))
		rows.append(row)
	var edge := Color(tint.r * 0.88, tint.g * 0.88, tint.b * 0.88)
	for i in rows.size() - 1:
		var r0: Array = rows[i]
		var r1: Array = rows[i + 1]
		for j in 2:
			var a: Vector3 = r0[j]
			var b: Vector3 = r0[j + 1]
			var c: Vector3 = r1[j + 1]
			var d: Vector3 = r1[j]
			var n := (b - a).cross(d - a).normalized()
			if n.y < 0.0:
				n = -n
			MeshKit.quad(st, a, b, c, d, n, tint if j == 0 else edge)
