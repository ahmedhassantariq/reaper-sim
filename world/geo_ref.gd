class_name GeoRef
extends RefCounted
## World metres <-> latitude/longitude for display. Uses the same local
## equirectangular projection as tools/dem/build_heightmap.py (WGS84 metres per
## degree at the map centre), so coordinates on screen match the DEM they came
## from to well under a metre across the 28 km map.
##   world x = east, world z = -north (Godot axes, CLAUDE.md).

var lat0 := 0.0
var lon0 := 0.0
var m_per_deg_lat := 111000.0
var m_per_deg_lon := 111000.0


static func from_meta(meta: Dictionary) -> GeoRef:
	var g := GeoRef.new()
	g.lat0 = float(meta.get("centre_lat", 0.0))
	g.lon0 = float(meta.get("centre_lon", 0.0))
	var p := deg_to_rad(g.lat0)
	g.m_per_deg_lat = 111132.92 - 559.82 * cos(2.0 * p) + 1.175 * cos(4.0 * p)
	g.m_per_deg_lon = 111412.84 * cos(p) - 93.5 * cos(3.0 * p)
	return g


## Returns Vector2(lat, lon) in degrees. Vector2 is single precision, so
## this is good to ~0.4 m: fine for display (0.1" = 3 m). Anything that needs
## better (e.g. exporting coordinates) should use lat0/lon0 math in doubles.
func to_latlon(world: Vector3) -> Vector2:
	return Vector2(lat0 + (-world.z) / m_per_deg_lat, lon0 + world.x / m_per_deg_lon)


func to_world(lat: float, lon: float, y: float = 0.0) -> Vector3:
	return Vector3((lon - lon0) * m_per_deg_lon, y, -(lat - lat0) * m_per_deg_lat)


## "N 30° 25' 12.3"" style, as on the sensor video.
static func dms(deg: float, is_lat: bool) -> String:
	var hemi := ("N" if deg >= 0.0 else "S") if is_lat else ("E" if deg >= 0.0 else "W")
	var a := absf(deg)
	var d := int(a)
	var m := int((a - d) * 60.0)
	var s := ((a - d) * 60.0 - m) * 60.0
	if s >= 59.95:
		s = 0.0
		m += 1
	if m >= 60:
		m = 0
		d += 1
	return "%s %02d°%02d'%04.1f\"" % [hemi, d, m, s] if is_lat else "%s %03d°%02d'%04.1f\"" % [hemi, d, m, s]
