class_name FlightModel
extends RefCounted
## Six-degree-of-freedom rigid-body flight model for a fixed-wing aircraft.
##
## Frames
##   World  : Godot axes. X = east, Y = up, -Z = north. Origin = map centre.
##   Body   : Godot node axes. X = right wing, Y = up, -Z = nose.
##   Aero   : classic flight-dynamics body axes. x = nose, y = right, z = down.
## Aerodynamics are computed in aero axes (so the textbook equations and
## signs apply unchanged) and converted with to_aero()/from_aero().
##
## Engine-independent: no Nodes, no rendering. Drive it with step().

const G := 9.80665

var p: AircraftParams
var atmosphere := Atmosphere.new()

# ---- State --------------------------------------------------------------
var position := Vector3.ZERO      ## world, m (Y = altitude MSL)
var velocity := Vector3.ZERO      ## world, m/s, relative to the ground
var basis := Basis.IDENTITY       ## body -> world rotation
var omega := Vector3.ZERO         ## body angular rate, Godot body axes, rad/s
var fuel_kg := 0.0
## External stores (sim/stores.gd). Clean by default, so the baseline tests
## fly the clean aircraft; the scene loads a preset (Aircraft.loadout).
var stores := Stores.new()

# ---- Commands (normalised; written by the pilot or the autopilot) --------
var cmd_elevator := 0.0           ## +1 full nose-up
var cmd_aileron := 0.0            ## +1 full right roll
var cmd_rudder := 0.0             ## +1 full nose-right
var cmd_throttle := 0.0           ## 0..1

# ---- Actuator state ------------------------------------------------------
var elevator := 0.0
var aileron := 0.0
var rudder := 0.0
var power_fraction := 0.0         ## engine spool, 0..1

# ---- Derived outputs (for autopilot, HUD and telemetry) -------------------
var alpha := 0.0                  ## angle of attack, rad
var beta := 0.0                   ## sideslip, rad (+ = wind from the right)
var tas := 0.0                    ## true airspeed, m/s
var ias := 0.0                    ## indicated (equivalent) airspeed, m/s
var mach := 0.0
var qbar := 0.0                   ## dynamic pressure, Pa
var load_factor := 1.0            ## g
var thrust := 0.0                 ## N
var shaft_power := 0.0            ## W
var fuel_flow := 0.0              ## kg/s
var stall_amount := 0.0           ## 0 = attached flow, 1 = fully stalled
var rates_aero := Vector3.ZERO    ## p, q, r in aero axes, rad/s
var on_ground := false
var crashed := false
var crash_reason := ""


func _init(params: AircraftParams) -> void:
	p = params
	fuel_kg = p.fuel_initial_kg


# ---- Frame helpers ---------------------------------------------------------
static func to_aero(v: Vector3) -> Vector3:
	return Vector3(-v.z, v.x, -v.y)


static func from_aero(a: Vector3) -> Vector3:
	return Vector3(a.y, -a.z, -a.x)


func mass() -> float:
	return p.empty_mass_kg + p.payload_kg + stores.mass_kg() + fuel_kg


## Usable fuel capacity: internal tanks plus any ER pods.
func fuel_capacity() -> float:
	return p.fuel_capacity_kg + stores.fuel_capacity_kg()


## Most fuel that can be loaded with the current stores without exceeding the
## max take-off mass (Stores.MTOW_KG). Full stores and full fuel don't both fit.
func max_fuel_at_mtow() -> float:
	return clampf(Stores.MTOW_KG - p.empty_mass_kg - p.payload_kg - stores.mass_kg(), 0.0, fuel_capacity())


## Parasite drag coefficient including stores (drag area folded into wing area).
func cd0_total() -> float:
	return p.cd0 + stores.drag_area() / p.wing_area


func forward() -> Vector3:
	return -basis.z


func pitch() -> float:
	return asin(clampf(forward().y, -1.0, 1.0))


func bank() -> float:
	return atan2(-basis.x.y, basis.y.y)


## Compass heading of the nose, rad, 0 = north, clockwise.
func heading() -> float:
	var f := forward()
	return fposmod(atan2(f.x, -f.z), TAU)


## Ground track, rad, 0 = north, clockwise.
func course() -> float:
	return fposmod(atan2(velocity.x, -velocity.z), TAU)


func ground_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()


func vertical_speed() -> float:
	return velocity.y


## Steady, wings-level flight at altitude `alt_m` and true airspeed `tas_ms`
## for a given mass (lift = weight, pitch moment = 0, thrust = drag), without
## touching this model's state. The same equations the integrator uses, so
## point performance (top speed, ceiling, endurance) computed from it agrees
## with what the aircraft actually does. Returns alpha (rad), elevator
## deflection (rad), drag (N), shaft power required and available (W) and
## the fuel flow (kg/s) at the required power.
func level_performance(alt_m: float, tas_ms: float, mass_kg: float) -> Dictionary:
	var atm := Atmosphere.new()
	atm.isa_deviation_k = atmosphere.isa_deviation_k
	atm.update(alt_m)
	var v := tas_ms
	var q := 0.5 * atm.density * v * v
	var weight := mass_kg * G
	var a := 0.0
	var de := 0.0
	for _i in 4:
		var cl_needed := weight * cos(a) / (q * p.wing_area)
		a = (cl_needed - p.cl0 - p.cl_de * de) / p.cl_alpha
		de = -(p.cm0 + p.cm_alpha * a) / p.cm_de
	var cl := p.cl0 + p.cl_alpha * a + p.cl_de * de
	var drag := q * p.wing_area * (cd0_total() + p.k_induced() * cl * cl + p.cd_control * absf(de))
	var power_needed := drag * v / p.prop_efficiency
	var power_avail := p.max_power_w * pow(atm.sigma, p.power_lapse_exponent)
	# The fixed-point iteration only converges where the linear lift curve can
	# carry the weight. When the needed CL is beyond the stall it diverges into
	# nonsense (negative alpha, near-zero drag), so flag the solution.
	var cl_check := weight * cos(a) / (q * p.wing_area)
	var valid := a > -0.1 and a < deg_to_rad(p.alpha_stall_deg) and absf(cl - cl_check) < 0.01 * maxf(cl_check, 0.1)
	return {"alpha": a, "de": de, "drag": drag, "power_needed": power_needed, "power_avail": power_avail,
		"fuel_flow": power_needed * p.sfc_kg_per_j + p.idle_fuel_flow_kg_s, "sigma": atm.sigma, "valid": valid}


## Places the aircraft in steady, wings-level flight. Used for spawning,
## resets and tests.
func trim_level(pos: Vector3, ias_ms: float, heading_rad: float) -> void:
	position = pos
	crashed = false
	crash_reason = ""
	on_ground = false
	atmosphere.update(pos.y)
	var v := ias_ms / sqrt(atmosphere.sigma)
	var sol := level_performance(pos.y, v, mass())
	var a: float = sol.alpha
	var de: float = sol.de
	var power_needed: float = sol.power_needed
	var power_avail: float = sol.power_avail

	basis = Basis.from_euler(Vector3(a, -heading_rad, 0.0))
	velocity = Vector3(sin(heading_rad), 0.0, -cos(heading_rad)) * v
	omega = Vector3.ZERO
	elevator = de / deg_to_rad(p.elevator_max_deg)
	aileron = 0.0
	rudder = 0.0
	cmd_elevator = elevator
	cmd_aileron = 0.0
	cmd_rudder = 0.0
	power_fraction = clampf(power_needed / power_avail, 0.0, 1.0)
	cmd_throttle = power_fraction
	_compute_air_data(Vector3.ZERO)


func _compute_air_data(wind: Vector3) -> Vector3:
	atmosphere.update(position.y)
	var vb := to_aero(basis.transposed() * (velocity - wind))
	tas = maxf(vb.length(), 0.1)
	alpha = atan2(vb.z, vb.x)
	beta = asin(clampf(vb.y / tas, -1.0, 1.0))
	ias = tas * sqrt(atmosphere.sigma)
	mach = tas / atmosphere.speed_of_sound
	qbar = 0.5 * atmosphere.density * tas * tas
	return vb


## Advance the simulation by dt seconds. Keep dt <= ~1/120 s.
## wind: world-frame wind at the aircraft. ground_height: terrain height below.
## gust_rates: rotational turbulence in aero axes (see WindModel.gust_rates).
func step(dt: float, wind: Vector3, ground_height: float, gust_rates: Vector3 = Vector3.ZERO) -> void:
	if crashed:
		return
	_update_actuators(dt)
	var vb := _compute_air_data(wind)
	rates_aero = to_aero(omega)
	# Damping acts on rotation relative to the (gusting) air mass.
	var pr := rates_aero.x - gust_rates.x
	var qr := rates_aero.y - gust_rates.y
	var rr := rates_aero.z - gust_rates.z

	# Non-dimensional rates. The speed floor stops them exploding when slow.
	var two_v := 2.0 * maxf(tas, 15.0)
	var p_hat := pr * p.span / two_v
	var q_hat := qr * p.chord / two_v
	var r_hat := rr * p.span / two_v
	var de := elevator * deg_to_rad(p.elevator_max_deg)
	var da := aileron * deg_to_rad(p.aileron_max_deg)
	var dr := rudder * deg_to_rad(p.rudder_max_deg)

	# --- Lift and drag with a stall break -----------------------------------
	# Below the stall: linear lift curve + induced drag. Beyond it: blend to a
	# flat-plate model (lift collapses, drag soars), plus a nose-down moment.
	var a := alpha
	var w := deg_to_rad(p.stall_sharpness_deg)
	var s_pos := 1.0 / (1.0 + exp(-(a - deg_to_rad(p.alpha_stall_deg)) / w))
	var s_neg := 1.0 / (1.0 + exp(-(deg_to_rad(p.alpha_stall_neg_deg) - a) / w))
	stall_amount = maxf(s_pos, s_neg)
	var cl_attached := p.cl0 + p.cl_alpha * a
	var cl_flat := 1.8 * sin(a) * cos(a)
	var cd0 := cd0_total()
	var cd_attached := cd0 + p.k_induced() * cl_attached * cl_attached
	var cd_flat := cd0 + 1.8 * sin(a) * sin(a)

	var cl := lerpf(cl_attached, cl_flat, stall_amount) + p.cl_q * q_hat + p.cl_de * de
	var cd := lerpf(cd_attached, cd_flat, stall_amount) + p.cd_beta * beta * beta \
		+ p.cd_control * (absf(de) + absf(da) + absf(dr))
	var cy := p.cy_beta * beta + p.cy_dr * dr
	var c_roll := p.cl_beta * beta + p.cl_p * p_hat + p.cl_r * r_hat + p.cl_da * da + p.cl_dr * dr
	var c_pitch := p.cm0 + p.cm_alpha * a + p.cm_q * q_hat + p.cm_de * de - p.cm_stall_break * stall_amount
	var c_yaw := p.cn_beta * beta + p.cn_r * r_hat + p.cn_p * p_hat + p.cn_da * da + p.cn_dr * dr

	# --- Forces in aero axes --------------------------------------------------
	var v_hat := vb / tas
	var lift_dir := Vector3(0.0, 1.0, 0.0).cross(v_hat)
	if lift_dir.length_squared() < 1e-8:
		lift_dir = Vector3(0.0, 0.0, -1.0)
	lift_dir = lift_dir.normalized()
	var qs := qbar * p.wing_area
	var f_aero := (lift_dir * cl - v_hat * cd) * qs + Vector3(0.0, cy * qs, 0.0)

	# --- Propulsion: turboprop, power lapses with density ---------------------
	var power_avail := p.max_power_w * pow(atmosphere.sigma, p.power_lapse_exponent)
	if fuel_kg <= 0.0:
		power_avail = 0.0
	shaft_power = power_avail * power_fraction
	thrust = minf(p.prop_efficiency * shaft_power / maxf(tas, 1.0), p.static_thrust_per_w * shaft_power)
	fuel_flow = (shaft_power * p.sfc_kg_per_j + p.idle_fuel_flow_kg_s) if fuel_kg > 0.0 else 0.0
	fuel_kg = maxf(fuel_kg - fuel_flow * dt, 0.0)

	f_aero.x += thrust
	var m := mass()
	load_factor = -f_aero.z / (m * G)
	var moments := Vector3(qs * p.span * c_roll, qs * p.chord * c_pitch, qs * p.span * c_yaw)
	moments += _stores_moment(f_aero, m, v_hat)

	# --- Integrate (semi-implicit Euler, small fixed dt) ------------------------
	var acc := (basis * from_aero(f_aero)) / m + Vector3(0.0, -G, 0.0)
	velocity += acc * dt
	position += velocity * dt

	var inertia := Vector3(p.ixx, p.iyy, p.izz) + stores.inertia_add()
	var w_aero := rates_aero
	var w_dot := (moments - w_aero.cross(w_aero * inertia)) / inertia
	w_aero += w_dot * dt
	omega = from_aero(w_aero)
	var angle := omega.length() * dt
	if angle > 1e-9:
		basis = (basis * Basis(omega.normalized(), angle)).orthonormalized()

	_handle_ground(ground_height)


## Moments from carrying stores off the centreline, about the true CG.
## Only the lateral CG shift is modelled (fore/aft would change pitch trim and
## is small at these masses). The aerodynamic and thrust forces act at the
## body origin, which sits -x_cg from the CG; store drag acts at each store.
## Example: one GBU-12 on STA 5 shifts the CG ~0.1 m right and the autopilot
## holds the wings level with ~10 % left aileron.
func _stores_moment(f_aero: Vector3, m: float, v_hat: Vector3) -> Vector3:
	if stores.mass_kg() <= 0.0:
		return Vector3.ZERO
	var x_cg := stores.lateral_moment() / m
	var r_cg := to_aero(Vector3(x_cg, 0.0, 0.0))
	var mom := (-r_cg).cross(f_aero)
	# Store drag is already in f_aero (via cd0_total), i.e. applied at the
	# origin. Each store's drag really acts at the store, which adds
	# sum(r_i x D_i) = drag_arm x (-v_hat q).
	mom += stores.drag_arm().cross(-v_hat * qbar)
	return mom


func _update_actuators(dt: float) -> void:
	var r := p.surface_rate * dt
	elevator = move_toward(elevator, clampf(cmd_elevator, -1.0, 1.0), r)
	aileron = move_toward(aileron, clampf(cmd_aileron, -1.0, 1.0), r)
	rudder = move_toward(rudder, clampf(cmd_rudder, -1.0, 1.0), r)
	var k := 1.0 - exp(-dt / p.engine_time_constant)
	power_fraction += (clampf(cmd_throttle, 0.0, 1.0) - power_fraction) * k


## Phase 1 starts airborne, so the ground is a crash check plus a simple
## rolling contact. Proper landing gear comes with take-off/landing work.
func _handle_ground(ground_height: float) -> void:
	var floor_y := ground_height + p.gear_height
	if position.y >= floor_y:
		on_ground = false
		return
	var sink := -velocity.y
	if sink > p.max_touchdown_sink:
		_crash("impact %.1f m/s vertical" % sink)
		return
	if absf(bank()) > deg_to_rad(15.0):
		_crash("wingtip strike")
		return
	if pitch() < deg_to_rad(-5.0):
		_crash("nose-first impact")
		return
	on_ground = true
	position.y = floor_y
	velocity.y = maxf(velocity.y, 0.0)


func _crash(reason: String) -> void:
	crashed = true
	crash_reason = reason
	velocity = Vector3.ZERO
	omega = Vector3.ZERO
	thrust = 0.0
	shaft_power = 0.0
	fuel_flow = 0.0
