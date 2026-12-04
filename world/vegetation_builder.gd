class_name VegetationBuilder
extends Node3D
## Palms, acacias, scrub and boulders from data/world/vegetation.bin
## (tools/world/scatter_vegetation.py), drawn as MultiMeshes.
##
## Instances are binned into 1 km tiles per type, so frustum culling works:
## the sensor's narrow FOV sees a few tiles, not all ~200k instances.
## (Distance culling is useless here: the sensor is always ~7 km away.)
## Meshes are procedural and low-poly (palm ~110 triangles), sized for being
## seen from kilometres up, where silhouette and shadow are what read.

const DATA := "res://data/world/vegetation.bin"
const TILE := 1024.0
const SINK := 0.25   ## m: hides sub-metre height differences at the trunk base

var counts := {}


func build() -> void:
	if not FileAccess.file_exists(DATA):
		return
	var f := FileAccess.get_file_as_bytes(DATA).to_float32_array()
	var stride := 6
	var meshes := [_palm_mesh(), _acacia_mesh(), _bush_mesh(), _boulder_mesh()]
	# Palm, acacia, bush, boulder. Foliage is single quads: double-sided.
	var mats := [WorldMaterial.flat(1.0, ThermalModel.Cls.PALM, true), WorldMaterial.flat(1.0, ThermalModel.Cls.SHRUB, true),
		WorldMaterial.flat(1.0, ThermalModel.Cls.SHRUB, true), WorldMaterial.flat(1.0, ThermalModel.Cls.BOULDER)]
	# Bin: key = type * 1e6 + tile index.
	var bins := {}
	for i in range(0, f.size(), stride):
		var t := int(f[i])
		var tx := int(floor(f[i + 1] / TILE))
		var tz := int(floor(f[i + 3] / TILE))
		var key := t * 1000000 + (tx + 500) * 1000 + (tz + 500)
		# Array, not PackedInt32Array: packed arrays are VALUE types in
		# GDScript, so appending through bins[key] would append to a copy and
		# every bin would stay empty (CLAUDE.md lesson 29).
		if not bins.has(key):
			bins[key] = []
		(bins[key] as Array).append(i)
		counts[t] = counts.get(t, 0) + 1
	for key: int in bins:
		var t := key / 1000000
		var idx: Array = bins[key]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.mesh = meshes[t]
		mm.instance_count = idx.size()
		for k in idx.size():
			var i: int = idx[k]
			var s := f[i + 5]
			var b := Basis(Vector3.UP, f[i + 4]).scaled(Vector3(s, s, s))
			if t == 3:   # boulders: squash and tilt a little so they don't repeat
				b = Basis(Vector3.UP, f[i + 4]) * Basis(Vector3.RIGHT, 0.25 * sin(f[i + 1])).scaled(Vector3(s, s * 0.6, s * 0.85))
			mm.set_instance_transform(k, Transform3D(b, Vector3(f[i + 1], f[i + 2] - SINK, f[i + 3])))
			# Per-instance tint: some palms dry and yellowish, rocks lighter/darker.
			var h := fposmod(f[i + 1] * 12.9898 + f[i + 3] * 78.233, 1.0)
			mm.set_instance_color(k, Color(1.0, 1.0, 1.0).lerp(Color(1.25, 1.1, 0.75), h * h) if t < 3 else Color(1, 1, 1) * (0.8 + 0.4 * h))
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.material_override = mats[t]
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(mmi)


# Instance colour multiplies vertex colour (Godot: COLOR = vertex * instance).

func _palm_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var trunk := Color(0.33, 0.29, 0.25)   # grey-brown fibre; brighter read orange in low sun
	var frond := Color(0.25, 0.33, 0.17)
	var h := 12.0
	# Trunk: 6-sided, tapering, with a slight lean.
	var lean := Vector3(0.35, 0.0, 0.0)
	for i in 6:
		var a0 := TAU * i / 6.0
		var a1 := TAU * (i + 1) / 6.0
		var b0 := Vector3(cos(a0), 0, sin(a0)) * 0.28
		var b1 := Vector3(cos(a1), 0, sin(a1)) * 0.28
		var t0 := Vector3(cos(a0), 0, sin(a0)) * 0.2 + Vector3.UP * h + lean
		var t1 := Vector3(cos(a1), 0, sin(a1)) * 0.2 + Vector3.UP * h + lean
		var n := Vector3(cos((a0 + a1) * 0.5), 0.0, sin((a0 + a1) * 0.5))
		MeshKit.quad(st, b0, b1, t1, t0, n, trunk)
	# Crown: 18 fronds, each a 2-segment strip arching up then drooping.
	var top := Vector3.UP * h + lean
	for i in 18:
		var a := TAU * i / 18.0 + (0.2 if i % 2 else 0.0)
		var d := Vector3(cos(a), 0, sin(a))
		var side := Vector3(-d.z, 0, d.x)
		var rise := 0.9 if i % 2 else 0.3
		var p0 := top
		var p1 := top + d * 2.1 + Vector3.UP * rise
		var p2 := top + d * 4.3 + Vector3.UP * (rise - 1.9)
		var w1 := 0.55
		MeshKit.quad(st, p0 + side * 0.08, p0 - side * 0.08, p1 - side * w1, p1 + side * w1, Vector3.UP, frond)
		MeshKit.tri(st, p1 + side * w1, p1 - side * w1, p2, Vector3.UP, frond.darkened(0.1))
	return st.commit()


func _acacia_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var bark := Color(0.38, 0.32, 0.26)
	var leaf := Color(0.30, 0.34, 0.20)
	MeshKit.box(st, Vector3.ZERO, Vector3.RIGHT, Vector3.BACK, Vector3(0.35, 0.35, 3.2), bark, bark)
	# Flat-topped umbrella canopy: an octagonal slab, wider than tall.
	var c := Vector3.UP * 3.0
	var r := 3.2
	for i in 8:
		var a0 := TAU * i / 8.0
		var a1 := TAU * (i + 1) / 8.0
		var q0 := c + Vector3(cos(a0), 0, sin(a0)) * r
		var q1 := c + Vector3(cos(a1), 0, sin(a1)) * r
		var u := Vector3.UP * 1.1
		MeshKit.tri(st, c + u, q0 + u * 0.8, q1 + u * 0.8, Vector3.UP, leaf)
		MeshKit.quad(st, q0, q1, q1 + u * 0.8, q0 + u * 0.8, Vector3(cos((a0 + a1) * 0.5), 0, sin((a0 + a1) * 0.5)), leaf.darkened(0.15))
		MeshKit.tri(st, c, q1, q0, Vector3.DOWN, leaf.darkened(0.3))
	return st.commit()


func _bush_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var col := Color(0.38, 0.38, 0.27)
	var top := Vector3.UP * 1.0
	for i in 7:
		var a0 := TAU * i / 7.0
		var a1 := TAU * (i + 1) / 7.0
		var r0 := 1.1 + 0.25 * sin(i * 2.1)
		var r1 := 1.1 + 0.25 * sin((i + 1) * 2.1)
		var q0 := Vector3(cos(a0) * r0, 0.3, sin(a0) * r0)
		var q1 := Vector3(cos(a1) * r1, 0.3, sin(a1) * r1)
		var g0 := Vector3(cos(a0) * r0 * 0.8, 0.0, sin(a0) * r0 * 0.8)
		var g1 := Vector3(cos(a1) * r1 * 0.8, 0.0, sin(a1) * r1 * 0.8)
		var n := Vector3(cos((a0 + a1) * 0.5), 0.5, sin((a0 + a1) * 0.5)).normalized()
		MeshKit.tri(st, top, q0, q1, n, col)
		MeshKit.quad(st, g0, g1, q1, q0, Vector3(n.x, 0.0, n.z).normalized(), col.darkened(0.15))
	return st.commit()


func _boulder_mesh() -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var col := Color(0.46, 0.39, 0.32)
	# Irregular octahedron-ish rock, 1 m across before scaling.
	var top := Vector3(0.08, 0.75, -0.05)
	var ring := []
	for i in 6:
		var a := TAU * i / 6.0 + 0.3 * sin(i * 1.7)
		ring.append(Vector3(cos(a) * (0.5 + 0.12 * sin(i * 3.1)), 0.25 + 0.1 * cos(i * 2.3), sin(a) * (0.5 + 0.12 * cos(i * 1.3))))
	for i in 6:
		var q0: Vector3 = ring[i]
		var q1: Vector3 = ring[(i + 1) % 6]
		var n := (q0 + q1 + top).normalized()
		MeshKit.tri(st, top, q0, q1, n, col)
		var b0 := Vector3(q0.x * 0.9, 0.0, q0.z * 0.9)
		var b1 := Vector3(q1.x * 0.9, 0.0, q1.z * 0.9)
		MeshKit.quad(st, b0, b1, q1, q0, Vector3(n.x, 0.0, n.z).normalized(), col.darkened(0.12))
	return st.commit()
