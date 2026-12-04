class_name Blast
extends RefCounted
## Air blast of a detonation: peak overpressure against distance and the
## shock front's radius over time. Gameplay abstraction (CLAUDE.md): an
## empirical fit, not a weapons-effects code; numbers are ESTIMATES.
##
## Overpressure: Kinney & Graham's fit for a free-air TNT burst,
##   dP/P0 = 808 [1 + (Z/4.5)^2] / sqrt([1 + (Z/0.048)^2][1 + (Z/0.32)^2][1 + (Z/1.35)^2]),
## Z = R / W^(1/3) in m / kg^(1/3). A surface burst reflects off the ground,
## which acts like ~1.8x the charge in free air (common engineering rule).
## Front speed: a shock carrying dP moves at Mach sqrt(1 + (g+1)/(2g) dP/P0)
## (g = 1.4: 6/7). Integrating that gives R(t): supersonic near the charge,
## slowing to the speed of sound as it weakens.

const P0_KPA := 101.325
const C0 := 343.0                 ## speed of sound, m/s (~20 C)
const SURFACE_FACTOR := 1.8       ## reflected ground burst vs free air (ESTIMATE)

var tnt_kg := 93.0                ## TNT equivalent (GBU-12: ~87 kg Tritonal ~ 93 kg TNT, ESTIMATE)
var radius := 1.0                 ## front radius now, m
var time := 0.0


static func overpressure_kpa(r_m: float, tnt_kg_eq: float, surface := true) -> float:
	var w := tnt_kg_eq * (SURFACE_FACTOR if surface else 1.0)
	var z := maxf(r_m, 0.05) / pow(w, 1.0 / 3.0)
	var num := 808.0 * (1.0 + pow(z / 4.5, 2.0))
	var den := sqrt((1.0 + pow(z / 0.048, 2.0)) * (1.0 + pow(z / 0.32, 2.0)) * (1.0 + pow(z / 1.35, 2.0)))
	return P0_KPA * num / den


static func front_speed(dp_kpa: float) -> float:
	return C0 * sqrt(1.0 + (6.0 / 7.0) * dp_kpa / P0_KPA)


func _init(p_tnt_kg := 93.0) -> void:
	tnt_kg = p_tnt_kg
	# Start at the charge's own size (~0.5 m for 100 kg): the model's near
	# field above ~2 MPa is outside the fit's range anyway.
	radius = 0.6 * pow(tnt_kg, 1.0 / 3.0) * 0.25


## Advance the front by dt (sub-stepped: near the charge it moves ~1 m per ms).
func step(dt: float) -> void:
	var t_end := time + dt
	while time < t_end:
		var dp := overpressure_kpa(radius, tnt_kg)
		var u := front_speed(dp)
		var h := minf(t_end - time, maxf(0.05 / u, 1e-5) * 20.0)    # ~1 m per sub-step
		radius += u * h
		time += h


func overpressure_now() -> float:
	return overpressure_kpa(radius, tnt_kg)


## Time for the front to reach r (s), by the same integration.
static func arrival_time(r_m: float, tnt_kg_eq: float) -> float:
	var b := Blast.new(tnt_kg_eq)
	while b.radius < r_m and b.time < 30.0:
		b.step(0.002)
	return b.time
