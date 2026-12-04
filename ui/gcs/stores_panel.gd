class_name StoresPanel
extends GcsPanel
## Stores management (SMS) page on the pilot's lower display, sharing the
## slot with the autopilot (header tabs AP / SMS). Shows what hangs on each
## of the seven stations, what it costs (mass, drag, lateral CG), what the
## aircraft can still do with it (best-endurance speed and hours, top speed
## at the current altitude), and the pre-flight loadout selector.
##
## Weapons: MASTER ARM toggles the release consent (WeaponsSystem); click a
## station to select it (or N cycles); F releases when the check says IN ZONE.

const FT := 0.3048
const KT := 0.514444

var _pending := ""              ## loadout chosen with the arrows, not yet loaded
var _seen: Stores               ## resync _pending when the loadout changes elsewhere (console, reset)
var _seen_preset := ""
var _perf := {}                 ## cached estimates (1 Hz)
var _perf_age := 99.0


func _init() -> void:
	title = "STORES"
	page = "sms"
	tabs = [["AP", "ap"], ["SMS", "sms"]]


func _process(delta: float) -> void:
	super._process(delta)
	_perf_age += delta
	if visible and _perf_age > 1.0 and gcs and gcs.aircraft:
		_perf_age = 0.0
		_perf = _estimate(gcs.aircraft.fm)


## Best-endurance speed / hours and max level speed at the current altitude
## and mass, from the same trim equations the flight model flies
## (FlightModel.level_performance). Alpha kept 3 deg under the stall, the
## autopilot's protection margin.
func _estimate(fm: FlightModel) -> Dictionary:
	var alt := fm.position.y
	var m := fm.mass()
	var best_ff := INF
	var best_v := 0.0
	var vmax := 0.0
	var v := 35.0
	while v < 140.0:
		var s := fm.level_performance(alt, v, m)
		if s.valid and s.power_needed <= s.power_avail:
			vmax = v
			if s.alpha < deg_to_rad(fm.p.alpha_stall_deg - 3.0) and s.fuel_flow < best_ff:
				best_ff = s.fuel_flow
				best_v = v * sqrt(float(s.sigma))
		v += 1.0
	return {"endur_h": fm.fuel_kg / (best_ff * 3600.0) if best_ff < INF else 0.0,
		"endur_kias": best_v / KT, "vmax_ktas": vmax / KT}


func _draw_content(r: Rect2) -> void:
	var ac: Aircraft = gcs.aircraft
	if ac == null:
		return
	var fm := ac.fm
	var st := fm.stores
	if st != _seen or st.preset != _seen_preset:
		_seen = st
		_seen_preset = st.preset
		_pending = st.preset
		_perf_age = 99.0
	subtitle = st.preset.to_upper()

	# --- Planform with the stations, top view, nose up ------------------------
	var plan_h := clampf(r.size.y * 0.20, 44.0, 70.0)
	var cx := r.get_center().x
	var half := r.size.x * 0.5 - 14.0
	var wy := r.position.y + plan_h * 0.42                  # wing line
	var sx := func(x: float) -> float: return cx + x / 10.05 * half
	var dim := GcsStyle.LINE
	draw_line(Vector2(cx, r.position.y + 2), Vector2(cx, r.position.y + plan_h - 4), dim, 2.0)        # fuselage
	draw_line(Vector2(sx.call(-10.05), wy + 3), Vector2(sx.call(10.05), wy + 3), dim, 4.0)           # wing
	draw_line(Vector2(cx, r.position.y + plan_h - 8), Vector2(cx - 18, r.position.y + plan_h - 1), dim, 2.0)  # V-tail
	draw_line(Vector2(cx, r.position.y + plan_h - 8), Vector2(cx + 18, r.position.y + plan_h - 1), dim, 2.0)

	# --- Station boxes: an even row, tied to their wing positions -------------
	var n := Stores.STATIONS.size()
	var gap := 4.0
	var bw := (r.size.x - gap * (n - 1)) / n
	var by := r.position.y + plan_h + 6
	var bh := 50.0
	for i in n:
		var sta: Dictionary = Stores.STATIONS[i]
		var t: String = st.loaded[i]
		var box := Rect2(Vector2(r.position.x + i * (bw + gap), by), Vector2(bw, bh))
		_buttons.append([box, "sta%d" % i, true])
		var sel: bool = gcs.weapons != null and gcs.weapons.selected == i
		var px: float = sx.call(sta.pos.x)
		var col := GcsStyle.GREEN if t != "" else GcsStyle.LINE
		draw_circle(Vector2(px, wy + 3), 2.5 if t != "" else 1.5, col)
		draw_line(Vector2(px, wy + 6), Vector2(box.get_center().x, by), GcsStyle.LINE_DIM, 1.0)
		draw_rect(box, GcsStyle.BG)
		draw_rect(box, GcsStyle.ACCENT if sel else (GcsStyle.GREEN_DIM if t != "" else GcsStyle.LINE_DIM), false, 2.0 if sel else 1.0)
		GcsStyle.text(self, Vector2(box.position.x + 4, box.position.y + 12), str(sta.id), 10, GcsStyle.TEXT_DIM)
		if t == "":
			GcsStyle.text(self, Vector2(box.get_center().x, box.position.y + 30), "---", 13, GcsStyle.LINE, 0, GcsStyle.mono())
			continue
		var ty: Dictionary = Stores.TYPES[t]
		var label: String = ty.short
		if int(ty.rounds) > 1:
			label += "×%d" % int(st.rounds[i])
		GcsStyle.text(self, Vector2(box.get_center().x, box.position.y + 30), label, 13, GcsStyle.GREEN, 0, GcsStyle.mono())
		# Pods carry no weapon: no arming state to show.
		var armed: bool = gcs.weapons != null and gcs.weapons.sim.master_arm
		var stat := "FUEL" if int(ty.rounds) == 0 else ("EMPTY" if int(st.rounds[i]) == 0 else ("ARM" if armed else "SAFE"))
		GcsStyle.text(self, Vector2(box.get_center().x, box.end.y - 6), stat, 9, GcsStyle.CAUTION if stat == "ARM" else GcsStyle.TEXT_DIM, 0)

	# --- Mass, drag, CG ------------------------------------------------------
	var y := by + bh + 8
	var col_w := r.size.x / 4.0
	var gross := fm.mass()
	var drag_pct := st.drag_area() / (fm.p.cd0 * fm.p.wing_area) * 100.0
	var over := gross > Stores.MTOW_KG
	var items := [
		["STORES", "%4.0f" % st.mass_kg(), "KG", GcsStyle.GREEN],
		["DRAG", "%+3.0f" % drag_pct, "%", GcsStyle.GREEN],
		["GROSS", "%4.0f" % gross, "KG", GcsStyle.CAUTION if over else GcsStyle.GREEN],
		["FUEL", "%4.0f" % fm.fuel_kg, "/%d" % roundi(fm.fuel_capacity()), GcsStyle.GREEN],
	]
	for i in items.size():
		var it: Array = items[i]
		GcsStyle.readout(self, Vector2(r.position.x + i * col_w, y), it[0], it[1], it[2], it[3], 16)
	y += 44
	var x_cg := st.lateral_moment() / gross
	var cg_txt := "LAT CG %s %.2f M" % ["R" if x_cg >= 0.0 else "L", absf(x_cg)] if absf(x_cg) > 0.005 else "LAT CG  BAL"
	var mtow_txt := "MTOW %d KG" % roundi(Stores.MTOW_KG)
	GcsStyle.text(self, Vector2(r.position.x, y + 4), cg_txt, 11, GcsStyle.CAUTION if absf(x_cg) > 0.05 else GcsStyle.TEXT_DIM, -1, GcsStyle.mono())
	GcsStyle.text(self, Vector2(r.end.x, y + 4), mtow_txt, 11, GcsStyle.TEXT_DIM, 1, GcsStyle.mono())
	y += 16
	var wsys: WeaponsSystem = gcs.weapons
	if wsys and not wsys.sim.rounds.is_empty():
		# Weapons in flight (weapons tracking): one line each.
		var k := 0
		for pr: Dictionary in wsys.predictions():
			if k >= 2:
				break
			var rr: Weapons.Round = pr.round
			var gh: float = gcs.world.ground_height(rr.pos.x, rr.pos.z)
			var imp: Vector3 = pr.impact
			var tti := rr.pos.distance_to(imp) / maxf(rr.vel.length(), 1.0) if imp.is_finite() else -1.0
			GcsStyle.text(self, Vector2(r.position.x, y + 4), "W%d %s STA%d %-9s AGL %4dM %3dKT TTI %s" % [rr.id, Weapons.SPECS[rr.kind].name,
				rr.station + 1, rr.phase, roundi(rr.pos.y - gh), roundi(rr.vel.length() / 0.514444), "%2d" % ceili(tti) if tti >= 0.0 else "--"],
				11, GcsStyle.CAUTION, -1, GcsStyle.mono())
			y += 14
			k += 1
	elif wsys and not wsys.release_log.is_empty() and float(wsys.release_log[-1].age) < 30.0:
		# The last release and what it did to the aircraft.
		var rl: Dictionary = wsys.release_log[-1]
		GcsStyle.text(self, Vector2(r.position.x, y + 4), "REL STA%d -%dKG  ALT %+dFT  BANK CHG %.1f°" % [int(rl.station) + 1,
			roundi(float(rl.mass_drop)), roundi(float(rl.dalt_max) / 0.3048), float(rl.bank_max)], 11, GcsStyle.CAUTION, -1, GcsStyle.mono())
		y += 14
	elif _perf.size() > 0:
		GcsStyle.text(self, Vector2(r.position.x, y + 4), "ENDUR %4.1f H @ %3.0f KIAS   VMAX %3.0f KTAS" % [
			_perf.endur_h, _perf.endur_kias, _perf.vmax_ktas], 11, GcsStyle.GREEN, -1, GcsStyle.mono())
		y += 14

	# --- Loadout selector and arming ------------------------------------------
	var row_h := 26.0
	var ly := maxf(y + 6, r.end.y - row_h * 2 - 8)
	btn(Rect2(Vector2(r.position.x, ly), Vector2(28, row_h)), "<", "prev")
	var name_r := Rect2(Vector2(r.position.x + 32, ly), Vector2(r.size.x * 0.42, row_h))
	draw_rect(name_r, GcsStyle.BG)
	draw_rect(name_r, GcsStyle.LINE, false, 1.0)
	GcsStyle.text(self, Vector2(name_r.get_center().x, name_r.end.y - 8), _pending.to_upper(), 13,
		GcsStyle.ACCENT if _pending != st.preset else GcsStyle.GREEN, 0, GcsStyle.mono())
	btn(Rect2(Vector2(name_r.end.x + 4, ly), Vector2(28, row_h)), ">", "next")
	var load_x := name_r.end.x + 36
	btn(Rect2(Vector2(load_x, ly), Vector2(r.end.x - load_x, row_h)), "LOAD + NEW SORTIE", "load", false, _pending != st.preset)
	var ay := ly + row_h + 6
	var w: WeaponsSystem = gcs.weapons
	var armed2 := w != null and w.sim.master_arm
	btn(Rect2(Vector2(r.position.x, ay), Vector2(118, row_h)), "MASTER " + ("ARM" if armed2 else "SAFE"), "arm", armed2, w != null)
	if w:
		var kind := w.selected_kind()
		var ztxt := "NO WEAPON" if kind == "" else "%s  %s%s" % [Weapons.SPECS[kind].name, String(w.zone.reason),
			"  TOF %d" % roundi(float(w.zone.tof)) if w.zone.has("tof") and bool(w.zone.ok) else ""]
		GcsStyle.text(self, Vector2(r.position.x + 126, ay + 17), ztxt, 11, GcsStyle.GREEN if bool(w.zone.ok) else GcsStyle.TEXT_DIM, -1, GcsStyle.mono())
		btn(Rect2(Vector2(r.end.x - 62, ay), Vector2(62, row_h)), "REL  F", "rel", false, armed2 and bool(w.zone.ok))


func _on_button(id: String) -> void:
	var order: Array = Stores.PRESET_ORDER
	var i := order.find(_pending)
	match id:
		"prev":
			_pending = order[posmod(i - 1, order.size())]
		"next":
			_pending = order[posmod(i + 1, order.size())]
		"load":
			gcs.execute("loadout " + _pending)
			_perf_age = 99.0
		"arm":
			gcs.log_event(gcs.weapons.set_arm(not gcs.weapons.sim.master_arm), GcsStyle.CAUTION)
		"rel":
			gcs.uplink(func() -> void: gcs.log_event(gcs.weapons.release(), GcsStyle.CAUTION))
		_:
			if id.begins_with("sta"):
				gcs.log_event(gcs.weapons.select_station(int(id.substr(3))))
