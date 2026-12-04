class_name WindModel
extends RefCounted
## Mean wind that strengthens and veers with altitude, plus turbulence
## modelled as first-order Gauss-Markov noise (a cheap stand-in for the
## Dryden spectrum, with the same length scale and intensity knobs).

const TURB_SIGMA := [0.0, 1.0, 2.5, 5.0]  # m/s for none/light/moderate/severe
const TURB_NAMES := ["none", "light", "moderate", "severe"]

## Direction the wind blows FROM, degrees true, at the surface.
var surface_dir_deg := 270.0
var surface_speed := 4.0           ## m/s
var aloft_speed := 12.0            ## m/s at and above aloft_alt
var aloft_alt := 9000.0            ## m
var veer_deg := 30.0               ## clockwise turn from surface to aloft
var turbulence := 0                ## 0..3

var _turb := Vector3.ZERO
## Rotational gusts in aero axes (p, q, r), rad/s. Caused by gusts varying
## across the wingspan/tail; the flight model subtracts these from body rates
## when computing damping, which is what makes the wings rock in rough air.
var gust_rates := Vector3.ZERO
var _rng := RandomNumberGenerator.new()


func _init(seed_value: int = 1) -> void:
	_rng.seed = seed_value


## Same wind at every altitude: handy for tests and for the console.
func set_uniform(from_deg: float, speed_ms: float) -> void:
	surface_dir_deg = from_deg
	surface_speed = speed_ms
	aloft_speed = speed_ms
	veer_deg = 0.0


## A plausible layered profile: light at the surface, stronger and veered aloft.
func set_layered(from_deg: float, surface_ms: float, aloft_ms: float) -> void:
	surface_dir_deg = from_deg
	surface_speed = surface_ms
	aloft_speed = aloft_ms
	veer_deg = 30.0


func mean_wind(altitude_m: float) -> Vector3:
	var f := clampf(altitude_m / aloft_alt, 0.0, 1.0)
	var spd := lerpf(surface_speed, aloft_speed, f)
	var from_rad := deg_to_rad(surface_dir_deg + veer_deg * f)
	# Air moves toward (from + 180 deg). World axes: X east, -Z north.
	var east := -spd * sin(from_rad)
	var north := -spd * cos(from_rad)
	return Vector3(east, 0.0, -north)


## Advances turbulence state and returns total wind (world frame, m/s).
func sample(altitude_m: float, airspeed: float, dt: float) -> Vector3:
	var sigma: float = TURB_SIGMA[clampi(turbulence, 0, 3)]
	if sigma > 0.0:
		# Length scale shrinks near the ground, as in the Dryden model.
		var length_scale := 533.0 if altitude_m > 600.0 else maxf(altitude_m, 30.0) * 0.9
		var tau := length_scale / maxf(airspeed, 10.0)
		var decay := exp(-dt / tau)
		var drive := sigma * sqrt(1.0 - decay * decay)
		_turb.x = _turb.x * decay + drive * _rng.randfn()
		_turb.y = _turb.y * decay + drive * 0.8 * _rng.randfn()
		_turb.z = _turb.z * decay + drive * _rng.randfn()
		# Dryden-style roll gust: sigma_p ~ sigma_w * sqrt(0.8 / (L * b)).
		# Faster than the linear gusts (correlation over ~one span).
		var sigma_p := sigma * sqrt(0.8 / (length_scale * 20.0)) * 2.5
		var tau_r := 20.0 / maxf(airspeed, 10.0) * 4.0
		var decay_r := exp(-dt / tau_r)
		var drive_r := sqrt(1.0 - decay_r * decay_r)
		gust_rates.x = gust_rates.x * decay_r + sigma_p * drive_r * _rng.randfn()
		gust_rates.y = gust_rates.y * decay_r + sigma_p * 0.5 * drive_r * _rng.randfn()
		gust_rates.z = gust_rates.z * decay_r + sigma_p * 0.6 * drive_r * _rng.randfn()
	else:
		_turb = _turb * exp(-dt)
		gust_rates = gust_rates * exp(-dt)
	return mean_wind(altitude_m) + _turb


func describe(altitude_m: float) -> String:
	var w := mean_wind(altitude_m)
	var spd_kt := w.length() * 1.943844
	var f := clampf(altitude_m / aloft_alt, 0.0, 1.0)
	var from_deg := fposmod(surface_dir_deg + veer_deg * f, 360.0)
	return "%03d/%02d kt, turb %s" % [roundi(from_deg), roundi(spd_kt), TURB_NAMES[turbulence]]
