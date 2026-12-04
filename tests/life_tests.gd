extends SceneTree
## Headless ground-life checks (sim/routine.gd, world/people.gd with
## world/traffic.gd on the real map):
##   prayer times   order and spacing for the mission date at the map centre
##   day rhythm     a simulated 24 h: nearly nobody out at night, busy morning
##                  and evening, a lull in the heat of the day
##   mosque         men gather in each settlement's mosque for the prayers
##   drivers        parked cars' drivers walk into a house and back out; cars
##                  don't wait long for them
## Run: godot --headless --path . --script res://tests/life_tests.gd

var _world: TerrainWorld
var _failures := 0
var _results: Array[String] = []


func _initialize() -> void:
	_world = TerrainWorld.new()
	root.add_child(_world)
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(name: String, ok: bool, detail: String) -> void:
	_results.append("%s  %-34s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures += 1


func _hm(h: float) -> String:
	var m := int(round(fposmod(h, 24.0) * 60.0))
	return "%02d:%02d" % [m / 60, m % 60]


func _run() -> void:
	var sky: SkyController = _world.sky
	var pm: PeopleManager = _world.people
	var tr: TrafficManager = _world.traffic
	pm.set_physics_process(false)
	tr.set_physics_process(false)
	sky.set_process(false)

	# --- prayer times
	var pt := Routine.prayer_times(sky.day_of_year, sky.lat_deg, sky.lon_deg)
	var order := ["fajr", "sunrise", "dhuhr", "asr", "maghrib", "isha"]
	var ok := true
	for i in order.size() - 1:
		ok = ok and pt.has(order[i]) and pt.has(order[i + 1]) and float(pt[order[i]]) < float(pt[order[i + 1]])
	var dawn := float(pt.sunrise) - float(pt.fajr)
	var dusk := float(pt.isha) - float(pt.maghrib)
	var asr_gap := float(pt.asr) - float(pt.dhuhr)
	ok = ok and absf(float(pt.dhuhr) - 12.0) < 0.5 and dawn > 1.1 and dawn < 1.7 and dusk > 1.0 and dusk < 1.7 and asr_gap > 2.5 and asr_gap < 4.5
	_check("prayer times (day %d)" % sky.day_of_year, ok, "local solar: fajr %s sunrise %s dhuhr %s asr %s maghrib %s isha %s (noon el %.1f deg)" % [
		_hm(pt.fajr), _hm(pt.sunrise), _hm(pt.dhuhr), _hm(pt.asr), _hm(pt.maghrib), _hm(pt.isha), pt.noon_el])

	# --- a day: start at local midnight, 2 s steps
	var lon_h := sky.lon_deg / 15.0
	sky.utc = fposmod((0.0 - lon_h) * 3600.0, 86400.0)
	var dt := 2.0
	var residents := pm.persons.filter(func(p: Dictionary) -> bool: return int(p.vehicle) < 0)
	var n_res := residents.size()
	var hourly: Array = []
	hourly.resize(24)
	hourly.fill(0.0)
	var samples: Array = []
	samples.resize(24)
	samples.fill(0)
	var mosque_peak := {}             # prayer -> {settlement: max count}
	var t0 := Time.get_ticks_msec()
	var steps := int(86400.0 / dt)
	for step in steps:
		sky.utc = fposmod(sky.utc + dt, 86400.0)
		pm._physics_process(dt)
		if step % 30 != 0:
			continue
		var h := pm._local_h()
		var out := 0
		var in_mosque := {}
		for p: Dictionary in residents:
			var st: int = p.state
			if st == PeopleManager.State.WALK or st == PeopleManager.State.STAY:
				out += 1
			elif st == PeopleManager.State.IN and int(p.inside) == -2:
				in_mosque[int(p.sett)] = int(in_mosque.get(int(p.sett), 0)) + 1
		var hi := int(h) % 24
		hourly[hi] = float(hourly[hi]) + float(out) / float(n_res)
		samples[hi] = int(samples[hi]) + 1
		for name: String in PeopleManager.MOSQUE_P:
			if absf(pm._hdiff(h, float(pt[name]) + 0.1)) < 0.1:
				var mp: Dictionary = mosque_peak.get(name, {})
				for s: int in in_mosque:
					mp[s] = maxi(int(mp.get(s, 0)), int(in_mosque[s]))
				mosque_peak[name] = mp
	var ms := Time.get_ticks_msec() - t0
	var frac: Array[float] = []
	for i in 24:
		frac.append(float(hourly[i]) / maxf(float(samples[i]), 1.0))
	var night := (frac[1] + frac[2] + frac[3]) / 3.0
	var morning := (frac[8] + frac[9] + frac[10]) / 3.0
	var heat := (frac[14] + frac[15]) / 2.0
	var evening := (frac[17] + frac[18] + frac[19]) / 3.0
	var prof := ""
	for i in range(0, 24, 2):
		prof += "%02dh %d%%  " % [i, int(round(frac[i] * 100.0))]
	print("OUTDOORS by hour  ", prof)
	_check("day rhythm (%d residents)" % n_res, night < 0.05 and morning > 0.18 and evening > morning * 0.9 and heat < morning * 0.75,
		"out of doors: night %d%%, morning %d%%, heat of the day %d%%, evening %d%%; 24 h in %d ms" % [
		int(night * 100), int(morning * 100), int(heat * 100), int(evening * 100), ms])
	var line := ""
	var mok := true
	for name: String in PeopleManager.MOSQUE_P:
		var mp: Dictionary = mosque_peak.get(name, {})
		var town_n := int(mp.get(0, 0))
		var vil := 0
		for s: int in mp:
			if s != 0:
				vil = maxi(vil, int(mp[s]))
		line += "%s town %d / village up to %d, " % [name, town_n, vil]
		mok = mok and town_n >= (5 if name == "fajr" else 12) and vil >= 1
	_check("mosque attendance", mok, line.trim_suffix(", "))

	# --- drivers: traffic and people together, 0.1 s steps, 15 min, from 09:00
	sky.utc = fposmod((9.0 - lon_h) * 3600.0, 86400.0)
	pm._physics_process(0.1)          # clock jump: everyone re-placed
	var got_out := 0
	var boarded := 0
	var long_wait := 0
	var was := {}
	for p: Dictionary in pm.persons:
		if int(p.vehicle) >= 0:
			was[int(p.id)] = int(p.state)
	for step in 15 * 60 * 10:
		sky.utc = fposmod(sky.utc + 0.1, 86400.0)
		tr._physics_process(0.1)
		pm._physics_process(0.1)
		if step % 10 != 0:
			continue
		for p: Dictionary in pm.persons:
			if int(p.vehicle) < 0:
				continue
			var st: int = p.state
			var w: int = was[int(p.id)]
			if w == PeopleManager.State.CAR and st == PeopleManager.State.WALK:
				got_out += 1
			if w != PeopleManager.State.CAR and st == PeopleManager.State.CAR:
				boarded += 1
			was[int(p.id)] = st
		for v: Dictionary in tr.vehicles:
			if v.state == "park" and float(v.timer) < -60.0 and float(v.timer) > -61.0:
				long_wait += 1
				var dp: Dictionary = pm.persons[int(v.driver)] if int(v.driver) >= 0 else {}
				var rest := 0.0
				if not dp.is_empty() and int(dp.state) == PeopleManager.State.WALK:
					var path: PackedVector3Array = dp.path
					for k in range(int(dp.pi), path.size() - 1):
						rest += path[k].distance_to(path[k + 1])
				print("WAIT car %d driver state %s goal %s called %s rest %.0f m speed %.2f path pts %d" % [v.id,
					dp.get("state", -1), dp.get("goal", ""), dp.get("car_called", false), rest, dp.get("speed", 0.0), (dp.get("path", PackedVector3Array()) as PackedVector3Array).size()])
	_check("drivers", got_out >= 5 and boarded >= 5 and long_wait <= 2,
		"15 min: %d drivers got out and walked to a house, %d walked back and drove off, %d cars waited over a minute" % [
		got_out, boarded, long_wait])

	print("\n==== LIFE RESULTS ====")
	for r in _results:
		print(r)
	print("FAILURES: %d" % _failures)
	quit(1 if _failures > 0 else 0)
