class_name Weapons
extends RefCounted
## Weapon release and flight as GAMEPLAY ABSTRACTIONS (CLAUDE.md: never
## engineering-accurate ballistics, guidance, seekers or fuzing). Public
## facts used: the weapon types and their guidance families from the
## user's sources (Hellfire = laser missile, GBU-12 = laser bomb, GBU-38 =
## GPS bomb, GBU-49 = laser + GPS bomb). Every number here is an ESTIMATE
## chosen so engagements play believably: ranges of a few km, flight times
## of tens of seconds, metre-level misses when guided, large misses when not.
##
## Model: point mass with gravity, quadratic drag, an optional boost, and a
## lateral steering acceleration from proportional navigation (N = 3) toward
## the aim point, capped per weapon. Laser weapons steer to the designator
## spot while it exists and go unguided when it is lost; GPS weapons steer to
## the coordinates captured at release. A random aim error per round stands
## in for everything the abstraction leaves out.
## Engine-light (no Nodes): the GCS and the world read `rounds` and `impacts`.

const G := 9.80665

enum Guide { LASER, GPS, LASER_GPS }

## mass_kg: flying mass. cda: drag area (m^2). boost: [accel m/s^2, seconds].
## a_max: steering limit (m/s^2). sigma_m: random aim error (1-sigma, m).
## ld: lift-to-drag ratio of the steering: every m/s^2 of turn or of
## holding the glide costs 1/ld of it as extra drag (induced drag). This is
## what limits a glide bomb's reach (crude canard/tail kits glide poorly).
## min_range / max_range: release zone limits on slant range (m), checked
## together with a fly-out prediction. blast_m: radius used by the damage
## abstraction. All ESTIMATES.
const SPECS := {
	"HF": {"name": "AGM-114", "guide": Guide.LASER, "mass_kg": 49.0, "cda": 0.0075, "boost": [160.0, 2.6],
		"a_max": 200.0, "ld": 4.0, "sigma_m": 1.0, "min_range": 800.0, "max_range": 8000.0, "blast_m": 10.0},
	"GBU12": {"name": "GBU-12", "guide": Guide.LASER, "mass_kg": 230.0, "cda": 0.020, "boost": [0.0, 0.0],
		"a_max": 20.0, "ld": 1.6, "sigma_m": 3.0, "min_range": 1000.0, "max_range": 14000.0, "blast_m": 25.0},
	"GBU38": {"name": "GBU-38", "guide": Guide.GPS, "mass_kg": 253.0, "cda": 0.018, "boost": [0.0, 0.0],
		"a_max": 15.0, "ld": 1.4, "sigma_m": 5.0, "min_range": 1000.0, "max_range": 14000.0, "blast_m": 25.0},
	"GBU49": {"name": "GBU-49", "guide": Guide.LASER_GPS, "mass_kg": 240.0, "cda": 0.020, "boost": [0.0, 0.0],
		"a_max": 20.0, "ld": 1.4, "sigma_m": 3.0, "min_range": 1000.0, "max_range": 14000.0, "blast_m": 25.0},
}
const PN_GAIN := 3.0

## Which weapon a store type releases.
const STORE_WEAPON := {"HF2": "HF", "HF1": "HF", "GBU12": "GBU12", "GBU38": "GBU38", "GBU49": "GBU49"}


class Round:
	var kind := ""
	var spec: Dictionary
	var pos := Vector3.ZERO
	var vel := Vector3.ZERO
	var t := 0.0
	var coords := Vector3.INF      ## GPS aim point captured at release
	var last_spot := Vector3.INF   ## laser spot last seen
	var error := Vector3.ZERO      ## random aim error (horizontal)
	var guided := true             ## false once a laser weapon has lost the spot
	var done := false
	var impact := Vector3.INF
	var id := 0
	var station := -1              ## released from (0-based), for the displays
	## Weapon tracking (GCS map / video / SMS): the flown path every
	## TRAIL_DT s, the phase, and the guidance target this step.
	var trail := PackedVector3Array()
	var phase := "SEP"             ## SEP (separation), BOOST, GUIDED, BALLISTIC (laser lost / unguided)
	var aim_now := Vector3.INF


## Ejector push off the rack for bombs (BRU-type racks kick a store down
## and clear of the aircraft at a few m/s: ESTIMATE). Missiles leave the
## rail under their own motor.
const EJECT_MPS := 3.5
const TRAIL_DT := 0.25

var rounds: Array = []            ## Round in flight
var impacts: Array = []           ## {id, kind, pos, aim, miss_m, t} appended on impact
var master_arm := false
var rng := RandomNumberGenerator.new()
var _next_id := 1


func _init(seed_value: int = 0) -> void:
	if seed_value != 0:
		rng.seed = seed_value


## Can this round be released now? Returns {ok, reason, tof, miss}: a fast
## fly-out of an identical round (no random error) predicts whether it can
## reach the aim point. `spot` = designator spot (INF if not lasing),
## `coords` = GPS target (the SPI), `gh` = ground_height(x, z) callable.
func check_release(kind: String, pos: Vector3, vel: Vector3, spot: Vector3, coords: Vector3, gh: Callable) -> Dictionary:
	var job := check_begin(kind, pos, vel, spot, coords)
	while not job.done:
		check_step(job, gh, 1 << 30)
	return job.result


## The same check in slices (performance pass): a GBU-12 fly-out is ~600
## steps, ~6 ms of script, which the GCS ran 4 times a second. check_begin()
## does the quick tests; check_step() advances the fly-out by at most
## max_steps; job.done / job.result as check_release() would return.
func check_begin(kind: String, pos: Vector3, vel: Vector3, spot: Vector3, coords: Vector3) -> Dictionary:
	var fail := func(reason: String) -> Dictionary: return {"done": true, "result": {"ok": false, "reason": reason}}
	if not SPECS.has(kind):
		return fail.call("NO WEAPON")
	var s: Dictionary = SPECS[kind]
	if not master_arm:
		return fail.call("MASTER SAFE")
	var aim := _aim_point(s, spot, coords)
	if not aim.is_finite():
		return fail.call("NO SPOT" if s.guide == Guide.LASER else "NO TARGET")
	var slant := pos.distance_to(aim)
	if slant < s.min_range:
		return fail.call("TOO CLOSE")
	if slant > s.max_range:
		return fail.call("TOO FAR")
	var r := _make(kind, pos, vel, coords, false)
	r.last_spot = spot
	return {"done": false, "r": r, "t": 0.0, "aim": aim, "spot": spot, "result": {}}


## Where a round in flight will hit, as the crew would see it: the guidance
## target while it is guided (its random error is unknown to them), else a
## drag-free ballistic extrapolation to the ground (coarse, cheap).
func predict_impact(r: Round, gh: Callable) -> Vector3:
	if r.aim_now.is_finite():
		return Vector3(r.aim_now.x, gh.call(r.aim_now.x, r.aim_now.z), r.aim_now.z)
	var p := r.pos
	var v := r.vel
	for i in 400:
		v += Vector3(0, -G, 0) * 0.1
		p += v * 0.1
		if p.y <= float(gh.call(p.x, p.z)):
			return Vector3(p.x, gh.call(p.x, p.z), p.z)
	return Vector3.INF


func check_step(job: Dictionary, gh: Callable, max_steps: int) -> void:
	if job.done:
		return
	var r: Round = job.r
	var t: float = job.t
	var n := 0
	while not r.done and t < 120.0 and n < max_steps:
		_step_round(r, 0.05, job.spot, gh)
		t += 0.05
		n += 1
	job.t = t
	if not r.done and t < 120.0:
		return
	job.done = true
	r.trail.append(r.impact if r.impact.is_finite() else r.pos)
	if not r.done:
		job.result = {"ok": false, "reason": "NO IMPACT"}
		return
	var aim: Vector3 = job.aim
	var miss := Vector2(r.impact.x - aim.x, r.impact.z - aim.z).length()
	# The predicted path (the fly-out's trail) and impact go with the result,
	# for the map's release cue.
	if miss > 15.0:
		job.result = {"ok": false, "reason": "OUT OF ZONE", "tof": t, "miss": miss, "path": r.trail, "impact": r.impact}
	else:
		job.result = {"ok": true, "reason": "IN ZONE", "tof": t, "miss": miss, "path": r.trail, "impact": r.impact}


## Release a round (call check_release first). Returns it.
func release(kind: String, pos: Vector3, vel: Vector3, spot: Vector3, coords: Vector3) -> Round:
	var r := _make(kind, pos, vel, coords, true)
	r.last_spot = spot
	rounds.append(r)
	return r


func step(dt: float, spot: Vector3, gh: Callable) -> void:
	for r: Round in rounds:
		_step_round(r, dt, spot, gh)
		if r.done:
			var aim := _aim_point(r.spec, r.last_spot, r.coords)
			impacts.append({"id": r.id, "kind": r.kind, "pos": r.impact, "aim": aim, "t": r.t,
				"miss_m": Vector2(r.impact.x - aim.x, r.impact.z - aim.z).length() if aim.is_finite() else -1.0,
				"blast_m": float(r.spec.blast_m)})
	rounds = rounds.filter(func(x: Round) -> bool: return not x.done)


func _make(kind: String, pos: Vector3, vel: Vector3, coords: Vector3, random_error: bool) -> Round:
	var r := Round.new()
	r.kind = kind
	r.spec = SPECS[kind]
	# Separation: the round starts a little below the rail; a bomb is also
	# kicked down by the rack's ejector.
	r.pos = pos + Vector3(0, -1.5, 0)
	r.vel = vel
	if float((r.spec.boost as Array)[0]) <= 0.0:
		r.vel += Vector3(0, -EJECT_MPS, 0)
	r.trail.append(r.pos)
	r.coords = coords
	if random_error:
		var sg: float = r.spec.sigma_m
		r.error = Vector3(rng.randfn(0.0, sg), 0.0, rng.randfn(0.0, sg))
		r.id = _next_id
		_next_id += 1
	return r


func _aim_point(s: Dictionary, spot: Vector3, coords: Vector3) -> Vector3:
	match int(s.guide):
		Guide.LASER: return spot
		Guide.GPS: return coords
		_: return spot if spot.is_finite() else coords


func _step_round(r: Round, dt: float, spot: Vector3, gh: Callable) -> void:
	if r.done:
		return
	var s := r.spec
	# Guidance target. A laser weapon needs the spot every step; without it,
	# it flies on unguided (the classic miss when the operator stops lasing).
	var aim := Vector3.INF
	match int(s.guide):
		Guide.LASER:
			if spot.is_finite():
				r.last_spot = spot
				aim = spot
			else:
				r.guided = false
		Guide.GPS:
			aim = r.coords
		Guide.LASER_GPS:
			aim = spot if spot.is_finite() else r.coords
			if spot.is_finite():
				r.last_spot = spot
	var acc := Vector3(0, -G, 0)
	var speed := r.vel.length()
	# Drag: rho from the ISA model would be more exact; a fixed sea-level-ish
	# density keeps it simple and is part of the abstraction.
	var rho := 1.0
	acc += -r.vel * speed * (0.5 * rho * float(s.cda) / float(s.mass_kg))
	var boost: Array = s.boost
	if r.t < float(boost[1]) and speed > 1.0:
		acc += r.vel / speed * float(boost[0])
	if aim.is_finite() and speed > 1.0:
		var tgt := aim + r.error
		var los := tgt - r.pos
		var dist := los.length()
		if dist > 1.0:
			var los_hat := los / dist
			# 3-D proportional navigation for a stationary target.
			var rel_v := -r.vel
			var omega := los.cross(rel_v) / (dist * dist)
			var vc := -rel_v.dot(los_hat)
			var a_cmd := PN_GAIN * vc * omega.cross(los_hat)
			var v_hat := r.vel / speed
			# PN diverges when the round starts out flying away from the line
			# of sight (a target abeam of an orbiting aircraft): turn toward
			# it at the steering limit first, then let PN take over.
			# (Powered rounds only: a bomb released level always starts with a
			# steep line of sight, and hard turns would only bleed its energy.)
			if float((s.boost as Array)[0]) > 0.0 and v_hat.dot(los_hat) < cos(deg_to_rad(25.0)):
				var turn := los_hat - v_hat * v_hat.dot(los_hat)
				if turn.length() > 1e-4:
					a_cmd = turn.normalized() * float(s.a_max)
			# Powered missiles hold their line against gravity; bombs don't (a
			# falling bomb that fought gravity would float and bleed speed).
			if float((s.boost as Array)[0]) > 0.0:
				a_cmd += Vector3(0, G, 0) - v_hat * v_hat.y * G
			a_cmd -= v_hat * a_cmd.dot(v_hat)        # steering is lateral only
			var amax: float = s.a_max
			if a_cmd.length() > amax:
				a_cmd = a_cmd.normalized() * amax
			acc += a_cmd - v_hat * (a_cmd.length() / float(s.ld))
	var prev := r.pos
	r.vel += acc * dt
	r.pos += r.vel * dt
	r.t += dt
	r.aim_now = aim
	if r.t < 0.6:
		r.phase = "SEP"
	elif r.t < float(boost[1]):
		r.phase = "BOOST"
	elif aim.is_finite():
		r.phase = "GUIDED"
	else:
		r.phase = "BALLISTIC"
	if int(r.t / TRAIL_DT) != int((r.t - dt) / TRAIL_DT):
		r.trail.append(r.pos)
	var ground: float = gh.call(r.pos.x, r.pos.z)
	if r.pos.y <= ground:
		# Interpolate to the ground crossing.
		var g0: float = gh.call(prev.x, prev.z)
		var h0 := prev.y - g0
		var h1 := r.pos.y - ground
		var f := h0 / maxf(h0 - h1, 1e-6)
		r.impact = prev.lerp(r.pos, clampf(f, 0.0, 1.0))
		r.impact.y = gh.call(r.impact.x, r.impact.z)
		r.done = true
