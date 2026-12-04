class_name WorldMaterial
extends RefCounted
## Factory for the world's materials. Every surface the sensor can see uses
## render/world_lit.gdshaderinc, which renders normally for ordinary cameras
## and outputs temperature for the IR camera (render/ir.gdshaderinc).
## Shader variants are cached; materials are cheap ShaderMaterials on top.
##
## IR classes are sim/thermal_model.gd ThermalModel.Cls values.

static var _shaders := {}


static func _shader(triplanar: bool, normalmap: bool, textured: bool, double_sided: bool, vat := false, vehicle := false) -> Shader:
	var key := "%d%d%d%d%d%d" % [int(triplanar), int(normalmap), int(textured), int(double_sided), int(vat), int(vehicle)]
	if not _shaders.has(key):
		var code := "shader_type spatial;\nrender_mode blend_mix, depth_draw_opaque, cull_%s, diffuse_burley, specular_schlick_ggx;\n" % ("disabled" if double_sided else "back")
		if triplanar:
			code += "#define TRIPLANAR\n"
		if normalmap:
			code += "#define NORMALMAP\n"
		if textured:
			code += "#define TEXTURED\n"
		if vat:
			code += "#define VAT
"
		if vehicle:
			code += "#define VEHICLE
"
		if textured and not triplanar:
			code += "#define FIX_NORMALS\n"   # imported models (see world_lit.gdshaderinc)
		code += "#include \"res://render/world_lit.gdshaderinc\"\n"
		var s := Shader.new()
		s.code = code
		_shaders[key] = s
	return _shaders[key]


static func _load_rgb(path: String) -> Texture2D:
	if not FileAccess.file_exists(path):
		return null
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	img.convert(Image.FORMAT_RGB8)            # drop the packed height / roughness channel
	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


## World-space triplanar ground texture tinted by vertex colour (buildings,
## roads). Textures are shared between calls with the same paths.
static var _tex_cache := {}
static func triplanar(albedo_path: String, normal_path: String, tile_m: float, ir_cls: int, ir_roof := -1, normal_scale := 0.6) -> ShaderMaterial:
	for p in [albedo_path, normal_path]:
		if not _tex_cache.has(p):
			_tex_cache[p] = _load_rgb(p)
	var alb: Texture2D = _tex_cache[albedo_path]
	var nrm: Texture2D = _tex_cache[normal_path]
	var m := ShaderMaterial.new()
	m.shader = _shader(true, nrm != null, alb != null, false)
	m.set_shader_parameter("uv_scale", Vector3.ONE / tile_m)
	m.set_shader_parameter("roughness", 0.95)
	if alb:
		m.set_shader_parameter("albedo_tex", alb)
	if nrm:
		m.set_shader_parameter("normal_tex", nrm)
		m.set_shader_parameter("normal_scale", normal_scale)
	_ir(m, ir_cls, ir_roof)
	return m


## Plain vertex-coloured surface.
static func flat(rough: float, ir_cls: int, double_sided := false, ir_roof := -1) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader(false, false, false, double_sided)
	m.set_shader_parameter("roughness", rough)
	_ir(m, ir_cls, ir_roof)
	return m


## Single colour, no vertex colour (water, skirt).
static func solid(col: Color, rough: float, spec: float, ir_cls: int) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader(false, false, false, false)
	m.set_shader_parameter("use_vertex_color", false)
	m.set_shader_parameter("albedo_color", col)
	m.set_shader_parameter("roughness", rough)
	m.set_shader_parameter("specular", spec)
	_ir(m, ir_cls, -1)
	return m


## UV-textured model surface (the house models).
static func textured(tex: Texture2D, ir_cls: int, ir_roof := -1, double_sided := true) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader(false, false, tex != null, double_sided)
	m.set_shader_parameter("use_vertex_color", false)
	m.set_shader_parameter("roughness", 0.9)
	if tex:
		m.set_shader_parameter("albedo_tex", tex)
	_ir(m, ir_cls, ir_roof)
	return m


## Crowd surface (world/people.gd): a textured model surface animated from
## vertex animation textures, drawn by a MultiMesh.
static func crowd(tex: Texture2D, ir_cls: int, vat_pos: Texture2D, vat_nrm: Texture2D, fps: float) -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader(false, false, tex != null, true, true)
	m.set_shader_parameter("use_vertex_color", false)
	m.set_shader_parameter("roughness", 0.9)
	if tex:
		m.set_shader_parameter("albedo_tex", tex)
	m.set_shader_parameter("vat_pos", vat_pos)
	m.set_shader_parameter("vat_nrm", vat_nrm)
	m.set_shader_parameter("vat_fps", fps)
	_ir(m, ir_cls, -1)
	return m


## Traffic vehicles (world/traffic.gd): vertex colour = part tone (the
## MultiMesh instance colour paints the white body), vertex alpha = engine
## mask, INSTANCE_CUSTOM.r = engine heat (IR).
static func vehicle() -> ShaderMaterial:
	var m := ShaderMaterial.new()
	m.shader = _shader(false, false, false, false, false, true)
	m.set_shader_parameter("use_vertex_color", true)
	m.set_shader_parameter("roughness", 0.45)
	m.set_shader_parameter("specular", 0.6)
	_ir(m, ThermalModel.Cls.METAL, -1)
	return m


static func _ir(m: ShaderMaterial, cls: int, roof: int) -> void:
	m.set_shader_parameter("ir_class_id", cls)
	m.set_shader_parameter("ir_roof_class", roof)
