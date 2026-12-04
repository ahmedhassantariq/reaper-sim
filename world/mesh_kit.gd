class_name MeshKit
extends RefCounted
## Small geometry helpers shared by the road and town builders.
##
## Winding: Godot treats a triangle as front-facing when its vertices run
## clockwise as seen by the camera. With the right-hand rule that means
## (v1 - v0) x (v2 - v0) points AWAY from the viewer, i.e. against the
## outward normal. tri()/quad() take the outward normal and order the
## vertices accordingly, so callers never think about winding (CLAUDE.md
## lesson 19: the first water ribbon got this wrong and was invisible).


static func tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, n: Vector3, col: Color) -> void:
	if (b - a).cross(c - a).dot(n) > 0.0:
		var t := b
		b = c
		c = t
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(a)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(b)
	st.set_normal(n)
	st.set_color(col)
	st.add_vertex(c)


## Quad p0-p1-p2-p3 (in order around the face).
static func quad(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, n: Vector3, col: Color) -> void:
	tri(st, p0, p1, p2, n, col)
	tri(st, p0, p2, p3, n, col)


## Oriented box standing on `base` (centre of its bottom face). Axes: local x
## along `ax` (unit, horizontal), local y along `ay`; size = (x, y, height).
## The bottom face is omitted (never visible from the air).
static func box(st: SurfaceTool, base: Vector3, ax: Vector3, ay: Vector3, size: Vector3, col: Color, top_col: Color) -> void:
	var hx := ax * size.x * 0.5
	var hy := ay * size.y * 0.5
	var up := Vector3.UP * size.z
	var c := [base - hx - hy, base + hx - hy, base + hx + hy, base - hx + hy]
	quad(st, c[0] + up, c[1] + up, c[2] + up, c[3] + up, Vector3.UP, top_col)
	for i in 4:
		var a: Vector3 = c[i]
		var b: Vector3 = c[(i + 1) % 4]
		var mid := (a + b) * 0.5
		var n := (mid - base).normalized()
		quad(st, a, b, b + up, a + up, n, col)


## Material shared by buildings and roads: one of the packed ground
## textures, world-space triplanar (no UVs needed on generated boxes),
## tinted by vertex colour. ir_cls / ir_roof: thermal classes for the IR
## camera (ThermalModel.Cls; roof = up-facing surfaces). See WorldMaterial.
static func triplanar_material(albedo_path: String, normal_path: String, tile_m: float,
		ir_cls: int = ThermalModel.Cls.EARTH, ir_roof: int = -1) -> ShaderMaterial:
	return WorldMaterial.triplanar(albedo_path, normal_path, tile_m, ir_cls, ir_roof)
