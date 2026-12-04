class_name Autopilot
extends RefCounted
## Cascaded autopilot, the way the real aircraft is mostly flown.
##
## Outer loops pick targets (course, altitude, airspeed) from the mode:
##   HOLD      - hold the current course / altitude / speed targets
##   ORBIT     - fly a circle over a ground point (wind-corrected)
##   WAYPOINT  - follow a route with cross-track correction
## Inner loops turn targets into surface commands:
##   altitude -> vertical speed -> pitch -> elevator
##   course   -> bank -> aileron,  sideslip + yaw rate -> rudder
##   airspeed -> throttle
## MANUAL leaves elevator/aileron/throttle to the pilot; the yaw damper
## stays on, as stability augmentation would on the real aircraft.

enum Mode { MANUAL, HOLD, ORBIT, WAYPOINT }
const MODE_NAMES := ["MANUAL", "HOLD", "ORBIT", "WAYPOINT"]
const G := 9.80665

var mode := Mode.HOLD
## Pilot pedal input, only used in MANUAL (-1..1).
var pilot_rudder := 0.0

# ---- Targets -----------------------------------------------------------
var target_alt := 4572.0           ## m MSL
var target_ias := 75.0             ## m/s
var target_course := 0.0           ## rad, ground track
var orbit_center := Vector2.ZERO   ## (east, north) m
var orbit_radius := 2000.0         ## m
var orbit_dir := 1                 ## +1 clockwise (right turns), -1 anticlockwise
var waypoints: Array[Vector3] = [] ## (east, altitude, north)
var wp_index := 0
var _wp_from := Vector2.ZERO

# ---- Limits --------------------------------------------------------------
var max_bank := deg_to_rad(25.0)
var max_climb := 5.0               ## m/s
var max_descent := 7.5             ## m/s
var max_pitch := deg_to_rad(15.0)
var min_pitch := deg_to_rad(-12.0)
var alpha_margin_deg := 3.0        ## keep this far below the stall
## Below this, the bank needed for an orbit would exceed max_bank. Uses the
## current ground speed plus a margin for wind, so recompute on engagement.
var min_orbit_bank_fraction := 0.8
var course_gain := 0.12            ## commanded turn rate per rad of course error (1/s)
var l1_period := 45.0              ## s, L1 guidance period (sized for a ~2.5 km turn radius)
var l1_damping := 0.9

# ---- Status for HUD / tests -----------------------------------------------
var orbit_error := 0.0             ## m, distance from the orbit circle
var cross_track := 0.0             ## m, right of route = positive
var bank_target := 0.0
var pitch_target := 0.0
var vs_target := 0.0
var alpha_protect_active := false

# ---- Loops ------------------------------------------------------------------
var _speed := PID.new(0.08, 0.02, 0.0, 1.0, 0.0, 1.0)
var _vs := PID.new(0.02, 0.006, 0.0, 0.12, -0.25, 0.25)
var _pitch := PID.new(2.2, 0.8, 1.6, 0.6)
var _roll := PID.new(2.4, 0.15, 2.0, 0.2)
var _alpha_filtered := 0.0


static func course_from(v: Vector2) -> float:
	# v = (east, north)
	return fposmod(atan2(v.x, v.y), TAU)


static func east_north(pos: Vector3) -> Vector2:
	return Vector2(pos.x, -pos.z)


## Switch mode with bumpless transfer from whatever was flying before.
func engage(new_mode: Mode, fm: FlightModel) -> void:
	var was_manual := mode == Mode.MANUAL
	mode = new_mode
	if new_mode == Mode.MANUAL:
		return
	if was_manual or new_mode == Mode.HOLD:
		target_alt = fm.position.y
		target_course = fm.course()
		target_ias = fm.ias
	_speed.preload_output(fm.cmd_throttle)
	_pitch.preload_output(fm.elevator)
	_roll.reset()
	_vs.reset()
	_alpha_filtered = fm.alpha
	if new_mode == Mode.WAYPOINT:
		_wp_from = east_north(fm.position)
		wp_index = clampi(wp_index, 0, maxi(waypoints.size() - 1, 0))


## Sets up an orbit so the aircraft is already on the circle: the centre is
## placed abeam, on the side of the turn.
func orbit_here(fm: FlightModel, radius: float, direction: int) -> void:
	orbit_radius = maxf(radius, min_orbit_radius(fm))
	orbit_dir = direction
	var crs := fm.course()
	var right := Vector2(cos(crs), -sin(crs))  # (east, north) of right-hand side
	orbit_center = east_north(fm.position) + right * radius * float(direction)
	engage(Mode.ORBIT, fm)


## Smallest orbit flyable within the bank limit. Ground speed peaks downwind,
## so assume TAS + 15 m/s of wind; real crews size orbits the same way.
func min_orbit_radius(fm: FlightModel) -> float:
	var v := fm.tas + 15.0
	return ceilf(v * v / (G * tan(max_bank * min_orbit_bank_fraction)) / 100.0) * 100.0


func update(fm: FlightModel, dt: float) -> void:
	if fm.crashed:
		return
	var pos2 := east_north(fm.position)
	var vg := maxf(fm.ground_speed(), 5.0)
	var bank_ff := 0.0

	match mode:
		Mode.ORBIT:
			var rel := pos2 - orbit_center
			var d := maxf(rel.length(), 1.0)
			orbit_error = d - orbit_radius
			var bearing_from_center := course_from(rel)
			var correction := atan(2.0 * orbit_error / orbit_radius)
			target_course = fposmod(bearing_from_center + float(orbit_dir) * (PI * 0.5 + correction), TAU)
			var on_circle := clampf(1.0 - absf(orbit_error) / orbit_radius, 0.0, 1.0)
			bank_ff = float(orbit_dir) * atan(vg * vg / (G * orbit_radius)) * on_circle
	var l1_bank := NAN
	if mode == Mode.WAYPOINT:
		l1_bank = _update_route(pos2, Vector2(fm.velocity.x, -fm.velocity.z), vg)

	if mode != Mode.MANUAL:
		if not is_nan(l1_bank):
			bank_target = clampf(l1_bank, -max_bank, max_bank)
		else:
			# Lateral: course -> bank. Nonlinear P on course error, plus feed-forward.
			var crs_err := wrapf(target_course - fm.course(), -PI, PI)
			var bank_fb := atan(course_gain * crs_err * vg / G)
			bank_target = clampf(bank_ff + bank_fb, -max_bank, max_bank)
		fm.cmd_aileron = _roll.update(bank_target - fm.bank(), dt, fm.rates_aero.x)

		# Vertical: altitude -> VS -> pitch -> elevator.
		# Speed protection: climb rate is traded away as airspeed decays below
		# target, so a big climb command can never pull the aircraft into a stall.
		var speed_margin := clampf((fm.ias - (target_ias - 8.0)) / 6.0, 0.0, 1.0)
		var climb_limit := maxf(max_climb * speed_margin, 0.0)
		vs_target = clampf(0.08 * (target_alt - fm.position.y), -max_descent, climb_limit)
		if fm.ias < target_ias - 8.0:
			vs_target = minf(vs_target, -1.0 * (target_ias - 8.0 - fm.ias))
		_alpha_filtered = lerpf(_alpha_filtered, fm.alpha, 1.0 - exp(-dt / 2.0))
		var gamma := asin(clampf(vs_target / maxf(fm.tas, 1.0), -0.5, 0.5))
		var vs_trim := _vs.update(vs_target - fm.vertical_speed(), dt)
		pitch_target = clampf(gamma + _alpha_filtered + vs_trim, min_pitch, max_pitch)
		# Angle-of-attack protection: never command a pitch that would put the
		# wing past alpha_limit (pitch = flight path angle + alpha).
		var alpha_limit := deg_to_rad(fm.p.alpha_stall_deg - alpha_margin_deg)
		var flight_path := fm.pitch() - fm.alpha
		alpha_protect_active = pitch_target > flight_path + alpha_limit
		if alpha_protect_active:
			pitch_target = flight_path + alpha_limit
		fm.cmd_elevator = _pitch.update(pitch_target - fm.pitch(), dt, fm.rates_aero.y)
		if fm.alpha > alpha_limit:
			# Hard backstop while recovering from a stall: unload proportionally.
			fm.cmd_elevator = minf(fm.cmd_elevator, fm.elevator - 4.0 * (fm.alpha - alpha_limit))

		# Speed -> throttle.
		fm.cmd_throttle = _speed.update(target_ias - fm.ias, dt)

	# Yaw damper / turn coordinator: always on. In MANUAL the pilot's pedal
	# input is added on top.
	var r_coord := G * sin(fm.bank()) / maxf(fm.tas, 20.0)
	var pedal := pilot_rudder if mode == Mode.MANUAL else 0.0
	fm.cmd_rudder = clampf(pedal + 3.0 * fm.beta - 1.5 * (fm.rates_aero.z - r_coord), -1.0, 1.0)


## L1 guidance (Park, Deyst & How, 2004): steer toward a reference point on
## the path one L1 distance away. Lateral accel = 2 V^2 sin(eta) / L1. Tracks
## straight legs and the turns between them cleanly, wind included.
## Returns the bank command, or NAN when there is no route.
func _update_route(pos2: Vector2, vel2: Vector2, vg: float) -> float:
	if waypoints.is_empty():
		return NAN
	var target := waypoints[wp_index]
	var b := Vector2(target.x, -target.z)
	var seg := b - _wp_from
	var seg_len := maxf(seg.length(), 1.0)
	var dir := seg / seg_len
	var rel := pos2 - _wp_from
	cross_track = -(dir.x * rel.y - dir.y * rel.x)
	var along := rel.dot(dir)
	var remaining := seg_len - along
	target_alt = target.y
	var path_course := course_from(dir)
	target_course = path_course

	# Nu = intercept angle from cross-track (capped at 45 deg) plus the angle
	# between ground velocity and the path. Positive lateral accel = turn right.
	var l1 := l1_period * l1_damping * vg / PI
	var chi := wrapf(atan2(vel2.x, vel2.y) - path_course, -PI, PI)
	var nu := -(asin(clampf(cross_track / l1, -0.7071, 0.7071)) + chi)
	nu = clampf(nu, -PI * 0.5, PI * 0.5)
	var lat_accel := 4.0 * l1_damping * l1_damping * vg * vg / l1 * sin(nu)
	var bank_cmd := atan(lat_accel / G)

	# Turn anticipation: switch R*tan(dPsi/2) before the waypoint so the
	# aircraft rolls out on the next leg instead of overshooting it.
	var next := waypoints[(wp_index + 1) % waypoints.size()]
	var next_dir := Vector2(next.x, -next.z) - b
	var turn_angle := absf(wrapf(course_from(next_dir) - path_course, -PI, PI)) if next_dir.length() > 1.0 else 0.0
	var turn_radius := vg * vg / (G * tan(max_bank * 0.9))
	var lead := clampf(turn_radius * tan(minf(turn_angle, 2.6) * 0.5), 150.0, 4000.0)
	if remaining < lead:
		_wp_from = b
		wp_index = (wp_index + 1) % waypoints.size()
	return bank_cmd


func mode_name() -> String:
	return MODE_NAMES[mode]
