extends SceneTree
## Headless checks for the sensor channels: the IR heat model
## (sim/thermal_model.gd) and automatic gain (sim/auto_gain.gd).
## Run: godot --headless --path . --script res://tests/sensor_tests.gd

var _failures := 0
var _results: Array[String] = []
const C := ThermalModel.Cls


func _initialize() -> void:
	test_diurnal_air()
	test_water_crossover()
	test_vegetation_cool()
	test_rock_holds_heat()
	test_lut_range()
	test_agc()
	test_identification()
	test_datalink_delay()
	test_datalink_quality()
	print("\n==== RESULTS ====")
	for r in _results:
		print(r)
	print("FAILURES: %d" % _failures)
	quit(1 if _failures > 0 else 0)


func _check(name: String, ok: bool, detail: String) -> void:
	_results.append("%s  %-34s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures += 1


## UTC seconds for a local solar hour at the map (lon -5.6 => UTC = solar + 22 min).
func _utc(solar_h: float) -> float:
	return fposmod((solar_h + 5.6 / 15.0) * 3600.0, 86400.0)


func _c(k: float) -> float:
	return k - 273.15


func test_diurnal_air() -> void:
	var m := ThermalModel.new()
	var lo := INF
	var hi := -INF
	var hi_h := 0.0
	for i in 96:
		var t := m.air_temp_c(_utc(i * 0.25))
		lo = minf(lo, t)
		if t > hi:
			hi = t
			hi_h = i * 0.25
	_check("air temperature cycle", absf(lo - 12.0) < 0.1 and absf(hi - 30.0) < 0.1 and absf(hi_h - 15.0) < 0.3,
		"min %.1f C, max %.1f C at %.2f h local solar (estimates for mid-April)" % [lo, hi, hi_h])


## Water vs sunlit sand: cooler by day, warmer at night, two crossovers
## (one after sunrise, one around/after sunset). The classic IR crossover.
func test_water_crossover() -> void:
	var m := ThermalModel.new()
	var noon := _c(m.sunlit_temp_k(C.SAND, _utc(13.0))) - _c(m.class_temp_k(C.WATER, _utc(13.0)))
	var night := _c(m.class_temp_k(C.WATER, _utc(3.0))) - _c(m.sunlit_temp_k(C.SAND, _utc(3.0)))
	var crossings: Array = []
	var prev := 0.0
	for i in 289:
		var h := i * 24.0 / 288.0
		var d := m.sunlit_temp_k(C.SAND, _utc(h)) - m.class_temp_k(C.WATER, _utc(h))
		if i > 0 and signf(d) != signf(prev):
			crossings.append(h)
		prev = d
	var ok: bool = noon > 10.0 and night > 3.0 and crossings.size() == 2 \
		and crossings[0] > 5.5 and crossings[0] < 10.0 and crossings[1] > 16.0 and crossings[1] < 22.0
	_check("water / sand crossover", ok, "sand %+.1f K over water at 13:00, water %+.1f K over sand at 03:00, crossovers at %s h local" % [
		noon, night, ", ".join(crossings.map(func(x: float) -> String: return "%.1f" % x))])


func test_vegetation_cool() -> void:
	var m := ThermalModel.new()
	var t := _utc(13.0)
	var air := m.air_temp_c(t)
	var palm := _c(m.sunlit_temp_k(C.PALM, t))
	var crop := _c(m.sunlit_temp_k(C.CROP, t))
	var plain := _c(m.sunlit_temp_k(C.PLAIN, t))
	_check("vegetation near air by day", absf(palm - air) < 5.0 and absf(crop - air) < 5.0 and plain - crop > 15.0,
		"13:00 air %.1f C: palm %.1f, crops %.1f, sunlit plain %.1f C" % [air, palm, crop, plain])


## Two hours after sunset (~20:30 local in April) rock still holds heat, sand has dumped it.
func test_rock_holds_heat() -> void:
	var m := ThermalModel.new()
	var t := _utc(20.5)
	var rock := _c(m.class_temp_k(C.ROCK, t))
	var sand := _c(m.class_temp_k(C.SAND, t))
	var wall := _c(m.class_temp_k(C.MUD_WALL, t))
	var air := m.air_temp_c(t)
	_check("rock and walls warm after dusk", rock - sand > 3.0 and wall > air,
		"20:30 air %.1f C: rock %.1f, sand %.1f, mud wall %.1f C" % [air, rock, sand, wall])


func test_lut_range() -> void:
	var m := ThermalModel.new()
	var lo := INF
	var hi := -INF
	var t0 := Time.get_ticks_usec()
	for h in 24:
		var img := m.build_lut(_utc(float(h)))
		for c in ThermalModel.COUNT:
			var v := img.get_pixel(c, 0).r
			lo = minf(lo, v)
			hi = maxf(hi, v + img.get_pixel(c, 0).g * ThermalModel.SUN_IMMEDIATE_K / (ThermalModel.T_HI - ThermalModel.T_LO))
	var ms := (Time.get_ticks_usec() - t0) / 24000.0
	_check("IR lookup table in range", lo > 0.05 and hi < 0.95 and ms < 50.0,
		"render values %.2f..%.2f over 24 h (0..1 = %d..%d K), build %.1f ms" % [lo, hi, ThermalModel.T_LO, ThermalModel.T_HI, ms])


func test_agc() -> void:
	var a := AutoGain.new()
	var s := PackedFloat32Array()
	for i in 1000:
		s.append(0.40 + 0.10 * float(i) / 999.0)    # scene spans 0.40..0.50
	s[0] = 0.95                                     # one hot outlier
	s[1] = 0.01                                     # one cold outlier (sky)
	a.update(s, 0.25)
	var lo_ok := absf(a.low - 0.401) < 0.003 and absf(a.high - 0.499) < 0.003
	# Scene warms by 0.05: adaptation is smooth, not a jump.
	for i in s.size():
		s[i] += 0.05
	a.update(s, 0.25)
	var partial := a.low > 0.41 and a.low < 0.44
	for k in 20:
		a.update(s, 0.25)
	var settled := absf(a.low - 0.451) < 0.003
	var flat := AutoGain.new()
	var f := PackedFloat32Array()
	f.resize(100)
	f.fill(0.5)
	flat.update(f, 0.25)
	_check("automatic gain", lo_ok and partial and settled and flat.gain() <= 1.0 / flat.min_span + 0.01,
		"percentile window %.3f..%.3f (outliers ignored), step response %s, settled %.3f, flat-scene gain capped at %.0f" % [
			0.401, 0.499, "smooth" if partial else "WRONG", a.low, flat.gain()])


## Johnson criteria (sim/identification.gd): from 15,000 ft on a 2.8 km
## orbit the slant range is ~4.7 km. A person needs ULTN to be identified,
## NARO only detects him; a vehicle is recognised at NARO; IR's 512 lines see
## less than the 720-line DTV at the same FOV.
func test_identification() -> void:
	var p_ultn := Identification.assess("person", 4700.0, 0.5, 0)
	var p_naro := Identification.assess("person", 4700.0, 1.6, 0)
	var v_naro := Identification.assess("vehicle", 4700.0, 1.6, 0)
	var v_medm := Identification.assess("vehicle", 4700.0, 6.0, 0)
	var p_ir := Identification.assess("person", 4700.0, 0.5, 2)
	var half := absf(Identification.probability(6.4, 6.4) - 0.5) < 1e-6
	var ok := half and Identification.level(p_ultn) == "IDENTIFY" and Identification.level(p_naro) == "DETECT" 		and Identification.level(v_naro) == "RECOGNIZE" and Identification.level(v_medm) == "DETECT" 		and float(p_ir.identify) < float(p_ultn.identify)
	_check("identification (Johnson)", ok,
		"4.7 km: person ULTN %.1f px ID %d%%, NARO %.1f px REC %d%%; vehicle NARO REC %d%% ID %d%%, MEDM DET %d%%; person ULTN IR ID %d%%" % [
			float(p_ultn.pixels), int(float(p_ultn.identify) * 100), float(p_naro.pixels), int(float(p_naro.recognize) * 100),
			int(float(v_naro.recognize) * 100), int(float(v_naro.identify) * 100), int(float(v_medm.detect) * 100), int(float(p_ir.identify) * 100)])


## Datalink: commands arrive one delay later, in order; off = at once.
func test_datalink_delay() -> void:
	var lk := DataLink.new(DataLink.Mode.SATCOM, 7)
	var got: Array = []                 # reference type: the lambdas append to it (lesson 1)
	var dt := 1.0 / 120.0
	var sent := 0
	var t := 0.0
	while t < 3.0:
		if sent < 30 and t >= sent * 0.05:
			var k := sent
			var at := lk.time
			lk.uplink(func() -> void: got.append([k, lk.time - at]))
			sent += 1
		lk.update(dt)
		t += dt
	var in_order := true
	var lo := INF
	var hi := 0.0
	for i in got.size():
		in_order = in_order and int(got[i][0]) == i
		lo = minf(lo, float(got[i][1]))
		hi = maxf(hi, float(got[i][1]))
	var off := DataLink.new(DataLink.Mode.OFF)
	var ran: Array = []
	off.uplink(func() -> void: ran.append(true))
	var los := DataLink.new(DataLink.Mode.LOS)
	_check("datalink delay", got.size() == 30 and in_order and lo >= 0.70 and hi <= 0.80 + dt and ran.size() == 1 and los.delay() < 0.1,
		"SATCOM %d/30 commands in order, arrived %.0f-%.0f ms after sending; LOS %.0f ms; off: ran at once %s" % [
		got.size(), lo * 1000.0, hi * 1000.0, los.delay() * 1000.0, ran.size() == 1])


## Datalink: still pictures encode clean, motion costs quality, dropouts
## happen at about the modelled rate and leave corrupt blocks behind.
func test_datalink_quality() -> void:
	var res := {}
	for m: int in [DataLink.Mode.SATCOM, DataLink.Mode.LOS]:
		for motion: float in [0.0, 10.0, 30.0]:
			var lk := DataLink.new(m, 3)
			var e := {}
			for i in 30:
				e = lk.encode(motion, 720.0)
			res["%d_%d" % [m, int(motion)]] = e
	var sat_still: float = res["2_0"].q
	var sat_slew: float = res["2_30"].q
	var los_slew: float = res["1_30"].q
	# Dropouts over 10 simulated hours at 30 Hz frame steps.
	var lk2 := DataLink.new(DataLink.Mode.SATCOM, 11)
	var down := 0.0
	var broken_seen := false
	var dt := 1.0 / 30.0
	for i in int(36000.0 / dt):
		lk2.update(dt)
		if not lk2.up():
			down += dt
		elif lk2.recover_left > 0.0 and float(lk2.encode(0.0).broken) > 0.0:
			broken_seen = true
	var expect := 36000.0 / float(DataLink.DROP_EVERY_S[DataLink.Mode.SATCOM])
	_check("datalink compression", sat_still > 0.9 and sat_slew < 0.5 and los_slew > sat_slew and float(res["2_30"].stale) > 0.0
		and float(res["2_0"].stale) == 0.0 and absf(lk2.dropouts - expect) < 4.0 * sqrt(expect) and broken_seen,
		"SATCOM still q %.2f, slew 10 px/frame q %.2f, 30 px q %.2f (skipped blocks %.0f%%); LOS 30 px q %.2f; %d dropouts in 10 h (expect ~%.0f), down %.0f s, corrupt blocks after: %s" % [
		sat_still, float(res["2_10"].q), sat_slew, float(res["2_30"].stale) * 100.0, los_slew, lk2.dropouts, expect, down, broken_seen])
