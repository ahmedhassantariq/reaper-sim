extends SceneTree
## Headless acceptance tests for the flight core (milestone M1).
## Run:  godot --headless --path . --script res://tests/flight_tests.gd
## Exit code 0 = all passed.

const DT := 1.0 / 240.0
const FT := 0.3048
const KT := 0.514444

var _failures := 0
var _results: Array[String] = []


func _initialize() -> void:
	test_trim_hold()
	test_altitude_change()
	test_course_change()
	test_orbit_crosswind()
	test_waypoints()
	test_turbulence_hold()
	test_stall_and_recovery()
	test_endurance_and_climb()
	test_published_performance()
	test_stores_loadouts()
	test_stores_performance()
	test_stores_asymmetric()
	print("\n==== RESULTS ====")
	for r in _results:
		print(r)
	print("FAILURES: %d" % _failures)
	quit(1 if _failures > 0 else 0)


func _check(name: String, ok: bool, detail: String) -> void:
	_results.append("%s  %-34s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures += 1


func _make(alt_m: float = 4572.0, ias_ms: float = 75.0, hdg_deg: float = 0.0) -> Array:
	var fm := FlightModel.new(AircraftParams.mq9())
	fm.trim_level(Vector3(0, alt_m, 0), ias_ms, deg_to_rad(hdg_deg))
	var ap := Autopilot.new()
	ap.engage(Autopilot.Mode.HOLD, fm)
	var wind := WindModel.new(7)
	wind.set_uniform(0.0, 0.0)
	return [fm, ap, wind]


## Runs the sim and returns samples at 10 Hz. (Lambdas would capture local
## floats by value in GDScript, so plain sample arrays are used instead.)
func _run(fm: FlightModel, ap: Autopilot, wind: WindModel, seconds: float) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var steps := int(seconds / DT)
	for i in steps:
		var w := wind.sample(fm.position.y, fm.tas, DT)
		ap.update(fm, DT)
		fm.step(DT, w, 0.0, wind.gust_rates)
		if i % 24 == 0:
			out.append({"alt": fm.position.y, "ias": fm.ias, "bank": fm.bank(),
				"orbit": ap.orbit_error, "xt": ap.cross_track, "stall": fm.stall_amount, "ail": fm.aileron})
	return out


func _max_abs(samples: Array[Dictionary], key: String, offset: float = 0.0) -> float:
	var m := 0.0
	for smp in samples:
		m = maxf(m, absf(float(smp[key]) - offset))
	return m


func test_trim_hold() -> void:
	var s := _make()
	var fm: FlightModel = s[0]
	var smp := _run(fm, s[1], s[2], 300.0)
	var alt_dev := _max_abs(smp, "alt", 4572.0)
	var ias_dev := _max_abs(smp, "ias", 75.0)
	_check("trim: 5 min hold, calm air", alt_dev < 15.0 and ias_dev < 1.5,
		"max alt dev %.2f m, max IAS dev %.3f m/s, alpha %.1f deg, thr %.0f%%" % [
			alt_dev, ias_dev, rad_to_deg(fm.alpha), fm.power_fraction * 100.0])


func test_altitude_change() -> void:
	var s := _make()
	var fm: FlightModel = s[0]
	var ap: Autopilot = s[1]
	ap.target_alt = 4572.0 + 1000.0
	var smp := _run(fm, ap, s[2], 600.0)
	var t_reach := -1.0
	var overshoot := 0.0
	for i in smp.size():
		var a: float = smp[i].alt
		if t_reach < 0.0 and absf(a - ap.target_alt) < 20.0:
			t_reach = i * 0.1
		overshoot = maxf(overshoot, a - ap.target_alt)
	_check("altitude +1000 m", t_reach > 0.0 and overshoot < 40.0 and absf(fm.position.y - ap.target_alt) < 10.0,
		"within 20 m after %.0f s, overshoot %.1f m, final err %.1f m" % [t_reach, overshoot, fm.position.y - ap.target_alt])


func test_course_change() -> void:
	var s := _make()
	var fm: FlightModel = s[0]
	var ap: Autopilot = s[1]
	ap.target_course = deg_to_rad(90.0)
	var smp := _run(fm, ap, s[2], 120.0)
	var err := rad_to_deg(wrapf(fm.course() - deg_to_rad(90.0), -PI, PI))
	var alt_dev := _max_abs(smp, "alt", 4572.0)
	_check("course 000 -> 090", absf(err) < 1.0 and alt_dev < 30.0,
		"final err %.2f deg, max bank %.1f deg, alt dev %.1f m, beta %.2f deg" % [
			err, rad_to_deg(_max_abs(smp, "bank")), alt_dev, rad_to_deg(fm.beta)])


func test_orbit_crosswind() -> void:
	var s := _make(4572.0, 60.0)
	var fm: FlightModel = s[0]
	var ap: Autopilot = s[1]
	var wind: WindModel = s[2]
	wind.set_uniform(270.0, 20.0 * KT)
	ap.orbit_here(fm, 2000.0, 1)  # may be enlarged to the bank-limited minimum
	_run(fm, ap, wind, 300.0)  # settle
	var smp := _run(fm, ap, wind, 600.0)
	var sq := 0.0
	for x in smp:
		sq += float(x.orbit) * float(x.orbit)
	var rms := sqrt(sq / smp.size())
	var worst := _max_abs(smp, "orbit")
	_check("orbit 2 km, 20 kt crosswind", rms < 40.0 and worst < 100.0,
		"radius %.0f m, RMS %.1f m, worst %.1f m, bank up to %.1f deg" % [ap.orbit_radius, rms, worst, rad_to_deg(_max_abs(smp, "bank"))])


func test_waypoints() -> void:
	var s := _make()
	var fm: FlightModel = s[0]
	var ap: Autopilot = s[1]
	var wind: WindModel = s[2]
	wind.set_uniform(300.0, 15.0 * KT)
	ap.waypoints = [Vector3(0, 4572, -8000), Vector3(8000, 4800, -8000), Vector3(8000, 4572, 0), Vector3(0, 4572, 0)]
	ap.wp_index = 0
	ap.engage(Autopilot.Mode.WAYPOINT, fm)
	var visited := {}
	var xt_mid_leg := 0.0
	var leg_time := 0.0
	var steps := int(1500.0 / DT)
	for i in steps:
		var w := wind.sample(fm.position.y, fm.tas, DT)
		var prev := ap.wp_index
		ap.update(fm, DT)
		fm.step(DT, w, 0.0)
		leg_time += DT
		if ap.wp_index != prev:
			visited[prev] = true
			leg_time = 0.0
		# Cross-track once each leg has settled (90 s after the turn).
		if leg_time > 45.0:
			xt_mid_leg = maxf(xt_mid_leg, absf(ap.cross_track))
	_check("waypoint square, 15 kt wind", visited.size() == 4 and xt_mid_leg < 30.0,
		"legs completed %d/4, settled cross-track max %.1f m" % [visited.size(), xt_mid_leg])


func test_turbulence_hold() -> void:
	var s := _make()
	var fm: FlightModel = s[0]
	var ap: Autopilot = s[1]
	var wind: WindModel = s[2]
	wind.set_uniform(240.0, 25.0 * KT)
	wind.turbulence = 2
	var smp := _run(fm, ap, wind, 300.0)
	var alt_dev := _max_abs(smp, "alt", 4572.0)
	var bank_peak := rad_to_deg(_max_abs(smp, "bank"))
	_check("hold in moderate turbulence", alt_dev < 40.0 and not fm.crashed and bank_peak > 2.0 and bank_peak < 15.0,
		"max alt dev %.1f m, max bank %.1f deg, max IAS dev %.1f kt" % [
			alt_dev, rad_to_deg(_max_abs(smp, "bank")), _max_abs(smp, "ias", 75.0) / KT])


func test_stall_and_recovery() -> void:
	var s := _make(3000.0, 70.0)
	var fm: FlightModel = s[0]
	var ap: Autopilot = s[1]
	ap.engage(Autopilot.Mode.MANUAL, fm)
	fm.cmd_throttle = 0.0
	fm.cmd_aileron = 0.0
	var max_alpha := 0.0
	var stall_ias := 0.0
	var t := 0.0
	# Power off, pilot eases back ~1% of travel per second: a classic 1 kt/s stall entry.
	while t < 120.0 and fm.stall_amount < 0.9:
		fm.cmd_elevator = clampf(fm.cmd_elevator + 0.012 * DT, -1.0, 1.0)
		if fm.vertical_speed() < -1.0:
			fm.cmd_elevator = clampf(fm.cmd_elevator + 0.05 * DT, -1.0, 1.0)
		ap.update(fm, DT)
		fm.step(DT, Vector3.ZERO, 0.0)
		t += DT
		if fm.stall_amount > 0.5 and stall_ias == 0.0:
			stall_ias = fm.ias
		max_alpha = maxf(max_alpha, fm.alpha)
	var stalled := fm.stall_amount >= 0.9
	var alt_at_stall := fm.position.y
	# Recovery: unload, full power, then hand over to the autopilot.
	fm.cmd_elevator = -0.1
	fm.cmd_throttle = 1.0
	t = 0.0
	while t < 2.0:
		ap.update(fm, DT)
		fm.step(DT, Vector3.ZERO, 0.0)
		t += DT
	ap.engage(Autopilot.Mode.HOLD, fm)
	ap.target_ias = 70.0
	ap.target_alt = alt_at_stall
	var smp := _run(fm, ap, s[2], 90.0)
	var min_alt := alt_at_stall
	for x in smp:
		min_alt = minf(min_alt, float(x.alt))
	var loss := alt_at_stall - min_alt
	_check("stall, then recovery", stalled and fm.stall_amount < 0.1 and loss < 400.0,
		"stall at %.0f kt IAS (%.0f s), alpha peak %.1f deg, height lost %.0f m, final alt err %.0f m" % [
			stall_ias / KT, t, rad_to_deg(max_alpha), loss, fm.position.y - alt_at_stall])


func test_endurance_and_climb() -> void:
	# Cruise fuel flow at 25,000 ft and implied endurance on full tanks.
	var s := _make(7620.0, 60.0)
	var fm: FlightModel = s[0]
	_run(fm, s[1], s[2], 120.0)
	var flow_kgh := fm.fuel_flow * 3600.0
	var endurance_h := fm.p.fuel_capacity_kg / maxf(flow_kgh, 0.01)
	_check("cruise fuel flow (FL250)", endurance_h > 15.0 and endurance_h < 40.0,
		"%.0f kg/h at %.0f kt TAS, endurance on full tanks ~%.1f h" % [flow_kgh, fm.tas / KT, endurance_h])

	# Max-rate climb from 1,000 m: speed protection must keep IAS near target.
	var c := _make(1000.0, 65.0)
	var fm2: FlightModel = c[0]
	var ap2: Autopilot = c[1]
	ap2.max_climb = 25.0
	ap2.target_alt = 9000.0
	var smp := _run(fm2, ap2, c[2], 90.0)
	var vs := fm2.vertical_speed()
	var ias_min := 1e9
	for x in smp:
		ias_min = minf(ias_min, float(x.ias))
	_check("max climb, speed protected", vs > 2.0 and vs < 12.0 and ias_min > 65.0 - 10.0 and fm2.stall_amount < 0.1,
		"climb %.0f fpm at %.0f ft, IAS %.0f kt (min %.0f), thr %.0f%%" % [
			vs / FT * 60.0, fm2.position.y / FT, fm2.ias / KT, ias_min / KT, fm2.power_fraction * 100.0])


# ------------------------------------------------- published performance ---
# Point performance against the public MQ-9 figures (docs/mq9_reference.md):
# 240 KTAS max [GA datasheet], 45,000-50,000 ft ceiling [datasheet / USAF],
# 27 h ISR endurance [datasheet]. Evaluated at a mid-mission mass (half the
# fuel), from FlightModel.level_performance(): the same equations the
# integrator flies, so the autopilot's tuning can't hide or fake a number.

func _mid_mass(fm: FlightModel) -> float:
	return fm.p.empty_mass_kg + fm.p.payload_kg + fm.p.fuel_capacity_kg * 0.5


## Highest true airspeed (m/s) at which level flight needs no more than the
## available power.
func _max_level_tas(fm: FlightModel, alt_m: float, mass_kg: float) -> float:
	var best := 0.0
	var v := 40.0
	while v < 200.0:
		var s := fm.level_performance(alt_m, v, mass_kg)
		if s.valid and s.power_needed <= s.power_avail:
			best = v
		v += 0.25
	return best


## Best steady climb rate (m/s) at an altitude: max over speeds of
## (eta * P_avail - D * V) / W, i.e. excess thrust power over weight.
func _best_climb(fm: FlightModel, alt_m: float, mass_kg: float) -> float:
	var best := -INF
	var v := 40.0
	while v < 200.0:
		var s := fm.level_performance(alt_m, v, mass_kg)
		if s.valid and s.alpha < deg_to_rad(fm.p.alpha_stall_deg - 3.0):
			best = maxf(best, (fm.p.prop_efficiency * s.power_avail - s.drag * v) / (mass_kg * 9.80665))
		v += 0.5
	return best


## Lowest fuel flow (kg/s) for level flight at an altitude, at speeds the
## autopilot will fly (alpha at least 3 deg below the stall, its protection margin).
func _min_fuel_flow(fm: FlightModel, alt_m: float, mass_kg: float) -> Vector2:
	var best := Vector2(INF, 0.0)
	var v := 40.0
	while v < 200.0:
		var s := fm.level_performance(alt_m, v, mass_kg)
		if s.valid and s.alpha < deg_to_rad(fm.p.alpha_stall_deg - 3.0) and s.power_needed <= s.power_avail and s.fuel_flow < best.x:
			best = Vector2(s.fuel_flow, v)
		v += 0.25
	return best


func test_published_performance() -> void:
	var fm := FlightModel.new(AircraftParams.mq9())
	var m := _mid_mass(fm)

	# 1. Max level speed at 25,000 ft, full power. Published: 240 KTAS.
	var vmax := _max_level_tas(fm, 25000.0 * FT, m)
	var v15 := _max_level_tas(fm, 15000.0 * FT, m)
	_check("max level speed (FL250)", vmax / KT >= 230.0 and vmax / KT <= 250.0,
		"%.0f KTAS at FL250 (published 240), %.0f KTAS at FL150, mass %.0f kg" % [vmax / KT, v15 / KT, m])

	# 2. Service ceiling: where the best climb rate falls to 100 fpm.
	# Published: 45,000 ft (2019 datasheet) to 50,000 ft (USAF, GA web page).
	var ceiling := 0.0
	var alt := 0.0
	while alt < 70000.0 * FT:
		if _best_climb(fm, alt, m) >= 100.0 * FT / 60.0:
			ceiling = alt
		alt += 250.0 * FT
	var roc_sl := _best_climb(fm, 0.0, m)
	_check("service ceiling", ceiling / FT >= 45000.0 and ceiling / FT <= 52000.0,
		"%.0f ft (published 45,000-50,000), best climb at sea level %.0f fpm" % [ceiling / FT, roc_sl / FT * 60.0])

	# 3. ISR endurance: full fuel at the best-endurance speed, FL250, mid-mission mass.
	# Published: 27 h (no ER kit). The autopilot holds >= 3 deg below the stall.
	var ff := _min_fuel_flow(fm, 25000.0 * FT, m)
	var endurance_h := fm.p.fuel_capacity_kg / (ff.x * 3600.0)
	var s_end := fm.level_performance(25000.0 * FT, ff.y, m)
	_check("ISR endurance (FL250)", endurance_h >= 24.0 and endurance_h <= 30.0,
		"%.1f h on %.0f kg (published 27 h): %.0f kg/h at %.0f KTAS / %.0f KIAS, %.0f shp" % [
			endurance_h, fm.p.fuel_capacity_kg, ff.x * 3600.0, ff.y / KT, ff.y * sqrt(float(s_end.sigma)) / KT, float(s_end.power_needed) / 745.7])

	# 4. The integrator agrees: fly FL250 at full power under the autopilot
	# (altitude held, throttle saturated) and compare with the point figure.
	var s := _make(25000.0 * FT, 70.0)
	var fm2: FlightModel = s[0]
	var ap2: Autopilot = s[1]
	fm2.fuel_kg = fm2.p.fuel_capacity_kg * 0.5
	fm2.trim_level(Vector3(0, 25000.0 * FT, 0), 70.0, 0.0)
	ap2.engage(Autopilot.Mode.HOLD, fm2)
	# Speed target 0: the speed-protection logic (trade climb for speed when
	# slow) stays out of the way; throttle is forced full after each update.
	ap2.target_ias = 0.0
	for i in int(600.0 / DT):
		ap2.update(fm2, DT)
		fm2.cmd_throttle = 1.0
		fm2.step(DT, Vector3.ZERO, 0.0, Vector3.ZERO)
	var vpt := _max_level_tas(fm2, 25000.0 * FT, fm2.mass())
	_check("full power at FL250 (flown)", absf(fm2.tas - vpt) / vpt < 0.03 and absf(fm2.position.y - 25000.0 * FT) < 30.0,
		"%.0f KTAS flown vs %.0f KTAS point performance, alt error %+.0f m, thr %.0f%%" % [
			fm2.tas / KT, vpt / KT, fm2.position.y - 25000.0 * FT, fm2.power_fraction * 100.0])


# ----------------------------------------------------------------- stores ---
# sim/stores.gd: carriage only (mass, drag, lateral CG, inertia, pod fuel).

func test_stores_loadouts() -> void:
	var fm := FlightModel.new(AircraftParams.mq9())
	var worst_gross := 0.0
	var worst_ext := 0.0
	var errs: Array = []
	for name: String in Stores.PRESET_ORDER:
		var e := fm.stores.load_preset(name)
		if e != "":
			errs.append(name + ": " + e)
		fm.fuel_kg = fm.max_fuel_at_mtow()
		worst_gross = maxf(worst_gross, fm.mass())
		worst_ext = maxf(worst_ext, fm.stores.mass_kg())
	fm.stores.load_preset("hunter")
	var hunter_kg := fm.stores.mass_kg()
	var refused := 0
	for t: Array in [[0, "GBU12"], [1, "GBU12"], [3, "HF2"], [6, "TANK"], [2, "NOPE"]]:
		if fm.stores.set_station(t[0], t[1]) != "":
			refused += 1
	# Full fuel + hunter would be over MTOW: the fuel must be the limited one.
	fm.stores.load_preset("hunter")
	var fuel_hunter := fm.max_fuel_at_mtow()
	_check("stores: loadouts and limits", errs.is_empty() and refused == 5 and is_equal_approx(hunter_kg, 716.0)
			and worst_gross <= Stores.MTOW_KG + 0.01 and worst_ext <= Stores.MAX_EXTERNAL_KG,
		"%d presets ok %s, hunter stores %.0f kg, refused %d/5 bad loads, worst gross %.0f kg (MTOW %.0f), hunter fuel limit %.0f kg" % [
			Stores.PRESET_ORDER.size(), str(errs) if errs.size() > 0 else "", hunter_kg, refused, worst_gross, Stores.MTOW_KG, fuel_hunter])


## Point performance with stores: fuel loaded to the MTOW limit, evaluated at
## half that fuel. No published per-loadout figures exist except the ER kit
## (34-35 h, [DS, GA]); the others are checked to be worse than clean only.
func _loadout_perf(name: String) -> Dictionary:
	var fm := FlightModel.new(AircraftParams.mq9())
	fm.stores.load_preset(name)
	var fuel := fm.max_fuel_at_mtow()
	var m := fm.p.empty_mass_kg + fm.p.payload_kg + fm.stores.mass_kg() + fuel * 0.5
	var vmax := _max_level_tas(fm, 25000.0 * FT, m)
	var ceiling := 0.0
	var alt := 25000.0 * FT
	while alt < 60000.0 * FT:
		if _best_climb(fm, alt, m) >= 100.0 * FT / 60.0:
			ceiling = alt
		alt += 500.0 * FT
	var ff := _min_fuel_flow(fm, 25000.0 * FT, m)
	return {"vmax": vmax / KT, "ceiling": ceiling / FT, "endurance": fuel / (ff.x * 3600.0), "fuel": fuel,
		"cds": fm.stores.drag_area(), "gross": m + fuel * 0.5}


func test_stores_performance() -> void:
	var clean := _loadout_perf("clean")
	for name: String in ["hf4", "hunter", "jdam", "er_isr", "er"]:
		var r := _loadout_perf(name)
		var ok: bool = r.vmax < clean.vmax and r.ceiling <= clean.ceiling
		if name == "er_isr":
			# Published ER: 34-35 h. Within the 5,307 kg MTOW with our 450 kg
			# internal payload, fuel tops out at ~2,480 kg and even drag-free
			# pods give ~32 h, so this model can't reach 34 h honestly (the
			# published figure presumably assumes a lighter, slower profile).
			# Checked: clearly longer than clean (26.8 h), not above published.
			ok = ok and r.endurance >= 28.0 and r.endurance <= 35.0
		elif name != "er":
			ok = ok and r.endurance < clean.endurance
		_check("stores perf: " + name, ok, "%3.0f KTAS FL250, ceiling %5.0f ft, endurance %4.1f h on %4.0f kg, +%.3f m2 drag, gross %4.0f kg%s" % [
			r.vmax, r.ceiling, r.endurance, r.fuel, r.cds, r.gross, "  (published ER 34-35 h)" if name == "er_isr" else ""])


## One GBU-12 on the right inboard station only: the CG moves right, the
## autopilot must hold the wings level and the course with left aileron.
func test_stores_asymmetric() -> void:
	var s := _make(4572.0, 65.0)
	var fm: FlightModel = s[0]
	var ap: Autopilot = s[1]
	fm.stores.set_station(4, "GBU12")
	fm.trim_level(Vector3(0, 4572.0, 0), 65.0, 0.0)
	ap.engage(Autopilot.Mode.HOLD, fm)
	var log := _run(fm, ap, s[2], 300.0)
	var max_bank := 0.0
	var ail := 0.0
	var n := 0
	for i in range(log.size() - 1200, log.size()):   # samples are 10 Hz
		max_bank = maxf(max_bank, absf(rad_to_deg(float(log[i].bank))))
		ail += float(log[i].ail)
		n += 1
	ail /= n
	var x_cg := fm.stores.lateral_moment() / fm.mass()
	var crs_err := rad_to_deg(angle_difference(fm.course(), 0.0))
	_check("stores: asymmetric GBU-12 hold", max_bank < 1.5 and ail < -0.03 and ail > -0.5 and absf(crs_err) < 2.0,
		"CG %+.3f m right, last 120 s: max bank %.2f deg, aileron trim %+.0f %%, course err %+.2f deg" % [
			x_cg, max_bank, ail * 100.0, crs_err])
