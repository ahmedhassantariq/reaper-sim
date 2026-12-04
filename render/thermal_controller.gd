class_name ThermalController
extends Node
## Feeds the IR render path from the heat model: rebuilds the class
## temperature table (sim/thermal_model.gd) as the mission clock moves,
## publishes it and the sun-heating scale as global shader parameters
## (render/ir.gdshaderinc), and owns the IR camera's Environment.

const SKY_BELOW_AIR_K := 35.0    ## clear desert sky's effective temperature below the air (estimate)
const IR_FOG_DENSITY := 1.5e-5   ## MWIR sees through dust haze better than visible (EO uses 3e-5); estimate
const REBUILD_S := 60.0          ## rebuild the table every minute of mission time

var sky: SkyController
var sun: DirectionalLight3D
var model := ThermalModel.new()
var lut_tex: ImageTexture
var env := Environment.new()
var _built_utc := -1e12
var _built_day := -1


func _ready() -> void:
	model.lat_deg = sky.lat_deg
	model.lon_deg = sky.lon_deg
	# Ambient, sky reflection, tone mapping and glow would all leak into the
	# temperature value: the IR camera gets a bare, linear environment.
	env.background_mode = Environment.BG_COLOR
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color.BLACK
	env.ambient_light_energy = 0.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_DISABLED
	env.tonemap_mode = Environment.TONE_MAPPER_LINEAR
	env.tonemap_exposure = 1.0
	env.glow_enabled = false
	env.ssao_enabled = false
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_EXPONENTIAL
	env.fog_density = IR_FOG_DENSITY
	env.fog_sun_scatter = 0.0
	env.fog_aerial_perspective = 0.0
	env.fog_sky_affect = 0.0
	_rebuild()


func _process(_delta: float) -> void:
	if absf(sky.utc - _built_utc) >= REBUILD_S or sky.day_of_year != _built_day:
		_rebuild()
	# Immediate solar heating rides on the scene's sun light (so it gets the
	# shadows): scale the material's "albedo" so a black, sun-facing surface
	# gains ThermalModel.SUN_IMMEDIATE_K whatever the EO light energy/colour.
	var e := 0.0
	if sun and sun.visible:
		e = sun.light_energy * sun.light_color.get_luminance()
	var k := 0.0
	if e > 0.02:
		k = ThermalModel.SUN_IMMEDIATE_K / (ThermalModel.T_HI - ThermalModel.T_LO) / e
	RenderingServer.global_shader_parameter_set("ir_sun_k", k)


func _rebuild() -> void:
	_built_utc = sky.utc
	_built_day = sky.day_of_year
	model.day_of_year = sky.day_of_year
	var img := model.build_lut(sky.utc)
	if lut_tex == null:
		lut_tex = ImageTexture.create_from_image(img)
		RenderingServer.global_shader_parameter_set("ir_lut", lut_tex)
	else:
		lut_tex.update(img)
	var air_k := model.air_temp_c(sky.utc) + 273.15
	# Environment colours are sRGB; the values here are linear temperatures.
	var sky_v := ThermalModel.to_unit(air_k - SKY_BELOW_AIR_K)
	env.background_color = Color(sky_v, sky_v, sky_v).linear_to_srgb()
	var air_v := ThermalModel.to_unit(air_k)
	env.fog_light_color = Color(air_v, air_v, air_v).linear_to_srgb()
	env.fog_light_energy = 1.0


## Temperature (C) the IR render value v stands for (HUD readouts).
static func value_to_c(v: float) -> float:
	return ThermalModel.T_LO + v * (ThermalModel.T_HI - ThermalModel.T_LO) - 273.15
