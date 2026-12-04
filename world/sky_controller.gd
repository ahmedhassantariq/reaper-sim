class_name SkyController
extends Node
## Mission clock and the sun. One UTC clock for the whole game (the GCS shows
## it, the sun follows it); time compression applies because it advances
## with the scaled process delta. Pauses with the tree.
##
## Solar position: the standard low-precision formulae (declination and
## equation of time from the day of year, hour angle from UTC + longitude),
## good to ~1 deg: plenty for shadows and lighting. Mission date and start
## time are defaults until mission files (M7) set them.

const DEFAULT_DAY := 105                 ## 15 April
const DEFAULT_UTC := 7.0 * 3600.0 + 40.0 * 60.0   ## 07:40Z (08:40 local): sun ~21 deg up in the east, long shadows
const RADIANCE_STEP_DEG := 0.25          ## re-render sky lighting when the sun moved this much

var sun: DirectionalLight3D
var environment: Environment
var sky_mat: ShaderMaterial
var lat_deg := 30.4
var lon_deg := -5.6
var day_of_year := DEFAULT_DAY
var utc := DEFAULT_UTC
var sun_elevation := 0.0                 ## deg
var sun_azimuth := 0.0                   ## deg true
var _last_applied := Vector2(INF, INF)


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_PAUSABLE
	_apply(true)


func _process(delta: float) -> void:
	utc = fposmod(utc + delta, 86400.0)
	_apply(false)


func set_time(hours: float) -> void:
	utc = fposmod(hours * 3600.0, 86400.0)
	_apply(true)


func set_day(day: int) -> void:
	day_of_year = clampi(day, 1, 366)
	_apply(true)


## Returns Vector2(elevation, azimuth) in degrees for a day and UTC (s).
## Lives in sim/solar.gd so the Node-free thermal model can use it too.
static func solar_position(day: int, utc_s: float, lat: float, lon: float) -> Vector2:
	return Solar.position(day, utc_s, lat, lon)


func _apply(force: bool) -> void:
	var p := solar_position(day_of_year, utc, lat_deg, lon_deg)
	sun_elevation = p.x
	sun_azimuth = p.y
	if sun == null:
		return
	var el := deg_to_rad(sun_elevation)
	var az := deg_to_rad(sun_azimuth)
	# Direction TO the sun in Godot axes (x east, y up, z = -north).
	var to_sun := Vector3(sin(az) * cos(el), sin(el), -cos(az) * cos(el))
	sun.global_transform = Transform3D(Basis.looking_at(-to_sun, Vector3.UP if absf(to_sun.y) < 0.99 else Vector3.FORWARD), Vector3.ZERO)
	var day := smoothstep(-4.0, 12.0, sun_elevation)       # 0 night .. 1 full day
	var low := 1.0 - smoothstep(2.0, 25.0, sun_elevation)  # warm low-sun tint
	sun.light_energy = 1.3 * day
	sun.light_color = Color(1.0, 0.96, 0.90).lerp(Color(1.0, 0.62, 0.38), low * day)
	sun.shadow_enabled = sun_elevation > 0.5
	if environment:
		environment.ambient_light_energy = 0.08 + 0.55 * smoothstep(-8.0, 15.0, sun_elevation)
		var haze := Color(0.74, 0.72, 0.68).lerp(Color(0.80, 0.62, 0.48), low * day * 0.7)
		environment.fog_light_color = haze.lerp(Color(0.05, 0.06, 0.08), 1.0 - smoothstep(-6.0, 6.0, sun_elevation))
	# Sky colours: re-render the sky's radiance only when the sun has moved.
	if sky_mat and (force or absf(sun_elevation - _last_applied.x) > RADIANCE_STEP_DEG or absf(sun_azimuth - _last_applied.y) > RADIANCE_STEP_DEG * 2.0):
		_last_applied = Vector2(sun_elevation, sun_azimuth)
		var night := 1.0 - smoothstep(-8.0, 8.0, sun_elevation)
		sky_mat.set_shader_parameter("zenith_color", Color(0.28, 0.43, 0.68).lerp(Color(0.02, 0.03, 0.07), night))
		var hz := Color(0.77, 0.76, 0.72).lerp(Color(0.88, 0.64, 0.46), low * (1.0 - night))
		sky_mat.set_shader_parameter("horizon_color", hz.lerp(Color(0.05, 0.05, 0.08), night))
		sky_mat.set_shader_parameter("ground_color", Color(0.45, 0.40, 0.34).lerp(Color(0.03, 0.03, 0.04), night))
		sky_mat.set_shader_parameter("cloud_color", Color(0.96, 0.95, 0.93).lerp(Color(1.0, 0.70, 0.55), low).lerp(Color(0.1, 0.1, 0.12), night))
