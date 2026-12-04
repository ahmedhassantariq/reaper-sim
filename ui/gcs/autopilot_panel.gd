class_name AutopilotPanel
extends GcsPanel
## The pilot flies the MQ-9 almost entirely through the autopilot: pick a
## mode, set altitude/speed/course or a loiter, and let it hold them. This
## panel is that interface: mode keys, target settings with step buttons,
## and "loiter at the sensor point", the usual way a crew parks the aircraft
## over whatever the sensor operator is watching.

const FT := 0.3048
const KT := 0.514444


func _init() -> void:
	title = "AUTOPILOT"
	page = "ap"
	tabs = [["AP", "ap"], ["SMS", "sms"]]


func _draw_content(r: Rect2) -> void:
	var ac: Aircraft = gcs.aircraft
	if ac == null:
		return
	var ap := ac.ap
	subtitle = "ENGAGED" if ap.mode != Autopilot.Mode.MANUAL else "OFF  (MANUAL)"
	var bw := (r.size.x - 18.0) / 4.0
	var modes := [["MAN", "m_manual", Autopilot.Mode.MANUAL], ["HOLD", "m_hold", Autopilot.Mode.HOLD],
		["LOITER", "m_orbit", Autopilot.Mode.ORBIT], ["ROUTE", "m_route", Autopilot.Mode.WAYPOINT]]
	for i in modes.size():
		btn(Rect2(r.position + Vector2(i * (bw + 6), 0), Vector2(bw, 28)), modes[i][0], modes[i][1], ap.mode == modes[i][2])

	var y := r.position.y + 42
	var rows := [
		["ALT", "%5d FT" % roundi(ap.target_alt / FT), "alt", "%5d" % roundi(ac.fm.position.y / FT)],
		["IAS", "%5d KT" % roundi(ap.target_ias / KT), "ias", "%5d" % roundi(ac.fm.ias / KT)],
		["CRS", "  %03d°" % roundi(fposmod(rad_to_deg(ap.target_course), 360.0)), "crs", "  %03d" % roundi(fposmod(rad_to_deg(ac.fm.course()), 360.0))],
		["RADIUS", "%5.1f KM" % (ap.orbit_radius / 1000.0), "rad", "  %s" % ("R" if ap.orbit_dir > 0 else "L")],
	]
	for row: Array in rows:
		GcsStyle.text(self, Vector2(r.position.x, y + 18), row[0], 12, GcsStyle.TEXT_DIM)
		GcsStyle.text(self, Vector2(r.position.x + 70, y + 19), row[1], 17, GcsStyle.ACCENT, -1, GcsStyle.mono())
		GcsStyle.text(self, Vector2(r.position.x + 200, y + 18), "ACT " + row[3], 11, GcsStyle.TEXT_DIM, -1, GcsStyle.mono())
		btn(Rect2(Vector2(r.end.x - 66, y), Vector2(30, 26)), "-", row[2] + "-")
		btn(Rect2(Vector2(r.end.x - 32, y), Vector2(30, 26)), "+", row[2] + "+")
		y += 32
	var half := (r.size.x - 6.0) * 0.5
	var trk: bool = gcs.tracker != null and gcs.tracker.active()
	btn(Rect2(Vector2(r.position.x, y + 4), Vector2(half, 28)), "FOLLOW TRACK" if trk else "LOITER AT SPI", "loiter_spi",
		gcs.follow_track, gcs.turret.hit.is_finite())
	btn(Rect2(Vector2(r.position.x + half + 6, y + 4), Vector2(half, 28)), "TURN DIR  L / R", "orbit_dir")
	y += 44
	var state := ""
	match ap.mode:
		Autopilot.Mode.ORBIT:
			var c := ap.orbit_center
			state = "LOITER  E%+.1f N%+.1f KM   OFF-CIRCLE %+4.0f M" % [c.x / 1000.0, c.y / 1000.0, ap.orbit_error]
		Autopilot.Mode.WAYPOINT:
			state = "ROUTE  WP %d/%d   XTK %+4.0f M" % [ap.wp_index + 1, ap.waypoints.size(), ap.cross_track]
		Autopilot.Mode.HOLD:
			state = "HOLD  ALT / IAS / CRS"
		_:
			state = "MANUAL  W/S PITCH  A/D ROLL  Q/E RUD"
	if ap.alpha_protect_active:
		state += "   AOA PROT"
	GcsStyle.text(self, Vector2(r.position.x, y + 8), state, 11, GcsStyle.GREEN, -1, GcsStyle.mono())
	GcsStyle.text(self, Vector2(r.position.x, r.end.y - 2), "KEYS  1-4 MODE  ↑↓ ALT  ←→ CRS  PGUP/DN IAS", 10, GcsStyle.TEXT_DIM)


func _on_button(id: String) -> void:
	var ac: Aircraft = gcs.aircraft
	var ap := ac.ap
	match id:
		"m_manual":
			ac.set_mode(Autopilot.Mode.MANUAL)
		"m_hold":
			ac.set_mode(Autopilot.Mode.HOLD)
		"m_orbit":
			ap.orbit_here(ac.fm, ap.orbit_radius, ap.orbit_dir)
			ac.set_mode(Autopilot.Mode.ORBIT)
		"m_route":
			gcs.execute("route demo")
		"alt+", "alt-":
			_ensure_auto(ac)
			ap.target_alt = maxf(snappedf(ap.target_alt / FT + (500.0 if id == "alt+" else -500.0), 500.0), 1000.0) * FT
		"ias+", "ias-":
			ap.target_ias = clampf(ap.target_ias + (5.0 if id == "ias+" else -5.0) * KT, 50.0, 120.0)
		"crs+", "crs-":
			if ap.mode != Autopilot.Mode.HOLD:
				ac.set_mode(Autopilot.Mode.HOLD)
			ap.target_course = fposmod(ap.target_course + deg_to_rad(10.0 if id == "crs+" else -10.0), TAU)
		"rad+", "rad-":
			ap.orbit_radius = maxf(ap.orbit_radius + (500.0 if id == "rad+" else -500.0), ap.min_orbit_radius(ac.fm))
		"orbit_dir":
			ap.orbit_dir = -ap.orbit_dir
		"loiter_spi":
			# With a track: the loiter follows the target (re-centred as it
			# moves); press again to stop following.
			if gcs.tracker and gcs.tracker.active():
				gcs.follow_track = not gcs.follow_track
				gcs.log_event("AP  FOLLOW TRACK " + ("ON" if gcs.follow_track else "OFF"))
				if not gcs.follow_track:
					return
			var p: Vector3 = gcs.turret.hit
			gcs.execute("orbitat %.0f %.0f %.0f" % [p.x, -p.z, ap.orbit_radius])
			return
	gcs.log_event("AP  " + id.to_upper().replace("_", " "))


func _ensure_auto(ac: Aircraft) -> void:
	if ac.ap.mode == Autopilot.Mode.MANUAL:
		ac.set_mode(Autopilot.Mode.HOLD)
