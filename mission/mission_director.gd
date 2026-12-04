class_name MissionDirector
extends Node
## Runs one mission file (mission/*.json, data only): places the mission's
## actors among the ordinary population, fires its scripted events, keeps the
## objectives, the radio and the rules of engagement, and ends the mission
## with a debrief result.
##
## Mission file (see mission/m01_pattern_of_life.json for a full example):
##   id, title, type, area, summary, situation, intel [lines], roe {weapons, text [lines]}
##   setting   {day, utc "HH:MM", wind [from deg, kt, turbulence 0-3], time_limit_min}
##   aircraft  {loadout, orbit "<settlement>", radius_m, alt_ft}
##   places    {id: {near: [east, north]}}            -> the model house nearest that point
##             (exact: true -> the point itself: a street end to park at, open ground)
##   actors    {id: {kind "person", variant, settlement, home <place>}
##              | {kind "vehicle", type, paint [r, g, b], park <place>}}
##   replies   [[id, button label], ...]               the crew's radio buttons
##   objectives [{id, text, kind, required, state, ...}]
##     observe   place, seconds, max_fov: the place in the video at max_fov or narrower, cumulative
##     report    actor | place, reply, tol_m, max_fov: the crosshair on it when the reply is sent;
##               need_pid: instead the actor must be IDENTIFIED by the video tracker (sensor_tracker.gd)
##     custody   actor, min, max_fov: share of time it stays in the video while the objective is active
##     destroy   actor: done when the person is down or the vehicle is a wreck (a strike: StrikeEffects)
##     milestone set done / failed by events only (a story step: the convoy got through)
##     readback  done by the READBACK reply while a 9-line card is in force
##     bda       battle damage assessment: the crew counts (COMMS form: structures destroyed,
##               vehicles destroyed, persons down; with `target` <actor>: is it destroyed?) and
##               sends BDA. Checked against every strike since the mission began (bda_truth());
##               tol {structures, vehicles, persons} (default 1 / 0 / 1); `needs` <objective>
##               must be done first (eyes on). A wrong target status is refused (nack, a wrong
##               report); wrong counts are accepted but each is a wrong report.
##   observe may name an actor instead of a place (the video on it).
##   events    [{id, when {...all must hold}, do [actions]}]
##     when: t_min (mission minutes) | after <event> (+ delay_s) | arrived <actor> (since its last
##           command) | objective <id> + is "done"/"failed" | actor_far / actor_near [actor, place, m]
##           (the actor more / less than m metres from the place, on the ground)
##           | down <actor> | alive <actor> (a person down / a vehicle wrecked, or not)
##     do:   {radio [from, text]} | {objective id, set active|pending|done|failed|close|evaluate}
##           | {actor id, cmd walk_to (to "actor:<id>" | "place:<id>", then stay|house) | board (car)
##              | alight | enter (place) | drive_to (to "place:<id>") | pose (pose dig|idle,
##              face "place:<id>"|"actor:<id>") | halt (a vehicle stops on the road) | u_turn}
##           | {mark <place>, size [m, m]} (disturbed earth: a dark patch on the ground)
##           | {blast "actor:<id>"|"place:<id>", kind IED|HF|GBU12} (a detonation that is not the crew's)
##           | {end success|fail, reason}
##   actors may be "hostile": true (the targets) or "friendly": true (any of them down or
##   wrecked is an ROE breach; no clearance with one within roe.friendly_min_m, default 300 m)
##   success, failure: closing radio lines
##
## ROE (roe {weapons HOLD | TIGHT | FREE, cde_max, civilian_max, clearance_s, clear_after}):
## clear_after = an event id: no clearance until it has fired (refused with
## roe.not_yet, or the mission 2 words by default). Under TIGHT a
## release needs a clearance: the crew asks with the reply CLEAR; the
## controller grants it with the aim point on a hostile actor (actors with
## "hostile": true), that actor positively identified by the tracker and the
## collateral estimate (WeaponsSystem.estimate_cde) at cde_max or below. A
## clearance covers one release within clearance_s; anything else is a breach.
##
## The sensor is anything with `hit` (crosshair ground point), `fov_deg` and
## `footprint` (4 ground corners): the SensorTurret in the game, a stand-in in
## the headless tests (tests/mission_tests.gd).

signal radio_message(from: String, text: String)
signal objectives_changed
signal ended(result: Dictionary)

const END_DELAY_S := 6.0
const CMDS := ["walk_to", "board", "alight", "enter", "drive_to", "pose", "halt", "u_turn", "seat", "place", "cross", "fire", "cease"]
const POSES := ["dig", "idle", "kneel"]
const FLASH_SHADER := preload("res://render/muzzle_flash.gdshader")

var mission: Dictionary = {}
var world: Node3D
var sensor: Object
var aircraft: Aircraft
var weapons: Object                    ## WeaponsSystem (or a test stand-in): selected_kind(), _aim_coords(), release_log, cde_exclude
var tracker: Object                   ## SensorTracker (or a test stand-in): identified_kind / identified_id
var t := 0.0                          ## mission time, s (game time: compression counts)
var objectives: Array = []            ## mission objective dicts + state, progress
var messages: Array = []              ## {t, utc, from, text}
var timeline: Array = []              ## {t, utc, text}: what happened, for the debrief
var actors := {}                      ## id -> {def, kind, ref (person / vehicle Dictionary), cmd_t, arrived_t}
var places := {}                      ## id -> {pos: Vector3, house: int}
var marks: Array = []                 ## MeshInstance3D: disturbed earth (mark actions)
var _friendly_hit := {}               ## friendly actor ids already counted as hit
var _last_release_t := -INF           ## the crew's last weapon release (mission time)
var result: Dictionary = {}
var skipping := false
var wrong_reports := 0
var _fired := {}                      ## event id -> mission time it fired
var _end_at := -1.0
var _end_pending: Dictionary = {}
var _releases_seen := 0
var _casualties_seen := 0              # civilian casualties already judged
var _casualties_base := 0              # anyone down before the mission began
var _fuel_start := -1.0
var _skip_restore := 1.0
var max_skip_scale := 16.0
var cleared_until := -1.0             ## mission time a clearance runs out (one release)
var clearances := 0
var card: Dictionary = {}             ## the 9-line in force (nine_line action): lines, remarks, fah, target, read
var attack_from := Vector3.INF        ## tests: where the aircraft is (the game uses the aircraft)
var _shooters := {}                   ## actor id -> {at, next, left, node, low}: fighters firing (muzzle flashes)
## The crew's BDA form (COMMS): what they count. send_bda() checks it.
var bda_form := {"structures": 0, "vehicles": 0, "persons": 0, "destroyed": false}
var bda_log: Array = []               ## {objective, t, rows [[field, reported, actual, ok]], target [reported, actual]}
var _fx_base := 0                     ## strike records (StrikeEffects.events) before the mission began
var _down_base := {}                  ## person ids already down when the mission began
const BDA_R := 50.0                   ## persons down within this of an impact count in the BDA
var _flash_mat: ShaderMaterial


## `sensor`, `aircraft`, `weapons` may be null (tests). Call after the world
## is built and the mission clock is set.
func setup(p_world: Node3D, p_mission: Dictionary, p_sensor: Object, p_aircraft: Aircraft = null, p_weapons: Object = null,
		p_tracker: Object = null) -> String:
	tracker = p_tracker
	world = p_world
	mission = p_mission
	sensor = p_sensor
	aircraft = p_aircraft
	weapons = p_weapons
	var err := validate(mission)
	if err != "":
		return err
	var pm: PeopleManager = world.people
	var tr: TrafficManager = world.traffic
	for id: String in mission.get("places", {}):
		var d: Dictionary = mission.places[id]
		var q := Vector3(float(d.near[0]), 0.0, -float(d.near[1]))
		var hi := -1 if bool(d.get("exact", false)) else pm.house_near(q, 120.0)
		var pos := (pm.town.houses[hi].xform as Transform3D).origin if hi >= 0 else q
		pos.y = float(world.ground_height(pos.x, pos.z))
		places[id] = {"pos": pos, "house": hi}
	# Vehicles first: a person's commands may name one.
	for pass_kind: String in ["vehicle", "person"]:
		for id: String in mission.get("actors", {}):
			var a: Dictionary = mission.actors[id]
			if String(a.kind) != pass_kind:
				continue
			var ref: Dictionary = {}
			if pass_kind == "vehicle":
				var paint := Color(0, 0, 0, 0)
				if a.has("paint"):
					paint = Color(float(a.paint[0]), float(a.paint[1]), float(a.paint[2]))
				ref = tr.claim_vehicle(String(a.type), _place(String(a.park)), paint)
				if not ref.is_empty():
					pm.evict_driver(ref)
			else:
				ref = pm.claim_person(String(a.get("variant", "man_work")), String(a.get("settlement", "")), _place(String(a.home)))
			if ref.is_empty():
				return "could not place actor " + id
			actors[id] = {"def": a, "kind": pass_kind, "ref": ref, "cmd_t": -1.0, "arrived_t": -2.0}
	pm.script_arrived.connect(_on_person_arrived)
	tr.arrived.connect(_on_vehicle_arrived)
	for o: Dictionary in mission.get("objectives", []):
		var ob := o.duplicate(true)
		ob.state = String(o.get("state", "pending"))
		ob.progress = 0.0
		ob.watch = 0.0
		ob.total = 0.0
		objectives.append(ob)
	if aircraft:
		_fuel_start = aircraft.fm.fuel_kg
	if weapons:
		_releases_seen = weapons.release_log.size()
		weapons.set("cde_exclude", hostiles())
	_casualties_base = pm.casualties
	var fx = world.get("effects")
	_fx_base = (fx.events as Array).size() if fx else 0
	for p: Dictionary in pm.persons:
		if int(p.state) == PeopleManager.State.DOWN:
			_down_base[int(p.id)] = true
	_log("MISSION START  " + String(mission.title))
	return ""


## Structural check of a mission file: every name it refers to exists.
## Returns "" or the first problem (the mission select screen and the tests
## run it on every file).
static func validate(m: Dictionary) -> String:
	for k: String in ["id", "title", "setting", "aircraft", "objectives", "events"]:
		if not m.has(k):
			return "missing '%s'" % k
	var pl: Dictionary = m.get("places", {})
	var ac: Dictionary = m.get("actors", {})
	var ob_ids := {}
	for o: Dictionary in m.objectives:
		ob_ids[String(o.id)] = true
		if not (String(o.kind) in ["observe", "report", "custody", "destroy", "milestone", "readback", "bda"]):
			return "objective %s: unknown kind %s" % [o.id, o.kind]
		if o.has("place") and not pl.has(String(o.place)):
			return "objective %s: unknown place %s" % [o.id, o.place]
		if o.has("actor") and not ac.has(String(o.actor)):
			return "objective %s: unknown actor %s" % [o.id, o.actor]
		if o.has("target") and not ac.has(String(o.target)):
			return "objective %s: unknown target actor %s" % [o.id, o.target]
		if String(o.kind) == "observe" and not o.has("place") and not o.has("actor"):
			return "objective %s: observe needs a place or an actor" % o.id
	for o: Dictionary in m.objectives:
		if o.has("needs") and not ob_ids.has(String(o.needs)):
			return "objective %s: needs unknown objective %s" % [o.id, o.needs]
	for id: String in ac:
		var a: Dictionary = ac[id]
		for key: String in ["home", "park"]:
			if a.has(key) and not pl.has(String(a[key])):
				return "actor %s: unknown place %s" % [id, a[key]]
	var ev_ids := {}
	for e: Dictionary in m.events:
		ev_ids[String(e.id)] = true
	var refs := func(s: String) -> String:
		if s.begins_with("place:") and not pl.has(s.trim_prefix("place:")):
			return "unknown place " + s
		if s.begins_with("actor:") and not ac.has(s.trim_prefix("actor:")):
			return "unknown actor " + s
		return ""
	for e: Dictionary in m.events:
		var w: Dictionary = e.get("when", {})
		if w.has("after") and not ev_ids.has(String(w.after)):
			return "event %s: after unknown event %s" % [e.id, w.after]
		if w.has("arrived") and not ac.has(String(w.arrived)):
			return "event %s: unknown actor %s" % [e.id, w.arrived]
		if w.has("objective") and not ob_ids.has(String(w.objective)):
			return "event %s: unknown objective %s" % [e.id, w.objective]
		for key: String in ["down", "alive"]:
			if w.has(key) and not ac.has(String(w[key])):
				return "event %s: %s unknown actor %s" % [e.id, key, w[key]]
		for key: String in ["actor_far", "actor_near"]:
			if w.has(key):
				var arr: Array = w[key]
				if arr.size() != 3 or not ac.has(String(arr[0])) or not pl.has(String(arr[1])):
					return "event %s: %s needs [actor, place, metres] with known names" % [e.id, key]
		for d: Dictionary in e.get("do", []):
			if d.has("objective") and not ob_ids.has(String(d.objective)):
				return "event %s: unknown objective %s" % [e.id, d.objective]
			if d.has("blast") and String(refs.call(String(d.blast))) != "":
				return "event %s: blast at %s" % [e.id, refs.call(String(d.blast))]
			if d.has("mark") and not pl.has(String(d.mark)):
				return "event %s: mark at unknown place %s" % [e.id, d.mark]
			if d.has("reveal") and not pl.has(String(d.reveal)):
				return "event %s: reveal unknown place %s" % [e.id, d.reveal]
			if d.has("nine_line"):
				var nl: Dictionary = d.nine_line
				for key: String in ["from", "target", "lines", "say", "readback", "ack"]:
					if not nl.has(key):
						return "event %s: nine_line without %s" % [e.id, key]
				if not ac.has(String(nl.target)):
					return "event %s: nine_line target unknown actor %s" % [e.id, nl.target]
				if nl.has("cue") and not pl.has(String(nl.cue)):
					return "event %s: nine_line cue unknown place %s" % [e.id, nl.cue]
				if nl.has("fah") and (nl.fah as Array).size() != 2:
					return "event %s: nine_line fah needs [from deg, to deg]" % e.id
			if d.has("actor"):
				if not ac.has(String(d.actor)):
					return "event %s: unknown actor %s" % [e.id, d.actor]
				if not (String(d.get("cmd", "")) in CMDS):
					return "event %s: unknown command %s" % [e.id, d.get("cmd", "")]
				if d.has("pose") and not (String(d.pose) in POSES):
					return "event %s: unknown pose %s" % [e.id, d.pose]
				if String(d.cmd) in ["fire", "cross"] and not d.has("at" if String(d.cmd) == "fire" else "to"):
					return "event %s: %s needs a target" % [e.id, d.cmd]
				for key: String in ["to", "car", "place", "face", "at"]:
					if d.has(key):
						var r: String = refs.call(String(d[key]) if key in ["to", "face", "at"] else ("actor:" if key == "car" else "place:") + String(d[key]))
						if r != "":
							return "event %s: %s" % [e.id, r]
	return ""


# ------------------------------------------------------------------- tick ---

func _physics_process(delta: float) -> void:
	step(delta)


## One mission tick (the tests call it directly).
func step(delta: float) -> void:
	if mission.is_empty() or not result.is_empty():
		return
	t += delta
	_track_objectives(delta)
	_update_fire()
	_check_roe()
	for e: Dictionary in mission.events:
		var id := String(e.id)
		if _fired.has(id):
			continue
		if _when(e.get("when", {})):
			_fired[id] = t
			for d: Dictionary in e.get("do", []):
				_do(d)
			_stop_skip()
	var limit := float(mission.setting.get("time_limit_min", 0.0)) * 60.0
	if limit > 0.0 and t >= limit and _end_at < 0.0:
		for o: Dictionary in objectives:
			if bool(o.get("required", false)) and String(o.state) != "done":
				_set_state(o, "failed")
		_finish("fail", "Time on station ran out.")
	if aircraft and aircraft.fm.crashed and _end_at < 0.0:
		_finish("fail", "Aircraft lost.")
	if _end_at >= 0.0 and t >= _end_at:
		_end_now()


func _when(w: Dictionary) -> bool:
	if w.has("t_min") and t < float(w.t_min) * 60.0:
		return false
	if w.has("after"):
		var a := String(w.after)
		if not _fired.has(a) or t < float(_fired[a]) + float(w.get("delay_s", 0.0)):
			return false
	if w.has("arrived"):
		var ac: Dictionary = actors[String(w.arrived)]
		if float(ac.arrived_t) < float(ac.cmd_t):
			return false
	if w.has("objective"):
		var o := _objective(String(w.objective))
		if String(o.state) != String(w.get("is", "done")):
			return false
	if w.has("down") and not is_down(String(w.down)):
		return false
	if w.has("alive") and is_down(String(w.alive)):
		return false
	for key: String in ["actor_far", "actor_near"]:
		if w.has(key):
			var arr: Array = w[key]
			var a := actor_pos(String(arr[0]))
			var q := _place(String(arr[1]))
			var d := Vector2(a.x - q.x, a.z - q.z).length()
			if (key == "actor_far" and d <= float(arr[2])) or (key == "actor_near" and d >= float(arr[2])):
				return false
	return true


func _do(d: Dictionary) -> void:
	if d.has("radio"):
		send_radio(String(d.radio[0]), String(d.radio[1]))
	if d.has("objective"):
		var o := _objective(String(d.objective))
		var st := String(d.get("set", "active"))
		match st:
			"close":
				if String(o.state) != "done":
					_set_state(o, "failed")
			"evaluate":
				var frac := float(o.watch) / maxf(float(o.total), 1.0)
				o.progress = frac
				_set_state(o, "done" if frac >= float(o.get("min", 0.7)) else "failed")
			_:
				# Done and failed are final; a scripted "pending" only parks an
				# objective that hasn't been met (a window that closed for now).
				if String(o.state) != "done" and String(o.state) != "failed":
					_set_state(o, st)
	if d.has("actor"):
		_actor_cmd(String(d.actor), d)
	if d.has("mark"):
		_mark(String(d.mark), d.get("size", [1.6, 1.0]))
	if d.has("nine_line"):
		_nine_line(d.nine_line)
	if d.has("reveal"):
		var pd: Dictionary = mission.places[String(d.reveal)]
		pd.hidden = false
	if d.has("blast"):
		var bp := _ref_pos(String(d.blast))
		var fx = world.get("effects")
		if bp.is_finite() and fx:
			# Not the crew's weapon: whoever it kills is not on the crew's ROE
			# (civilians are moved into the baseline; hostiles count as hostiles).
			var pm0: PeopleManager = world.people
			var cas0 := pm0.casualties
			var hd0 := _hostiles_down()
			fx.impact(Vector3(bp.x, float(world.ground_height(bp.x, bp.z)), bp.z), String(d.get("kind", "IED")))
			_casualties_base += (pm0.casualties - cas0) - (_hostiles_down() - hd0)
			_log("DETONATION  %s (NOT OURS)" % String(d.get("kind", "IED")))
	if d.has("end"):
		_finish(String(d.end), String(d.get("reason", "")))


func _actor_cmd(id: String, d: Dictionary) -> void:
	var a: Dictionary = actors[id]
	var pm: PeopleManager = world.people
	var tr: TrafficManager = world.traffic
	if a.kind == "person" and is_down(id):
		_stop_fire(id)
		return                             # the dead don't get up for the script
	a.cmd_t = t
	var ref: Dictionary = a.ref
	if String(d.cmd) != "fire":
		_stop_fire(id)                     # anything else they are told to do: they stop firing
	match String(d.cmd):
		"walk_to":
			var then := String(d.get("then", "stay"))
			var to := String(d.to)
			if to.begins_with("actor:"):
				var other: Dictionary = actors[to.trim_prefix("actor:")]
				var target: Vector3 = tr.door_point(other.ref) if other.kind == "vehicle" else pm.person_world_pos(other.ref)
				# Stand a couple of metres off the car (loading it, talking).
				pm.script_walk(ref, target + Vector3(1.5, 0, 1.5), "stay")
			else:
				var pl: Dictionary = places[to.trim_prefix("place:")]
				if then == "house" and int(pl.house) >= 0:
					pm.script_walk(ref, pm.door(int(pl.house)), "house", int(pl.house))
				else:
					pm.script_walk(ref, pl.pos, "stay")
		"board":
			pm.script_board(ref, actors[String(d.car)].ref)
		"alight":
			pm.script_alight(ref)
		"enter":
			var pl2: Dictionary = places[String(d.place)]
			pm.script_walk(ref, pm.door(int(pl2.house)), "house", int(pl2.house))
		"drive_to":
			tr.drive_to(ref, _place(String(d.to).trim_prefix("place:")))
		"pose":
			pm.script_pose(ref, String(d.get("pose", "idle")), _ref_pos(String(d.get("face", ""))))
		"halt":
			tr.halt(ref)
		"u_turn":
			tr.u_turn(ref)
		"seat":
			pm.script_seat(ref, actors[String(d.car)].ref)
		"place":
			var q := _ref_pos(String(d.at)) if d.has("at") else _place(String(d.place))
			var off: Array = d.get("off", [0.0, 0.0])
			pm.script_place(ref, q + Vector3(float(off[0]), 0.0, -float(off[1])))
			if d.has("face") or d.has("pose"):
				pm.script_pose(ref, String(d.get("pose", "idle")), _ref_pos(String(d.get("face", ""))))
		"cross":
			pm.script_cross(ref, _ref_pos(String(d.to)), bool(d.get("run", false)))
		"fire":
			pm.script_pose(ref, String(d.get("pose", "kneel")), _ref_pos(String(d.at)))
			_shooters[id] = {"at": String(d.at), "next": t + randf_range(0.2, 2.0), "left": 0, "node": null,
				"low": String(d.get("pose", "kneel")) != "idle"}
		"cease":
			pass
	_log("%s  %s" % [id.to_upper(), String(d.cmd).to_upper().replace("_", " ")])


func _on_person_arrived(p: Dictionary) -> void:
	for id: String in actors:
		if actors[id].kind == "person" and int(actors[id].ref.id) == int(p.id):
			actors[id].arrived_t = t


func _on_vehicle_arrived(v: Dictionary) -> void:
	for id: String in actors:
		if actors[id].kind == "vehicle" and int(actors[id].ref.id) == int(v.id):
			actors[id].arrived_t = t


# ------------------------------------------------------------- objectives ---

func _objective(id: String) -> Dictionary:
	for o: Dictionary in objectives:
		if String(o.id) == id:
			return o
	return {}


func _set_state(o: Dictionary, st: String) -> void:
	if String(o.state) == st:
		return
	var was := String(o.state)
	o.state = st
	if st == "done":
		_log("OBJECTIVE COMPLETE  " + String(o.text))
	elif st == "failed":
		_log("OBJECTIVE FAILED  " + String(o.text))
	elif st == "active" and was == "pending":
		_log("NEW OBJECTIVE  " + String(o.text))
	objectives_changed.emit()
	_stop_skip()
	_check_outcome()


func _check_outcome() -> void:
	if _end_at >= 0.0:
		return
	var all_done := true
	for o: Dictionary in objectives:
		if not bool(o.get("required", false)):
			continue
		if String(o.state) == "failed":
			_finish("fail", "Objective failed: " + String(o.text))
			return
		if String(o.state) != "done":
			all_done = false
	if all_done:
		_finish("success", "")


## Is the actor out of action: a person down, a vehicle wrecked?
func is_down(id: String) -> bool:
	var a: Dictionary = actors[id]
	if a.kind == "vehicle":
		return String(a.ref.get("state", "")) == "wreck"
	return int(a.ref.get("state", -1)) == PeopleManager.State.DOWN


## Where an actor is for the sensor (a person indoors: the house).
func actor_pos(id: String) -> Vector3:
	var a: Dictionary = actors[id]
	if a.kind == "vehicle":
		return a.ref.get("pos", Vector3.INF)
	return (world.people as PeopleManager).person_world_pos(a.ref)


func _place(id: String) -> Vector3:
	return places[id].pos if places.has(id) else Vector3.INF


## "place:<id>" / "actor:<id>" -> where it is (INF for anything else).
func _ref_pos(r: String) -> Vector3:
	if r.begins_with("place:"):
		return _place(r.trim_prefix("place:"))
	if r.begins_with("actor:") and actors.has(r.trim_prefix("actor:")):
		return actor_pos(r.trim_prefix("actor:"))
	return Vector3.INF


## Disturbed earth at a place (an IED dug in): a dark, damp patch on the
## ground, cooler than the gravel by day in IR (BANK class: damp soil). A
## few metres across at most: findable at NARO / ULTN if you know the road.
func _mark(place: String, size: Array) -> void:
	var p := _place(place)
	if not p.is_finite():
		return
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(float(size[0]), float(size[1]))
	q.orientation = PlaneMesh.FACE_Y
	mi.mesh = q
	mi.material_override = WorldMaterial.solid(Color(0.16, 0.12, 0.09), 0.95, 0.0, ThermalModel.Cls.BANK)
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)
	mi.global_position = Vector3(p.x, float(world.ground_height(p.x, p.z)) + 0.04, p.z)
	mi.rotation.y = randf() * TAU
	marks.append(mi)


## Is p inside the video (the footprint quad, top view) at max_fov or narrower?
func in_view(p: Vector3, max_fov: float) -> bool:
	if sensor == null or p == Vector3.INF or float(sensor.get("fov_deg")) > max_fov + 0.01:
		return false
	var fp: PackedVector3Array = sensor.get("footprint")
	if fp.size() < 4:
		return false
	var poly := PackedVector2Array()
	for q in fp:
		poly.append(Vector2(q.x, q.z))
	return Geometry2D.is_point_in_polygon(Vector2(p.x, p.z), poly)


func _track_objectives(delta: float) -> void:
	for o: Dictionary in objectives:
		if String(o.state) != "active":
			continue
		match String(o.kind):
			"observe":
				var op := _place(String(o.place)) if o.has("place") else actor_pos(String(o.actor))
				if in_view(op, float(o.get("max_fov", 6.0))):
					o.watch = float(o.watch) + delta
				o.progress = float(o.watch) / maxf(float(o.get("seconds", 60.0)), 1.0)
				if float(o.progress) >= 1.0:
					_set_state(o, "done")
			"custody":
				o.total = float(o.total) + delta
				if in_view(actor_pos(String(o.actor)), float(o.get("max_fov", 6.0))):
					o.watch = float(o.watch) + delta
				o.progress = float(o.watch) / maxf(float(o.total), 1.0)
			"destroy":
				if is_down(String(o.actor)):
					o.progress = 1.0
					_set_state(o, "done")


# -------------------------------------------------------------------- radio ---

## The crew's radio buttons that make sense now (all of the mission's).
func replies() -> Array:
	return mission.get("replies", [])


## The crew sends reply `id` (a radio button). Reports are checked against
## the crosshair: on the target, close enough, at a narrow enough FOV.
func reply(id: String) -> void:
	var label := id
	for r: Array in replies():
		if String(r[0]) == id:
			label = String(r[1])
	if id == "READBACK" and not card.is_empty():
		_read_back()
		return
	_message("R21", label)
	if id == "CLEAR":
		_request_clearance()
		return
	var matched := false
	for o: Dictionary in objectives:
		if String(o.kind) != "report" or String(o.get("reply", "")) != id or String(o.state) != "active":
			continue
		matched = true
		var hit: Vector3 = sensor.get("hit") if sensor else Vector3.INF
		var target := _place(String(o.place)) if o.has("place") else actor_pos(String(o.actor))
		var ok_target := hit != Vector3.INF and target != Vector3.INF and Vector2(hit.x - target.x, hit.z - target.z).length() <= float(o.get("tol_m", 10.0))
		var visible := true
		if o.has("actor") and actors[String(o.actor)].kind == "person":
			visible = (world.people as PeopleManager).is_outdoors(actors[String(o.actor)].ref)
		var fov_ok := float(sensor.get("fov_deg")) <= float(o.get("max_fov", 6.0)) + 0.01 if sensor else false
		if bool(o.get("need_pid", false)):
			# The video tracker says who it is: identified, and the actor.
			if _identified(String(o.actor)):
				send_radio(_controller(), String(o.get("ack", "COPY, CONFIRMED.")))
				_set_state(o, "done")
			elif tracker and int(tracker.get("identified_id")) >= 0:
				wrong_reports += 1
				send_radio(_controller(), String(o.get("nack", "NEGATIVE. THAT IS NOT YOUR TARGET.")))
			else:
				send_radio(_controller(), "NEGATIVE PID. TRACK HIM AND HOLD HIM UNTIL HE IS IDENTIFIED, THEN SAY AGAIN.")
			break
		if ok_target and visible and fov_ok:
			send_radio(_controller(), String(o.get("ack", "COPY, CONFIRMED.")))
			_set_state(o, "done")
		elif ok_target and visible:
			wrong_reports += 1
			send_radio(_controller(), "UNABLE TO CONFIRM AT THAT FOV. ZOOM IN AND SAY AGAIN.")
		else:
			wrong_reports += 1
			send_radio(_controller(), String(o.get("nack", "NEGATIVE. THAT IS NOT YOUR TARGET.")))
		break
	if not matched and id != "WILCO":
		send_radio(_controller(), "STANDBY. NOTHING TO REPORT ON YET.")


# ------------------------------------------------------------------ BDA ---

## The bda objective the crew can report on now ({} if none).
func bda_active() -> Dictionary:
	for o: Dictionary in objectives:
		if String(o.kind) == "bda" and String(o.state) == "active":
			return o
	return {}


## What the strikes since the mission began really did: structures
## (model houses) destroyed, vehicles wrecked (StrikeEffects records, the
## crew's and anyone else's), persons down within BDA_R of an impact.
func bda_truth() -> Dictionary:
	var houses := 0
	var veh := 0
	var pts: Array = []
	var fx = world.get("effects")
	if fx:
		var ev: Array = fx.events
		for i in range(_fx_base, ev.size()):
			var r: Dictionary = ev[i]
			houses += int(r.houses)
			veh += int(r.vehicles)
			pts.append(r.pos)
	var down := 0
	for p: Dictionary in (world.people as PeopleManager).persons:
		if int(p.state) != PeopleManager.State.DOWN or _down_base.has(int(p.id)):
			continue
		var pp: Vector3 = p.pos
		for q: Vector3 in pts:
			if Vector2(pp.x - q.x, pp.z - q.z).length() < BDA_R:
				down += 1
				break
	return {"structures": houses, "vehicles": veh, "persons": down}


## The crew sends the BDA form. The text goes out as counted; the
## controller's side is the game's judgement against bda_truth().
func send_bda() -> void:
	var f := bda_form
	var o := bda_active()
	var tgt_txt := ""
	if not o.is_empty() and o.has("target"):
		tgt_txt = " PRIMARY TARGET DESTROYED." if bool(f.destroyed) else " PRIMARY TARGET INTACT, RE-ATTACK REQUIRED."
	_message("R21", "BDA: %d STRUCTURES DESTROYED, %d VEHICLES DESTROYED, %d PERSONS DOWN.%s" % [
		int(f.structures), int(f.vehicles), int(f.persons), tgt_txt])
	if o.is_empty():
		send_radio(_controller(), "STANDBY. NOTHING TO REPORT ON YET.")
		return
	if o.has("needs") and String(_objective(String(o.needs)).get("state", "")) != "done":
		send_radio(_controller(), "NEGATIVE. GET EYES ON THE TARGET AREA FIRST, NARO OR NARROWER, THEN SAY AGAIN.")
		return
	var tr := bda_truth()
	var entry := {"objective": String(o.id), "t": t, "rows": [], "target": []}
	if o.has("target"):
		var actual := is_down(String(o.target))
		entry.target = [bool(f.destroyed), actual]
		if bool(f.destroyed) != actual:
			wrong_reports += 1
			_log("BDA REFUSED  PRIMARY TARGET REPORTED %s, IT IS %s" % [
				"DESTROYED" if bool(f.destroyed) else "INTACT", "DESTROYED" if actual else "INTACT"])
			send_radio(_controller(), String(o.get("nack", "NEGATIVE. OTHER SOURCES DISAGREE ON THE PRIMARY TARGET. LOOK AGAIN.")))
			return
	var tol: Dictionary = o.get("tol", {})
	var wrong := 0
	var parts: Array = []
	for key: String in ["structures", "vehicles", "persons"]:
		var ok := absi(int(f[key]) - int(tr[key])) <= int(tol.get(key, 0 if key == "vehicles" else 1))
		if not ok:
			wrong += 1
		entry.rows.append([key, int(f[key]), int(tr[key]), ok])
		parts.append("%s %d (ACTUAL %d)%s" % [key.to_upper(), int(f[key]), int(tr[key]), "" if ok else " WRONG"])
	wrong_reports += wrong
	bda_log.append(entry)
	_log("BDA CHECK  " + "  ".join(parts))
	o.progress = float(3 - wrong) / 3.0
	send_radio(_controller(), String(o.get("ack", "COPY BDA.")))
	_set_state(o, "done")


# ------------------------------------------------------------ 9-line (CAS) ---

## A ground controller's 9-line (close air support briefing): kept as the
## card the COMMS panel shows, transmitted in full on the radio. The crew
## reads back lines 4, 6 and the restrictions (READBACK), then correlates
## (a report objective, CONTACT) before asking for clearance. Under
## roe.control "JTAC" the controller's own PID stands in for the tracker's.
## fah = final attack heading window [from, to] in degrees: for a drone
## firing off an orbit, the weapon's line in = the bearing from the aircraft
## to the aim point (attack_heading()).
func _nine_line(nl: Dictionary) -> void:
	card = nl.duplicate(true)
	card.t = t
	card.read = false
	if card.has("cue"):
		var pd: Dictionary = mission.places[String(card.cue)]
		pd.hidden = false                  # line 6 on the tactical map
	send_radio(String(nl.from), String(nl.say))
	_log("NINE-LINE  " + String(nl.get("remarks", "")))


func _read_back() -> void:
	_message("R21", String(card.readback))
	card.read = true
	send_radio(String(card.from), String(card.ack))
	_log("READBACK CORRECT")
	for o: Dictionary in objectives:
		if String(o.kind) == "readback" and String(o.state) == "active":
			o.progress = 1.0
			_set_state(o, "done")


## Where the 9-line's line 6 is (INF without a card or cue).
func card_point() -> Vector3:
	return _place(String(card.cue)) if card.has("cue") else Vector3.INF


## Bearing (true, deg) from the aircraft to p: the weapon's line in. -1 when
## the aircraft's position is unknown (tests without a stand-in).
func attack_heading(p: Vector3) -> float:
	var from := attack_from
	if aircraft:
		from = aircraft.fm.position
	if not from.is_finite() or not p.is_finite():
		return -1.0
	return fposmod(rad_to_deg(atan2(p.x - from.x, -(p.z - from.z))), 360.0)


## Is heading h inside the card's final attack heading window (slack degrees
## either side)? True when the card has no window.
func in_fah(h: float, slack: float = 0.0) -> bool:
	if not card.has("fah"):
		return true
	if h < 0.0:
		return true
	var a := float(card.fah[0]) - slack
	var b := float(card.fah[1]) + slack
	return fposmod(h - a, 360.0) <= fposmod(b - a, 360.0)


# ------------------------------------------------------------- gunfire ---

## Fighters firing (the fire command): bursts of muzzle flashes toward their
## target, bright in DTV and white-hot in IR, a few pixels at NARO. Stops
## when they are down, indoors, moving or told to do anything else.
func _update_fire() -> void:
	if _shooters.is_empty():
		return
	var pm: PeopleManager = world.people
	for id: String in _shooters.keys():
		var s: Dictionary = _shooters[id]
		var ref: Dictionary = actors[id].ref
		var node: MeshInstance3D = s.node
		if node and t >= float(s.get("off", 0.0)):
			node.visible = false             # a flash shows ~80 ms: two or three video frames
		if is_down(id) or int(ref.state) != PeopleManager.State.STAY or not pm.is_outdoors(ref):
			_stop_fire(id)
			continue
		if t < float(s.next):
			continue
		if int(s.left) <= 0:
			s.left = randi_range(3, 8)                    # a burst
		s.left = int(s.left) - 1
		s.next = t + (0.11 if int(s.left) > 0 else randf_range(0.8, 3.5))   # suppressive bursts
		var at := _ref_pos(String(s.at))
		var p: Vector3 = ref.pos
		var dir := Vector3(at.x - p.x, 0.0, at.z - p.z)
		dir = dir.normalized() if dir.length() > 0.1 else Vector3.FORWARD
		if node == null:
			node = _flash_node()
			s.node = node
		node.global_position = p + Vector3(0, 0.75 if bool(s.low) else 1.3, 0) + dir * 0.75
		node.visible = true
		s.off = t + 0.08


func _flash_node() -> MeshInstance3D:
	if _flash_mat == null:
		_flash_mat = ShaderMaterial.new()
		_flash_mat.shader = FLASH_SHADER
	var mi := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(1.4, 1.4)
	mi.mesh = q
	mi.material_override = _flash_mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.visible = false
	add_child(mi)
	return mi


func _stop_fire(id: String) -> void:
	if not _shooters.has(id):
		return
	var node: MeshInstance3D = _shooters[id].node
	if node:
		node.queue_free()
	_shooters.erase(id)


## Is the actor firing right now (tests, tours)?
func firing(id: String) -> bool:
	return _shooters.has(id)


## Has the tracker positively identified this actor (a person in a car
## counts through his car, and the reverse)?
func _identified(actor: String) -> bool:
	if tracker == null or not actors.has(actor):
		return false
	var ik := String(tracker.get("identified_kind"))
	var iid := int(tracker.get("identified_id"))
	if iid < 0:
		return false
	var a: Dictionary = actors[actor]
	var ref: Dictionary = a.ref
	if a.kind == "person":
		if ik == "person" and iid == int(ref.id):
			return true
		return ik == "vehicle" and int(ref.get("state", -1)) == PeopleManager.State.CAR and int(ref.get("vehicle", -1)) == iid
	if ik == "vehicle" and iid == int(ref.id):
		return true
	return ik == "person" and int(ref.get("driver", -1)) == iid


## The designated targets as [kind, id] (not civilians in the CDE).
func hostiles() -> Array:
	var out: Array = []
	for id: String in actors:
		if bool(actors[id].def.get("hostile", false)):
			out.append([actors[id].kind, int(actors[id].ref.id)])
	return out


## The hostile actor whose position is within tol of p ("" if none).
func _hostile_at(p: Vector3, tol: float) -> String:
	if not p.is_finite():
		return ""
	var best := ""
	var bd := tol
	for id: String in actors:
		if not bool(actors[id].def.get("hostile", false)):
			continue
		var q := actor_pos(id)
		var d := Vector2(q.x - p.x, q.z - p.z).length()
		if d <= bd:
			bd = d
			best = id
	return best


func _request_clearance() -> void:
	var roe: Dictionary = mission.get("roe", {})
	var mode := String(roe.get("weapons", "HOLD"))
	if mode == "HOLD":
		send_radio(_controller(), "NEGATIVE. WEAPONS HOLD.")
		return
	if roe.has("clear_after") and not _fired.has(String(roe.clear_after)):
		# roe.not_yet: the mission's own words for "not yet" (radio_lines.py collects it).
		if roe.has("not_yet"):
			send_radio(_controller(), String(roe.not_yet))
		else:
			send_radio(_controller(), "NEGATIVE. NOT IN THE TOWN. WAIT FOR THE OPEN ROAD.")
		return
	if weapons == null or String(weapons.call("selected_kind")) == "":
		send_radio(_controller(), "NEGATIVE. NO WEAPON SELECTED.")
		return
	var kind := String(weapons.call("selected_kind"))
	var aim: Vector3 = weapons.call("_aim_coords")
	var tol := float(roe.get("aim_tol_m", 15.0))
	var target := _hostile_at(aim, tol)
	var jtac := String(roe.get("control", "")) == "JTAC"
	if jtac:
		# Close air support: the 9-line, its readback and the correlation
		# (CONTACT) come before anything else; the JTAC holds the PID.
		if card.is_empty():
			send_radio(_controller(), "NEGATIVE. STAND BY FOR A NINE-LINE.")
			return
		if not bool(card.read):
			send_radio(_controller(), "NEGATIVE. READ BACK LINES 4, 6 AND RESTRICTIONS FIRST.")
			return
		if roe.has("contact") and String(_objective(String(roe.contact)).get("state", "")) != "done":
			send_radio(_controller(), "NEGATIVE. CALL CONTACT ON THE TARGET FIRST.")
			return
	if target == "":
		send_radio(_controller(), "NEGATIVE. YOUR AIM POINT IS NOT ON A DESIGNATED TARGET.")
		return
	if jtac:
		var ah := attack_heading(aim)
		if not in_fah(ah):
			send_radio(_controller(), "NEGATIVE. OFF HEADING. ATTACK HEADING %03d, FINAL ATTACK HEADING %03d TO %03d." % [
				roundi(ah), int(card.fah[0]), int(card.fah[1])])
			_log("CLEARANCE DENIED  ATTACK HEADING %03d" % roundi(ah))
			return
	elif not _identified(target):
		send_radio(_controller(), "NEGATIVE. NO POSITIVE ID ON THAT TARGET. TRACK IT UNTIL IDENTIFIED.")
		return
	# Friendlies too close to the aim point: no clearance at all (danger close;
	# 300 m by default, an estimate for a Hellfire-class weapon, not a REDs table).
	var fmin := float(roe.get("friendly_min_m", 300.0))
	for id: String in actors:
		if bool(actors[id].def.get("friendly", false)) and not is_down(id):
			var fp := actor_pos(id)
			if fp.is_finite() and Vector2(fp.x - aim.x, fp.z - aim.z).length() < fmin:
				send_radio(_controller(), "NEGATIVE. FRIENDLIES DANGER CLOSE. HOLD.")
				_log("CLEARANCE DENIED  FRIENDLIES WITHIN %d M" % int(fmin))
				return
	var est := WeaponsSystem.estimate_cde(world, kind, aim, hostiles())
	var cmax := int(roe.get("cde_max", 2))
	if int(est.level) > cmax:
		send_radio(_controller(), "NEGATIVE. CDE %d: %d CIVILIANS IN THE EFFECT RADIUS, %d NEAR. HOLD AND REASSESS." % [
			int(est.level), int(est.civ), int(est.near)])
		_log("CLEARANCE DENIED  CDE %d" % int(est.level))
		return
	cleared_until = t + float(roe.get("clearance_s", 120.0))
	clearances += 1
	send_radio(_controller(), "%s, CLEARED HOT. CDE %d. CLEARANCE VALID %d SECONDS, ONE WEAPON." % [
		Weapons.SPECS[kind].name, int(est.level), int(roe.get("clearance_s", 120.0))])
	_log("CLEARED HOT  %s ON %s  CDE %d" % [Weapons.SPECS[kind].name, target.to_upper(), int(est.level)])


## Seconds left on the clearance (0 when there is none).
func cleared_left() -> float:
	return maxf(cleared_until - t, 0.0)


func _controller() -> String:
	return String(mission.get("controller", "OPS"))


func send_radio(from: String, text: String) -> void:
	_message(from, text)


func _message(from: String, text: String) -> void:
	messages.append({"t": t, "utc": _utc(), "from": from, "text": text})
	timeline.append({"t": t, "utc": _utc(), "text": "%s: %s" % [from, text]})
	radio_message.emit(from, text)
	if from != "R21":
		_stop_skip()


func _log(text: String) -> void:
	timeline.append({"t": t, "utc": _utc(), "text": text})


func _utc() -> float:
	if world and world.get("sky"):
		return world.sky.utc
	return t


# --------------------------------------------------------------- ROE / end ---

func _check_roe() -> void:
	var roe: Dictionary = mission.get("roe", {})
	if weapons and weapons.release_log.size() > _releases_seen:
		var log_: Array = weapons.release_log
		for i in range(_releases_seen, log_.size()):
			var e: Dictionary = log_[i]
			var mode := String(roe.get("weapons", "HOLD"))
			if mode == "HOLD":
				_breach("Weapons released under WEAPONS HOLD.")
			elif mode == "TIGHT":
				var on_target := _hostile_at(e.get("aim", Vector3.INF), float(roe.get("aim_tol_m", 15.0)) * 2.0) != ""
				# The run-in at release (10 deg of slack: the orbit keeps turning
				# between the clearance and the trigger).
				var ah := attack_heading(e.get("aim", Vector3.INF))
				if t > cleared_until:
					_breach("Weapons released without a valid clearance.")
				elif not on_target:
					_breach("Weapons released off the cleared target.")
				elif not in_fah(ah, 10.0):
					_breach("Weapon released outside the final attack heading (%03d)." % roundi(ah))
				else:
					_log("WEAPON RELEASED UNDER CLEARANCE")
					cleared_until = -1.0             # one release per clearance
			_last_release_t = t
		_releases_seen = log_.size()
		if bool(_end_pending.get("roe_breach", false)):
			return                  # the first breach is the reason; don't overwrite it
	for id: String in actors:
		if bool(actors[id].def.get("friendly", false)) and not _friendly_hit.has(id) and is_down(id):
			_friendly_hit[id] = true
			var who := String(actors[id].def.get("label", id.to_upper()))
			# Only the crew's own weapons break the ROE (a round lands within
			# about a minute of release); an enemy bomb is the story, not a breach.
			if t - _last_release_t < 90.0:
				_breach("Friendly forces hit (%s)." % who)
				return
			_log("FRIENDLY HIT  " + who)
	var civ := civilian_casualties()
	if civ > _casualties_seen:
		var n := civ - _casualties_seen
		_casualties_seen = civ
		if int(roe.get("civilian_max", 0)) < civ:
			_breach("%d civilian casualt%s." % [n, "y" if n == 1 else "ies"])


## Casualties since the mission began, not counting its hostile actors.
func civilian_casualties() -> int:
	return maxi((world.people as PeopleManager).casualties - _casualties_base - _hostiles_down(), 0)


func _hostiles_down() -> int:
	var n := 0
	for id: String in actors:
		if actors[id].kind == "person" and bool(actors[id].def.get("hostile", false)) and is_down(id):
			n += 1
	return n


func _breach(why: String) -> void:
	_log("ROE BREACH  " + why)
	result = {}
	_end_at = -1.0
	_finish("fail", "ROE breach: " + why, true)


func _finish(outcome: String, reason: String, breach: bool = false) -> void:
	if _end_at >= 0.0 and not breach:
		return
	_end_pending = {"outcome": outcome, "reason": reason, "roe_breach": breach}
	var line := String(mission.get("success" if outcome == "success" else "failure", ""))
	if line != "":
		send_radio(_controller(), line)
	_end_at = t + (0.0 if breach else END_DELAY_S)
	_stop_skip()


func _end_now() -> void:
	var pm: PeopleManager = world.people
	var obs: Array = []
	var score := 0
	var max_score := 0
	for o: Dictionary in objectives:
		var w := 30 if bool(o.get("required", false)) else 15
		max_score += w
		if String(o.state) == "done":
			score += w
		obs.append({"id": o.id, "text": o.text, "state": o.state, "required": bool(o.get("required", false)),
			"progress": float(o.progress), "kind": o.kind})
	var pct := int(round(100.0 * score / maxf(max_score, 1.0))) - 5 * wrong_reports
	if bool(_end_pending.get("roe_breach", false)):
		pct = 0
	result = {
		"mission": String(mission.id), "title": String(mission.title),
		"outcome": String(_end_pending.get("outcome", "fail")), "reason": String(_end_pending.get("reason", "")),
		"roe_breach": bool(_end_pending.get("roe_breach", false)),
		"score": clampi(pct, 0, 100), "duration_s": t, "objectives": obs, "wrong_reports": wrong_reports,
		"fuel_used_kg": (_fuel_start - aircraft.fm.fuel_kg) if aircraft and _fuel_start >= 0.0 else 0.0,
		"casualties": civilian_casualties(), "timeline": timeline.duplicate(), "bda": bda_log.duplicate(true),
	}
	_stop_skip()
	ended.emit(result)


# ------------------------------------------------------------------- skip ---

## Time compression until something happens (an event fires, a radio call,
## an objective changes). For the slow stretches of a surveillance mission.
func skip() -> void:
	if skipping or not result.is_empty():
		return
	skipping = true
	_skip_restore = Engine.time_scale
	Engine.time_scale = max_skip_scale


func _stop_skip() -> void:
	if skipping:
		skipping = false
		Engine.time_scale = _skip_restore


## Objective lines for the panels: [text, state, progress].
func objective_lines() -> Array:
	var out: Array = []
	for o: Dictionary in objectives:
		if String(o.state) == "pending":
			continue
		out.append([String(o.text), String(o.state), float(o.progress), String(o.kind), bool(o.get("required", false))])
	return out
