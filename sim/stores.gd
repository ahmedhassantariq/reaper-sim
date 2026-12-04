class_name Stores
extends RefCounted
## Stores management: what hangs on each of the seven external stations, and
## what that does to the aircraft (mass, drag, lateral CG, inertia, extra
## fuel). Carriage only: arming, release and guidance are not modelled yet
## (weapons employment is outside phase 1, CLAUDE.md).
##
## Engine-light like the rest of sim/: no Nodes, no rendering. The flight
## model owns one Stores; the GCS stores page and the aircraft visual read it.
##
## Figures. From the user's sources (docs/mq9_reference.md): 7 stations
## (6 wing, 1 centreline), 1,700 kg external load, 5,307 kg max take-off mass
## (2019 datasheet, Block 5). Everything else is labelled per item below:
## "approx." = commonly cited public figure NOT in those sources; "estimate" =
## our engineering guess (all drag areas, launcher masses, positions).
##
## Positions are Godot body axes (X right wing, Y up, -Z nose), metres from
## the CG, measured off the user's CAD model (assets/models/drone): the CAD's
## Hellfire launchers sit at x = +-3.16 m, z = -0.23 m, rail top y = -1.06 m.
## Station numbering 1-7 runs left wingtip to right wingtip (our convention).

const MTOW_KG := 5307.0            ## max take-off mass, 2019 datasheet [DS]
const MAX_EXTERNAL_KG := 1700.0    ## external payload, 7 stations [DS]

## Store types. mass_kg: as carried (incl. launcher/adapter). cds_m2: drag
## area (Cd x frontal area, incl. interference), ESTIMATES: a 500 lb-class
## bomb is ~0.04-0.05 m^2; the clean airframe is cd0 x S = 0.58 m^2.
## cg_drop: store CG below the rail (m). fuel_kg: usable fuel it adds.
## rounds: weapons on it (a Hellfire launcher carries several).
const TYPES := {
	"HF2": {"name": "AGM-114 HELLFIRE x2", "short": "HF", "rounds": 2,
		# 2 x ~49 kg (approx., AGM-114K/R class) + 2-rail launcher ~30 kg (estimate)
		"mass_kg": 128.0, "cds_m2": 0.050, "cg_drop": 0.40, "fuel_kg": 0.0, "length": 1.63},
	"HF1": {"name": "AGM-114 HELLFIRE x1", "short": "HF", "rounds": 1,
		# ~49 kg (approx.) + single rail ~15 kg (estimate)
		"mass_kg": 64.0, "cds_m2": 0.026, "cg_drop": 0.40, "fuel_kg": 0.0, "length": 1.63},
	"GBU12": {"name": "GBU-12 PAVEWAY II", "short": "G12", "rounds": 1,
		# 500 lb class laser-guided bomb, ~230 kg (approx.)
		"mass_kg": 230.0, "cds_m2": 0.048, "cg_drop": 0.20, "fuel_kg": 0.0, "length": 3.27},
	"GBU38": {"name": "GBU-38 JDAM", "short": "G38", "rounds": 1,
		# 500 lb class GPS-guided bomb, ~253 kg (approx.)
		"mass_kg": 253.0, "cds_m2": 0.042, "cg_drop": 0.20, "fuel_kg": 0.0, "length": 2.36},
	"GBU49": {"name": "GBU-49 LASER JDAM", "short": "G49", "rounds": 1,
		# laser + GPS 500 lb class bomb, ~240 kg (approx.)
		"mass_kg": 240.0, "cds_m2": 0.050, "cg_drop": 0.20, "fuel_kg": 0.0, "length": 3.30},
	"TANK": {"name": "ER FUEL POD", "short": "TNK", "rounds": 0,
		# Extended Range kit wing fuel pod [DS, GA]: capacity and empty mass are
		# ESTIMATES, sized so the ER loadout lands near the published 34-35 h
		# within the 5,307 kg MTOW (see tests/flight_tests.gd).
		"mass_kg": 70.0, "cds_m2": 0.055, "cg_drop": 0.30, "fuel_kg": 340.0, "length": 3.40},
}

## Station limits (lb -> kg) are commonly cited figures, approx., NOT from the
## user's sources: inboard 1,500 lb, middle 600 lb, outboard 200 lb. The
## centreline is listed as a station [DS] but nothing we model fits it yet.
const STATIONS := [
	{"id": 1, "name": "L OUTBD", "pos": Vector3(-5.40, -1.06, -0.15), "limit_kg": 91.0,  "fits": ["HF1"]},
	{"id": 2, "name": "L MID",   "pos": Vector3(-3.16, -1.06, -0.23), "limit_kg": 272.0, "fits": ["HF2", "HF1", "GBU38"]},
	{"id": 3, "name": "L INBD",  "pos": Vector3(-1.80, -1.06, -0.25), "limit_kg": 680.0, "fits": ["HF2", "HF1", "GBU12", "GBU38", "GBU49", "TANK"]},
	{"id": 4, "name": "CTR",     "pos": Vector3(0.00, -1.25, -0.60),  "limit_kg": 227.0, "fits": []},
	{"id": 5, "name": "R INBD",  "pos": Vector3(1.80, -1.06, -0.25),  "limit_kg": 680.0, "fits": ["HF2", "HF1", "GBU12", "GBU38", "GBU49", "TANK"]},
	{"id": 6, "name": "R MID",   "pos": Vector3(3.16, -1.06, -0.23),  "limit_kg": 272.0, "fits": ["HF2", "HF1", "GBU38"]},
	{"id": 7, "name": "R OUTBD", "pos": Vector3(5.40, -1.06, -0.15),  "limit_kg": 91.0,  "fits": ["HF1"]},
]

## Named loadouts, station 1..7. "" = empty.
const PRESETS := {
	"clean":  ["", "", "", "", "", "", ""],
	"hf4":    ["", "HF2", "", "", "", "HF2", ""],
	"hunter": ["", "HF2", "GBU12", "", "GBU12", "HF2", ""],
	"jdam":   ["", "HF2", "GBU38", "", "GBU38", "HF2", ""],
	"ljdam":  ["", "HF2", "GBU49", "", "GBU49", "HF2", ""],
	"er":     ["", "HF2", "TANK", "", "TANK", "HF2", ""],
	"er_isr": ["", "", "TANK", "", "TANK", "", ""],
}
const PRESET_ORDER := ["clean", "hf4", "hunter", "jdam", "ljdam", "er", "er_isr"]

var loaded: Array = ["", "", "", "", "", "", ""]   ## type id per station
var rounds: Array = [0, 0, 0, 0, 0, 0, 0]          ## weapons remaining per station
var preset := "clean"
## Bumped on every change, so viewers (aircraft visual) know to rebuild.
var revision := 0

# Cached sums (recomputed on change; the flight model reads them at 240 Hz).
var _mass := 0.0
var _cds := 0.0
var _fuel := 0.0
var _moment_x := 0.0          ## sum m * x (body X), for the lateral CG
var _drag_arm := Vector3.ZERO ## sum CdS * position, aero axes
var _inertia := Vector3.ZERO  ## added roll, pitch, yaw inertia (aero order)


## Load a station. Returns "" on success or the reason it was refused.
func set_station(index: int, type_id: String) -> String:
	if index < 0 or index >= STATIONS.size():
		return "no station %d" % (index + 1)
	var st: Dictionary = STATIONS[index]
	if type_id != "":
		if not TYPES.has(type_id):
			return "unknown store " + type_id
		if not type_id in st.fits:
			return "%s not compatible with STA %d (%s)" % [type_id, st.id, st.name]
		var m: float = TYPES[type_id].mass_kg
		if m > st.limit_kg:
			return "%s %.0f kg over STA %d limit %.0f kg" % [type_id, m, st.id, st.limit_kg]
		if mass_kg() - _station_mass(index) + m > MAX_EXTERNAL_KG:
			return "external load over %.0f kg" % MAX_EXTERNAL_KG
	loaded[index] = type_id
	rounds[index] = int(TYPES[type_id].rounds) if type_id != "" else 0
	preset = "custom"
	_recompute()
	return ""


func load_preset(name: String) -> String:
	if not PRESETS.has(name):
		return "unknown loadout %s (have: %s)" % [name, ", ".join(PRESET_ORDER)]
	var list: Array = PRESETS[name]
	for i in STATIONS.size():
		loaded[i] = ""
		rounds[i] = 0
	_recompute()
	for i in STATIONS.size():
		var err := set_station(i, list[i])
		if err != "":
			return err
	preset = name
	return ""


func _station_mass(i: int) -> float:
	return _mass_now(i)


## Mass / drag of a station as it hangs now: a Hellfire launcher loses ~49 kg
## (approx.) and some drag per missile fired, and stays on the rail when
## empty (drag split launcher/missiles: estimate).
const HF_ROUND_KG := 49.0
func _mass_now(i: int) -> float:
	if loaded[i] == "":
		return 0.0
	var t: Dictionary = TYPES[loaded[i]]
	if String(loaded[i]).begins_with("HF"):
		return float(t.mass_kg) - HF_ROUND_KG * (int(t.rounds) - int(rounds[i]))
	return float(t.mass_kg)


func _cds_now(i: int) -> float:
	var t: Dictionary = TYPES[loaded[i]]
	if String(loaded[i]).begins_with("HF"):
		return float(t.cds_m2) * (0.4 + 0.6 * float(rounds[i]) / float(t.rounds))
	return float(t.cds_m2)


## Release one round from station i (weapons employment). Bombs leave the
## station empty; Hellfire launchers stay on the rail. Returns the store
## type released from, or "" if there was nothing to release.
func release_round(i: int) -> String:
	if i < 0 or i >= STATIONS.size() or loaded[i] == "" or int(rounds[i]) <= 0:
		return ""
	var t: String = loaded[i]
	rounds[i] = int(rounds[i]) - 1
	if not t.begins_with("HF"):
		loaded[i] = ""
	_recompute()
	return t


func _recompute() -> void:
	_mass = 0.0
	_cds = 0.0
	_fuel = 0.0
	_moment_x = 0.0
	_drag_arm = Vector3.ZERO
	_inertia = Vector3.ZERO
	for i in STATIONS.size():
		if loaded[i] == "":
			continue
		var t: Dictionary = TYPES[loaded[i]]
		var pos: Vector3 = STATIONS[i].pos - Vector3(0, t.cg_drop, 0)
		var m := _mass_now(i)
		var cds := _cds_now(i)
		_mass += m
		_cds += cds
		_fuel += t.fuel_kg
		_moment_x += m * pos.x
		_drag_arm += FlightModel.to_aero(pos) * cds
		# Point masses about the CG. Body axes: roll is about Z, pitch about
		# X, yaw about Y. Store fuel is counted in fuel_kg, not here.
		_inertia += Vector3(pos.x * pos.x + pos.y * pos.y, pos.y * pos.y + pos.z * pos.z,
			pos.x * pos.x + pos.z * pos.z) * m
	revision += 1


## Mass of the stores (dry: pod fuel is part of FlightModel.fuel_kg).
func mass_kg() -> float:
	return _mass


func drag_area() -> float:
	return _cds


## Extra usable fuel the stores carry (ER pods).
func fuel_capacity_kg() -> float:
	return _fuel


## Sum of m * x over the stores (kg m, body X = right). The flight model
## divides by the gross mass for the lateral CG offset.
func lateral_moment() -> float:
	return _moment_x


## Sum of CdS * position (aero axes), for the yaw/roll moment of store drag.
func drag_arm() -> Vector3:
	return _drag_arm


## Added moments of inertia (kg m^2) in aero order: roll, pitch, yaw.
func inertia_add() -> Vector3:
	return _inertia


func total_rounds(type_prefix: String = "") -> int:
	var n := 0
	for i in STATIONS.size():
		if loaded[i] != "" and String(loaded[i]).begins_with(type_prefix):
			n += int(rounds[i])
	return n


## One-line summary, e.g. "HUNTER: 4 HF, 2 G12".
func summary() -> String:
	var counts := {}
	for i in STATIONS.size():
		if loaded[i] == "":
			continue
		var t: Dictionary = TYPES[loaded[i]]
		var n: int = maxi(int(rounds[i]), 1) if t.rounds > 0 else 1
		counts[t.short] = int(counts.get(t.short, 0)) + n
	var parts: Array = []
	for k: String in counts:
		parts.append("%d %s" % [counts[k], k])
	return "%s: %s" % [preset.to_upper(), ", ".join(parts) if parts.size() > 0 else "CLEAN"]
