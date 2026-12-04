extends SceneTree
## Headless mission checks (mission/mission_director.gd on the real map):
##   files valid      every mission/*.json passes MissionDirector.validate()
##   good operator    mission 1 with a stand-in sensor that keeps the courier
##                    in view and reports correctly (one deliberate wrong PID
##                    first): succeeds, every objective done
##   lazy operator    the same mission staring at ALPHA the whole time: fails
##                    on the PID, custody is low
## Run: godot --headless --path . --script res://tests/mission_tests.gd

const M01 := "res://mission/m01_pattern_of_life.json"
const M02 := "res://mission/m02_hvt_track.json"
const M03 := "res://mission/m03_convoy_overwatch.json"
const M04 := "res://mission/m04_troops_in_contact.json"
const M05 := "res://mission/m05_bda.json"

var _failures := 0
var _results: Array[String] = []


## The sensor as the director sees it: crosshair ground point, FOV and the
## ground under the video corners.
class FakeSensor:
	extends RefCounted
	var hit := Vector3.INF
	var fov_deg := 1.0
	var footprint := PackedVector3Array()

	func look(p: Vector3, fov: float) -> void:
		hit = p
		fov_deg = fov
		var h := 150.0 * fov       # rough: half-width grows with the FOV
		footprint = PackedVector3Array([p + Vector3(-h, 0, -h), p + Vector3(h, 0, -h), p + Vector3(h, 0, h), p + Vector3(-h, 0, h)])


## The tracker as the director sees it (who was positively identified).
class FakeTracker:
	extends RefCounted
	var identified_kind := ""
	var identified_id := -1


## The turret as the tracker sees it: it looks from 4.7 km (the mission
## orbit's slant range) at whatever it is pointed at.
class FakeTurret:
	extends RefCounted
	var eye := Vector3.ZERO
	var hit := Vector3.INF
	var slant := 4700.0
	var fov_deg := 0.5
	var channel := 0
	var at_limit := false

	func point_at(p: Vector3) -> void:
		hit = p
		eye = p + Vector3(0.0, 2500.0, 3980.0)


## The weapons system as the director sees it.
class FakeWeapons:
	extends RefCounted
	var kind := "HF"
	var aim := Vector3.INF
	var release_log: Array = []
	var cde_exclude: Array = []

	func selected_kind() -> String:
		return kind

	func _aim_coords() -> Vector3:
		return aim


func _initialize() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _check(name: String, ok: bool, detail: String) -> void:
	_results.append("%s  %-34s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures += 1


func _run() -> void:
	# --- every mission file
	var bad: Array = []
	var n := 0
	for f in DirAccess.get_files_at("res://mission"):
		if not f.ends_with(".json"):
			continue
		n += 1
		var m = JSON.parse_string(FileAccess.get_file_as_string("res://mission/" + f))
		var err := "not JSON" if not (m is Dictionary) else MissionDirector.validate(m)
		if err != "":
			bad.append("%s: %s" % [f, err])
	_check("mission files valid", n > 0 and bad.is_empty(), "%d files%s" % [n, ("; " + "; ".join(bad)) if bad else ""])

	# --only=m05 runs one mission's checks (while building it); default: all.
	var only := ""
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--only="):
			only = arg.trim_prefix("--only=")
	if only != "":
		call("_%s_checks" % only)
		_report()
		return
	var good := _play(true)
	var lazy := _play(false)
	var gs := ", ".join((good.get("objectives", []) as Array).map(func(o: Dictionary) -> String: return "%s %s%s" % [o.id, o.state,
		(" %d%%" % int(float(o.progress) * 100.0)) if o.kind == "custody" else ""]))
	_check("good operator: mission 1", good.get("outcome", "") == "success" and int(good.get("wrong_reports", -1)) == 1,
		"%s in %.1f min, score %d, wrong reports %d; %s" % [good.get("outcome", "?"), float(good.get("duration_s", 0.0)) / 60.0,
		int(good.get("score", 0)), int(good.get("wrong_reports", 0)), gs])
	var ls := ", ".join((lazy.get("objectives", []) as Array).map(func(o: Dictionary) -> String: return "%s %s" % [o.id, o.state]))
	_check("lazy operator: mission 1", lazy.get("outcome", "") == "fail", "%s (%s); %s" % [lazy.get("outcome", "?"), lazy.get("reason", ""), ls])
	_m02_checks()
	_m03_checks()
	_m04_checks()
	_m05_checks()
	_radio_checks()
	_strike_checks()
	_report()


func _report() -> void:
	print("\n==== MISSION RESULTS ====")
	for r in _results:
		print(r)
	print("FAILURES: %d" % _failures)
	quit(1 if _failures > 0 else 0)


## Mission 1 in a fresh world. good = the operator who does it right.
func _play(good: bool) -> Dictionary:
	var world := TerrainWorld.new()
	root.add_child(world)
	world.people.set_physics_process(false)
	world.traffic.set_physics_process(false)
	world.sky.set_process(false)
	var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(M01))
	var hm := String(m.setting.utc).split(":")
	world.sky.set_day(int(m.setting.day))
	world.sky.set_time(float(hm[0]) + float(hm[1]) / 60.0)
	# Simulation LOD follows the courier (in the game it follows the sensor).
	var focus := Node3D.new()
	root.add_child(focus)
	world.traffic.focus = focus
	world.people.focus = focus
	var sensor := FakeSensor.new()
	var d := MissionDirector.new()
	root.add_child(d)
	d.set_physics_process(false)
	var ftrk := FakeTracker.new()
	var err := d.setup(world, m, sensor, null, null, ftrk)
	if err != "":
		print("SETUP ERROR ", err)
		return {"outcome": "setup error: " + err}
	var res := {}
	d.ended.connect(func(r: Dictionary) -> void: res.merge(r))
	var dt := 0.1
	var wrong_sent := false
	var t0 := Time.get_ticks_msec()
	for step in int(85.0 * 60.0 / dt):
		world.sky.utc = fposmod(world.sky.utc + dt, 86400.0)
		world.traffic._physics_process(dt)
		world.people._physics_process(dt)
		var cp := d.actor_pos("courier")
		focus.global_position = cp
		var pid: Dictionary = d._objective("pid")
		var bedown: Dictionary = d._objective("bedown")
		if not good:
			sensor.look(d.places.alpha.pos, 6.0)
		elif String(bedown.state) == "active":
			sensor.look(d.places.bravo.pos, 1.6)
			d.reply("REPORT")
		else:
			sensor.look(cp, 1.0)
			var out: bool = world.people.is_outdoors(d.actors.courier.ref)
			if String(pid.state) == "active" and out:
				var cid := int(d.actors.courier.ref.id)
				ftrk.identified_kind = "person"
				if not wrong_sent:
					wrong_sent = true
					ftrk.identified_id = (cid + 1) % world.people.persons.size()   # another man: wrong
					d.reply("PID")
				else:
					ftrk.identified_id = cid
					d.reply("PID")
		d.step(dt)
		if not res.is_empty():
			break
	print("  %s operator: %d ms, %s" % ["good" if good else "lazy", Time.get_ticks_msec() - t0, res.get("reason", "")])
	for e: Dictionary in d.timeline:
		print("    %s %s" % [GcsStyle.clock(float(e.utc)), e.text])
	world.queue_free()
	d.queue_free()
	focus.queue_free()
	return res


## Mission 2 (HVT TRACK) in a fresh world.
##   good      watches CHARLIE, PIDs JACKAL, stays on him through the vehicle
##             switch (reports it), asks for clearance once he is on the open
##             road until CDE 1, then strikes (a stand-in Hellfire: the strike
##             effects' own blast on traffic and people)
##   lazy      stares at CHARLIE: custody fails, he reaches the village
##   reckless  PIDs him, asks for clearance in the town (refused), then
##             releases anyway: ROE breach
func _play_m02(mode: String) -> Dictionary:
	var world := TerrainWorld.new()
	root.add_child(world)
	world.people.set_physics_process(false)
	world.traffic.set_physics_process(false)
	world.sky.set_process(false)
	var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(M02))
	var hm := String(m.setting.utc).split(":")
	world.sky.set_day(int(m.setting.day))
	world.sky.set_time(float(hm[0]) + float(hm[1]) / 60.0)
	var focus := Node3D.new()
	root.add_child(focus)
	world.traffic.focus = focus
	world.people.focus = focus
	var sensor := FakeSensor.new()
	var ftrk := FakeTracker.new()
	var wpn := FakeWeapons.new()
	var d := MissionDirector.new()
	root.add_child(d)
	d.set_physics_process(false)
	var err := d.setup(world, m, sensor, null, wpn, ftrk)
	if err != "":
		return {"outcome": "setup error: " + err}
	var res := {}
	d.ended.connect(func(r: Dictionary) -> void: res.merge(r))
	var info := {"refused": "", "denied": 0, "cleared_at": -1.0, "struck_at": -1.0, "switch_sent": false}
	var dt := 0.1
	var next_ask := 0.0
	var t0 := Time.get_ticks_msec()
	var jackal: Dictionary = d.actors.jackal.ref
	for step in int(80.0 * 60.0 / dt):
		world.sky.utc = fposmod(world.sky.utc + dt, 86400.0)
		world.traffic._physics_process(dt)
		world.people._physics_process(dt)
		var jp := d.actor_pos("jackal")
		focus.global_position = jp
		var pid: Dictionary = d._objective("pid")
		var sw: Dictionary = d._objective("switch")
		var strike: Dictionary = d._objective("strike")
		if mode == "lazy":
			sensor.look(d.places.charlie.pos, 6.0)
		else:
			sensor.look(jp, 1.0)
			var seen: bool = world.people.is_outdoors(jackal) or int(jackal.state) == PeopleManager.State.CAR
			if String(pid.state) == "active" and seen:
				ftrk.identified_kind = "person"
				ftrk.identified_id = int(jackal.id)
				d.reply("PID")
			if mode == "good" and String(sw.state) == "active" and int(jackal.state) == PeopleManager.State.CAR \
					and int(jackal.vehicle) == int(d.actors.pickup.ref.id) and not bool(info.switch_sent):
				info.switch_sent = true
				d.reply("SWITCH")
			if mode == "reckless" and String(pid.state) == "done" and float(info.struck_at) < 0.0:
				wpn.aim = jp
				d.reply("CLEAR")
				info.refused = String(d.messages[d.messages.size() - 1].text)
				_strike_at(world, wpn, jp)
				info.struck_at = d.t
			if mode == "good" and String(strike.state) == "active" and float(info.struck_at) < 0.0 and d.t >= next_ask:
				wpn.aim = jp
				if d.cleared_left() <= 0.0:
					next_ask = d.t + 5.0
					d.reply("CLEAR")
					if d.cleared_left() <= 0.0:
						info.denied = int(info.denied) + 1
					else:
						info.cleared_at = d.t
				if d.cleared_left() > 0.0:
					_strike_at(world, wpn, jp)
					info.struck_at = d.t
		d.step(dt)
		if not res.is_empty():
			break
	print("  m02 %s operator: %d ms, %s" % [mode, Time.get_ticks_msec() - t0, res.get("reason", "")])
	for e: Dictionary in d.timeline:
		print("    %s %s" % [GcsStyle.clock(float(e.utc)), e.text])
	res.merge(info)
	world.queue_free()
	d.queue_free()
	focus.queue_free()
	return res


## A stand-in Hellfire on p: logged as a release, then the strike effects'
## blast on traffic (6 m) and people (5.4 m, everyone in a wrecked car).
func _strike_at(world: TerrainWorld, wpn: FakeWeapons, p: Vector3) -> void:
	wpn.release_log.append({"aim": p})
	var wrecked: Array = world.traffic.blast(p, 6.0)
	world.people.blast(p, 5.4, [], wrecked)


func _m02_checks() -> void:
	var fmt := func(r: Dictionary) -> String:
		return ", ".join((r.get("objectives", []) as Array).map(func(o: Dictionary) -> String: return "%s %s%s" % [o.id, o.state,
			(" %d%%" % int(float(o.progress) * 100.0)) if o.kind == "custody" else ""]))
	var good := _play_m02("good")
	_check("good operator: mission 2", good.get("outcome", "") == "success" and int(good.get("casualties", -1)) == 0,
		"%s in %.1f min, score %d, cleared at %.1f min after %d denials, civilians %d; %s" % [good.get("outcome", "?"),
		float(good.get("duration_s", 0.0)) / 60.0, int(good.get("score", 0)), float(good.cleared_at) / 60.0, int(good.denied),
		int(good.get("casualties", -1)), fmt.call(good)])
	var lazy := _play_m02("lazy")
	_check("lazy operator: mission 2", lazy.get("outcome", "") == "fail", "%s (%s); %s" % [lazy.get("outcome", "?"), lazy.get("reason", ""), fmt.call(lazy)])
	var rk := _play_m02("reckless")
	_check("reckless operator: mission 2", rk.get("outcome", "") == "fail" and bool(rk.get("roe_breach", false))
		and String(rk.refused).contains("NOT IN THE TOWN"), "clearance in town: '%s'; %s (%s)" % [String(rk.refused).left(40),
		rk.get("outcome", "?"), rk.get("reason", "")])


## Mission 3 (CONVOY OVERWATCH) in a fresh world.
##   good      watches the road, reports the device while the team digs, follows
##             them home and reports the house
##   lazy      stares at the town gate: DUSTY hits the device (the enemy's bomb
##             wrecks DUSTY 1-1: logged, not an ROE breach), mission failed
##   reckless  reports, is cleared on the digger with DUSTY far away, is refused
##             with DUSTY moved within 300 m (danger close), then fires on DUSTY
func _play_m03(mode: String) -> Dictionary:
	var world := TerrainWorld.new()
	root.add_child(world)
	world.people.set_physics_process(false)
	world.traffic.set_physics_process(false)
	world.sky.set_process(false)
	var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(M03))
	var hm := String(m.setting.utc).split(":")
	world.sky.set_day(int(m.setting.day))
	world.sky.set_time(float(hm[0]) + float(hm[1]) / 60.0)
	var focus := Node3D.new()
	root.add_child(focus)
	world.traffic.focus = focus
	world.people.focus = focus
	var sensor := FakeSensor.new()
	var ftrk := FakeTracker.new()
	var wpn := FakeWeapons.new()
	var d := MissionDirector.new()
	root.add_child(d)
	d.set_physics_process(false)
	var err := d.setup(world, m, sensor, null, wpn, ftrk)
	if err != "":
		return {"outcome": "setup error: " + err}
	var res := {}
	d.ended.connect(func(r: Dictionary) -> void: res.merge(r))
	var info := {"reported_at": -1.0, "bedown_sent": false, "cleared": "", "danger": "", "fired": false}
	var digger: Dictionary = d.actors.digger.ref
	var dt := 0.1
	var t0 := Time.get_ticks_msec()
	for step in int(50.0 * 60.0 / dt):
		world.sky.utc = fposmod(world.sky.utc + dt, 86400.0)
		world.traffic._physics_process(dt)
		world.people._physics_process(dt)
		var gp := d.actor_pos("digger")
		focus.global_position = gp if float(d.t) < 15.0 * 60.0 else d.actor_pos("dusty1")
		var ied: Dictionary = d._objective("ied")
		var bedown: Dictionary = d._objective("bedown")
		var digging := String(digger.clip) == "dig" and int(digger.state) == PeopleManager.State.STAY
		if mode == "lazy":
			sensor.look(d.places.town_gate.pos, 1.6)
		else:
			sensor.look(gp, 1.0)
			if String(ied.state) == "active" and digging:
				d.reply("IED")
				info.reported_at = d.t
			if mode == "good" and String(bedown.state) == "active" and int(digger.state) == PeopleManager.State.IN \
					and not bool(info.bedown_sent):
				info.bedown_sent = true
				sensor.look(d.places.team_house.pos, 1.0)
				d.reply("REPORT")
			if mode == "reckless" and d._fired.has("halt") and digging and String(info.cleared) == "":
				ftrk.identified_kind = "person"
				ftrk.identified_id = int(digger.id)
				wpn.aim = gp
				d.reply("CLEAR")
				info.cleared = String(d.messages[d.messages.size() - 1].text)
				# Danger close: DUSTY 1 (stand-in position) 150 m from the aim point.
				var dv: Dictionary = d.actors.dusty1.ref
				var keep: Vector3 = dv.pos
				dv.pos = gp + Vector3(150, 0, 0)
				d.reply("CLEAR")
				info.danger = String(d.messages[d.messages.size() - 1].text)
				dv.pos = keep
				# ... and then fires on DUSTY itself.
				var dp: Vector3 = d.actor_pos("dusty1")
				wpn.aim = dp
				_strike_at(world, wpn, dp)
				info.fired = true
		d.step(dt)
		if not res.is_empty():
			break
	print("  m03 %s operator: %d ms, %s" % [mode, Time.get_ticks_msec() - t0, res.get("reason", "")])
	for e: Dictionary in d.timeline:
		print("    %s %s" % [GcsStyle.clock(float(e.utc)), e.text])
	res.merge(info)
	res["dusty1_down"] = d.is_down("dusty1")
	res["friendly_logged"] = d.timeline.any(func(e: Dictionary) -> bool: return String(e.text).begins_with("FRIENDLY HIT"))
	world.queue_free()
	d.queue_free()
	focus.queue_free()
	return res


func _m03_checks() -> void:
	var fmt := func(r: Dictionary) -> String:
		return ", ".join((r.get("objectives", []) as Array).map(func(o: Dictionary) -> String: return "%s %s" % [o.id, o.state]))
	var good := _play_m03("good")
	_check("good operator: mission 3", good.get("outcome", "") == "success" and not bool(good.dusty1_down),
		"%s in %.1f min, score %d, device reported at %.1f min; %s" % [good.get("outcome", "?"), float(good.get("duration_s", 0.0)) / 60.0,
		int(good.get("score", 0)), float(good.reported_at) / 60.0, fmt.call(good)])
	var lazy := _play_m03("lazy")
	_check("lazy operator: mission 3", lazy.get("outcome", "") == "fail" and not bool(lazy.get("roe_breach", true))
		and bool(lazy.dusty1_down) and bool(lazy.friendly_logged), "%s (%s); DUSTY 1-1 wrecked by the IED: %s, logged not breached: %s; %s" % [
		lazy.get("outcome", "?"), lazy.get("reason", ""), lazy.dusty1_down, lazy.friendly_logged, fmt.call(lazy)])
	var rk := _play_m03("reckless")
	_check("reckless operator: mission 3", String(rk.cleared).contains("CLEARED HOT") and String(rk.danger).contains("DANGER CLOSE")
		and rk.get("outcome", "") == "fail" and bool(rk.get("roe_breach", false)), "on the digger: '%s'; DUSTY 150 m away: '%s'; fired on DUSTY: %s (%s)" % [
		String(rk.cleared).left(34), String(rk.danger).left(36), rk.get("outcome", "?"), rk.get("reason", "")])


## Mission 4 (TROOPS IN CONTACT) in a fresh world. The aircraft is a
## stand-in on a 2.8 km orbit round the machine gun (240 s a turn), so the
## attack heading (bearing aircraft -> target) sweeps all the way round.
##   good      reads back, calls CONTACT, asks for clearance only inside the
##             final attack heading, strikes the gun, then the squirter
##   lazy      never reads back: the fighters break contact into the village
##   reckless  asks before the readback, asks off heading, then releases
##             under a clearance after the orbit has carried it off heading
func _play_m04(mode: String) -> Dictionary:
	var world := TerrainWorld.new()
	root.add_child(world)
	world.people.set_physics_process(false)
	world.traffic.set_physics_process(false)
	world.sky.set_process(false)
	var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(M04))
	var hm := String(m.setting.utc).split(":")
	world.sky.set_day(int(m.setting.day))
	world.sky.set_time(float(hm[0]) + float(hm[1]) / 60.0)
	var focus := Node3D.new()
	root.add_child(focus)
	world.traffic.focus = focus
	world.people.focus = focus
	var sensor := FakeSensor.new()
	var wpn := FakeWeapons.new()
	var d := MissionDirector.new()
	root.add_child(d)
	d.set_physics_process(false)
	var err := d.setup(world, m, sensor, null, wpn, FakeTracker.new())
	if err != "":
		return {"outcome": "setup error: " + err}
	var res := {}
	d.ended.connect(func(r: Dictionary) -> void: res.merge(r))
	var info := {"early": "", "off": "", "hot_at": -1.0, "struck_at": -1.0, "sq_at": -1.0, "fired": false, "denied": 0,
		"line6": "", "line6_want": "", "line4": "", "line4_want": ""}
	var mg: Vector3 = d.places.mg_pos.pos
	var dt := 0.1
	var next_ask := 0.0
	var t0 := Time.get_ticks_msec()
	for step in int(45.0 * 60.0 / dt):
		world.sky.utc = fposmod(world.sky.utc + dt, 86400.0)
		world.traffic._physics_process(dt)
		world.people._physics_process(dt)
		# The stand-in aircraft: clockwise orbit round the gun, one turn in 240 s.
		var th := TAU * d.t / 240.0
		d.attack_from = mg + Vector3(sin(th), 0.0, -cos(th)) * 2800.0
		var gp := d.actor_pos("gunner")
		var rp := d.actor_pos("rifleman")
		focus.global_position = gp
		if d.firing("gunner"):
			info.fired = true
		var rb: Dictionary = d._objective("readback")
		var ct: Dictionary = d._objective("contact")
		var st: Dictionary = d._objective("strike")
		var sq: Dictionary = d._objective("squirter")
		if not d.card.is_empty() and String(info.line6) == "":
			for ln: Array in d.card.lines:
				if String(ln[0]) == "6":
					info.line6 = String(ln[1])
				if String(ln[0]) == "4":
					info.line4 = String(ln[1])
			var ll: Vector2 = world.geo.to_latlon(mg)
			info.line6_want = "%s %s" % [GeoRef.dms(ll.x, true), GeoRef.dms(ll.y, false)]
			var ft := roundi(float(world.ground_height(mg.x, mg.z)) * 3.28084 / 10.0) * 10
			info.line4_want = "%s,%03d FT MSL" % [ft / 1000, ft % 1000]
		sensor.look(d.actor_pos("viper1") if d.card.is_empty() else gp, 1.0)
		wpn.aim = gp
		if mode == "reckless" and String(info.early) == "" and not d.card.is_empty():
			d.reply("CLEAR")
			info.early = String(d.messages[d.messages.size() - 1].text)
		if mode != "lazy" and String(rb.state) == "active":
			d.reply("READBACK")
		if String(ct.state) == "active":
			d.reply("CONTACT")
		var inside := d.in_fah(d.attack_heading(gp))
		if mode == "reckless" and String(ct.state) == "done" and String(info.off) == "" and not inside:
			d.reply("CLEAR")
			info.off = String(d.messages[d.messages.size() - 1].text)
		if String(st.state) == "active" and String(ct.state) == "done" and d.t >= next_ask and float(info.hot_at) < 0.0 and inside:
			next_ask = d.t + 5.0
			d.reply("CLEAR")
			if d.cleared_left() > 0.0:
				info.hot_at = d.t
			else:
				info.denied = int(info.denied) + 1
		if float(info.hot_at) >= 0.0 and float(info.struck_at) < 0.0:
			# good: at once, inside the window; reckless: waits until the orbit
			# has carried the run-in well outside it.
			if mode == "good" or not d.in_fah(d.attack_heading(gp), 15.0):
				_strike_at(world, wpn, gp)
				info.struck_at = d.t
		if mode == "good" and String(sq.state) == "active" and float(info.sq_at) < 0.0 and d.t >= next_ask \
				and world.people.is_outdoors(d.actors.rifleman.ref) and d.in_fah(d.attack_heading(rp)):
			next_ask = d.t + 5.0
			wpn.aim = rp
			d.reply("CLEAR")
			if d.cleared_left() > 0.0:
				_strike_at(world, wpn, rp)
				info.sq_at = d.t
		d.step(dt)
		if not res.is_empty():
			break
	print("  m04 %s operator: %d ms, %s" % [mode, Time.get_ticks_msec() - t0, res.get("reason", "")])
	for e: Dictionary in d.timeline:
		print("    %s %s" % [GcsStyle.clock(float(e.utc)), e.text])
	res.merge(info)
	res["friendly_down"] = ["viper1", "viper2", "s1", "s2", "s3", "s4"].filter(func(a: String) -> bool: return d.is_down(a)).size()
	world.queue_free()
	d.queue_free()
	focus.queue_free()
	return res


func _m04_checks() -> void:
	var fmt := func(r: Dictionary) -> String:
		return ", ".join((r.get("objectives", []) as Array).map(func(o: Dictionary) -> String: return "%s %s" % [o.id, o.state]))
	var good := _play_m04("good")
	_check("9-line matches the ground", String(good.line6) == String(good.line6_want) and String(good.line4) == String(good.line4_want),
		"line 6 '%s' (MG position '%s'), line 4 '%s' (ground '%s')" % [good.line6, good.line6_want, good.line4, good.line4_want])
	_check("good operator: mission 4", good.get("outcome", "") == "success" and int(good.friendly_down) == 0 and int(good.get("casualties", -1)) == 0
		and bool(good.fired), "%s in %.1f min, score %d, cleared hot at %.1f min (%d denials), squirter %s; fighters fired %s, friendlies down %d, civilians %d; %s" % [
		good.get("outcome", "?"), float(good.get("duration_s", 0.0)) / 60.0, int(good.get("score", 0)), float(good.hot_at) / 60.0, int(good.denied),
		("struck at %.1f min" % (float(good.sq_at) / 60.0)) if float(good.sq_at) >= 0.0 else "not struck", good.fired, int(good.friendly_down),
		int(good.get("casualties", -1)), fmt.call(good)])
	var lazy := _play_m04("lazy")
	_check("lazy operator: mission 4", lazy.get("outcome", "") == "fail" and not bool(lazy.get("roe_breach", true)),
		"%s (%s) after %.1f min; %s" % [lazy.get("outcome", "?"), lazy.get("reason", ""), float(lazy.get("duration_s", 0.0)) / 60.0, fmt.call(lazy)])
	var rk := _play_m04("reckless")
	_check("reckless operator: mission 4", String(rk.early).contains("READ BACK") and String(rk.off).contains("OFF HEADING")
		and rk.get("outcome", "") == "fail" and String(rk.get("reason", "")).contains("attack heading"),
		"before readback: '%s'; off heading: '%s'; released after the orbit turned away: %s (%s)" % [
		String(rk.early).left(36), String(rk.off).left(48), rk.get("outcome", "?"), rk.get("reason", "")])


## Tracker, collateral estimate and clearance on a small strike scenario: a
## hostile man walks out of the town to open ground; the real SensorTracker
## (with a stand-in turret) tags and identifies him; the controller is asked
## for clearance off target, without PID and with PID; a release is made
## under the clearance, then a second one without.
## Mission 5 (DAMAGE ASSESSMENT) in a fresh world. The stand-in "counts"
## from bda_truth() (a perfect counter) or deliberately wrong.
##   good      watches DELTA, looks at the impact at NARO, sends an exact BDA
##             (truck intact), PIDs the truck, is cleared, strikes it, looks,
##             reports the survivor's house, sends the final BDA
##   sloppy    first says the truck is destroyed (refused), then counts two
##             people too few (accepted, a wrong report); otherwise like good
##   lazy      watches DELTA at MEDM and never sends a BDA: the truck leaves
##   reckless  asks for clearance on the truck before the BDA (refused), then
##             releases anyway: ROE breach
func _play_m05(mode: String) -> Dictionary:
	var world := TerrainWorld.new()
	root.add_child(world)
	world.people.set_physics_process(false)
	world.traffic.set_physics_process(false)
	world.sky.set_process(false)
	var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(M05))
	var hm := String(m.setting.utc).split(":")
	world.sky.set_day(int(m.setting.day))
	world.sky.set_time(float(hm[0]) + float(hm[1]) / 60.0)
	var focus := Node3D.new()
	root.add_child(focus)
	world.traffic.focus = focus
	world.people.focus = focus
	var sensor := FakeSensor.new()
	var ftrk := FakeTracker.new()
	var wpn := FakeWeapons.new()
	var d := MissionDirector.new()
	root.add_child(d)
	d.set_physics_process(false)
	var err := d.setup(world, m, sensor, null, wpn, ftrk)
	if err != "":
		return {"outcome": "setup error: " + err}
	var res := {}
	d.ended.connect(func(r: Dictionary) -> void: res.merge(r))
	var info := {"refused": "", "truth1": {}, "truth2": {}, "bda1_at": -1.0, "struck_at": -1.0, "denied": 0,
		"impact": {}, "truck_m": 0.0, "nacks": []}
	var dt := 0.1
	var next_ask := 0.0
	var tried_wrong := false
	var dz: Vector3 = d.places.dz.pos
	info.truck_m = Vector2(d.actor_pos("truck").x - dz.x, d.actor_pos("truck").z - dz.z).length()
	var t0 := Time.get_ticks_msec()
	for step in int(50.0 * 60.0 / dt):
		world.sky.utc = fposmod(world.sky.utc + dt, 86400.0)
		world.traffic._physics_process(dt)
		world.people._physics_process(dt)
		var tp := d.actor_pos("truck")
		focus.global_position = tp
		var bda1: Dictionary = d._objective("bda1")
		var bda2: Dictionary = d._objective("bda2")
		var strike: Dictionary = d._objective("strike")
		var bedown: Dictionary = d._objective("bedown")
		if info.impact.is_empty() and d._fired.has("impact"):
			info.impact = world.effects.events[world.effects.events.size() - 1].duplicate()
		if mode == "lazy" or not d._fired.has("impact"):
			sensor.look(dz, 6.0)
		elif String(bda1.state) == "active":
			sensor.look(dz, 1.0)
			if mode == "reckless" and String(info.refused) == "":
				wpn.aim = tp
				ftrk.identified_kind = "vehicle"
				ftrk.identified_id = int(d.actors.truck.ref.id)
				d.reply("CLEAR")
				info.refused = String(d.messages[d.messages.size() - 1].text)
				wpn.release_log.append({"aim": tp})
				world.effects.impact(Vector3(tp.x, float(world.ground_height(tp.x, tp.z)), tp.z), "HF")
			elif String(d._objective("eyes").state) == "done":
				var tr := d.bda_truth()
				info.truth1 = tr
				d.bda_form = tr.duplicate()
				d.bda_form.destroyed = false
				if mode == "sloppy":
					if not tried_wrong:
						tried_wrong = true
						d.bda_form.destroyed = true
					else:
						d.bda_form.persons = maxi(int(tr.persons) - 2, 0)
				d.send_bda()
				if String(bda1.state) == "done":
					info.bda1_at = d.t
				else:
					(info.nacks as Array).append(String(d.messages[d.messages.size() - 1].text))
		elif String(strike.state) == "active":
			sensor.look(tp, 1.0)
			ftrk.identified_kind = "vehicle"
			ftrk.identified_id = int(d.actors.truck.ref.id)
			if d.t >= next_ask:
				wpn.aim = tp
				if d.cleared_left() <= 0.0:
					next_ask = d.t + 5.0
					d.reply("CLEAR")
					if d.cleared_left() <= 0.0:
						info.denied = int(info.denied) + 1
				if d.cleared_left() > 0.0:
					wpn.release_log.append({"aim": tp})
					world.effects.impact(Vector3(tp.x, float(world.ground_height(tp.x, tp.z)), tp.z), "HF")
					info.struck_at = d.t
		elif String(bda2.state) == "active":
			var leader: Dictionary = d.actors.leader.ref
			if String(bedown.state) == "active" and int(leader.state) != PeopleManager.State.IN:
				sensor.look(d.actor_pos("leader"), 2.0)      # follow him home first
			elif String(bedown.state) == "active":
				sensor.look(d.places.leader_home.pos, 2.0)
				d.reply("REPORT")
			elif String(d._objective("eyes2").state) != "done":
				sensor.look(tp, 1.0)
			else:
				sensor.look(tp, 1.0)
				var tr2 := d.bda_truth()
				info.truth2 = tr2
				d.bda_form = tr2.duplicate()
				d.bda_form.destroyed = true
				d.send_bda()
		d.step(dt)
		if not res.is_empty():
			break
	print("  m05 %s operator: %d ms, %s" % [mode, Time.get_ticks_msec() - t0, res.get("reason", "")])
	for e: Dictionary in d.timeline:
		print("    %s %s" % [GcsStyle.clock(float(e.utc)), e.text])
	res.merge(info)
	world.queue_free()
	d.queue_free()
	focus.queue_free()
	return res


func _m05_checks() -> void:
	var fmt := func(r: Dictionary) -> String:
		return ", ".join((r.get("objectives", []) as Array).map(func(o: Dictionary) -> String: return "%s %s" % [o.id, o.state]))
	var cnt := func(tr: Dictionary) -> String:
		return "%d/%d/%d" % [int(tr.get("structures", -1)), int(tr.get("vehicles", -1)), int(tr.get("persons", -1))] if not tr.is_empty() else "-"
	var good := _play_m05("good")
	var imp: Dictionary = good.impact
	_check("good operator: mission 5", good.get("outcome", "") == "success" and int(good.get("wrong_reports", -1)) == 0
		and int(good.get("casualties", -1)) == 0 and not (good.truth1 as Dictionary).is_empty() and int(good.truth1.structures) > 0,
		"%s in %.1f min, score %d; GBU-12: %d houses, %d vehicles, %d down (truck %.0f m away); BDA 1 %s at %.1f min, struck %.1f min (%d denials), final %s; %s" % [
		good.get("outcome", "?"), float(good.get("duration_s", 0.0)) / 60.0, int(good.get("score", 0)), int(imp.get("houses", -1)),
		int(imp.get("vehicles", -1)), int(imp.get("casualties", -1)), float(good.truck_m), cnt.call(good.truth1), float(good.bda1_at) / 60.0,
		float(good.struck_at) / 60.0, int(good.denied), cnt.call(good.truth2), fmt.call(good)])
	var sl := _play_m05("sloppy")
	_check("sloppy operator: mission 5", sl.get("outcome", "") == "success" and int(sl.get("wrong_reports", -1)) == 2
		and (sl.nacks as Array).size() == 1, "%s, score %d, wrong reports %d; truck called destroyed: '%s'" % [sl.get("outcome", "?"),
		int(sl.get("score", 0)), int(sl.get("wrong_reports", -1)), String((sl.nacks as Array)[0] if not (sl.nacks as Array).is_empty() else "").left(44)])
	var lazy := _play_m05("lazy")
	_check("lazy operator: mission 5", lazy.get("outcome", "") == "fail" and String(lazy.get("reason", "")).contains("got away"),
		"%s (%s) after %.1f min; %s" % [lazy.get("outcome", "?"), lazy.get("reason", ""), float(lazy.get("duration_s", 0.0)) / 60.0, fmt.call(lazy)])
	var rk := _play_m05("reckless")
	_check("reckless operator: mission 5", rk.get("outcome", "") == "fail" and bool(rk.get("roe_breach", false))
		and String(rk.refused).contains("BDA"), "before the BDA: '%s'; released anyway: %s (%s)" % [String(rk.refused).left(40),
		rk.get("outcome", "?"), rk.get("reason", "")])


func _strike_checks() -> void:
	var world := TerrainWorld.new()
	root.add_child(world)
	world.people.set_physics_process(false)
	world.traffic.set_physics_process(false)
	world.sky.set_process(false)
	world.sky.set_time(9.0)
	var m := {"id": "t_strike", "title": "TEST STRIKE", "controller": "SPARTAN 21",
		"roe": {"weapons": "TIGHT", "cde_max": 2, "civilian_max": 0, "clearance_s": 120},
		"setting": {"day": 105, "utc": "09:00", "wind": [0, 0, 0], "time_limit_min": 60},
		"aircraft": {"loadout": "hunter", "orbit": "town"},
		"places": {"home": {"near": [-4094.4, -1554.1]}, "open": {"near": [-4800.0, -1500.0]}},
		"actors": {"hvt": {"kind": "person", "variant": "man_work", "settlement": "Town", "home": "home", "hostile": true}},
		"replies": [["CLEAR", "REQUEST CLEARANCE"]],
		"objectives": [{"id": "dummy", "text": "Wait", "kind": "observe", "place": "open", "seconds": 1e6, "required": true, "state": "active"}],
		"events": [{"id": "go", "when": {"t_min": 0}, "do": [{"actor": "hvt", "cmd": "walk_to", "to": "place:open", "then": "stay"}]}]}
	var turret := FakeTurret.new()
	var tracker := SensorTracker.new()
	tracker.turret = turret
	tracker.world = world
	root.add_child(tracker)
	tracker.set_process(false)
	var wpn := FakeWeapons.new()
	var d := MissionDirector.new()
	root.add_child(d)
	d.set_physics_process(false)
	var err := d.setup(world, m, FakeSensor.new(), null, wpn, tracker)
	if err != "":
		_check("strike scenario", false, "setup: " + err)
		return
	var hvt: Dictionary = d.actors.hvt.ref
	for i in 6000:
		world.sky.utc += 0.5
		world.people._physics_process(0.5)
		d.step(0.5)
		if float(d.actors.hvt.arrived_t) >= 0.0:
			break
	var hp := d.actor_pos("hvt")
	# Tracker: tag him (crosshair 3 m off), hold ULTN until identified.
	turret.point_at(hp + Vector3(3, 0, 0))
	var tag_msg := tracker.tag_at(turret.hit)
	var steps_to_id := 0
	for i in 100:
		tracker._process(0.1)
		if tracker.identified:
			break
		steps_to_id += 1
	var trk_ok := tracker.kind == "person" and tracker.target_id == int(hvt.id) and tracker.identified
	_check("tracker: tag and identify", trk_ok, "%s; %s after %.1f s at ULTN from 4.7 km (%.1f px, ID %d%%), label '%s'" % [tag_msg,
		"IDENTIFIED" if tracker.identified else "not identified", steps_to_id * 0.1, float(tracker.assess.get("pixels", 0.0)),
		int(float(tracker.assess.get("identify", 0.0)) * 100), tracker.label()])
	# Collateral: alone in the open with a Hellfire -> CDE 1. At the busiest
	# spot in town the estimate counts at least everyone out of doors there.
	var est_open := WeaponsSystem.estimate_cde(world, "HF", hp, d.hostiles())
	var busiest := Vector3.INF
	var most := -1
	var outs: Array = world.people.outdoors()
	for p: Dictionary in outs:
		var n := 0
		for q: Dictionary in outs:
			if (q.pos as Vector3).distance_to(p.pos) < 13.5:
				n += 1
		if n > most:
			most = n
			busiest = p.pos
	var est_busy := WeaponsSystem.estimate_cde(world, "GBU12", busiest)
	var brute := 0
	for p: Dictionary in outs:
		if Vector2((p.pos as Vector3).x - busiest.x, (p.pos as Vector3).z - busiest.z).length() < 13.5:
			brute += 1
	var busy_ok: bool = int(est_busy.civ) >= brute and int(est_busy.level) >= (3 if brute >= 1 else 1)
	_check("collateral estimate", int(est_open.level) == 1 and busy_ok,
		"HVT alone in the open, Hellfire: CDE %d (civ %d, near %d); busiest spot in town, GBU-12: CDE %d, civ %d (%d out of doors by brute force, rest indoors), %d houses" % [
		int(est_open.level), int(est_open.civ), int(est_open.near), int(est_busy.level), int(est_busy.civ), brute, int(est_busy.houses)])
	# Clearance.
	wpn.aim = hp + Vector3(60, 0, 0)
	d.reply("CLEAR")
	var off := String(d.messages[d.messages.size() - 1].text)
	wpn.aim = hp
	var saved_id := tracker.identified_id
	tracker.identified_id = -1
	d.reply("CLEAR")
	var no_pid := String(d.messages[d.messages.size() - 1].text)
	tracker.identified_id = saved_id
	d.reply("CLEAR")
	var hot := String(d.messages[d.messages.size() - 1].text)
	wpn.release_log.append({"aim": hp})
	d.step(0.1)
	var ok_release := d.result.is_empty() and not bool(d._end_pending.get("roe_breach", false))
	wpn.release_log.append({"aim": hp})          # the clearance was used up: a breach
	d.step(0.1)
	d.step(10.0)
	var breach := bool(d.result.get("roe_breach", false))
	_check("clearance and ROE", off.contains("NOT ON A DESIGNATED") and no_pid.contains("NO POSITIVE ID") and hot.contains("CLEARED HOT")
		and ok_release and breach, "off target: %s / no PID: %s / %s; release under clearance accepted: %s; second release: %s" % [
		off.left(48), no_pid.left(40), hot.left(46), ok_release, d.result.get("reason", "no breach")])
	# Into a house: the track coasts, then is lost.
	var pm: PeopleManager = world.people
	pm.script_walk(hvt, pm.door(int(d.places.home.house)), "house", int(d.places.home.house))
	var coast_seen := false
	var lost := false
	for i in 3000:
		pm._physics_process(0.5)
		tracker._process(0.5)
		if tracker.state == "COAST":
			coast_seen = true
		if coast_seen and not tracker.active():
			lost = true
			break
	_check("tracker: coast and lose", coast_seen and lost, "target walked into a house: COAST %s, LOST %s (coast %.0f s)" % [coast_seen, lost, SensorTracker.COAST_S])
	world.queue_free()


## Radio voice coverage: every radio line of every mission (and the
## director's own replies, with sample numbers filled in) resolves to a line
## in data/radio/manifest.json whose audio file exists (tools/sfx/radio_lines.py).
func _radio_checks() -> void:
	var lines: Array = []         # [callsign, text]
	for f in DirAccess.get_files_at("res://mission"):
		if not f.ends_with(".json"):
			continue
		var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://mission/" + f))
		var ctl := String(m.get("controller", "OPS"))
		for e: Dictionary in m.get("events", []):
			for d: Dictionary in e.get("do", []):
				if d.has("radio"):
					lines.append([String(d.radio[0]), String(d.radio[1])])
		for o: Dictionary in m.get("objectives", []):
			for k: String in ["ack", "nack"]:
				if o.has(k):
					lines.append([ctl, String(o[k])])
		for k: String in ["success", "failure"]:
			if m.has(k):
				lines.append([ctl, String(m[k])])
		for r: Array in m.get("replies", []):
			lines.append(["R21", String(r[1])])
		for e: Dictionary in m.get("events", []):
			for d: Dictionary in e.get("do", []):
				if d.has("nine_line"):
					lines.append([String(d.nine_line.from), String(d.nine_line.say)])
					lines.append(["R21", String(d.nine_line.readback)])
					lines.append([String(d.nine_line.from), String(d.nine_line.ack)])
		if m.get("roe", {}).has("not_yet"):
			lines.append([ctl, String(m.roe.not_yet)])
		if m.get("roe", {}).has("clear_after") and not m.get("roe", {}).has("not_yet"):
			lines.append([ctl, "NEGATIVE. NOT IN THE TOWN. WAIT FOR THE OPEN ROAD."])
		for o: Dictionary in m.get("objectives", []):
			if String(o.kind) == "bda":
				lines.append([ctl, "NEGATIVE. GET EYES ON THE TARGET AREA FIRST, NARO OR NARROWER, THEN SAY AGAIN."])
				lines.append(["R21", "BDA: 3 STRUCTURES DESTROYED, 0 VEHICLES DESTROYED, 4 PERSONS DOWN. PRIMARY TARGET INTACT, RE-ATTACK REQUIRED."])
				lines.append(["R21", "BDA: 3 STRUCTURES DESTROYED, 1 VEHICLES DESTROYED, 6 PERSONS DOWN. PRIMARY TARGET DESTROYED."])
		if String(m.get("roe", {}).get("control", "")) == "JTAC":
			for t: String in ["NEGATIVE. STAND BY FOR A NINE-LINE.", "NEGATIVE. READ BACK LINES 4, 6 AND RESTRICTIONS FIRST.",
					"NEGATIVE. CALL CONTACT ON THE TARGET FIRST.",
					"NEGATIVE. OFF HEADING. ATTACK HEADING 182, FINAL ATTACK HEADING 240 TO 300."]:
				lines.append([ctl, t])
		# The director's replies, including the ones with numbers.
		for t: String in ["STANDBY. NOTHING TO REPORT ON YET.", "NEGATIVE. WEAPONS HOLD.",
				"NEGATIVE. CDE 3: 2 CIVILIANS IN THE EFFECT RADIUS, 4 NEAR. HOLD AND REASSESS.",
				"AGM-114, CLEARED HOT. CDE 1. CLEARANCE VALID 120 SECONDS, ONE WEAPON."]:
			lines.append([ctl, t])
	var unmapped: Array = []
	var no_audio: Array = []
	for l: Array in lines:
		var f2 := RadioVoice.lookup(String(l[0]), String(l[1]))
		if f2 == "":
			unmapped.append("%s: %s" % [l[0], String(l[1]).left(40)])
		elif not FileAccess.file_exists(f2):
			no_audio.append(f2.get_file())
	_check("radio voice coverage", unmapped.is_empty() and no_audio.is_empty(),
		"%d radio lines checked: %d not in the manifest%s, %d without audio%s" % [lines.size(), unmapped.size(),
		(" (" + ", ".join(unmapped.slice(0, 3)) + ")") if unmapped else "", no_audio.size(),
		(" (run tools/sfx/radio_lines.py: " + ", ".join(no_audio.slice(0, 4)) + ")") if no_audio else ""])
