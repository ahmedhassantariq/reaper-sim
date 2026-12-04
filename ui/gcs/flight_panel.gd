class_name FlightPanel
extends GcsPanel
## Pilot's primary flight display: attitude indicator flanked by airspeed and
## altitude tapes with heading and vertical speed (the classic PFD layout an
## MQ-9 pilot flies from), then air data, engine and fuel readouts.
##
## Nose camera: the MQ-9 pilot flies with a fixed colour camera in the nose
## [AF], the HUD symbology drawn over its video. Here that video fills the
## attitude indicator (its vertical FOV matches the ADI's +-25 deg pitch
## scale, so the drawn horizon sits on the real one). Small and at 15 fps to
## keep it cheap; toggle with the NOSE button.

const NOSE_FPS := 15.0
const NOSE_FOV := 50.0                       ## vertical, = the ADI's +-25 deg
const NOSE_POS := Vector3(0.0, -0.25, -4.95) ## body axes, just ahead of the CAD nose (estimate)
var nose_on := true
var nose_vp := SubViewport.new()
var nose_cam := Camera3D.new()
var _nose_t := 0.0


func _init() -> void:
	title = "PRIMARY FLIGHT"


func _ready() -> void:
	super._ready()
	nose_vp.name = "NoseCameraViewport"
	nose_vp.size = Vector2i(256, 256)
	nose_vp.msaa_3d = Viewport.MSAA_DISABLED
	nose_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
	nose_cam.name = "NoseCamera"
	nose_cam.fov = NOSE_FOV
	nose_cam.near = 0.5
	nose_cam.far = 60000.0
	nose_vp.add_child(nose_cam)
	add_child(nose_vp)
	nose_cam.current = true


func _process(delta: float) -> void:
	super._process(delta)
	var ac: Aircraft = gcs.aircraft if gcs else null
	if ac == null or not nose_on or not is_visible_in_tree():
		nose_vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return
	# Interpolated transform (CLAUDE.md lesson 9), fixed to the airframe.
	nose_cam.global_transform = ac.get_global_transform_interpolated() * Transform3D(Basis(), NOSE_POS)
	_nose_t += delta
	if _nose_t >= 1.0 / NOSE_FPS:
		_nose_t = 0.0
		nose_vp.render_target_update_mode = SubViewport.UPDATE_ONCE


func _draw_content(r: Rect2) -> void:
	var ac: Aircraft = gcs.aircraft
	if ac == null:
		return
	var fm := ac.fm
	var t := ac.telemetry()
	subtitle = ac.ap.mode_name()
	var tape_w := 62.0
	var adi_size := minf(r.size.x - 2.0 * tape_w - 16.0, r.size.y * 0.52)
	var adi := Rect2(Vector2(r.get_center().x - adi_size * 0.5, r.position.y + 4), Vector2(adi_size, adi_size))
	_draw_adi(adi, fm.pitch(), fm.bank())
	btn(Rect2(Vector2(adi.position.x - tape_w - 6, adi.end.y + 16), Vector2(44, 18)), "NOSE", "nose", nose_on)
	_draw_tape(Rect2(Vector2(adi.position.x - tape_w - 6, adi.position.y), Vector2(tape_w, adi.size.y)),
		t.ias_kt, 10.0, 2.0, "IAS", "KT", true, ac.ap.target_ias / 0.514444)
	_draw_tape(Rect2(Vector2(adi.end.x + 6, adi.position.y), Vector2(tape_w, adi.size.y)),
		t.alt_ft, 500.0, 100.0, "ALT", "FT", false, ac.ap.target_alt / 0.3048)

	# Heading box under the ADI, vertical speed beside it.
	var hy := adi.end.y + 8
	var hb := Rect2(Vector2(adi.get_center().x - 34, hy), Vector2(68, 24))
	draw_rect(hb, GcsStyle.BG)
	draw_rect(hb, GcsStyle.GREEN, false, 1.0)
	GcsStyle.text(self, Vector2(hb.get_center().x, hb.end.y - 6), "%03d°" % roundi(fposmod(t.hdg_deg, 360.0)), 17, GcsStyle.GREEN, 0, GcsStyle.mono())
	GcsStyle.text(self, Vector2(hb.position.x - 8, hb.end.y - 7), "HDG", 10, GcsStyle.TEXT_DIM, 1)
	GcsStyle.text(self, Vector2(hb.end.x + 8, hb.end.y - 7), "TRK %03d" % roundi(fposmod(t.crs_deg, 360.0)), 11, GcsStyle.TEXT_DIM)

	# Readout grid: 4 columns.
	var gy := hb.end.y + 14
	var col_w := r.size.x / 4.0
	var rows := [
		[["TAS", "%3.0f" % t.tas_kt, "KT"], ["GS", "%3.0f" % t.gs_kt, "KT"], ["VS", "%+5.0f" % t.vs_fpm, "FPM"], ["AGL", "%5.0f" % t.agl_ft, "FT"]],
		[["AOA", "%4.1f" % t.aoa_deg, "°"], ["LOAD", "%3.2f" % t.g, "G"], ["BANK", "%+4.0f" % t.bank_deg, "°"], ["PITCH", "%+4.1f" % t.pitch_deg, "°"]],
		[["PWR", "%3.0f" % t.thr_pct, "%"], ["SHP", "%4.0f" % (t.power_kw / 0.7457), ""], ["FUEL", "%4.0f" % t.fuel_kg, "KG"], ["FLOW", "%3.0f" % t.fuel_flow_kgh, "KG/H"]],
	]
	for row: Array in rows:
		for i in row.size():
			var it: Array = row[i]
			var col := GcsStyle.GREEN
			if it[0] == "AOA" and t.aoa_deg > 11.0:
				col = GcsStyle.CAUTION
			GcsStyle.readout(self, Vector2(r.position.x + i * col_w, gy), it[0], it[1], it[2], col, 17)
		gy += 44
	var endurance: float = float(t.fuel_kg) / maxf(float(t.fuel_flow_kgh), 1.0)
	var wind: Vector3 = ac.wind_now
	var wind_from := fposmod(rad_to_deg(atan2(-wind.x, wind.z)), 360.0)
	var oat := fm.atmosphere.temperature_k - 273.15
	var info := "ENDUR %4.1f H   WIND %03d/%02d KT   OAT %+3.0f°C   MASS %4.0f KG" % [
		endurance, roundi(wind_from), roundi(Vector2(wind.x, wind.z).length() / 0.514444), oat, t.mass_kg]
	GcsStyle.text(self, Vector2(r.position.x, gy + 12), info, 11, GcsStyle.TEXT_DIM, -1, GcsStyle.mono())
	_draw_systems(Rect2(Vector2(r.position.x, gy + 26), Vector2(r.size.x, r.end.y - gy - 26)), ac, t)
	if t.stall > 0.05:
		GcsStyle.text(self, Vector2(adi.get_center().x, adi.position.y + 22), "STALL", 18, GcsStyle.WARNING, 0)


## Engine and fuel bar gauges plus the navigation block, filling the lower
## part of the panel. Bars: green normal, amber caution band.
func _draw_systems(r: Rect2, ac: Aircraft, t: Dictionary) -> void:
	if r.size.y < 60.0:
		return
	draw_line(r.position, Vector2(r.end.x, r.position.y), GcsStyle.LINE_DIM, 1.0)
	GcsStyle.text(self, r.position + Vector2(0, 16), "ENGINE / FUEL", 10, GcsStyle.TEXT_DIM)
	var y := r.position.y + 26
	var bars := [
		["PWR", float(t.thr_pct) / 100.0, "%3.0f %%" % float(t.thr_pct), 0.95],
		["FUEL", float(t.fuel_kg) / 1800.0, "%4.0f KG" % float(t.fuel_kg), -0.12],   # 1800 kg internal fuel (estimate)
		["FLOW", float(t.fuel_flow_kgh) / 250.0, "%3.0f KG/H" % float(t.fuel_flow_kgh), 2.0],
	]
	for b: Array in bars:
		var frac: float = clampf(b[1], 0.0, 1.0)
		var caution: bool = (b[3] > 0.0 and frac > b[3]) or (b[3] < 0.0 and frac < -b[3])
		var bar := Rect2(Vector2(r.position.x + 44, y), Vector2(r.size.x - 44 - 90, 10))
		GcsStyle.text(self, Vector2(r.position.x, y + 10), b[0], 11, GcsStyle.TEXT_DIM)
		draw_rect(bar, GcsStyle.BG)
		draw_rect(Rect2(bar.position, Vector2(bar.size.x * frac, bar.size.y)), GcsStyle.CAUTION if caution else GcsStyle.GREEN_DIM)
		draw_rect(bar, GcsStyle.LINE, false, 1.0)
		for k in range(1, 4):
			var tx := bar.position.x + bar.size.x * k / 4.0
			draw_line(Vector2(tx, bar.position.y), Vector2(tx, bar.end.y), GcsStyle.LINE_DIM, 1.0)
		GcsStyle.text(self, Vector2(r.end.x, y + 10), b[2], 12, GcsStyle.CAUTION if caution else GcsStyle.GREEN, 1, GcsStyle.mono())
		y += 18
	if y + 40 > r.end.y:
		return
	y += 6
	draw_line(Vector2(r.position.x, y), Vector2(r.end.x, y), GcsStyle.LINE_DIM, 1.0)
	GcsStyle.text(self, Vector2(r.position.x, y + 16), "NAVIGATION", 10, GcsStyle.TEXT_DIM)
	var geo: GeoRef = gcs.geo()
	var ll := geo.to_latlon(ac.fm.position) if geo else Vector2.ZERO
	GcsStyle.text(self, Vector2(r.position.x, y + 34), "POS  %s  %s" % [GeoRef.dms(ll.x, true), GeoRef.dms(ll.y, false)], 12, GcsStyle.GREEN, -1, GcsStyle.mono())
	if y + 58 > r.end.y:
		return
	var gh: float = gcs.world.ground_height(ac.fm.position.x, ac.fm.position.z)
	GcsStyle.text(self, Vector2(r.position.x, y + 52), "GND ELV %5d FT   E%+6.1f N%+6.1f KM" % [
		roundi(gh / 0.3048), ac.fm.position.x / 1000.0, -ac.fm.position.z / 1000.0], 12, GcsStyle.GREEN, -1, GcsStyle.mono())


## Attitude indicator: monochrome sky/ground split rotated by bank, pitch
## ladder every 5 deg, bank scale with pointer, fixed aircraft reference.
func _draw_adi(r: Rect2, pitch: float, bank: float) -> void:
	var c := r.get_center()
	var px_per_deg := r.size.y / 50.0          # +-25 deg visible
	var rad := r.size.x * 0.5
	# Sky and ground: half-planes in the rotated (bank) frame, intersected with
	# the instrument circle so nothing spills onto the panel.
	var off := rad_to_deg(pitch) * px_per_deg
	var big := rad * 3.0
	var circle := PackedVector2Array()
	for i in 72:
		circle.append(Vector2(cos(TAU * i / 72.0), sin(TAU * i / 72.0)) * rad)
	var rot := Transform2D(-bank, Vector2.ZERO)
	var sky := rot * PackedVector2Array([Vector2(-big, -big + off), Vector2(big, -big + off), Vector2(big, off), Vector2(-big, off)])
	var gnd := rot * PackedVector2Array([Vector2(-big, off), Vector2(big, off), Vector2(big, big + off), Vector2(-big, big + off)])
	draw_set_transform(c, 0.0, Vector2.ONE)
	if nose_on:
		# Nose video clipped to the instrument circle, dimmed so the
		# symbology stays readable.
		var uvs := PackedVector2Array()
		for q in circle:
			uvs.append(q / (rad * 2.0) + Vector2(0.5, 0.5))
		draw_colored_polygon(circle, Color(0.80, 0.80, 0.80), uvs, nose_vp.get_texture())
	else:
		for poly: PackedVector2Array in Geometry2D.intersect_polygons(circle, sky):
			draw_colored_polygon(poly, Color(0.13, 0.18, 0.17))
		for poly: PackedVector2Array in Geometry2D.intersect_polygons(circle, gnd):
			draw_colored_polygon(poly, Color(0.10, 0.09, 0.075))
	draw_set_transform(c, -bank, Vector2.ONE)
	var hx := sqrt(maxf(rad * rad - off * off, 0.0))
	draw_line(Vector2(-hx, off), Vector2(hx, off), GcsStyle.GREEN, 1.5)
	for p in range(-25, 30, 5):
		if p == 0:
			continue
		var yy := off - p * px_per_deg
		if absf(yy) > rad * 0.8:
			continue
		var half := rad * (0.28 if p % 10 == 0 else 0.14)
		draw_line(Vector2(-half, yy), Vector2(half, yy), GcsStyle.GREEN_DIM, 1.0)
		if p % 10 == 0:
			GcsStyle.text(self, Vector2(half + 4, yy + 4), str(absi(p)), 10, GcsStyle.GREEN_DIM)
			GcsStyle.text(self, Vector2(-half - 4, yy + 4), str(absi(p)), 10, GcsStyle.GREEN_DIM, 1)
	draw_set_transform(Vector2.ZERO, 0.0, Vector2.ONE)
	draw_arc(c, rad, 0, TAU, 96, GcsStyle.LINE, 1.0)
	# Bank scale (fixed) and pointer (rotates with bank).
	for a: float in [-60, -45, -30, -20, -10, 0, 10, 20, 30, 45, 60]:
		var ang := deg_to_rad(a) - PI * 0.5
		var l := 10.0 if int(a) % 30 == 0 else 6.0
		draw_line(c + Vector2(cos(ang), sin(ang)) * rad, c + Vector2(cos(ang), sin(ang)) * (rad - l), GcsStyle.GREEN, 1.2)
	var pa := -bank - PI * 0.5
	var tip := c + Vector2(cos(pa), sin(pa)) * (rad - 12)
	var nrm := Vector2(-sin(pa), cos(pa))
	var back := c + Vector2(cos(pa), sin(pa)) * (rad - 22)
	draw_colored_polygon(PackedVector2Array([tip, back + nrm * 5, back - nrm * 5]), GcsStyle.GREEN)
	# Fixed aircraft symbol.
	var w := rad * 0.45
	draw_polyline(PackedVector2Array([c + Vector2(-w, 0), c + Vector2(-w * 0.35, 0), c + Vector2(-w * 0.2, 7)]), GcsStyle.CAUTION, 3.0)
	draw_polyline(PackedVector2Array([c + Vector2(w, 0), c + Vector2(w * 0.35, 0), c + Vector2(w * 0.2, 7)]), GcsStyle.CAUTION, 3.0)
	draw_rect(Rect2(c - Vector2(2, 2), Vector2(4, 4)), GcsStyle.CAUTION)


## Vertical tape with a boxed current value and a bug at the autopilot target.
func _draw_tape(r: Rect2, value: float, major: float, minor: float, label: String, unit: String, left: bool, target: float) -> void:
	draw_rect(r, GcsStyle.BG)
	draw_rect(r, GcsStyle.LINE, false, 1.0)
	var range_v := major * 4.0
	var px := r.size.y / range_v
	var cy := r.get_center().y
	var edge := r.end.x if left else r.position.x
	var dirx := -1.0 if left else 1.0
	var v := floorf((value - range_v * 0.5) / minor) * minor
	while v <= value + range_v * 0.5:
		var y := cy - (v - value) * px
		if y > r.position.y + 2 and y < r.end.y - 2:
			var is_major := absf(fposmod(v + minor * 0.5, major) - minor * 0.5) < minor * 0.25
			draw_line(Vector2(edge, y), Vector2(edge + dirx * (10.0 if is_major else 5.0), y), GcsStyle.GREEN_DIM, 1.0)
			if is_major:
				GcsStyle.text(self, Vector2(edge + dirx * 13.0, y + 4), "%d" % roundi(v), 11, GcsStyle.GREEN_DIM, 1 if left else -1, GcsStyle.mono())
		v += minor
	var ty := clampf(cy - (target - value) * px, r.position.y, r.end.y)
	draw_rect(Rect2(Vector2(edge + dirx * 4.0 - (6.0 if left else 0.0), ty - 4), Vector2(6, 8)), GcsStyle.ACCENT)
	var box := Rect2(Vector2(r.position.x + 2, cy - 12), Vector2(r.size.x - 4, 24))
	draw_rect(box, GcsStyle.BG)
	draw_rect(box, GcsStyle.GREEN, false, 1.2)
	GcsStyle.text(self, Vector2(box.get_center().x, cy + 6), "%d" % roundi(value), 16, GcsStyle.GREEN, 0, GcsStyle.mono())
	GcsStyle.text(self, Vector2(r.get_center().x, r.position.y - 4), label, 10, GcsStyle.TEXT_DIM, 0)
	GcsStyle.text(self, Vector2(r.get_center().x, r.end.y + 12), unit, 10, GcsStyle.TEXT_DIM, 0)


func _on_button(id: String) -> void:
	if id == "nose":
		nose_on = not nose_on
		gcs.log_event("PILOT  NOSE CAMERA " + ("ON" if nose_on else "OFF"))
