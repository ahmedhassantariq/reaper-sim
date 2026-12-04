extends SceneTree
## Headless acceptance checks for the M2 terrain seam.
##   godot --headless --path . --script res://tests/terrain_tests.gd   # exit 0 = pass
##
## What is checked, and why:
##  - The terrain loads, with the expected region count and in reasonable time.
##  - ground_height() matches the DEM file itself (decoded independently here)
##    at random points. This catches flipped axes (north must be -Z), offsets,
##    and wrong height scaling, which would all look "fine" in a screenshot.
##  - Outside the map ground_height() returns the skirt level, not NaN.
##  - The default spawn is safely above the highest terrain.

var PLAY_HALF := 20000.0     ## half the play area; set from terrain.json play_area_m in _run

var _results: Array[String] = []
var _failures := 0


var _world: TerrainWorld


func _initialize() -> void:
	_world = TerrainWorld.new()
	root.add_child(_world)
	# _ready (which loads the terrain) runs once the tree starts processing.
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	var world := _world
	if world.terrain == null or world.meta.is_empty() or world.terrain.data.get_region_count() == 0:
		print("FAIL  terrain did not load")
		quit(1)
		return
	PLAY_HALF = float(world.meta.get("play_area_m", 20000.0)) * 0.5
	_check_load(world)
	_check_heights_match_dem(world)
	_check_outside(world)
	_check_spawn(world)
	_check_control_map(world)
	_check_textures(world)
	_check_river(world)
	_check_town_pad(world)
	_check_raycast(world)
	_check_geo(world)
	_check_roads(world)
	_check_town(world)
	_check_villages(world)
	_check_sun(world)
	_check_vegetation(world)
	_check_drone_model()
	_check_ir_terrain(world)
	_check_people_and_debris(world)
	print("\n==== TERRAIN RESULTS ====")
	for r in _results:
		print(r)
	print("FAILURES: %d" % _failures)
	quit(1 if _failures > 0 else 0)


func _report(name: String, ok: bool, detail: String) -> void:
	_results.append("%s  %-34s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures += 1


## The IR branch is spliced into Terrain3D's generated shader by text
## edits (TerrainWorld._install_ir_terrain_shader). A plugin update that
## changes that code must fail here, not silently turn the IR terrain off.
func _check_ir_terrain(w: TerrainWorld) -> void:
	var sh: Shader = w.terrain.material.shader_override
	var code := sh.code if sh else ""
	var hooks := code.count("ir_class(id)")
	_report("IR terrain shader", w.ir_terrain_ok and w.terrain.material.shader_override_enabled and hooks == 2 and code.contains("ir_camera(CAMERA_VISIBLE_LAYERS)"),
		"Terrain3D shader extended: %s, %d texture-blend hooks (expect 2), %d chars" % [w.ir_terrain_ok, hooks, code.length()])


## People (MakeHuman models, tools/models/make_people.py) and pre-fractured
## houses (tools/models/fracture_houses.py) are data the strike effects
## depend on: every house shape must have chunks with collision hulls.
func _check_people_and_debris(w: TerrainWorld) -> void:
	var n := w.people.persons.size() if w.people else 0
	# The crowd draws from vertex animation textures baked from the models
	# (tools/models/bake_people_vat.gd): every variant in use needs all three
	# clips baked, and both textures on disk.
	var anims_ok := w.people != null and not w.people.vat_meta.is_empty()
	for p: Dictionary in (w.people.persons if w.people else []):
		var vm: Dictionary = w.people.vat_meta.variants.get(p.variant, {})
		for a in ["walk", "idle", "down"]:
			if not (vm.get("anims", {}) as Dictionary).has(a):
				anims_ok = false
		for t in ["_pos.res", "_nrm.res"]:
			if not ResourceLoader.exists(PeopleManager.VAT_DIR + str(p.variant) + t):
				anims_ok = false
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://assets/models/house/fractured/fractured.json"))
	var shapes_used := {}
	for h: Dictionary in w.town.houses:
		shapes_used[h.shape] = true
	var missing: Array = []
	var chunks := 0
	var no_hull := 0
	for sh: String in shapes_used:
		if not meta.shapes.has(sh) or not ResourceLoader.exists("res://assets/models/house/fractured/%s.glb" % sh):
			missing.append(sh)
			continue
		for c: Dictionary in meta.shapes[sh].chunk_data:
			chunks += 1
			if (c.get("hull", []) as Array).size() < 4:
				no_hull += 1
	_report("people and debris data", n >= 100 and anims_ok and missing.is_empty() and no_hull == 0,
		"%d people (walk/idle/down: %s), %d house shapes fractured into %d chunks, %d without hull, missing %s" % [
			n, anims_ok, shapes_used.size(), chunks, no_hull, str(missing)])


func _check_load(w: TerrainWorld) -> void:
	var regions: int = w.terrain.data.get_region_count()
	var per_side := ceili(float(w.meta.size_m) / (TerrainWorld.VERTEX_SPACING * TerrainWorld.REGION_SIZE))
	# From the region cache (user://terrain_cache) a start must stay quick;
	# the first start after a data rebuild builds the regions and saves them.
	var limit := 15000 if w.cache_hit else 60000
	_report("terrain loads", regions == per_side * per_side and w.load_ms < limit,
		"%d regions (expect %d), load %d ms (%s)" % [regions, per_side * per_side, w.load_ms,
			"region cache" if w.cache_hit else "built and cached"])


## Independent decode of terrain.r16 with bilinear sampling on the 16 m grid.
## The world upsamples bicubically, so the two differ slightly on curved
## slopes; a sign/axis/scale bug would show up as tens to hundreds of metres.
func _check_heights_match_dem(w: TerrainWorld) -> void:
	var m := w.meta
	var n := int(m.samples)
	var step := float(m.step_m)
	var hmin := float(m.height_min_m)
	var span := float(m.height_max_m) - hmin
	var raw := FileAccess.get_file_as_bytes(TerrainWorld.DATA_DIR + "terrain.r16")
	var rng := RandomNumberGenerator.new()
	rng.seed = 11
	var worst := 0.0
	var sq := 0.0
	var count := 400
	var relief := Vector2(INF, -INF)
	for i in count:
		var x := rng.randf_range(-PLAY_HALF, PLAY_HALF)
		var z := rng.randf_range(-PLAY_HALF, PLAY_HALF)
		# Sample k sits at k * step + sample_offset_m from the north-west corner.
		var off := float(m.get("sample_offset_m", step * 0.5))
		var fc := (x + w.half_size - off) / step
		var fr := (z + w.half_size - off) / step
		var c0 := floori(fc)
		var r0 := floori(fr)
		var tx := fc - c0
		var tz := fr - r0
		var h00 := _r16(raw, n, r0, c0)
		var h01 := _r16(raw, n, r0, c0 + 1)
		var h10 := _r16(raw, n, r0 + 1, c0)
		var h11 := _r16(raw, n, r0 + 1, c0 + 1)
		var ref := hmin + span * lerpf(lerpf(h00, h01, tx), lerpf(h10, h11, tx), tz)
		var got := w.ground_height(x, z)
		var d := absf(got - ref)
		worst = maxf(worst, d)
		sq += d * d
		relief = Vector2(minf(relief.x, got), maxf(relief.y, got))
	var rms := sqrt(sq / count)
	_report("ground_height matches DEM", rms < 1.0 and worst < 8.0,
		"%d pts: RMS %.2f m, worst %.2f m; play-area relief %.0f..%.0f m" % [count, rms, worst, relief.x, relief.y])


func _r16(raw: PackedByteArray, n: int, r: int, c: int) -> float:
	r = clampi(r, 0, n - 1)
	c = clampi(c, 0, n - 1)
	return float(raw.decode_u16((r * n + c) * 2)) / 65535.0


func _check_outside(w: TerrainWorld) -> void:
	# Points beyond the map square (half_size + 5 km) and far out.
	var o := w.half_size + 5000.0
	var pts := [Vector2(o, 0), Vector2(0, -o), Vector2(-50000, 50000)]
	var ok := true
	for p: Vector2 in pts:
		var h := w.ground_height(p.x, p.y)
		ok = ok and is_equal_approx(h, w.base_height)
	# Just inside the edge the eased margin should meet the skirt level.
	var edge := w.ground_height(w.half_size - 10.0, 3000.0)
	ok = ok and absf(edge - w.base_height) < 2.0
	_report("outside map = skirt level", ok, "base %.1f m, 10 m inside east edge %.1f m" % [w.base_height, edge])


func _check_spawn(w: TerrainWorld) -> void:
	var a := Aircraft.new()
	var sp: Vector3 = a.spawn_position
	a.free()
	var gh := w.ground_height(sp.x, sp.z)
	# Highest terrain anywhere in the play area, on a 100 m grid.
	var top := -INF
	var ph := int(PLAY_HALF)
	for gx in range(-ph, ph + 1, 100):
		for gz in range(-ph, ph + 1, 100):
			top = maxf(top, w.ground_height(gx, gz))
	_report("spawn clear of terrain", sp.y - gh > 2000.0 and sp.y - top > 1500.0,
		"spawn %.0f m MSL, %.0f m AGL; highest play-area terrain %.0f m" % [sp.y, sp.y - gh, top])


## The control map (ground material per vertex) survives the trip from the
## DEM build into Terrain3D bit-for-bit and on the right vertices. It travels
## as uint32 bits inside a float32 image, so a NaN-canonicalising step or an
## off-by-one in placement would silently scramble materials.
func _check_control_map(w: TerrainWorld) -> void:
	var m := int(round(float(w.meta.size_m) / TerrainWorld.VERTEX_SPACING))
	var raw := FileAccess.get_file_as_bytes(TerrainWorld.DATA_DIR + "control.bin.z").decompress(m * m * 4, FileAccess.COMPRESSION_DEFLATE)
	var rng := RandomNumberGenerator.new()
	rng.seed = 23
	var mismatches := 0
	var bad_ids := 0
	var n_mats: int = (JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.TEXTURE_DIR + "materials.json")) as Array).size()
	var counts := []
	counts.resize(n_mats)
	counts.fill(0)
	var n := 2000
	for i in n:
		var col := rng.randi_range(0, m - 1)
		var row := rng.randi_range(0, m - 1)
		var want := raw.decode_u32((row * m + col) * 4)
		var pos := Vector3(-w.half_size + col * TerrainWorld.VERTEX_SPACING, 0.0, -w.half_size + row * TerrainWorld.VERTEX_SPACING)
		var got: int = w.terrain.data.get_control(pos)
		if got != want:
			mismatches += 1
		var base := (want >> 27) & 0x1F
		var over := (want >> 22) & 0x1F
		if base >= n_mats or over >= n_mats:
			bad_ids += 1
		else:
			counts[base] += 1
	_report("control map matches build", mismatches == 0 and bad_ids == 0,
		"%d vertices: %d mismatches, %d bad ids; base plain/rock/sand %.0f/%.0f/%.0f %%" % [
			n, mismatches, bad_ids, 100.0 * counts[0] / n, 100.0 * counts[1] / n, 100.0 * counts[2] / n])


func _check_textures(w: TerrainWorld) -> void:
	var count: int = w.terrain.assets.get_texture_count()
	var expected: int = (JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.TEXTURE_DIR + "materials.json")) as Array).size()
	var ok := count == expected
	var fmt := -1
	for i in count:
		var t: Texture2D = w.terrain.assets.get_texture_asset(i).albedo_texture
		fmt = t.get_image().get_format() if t else -1
		ok = ok and fmt == Image.FORMAT_DXT5
	_report("ground textures loaded", ok, "%d texture assets (expect %d), albedo format %d (DXT5 = %d)" % [count, expected, fmt, Image.FORMAT_DXT5])


## The carved riverbed, as the flight model and cameras see it (ground_height),
## runs downhill all the way across the play area, and the centreline is
## painted as bed material. Water flowing uphill would be the first thing a
## player notices from 15,000 ft; a buried bed means the town pad or the
## edge blend overwrote the carve.
func _check_river(w: TerrainWorld) -> void:
	var river: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "river.json"))
	var prev := INF
	var worst_rise := 0.0
	var first := NAN
	var last := NAN
	var count := 0
	var bed_paint := 0
	var buried := 0.0
	for p: Array in river.points:
		var x := float(p[0])
		var z := -float(p[1])
		if absf(x) > PLAY_HALF or absf(z) > PLAY_HALF:
			continue
		var gh := w.ground_height(x, z)
		if prev != INF:
			worst_rise = maxf(worst_rise, gh - prev)
		prev = minf(prev, gh)
		if is_nan(first):
			first = gh
		last = gh
		buried = maxf(buried, gh - float(p[2]))
		var base: int = (w.terrain.data.get_control(Vector3(x, 0.0, z)) >> 27) & 0x1F
		if base == 2 or base == 5:   # sand bed or damp bank
			bed_paint += 1
		count += 1
	var ok := count > 400 and worst_rise < 0.5 and buried < 1.0 and bed_paint > count * 0.9
	_report("river bed runs downhill", ok,
		"%d pts in play area, %.0f -> %.0f m, worst local rise %.2f m, ground above bed max %.2f m, bed-painted %d %%" % [
			count, first, last, worst_rise, buried, 100 * bed_paint / maxi(count, 1)])


func _check_town_pad(w: TerrainWorld) -> void:
	var site: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "town_site.json"))
	var c := Vector2(site.centre_east_north[0], -float(site.centre_east_north[1]))
	var r := float(site.radius_m) - 20.0
	var hs: Array[float] = []
	for ring in 6:
		for k in 24:
			var a := TAU * k / 24.0
			var q := c + Vector2.from_angle(a) * r * ring / 5.0
			hs.append(w.ground_height(q.x, q.y))
	var mean := 0.0
	for h in hs:
		mean += h
	mean /= hs.size()
	var sd := 0.0
	for h in hs:
		sd += (h - mean) * (h - mean)
	sd = sqrt(sd / hs.size())
	_report("town pad level", sd < 0.5 and absf(mean - float(site.pad_height_m)) < 1.0,
		"%d pts within %.0f m: mean %.1f m (pad %.1f), std %.2f m" % [hs.size(), r, mean, float(site.pad_height_m), sd])


## The sensor's crosshair-to-coordinates query (TerrainWorld.raycast): from a
## typical orbit position, rays at sensor depression angles must land on the
## ground (height error ~0), on the ray, and be the FIRST crossing (no ground
## above the ray before the hit: a ridge in front must win over the valley
## behind it).
func _check_raycast(w: TerrainWorld) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var worst_h := 0.0
	var worst_line := 0.0
	var early := 0
	var hits := 0
	var n := 200
	for i in n:
		var o := Vector3(rng.randf_range(-8000, 8000), 4572.0, rng.randf_range(-8000, 8000))
		var az := rng.randf() * TAU
		var dep := deg_to_rad(rng.randf_range(15.0, 80.0))
		var d := Vector3(sin(az) * cos(dep), -sin(dep), -cos(az) * cos(dep))
		var p := w.raycast(o, d)
		if not p.is_finite():
			continue
		hits += 1
		worst_h = maxf(worst_h, absf(p.y - w.ground_height(p.x, p.z)))
		var t := (p - o).dot(d)
		worst_line = maxf(worst_line, (o + d * t).distance_to(p))
		for k in range(1, 50):
			var q := o + d * (t * k / 50.0 - 0.5)
			if q.y < w.ground_height(q.x, q.z) - 0.05:
				early += 1
				break
	_report("sensor raycast", hits > n * 0.9 and worst_h < 0.05 and worst_line < 0.1 and early == 0,
		"%d/%d hits, height err max %.3f m, off-ray max %.3f m, missed earlier crossings %d" % [hits, n, worst_h, worst_line, early])


## Displayed coordinates: the map centre is the DEM crop centre, and 1 km of
## northing/easting is the right fraction of a degree (WGS84 at 30.4 N).
func _check_geo(w: TerrainWorld) -> void:
	var g := w.geo
	var c := g.to_latlon(Vector3.ZERO)
	var n1 := g.to_latlon(Vector3(0, 0, -1000.0))   # 1 km north (-Z)
	var e1 := g.to_latlon(Vector3(1000.0, 0, 0))    # 1 km east
	var back := g.to_world(n1.x, e1.y)
	# to_latlon returns a Vector2, which is single precision: ~4e-6 deg (~0.4 m)
	# quantisation at these magnitudes, below the 0.1" (~3 m) display resolution.
	var ok := absf(c.x - float(w.meta.centre_lat)) < 1e-5 and absf(c.y - float(w.meta.centre_lon)) < 1e-5
	ok = ok and n1.x > c.x and e1.y > c.y
	# WGS84 at 30.425 N: 110,860 m per degree of latitude, 96,073 m per degree
	# of longitude (111,412.84 cos(lat) - 93.5 cos(3 lat)).
	ok = ok and absf((n1.x - c.x) * 110860.0 - 1000.0) < 5.0 and absf((e1.y - c.y) * 96073.0 - 1000.0) < 5.0
	ok = ok and back.distance_to(Vector3(1000.0, 0, -1000.0)) < 1.0   # float32 round trip
	_report("geo coordinates", ok, "centre %s %s; 1 km N = %.5f deg lat, 1 km E = %.5f deg lon" % [
		GeoRef.dms(c.x, true), GeoRef.dms(c.y, false), n1.x - c.x, e1.y - c.y])


## Road network (data/world/roads.json, the graph M6 traffic will drive):
## the highway and piste start exactly at the town centre and end on the map
## edge, no 100 m stretch is steeper than 12 % on the ground the game uses,
## and paved roads cross the river rather than run along its bed.
func _check_roads(w: TerrainWorld) -> void:
	var doc: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "roads.json"))
	var site: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "town_site.json"))
	var river: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "river.json"))
	var centre := Vector2(float(site.centre_east_north[0]), float(site.centre_east_north[1]))
	var riv := PackedVector2Array()
	for q: Array in river.points:
		riv.append(Vector2(float(q[0]), float(q[1])))
	var ok := true
	var worst_grade := 0.0
	var in_bed := 0
	var n_pts := 0
	var n_inter := 0
	for r: Dictionary in doc.roads:
		if not (r["class"] in ["paved", "gravel"]):
			continue
		n_inter += 1
		var pts: Array = r.points
		var first := Vector2(float(pts[0][0]), float(pts[0][1]))
		var last := Vector2(float(pts[-1][0]), float(pts[-1][1]))
		ok = ok and first.distance_to(centre) < 0.5
		ok = ok and maxf(absf(last.x), absf(last.y)) > w.half_size - 1.0
		var hs: Array[float] = []
		for q: Array in pts:
			hs.append(w.ground_height(float(q[0]), -float(q[1])))
		var k := 12   # ~100 m at 8 m spacing
		for i in range(0, hs.size() - k):
			worst_grade = maxf(worst_grade, absf(hs[i + k] - hs[i]) / (k * 8.0))
		if r["class"] == "paved":
			for i in range(0, pts.size(), 4):
				var p := Vector2(float(pts[i][0]), float(pts[i][1]))
				n_pts += 1
				var dmin := INF
				for j in range(0, riv.size(), 2):
					dmin = minf(dmin, p.distance_to(riv[j]))
				if dmin < 25.0:
					in_bed += 1
	var bed_frac := float(in_bed) / maxi(n_pts, 1)
	_report("road network", ok and n_inter == 3 and worst_grade < 0.12 and bed_frac < 0.02 and w.roads.get_child_count() >= 3,
		"%d inter-town roads joined at the town, worst 100 m grade %.1f %%, paved points in riverbed %.1f %%, %d ribbon meshes" % [
			n_inter, worst_grade * 100.0, bed_frac * 100.0, w.roads.get_child_count()])


## The town (data/world/town.json): built, standing on the levelled pad
## inside the site, with the mosque and its square minaret.
func _check_town(w: TerrainWorld) -> void:
	var t: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "town.json"))
	var site: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "town_site.json"))
	var c := Vector2(float(site.centre_east_north[0]), float(site.centre_east_north[1]))
	var outside := 0
	var off_pad := 0.0
	var counts := {}
	for b: Dictionary in t.boxes:
		counts[b.kind] = counts.get(b.kind, 0) + 1
		var p := Vector2(float(b.c[0]), float(b.c[1]))
		if p.distance_to(c) > float(site.radius_m):
			outside += 1
		if b.kind == "house":
			off_pad = maxf(off_pad, absf(w.ground_height(p.x, -p.y) - float(site.pad_height_m)))
	var ok: bool = outside == 0 and off_pad < 0.05 and counts.get("minaret", 0) == 1 and counts.get("mosque_hall", 0) == 1
	ok = ok and counts.get("house", 0) > 200 and w.town.get_child_count() >= 4
	# Every house row is filled with model houses (CC-BY pack), >= 1 per row.
	ok = ok and w.town.house_instances >= counts.get("house", 0)
	_report("town", ok, "%d house rows -> %d model houses, %d walls, %d stalls, mosque + minaret; %d boxes outside site, house ground off pad %.2f m" % [
		counts.get("house", 0), w.town.house_instances, counts.get("wall", 0), counts.get("stall", 0), outside, off_pad])


## Villages of the 49 km map (extend_world.py sites, build_villages.py
## layouts, both in data/world): each inside the play area, all boxes inside
## its site, houses on the levelled pad, a mosque with a minaret, and its
## houses built as model houses; the highway or piste passes through it.
func _check_villages(w: TerrainWorld) -> void:
	var t: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "town.json"))
	var vs: Array = t.get("villages", [])
	var roads: Array = (JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "roads.json")) as Dictionary).roads
	var ok := vs.size() == 3
	var parts: Array = []
	for v: Dictionary in vs:
		var c := Vector2(float(v.centre_east_north[0]), float(v.centre_east_north[1]))
		var outside := 0
		var off_pad := 0.0
		var houses := 0
		var minaret := 0
		for b: Dictionary in v.boxes:
			var p := Vector2(float(b.c[0]), float(b.c[1]))
			if p.distance_to(c) > float(v.radius_m):
				outside += 1
			if b.kind == "house":
				houses += 1
				off_pad = maxf(off_pad, absf(w.ground_height(p.x, -p.y) - float(v.ground_m)))
			if b.kind == "minaret":
				minaret += 1
		var road_d := INF
		for r: Dictionary in roads:
			if r["class"] in ["paved", "gravel"]:
				for q: Array in r.points:
					road_d = minf(road_d, c.distance_to(Vector2(float(q[0]), float(q[1]))))
		var in_play := absf(c.x) + float(v.radius_m) < PLAY_HALF and absf(c.y) + float(v.radius_m) < PLAY_HALF
		ok = ok and outside == 0 and off_pad < 0.05 and minaret == 1 and houses >= 40 and road_d < 30.0 and in_play
		parts.append("%s %d houses" % [String(v.name).get_slice("_", 1), houses])
		if outside > 0 or off_pad >= 0.05 or road_d >= 30.0:
			parts.append("(outside %d, off pad %.2f m, road %.0f m)" % [outside, off_pad, road_d])
	var built: int = w.town.settlements.size() - 1
	ok = ok and built == vs.size()
	_report("villages", ok, "%d villages built: %s; all on their pads, road through each" % [built, ", ".join(parts)])


## Solar position for the mission date (15 April, day 105) at the map centre:
## noon elevation = 90 - lat + declination (9.4 deg) = 69.0 deg at azimuth 180,
## at about 12:22 UTC (longitude -5.6 deg = +22 min; equation of time ~0).
## The 07:40Z mission start should have a low morning sun in the east.
func _check_sun(w: TerrainWorld) -> void:
	var lat := w.geo.lat0
	var lon := w.geo.lon0
	var best := Vector3(-90, 0, 0)   # elevation, azimuth, utc
	for k in range(0, 24 * 60):
		var u := k * 60.0
		var p := SkyController.solar_position(105, u, lat, lon)
		if p.x > best.x:
			best = Vector3(p.x, p.y, u)
	var start := SkyController.solar_position(105, SkyController.DEFAULT_UTC, lat, lon)
	var ok := absf(best.x - 69.0) < 0.5 and absf(best.y - 180.0) < 3.0 and absf(best.z / 60.0 - (12 * 60 + 22)) < 4.0
	ok = ok and start.x > 20.0 and start.x < 40.0 and start.y > 70.0 and start.y < 120.0
	_report("sun position", ok, "noon el %.1f deg az %.0f at %02d:%02dZ; mission start 07:40Z el %.1f az %.0f" % [
		best.x, best.y, int(best.z / 3600.0), int(best.z / 60.0) % 60, start.x, start.y])


## Scatter data (data/world/vegetation.bin): palms only in the oasis, nothing
## on the paved road or in the town, and every instance standing on the
## ground the game uses (within 1 m; the builder sinks bases 0.25 m).
func _check_vegetation(w: TerrainWorld) -> void:
	var f := FileAccess.get_file_as_bytes(TerrainWorld.WORLD_DIR + "vegetation.bin").to_float32_array()
	var river: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "river.json"))
	var roads: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "roads.json"))
	var site: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "town_site.json"))
	var town_c := Vector2(float(site.centre_east_north[0]), -float(site.centre_east_north[1]))
	var riv := PackedVector2Array()
	for q: Array in river.points:
		riv.append(Vector2(float(q[0]), -float(q[1])))
	var hw_max := 0.0
	for v: float in river.oasis_half_width_m:
		hw_max = maxf(hw_max, v)
	var paved := PackedVector2Array()
	for r: Dictionary in roads.roads:
		if r["class"] == "paved":
			for q: Array in r.points:
				paved.append(Vector2(float(q[0]), -float(q[1])))
	var n := f.size() / 6
	var rng := RandomNumberGenerator.new()
	rng.seed = 9
	var palms_out := 0
	var on_road := 0
	var in_town := 0
	var worst_h := 0.0
	var samples := 1500
	for k in samples:
		var i := rng.randi_range(0, n - 1) * 6
		var p := Vector2(f[i + 1], f[i + 3])
		worst_h = maxf(worst_h, absf(f[i + 2] - w.ground_height(p.x, p.y)))
		if p.distance_to(town_c) < float(site.radius_m):
			in_town += 1
		var dr := INF
		for j in range(0, paved.size(), 2):
			dr = minf(dr, p.distance_to(paved[j]))
		if dr < 3.5:
			on_road += 1
		if int(f[i]) == 0:
			var dv := INF
			for j in range(0, riv.size(), 3):
				dv = minf(dv, p.distance_to(riv[j]))
			if dv > hw_max + 120.0:
				palms_out += 1
	var meta: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(TerrainWorld.WORLD_DIR + "vegetation.json"))
	var ok: bool = int(meta.counts.palm) > 20000 and palms_out == 0 and on_road == 0 and in_town == 0 and worst_h < 1.0
	_report("vegetation scatter", ok, "%d instances (%s); of %d sampled: palms outside oasis %d, on paved road %d, in town %d, height err max %.2f m" % [
		n, str(meta.counts), samples, palms_out, on_road, in_town, worst_h])


## The aircraft model (user's CAD, converted by tools/models/convert_drone.py):
## scaled to the simulated span, and the sensor camera mounted in the
## modelled MTS ball (under and ahead of the CG).
func _check_drone_model() -> void:
	var info := AircraftVisual.load_info()
	var t := SensorTurret.new()
	root.add_child(t)            # _ready reads the mount from the model data
	var ball := Vector3(float(info.sensor_ball[0]), float(info.sensor_ball[1]), float(info.sensor_ball[2]))
	var params := AircraftParams.mq9()
	var ok := absf(float(info.span_m) - params.span) < 0.05 and t.mount.is_equal_approx(ball)
	ok = ok and ball.y < 0.0 and ball.z < -1.0 and ResourceLoader.exists(AircraftVisual.MODEL)
	_report("drone model", ok, "span %.2f m (sim %.1f), length %.2f m, %d tris, sensor mount %s" % [
		float(info.span_m), params.span, float(info.length_m), int(info.triangles), str(t.mount)])
	t.queue_free()
