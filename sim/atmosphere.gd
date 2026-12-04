class_name Atmosphere
extends RefCounted
## International Standard Atmosphere (ISA), valid from -500 m to 20 km.
## Call update(altitude) then read the public fields. One instance per
## consumer avoids allocating a Dictionary every physics substep.

const G0 := 9.80665          # m/s^2
const R_AIR := 287.053       # J/(kg K)
const GAMMA := 1.4
const T0 := 288.15           # K, sea level
const P0 := 101325.0         # Pa, sea level
const RHO0 := 1.225          # kg/m^3, sea level
const LAPSE := 0.0065        # K/m, troposphere
const H_TROPO := 11000.0     # m

## Temperature deviation from ISA in kelvin (hot day = positive).
var isa_deviation_k := 0.0

var temperature_k := T0
var pressure_pa := P0
var density := RHO0
var speed_of_sound := 340.29
## density / sea-level density
var sigma := 1.0


func update(altitude_m: float) -> void:
	var h := clampf(altitude_m, -500.0, 20000.0)
	var t_std: float
	if h <= H_TROPO:
		t_std = T0 - LAPSE * h
		pressure_pa = P0 * pow(t_std / T0, G0 / (LAPSE * R_AIR))
	else:
		var t11 := T0 - LAPSE * H_TROPO
		var p11 := P0 * pow(t11 / T0, G0 / (LAPSE * R_AIR))
		t_std = t11
		pressure_pa = p11 * exp(-G0 * (h - H_TROPO) / (R_AIR * t11))
	temperature_k = t_std + isa_deviation_k
	density = pressure_pa / (R_AIR * temperature_k)
	sigma = density / RHO0
	speed_of_sound = sqrt(GAMMA * R_AIR * temperature_k)
