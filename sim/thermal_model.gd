class_name ThermalModel
extends RefCounted
## Surface temperatures for the infrared sensor: a per-material-class heat
## model driven by the mission clock and the sun. Engine-light (no Nodes, no
## rendering) so it is testable headless; render/thermal_controller.gd turns
## it into the shader lookup table.
##
## Model (a gameplay abstraction with plausible behaviour, NOT a heat-transfer
## solver). Surface temperature of class c at time t:
##
##   T = T_air(t) + store_k * L_tau(t) - night_cool * (1 - day(t)) + day_offset * day(t)
##     + absorb * SUN_IMMEDIATE_K * cos(incidence) * lit          <- added in the shader
##
## - T_air: daily cycle. Draa valley mid-April: ~12 C before dawn, ~30 C mid
##   afternoon (ESTIMATE from the region's climate, not station data).
## - L_tau: the solar input on a horizontal surface, low-pass filtered with
##   the class's thermal time constant (heat soaked into the ground: rock
##   and walls stay warm into the night, sand cools quickly).
## - night_cool: radiative loss to a clear desert sky (surfaces drop below the
##   air temperature at night).
## - day_offset: evaporative/transpiration cooling (water, crops, palms are
##   cooler than the air in the day).
## - The immediate term (sunlit vs shadowed, sun-facing walls) is computed per
##   pixel by the renderer's sun light and shadow map, so shadows read cool.
##
## All numbers below are tuned ESTIMATES for a believable picture: water
## cooler than sand by day and warmer at night (crossovers near dawn and
## dusk), vegetation near air temperature, rock warm into the evening.

## Display range for the IR render target: value 0..1 = T_LO..T_HI kelvin.
const T_LO := 250.0
const T_HI := 350.0
## Peak extra heating of a fully sunlit, sun-facing, black surface over the
## same surface in shadow (K, estimate). Rendered via the sun light.
const SUN_IMMEDIATE_K := 18.0

## Class ids. 0-6 are the terrain material slots (control map / Terrain3D
## texture ids), so the terrain shader can index the table directly.
enum Cls { PLAIN, ROCK, SAND, EARTH, SOIL, BANK, CROP, _7,
	WATER, ASPHALT, GRAVEL_ROAD, MUD_WALL, ROOF, CONCRETE, PALM, SHRUB,
	BOULDER, METAL, AWNING, GLASS, PERSON, SCORCH }
const COUNT := 32

## absorb: solar absorptivity (1 - albedo, roughly) for the immediate term.
## store_k: K of soaked-in heating at full, long sun. tau_h: thermal time
## constant (h). night_cool: K below air under a clear night sky.
## day_offset: K added in daylight (negative = evaporative cooling).
const CLASSES := {
	Cls.PLAIN:       {"name": "gravel plain", "absorb": 0.75, "store_k": 14.0, "tau_h": 2.5, "night_cool": 5.0, "day_offset": 0.0},
	Cls.ROCK:        {"name": "rock",         "absorb": 0.80, "store_k": 15.0, "tau_h": 4.0, "night_cool": 2.5, "day_offset": 0.0},
	Cls.SAND:        {"name": "sand",         "absorb": 0.60, "store_k": 12.0, "tau_h": 1.5, "night_cool": 6.5, "day_offset": 0.0},
	Cls.EARTH:       {"name": "packed earth", "absorb": 0.70, "store_k": 12.0, "tau_h": 2.5, "night_cool": 4.5, "day_offset": 0.0},
	Cls.SOIL:        {"name": "tilled soil",  "absorb": 0.75, "store_k": 10.0, "tau_h": 2.0, "night_cool": 4.5, "day_offset": -1.0},
	Cls.BANK:        {"name": "damp bank",    "absorb": 0.70, "store_k": 4.0,  "tau_h": 3.0, "night_cool": 2.0, "day_offset": -5.0},
	Cls.CROP:        {"name": "crops",        "absorb": 0.30, "store_k": 2.0,  "tau_h": 0.5, "night_cool": 3.0, "day_offset": -4.0},
	Cls._7:          {"name": "unused",       "absorb": 0.70, "store_k": 12.0, "tau_h": 2.5, "night_cool": 4.5, "day_offset": 0.0},
	# Water: huge thermal inertia, evaporative cooling by day. Tracks the
	# daily MEAN air temperature, so it is the coolest thing by day and among
	# the warmest at night.
	Cls.WATER:       {"name": "water",        "absorb": 0.10, "store_k": 3.0,  "tau_h": 30.0, "night_cool": 0.0, "day_offset": 0.0, "water": true},
	Cls.ASPHALT:     {"name": "asphalt",      "absorb": 0.90, "store_k": 18.0, "tau_h": 3.0, "night_cool": 2.5, "day_offset": 0.0},
	Cls.GRAVEL_ROAD: {"name": "gravel road",  "absorb": 0.70, "store_k": 13.0, "tau_h": 2.0, "night_cool": 5.0, "day_offset": 0.0},
	Cls.MUD_WALL:    {"name": "mud brick",    "absorb": 0.65, "store_k": 8.0,  "tau_h": 5.0, "night_cool": 1.5, "day_offset": 0.0},
	Cls.ROOF:        {"name": "roof",         "absorb": 0.70, "store_k": 10.0, "tau_h": 3.0, "night_cool": 4.5, "day_offset": 0.0},
	Cls.CONCRETE:    {"name": "concrete",     "absorb": 0.60, "store_k": 9.0,  "tau_h": 5.0, "night_cool": 2.0, "day_offset": 0.0},
	Cls.PALM:        {"name": "palm canopy",  "absorb": 0.25, "store_k": 1.0,  "tau_h": 0.3, "night_cool": 1.5, "day_offset": -2.5},
	Cls.SHRUB:       {"name": "shrub",        "absorb": 0.35, "store_k": 2.0,  "tau_h": 0.5, "night_cool": 2.5, "day_offset": -1.0},
	Cls.BOULDER:     {"name": "boulder",      "absorb": 0.80, "store_k": 15.0, "tau_h": 5.0, "night_cool": 2.0, "day_offset": 0.0},
	# Bare metal: low emissivity, so it reflects the cold sky and reads cool
	# unless heated by an engine (entities add their own heat in M6).
	Cls.METAL:       {"name": "metal",        "absorb": 0.50, "store_k": 6.0,  "tau_h": 0.3, "night_cool": 6.0, "day_offset": -3.0},
	Cls.AWNING:      {"name": "fabric",       "absorb": 0.60, "store_k": 6.0,  "tau_h": 0.2, "night_cool": 4.0, "day_offset": 0.0},
	# People: clothing surface between the air and the skin (~34 C core skin,
	# estimate), so a person stands out warm at night and still reads against
	# shade by day; a little sun on dark clothes.
	Cls.PERSON:      {"name": "person",       "absorb": 0.40, "store_k": 0.0,  "tau_h": 0.3, "night_cool": 0.0, "day_offset": 0.0, "body_c": 34.0, "body_share": 0.6},
	# Burnt/blasted ground: dark, so it soaks a little more sun (the fresh
	# heat of an impact is added on top by the strike effect, fading).
	Cls.SCORCH:      {"name": "scorched ground", "absorb": 0.92, "store_k": 15.0, "tau_h": 2.5, "night_cool": 4.5, "day_offset": 0.0},
	Cls.GLASS:       {"name": "glass",        "absorb": 0.20, "store_k": 3.0,  "tau_h": 2.0, "night_cool": 8.0, "day_offset": -2.0},
}

var air_min_c := 12.0      ## just after sunrise (estimate, mid-April)
var air_max_c := 30.0      ## ~15:00 local solar (estimate)
var lat_deg := 30.4
var lon_deg := -5.6
var day_of_year := 105
var _soak_cache := {}      ## tau -> value, valid for _soak_t only
var _soak_t := -1.0


## Air temperature (C) at a UTC time. Cosine between the pre-dawn minimum
## and the 15:00 local-solar maximum: a common simple diurnal model.
func air_temp_c(utc_s: float) -> float:
	var solar_h := fposmod(utc_s / 3600.0 + lon_deg / 15.0, 24.0)
	var mean := (air_min_c + air_max_c) * 0.5
	var amp := (air_max_c - air_min_c) * 0.5
	return mean + amp * cos(TAU * (solar_h - 15.0) / 24.0)


## Direct solar input on a horizontal surface, 0..1 (sine of the elevation).
func solar(utc_s: float) -> float:
	var p := Solar.position(day_of_year, fposmod(utc_s, 86400.0), lat_deg, lon_deg)
	return maxf(sin(deg_to_rad(p.x)), 0.0)


## 0 at night .. 1 in full day (for the night-cooling / day-offset blend).
func daylight(utc_s: float) -> float:
	var p := Solar.position(day_of_year, fposmod(utc_s, 86400.0), lat_deg, lon_deg)
	return smoothstep(-3.0, 10.0, p.x)


## Low-pass filtered solar input (first order, time constant tau_h), run
## over the previous 48 h so the result is the periodic steady state.
func soaked(utc_s: float, tau_h: float) -> float:
	if utc_s != _soak_t:
		_soak_cache.clear()
		_soak_t = utc_s
	if _soak_cache.has(tau_h):
		return _soak_cache[tau_h]
	var dt := 600.0
	var a := 1.0 - exp(-dt / (tau_h * 3600.0))
	var l := 0.0
	var t := utc_s - 48.0 * 3600.0
	while t < utc_s:
		l += (solar(t) - l) * a
		t += dt
	_soak_cache[tau_h] = l
	return l


## Surface temperature of a class in kelvin, WITHOUT the immediate sun term
## (the renderer adds absorb * SUN_IMMEDIATE_K * cos(incidence) where lit).
func class_temp_k(cls: int, utc_s: float) -> float:
	var c: Dictionary = CLASSES.get(cls, CLASSES[Cls.PLAIN])
	var d := daylight(utc_s)
	var t: float
	if c.has("body_c"):
		t = lerpf(air_temp_c(utc_s), float(c.body_c), float(c.body_share))
		return t + 273.15
	if c.get("water", false):
		# Daily mean air, slightly cooler, plus a small soaked term.
		t = (air_min_c + air_max_c) * 0.5 - 2.0 + float(c.store_k) * soaked(utc_s, c.tau_h) - 1.5 * d
	else:
		t = air_temp_c(utc_s) + float(c.store_k) * soaked(utc_s, c.tau_h) \
			- float(c.night_cool) * (1.0 - d) + float(c.day_offset) * d
	return t + 273.15


## Temperature with the full immediate sun on a horizontal surface in the
## open (what a sunlit flat patch reads): for tests and the debug readout.
func sunlit_temp_k(cls: int, utc_s: float) -> float:
	var c: Dictionary = CLASSES.get(cls, CLASSES[Cls.PLAIN])
	return class_temp_k(cls, utc_s) + float(c.absorb) * SUN_IMMEDIATE_K * solar(utc_s)


## Normalised render value for a temperature.
static func to_unit(t_k: float) -> float:
	return (t_k - T_LO) / (T_HI - T_LO)


## The lookup table the shaders read: COUNT x 1 texels, R = baseline value
## (to_unit of class_temp_k), G = absorptivity. Built by ThermalController.
func build_lut(utc_s: float) -> Image:
	var img := Image.create(COUNT, 1, false, Image.FORMAT_RGF)
	for cls in COUNT:
		var c: Dictionary = CLASSES.get(cls, CLASSES[Cls.PLAIN])
		img.set_pixel(cls, 0, Color(to_unit(class_temp_k(cls, utc_s)), float(c.absorb), 0.0))
	return img
