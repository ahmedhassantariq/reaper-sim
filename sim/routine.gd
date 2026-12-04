class_name Routine
extends RefCounted
## Daily-routine helpers that need no scene (headless-testable): prayer times
## from the sun's position (sim/solar.gd).
##
## Times are LOCAL MEAN SOLAR hours (UTC + longitude / 15), the clock the
## people's routines run on. Definitions follow common practice (the angles
## vary between authorities; these are typical values, not a ruling):
##   fajr     sun 18 deg below the horizon before sunrise
##   sunrise  upper limb on the horizon with refraction (-0.833 deg)
##   dhuhr    solar noon + 2 min
##   asr      an object's shadow = its length + its noon shadow (factor 1)
##   maghrib  sunset (-0.833 deg)
##   isha     sun 17 deg below the horizon after sunset

const FAJR_DEG := -18.0
const ISHA_DEG := -17.0
const HORIZON_DEG := -0.833


static func _el(day: int, h: float, lat: float, lon: float) -> float:
	return Solar.position(day, (h - lon / 15.0) * 3600.0, lat, lon).x


## Hour (between h0 and h1) where the elevation crosses `deg`; the elevation
## must be monotonic between them (morning: rising, afternoon: falling).
static func _cross(day: int, lat: float, lon: float, deg: float, h0: float, h1: float) -> float:
	var rising := _el(day, h1, lat, lon) > _el(day, h0, lat, lon)
	for _i in 40:
		var m := (h0 + h1) * 0.5
		var above := _el(day, m, lat, lon) > deg
		if above == rising:
			h1 = m
		else:
			h0 = m
	return (h0 + h1) * 0.5


## {fajr, sunrise, dhuhr, asr, maghrib, isha, noon_el} in local solar hours
## (noon_el in degrees). A time is absent where the sun never reaches its
## angle (high latitudes in summer); not a case at 30 N.
static func prayer_times(day: int, lat: float, lon: float) -> Dictionary:
	# Solar noon: the highest elevation (scan, then refine).
	var noon := 12.0
	var best := -INF
	for k in 241:
		var h := 10.0 + k * (4.0 / 240.0)
		var e := _el(day, h, lat, lon)
		if e > best:
			best = e
			noon = h
	var out := {"noon_el": best}
	out.dhuhr = noon + 2.0 / 60.0
	if _el(day, 0.0, lat, lon) < FAJR_DEG and best > FAJR_DEG:
		out.fajr = _cross(day, lat, lon, FAJR_DEG, 0.0, noon)
	if _el(day, 0.0, lat, lon) < HORIZON_DEG and best > HORIZON_DEG:
		out.sunrise = _cross(day, lat, lon, HORIZON_DEG, 0.0, noon)
		out.maghrib = _cross(day, lat, lon, HORIZON_DEG, noon, 24.0)
	if _el(day, 24.0, lat, lon) < ISHA_DEG and best > ISHA_DEG:
		out.isha = _cross(day, lat, lon, ISHA_DEG, noon, 24.0)
	# Asr: shadow ratio 1 + cot(noon elevation): altitude atan(1 / ratio).
	var ratio := 1.0 + 1.0 / tan(deg_to_rad(maxf(best, 1.0)))
	out.asr = _cross(day, lat, lon, rad_to_deg(atan(1.0 / ratio)), noon, 24.0)
	return out
