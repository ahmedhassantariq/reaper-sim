class_name Solar
extends RefCounted
## Solar position (low-precision almanac: declination + equation of time,
## good to a fraction of a degree, plenty for lighting and the heat model).
## Engine-light; world/sky_controller.gd and sim/thermal_model.gd use it.

## Returns Vector2(elevation, azimuth) in degrees for a day of year and UTC (s).
static func position(day: int, utc_s: float, lat: float, lon: float) -> Vector2:
	var b := deg_to_rad(360.0 / 365.0 * (day - 81))
	var decl := deg_to_rad(23.44) * sin(b)
	var eot_min := 9.87 * sin(2.0 * b) - 7.53 * cos(b) - 1.5 * sin(b)
	var solar_h := utc_s / 3600.0 + lon / 15.0 + eot_min / 60.0
	var ha := deg_to_rad(15.0 * (solar_h - 12.0))
	var phi := deg_to_rad(lat)
	var sin_el := sin(phi) * sin(decl) + cos(phi) * cos(decl) * cos(ha)
	var el := asin(clampf(sin_el, -1.0, 1.0))
	var az := atan2(sin(ha), cos(ha) * sin(phi) - tan(decl) * cos(phi)) + PI   # from north, clockwise
	return Vector2(rad_to_deg(el), fposmod(rad_to_deg(az), 360.0))
