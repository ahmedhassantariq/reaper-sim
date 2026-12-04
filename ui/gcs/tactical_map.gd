class_name TacticalMap
extends GcsPanel
## Tactical map (pre-rendered terrain + vector overlays, CLAUDE.md decision).
## Overlays follow the map reference (ref 1): loiter ring with a label tag,
## aircraft symbol with its track, the sensor's footprint and line of sight,
## the point of interest, plus the river, the objective area and a 1 km grid.
##   left click   cue the sensor to that ground point
##   right click  loiter there (autopilot orbit, current radius/direction)
##   left drag    pan        wheel  zoom        [ACFT] re-centres on the aircraft

const MAP_PATH := "res://data/map/tactical_map.png"

var map_tex: Texture2D
var map_half := 14336.0          ## half-size of the map image in world metres
var view_center := Vector2.ZERO  ## world (x, z) at the middle of the view
var m_per_px := 45.0
var follow := true
var _trail: PackedVector2Array = []
var _trail_t := 0.0
var _press_pos := Vector2(-1, -1)
var _panning := false
var _map_rect := Rect2()
var _river: PackedVector2Array = []
var _town := Vector3.INF          ## (x, z, radius)
var _roads: Array = []            ## [PackedVector2Array (x, z), class]
var _buildings: Array = []        ## PackedVector2Array footprints (x, z)
var _villages: Array = []         ## [Vector2 (x, z), name]
var play_half := 10000.0          ## half the play area (terrain.json play_area_m)
## Layers (performance pass: redrawing everything at 12 Hz took 9.5 ms per
## redraw, worst 24 ms, the GCS's frame spikes). Inside a clipping container
## at the map rectangle:
##   _static  map image, grid, play area, river, roads, buildings, objective;
##            drawn in pixels at the current zoom relative to the world
##            origin and only redrawn when the zoom changes. Panning or
##            following the aircraft just moves the node.
##   _dyn     loiter, route, trail, sensor, aircraft, map furniture: redrawn
##            with the panel (12 Hz), native polylines, no GDScript clipping.
var _clipper := Control.new()
var _static := Node2D.new()
var _dyn := Control.new()
var _static_mpp := -1.0           ## zoom the static layer was drawn at
var _building_mesh: ArrayMesh     ## all footprints, world metres (x, z), one draw


func _init() -> void:
	title = "TACTICAL MAP"
	redraw_hz = 12.0


func _ready() -> void:
	super._ready()
	if FileAccess.file_exists(MAP_PATH):
		map_tex = ImageTexture.create_from_image(Image.load_from_file(ProjectSettings.globalize_path(MAP_PATH)))
	if FileAccess.file_exists("res://data/world/river.json"):
		var r: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/river.json"))
		for p: Array in r.points:
			_river.append(Vector2(float(p[0]), -float(p[1])))
	if FileAccess.file_exists("res://data/world/roads.json"):
		for r: Dictionary in (JSON.parse_string(FileAccess.get_file_as_string("res://data/world/roads.json")) as Dictionary).roads:
			var pl := PackedVector2Array()
			for p: Array in r.points:
				pl.append(Vector2(float(p[0]), -float(p[1])))
			_roads.append([pl, r["class"]])
	if FileAccess.file_exists("res://data/world/town.json"):
		var tdoc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/town.json"))
		var all_boxes: Array = (tdoc.boxes as Array).duplicate()
		for v: Dictionary in tdoc.get("villages", []):
			all_boxes.append_array(v.boxes)
			_villages.append([Vector2(float(v.centre_east_north[0]), -float(v.centre_east_north[1])), String(v.name)])
		for b: Dictionary in all_boxes:
			if not (b.kind in ["house", "wall", "mosque_hall", "minaret", "stall"]):
				continue
			var yaw := float(b.yaw)
			var ax := Vector2(cos(yaw), -sin(yaw)) * float(b.size[0]) * 0.5   # (x, z): z = -north
			var ay := Vector2(-sin(yaw), -cos(yaw)) * float(b.size[1]) * 0.5
			var c := Vector2(float(b.c[0]), -float(b.c[1]))
			_buildings.append(PackedVector2Array([c - ax - ay, c + ax - ay, c + ax + ay, c - ax + ay]))
	if FileAccess.file_exists("res://data/terrain/terrain.json"):
		var tm: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/terrain/terrain.json"))
		play_half = float(tm.get("play_area_m", 20000.0)) * 0.5
	if FileAccess.file_exists("res://data/world/town_site.json"):
		var t: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/town_site.json"))
		_town = Vector3(float(t.centre_east_north[0]), -float(t.centre_east_north[1]), float(t.radius_m))


func _process(delta: float) -> void:
	super._process(delta)
	var ac: Aircraft = gcs.aircraft
	if ac == null:
		return
	if gcs.world and "half_size" in gcs.world:
		map_half = gcs.world.half_size
	var p := Vector2(ac.fm.position.x, ac.fm.position.z)
	_trail_t += delta
	if _trail_t > 2.0:
		_trail_t = 0.0
		_trail.append(p)
		if _trail.size() > 300:
			_trail.remove_at(0)
	if follow:
		view_center = p
	_place_layers()


func _place_layers() -> void:
	if not _clipper.is_inside_tree():
		_clipper.clip_contents = true
		_clipper.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_dyn.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(_clipper)
		_clipper.add_child(_static)
		_clipper.add_child(_dyn)
		_static.draw.connect(_draw_static)
		_dyn.draw.connect(_draw_dynamic)
		_build_building_mesh()
	if _map_rect.has_area() and (_clipper.position != _map_rect.position or _clipper.size != _map_rect.size):
		_clipper.position = _map_rect.position
		_clipper.size = _map_rect.size
		_dyn.size = _map_rect.size
	_static.position = _map_rect.size * 0.5 - view_center / m_per_px
	if not is_equal_approx(_static_mpp, m_per_px):
		_static_mpp = m_per_px
		_static.queue_redraw()


func _build_building_mesh() -> void:
	if _buildings.is_empty():
		return
	var verts := PackedVector2Array()
	for fp: PackedVector2Array in _buildings:
		verts.append_array(PackedVector2Array([fp[0], fp[1], fp[2], fp[0], fp[2], fp[3]]))
	var cols := PackedColorArray()
	cols.resize(verts.size())
	cols.fill(Color(0.78, 0.72, 0.62, 0.8))
	var arr := []
	arr.resize(Mesh.ARRAY_MAX)
	arr[Mesh.ARRAY_VERTEX] = verts
	arr[Mesh.ARRAY_COLOR] = cols
	_building_mesh = ArrayMesh.new()
	_building_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)


## Panel coordinates (input, the capture tour) <-> world (x, z).
func w2s(p: Vector2) -> Vector2:
	return _map_rect.get_center() + (p - view_center) / m_per_px


func s2w(s: Vector2) -> Vector2:
	return view_center + (s - _map_rect.get_center()) * m_per_px


## Map-rectangle-local coordinates (the dynamic layer).
func _l(p: Vector2) -> Vector2:
	return _map_rect.size * 0.5 + (p - view_center) / m_per_px


func _draw_content(r: Rect2) -> void:
	var ac: Aircraft = gcs.aircraft
	var t: SensorTurret = gcs.turret
	if ac == null or t == null:
		return
	_map_rect = Rect2(r.position + Vector2(0, 32), r.size - Vector2(0, 52))
	subtitle = "%.1f KM WIDE" % (_map_rect.size.x * m_per_px / 1000.0)
	btn(Rect2(r.position, Vector2(64, 24)), "ACFT", "follow", follow)
	btn(Rect2(r.position + Vector2(70, 0), Vector2(30, 24)), "+", "zin")
	btn(Rect2(r.position + Vector2(104, 0), Vector2(30, 24)), "-", "zout")
	btn(Rect2(r.position + Vector2(140, 0), Vector2(64, 24)), "OBJ", "obj", false, _town.is_finite())
	# Outside the terrain square: the same plain the 3D skirt shows, at map tone.
	draw_rect(_map_rect, Color(0.17, 0.15, 0.13))
	_dyn.queue_redraw()
	# Cursor readout.
	var info := "L-CLICK CUE SENSOR · R-CLICK LOITER · DRAG PAN"
	if _map_rect.has_point(_hover):
		var w := s2w(_hover)
		var ll: Vector2 = gcs.geo().to_latlon(Vector3(w.x, 0, w.y))
		var gh: float = gcs.world.ground_height(w.x, w.y)
		info = "%s  %s  ELV %d FT" % [GeoRef.dms(ll.x, true), GeoRef.dms(ll.y, false), roundi(gh / 0.3048)]
	GcsStyle.text(self, Vector2(r.position.x, r.end.y - 2), info, 11, GcsStyle.TEXT_DIM, -1, GcsStyle.mono())


# ---------------------------------------------------------- static layer ---
# Coordinates: pixels at the current zoom from the world origin (x, z) / mpp.

func _sp(p: Vector2) -> Vector2:
	return p / m_per_px


func _draw_static() -> void:
	var n := _static
	if map_tex:
		n.draw_texture_rect(map_tex, Rect2(_sp(Vector2(-map_half, -map_half)), Vector2.ONE * map_half * 2.0 / m_per_px), false)
	# 1 km grid (5 km zoomed out) over the map square.
	var step := 1000.0 if m_per_px < 40.0 else 5000.0
	var gcol := Color(GcsStyle.LINE_DIM, 0.8)
	var x := -floorf(map_half / step) * step
	while x <= map_half:
		n.draw_line(_sp(Vector2(x, -map_half)), _sp(Vector2(x, map_half)), gcol, 1.0)
		n.draw_line(_sp(Vector2(-map_half, x)), _sp(Vector2(map_half, x)), gcol, 1.0)
		x += step
	# Play area boundary, dashed.
	var ph := play_half
	var pa := [Vector2(-ph, -ph), Vector2(ph, -ph), Vector2(ph, ph), Vector2(-ph, ph)]
	for i in 4:
		n.draw_dashed_line(_sp(pa[i]), _sp(pa[(i + 1) % 4]), GcsStyle.TEXT_DIM, 1.0, 250.0 / m_per_px)
	if not _river.is_empty():
		var pts := PackedVector2Array()
		for i in range(0, _river.size(), 3):
			pts.append(_sp(_river[i]))
		n.draw_polyline(pts, Color(0.45, 0.62, 0.66, 0.9), 2.0, true)
	for rd: Array in _roads:
		var cls: String = rd[1]
		if (cls == "street" or cls == "alley") and m_per_px > 12.0:
			continue
		var col := {"paved": Color(0.80, 0.80, 0.74, 0.85), "gravel": Color(0.62, 0.58, 0.50, 0.75),
			"street": Color(0.62, 0.58, 0.50, 0.6), "alley": Color(0.55, 0.52, 0.46, 0.45)}[cls] as Color
		var pl: PackedVector2Array = rd[0]
		var stride := maxi(1, int(m_per_px / 8.0))   # ~1 vertex per screen pixel or so
		var pts2 := PackedVector2Array()
		for i in range(0, pl.size(), stride):
			pts2.append(_sp(pl[i]))
		pts2.append(_sp(pl[pl.size() - 1]))
		n.draw_polyline(pts2, col, 2.0 if cls == "paved" else 1.2, true)
	if m_per_px <= 10.0 and _building_mesh:
		n.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE / m_per_px)
		n.draw_mesh(_building_mesh, null)
		n.draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	if _town.is_finite():
		var c := _sp(Vector2(_town.x, _town.y))
		var rp := _town.z / m_per_px
		for k in range(0, 48, 2):
			n.draw_arc(c, rp, TAU * k / 48.0, TAU * (k + 1) / 48.0, 4, GcsStyle.TEXT, 1.0, true)
		n.draw_line(c + Vector2(-5, 0), c + Vector2(5, 0), GcsStyle.TEXT, 1.0)
		n.draw_line(c + Vector2(0, -5), c + Vector2(0, 5), GcsStyle.TEXT, 1.0)
		_tag(n, c + Vector2(rp * 0.72, -rp * 0.72), "TOWN", GcsStyle.TEXT, false)
	# Villages: a small dashed ring and a name tag (V1_SOUTH -> "VIL SOUTH").
	for vv: Array in _villages:
		var vc := _sp(vv[0])
		var vr := 200.0 / m_per_px
		for k in range(0, 24, 2):
			n.draw_arc(vc, vr, TAU * k / 24.0, TAU * (k + 1) / 24.0, 3, GcsStyle.TEXT_DIM, 1.0, true)
		_tag(n, vc + Vector2(vr * 0.72 + 4, -vr * 0.72), "VIL " + String(vv[1]).get_slice("_", 1), GcsStyle.TEXT_DIM, false)


# --------------------------------------------------------- dynamic layer ---

func _draw_dynamic() -> void:
	var ac: Aircraft = gcs.aircraft
	var t: SensorTurret = gcs.turret
	if ac == null or t == null:
		return
	_draw_loiter(ac)
	_draw_route(ac)
	_draw_trail()
	_draw_sensor(t)
	_draw_weapons()
	_draw_mission()
	_draw_aircraft(ac)
	_draw_furniture()
	_dyn.draw_rect(Rect2(Vector2.ZERO, _map_rect.size), GcsStyle.LINE, false, 1.0)


## Mission places (not the hidden ones: finding those is the job): a
## diamond and a name tag.
func _draw_mission() -> void:
	var d: MissionDirector = gcs.mission
	if d == null:
		return
	for id: String in d.places:
		var def: Dictionary = d.mission.places[id]
		if bool(def.get("hidden", false)):
			continue
		var q: Vector3 = d.places[id].pos
		var c := _l(Vector2(q.x, q.z))
		var k := 7.0
		var pts := PackedVector2Array([c + Vector2(0, -k), c + Vector2(k, 0), c + Vector2(0, k), c + Vector2(-k, 0), c + Vector2(0, -k)])
		_dyn.draw_polyline(pts, GcsStyle.GREEN, 1.5, true)
		_dyn.draw_circle(c, 1.5, GcsStyle.GREEN)
		_tag(_dyn, c + Vector2(10, -8), String(def.get("label", id.to_upper())), GcsStyle.GREEN)


func _draw_loiter(ac: Aircraft) -> void:
	if ac.ap.mode != Autopilot.Mode.ORBIT:
		return
	var n := _dyn
	var c := _l(Vector2(ac.ap.orbit_center.x, -ac.ap.orbit_center.y))
	var rp := ac.ap.orbit_radius / m_per_px
	# Ring as in ref 1: a wide translucent band with a crisp edge, direction
	# arrows, and a label tag on the upper-left of the ring.
	n.draw_arc(c, rp, 0.0, TAU, 120, Color(GcsStyle.ACCENT, 0.18), 9.0, true)
	n.draw_arc(c, rp, 0.0, TAU, 96, GcsStyle.ACCENT, 1.5, true)
	for k in 4:
		var a := TAU * k / 4.0 + PI * 0.25
		var p := c + Vector2(cos(a), sin(a)) * rp
		var tan := Vector2(-sin(a), cos(a)) * float(ac.ap.orbit_dir)
		var nrm := Vector2(cos(a), sin(a))
		n.draw_colored_polygon(PackedVector2Array([p + tan * 7, p - tan * 3 + nrm * 5, p - tan * 3 - nrm * 5]), GcsStyle.ACCENT)
	n.draw_circle(c, 2.5, GcsStyle.ACCENT)
	_tag(n, c + Vector2(-rp * 0.72, -rp * 0.72), "LOITER  R %.1f KM" % (ac.ap.orbit_radius / 1000.0), GcsStyle.ACCENT)


func _draw_route(ac: Aircraft) -> void:
	if ac.ap.mode != Autopilot.Mode.WAYPOINT or ac.ap.waypoints.is_empty():
		return
	var pts := PackedVector2Array()
	for wp: Vector3 in ac.ap.waypoints:
		pts.append(_l(Vector2(wp.x, wp.z)))
	var closed := pts.duplicate()
	closed.append(pts[0])
	_dyn.draw_polyline(closed, GcsStyle.ACCENT, 1.5, true)
	for i in pts.size():
		_dyn.draw_rect(Rect2(pts[i] - Vector2(4, 4), Vector2(8, 8)), GcsStyle.ACCENT if i == ac.ap.wp_index else GcsStyle.TEXT_DIM, false, 1.5)


func _draw_trail() -> void:
	if _trail.size() < 2:
		return
	var pts := PackedVector2Array()
	var cols := PackedColorArray()
	for i in _trail.size():
		pts.append(_l(_trail[i]))
		cols.append(Color(GcsStyle.GREEN, 0.25 + 0.5 * i / _trail.size()))
	_dyn.draw_polyline_colors(pts, cols, 1.0, true)


func _draw_sensor(t: SensorTurret) -> void:
	var n := _dyn
	if t.footprint.size() == 4:
		var q := PackedVector2Array()
		for p: Vector3 in t.footprint:
			q.append(_l(Vector2(p.x, p.z)))
		if not Geometry2D.triangulate_polygon(q).is_empty():
			n.draw_colored_polygon(q, Color(GcsStyle.GREEN, 0.14))
		var ql := q.duplicate()
		ql.append(q[0])
		n.draw_polyline(ql, Color(GcsStyle.GREEN, 0.8), 1.0, true)
	if t.hit.is_finite():
		var h := _l(Vector2(t.hit.x, t.hit.z))
		n.draw_line(_l(Vector2(t.eye.x, t.eye.z)), h, Color(GcsStyle.GREEN, 0.6), 1.0, true)
		n.draw_polyline(PackedVector2Array([h + Vector2(0, -7), h + Vector2(7, 0), h + Vector2(0, 7), h + Vector2(-7, 0), h + Vector2(0, -7)]), GcsStyle.GREEN, 1.5)
		_tag(n, h + Vector2(10, 14), "SPI", GcsStyle.GREEN)


## Weapons tracking (amber, the weapons colour):
##   armed, weapon selected: the release-zone fly-out's predicted path
##     (dashed) and impact (X), solid when IN ZONE, dim when not
##   in flight: the flown trail, the round (arrow along its track, tag with
##     kind, phase and time to impact), the predicted impact (X) and a
##     dashed line from the round to it
func _draw_weapons() -> void:
	var ws: WeaponsSystem = gcs.weapons
	if ws == null:
		return
	var n := _dyn
	var amber := GcsStyle.CAUTION
	if ws.sim.master_arm and ws.selected_kind() != "" and ws.zone.has("path"):
		var path: PackedVector3Array = ws.zone.path
		var ok: bool = ws.zone.ok
		var col := amber if ok else Color(amber, 0.45)
		for i in range(1, path.size()):
			if i % 2 == 0:
				n.draw_line(_l(Vector2(path[i - 1].x, path[i - 1].z)), _l(Vector2(path[i].x, path[i].z)), col, 1.0, true)
		var imp: Vector3 = ws.zone.get("impact", Vector3.INF)
		if imp.is_finite():
			var q := _l(Vector2(imp.x, imp.z))
			n.draw_line(q + Vector2(-5, -5), q + Vector2(5, 5), col, 1.5)
			n.draw_line(q + Vector2(-5, 5), q + Vector2(5, -5), col, 1.5)
			_tag(n, q + Vector2(9, 16), "%s  %s" % [String(ws.zone.reason), "TOF %d" % roundi(float(ws.zone.get("tof", 0.0))) if ok else ""], col)
	for pr: Dictionary in ws.predictions():
		var r: Weapons.Round = pr.round
		var pts := PackedVector2Array()
		for p: Vector3 in r.trail:
			pts.append(_l(Vector2(p.x, p.z)))
		var here := _l(Vector2(r.pos.x, r.pos.z))
		pts.append(here)
		if pts.size() >= 2:
			n.draw_polyline(pts, Color(amber, 0.8), 1.5, true)
		var v2 := Vector2(r.vel.x, r.vel.z)
		var f := v2.normalized() if v2.length() > 0.5 else Vector2.UP
		var rgt := Vector2(-f.y, f.x)
		n.draw_colored_polygon(PackedVector2Array([here + f * 7.0, here - f * 4.0 + rgt * 4.0, here - f * 4.0 - rgt * 4.0]), amber)
		var imp2: Vector3 = pr.impact
		var tti := -1.0
		if imp2.is_finite():
			var q2 := _l(Vector2(imp2.x, imp2.z))
			for k in range(0, 10, 2):
				n.draw_line(here.lerp(q2, k / 10.0), here.lerp(q2, (k + 1) / 10.0), amber, 1.0, true)
			n.draw_line(q2 + Vector2(-5, -5), q2 + Vector2(5, 5), amber, 2.0)
			n.draw_line(q2 + Vector2(-5, 5), q2 + Vector2(5, -5), amber, 2.0)
			# Time to impact: straight-line distance at the current speed
			# (good for the glide and terminal phases).
			tti = r.pos.distance_to(imp2) / maxf(r.vel.length(), 1.0)
		_tag(n, here + Vector2(10, -8), "%s %s %s" % [Weapons.SPECS[r.kind].name, r.phase,
			"TTI %d" % ceili(tti) if tti >= 0.0 else ""], amber)


func _draw_aircraft(ac: Aircraft) -> void:
	var n := _dyn
	var p := _l(Vector2(ac.fm.position.x, ac.fm.position.z))
	var hdg := ac.fm.heading()
	var f := Vector2(sin(hdg), -cos(hdg))       # screen up = north
	var rgt := Vector2(-f.y, f.x)
	# Long-wing silhouette: fuselage, wings, V-tail.
	var s := 9.0
	n.draw_line(p - f * s, p + f * s * 1.2, GcsStyle.GREEN, 2.0)
	n.draw_line(p + f * s * 0.2 - rgt * s * 1.8, p + f * s * 0.2 + rgt * s * 1.8, GcsStyle.GREEN, 2.0)
	n.draw_line(p - f * s, p - f * s * 1.3 - rgt * s * 0.6, GcsStyle.GREEN, 2.0)
	n.draw_line(p - f * s, p - f * s * 1.3 + rgt * s * 0.6, GcsStyle.GREEN, 2.0)
	_tag(n, p + Vector2(14, -10), "R21  %d FT" % roundi(ac.fm.position.y / 0.3048), GcsStyle.GREEN)


func _draw_furniture() -> void:
	# North arrow and a scale bar (nice round length near 1/4 of the view).
	var n := _dyn
	var sz := _map_rect.size
	var na := Vector2(sz.x - 22, 26)
	n.draw_colored_polygon(PackedVector2Array([na + Vector2(0, -14), na + Vector2(6, 4), na + Vector2(0, 0), na + Vector2(-6, 4)]), GcsStyle.TEXT)
	GcsStyle.text(n, na + Vector2(0, 18), "N", 11, GcsStyle.TEXT, 0)
	var target_m := sz.x * m_per_px * 0.25
	var nice := 1000.0
	for v: float in [500.0, 1000.0, 2000.0, 5000.0, 10000.0]:
		if v <= target_m:
			nice = v
	var px := nice / m_per_px
	var o := Vector2(12, sz.y - 14)
	n.draw_line(o, o + Vector2(px, 0), GcsStyle.TEXT, 2.0)
	n.draw_line(o + Vector2(0, -4), o + Vector2(0, 4), GcsStyle.TEXT, 1.0)
	n.draw_line(o + Vector2(px, -4), o + Vector2(px, 4), GcsStyle.TEXT, 1.0)
	GcsStyle.text(n, o + Vector2(px + 6, 4), "%d KM" % roundi(nice / 1000.0) if nice >= 1000.0 else "%d M" % roundi(nice), 11, GcsStyle.TEXT)


## Label tag in the reference style: dark box, accent bar on the left.
## On the dynamic layer it is kept inside the map rectangle; the static
## layer's tags (objective) just get clipped.
func _tag(n: CanvasItem, at: Vector2, s: String, col: Color, keep_inside := true) -> void:
	var w := GcsStyle.text_width(s, 11) + 12
	var box := Rect2(at - Vector2(0, 12), Vector2(w, 16))
	if keep_inside:
		if not Rect2(Vector2.ZERO, _map_rect.size).has_point(at):
			return
		if box.end.x > _map_rect.size.x:
			box.position.x = _map_rect.size.x - w
	n.draw_rect(box, Color(GcsStyle.BG, 0.85))
	n.draw_rect(Rect2(box.position, Vector2(2, box.size.y)), col)
	GcsStyle.text(n, box.position + Vector2(7, 12), s, 11, col)


func _on_button(id: String) -> void:
	match id:
		"follow":
			follow = not follow
		"zin":
			m_per_px = maxf(m_per_px / 1.5, 4.0)
		"zout":
			m_per_px = minf(m_per_px * 1.5, 150.0)
		"obj":
			follow = false
			view_center = Vector2(_town.x, _town.y)
			var d: MissionDirector = gcs.mission
			if d:
				for pid: String in d.places:
					if not bool(d.mission.places[pid].get("hidden", false)):
						var q: Vector3 = d.places[pid].pos
						view_center = Vector2(q.x, q.z)
						break


func _gui_input(event: InputEvent) -> void:
	if _handle_buttons(event):   # a header button took the click
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if not _map_rect.has_point(mb.position):
			return
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP and mb.pressed:
			_zoom_at(mb.position, 1.0 / 1.2)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN and mb.pressed:
			_zoom_at(mb.position, 1.2)
		elif mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_press_pos = mb.position
				_panning = false
			else:
				if not _panning and _press_pos.distance_to(mb.position) < 4.0:
					var w := s2w(mb.position)
					gcs.cue_sensor(Vector3(w.x, gcs.world.ground_height(w.x, w.y), w.y))
				_press_pos = Vector2(-1, -1)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			var w2 := s2w(mb.position)
			gcs.execute("orbitat %.0f %.0f %.0f" % [w2.x, -w2.y, gcs.aircraft.ap.orbit_radius])
		accept_event()
	elif event is InputEventMouseMotion and _press_pos.x >= 0.0:
		var mm := event as InputEventMouseMotion
		if _panning or _press_pos.distance_to(mm.position) > 4.0:
			_panning = true
			follow = false
			view_center -= mm.relative * m_per_px
		accept_event()


func _zoom_at(screen: Vector2, f: float) -> void:
	var before := s2w(screen)
	m_per_px = clampf(m_per_px * f, 4.0, 150.0)
	if not follow:
		view_center += before - s2w(screen)
