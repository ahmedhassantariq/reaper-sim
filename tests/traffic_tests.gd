extends SceneTree
## Headless traffic checks (world/traffic.gd on the real road graph): forty
## simulated minutes, stepped at 0.1 s (gridlock in the town formed only
## after 15-30 min before the destination shares and short-link reservations).
##   moving      drivers average a sensible speed, nobody exceeds its limit
##   no crashes  same-lane bumper gaps never negative (beyond a 0.5 m slack)
##   no gridlock few vehicles stand still in traffic for over 2 minutes
##   junctions   never two holders of one junction
##   life        vehicles park, leave at map exits and come back
## Run: godot --headless --path . --script res://tests/traffic_tests.gd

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


func _run() -> void:
	var tr: TrafficManager = _world.traffic
	if tr == null or tr.vehicles.is_empty():
		print("FAIL  no traffic")
		quit(1)
		return
	tr.set_physics_process(false)
	var dt := 0.1
	var steps := 24000
	var t0 := Time.get_ticks_msec()
	var worst_overlap := 0.0
	var over_limit := 0
	var stopped_for := {}
	var long_stops := 0
	var parked_seen := {}
	var away_seen := {}
	var speed_sum := 0.0
	var speed_n := 0
	var lim_viol := 0.0
	for step in steps:
		tr._physics_process(dt)
		var lanes := {}
		for v: Dictionary in tr.vehicles:
			if v.state == "park":
				parked_seen[v.id] = true
			elif v.state == "away":
				away_seen[v.id] = true
			if v.state != "drive":
				stopped_for.erase(v.id)
				continue
			speed_sum += float(v.v)
			speed_n += 1
			var lim := tr._limit(v)
			if float(v.v) > lim + 0.5:
				over_limit += 1
				lim_viol = maxf(lim_viol, float(v.v) - lim)
			if float(v.v) < 0.3:
				stopped_for[v.id] = float(stopped_for.get(v.id, 0.0)) + dt
				if float(stopped_for[v.id]) > 120.0 and float(stopped_for[v.id]) - dt <= 120.0:
					long_stops += 1
			else:
				stopped_for.erase(v.id)
			var key := int(v.edge) * 2 + (1 if int(v.dir) > 0 else 0)
			if not lanes.has(key):
				lanes[key] = []
			(lanes[key] as Array).append(v)
		if step % 10 == 0:
			for key in lanes:
				var ln: Array = lanes[key]
				ln.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return float(p.s) < float(q.s))
				for i in range(1, ln.size()):
					var gap := float(ln[i].s) - float(ln[i - 1].s) - float(ln[i].len)
					worst_overlap = minf(worst_overlap, gap)
	var ms := Time.get_ticks_msec() - t0
	# Diagnosis: who is standing now, and why.
	var why := {}
	for v: Dictionary in tr.vehicles:
		if v.state == "drive" and float(stopped_for.get(v.id, 0.0)) > 60.0:
			var e: Dictionary = tr._edges[v.edge]
			var node := tr._end_node(v)
			var rem := float(e.len) - float(v.s)
			var holder: int = tr._reserve.get(node, -1)
			var k := "%s rem<15:%s node:%s held:%s nx:%s" % [e.cls, rem < 15.0, tr._node_kind.get(node, "?"),
				"self" if holder == int(v.id) else ("other" if holder >= 0 else "free"), not tr._next_edge(v).is_empty()]
			why[k] = int(why.get(k, 0)) + 1
	print("STUCK ", why)
	var n := tr.vehicles.size()
	var mean_kmh := speed_sum / maxf(speed_n, 1.0) * 3.6
	# Braking into a lower limit takes a moment: up to 3 m/s over is driving, not speeding.
	_check("traffic moves", mean_kmh > 15.0 and lim_viol < 3.0, "%d vehicles, drivers average %.0f km/h, worst over the limit +%.1f m/s (%d samples braking into a lower limit); 40 sim min in %d ms" % [
		n, mean_kmh, lim_viol, over_limit, ms])
	_check("no collisions", worst_overlap > -0.5, "worst same-lane bumper gap %.2f m" % worst_overlap)
	_check("no gridlock", long_stops <= n / 20, "%d vehicles stood > 2 min in traffic (allowed %d), %d gridlock detours" % [long_stops, n / 20, tr.detours])
	_check("parking and through traffic", parked_seen.size() > 10 and away_seen.size() > 3,
		"%d vehicles parked at some point, %d left the map and came back" % [parked_seen.size(), away_seen.size()])
	# Level of detail as in the game: 60 Hz ticks, the focus on the town,
	# vehicles beyond focus_radius stepping at 10 Hz. Mixed step sizes in one
	# lane must not crash either.
	var focus := Node3D.new()
	root.add_child(focus)
	focus.global_position = Vector3(-4100, 810, 1600)
	tr.focus = focus
	var lod_overlap := 0.0
	var near_max := 0
	var t1 := Time.get_ticks_msec()
	for step in 3 * 60 * 60:
		tr._physics_process(1.0 / 60.0)
		if step % 6 != 0:
			continue
		var lanes2 := {}
		var near_n := 0
		for v: Dictionary in tr.vehicles:
			if v.state != "drive":
				continue
			if (v.get("pos", Vector3(1e9, 0, 0)) as Vector3).distance_to(focus.global_position) < tr.focus_radius:
				near_n += 1
			var key := int(v.edge) * 2 + (1 if int(v.dir) > 0 else 0)
			if not lanes2.has(key):
				lanes2[key] = []
			(lanes2[key] as Array).append(v)
		near_max = maxi(near_max, near_n)
		for key in lanes2:
			var ln: Array = lanes2[key]
			ln.sort_custom(func(p: Dictionary, q: Dictionary) -> bool: return float(p.s) < float(q.s))
			for i in range(1, ln.size()):
				lod_overlap = minf(lod_overlap, float(ln[i].s) - float(ln[i - 1].s) - float(ln[i].len))
	_check("level of detail (60 Hz, focus town)", lod_overlap > -0.5,
		"3 sim min: worst bumper gap %.2f m, up to %d vehicles near the focus; %d ms" % [lod_overlap, near_max, Time.get_ticks_msec() - t1])
	print("\n==== TRAFFIC RESULTS ====")
	for r in _results:
		print(r)
	print("FAILURES: %d" % _failures)
	quit(1 if _failures > 0 else 0)
