class_name Aircraft
extends Node3D
## Scene-side wrapper: owns a FlightModel + Autopilot, steps them at a fixed
## sub-rate inside _physics_process, and moves this node to match.
## Everything visual (mesh, cameras) hangs off this node.

signal crashed(reason: String)

@export var params: AircraftParams
@export var spawn_position := Vector3(0.0, 4572.0, 6000.0)
@export var spawn_ias := 65.0
@export var spawn_heading_deg := 0.0
## Simulation substep rate. 240 Hz keeps the integrator well-behaved even at
## high time compression.
@export var sim_rate := 240.0
## Stores preset loaded at every reset (Stores.PRESETS). Default 4 Hellfires,
## which is what the user's CAD model carries. The flight tests build their
## own clean FlightModel, so this does not move the baselines.
@export var loadout := "hf4"

var fm: FlightModel
var ap := Autopilot.new()
var wind := WindModel.new()
var wind_now := Vector3.ZERO
## Returns terrain height (m) at world (x, z). Set by the world.
var ground_height_func: Callable = func(_x: float, _z: float) -> float: return 0.0

# Manual-mode pilot inputs (-1..1, throttle 0..1)
var pilot_pitch := 0.0
var pilot_roll := 0.0
var pilot_yaw := 0.0
var pilot_throttle := 0.6

var _crash_reported := false


func _ready() -> void:
	if params == null:
		params = AircraftParams.mq9()
	wind.set_layered(250.0, 4.0, 12.0)
	reset()


func reset() -> void:
	fm = FlightModel.new(params)
	var err := fm.stores.load_preset(loadout)
	if err != "":
		push_warning("loadout: " + err)
	# Mid-mission fuel (params.fuel_initial_kg, plus any pod fuel), never
	# more than the max take-off mass allows with these stores.
	fm.fuel_kg = minf(params.fuel_initial_kg + fm.stores.fuel_capacity_kg(), fm.max_fuel_at_mtow())
	fm.trim_level(spawn_position, spawn_ias, deg_to_rad(spawn_heading_deg))
	ap.mode = Autopilot.Mode.HOLD
	ap.engage(Autopilot.Mode.HOLD, fm)
	pilot_throttle = fm.cmd_throttle
	_crash_reported = false
	_sync_transform()
	reset_physics_interpolation()


func _physics_process(delta: float) -> void:
	if fm.crashed:
		return
	var n := maxi(1, ceili(delta * sim_rate - 0.001))
	var h := delta / n
	for _i in n:
		var gh: float = ground_height_func.call(fm.position.x, fm.position.z)
		wind_now = wind.sample(fm.position.y - gh, fm.tas, h)
		if ap.mode == Autopilot.Mode.MANUAL:
			fm.cmd_elevator = pilot_pitch
			fm.cmd_aileron = pilot_roll
			fm.cmd_throttle = pilot_throttle
			ap.pilot_rudder = pilot_yaw
		ap.update(fm, h)
		fm.step(h, wind_now, gh, wind.gust_rates)
		if fm.crashed:
			break
	_sync_transform()
	if fm.crashed and not _crash_reported:
		_crash_reported = true
		crashed.emit(fm.crash_reason)


func _sync_transform() -> void:
	global_transform = Transform3D(fm.basis, fm.position)


func set_mode(mode: Autopilot.Mode) -> void:
	if mode == Autopilot.Mode.MANUAL:
		pilot_throttle = fm.cmd_throttle
		pilot_pitch = 0.0
		pilot_roll = 0.0
	ap.engage(mode, fm)


func agl() -> float:
	return fm.position.y - float(ground_height_func.call(fm.position.x, fm.position.z))


## Flat snapshot for telemetry graphs and the HUD. Display units.
func telemetry() -> Dictionary:
	return {
		"alt_ft": fm.position.y / 0.3048,
		"agl_ft": agl() / 0.3048,
		"ias_kt": fm.ias / 0.514444,
		"tas_kt": fm.tas / 0.514444,
		"gs_kt": fm.ground_speed() / 0.514444,
		"vs_fpm": fm.vertical_speed() / 0.3048 * 60.0,
		"pitch_deg": rad_to_deg(fm.pitch()),
		"bank_deg": rad_to_deg(fm.bank()),
		"hdg_deg": rad_to_deg(fm.heading()),
		"crs_deg": rad_to_deg(fm.course()),
		"aoa_deg": rad_to_deg(fm.alpha),
		"beta_deg": rad_to_deg(fm.beta),
		"g": fm.load_factor,
		"thr_pct": fm.power_fraction * 100.0,
		"power_kw": fm.shaft_power / 1000.0,
		"fuel_kg": fm.fuel_kg,
		"fuel_flow_kgh": fm.fuel_flow * 3600.0,
		"mass_kg": fm.mass(),
		"stall": fm.stall_amount,
		"elev": fm.elevator,
		"ail": fm.aileron,
		"rud": fm.rudder,
	}
