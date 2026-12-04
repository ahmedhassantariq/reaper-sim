class_name AircraftParams
extends Resource
## Physical and aerodynamic description of one aircraft type.
##
## Values for the MQ-9 class come from public figures (span, length, weights,
## engine rating) plus engineering estimates for everything not published
## (wing area, inertias, stability derivatives). They are tuned so behaviour
## *feels* right; they are not authoritative data for the real aircraft.
##
## Sign conventions for control derivatives (normalised commands):
##   elevator +1 = nose up, aileron +1 = roll right, rudder +1 = nose right.
## Angular derivatives are per radian; rate derivatives use the usual
## non-dimensional rates p*b/2V, q*c/2V, r*b/2V.

@export var display_name := "MQ-9 class MALE UAV"

@export_group("Mass")
@export var empty_mass_kg := 2223.0
@export var payload_kg := 450.0          ## sensor turret + avionics, no stores
@export var fuel_capacity_kg := 1800.0
@export var fuel_initial_kg := 1300.0

@export_group("Geometry")
@export var span := 20.1                 ## m
@export var wing_area := 24.0            ## m^2 (estimate, aspect ratio ~16.8)
@export var chord := 1.2                 ## m, mean aerodynamic chord
@export var length := 11.0               ## m
@export var gear_height := 1.6           ## m, CG height above ground on gear

@export_group("Inertia (kg m^2)")
@export var ixx := 36000.0               ## roll
@export var iyy := 17500.0               ## pitch
@export var izz := 51000.0               ## yaw

@export_group("Propulsion")
@export var max_power_w := 670000.0      ## ~900 shp turboprop
## P_avail = P_max * sigma^n. The TPE331-10 is flat-rated (900 shp from a
## core good for more), so it holds power to altitude better than a plain
## sigma^0.7 lapse. 0.55 is TUNED (estimate) so the published 45-50k ft
## ceiling and 240 KTAS top speed come out; not engine data.
@export var power_lapse_exponent := 0.55
@export var prop_efficiency := 0.80
@export var static_thrust_per_w := 0.009 ## caps thrust at low airspeed
@export var sfc_kg_per_j := 1.0e-7       ## ~0.6 lb/shp/hr
@export var idle_fuel_flow_kg_s := 0.004
@export var engine_time_constant := 1.2  ## s

@export_group("Control surfaces")
@export var surface_rate := 2.5          ## full travel fractions per second
@export var elevator_max_deg := 20.0
@export var aileron_max_deg := 20.0
@export var rudder_max_deg := 25.0

@export_group("Lift and drag")
@export var cl0 := 0.30
@export var cl_alpha := 5.2
@export var cl_q := 7.0
@export var cl_de := -0.15
@export var alpha_stall_deg := 11.5
@export var alpha_stall_neg_deg := -9.0
@export var stall_sharpness_deg := 1.5   ## width of the lift break
## cd0 and oswald are TUNED estimates (2026-11-20) against the published
## 240 KTAS max, 45-50k ft ceiling and 27 h ISR endurance (docs/mq9_reference.md):
## sim gives 241 KTAS at FL250, ~47,000 ft, ~26.7 h at mid-mission mass.
## Was 0.025 / 0.80 (227 KTAS, ~41,500 ft, 25.7 h).
@export var cd0 := 0.024
@export var oswald := 0.85   ## high-aspect (AR 16.8) clean sailplane-like wing
@export var cd_beta := 0.30
@export var cd_control := 0.02

@export_group("Pitch")
@export var cm0 := 0.04
@export var cm_alpha := -1.0
@export var cm_q := -20.0
@export var cm_de := 1.2
@export var cm_stall_break := 0.10       ## nose-down moment once stalled

@export_group("Lateral-directional")
@export var cy_beta := -0.40
@export var cy_dr := -0.10
@export var cl_beta := -0.08             ## dihedral effect
@export var cl_p := -0.55                ## roll damping
@export var cl_r := 0.15
@export var cl_da := 0.08
@export var cl_dr := 0.005
@export var cn_beta := 0.08              ## weathercock stability
@export var cn_r := -0.12                ## yaw damping
@export var cn_p := -0.05
@export var cn_da := -0.01               ## adverse yaw
@export var cn_dr := 0.05

@export_group("Limits")
@export var max_touchdown_sink := 3.5    ## m/s, harder is a crash


func k_induced() -> float:
	return 1.0 / (PI * (span * span / wing_area) * oswald)


func max_mass() -> float:
	return empty_mass_kg + payload_kg + fuel_capacity_kg


static func mq9() -> AircraftParams:
	return AircraftParams.new()
