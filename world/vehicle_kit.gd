class_name VehicleKit
extends RefCounted
## Procedural vehicle meshes for traffic (world/traffic.gd): sedan, pickup,
## small box truck, minibus. Low-poly boxes with chamfered cabins, wheels,
## glass, bumpers, at real dimensions (typical of the regional fleet: Toyota
## Hilux / Corolla class, Hyundai/Isuzu light trucks, Toyota HiAce class).
## At sensor range a vehicle is 20-60 px long: the silhouette, cab/bed
## split and colour are what identify it, not detail.
##
## Vertex colour: RGB = part tone (white body is painted by the MultiMesh
## instance colour; glass, tyres and bumpers are dark so the paint barely
## tints them), A = engine mask (1 over the engine bay and exhaust, 0.3 on
## the tyres: the IR shader adds the running heat there).
## Model axes: like the aircraft, nose to -Z, Y up, origin at ground level
## under the vehicle centre.

const TYPES := {
	"sedan": {"l": 4.5, "w": 1.76, "h": 1.45, "share": 0.38},
	"pickup": {"l": 5.3, "w": 1.86, "h": 1.80, "share": 0.38},
	"truck": {"l": 6.6, "w": 2.2, "h": 2.9, "share": 0.10},
	"minibus": {"l": 5.0, "w": 1.9, "h": 2.1, "share": 0.14},
}
## Paint: the region's fleet is mostly white and silver.
const PAINTS := [[Color(0.92, 0.92, 0.90), 0.45], [Color(0.70, 0.71, 0.72), 0.20], [Color(0.20, 0.20, 0.21), 0.10],
	[Color(0.60, 0.12, 0.10), 0.07], [Color(0.18, 0.28, 0.48), 0.07], [Color(0.72, 0.64, 0.48), 0.06], [Color(0.25, 0.36, 0.25), 0.05]]

const BODY := Color(1, 1, 1, 0)
const GLASS := Color(0.08, 0.09, 0.10, 0)
const TYRE := Color(0.05, 0.05, 0.05, 0.3)    ## tyres and brakes run warm: 0.3 of the engine mask
const TRIM := Color(0.15, 0.15, 0.15, 0)
const ENGINE := Color(1, 1, 1, 1)


static func mesh(type: String) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var d: Dictionary = TYPES[type]
	var l: float = d.l
	var w: float = d.w
	var h: float = d.h
	var clear := 0.22                       # ground clearance
	var wr := 0.34 if type != "truck" else 0.45
	match type:
		"sedan":
			_box(st, Vector3(0, clear + 0.35, 0), Vector3(w, 0.55, l), BODY)                     # lower body
			_box(st, Vector3(0, clear + 0.35, -l * 0.36), Vector3(w * 0.98, 0.56, l * 0.26), ENGINE)  # bonnet (engine bay)
			_cabin(st, Vector3(0, clear + 0.62, l * 0.04), Vector3(w * 0.9, 0.55, l * 0.48), 0.22)
		"pickup":
			_box(st, Vector3(0, clear + 0.45, -l * 0.28), Vector3(w, 0.7, l * 0.44), BODY)
			_box(st, Vector3(0, clear + 0.45, -l * 0.40), Vector3(w * 0.98, 0.72, l * 0.2), ENGINE)
			_cabin(st, Vector3(0, clear + 0.8, -l * 0.08), Vector3(w * 0.92, 0.7, l * 0.3), 0.15)
			# Open bed: floor and three sides.
			var bz := l * 0.28
			var bl := l * 0.42
			_box(st, Vector3(0, clear + 0.25, bz), Vector3(w, 0.12, bl), BODY)
			_box(st, Vector3(w * 0.47, clear + 0.55, bz), Vector3(0.06, 0.5, bl), BODY)
			_box(st, Vector3(-w * 0.47, clear + 0.55, bz), Vector3(0.06, 0.5, bl), BODY)
			_box(st, Vector3(0, clear + 0.55, bz + bl * 0.5), Vector3(w, 0.5, 0.06), BODY)
		"truck":
			_box(st, Vector3(0, clear + 0.25, 0), Vector3(w * 0.9, 0.2, l), TRIM)                # chassis
			_box(st, Vector3(0, clear + 0.95, -l * 0.38), Vector3(w, 1.5, l * 0.24), ENGINE)      # cab over engine
			_box(st, Vector3(0, clear + 1.35, -l * 0.5 + 0.02), Vector3(w * 0.86, 0.6, 0.02), GLASS)
			_box(st, Vector3(0, clear + 1.45, l * 0.12), Vector3(w, 2.3, l * 0.72), BODY)        # cargo box
		"minibus":
			_box(st, Vector3(0, clear + 0.95, 0.05), Vector3(w, 1.65, l * 0.9), BODY)
			_box(st, Vector3(0, clear + 0.55, -l * 0.43), Vector3(w * 0.96, 0.85, l * 0.14), ENGINE)
			_box(st, Vector3(w * 0.5, clear + 1.35, 0.1), Vector3(0.02, 0.5, l * 0.72), GLASS)   # side windows
			_box(st, Vector3(-w * 0.5, clear + 1.35, 0.1), Vector3(0.02, 0.5, l * 0.72), GLASS)
			_box(st, Vector3(0, clear + 1.3, -l * 0.40), Vector3(w * 0.9, 0.6, 0.02), GLASS)
	# Bumpers.
	_box(st, Vector3(0, clear + 0.18, -l * 0.5), Vector3(w * 0.98, 0.18, 0.12), TRIM)
	_box(st, Vector3(0, clear + 0.18, l * 0.5), Vector3(w * 0.98, 0.18, 0.12), TRIM)
	# Wheels (boxes with a hexagonal-ish section are enough at this range).
	var wb := l * (0.31 if type != "truck" else 0.35)
	for zz: float in [-wb, wb]:
		for xx: float in [-w * 0.44, w * 0.44]:
			_box(st, Vector3(xx, wr, zz), Vector3(0.24, wr * 2.0, wr * 1.7), TYRE)
			_box(st, Vector3(xx, wr, zz), Vector3(0.24, wr * 1.7, wr * 2.0), TYRE)
	st.generate_normals()
	return st.commit()


## A cabin with sloped windscreen and rear window (chamfer = top inset at
## both ends, fraction of the length).
static func _cabin(st: SurfaceTool, c: Vector3, s: Vector3, chamfer: float) -> void:
	var hx := s.x * 0.5
	var hz := s.z * 0.5
	var b := c.y - s.y * 0.5
	var t := c.y + s.y * 0.5
	var ins := s.z * chamfer
	var p := [
		Vector3(-hx, b, -hz), Vector3(hx, b, -hz), Vector3(hx, b, hz), Vector3(-hx, b, hz),
		Vector3(-hx * 0.95, t, -hz + ins), Vector3(hx * 0.95, t, -hz + ins), Vector3(hx * 0.95, t, hz - ins), Vector3(-hx * 0.95, t, hz - ins),
	]
	for i in p.size():
		p[i] += Vector3(c.x, 0, c.z)
	# Roof (body colour), glass all round.
	_quad(st, p[4], p[5], p[6], p[7], BODY, c)
	_quad(st, p[0], p[1], p[5], p[4], GLASS, c)    # windscreen
	_quad(st, p[2], p[3], p[7], p[6], GLASS, c)    # rear
	_quad(st, p[1], p[2], p[6], p[5], GLASS, c)    # right
	_quad(st, p[3], p[0], p[4], p[7], GLASS, c)    # left


static func _box(st: SurfaceTool, c: Vector3, s: Vector3, col: Color) -> void:
	var h := s * 0.5
	var v := [
		c + Vector3(-h.x, -h.y, -h.z), c + Vector3(h.x, -h.y, -h.z), c + Vector3(h.x, -h.y, h.z), c + Vector3(-h.x, -h.y, h.z),
		c + Vector3(-h.x, h.y, -h.z), c + Vector3(h.x, h.y, -h.z), c + Vector3(h.x, h.y, h.z), c + Vector3(-h.x, h.y, h.z),
	]
	_quad(st, v[4], v[5], v[6], v[7], col, c)      # top
	_quad(st, v[0], v[1], v[5], v[4], col, c)      # front (-z)
	_quad(st, v[2], v[3], v[7], v[6], col, c)      # back
	_quad(st, v[1], v[2], v[6], v[5], col, c)      # right
	_quad(st, v[3], v[0], v[4], v[7], col, c)      # left


## Quad a-b-c-d, wound to face away from `centre` (the part's centre).
## Godot front faces are clockwise as seen by the camera (lesson 19): with
## n = (b-a) x (c-a) pointing outward, a-c-b is clockwise from outside.
static func _quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, centre: Vector3) -> void:
	var n := (b - a).cross(c - a)
	var out_dir := (a + b + c + d) * 0.25 - centre
	st.set_color(col)
	var order: Array = [a, c, b, a, d, c] if n.dot(out_dir) > 0.0 else [a, b, c, a, c, d]
	for q: Vector3 in order:
		st.add_vertex(q)


static func pick_type(r: float) -> String:
	var acc := 0.0
	for t: String in TYPES:
		acc += float(TYPES[t].share)
		if r < acc:
			return t
	return "sedan"


static func pick_paint(r: float) -> Color:
	var acc := 0.0
	for p: Array in PAINTS:
		acc += float(p[1])
		if r < acc:
			return p[0]
	return PAINTS[0][0]
