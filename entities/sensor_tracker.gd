class_name SensorTracker
extends Node
## Video tracker (missions step 3): a gameplay abstraction of a contrast /
## correlation tracker. The crew tags the person or vehicle nearest the
## crosshair (V, or TRACK on the sensor strip); the tracker then keeps the
## GEO stare point on it.
##   - TRACK: the target is in the open and big enough for a lock (MIN_PX);
##   - a tracked person who gets into a car: the track moves to the car;
##   - COAST: out of sight (indoors, gone off the map, too few pixels, gimbal
##     limit): the stare point runs on along the last velocity for COAST_S,
##     and the track comes back if the target reappears;
##   - LOST after that.
## Identification (sim/identification.gd, Johnson criteria) is assessed every
## frame while tracking; holding a 50 % identification for ID_HOLD_S makes
## the target IDENTIFIED for this track (the crew's positive ID).

signal event(text: String, warn: bool)

const COAST_S := 4.0
const ID_HOLD_S := 3.0
const MIN_PX := 2.0                   ## pixels across the target below which the lock can't hold (estimate)
const TAG_PX := 40.0                  ## tag search radius around the crosshair, in pixels (at least 6 m)
const PERSON_LABEL := {"man_work": "MAN, DARK WORK CLOTHES", "man_casual_a": "MAN, CASUAL CLOTHES",
	"man_casual_b": "MAN, CASUAL CLOTHES", "man_old": "OLDER MAN", "woman_a": "WOMAN", "woman_b": "WOMAN"}
const PAINT_NAMES := ["WHITE", "SILVER", "BLACK", "RED", "BLUE", "BEIGE", "GREEN"]

var turret: Object                    ## SensorTurret (or a test stand-in: eye, slant, fov_deg, channel, at_limit, point_at)
var world: Node3D
var kind := ""                        ## "person" / "vehicle" / "" (no track)
var target_id := -1
var state := ""                       ## "TRACK", "COAST", ""
var coast := 0.0
var last_pos := Vector3.INF
var vel := Vector3.ZERO
var assess: Dictionary = {}           ## Identification.assess for the current view
var id_hold := 0.0
var identified := false
var best_level := ""
var number := 0                       ## T1, T2, ... per new track
var identified_kind := ""             ## what was identified ("person" / "vehicle") and its id:
var identified_id := -1               ## kept when the track moves from a person to his car


func active() -> bool:
	return state != ""


## Tag what is nearest the crosshair's ground point. Returns a log line.
func tag_at(p: Vector3) -> String:
	if p == Vector3.INF or turret == null:
		return "TRACK  NO GROUND UNDER THE CROSSHAIR"
	var pix: float = float(turret.slant) * deg_to_rad(float(turret.fov_deg)) / float(Identification.LINES[int(turret.channel)])
	var r := maxf(6.0, TAG_PX * pix)
	var best_d := r
	var best := ["", -1]
	var pm: PeopleManager = world.get("people")
	if pm:
		for q: Dictionary in pm.outdoors():
			var d := _flat(q.pos, p)
			if d < best_d:
				best_d = d
				best = ["person", int(q.id)]
	var tr: TrafficManager = world.get("traffic")
	if tr:
		for v: Dictionary in tr.vehicles:
			if bool(v.hidden) or not v.has("pos"):
				continue
			var d2 := _flat(v.pos, p) - float(v.len) * 0.3      # a car is big: favour it a little
			if d2 < best_d:
				best_d = d2
				best = ["vehicle", int(v.id)]
	if String(best[0]) == "":
		return "TRACK  NOTHING TO TRACK NEAR THE CROSSHAIR (%d M)" % roundi(r)
	_start(String(best[0]), int(best[1]))
	return "TRACK  T%d %s" % [number, "VEHICLE" if kind == "vehicle" else "PERSON"]


func drop() -> String:
	if state == "":
		return "TRACK  NONE"
	var n := number
	_clear()
	return "TRACK  T%d DROPPED" % n


func _start(k: String, id: int) -> void:
	kind = k
	target_id = id
	state = "TRACK"
	coast = 0.0
	number += 1
	identified = false
	identified_kind = ""
	identified_id = -1
	id_hold = 0.0
	best_level = ""
	last_pos = Vector3.INF
	vel = Vector3.ZERO


func _clear() -> void:
	kind = ""
	target_id = -1
	state = ""
	assess = {}


static func _flat(a: Vector3, b: Vector3) -> float:
	return Vector2(a.x - b.x, a.z - b.z).length()


## The tracked entity's record (person or vehicle Dictionary), or {}.
func target() -> Dictionary:
	if target_id < 0:
		return {}
	if kind == "person":
		var pm: PeopleManager = world.get("people")
		return pm.persons[target_id] if pm else {}
	var tr: TrafficManager = world.get("traffic")
	return tr.vehicles[target_id] if tr else {}


## Where the target is if the sensor can see it, else INF (the aim point:
## a person's chest, a vehicle's roof).
func _visible_pos() -> Vector3:
	var t := target()
	if t.is_empty():
		return Vector3.INF
	if kind == "person":
		if int(t.slot) < 0:
			return Vector3.INF               # indoors or in a car
		return (t.pos as Vector3) + Vector3(0, 1.0, 0)
	if bool(t.hidden) or not t.has("pos"):
		return Vector3.INF
	return (t.pos as Vector3) + Vector3(0, 1.2, 0)


func _process(delta: float) -> void:
	if state == "" or turret == null or delta <= 0.0:
		return
	var t := target()
	# A tracked person who got into a car: the box stays on the car.
	if kind == "person" and int(t.get("state", -1)) == PeopleManager.State.CAR and int(t.get("vehicle", -1)) >= 0:
		kind = "vehicle"
		target_id = int(t.vehicle)
		event.emit("TRACK  T%d NOW ON THE VEHICLE" % number, false)
		t = target()
	var p := _visible_pos()
	if p.is_finite():
		var slant: float = (turret.eye as Vector3).distance_to(p)
		assess = Identification.assess(kind, slant, turret.fov_deg, int(turret.channel))
		if float(assess.pixels) < MIN_PX or turret.at_limit:
			p = Vector3.INF
	if p.is_finite():
		if last_pos.is_finite():
			vel = vel.lerp((p - last_pos) / delta, clampf(delta * 4.0, 0.0, 1.0))
		last_pos = p
		if state == "COAST":
			event.emit("TRACK  T%d REACQUIRED" % number, false)
		state = "TRACK"
		coast = 0.0
		turret.point_at(p)
		var lv := Identification.level(assess)
		if _rank(lv) > _rank(best_level):
			best_level = lv
		if float(assess.identify) >= 0.5:
			id_hold += delta
			if id_hold >= ID_HOLD_S and not identified:
				identified = true
				identified_kind = kind
				identified_id = target_id
				event.emit("TRACK  T%d IDENTIFIED: %s" % [number, label()], false)
		else:
			id_hold = maxf(id_hold - delta * 0.5, 0.0)
		return
	# Out of sight: coast along the last velocity, then lose it.
	if state == "TRACK":
		state = "COAST"
		event.emit("TRACK  T%d COAST" % number, true)
	coast += delta
	if last_pos.is_finite():
		turret.point_at(last_pos + vel * coast)
	if coast >= COAST_S:
		event.emit("TRACK  T%d LOST" % number, true)
		_clear()


static func _rank(l: String) -> int:
	return ["", "DETECT", "RECOGNIZE", "IDENTIFY"].find(l)


## What the crew can say about the target at the best level reached so far.
func label() -> String:
	var t := target()
	if t.is_empty():
		return ""
	var lv := best_level
	if identified:
		lv = "IDENTIFY"
	if kind == "person":
		match lv:
			"IDENTIFY":
				return String(PERSON_LABEL.get(String(t.variant), "PERSON"))
			"RECOGNIZE":
				return "PERSON"
			_:
				return "OBJECT"
	match lv:
		"IDENTIFY":
			return "%s %s" % [_paint_name(t.paint), String(t.type).to_upper()]
		"RECOGNIZE":
			return String(t.type).to_upper()
		_:
			return "VEHICLE" if lv == "DETECT" else "OBJECT"


static func _paint_name(c: Color) -> String:
	var best := 0
	var bd := INF
	for i in VehicleKit.PAINTS.size():
		var pc: Color = VehicleKit.PAINTS[i][0]
		var d := Vector3(pc.r - c.r, pc.g - c.g, pc.b - c.b).length()
		if d < bd:
			bd = d
			best = i
	return PAINT_NAMES[best] if best < PAINT_NAMES.size() else ""


## For the mission director: is this the actor's person / vehicle, and
## identified?
func is_on(k: String, id: int) -> bool:
	return state != "" and kind == k and target_id == id
