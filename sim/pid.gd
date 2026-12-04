class_name PID
extends RefCounted
## Minimal PID with integrator clamping (anti-windup) and an optional
## measured-rate derivative, which avoids derivative kick on setpoint changes.

var kp: float
var ki: float
var kd: float
var integral_limit: float
var out_min: float
var out_max: float
var integral := 0.0


func _init(p: float, i: float, d: float, i_limit: float = 1.0,
		o_min: float = -1.0, o_max: float = 1.0) -> void:
	kp = p
	ki = i
	kd = d
	integral_limit = i_limit
	out_min = o_min
	out_max = o_max


## error: setpoint - measurement. rate: measured rate of the controlled
## variable (e.g. pitch rate for a pitch loop). Pass 0.0 to disable D.
func update(error: float, dt: float, rate: float = 0.0) -> float:
	var unclamped := kp * error + ki * integral - kd * rate
	# Only integrate if the output is not saturated in the same direction.
	var saturating := (unclamped >= out_max and error > 0.0) or (unclamped <= out_min and error < 0.0)
	if not saturating and ki > 0.0:
		integral = clampf(integral + error * dt, -integral_limit / ki, integral_limit / ki)
	return clampf(kp * error + ki * integral - kd * rate, out_min, out_max)


## Bumpless transfer: makes the integrator alone produce `value`.
func preload_output(value: float) -> void:
	integral = value / ki if ki > 0.0 else 0.0


func reset() -> void:
	integral = 0.0
