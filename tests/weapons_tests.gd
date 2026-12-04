extends SceneTree
## Headless checks for weapons release (sim/weapons.gd, Stores.release_round).
## Gameplay abstractions: these check that engagements behave believably
## (guided = metre-level, unguided = large miss, zone logic agrees with the
## fly-out), not that any number matches a real weapon.
## Run: godot --headless --path . --script res://tests/weapons_tests.gd

var _failures := 0
var _results: Array[String] = []
const GROUND := 810.0          # town pad height, flat for these tests
const ALT := 4572.0            # 15,000 ft
const V := 75.0                # m/s TAS, ~146 kt


func _initialize() -> void:
	test_hellfire()
	test_laser_bomb_zone()
	test_jdam_without_laser()
	test_laser_lost()
	test_release_mass()
	test_interlocks()
	test_blast()
	print("\n==== WEAPONS RESULTS ====")
	for r in _results:
		print(r)
	print("FAILURES: %d" % _failures)
	quit(1 if _failures > 0 else 0)


func _check(name: String, ok: bool, detail: String) -> void:
	_results.append("%s  %-34s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures += 1


func _gh(_x: float, _z: float) -> float:
	return GROUND


## Fly every round to impact with a fixed spot (or a spot that switches off
## at `lase_until` seconds). Returns the impacts.
func _fly(w: Weapons, spot: Vector3, lase_until: float = INF) -> Array:
	var t := 0.0
	while not w.rounds.is_empty() and t < 200.0:
		w.step(0.02, spot if t < lase_until else Vector3.INF, _gh)
		t += 0.02
	return w.impacts


func _stats(imps: Array, aim: Vector3) -> Vector2:
	var worst := 0.0
	var sum := 0.0
	for i: Dictionary in imps:
		var d := Vector2(i.pos.x - aim.x, i.pos.z - aim.z).length()
		worst = maxf(worst, d)
		sum += d
	return Vector2(sum / maxf(imps.size(), 1), worst)


## Hellfire from 15,000 ft at a lased point 5 km ahead (slant ~6 km):
## 20 rounds, mean miss within ~2 m, every one within 5 m, 15-35 s flight.
func test_hellfire() -> void:
	var w := Weapons.new(1234)
	w.master_arm = true
	var spot := Vector3(0, GROUND, -5000)
	var chk := w.check_release("HF", Vector3(0, ALT, 0), Vector3(0, 0, -V), spot, Vector3.INF, _gh)
	for i in 20:
		w.release("HF", Vector3(0, ALT, 0), Vector3(0, 0, -V), spot, Vector3.INF)
	var imps := _fly(w, spot)
	var st := _stats(imps, spot)
	var tof: float = imps[0].t if imps.size() > 0 else 0.0
	_check("Hellfire on a lased point", chk.ok and imps.size() == 20 and st.x < 2.5 and st.y < 5.0 and tof > 15.0 and tof < 35.0,
		"zone %s, 20 rounds: mean miss %.1f m, worst %.1f m, flight %.1f s (sigma 1 m estimate)" % [chk.reason, st.x, st.y, tof])


## GBU-12 from 15,000 ft at 146 kt: a lased point 2.5 km ahead is IN ZONE and
## hits; 15 km is refused (TOO FAR); and a drop 1.5 km past the computed zone
## edge must fall short (zone and fly-out agree). From this slow, medium-
## altitude release the edge comes out ~3.5 km (a property of the estimate
## numbers, not data).
func test_laser_bomb_zone() -> void:
	var w := Weapons.new(99)
	w.master_arm = true
	var pos := Vector3(0, ALT, 0)
	var vel := Vector3(0, 0, -V)
	var near := Vector3(0, GROUND, -2500)
	var c1 := w.check_release("GBU12", pos, vel, near, Vector3.INF, _gh)
	for i in 10:
		w.release("GBU12", pos, vel, near, Vector3.INF)
	var st := _stats(_fly(w, near), near)
	var tof: float = w.impacts[0].t
	var far := w.check_release("GBU12", pos, vel, Vector3(0, GROUND, -15000), Vector3.INF, _gh)
	# Find the zone edge ahead and drop just past it: it must fall short.
	var edge := 0.0
	for d in range(1500, 14000, 250):
		if w.check_release("GBU12", pos, vel, Vector3(0, GROUND, -d), Vector3.INF, _gh).ok:
			edge = d
	var beyond := Vector3(0, GROUND, -(edge + 1500.0))
	var w2 := Weapons.new(5)
	w2.master_arm = true
	w2.release("GBU12", pos, vel, beyond, Vector3.INF)
	var short := _stats(_fly(w2, beyond), beyond)
	_check("GBU-12 zone and accuracy", c1.ok and st.y < 10.0 and far.reason == "TOO FAR" and edge > 2500.0 and short.x > 15.0,
		"2.5 km: %s, 10 rounds mean %.1f m worst %.1f m, %.0f s; 15 km: %s; zone edge %.1f km ahead, 1.5 km past it misses by %.0f m" % [
			c1.reason, st.x, st.y, tof, far.reason, edge / 1000.0, short.x])


## GPS bomb: no laser at all, steers to the coordinates captured at release.
func test_jdam_without_laser() -> void:
	var w := Weapons.new(7)
	w.master_arm = true
	var tgt := Vector3(600, GROUND, -2300)      # 2.4 km, off the nose
	var c := w.check_release("GBU38", Vector3(0, ALT, 0), Vector3(0, 0, -V), Vector3.INF, tgt, _gh)
	for i in 10:
		w.release("GBU38", Vector3(0, ALT, 0), Vector3(0, 0, -V), Vector3.INF, tgt)
	var st := _stats(_fly(w, Vector3.INF), tgt)
	var hf := Weapons.new(7)
	hf.master_arm = true
	var c2 := hf.check_release("HF", Vector3(0, ALT, 0), Vector3(0, 0, -V), Vector3.INF, tgt, _gh)
	_check("GBU-38 on coordinates, no laser", c.ok and st.x < 9.0 and st.y < 18.0 and c2.reason == "NO SPOT",
		"zone %s, 10 rounds mean %.1f m worst %.1f m (sigma 5 m estimate); Hellfire without spot: %s" % [c.reason, st.x, st.y, c2.reason])


## The operator stops lasing halfway: the Hellfire flies on unguided and misses.
func test_laser_lost() -> void:
	var w := Weapons.new(3)
	w.master_arm = true
	var spot := Vector3(1500, GROUND, -4500)    # off the nose: needs steering all the way
	w.release("HF", Vector3(0, ALT, 0), Vector3(0, 0, -V), spot, Vector3.INF)
	var lost := _stats(_fly(w, spot, 6.0), spot)
	var w2 := Weapons.new(3)
	w2.master_arm = true
	w2.release("HF", Vector3(0, ALT, 0), Vector3(0, 0, -V), spot, Vector3.INF)
	var kept := _stats(_fly(w2, spot), spot)
	_check("laser lost in flight", lost.x > 50.0 and kept.x < 4.0,
		"lasing kept: miss %.1f m; laser off after 6 s: miss %.0f m" % [kept.x, lost.x])


## Releasing removes mass and drag from the flight model and moves the CG.
func test_release_mass() -> void:
	var fm := FlightModel.new(AircraftParams.mq9())
	fm.stores.load_preset("hunter")
	var m0 := fm.mass()
	var cds0 := fm.stores.drag_area()
	var bomb := fm.stores.release_round(2)          # STA 3, left inboard GBU-12
	var m1 := fm.mass()
	var xcg := fm.stores.lateral_moment() / m1
	var hf := fm.stores.release_round(5)            # STA 6, one Hellfire
	var m2 := fm.mass()
	var left := int(fm.stores.rounds[5])
	var again := fm.stores.release_round(2)         # station now empty
	_check("release changes mass and CG", bomb == "GBU12" and is_equal_approx(m0 - m1, 230.0) and xcg > 0.05
			and hf == "HF2" and is_equal_approx(m1 - m2, 49.0) and left == 1 and again == "" and fm.stores.drag_area() < cds0,
		"GBU-12 off STA 3: -%.0f kg, CG %+.2f m right; Hellfire off STA 6: -%.0f kg, %d left on the rail; empty station refused: %s" % [
			m0 - m1, xcg, m1 - m2, left, again == ""])


func test_interlocks() -> void:
	var w := Weapons.new(1)
	var spot := Vector3(0, GROUND, -5000)
	var safe := w.check_release("HF", Vector3(0, ALT, 0), Vector3(0, 0, -V), spot, Vector3.INF, _gh)
	w.master_arm = true
	var close := w.check_release("HF", Vector3(0, 1200.0, 0), Vector3(0, 0, -V), Vector3(0, GROUND, -100), Vector3.INF, _gh)
	var far := w.check_release("HF", Vector3(0, ALT, 0), Vector3(0, 0, -V), Vector3(0, GROUND, -12000), Vector3.INF, _gh)
	_check("release interlocks", safe.reason == "MASTER SAFE" and close.reason == "TOO CLOSE" and far.reason == "TOO FAR",
		"master safe: %s; 400 m slant: %s; 12 km: %s" % [safe.reason, close.reason, far.reason])


## Air blast (sim/blast.gd): overpressure falls with distance, the front
## starts supersonic and slows to the speed of sound, and the numbers sit in
## the range of published TNT surface-burst curves for ~100 kg (ESTIMATES:
## tens of kPa at 30 m, a few kPa at 100 m+).
func test_blast() -> void:
	var w := 93.0
	var p10 := Blast.overpressure_kpa(10.0, w)
	var p30 := Blast.overpressure_kpa(30.0, w)
	var p100 := Blast.overpressure_kpa(100.0, w)
	var p300 := Blast.overpressure_kpa(300.0, w)
	var t30 := Blast.arrival_time(30.0, w)
	var t100 := Blast.arrival_time(100.0, w)
	var t300 := Blast.arrival_time(300.0, w)
	var mono := p10 > p30 and p30 > p100 and p100 > p300
	var fast_near := t30 < 30.0 / Blast.C0                 # supersonic over the first 30 m
	var sonic_far := absf((t300 - t100) - 200.0 / Blast.C0) < 0.06   # ~c0 between 100 and 300 m
	var ok := mono and fast_near and sonic_far and p30 > 15.0 and p30 < 120.0 and p300 < 5.0
	_check("air blast front", ok, "93 kg TNT surface burst: %.0f / %.0f / %.1f / %.1f kPa at 10/30/100/300 m; front at 30 m %.0f ms, 100 m %.0f ms, 300 m %.0f ms" % [
		p10, p30, p100, p300, t30 * 1000.0, t100 * 1000.0, t300 * 1000.0])
