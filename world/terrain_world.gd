class_name TerrainWorld
extends Node3D
## M2 world: real-shaped terrain (Copernicus GLO-30, Draa valley region,
## fictionalised) rendered with Terrain3D, plus sky, sun and haze.
##
## The heightmap lives in data/terrain/ as a small 16 m grid (built by
## tools/dem/build_heightmap.py). At load it is upsampled to VERTEX_SPACING
## and handed to Terrain3D. Nothing Terrain3D-specific is saved to disk, so the
## DEM pipeline stays the single source of truth and the repo stays small.
##
## ground_height(x, z) is THE terrain seam used by the flight model, the crash
## check and the cameras. It returns metres above mean sea level, because world
## Y is MSL altitude (the ISA atmosphere is driven by it).

const DATA_DIR := "res://data/terrain/"
const TEXTURE_DIR := "res://data/textures/"
const WORLD_DIR := "res://data/world/"
## Water ribbon sits this far above the carved bed (m): a shallow low-flow stream.
const WATER_DEPTH := 0.3
## Terrain3D's texture uv = world metres x uv_scale x control-map scale. With
## control scale code 0 the shader halves the UVs (DECODE_SCALE gives 0.5), so
## a texture covering tile_m metres needs uv_scale = UV_PER_TILE / tile_m.
## Calibrated against a checker texture in the sensor view (see CLAUDE.md).
const UV_PER_TILE := 2.0
## Terrain mesh resolution (m). 30 m source data upsampled bicubically; finer
## spacing gives smooth slopes at sensor zoom instead of 16 m facets. Memory is
## ~12 B per vertex (height, control, colour maps) -> ~590 MB for 28.7 km at 4 m.
const VERTEX_SPACING := 4.0
## Terrain3D aligns regions to the world origin. 512 x 4 m = 2048 m regions
## tile the 28 672 m map exactly (14 x 14, symmetric about the origin); 1024
## would leave half-used regions on every edge (8 x 8, ~35 % more memory).
const REGION_SIZE := 512
## Flat skirt that carries the horizon past the map edge (the DEM margin is
## eased down to the same base level by the build script).
const SKIRT_SIZE := 160000.0

var sun: DirectionalLight3D
var environment: Environment
var terrain: Node3D            ## Terrain3D (untyped: GDExtension class, keeps this file parseable without it)
var meta: Dictionary
var base_height := 0.0
var half_size := 0.0
var load_ms := 0
var cache_hit := false             ## terrain regions loaded from the user:// cache (see _build_terrain)
const CACHE_DIR := "user://terrain_cache/"
var roads: RoadNetwork
var town: TownBuilder
var vegetation: VegetationBuilder
var people: PeopleManager          ## town population (world/people.gd)
var traffic: TrafficManager        ## road traffic (world/traffic.gd)
var effects: StrikeEffects         ## impacts: fireball, plume, debris (world/strike_effects.gd)
## Mission clock and sun (also the clock the GCS displays).
var sky: SkyController
var sky_mat: ShaderMaterial
## World metres <-> lat/lon (display only).
var geo: GeoRef
## Mean tone of ground material 0 (the plain), sRGB: the skirt's colour.
var plain_albedo := Color(0.43, 0.37, 0.31)


func _ready() -> void:
	_build_environment()
	_build_terrain()
	_build_skirt()
	_build_river_water()
	var t0 := Time.get_ticks_msec()
	roads = RoadNetwork.new()
	roads.name = "Roads"
	add_child(roads)
	roads.build(self)
	town = TownBuilder.new()
	town.name = "Town"
	add_child(town)
	town.build(self)
	people = PeopleManager.new()
	people.name = "People"
	add_child(people)
	people.build(self, town)
	# Road traffic on the road graph (world/traffic.gd).
	traffic = TrafficManager.new()
	traffic.name = "Traffic"
	add_child(traffic)
	var sets: Array = []
	for st: Dictionary in town.settlements:
		var c: Vector3 = st.centre
		sets.append([Vector2(c.x, c.z), float(st.radius_m)])
	traffic.build(self, sets)
	people.attach_traffic(traffic)       # drivers, then the crowd's meshes
	effects = StrikeEffects.new()
	effects.name = "StrikeEffects"
	effects.world = self
	effects.town = town
	effects.people = people
	effects.traffic = traffic
	add_child(effects)
	vegetation = VegetationBuilder.new()
	vegetation.name = "Vegetation"
	add_child(vegetation)
	vegetation.build()
	print("TerrainWorld: roads %d, town %d boxes + %d model houses, vegetation %s, built in %d ms" % [
		roads.roads.size(), town.box_count, town.house_instances, str(vegetation.counts), Time.get_ticks_msec() - t0])
	sky.lat_deg = geo.lat0
	sky.lon_deg = geo.lon0
	sky.set_day(sky.day_of_year)


## Terrain height (m MSL) at world (x, z). Outside the map: the skirt level.
## Terrain3D's data.get_height() returns the NEAREST vertex's height (a 4 m
## staircase: 3.5 m steps measured on the escarpment), so interpolate the four
## surrounding vertices bilinearly here. Everything that asks "how high is the
## ground" (crash check, AGL, sensor geolocation, later vehicles) goes through
## this function. Vertices sit on multiples of VERTEX_SPACING from the origin.
func ground_height(x: float, z: float) -> float:
	if absf(x) >= half_size or absf(z) >= half_size:
		return base_height
	var fx := x / VERTEX_SPACING
	var fz := z / VERTEX_SPACING
	var x0 := floorf(fx)
	var z0 := floorf(fz)
	var tx := fx - x0
	var tz := fz - z0
	var ax := x0 * VERTEX_SPACING
	var az := z0 * VERTEX_SPACING
	var h00 := _vertex_height(ax, az)
	var h10 := _vertex_height(ax + VERTEX_SPACING, az)
	var h01 := _vertex_height(ax, az + VERTEX_SPACING)
	var h11 := _vertex_height(ax + VERTEX_SPACING, az + VERTEX_SPACING)
	return lerpf(lerpf(h00, h10, tx), lerpf(h01, h11, tx), tz)


func _vertex_height(x: float, z: float) -> float:
	var h: float = terrain.data.get_height(Vector3(x, 0.0, z))
	return base_height if is_nan(h) else h


## Terrain3D drives its LOD clipmap from a camera. It looks for the active
## one at startup, but the world is built before the camera rig exists, so the
## scene must hand it over (and again whenever the active camera changes).
func set_camera(cam: Camera3D) -> void:
	terrain.set_camera(cam)


## Where Terrain3D puts its finest LOD ring. By default that's the camera, but
## the sensor camera looks at ground 5-10 km away, where the default clipmap is
## at ~64 m vertex spacing: too coarse for a 44 m wide riverbed or a town pad
## edge, so the rendered ground floats metres above the real (data) height.
## CameraRig supplies a node that sits on the sensor's look point in SENSOR
## view and on the camera otherwise. M3's real sensor must keep doing this.
func set_lod_focus(node: Node3D) -> void:
	terrain.set_clipmap_target(node)
	if traffic:
		traffic.focus = node        # traffic simulates near the look point every tick
	if people:
		people.focus = node


## First intersection of a ray with the terrain (the sensor's
## crosshair-to-coordinates query). Marches ground_height() rather than using
## physics, so it is exact to the data and needs no 51 M-vertex collider.
## Step = 40 % of the current height above ground: safe for slopes up to
## ~55 deg; then 16 bisection steps (to ~1 cm at 1 km steps). INF on a miss.
func raycast(origin: Vector3, dir: Vector3, max_dist: float = 60000.0) -> Vector3:
	dir = dir.normalized()
	var t := 0.0
	var prev_t := 0.0
	var hit := false
	for _i in 400:
		var p := origin + dir * t
		var above := p.y - ground_height(p.x, p.z)
		if above <= 0.0:
			hit = true
			break
		prev_t = t
		t += maxf(above * 0.4, 1.0)
		if t > max_dist:
			return Vector3.INF
	if not hit:
		return Vector3.INF
	if t == 0.0:
		return origin
	var lo := prev_t
	var hi := t
	for _i in 16:
		var mid := (lo + hi) * 0.5
		var q := origin + dir * mid
		if q.y - ground_height(q.x, q.z) > 0.0:
			lo = mid
		else:
			hi = mid
	var r := origin + dir * hi
	return Vector3(r.x, ground_height(r.x, r.z), r.z)


func ground_normal(x: float, z: float) -> Vector3:
	if absf(x) >= half_size or absf(z) >= half_size:
		return Vector3.UP
	var n: Vector3 = terrain.data.get_normal(Vector3(x, 0.0, z))
	return Vector3.UP if not n.is_finite() else n


func _build_terrain() -> void:
	var t0 := Time.get_ticks_msec()
	meta = JSON.parse_string(FileAccess.get_file_as_string(DATA_DIR + "terrain.json"))
	var n := int(meta.samples)
	var step := float(meta.step_m)
	var hmin := float(meta.height_min_m)
	var hmax := float(meta.height_max_m)
	base_height = float(meta.base_height_m)
	half_size = float(meta.size_m) * 0.5
	geo = GeoRef.from_meta(meta)

	# Region cache (phase B): building the regions from the data files takes
	# ~28 s on the 49 km map (upsampling 10 s, Terrain3D import 12 s).
	# The first start saves Terrain3D's own region files to user://; later
	# starts load those directly while the key (sizes and dates of the data
	# files) still matches.
	var m := int(round(float(meta.size_m) / VERTEX_SPACING))
	var cache_key := _cache_key()
	var cache_dir := ProjectSettings.globalize_path(CACHE_DIR)
	cache_hit = FileAccess.file_exists(CACHE_DIR + "key.txt") and FileAccess.get_file_as_string(CACHE_DIR + "key.txt") == cache_key
	var height_img: Image
	var color_img: Image
	var control_img: Image
	var t_h := Time.get_ticks_msec()
	var t_c := t_h
	if not cache_hit:
		var imgs := _read_images(n, m)
		height_img = imgs[0]
		color_img = imgs[1]
		control_img = imgs[2]
		t_h = int(imgs[3])
		t_c = Time.get_ticks_msec()
	_make_terrain()
	var t_t := Time.get_ticks_msec()
	if cache_hit:
		# load_directory(), not the data_directory property: assigning that
		# once the node is in the tree crashes Terrain3D 1.1.0 (SIGFPE).
		terrain.data.load_directory(cache_dir)
	else:
		# Map pixel (0, 0) is the north-west corner. Image pixels sit at vertex
		# positions, so the pixel centre at (k + 0.5) * step from the edge in the
		# DEM grid lands within half a sample of where it belongs: irrelevant at 30 m.
		var corner := Vector3(-half_size, 0.0, -half_size)
		terrain.data.import_images([height_img, control_img, color_img], corner, hmin, hmax - hmin)
		DirAccess.make_dir_recursive_absolute(cache_dir)
		for f in DirAccess.get_files_at(cache_dir):
			DirAccess.remove_absolute(cache_dir.path_join(f))
		terrain.data.save_directory(cache_dir)
		var kf := FileAccess.open(CACHE_DIR + "key.txt", FileAccess.WRITE)
		if kf:
			kf.store_string(cache_key)
			kf.close()
	terrain.light_target = sun
	load_ms = Time.get_ticks_msec() - t0
	print("TerrainWorld: %d x %d vertices @ %.1f m, region %d, %d regions, %.0f..%.0f m MSL, load %d ms (%s; height %d, colour+control %d, setup %d, import/load %d)" % [
		m, m, terrain.vertex_spacing, terrain.region_size, terrain.data.get_region_count(), hmin, hmax, load_ms,
		"region cache" if cache_hit else "built from data, cache saved", t_h - t0, t_c - t_h, t_t - t_c, Time.get_ticks_msec() - t_t])


## Key of the region cache: the data files' sizes and modification times,
## plus a version to bump when the import itself changes.
func _cache_key() -> String:
	var parts := ["v1", str(VERTEX_SPACING), str(REGION_SIZE)]
	for f: String in ["terrain.json", "terrain.r16", "control.bin.z", "colormap.png"]:
		var path := DATA_DIR + f
		var fa := FileAccess.open(path, FileAccess.READ)
		parts.append("%s:%d:%d" % [f, fa.get_length() if fa else -1, FileAccess.get_modified_time(path)])
	return "|".join(parts)


## The three Terrain3D import images from the data files: [height, colour,
## control, ticks after the height]. Height: r16 -> 0..1 float image,
## upsampled to the mesh resolution (the 0..1 -> metres mapping is done by
## import_images(offset, scale)).
func _read_images(n: int, m: int) -> Array:
	var raw := FileAccess.get_file_as_bytes(DATA_DIR + "terrain.r16")
	assert(raw.size() == n * n * 2, "terrain.r16 size does not match terrain.json")
	var height_img := Image.create_from_data(n, n, false, Image.FORMAT_R16, raw)
	height_img.convert(Image.FORMAT_RF)
	height_img.resize(m, m, Image.INTERPOLATE_CUBIC)
	var t_h := Time.get_ticks_msec()

	var color_img := Image.load_from_file(ProjectSettings.globalize_path(DATA_DIR + "colormap.png"))
	color_img.convert(Image.FORMAT_RGBA8)
	color_img.resize(m, m, Image.INTERPOLATE_BILINEAR)

	# Control map: ground material per vertex, precomputed at full resolution
	# by the DEM build (uint32 Terrain3D bit layout, stored in an RF image).
	var control_z := FileAccess.get_file_as_bytes(DATA_DIR + "control.bin.z")
	var control_raw := control_z.decompress(m * m * 4, FileAccess.COMPRESSION_DEFLATE)
	assert(control_raw.size() == m * m * 4, "control.bin.z does not match the vertex grid")
	var control_img := Image.create_from_data(m, m, false, Image.FORMAT_RF, control_raw)
	return [height_img, color_img, control_img, t_h]


func _make_terrain() -> void:
	terrain = ClassDB.instantiate("Terrain3D")
	terrain.name = "Terrain3D"
	# Collision off for now: the flight model only needs ground_height().
	# M3's crosshair geolocation should ray-march ground_height() (exact and
	# cheap) rather than build a 51 M-vertex physics heightfield.
	terrain.collision_mode = 0
	terrain.free_editor_textures = false
	# LOD rings: each doubles the clipmap's reach. The default (7) ends ~25 km
	# from the camera, and its outer ring renders the flat background unevenly
	# (dark patches, gaps showing the skirt). From 25k ft the horizon is far
	# beyond that, so push the ring out into the haze. Cost: a few thousand
	# coarse triangles per extra ring.
	terrain.mesh_lods = 9
	add_child(terrain)   # Terrain3D creates its material/data once in the tree
	# Region size and spacing only stick once the data object exists.
	terrain.region_size = REGION_SIZE
	terrain.vertex_spacing = VERTEX_SPACING
	# Background outside the regions: Terrain3D's FLAT background, lifted to
	# the base level via its `ground_level` uniform (metres), so the plain
	# continues the eased-down DEM margin with no seam. With NONE, or FLAT at
	# the default y = 0, the mesh drops ~735 m at the region border and the
	# slanted wall shows as a dark band around the map.
	terrain.material.world_background = 1   # FLAT
	terrain.material.set_shader_param("ground_level", base_height)
	terrain.material.auto_shader_enabled = false
	# Height-based texture blending: Terrain3D's default (0.5) gives razor
	# edges between materials; low values let gravel fringe into sand.
	terrain.material.set_shader_param("blend_sharpness", 0.15)
	# Macro variation: two shader-noise tint layers that break up the plain at
	# the 10-100 m scale (between texture grain and the 16 m colour map).
	# Multipliers <= 1: patches of darker varnish and slightly paler dust.
	terrain.material.macro_variation_enabled = true
	terrain.material.set_shader_param("macro_variation1", Color(0.80, 0.78, 0.76))
	terrain.material.set_shader_param("macro_variation2", Color(0.94, 0.93, 0.92))
	terrain.material.set_shader_param("noise1_scale", 0.15)
	terrain.material.set_shader_param("noise2_scale", 0.5)
	_install_ir_terrain_shader()
	_load_ground_textures()


## Infrared: Terrain3D generates its shader from the material settings
## above. Take that code (shader override), add the IR branch from
## render/ir.gdshaderinc and hand it back, so the thermal camera sees each
## pixel's ground material as a temperature. Ground texture slot = thermal
## class (ThermalModel.Cls 0-6), blended with the same weights as the
## albedo; the normal map stays, so sun-facing slopes heat up.
## If Terrain3D's code changes shape (a plugin update), the IR branch is
## skipped with a warning and the terrain simply renders untextured-warm.
var ir_terrain_ok := false
func _install_ir_terrain_shader() -> void:
	terrain.material.shader_override_enabled = true
	var sh: Shader = terrain.material.shader_override
	if sh == null or sh.code == "":
		push_warning("TerrainWorld: no Terrain3D shader code to extend for IR")
		return
	var code := sh.code
	var edits := [
		["skip_vertex_transform;\n", "skip_vertex_transform;\n#include \"res://render/ir.gdshaderinc\"\n", 1],
		["\tfloat total_weight;\n", "\tfloat total_weight;\n\tvec2 ir;\n", 1],
		["material(vec4(0.0), vec4(0.0), 0., 0., 0., 0.)", "material(vec4(0.0), vec4(0.0), 0., 0., 0., 0., vec2(0.))", 1],
		["\t\tmat.total_weight += id_weight;\n", "\t\tmat.total_weight += id_weight;\n\t\tmat.ir = fma(ir_class(id), vec2(id_weight), mat.ir);\n", 2],
		["\tmat.ao_affect *= weight_inv;\n", "\tmat.ao_affect *= weight_inv;\n\tmat.ir *= weight_inv;\n", 1],
		["\tAO_LIGHT_AFFECT = mat.ao_affect;\n", "\tAO_LIGHT_AFFECT = mat.ao_affect;\n\tif (ir_camera(CAMERA_VISIBLE_LAYERS)) {\n\t\tALBEDO = vec3(ir_absorb(mat.ir.y, ALBEDO) * ir_sun_k);\n\t\tEMISSION = vec3(mat.ir.x);\n\t\tROUGHNESS = 1.0;\n\t\tSPECULAR = 0.0;\n\t\tAO = 1.0;\n\t}\n", 1],
	]
	for e: Array in edits:
		if code.count(e[0]) != int(e[2]):
			push_warning("TerrainWorld: Terrain3D shader layout changed (%s found %d times, want %d): IR terrain disabled" % [
				String(e[0]).strip_edges(), code.count(e[0]), e[2]])
			terrain.material.shader_override_enabled = false
			return
		code = code.replace(e[0], e[1])
	var ir_sh := Shader.new()
	ir_sh.code = code
	terrain.material.shader_override = ir_sh
	ir_terrain_ok = true


## Ground materials from data/textures/ (built by tools/textures/pack.py).
## Slot = material id in the control map. Textures are block-compressed (BC3)
## here at load: 12 maps x 1K, ~1.4 MB each in VRAM instead of 5.6 MB.
## Tone is baked into the textures, so albedo_color stays white.
func _load_ground_textures() -> void:
	var mats: Array = JSON.parse_string(FileAccess.get_file_as_string(TEXTURE_DIR + "materials.json"))
	for mat: Dictionary in mats:
		var tex: Resource = ClassDB.instantiate("Terrain3DTextureAsset")
		tex.name = mat.name
		tex.albedo_texture = _load_texture(TEXTURE_DIR + mat.albedo_height)
		tex.normal_texture = _load_texture(TEXTURE_DIR + mat.normal_rough)
		tex.uv_scale = UV_PER_TILE / float(mat.tile_m)
		tex.normal_depth = float(mat.normal_depth)
		# Random per-tile rotation/shift hides the repeat at medium zoom.
		tex.detiling_rotation = 0.4
		tex.detiling_shift = 0.25
		terrain.assets.set_texture_asset(int(mat.slot), tex)
		if int(mat.slot) == 0:
			plain_albedo = Color(mat.tone_srgb[0], mat.tone_srgb[1], mat.tone_srgb[2])


func _load_texture(path: String) -> ImageTexture:
	var img := Image.load_from_file(ProjectSettings.globalize_path(path))
	img.convert(Image.FORMAT_RGBA8)
	img.generate_mipmaps()
	img.compress(Image.COMPRESS_S3TC, Image.COMPRESS_SOURCE_GENERIC)
	# Godot picks DXT1 when alpha is fully opaque (e.g. a flat height or
	# roughness channel), and Terrain3D rejects mixed formats in one array.
	if img.get_format() != Image.FORMAT_DXT5:
		push_error("%s compressed to format %d, not DXT5: its alpha channel is constant" % [path, img.get_format()])
	return ImageTexture.create_from_image(img)


## The oasis river's low-flow stream: a flat ribbon along the centreline of
## data/world/river.json, laid on the carved bed. Stops where the bed carve
## fades out in the map-edge margin. Its shape is data, so M3/M4 can query it
## (water is a distinct thermal material) and M6 can route fords across it.
var river: Dictionary = {}


func _build_river_water() -> void:
	if not FileAccess.file_exists(WORLD_DIR + "river.json"):
		return
	river = JSON.parse_string(FileAccess.get_file_as_string(WORLD_DIR + "river.json"))
	var hw := float(river.water_half_width_m)
	var limit := half_size - 2000.0   # inside the eased margin, where the bed is carved
	var pts: Array[Vector3] = []
	for p: Array in river.points:
		var x := float(p[0])
		var z := -float(p[1])
		if absf(x) > limit or absf(z) > limit:
			continue
		# The rendered bed is the cubic-upsampled carve, a little off the
		# polyline's exact bed height: never let the water dip under it.
		var y := maxf(float(p[2]), ground_height(x, z)) + WATER_DEPTH
		pts.append(Vector3(x, y, z))
	if pts.size() < 2:
		return
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	for i in pts.size() - 1:
		var a := pts[i]
		var b := pts[i + 1]
		var side := Vector3(b.z - a.z, 0.0, a.x - b.x).normalized() * hw
		# Two triangles per segment. Godot front faces are clockwise as seen by
		# the camera, i.e. clockwise seen from above here (the first attempt
		# was counter-clockwise and the ribbon was culled from every view).
		for v: Vector3 in [a - side, b + side, b - side, a - side, a + side, b + side]:
			st.add_vertex(v)
	# Silty, shallow: dark olive, not blue. IR: water (sim/thermal_model.gd).
	var mat := WorldMaterial.solid(Color(0.13, 0.17, 0.15), 0.08, 0.6, ThermalModel.Cls.WATER)
	var mi := MeshInstance3D.new()
	mi.name = "RiverWater"
	mi.mesh = st.commit()
	mi.material_override = mat
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


## A flat ring of ground around the map, at the base level the DEM margin is
## eased to. It must NOT extend under the map: base is the 10th-percentile
## height, so a full plane would hide every lower patch of terrain (it hid
## most of the western plain in the first try). Haze hides the outer edge.
func _build_skirt() -> void:
	var o := SKIRT_SIZE * 0.5
	var i := half_size
	# Four quads: north, south, west, east strips. Wound to face up.
	var rects := [
		Rect2(-o, -o, 2.0 * o, o - i),       # north (x, z, w, d)
		Rect2(-o, i, 2.0 * o, o - i),        # south
		Rect2(-o, -i, o - i, 2.0 * i),       # west
		Rect2(i, -i, o - i, 2.0 * i),        # east
	]
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	st.set_normal(Vector3.UP)
	for r: Rect2 in rects:
		var a := Vector3(r.position.x, 0.0, r.position.y)
		var b := Vector3(r.end.x, 0.0, r.position.y)
		var c := Vector3(r.end.x, 0.0, r.end.y)
		var d := Vector3(r.position.x, 0.0, r.end.y)
		for v: Vector3 in [a, b, c, a, c, d]:
			st.add_vertex(v)
	var mat := WorldMaterial.solid(plain_albedo, 1.0, 0.5, ThermalModel.Cls.PLAIN)
	var mi := MeshInstance3D.new()
	mi.name = "Skirt"
	mi.mesh = st.commit()
	mi.material_override = mat
	# Slightly below the Terrain3D background (which covers it as far as the
	# clipmap reaches) so the two never z-fight.
	mi.position.y = base_height - 3.0
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mi)


func _build_environment() -> void:
	sky_mat = ShaderMaterial.new()
	sky_mat.shader = load("res://world/sky.gdshader")
	var sky_res := Sky.new()
	sky_res.sky_material = sky_mat
	# Radiance is re-rendered only when SkyController changes the sky (the sun
	# moves slowly), spread over frames rather than all at once.
	sky_res.process_mode = Sky.PROCESS_MODE_INCREMENTAL

	environment = Environment.new()
	environment.background_mode = Environment.BG_SKY
	environment.sky = sky_res
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	environment.ambient_light_energy = 0.6
	environment.tonemap_mode = Environment.TONE_MAPPER_ACES
	environment.tonemap_exposure = 0.95
	# Haze: what makes 5-10 km slant ranges read as distance, and hides the
	# skirt's edge. Dusty desert air: slightly warmer than the M1 grey.
	environment.fog_enabled = true
	environment.fog_light_color = Color(0.74, 0.72, 0.68)
	environment.fog_density = 0.00003
	environment.fog_aerial_perspective = 0.6
	environment.fog_sky_affect = 0.25
	var we := WorldEnvironment.new()
	we.environment = environment
	add_child(we)

	sun = DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38.0, 140.0, 0.0)
	sun.light_energy = 1.25
	sun.light_color = Color(1.0, 0.96, 0.9)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 2500.0
	add_child(sun)
	sky = SkyController.new()
	sky.name = "Sky"
	sky.sun = sun
	sky.environment = environment
	sky.sky_mat = sky_mat
	add_child(sky)
