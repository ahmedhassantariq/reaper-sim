class_name PeopleManager
extends Node3D
## The population of the town and the three villages, with daily routines
## (missions step 1, ground life): MakeHuman figures (assets/models/people,
## built in Blender by tools/models/make_people.py) who live in a house,
## leave it and come back on a rhythm set by the local solar time, walk to the
## market, to neighbours and to the mosque for the five prayers, and drive
## (a parked car's driver walks into a nearby house and back out to it).
##
## Pattern of life, all ESTIMATES for a believable picture, not survey data:
##   - how many people are out of doors follows OUT_PROFILE by local solar
##     hour (empty streets at night, busy mornings, a heat-of-the-day lull,
##     the busiest time in the late afternoon and evening), scaled by role
##     (ROLE_OUT: men, older men, women);
##   - a person at home re-decides every 10-20 min, with a probability that
##     balances outings of ~OUT_MEAN_S against that profile;
##   - outings by role (ACTS): market (town only), visiting a house within
##     300 m, standing outside the house, a stroll to a street corner;
##   - prayer times come from the sun's position (sim/routine.gd); men walk to
##     their settlement's mosque before each prayer (MOSQUE_P), are inside for
##     it and gather outside afterwards.
## Thermal: clothing-surface class PERSON (sim/thermal_model.gd).
##
## Movement: the road graph (data/world/road_graph.json, streets AND alleys)
## with shortest paths precomputed for every node pair at load. A route is
## door -> compound gate -> street network -> gate -> door; people keep to one
## side of the street. They walk through compound walls only on the short
## door-gate legs (an abstraction: at sensor range nobody sees it).
##
## Rendering (performance pass): no node per person. The skinned animations
## are baked into vertex animation textures (tools/models/bake_people_vat.gd);
## each (settlement, model) pair is ONE MultiMesh (culled per settlement), and
## a person out of doors is a slot in it. People indoors or in a car have no
## slot: visible_instance_count shrinks and they cost nothing to draw. Only
## people who moved are rewritten each physics tick, and people far from the
## sensor's look point step at 10 Hz in round-robin groups (as traffic does).
##
## Strike reaction (gameplay abstraction, no gore): inside the weapon's
## blast radius a person is a casualty (lies down, stays); out to twice the
## radius they are knocked down for a few seconds, then get up and run away
## from the burst; people out of doors within PANIC_M hurry home.

const MODELS := "res://assets/models/people/person_%s.glb"
const VAT_DIR := "res://assets/models/people/vat/"
const VARIANTS := ["man_work", "man_casual_a", "man_casual_b", "man_old", "woman_a", "woman_b"]
const ROLE_OF := {"man_work": "man", "man_casual_a": "man", "man_casual_b": "man", "man_old": "elder",
	"woman_a": "woman", "woman_b": "woman"}
const MEN := ["man_work", "man_casual_a", "man_casual_b"]
const GRAPH := "res://data/world/road_graph.json"
const WALK_SPEED := 1.36          ## m/s, the walk cycle's speed (people.json)
const RUN_SPEED := 3.3
const FLOATS := 16                ## per MultiMesh instance: 3x4 transform + custom Color
## Residents per settlement (estimates; the rest of a real population is
## indoors all day and changes nothing the sensor sees).
const RESIDENTS := {"Town": 260}
const VILLAGE_RESIDENTS := 40
## Share of a role's people out of doors by local solar hour (0..23, linear
## in between). ESTIMATES for a Saharan oasis town in spring.
const OUT_PROFILE := [0.01, 0.01, 0.01, 0.01, 0.02, 0.08, 0.20, 0.32, 0.40, 0.42, 0.40, 0.36,
	0.30, 0.18, 0.14, 0.17, 0.28, 0.40, 0.46, 0.42, 0.32, 0.18, 0.08, 0.03]
const ROLE_OUT := {"man": 1.0, "elder": 0.8, "woman": 0.55}
const OUT_MEAN_S := 1800.0        ## mean length of an outing, for the balance
const ACTS := {
	"man": [["market", 0.30], ["visit", 0.20], ["outside", 0.25], ["stroll", 0.25]],
	"elder": [["outside", 0.55], ["visit", 0.20], ["market", 0.15], ["stroll", 0.10]],
	"woman": [["market", 0.40], ["visit", 0.40], ["outside", 0.20]],
}
## Chance a man / an older man goes to the mosque for each prayer (estimates).
const MOSQUE_P := {"fajr": [0.20, 0.60], "dhuhr": [0.30, 0.70], "asr": [0.25, 0.65], "maghrib": [0.40, 0.80], "isha": [0.30, 0.70]}
const MOSQUE_LEAD_H := 25.0 / 60.0   ## the call to go: this long before the prayer
const PRAYER_LEN_H := 12.0 / 60.0
const PANIC_M := 400.0
const FAR_GROUPS := 6
const NEAR_M := 1000.0

enum State { IN, WALK, STAY, KNOCKED, FLEE, DOWN, CAR }

## A mission-scripted person (claim_person) reached where a script command
## sent them (a house, a car, a spot to stand).
signal script_arrived(p: Dictionary)

var world: Node3D
var town: TownBuilder
var traffic: TrafficManager
var persons: Array = []           ## Dictionary per person (see _new_person)
var casualties := 0
var vat_meta := {}                ## vat.json
var crowd_time := 0.0             ## clock of the animation clips (s, sim time)
var focus: Node3D                 ## the sensor's look point (TerrainWorld.set_lod_focus)
var prayers := {}                 ## today's prayer times, local solar hours (Routine.prayer_times)
var sim_ms := 0.0                 ## smoothed cost per physics tick (perf log)
var _rng := RandomNumberGenerator.new()
var _sets: Array = []             ## per settlement: {name, centre, radius, houses: [idx], mosque, stalls, gates}
var _gv := {}                     ## "<group>/<variant>" -> {mm, members, vis, buf, settled}
var _anims := {}                  ## variant -> anims dictionary from vat.json
var _clock := 0.0                 ## game seconds since start
var _last_h := -1.0
var _prayer_day := -1
var _tick := 0
var _ready_to_run := false
# Pedestrian graph (road_graph.json, all edges).
var _gpos := PackedVector3Array()
var _gadj: Array = []             ## node -> Array of [edge, other node]
var _gedges: Array = []           ## {a, b, pts: PackedVector3Array, cum: PackedFloat32Array, len}
var _seg_grid := {}               ## Vector2i(cell) -> Array of [edge, segment]
var _sp_dist: Array = []          ## source node -> PackedFloat32Array of distances
var _sp_prev: Array = []          ## source node -> PackedInt32Array: previous edge on the path (-1 at source)
const CELL_M := 60.0


# ------------------------------------------------------------------ build ---

func build(p_world: Node3D, p_town: TownBuilder) -> void:
	world = p_world
	town = p_town
	_rng.seed = 2026
	if not FileAccess.file_exists(VAT_DIR + "vat.json"):
		push_error("PeopleManager: no baked animations (run tools/models/bake_people_vat.gd)")
		return
	vat_meta = JSON.parse_string(FileAccess.get_file_as_string(VAT_DIR + "vat.json"))
	for v: String in VARIANTS:
		if ResourceLoader.exists(MODELS % v) and (vat_meta.variants as Dictionary).has(v):
			_anims[v] = vat_meta.variants[v].anims
	if _anims.is_empty():
		return
	var t0 := Time.get_ticks_msec()
	_load_graph()
	_load_settlements()
	for si in _sets.size():
		var st: Dictionary = _sets[si]
		if (st.houses as Array).is_empty():
			continue
		var n: int = int(RESIDENTS.get(st.name, VILLAGE_RESIDENTS))
		for i in n:
			var v: String = _anims.keys()[_rng.randi() % _anims.size()]
			var p := _new_person(v, String(st.name), si)
			p.home = int(st.houses[_rng.randi() % (st.houses as Array).size()])
			p.inside = p.home
			p.pos = _door(p.home)
	print("PeopleManager: %d residents in %d settlements, graph %d nodes, built in %d ms" % [
		persons.size(), _sets.size(), _gpos.size(), Time.get_ticks_msec() - t0])


## Drivers: one per vehicle (a man; in the car, or in a house near where it
## is parked). Then the MultiMeshes. Call after the traffic is built (or with
## null: no drivers).
func attach_traffic(tr: TrafficManager) -> void:
	traffic = tr
	if _anims.is_empty():
		return
	if traffic:
		var men: Array = MEN.filter(func(m: String) -> bool: return _anims.has(m))
		if men.is_empty():
			men = _anims.keys()
		for v: Dictionary in traffic.vehicles:
			var p := _new_person(String(men[_rng.randi() % men.size()]), "Road", -1)
			p.vehicle = int(v.id)
			p.state = State.CAR
			v.driver = int(p.id)
			if v.state == "park":
				var hi := _house_for_car(traffic.door_point(v), 60.0)
				if hi >= 0:
					p.state = State.IN
					p.inside = hi
					p.home = hi
					p.pos = _door(hi)
					p.timer = INF
		traffic.parked.connect(_on_parked)
		traffic.leaving.connect(_on_leaving)
	_build_meshes()
	_ready_to_run = true


func _new_person(v: String, group: String, sett: int) -> Dictionary:
	var p := {"id": persons.size(), "variant": v, "role": String(ROLE_OF.get(v, "man")), "group": group, "sett": sett,
		"state": State.IN, "inside": -1, "home": -1, "pos": Vector3.ZERO, "yaw": _rng.randf() * TAU,
		"path": PackedVector3Array(), "pi": 0, "pt": 0.0, "speed": WALK_SPEED * _rng.randf_range(0.8, 1.1),
		"goal": "", "goal_house": -1, "stay": 0.0, "timer": _rng.randf_range(0.0, 900.0), "act": "",
		"flee": Vector3.ZERO, "mosque_at": -1.0, "vehicle": -1, "car_called": false,
		"side": 1.0 if _rng.randf() < 0.5 else -1.0, "slot": -1, "gv": "", "fresh": false, "dirty": true, "moved": true,
		"clip": "idle", "rate": 1.0, "phase": _rng.randf() * 4.0, "lying": false}
	var key := group + "/" + v
	if not _gv.has(key):
		_gv[key] = {"members": [], "vis": [], "group": group, "variant": v, "settled": false}
	p.gv = key
	(_gv[key].members as Array).append(p)
	persons.append(p)
	return p


func _load_settlements() -> void:
	for st: Dictionary in town.settlements:
		_sets.append({"name": String(st.name), "centre": st.centre, "radius": float(st.radius_m), "houses": [],
			"mosque": Vector3.INF, "stalls": [], "gates": []})
	var by_name := {}
	for i in _sets.size():
		by_name[_sets[i].name] = i
	for hi in town.houses.size():
		var h: Dictionary = town.houses[hi]
		var si: int = int(by_name.get(String(h.get("settlement", "Town")), 0))
		(_sets[si].houses as Array).append(hi)
	# Mosques, stalls and gates from town.json (the town first, then villages).
	var srcs: Array = [[0, town.town]]
	var vl: Array = town.town.get("villages", [])
	for v: Dictionary in vl:
		srcs.append([int(by_name.get(String(v.name), -1)), v])
	for sv: Array in srcs:
		var si: int = sv[0]
		if si < 0:
			continue
		var d: Dictionary = sv[1]
		var st: Dictionary = _sets[si]
		if d.has("mosque"):
			var mc: Array = d.mosque.c
			var m := Vector3(float(mc[0]), 0.0, -float(mc[1]))
			# Door: on the street side, 4 m off the nearest street point (the
			# hall fills most of the way from its centre to the street).
			var near := _nearest_on_graph(m)
			var out: Vector3 = (near[2] as Vector3) - m
			out.y = 0.0
			if out.length() > 6.0:
				m = (near[2] as Vector3) - out.normalized() * 4.0
			m.y = float(world.ground_height(m.x, m.z))
			st.mosque = m
			st.mosque_out = out.normalized() if out.length() > 0.1 else Vector3.FORWARD
		for b: Dictionary in d.get("boxes", []):
			var k := String(b.kind)
			if k != "stall" and k != "gate":
				continue
			var c := Vector3(float(b.c[0]), 0.0, -float(b.c[1]))
			if k == "stall":
				# Customers stand on the street side of the stall.
				var nr := _nearest_on_graph(c)
				var to: Vector3 = (nr[2] as Vector3) - c
				to.y = 0.0
				c += to.normalized() * minf(3.0, to.length()) if to.length() > 0.1 else Vector3.ZERO
				c.y = float(world.ground_height(c.x, c.z))
				(st.stalls as Array).append(c)
			else:
				c.y = float(world.ground_height(c.x, c.z))
				(st.gates as Array).append(c)


func _load_graph() -> void:
	if not FileAccess.file_exists(GRAPH):
		return
	var g: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(GRAPH))
	var nodes: Array = g.nodes
	_gpos.resize(nodes.size())
	_gadj.resize(nodes.size())
	for i in nodes.size():
		var n: Dictionary = nodes[i]
		var x := float(n.p[0])
		var z := -float(n.p[1])
		_gpos[int(n.id)] = Vector3(x, float(world.ground_height(x, z)), z)
		_gadj[i] = []
	for e: Dictionary in g.edges:
		var pts := PackedVector3Array()
		var cum := PackedFloat32Array()
		var acc := 0.0
		for q: Array in e.points:
			var x := float(q[0])
			var z := -float(q[1])
			var p := Vector3(x, float(world.ground_height(x, z)), z)
			if not pts.is_empty():
				acc += p.distance_to(pts[pts.size() - 1])
			pts.append(p)
			cum.append(acc)
		var ei := _gedges.size()
		_gedges.append({"a": int(e.a), "b": int(e.b), "pts": pts, "cum": cum, "len": acc})
		(_gadj[int(e.a)] as Array).append([ei, int(e.b)])
		(_gadj[int(e.b)] as Array).append([ei, int(e.a)])
		for si in pts.size() - 1:
			var lo := Vector2(minf(pts[si].x, pts[si + 1].x), minf(pts[si].z, pts[si + 1].z))
			var hi := Vector2(maxf(pts[si].x, pts[si + 1].x), maxf(pts[si].z, pts[si + 1].z))
			for cx in range(floori(lo.x / CELL_M), floori(hi.x / CELL_M) + 1):
				for cz in range(floori(lo.y / CELL_M), floori(hi.y / CELL_M) + 1):
					var key := Vector2i(cx, cz)
					if not _seg_grid.has(key):
						_seg_grid[key] = []
					(_seg_grid[key] as Array).append([ei, si])
	# All-pairs shortest paths, one Dijkstra per source (the graph is ~120
	# nodes: tens of ms once, instead of a search per walk during play).
	var n_nodes := _gpos.size()
	for src in n_nodes:
		var dist := PackedFloat32Array()
		var prev := PackedInt32Array()
		dist.resize(n_nodes)
		prev.resize(n_nodes)
		dist.fill(INF)
		prev.fill(-1)
		dist[src] = 0.0
		var done := PackedByteArray()
		done.resize(n_nodes)
		for _k in n_nodes:
			var u := -1
			var best := INF
			for i in n_nodes:
				if done[i] == 0 and dist[i] < best:
					best = dist[i]
					u = i
			if u < 0:
				break
			done[u] = 1
			for a: Array in _gadj[u]:
				var w: int = a[1]
				var nd: float = best + float(_gedges[int(a[0])].len)
				if nd < dist[w]:
					dist[w] = nd
					prev[w] = int(a[0])
		_sp_dist.append(dist)
		_sp_prev.append(prev)


# ---------------------------------------------------------------- queries ---

## Nearest point of the graph to p: [edge, distance along it, point].
func _nearest_on_graph(p: Vector3) -> Array:
	var c := Vector2i(floori(p.x / CELL_M), floori(p.z / CELL_M))
	var best := [-1, 0.0, p]
	var bd := INF
	for ring in 6:
		for dx in range(-ring, ring + 1):
			for dz in range(-ring, ring + 1):
				if maxi(absi(dx), absi(dz)) != ring:
					continue
				for es: Array in _seg_grid.get(c + Vector2i(dx, dz), []):
					var e: Dictionary = _gedges[int(es[0])]
					var si: int = es[1]
					var a: Vector3 = e.pts[si]
					var b: Vector3 = e.pts[si + 1]
					var ab := Vector2(b.x - a.x, b.z - a.z)
					var l2 := ab.length_squared()
					var t := 0.0 if l2 < 1e-6 else clampf(Vector2(p.x - a.x, p.z - a.z).dot(ab) / l2, 0.0, 1.0)
					var q := a.lerp(b, t)
					var d := Vector2(q.x - p.x, q.z - p.z).length_squared()
					if d < bd:
						bd = d
						best = [int(es[0]), float(e.cum[si]) + sqrt(l2) * t, q]
		# Anything found within this ring is nearer than the next ring's cells.
		if best[0] >= 0 and sqrt(bd) < ring * CELL_M:
			break
	return best


## Where a person steps out of house hi: in front of its front face.
func _door(hi: int) -> Vector3:
	var h: Dictionary = town.houses[hi]
	var p: Vector3 = (h.xform as Transform3D) * Vector3(0.0, 0.0, (h.size as Vector3).z * 0.5 + 1.2)
	p.y = float(world.ground_height(p.x, p.z))
	return p


func _house_near(p: Vector3, r: float) -> int:
	var best := -1
	var bd := r
	for si in _sets.size():
		var st: Dictionary = _sets[si]
		if Vector2(p.x - (st.centre as Vector3).x, p.z - (st.centre as Vector3).z).length() > float(st.radius) + r + 150.0:
			continue
		for hi: int in st.houses:
			if not bool(town.houses[hi].alive):
				continue
			var o: Vector3 = (town.houses[hi].xform as Transform3D).origin
			var d := Vector2(o.x - p.x, o.z - p.z).length()
			if d < bd:
				bd = d
				best = hi
	return best


## The house a driver walks to from a car parked with its door at `door`:
## of the houses within r, the one with the shortest walk (the nearest in a
## straight line can be a long way round through the lanes).
func _house_for_car(door: Vector3, r: float) -> int:
	var si := _sett_of(door)
	if si < 0:
		return -1
	var cands: Array = []
	for hi: int in _sets[si].houses:
		if not bool(town.houses[hi].alive):
			continue
		var o: Vector3 = (town.houses[hi].xform as Transform3D).origin
		var d := Vector2(o.x - door.x, o.z - door.z).length()
		if d < r:
			cands.append([d, hi])
	cands.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) < float(b[0]))
	var best := -1
	var bl := INF
	for k in mini(cands.size(), 6):
		var hi: int = cands[k][1]
		var path := _route(door, _door(hi), 1.0, si)
		var l := 0.0
		for j in path.size() - 1:
			l += path[j].distance_to(path[j + 1])
		if l < bl:
			bl = l
			best = hi
	return best if bl < 150.0 else -1


func _sett_of(p: Vector3) -> int:
	for si in _sets.size():
		var st: Dictionary = _sets[si]
		if Vector2(p.x - (st.centre as Vector3).x, p.z - (st.centre as Vector3).z).length() < float(st.radius) + 150.0:
			return si
	return -1


func _gate_near(si: int, p: Vector3, r: float) -> Vector3:
	if si < 0:
		return Vector3.INF
	var best := Vector3.INF
	var bd := r
	for g: Vector3 in _sets[si].gates:
		var d := Vector2(g.x - p.x, g.z - p.z).length()
		if d < bd:
			bd = d
			best = g
	return best


## Points of edge e from distance u0 to u1 along it (either direction).
func _edge_part(e: Dictionary, u0: float, u1: float, out: PackedVector3Array) -> void:
	var pts: PackedVector3Array = e.pts
	var cum: PackedFloat32Array = e.cum
	out.append(_at(e, u0))
	if u1 > u0:
		for i in pts.size():
			if cum[i] > u0 and cum[i] < u1:
				out.append(pts[i])
	else:
		for i in range(pts.size() - 1, -1, -1):
			if cum[i] < u0 and cum[i] > u1:
				out.append(pts[i])
	out.append(_at(e, u1))


func _at(e: Dictionary, u: float) -> Vector3:
	var pts: PackedVector3Array = e.pts
	var cum: PackedFloat32Array = e.cum
	u = clampf(u, 0.0, float(e.len))
	for i in pts.size() - 1:
		if cum[i + 1] >= u:
			return pts[i].lerp(pts[i + 1], (u - cum[i]) / maxf(cum[i + 1] - cum[i], 1e-4))
	return pts[pts.size() - 1]


## Walking route from a to b: via the nearest compound gates and the street
## network, kept to the walker's side of the street.
func _route(a: Vector3, b: Vector3, side: float, sett: int) -> PackedVector3Array:
	var out := PackedVector3Array()
	out.append(a)
	var ga := _gate_near(sett, a, 25.0)
	var gb := _gate_near(sett, b, 25.0)
	var from := a if ga == Vector3.INF else ga
	var to := b if gb == Vector3.INF else gb
	if ga != Vector3.INF:
		out.append(ga)
	var na := _nearest_on_graph(from)
	var nb := _nearest_on_graph(to)
	var street := PackedVector3Array()
	if int(na[0]) >= 0 and int(nb[0]) >= 0 and from.distance_to(to) > 15.0:
		var ea: Dictionary = _gedges[int(na[0])]
		var eb: Dictionary = _gedges[int(nb[0])]
		var ua: float = na[1]
		var ub: float = nb[1]
		if int(na[0]) == int(nb[0]):
			_edge_part(ea, ua, ub, street)
		else:
			# Best of the four (start end, finish end) combinations.
			var best := INF
			var pick := [0, 0]
			for sa in 2:
				var sn: int = ea.a if sa == 0 else ea.b
				var cs: float = ua if sa == 0 else float(ea.len) - ua
				for sb in 2:
					var en: int = eb.a if sb == 0 else eb.b
					var ce: float = ub if sb == 0 else float(eb.len) - ub
					var c: float = cs + float((_sp_dist[sn] as PackedFloat32Array)[en]) + ce
					if c < best:
						best = c
						pick = [sa, sb]
			if best < INF:
				var sn2: int = ea.a if pick[0] == 0 else ea.b
				var en2: int = eb.a if pick[1] == 0 else eb.b
				_edge_part(ea, ua, 0.0 if pick[0] == 0 else float(ea.len), street)
				# Node path sn2 -> en2 from the predecessor-edge table.
				var chain: Array = []
				var cur := en2
				var prev: PackedInt32Array = _sp_prev[sn2]
				while cur != sn2 and prev[cur] >= 0:
					var ei := prev[cur]
					chain.push_front([ei, cur])
					var e: Dictionary = _gedges[ei]
					cur = int(e.a) if int(e.b) == cur else int(e.b)
				for c: Array in chain:
					var e: Dictionary = _gedges[int(c[0])]
					if int(e.b) == int(c[1]):
						_edge_part(e, 0.0, float(e.len), street)
					else:
						_edge_part(e, float(e.len), 0.0, street)
				_edge_part(eb, 0.0 if pick[1] == 0 else float(eb.len), ub, street)
		# Keep to one side: offset by the walker's side, 1.2 m off the centreline.
		var n := street.size()
		for k in n:
			var p0 := street[maxi(k - 1, 0)]
			var p1 := street[mini(k + 1, n - 1)]
			var sv := Vector3(p1.z - p0.z, 0.0, p0.x - p1.x)
			if sv.length_squared() > 1e-6:
				out.append(street[k] + sv.normalized() * 1.2 * side)
	if gb != Vector3.INF:
		out.append(gb)
	out.append(b)
	# Drop zero-length steps.
	var clean := PackedVector3Array()
	for q in out:
		if clean.is_empty() or q.distance_to(clean[clean.size() - 1]) > 0.05:
			clean.append(q)
	return clean


# ------------------------------------------------------------- simulation ---

func _local_h() -> float:
	var sky: SkyController = world.get("sky") if world else null
	if sky == null:
		return 9.0
	return fposmod(sky.utc / 3600.0 + sky.lon_deg / 15.0, 24.0)


func _profile(h: float, role: String) -> float:
	var i := int(floor(h)) % 24
	var f := h - floorf(h)
	var v := lerpf(float(OUT_PROFILE[i]), float(OUT_PROFILE[(i + 1) % 24]), f)
	return clampf(v * float(ROLE_OUT.get(role, 1.0)), 0.0, 0.9)


func _update_prayers() -> void:
	var sky: SkyController = world.get("sky") if world else null
	var day := sky.day_of_year if sky else 105
	if day == _prayer_day:
		return
	_prayer_day = day
	prayers = Routine.prayer_times(day, sky.lat_deg if sky else 30.4, sky.lon_deg if sky else -5.6)


func _process(delta: float) -> void:
	crowd_time += delta
	RenderingServer.global_shader_parameter_set("crowd_time", crowd_time)


func _physics_process(delta: float) -> void:
	if not _ready_to_run:
		return
	var t0 := Time.get_ticks_usec()
	_clock += delta
	_update_prayers()
	var h := _local_h()
	if _last_h < 0.0 or absf(_hdiff(h, _last_h)) > 0.5:
		_warm_start(h)
	else:
		_prayer_calls(_last_h, h)
	_last_h = h
	_tick += 1
	var has_focus := focus != null and is_instance_valid(focus)
	var fp := focus.global_position if has_focus else Vector3.ZERO
	var group := _tick % FAR_GROUPS
	for p: Dictionary in persons:
		var dt := delta
		var st: int = p.state
		var near := not has_focus
		if has_focus and (st == State.WALK or st == State.FLEE):
			var q: Vector3 = p.pos
			near = absf(q.x - fp.x) < NEAR_M and absf(q.z - fp.z) < NEAR_M
		if not near:
			if int(p.id) % FAR_GROUPS != group:
				p.moved = false
				continue
			dt = delta * FAR_GROUPS
		p.moved = true
		if float(p.mosque_at) >= 0.0 and _clock >= float(p.mosque_at):
			p.mosque_at = -1.0
			_go_mosque(p)
			st = p.state
		match st:
			State.IN:
				p.timer = float(p.timer) - dt
				if float(p.timer) <= 0.0:
					_in_timer(p, h)
			State.WALK:
				_walk(p, dt)
			State.STAY:
				p.timer = float(p.timer) - dt
				if float(p.timer) <= 0.0:
					_end_stay(p, h)
			State.KNOCKED:
				p.timer = float(p.timer) - dt
				if float(p.timer) <= 0.0:
					p.state = State.FLEE
					p.timer = _rng.randf_range(8.0, 15.0)
					p.lying = false
					_play(p, "walk", RUN_SPEED / WALK_SPEED)
			State.FLEE:
				p.timer = float(p.timer) - dt
				var d: Vector3 = p.flee
				var np: Vector3 = (p.pos as Vector3) + d * RUN_SPEED * dt
				np.y = float(world.ground_height(np.x, np.z))
				p.pos = np
				p.yaw = atan2(d.x, d.z)
				p.dirty = true
				if float(p.timer) <= 0.0:
					_go_home(p, RUN_SPEED)
	_write()
	sim_ms = lerpf(sim_ms, (Time.get_ticks_usec() - t0) / 1000.0, 0.05)


## Signed difference a - b in hours on the 24 h circle.
func _hdiff(a: float, b: float) -> float:
	return fposmod(a - b + 12.0, 24.0) - 12.0


## Prayer calls crossed between hours h0 and h1: men decide whether to go.
func _prayer_calls(h0: float, h1: float) -> void:
	for name: String in MOSQUE_P:
		if not prayers.has(name):
			continue
		var call := fposmod(float(prayers[name]) - MOSQUE_LEAD_H, 24.0)
		if _hdiff(call, h0) > 0.0 and _hdiff(call, h1) <= 0.0:
			_call(name)


## `elapsed`: seconds since the call (a warm start in the middle of the walk
## to the mosque: those who'd have left already are on their way, or in).
func _call(prayer: String, elapsed: float = 0.0) -> void:
	var chance: Array = MOSQUE_P[prayer]
	var friday := prayer == "dhuhr" and (_prayer_day % 7) == 5     # fictional calendar: the day's weekday
	for p: Dictionary in persons:
		if int(p.sett) < 0 or int(p.vehicle) >= 0 or bool(p.get("scripted", false)) or (_sets[int(p.sett)].mosque as Vector3) == Vector3.INF:
			continue
		var role := String(p.role)
		if role == "woman":
			continue
		var st: int = p.state
		if st != State.IN and st != State.STAY and st != State.WALK:
			continue
		var c: float = float(chance[1] if role == "elder" else chance[0]) * (1.6 if friday else 1.0)
		if _rng.randf() < c:
			# Leave over the next ~12 min (walks are a few minutes).
			var leave := _rng.randf_range(0.0, 720.0)
			p.prayer = prayer
			if leave >= elapsed:
				p.mosque_at = _clock + leave - elapsed
			else:
				p.mosque_at = -1.0
				_go_mosque(p)
				if int(p.state) == State.WALK:
					_walk(p, elapsed - leave)


func _go_mosque(p: Dictionary) -> void:
	var st: int = p.state
	if st != State.IN and st != State.STAY and st != State.WALK:
		return
	if st == State.IN and int(p.inside) == -2:
		return
	_step_out(p)
	_go(p, _sets[int(p.sett)].mosque, "mosque", WALK_SPEED * _rng.randf_range(0.85, 1.1))


## Make a person who is indoors appear at the door they are behind.
func _step_out(p: Dictionary) -> void:
	if int(p.state) != State.IN:
		return
	var at := int(p.inside)
	if at >= 0:
		p.pos = _door(at)
	elif at == -2:
		# Out of the mosque: spread over the street in front of the door
		# (after the prayer men stand around in small groups for a while).
		var st: Dictionary = _sets[int(p.sett)]
		var m: Vector3 = st.mosque
		var o: Vector3 = st.get("mosque_out", Vector3.FORWARD)
		var side := Vector3(-o.z, 0.0, o.x)
		var q: Vector3 = m + o * _rng.randf_range(0.5, 9.0) + side * _rng.randf_range(-12.0, 12.0)
		q.y = float(world.ground_height(q.x, q.z))
		p.pos = q
		p.yaw = _rng.randf() * TAU
	p.inside = -1


func _go(p: Dictionary, target: Vector3, goal: String, speed: float, goal_house: int = -1) -> void:
	var path := _route(p.pos, target, float(p.side), int(p.sett) if int(p.sett) >= 0 else _sett_of(p.pos))
	p.path = path
	p.pi = 0
	p.pt = 0.0
	p.goal = goal
	p.goal_house = goal_house
	p.speed = speed
	p.state = State.WALK
	p.lying = false
	_play(p, "walk", speed / WALK_SPEED)
	_show(p, true)


func _go_home(p: Dictionary, speed: float = -1.0) -> void:
	if int(p.home) < 0:
		_show(p, false)
		p.state = State.IN
		p.timer = INF
		return
	_go(p, _door(int(p.home)), "home", speed if speed > 0.0 else WALK_SPEED * _rng.randf_range(0.8, 1.1), int(p.home))


func _in_timer(p: Dictionary, h: float) -> void:
	var at := int(p.inside)
	if bool(p.car_called):
		return                              # a driver waiting for the call: _on_leaving
	if at == -2:
		# After the prayer: out of the mosque, a few minutes outside.
		_step_out(p)
		p.state = State.STAY
		p.act = "after_prayer"
		p.timer = _rng.randf_range(60.0, 480.0)
		_play(p, "idle", 1.0)
		_show(p, true)
		return
	if at != int(p.home):
		_step_out(p)                        # end of a visit
		_go_home(p)
		return
	# At home: go out with a probability that balances outings against the
	# share of people the profile wants outside now. Rate in = 1/OUT_MEAN_S,
	# so for a share f the rate out is f / ((1 - f) * OUT_MEAN_S).
	var f := _profile(h, String(p.role))
	var rate := f / ((1.0 - f) * OUT_MEAN_S)
	var interval := _rng.randf_range(600.0, 1200.0)
	if _rng.randf() < 1.0 - exp(-rate * interval):
		_start_outing(p)
	else:
		p.timer = interval


func _start_outing(p: Dictionary) -> void:
	var si := int(p.sett)
	if si < 0:
		return
	var st: Dictionary = _sets[si]
	var acts: Array = ACTS.get(String(p.role), ACTS.man)
	var total := 0.0
	for a: Array in acts:
		total += float(a[1])
	var r := _rng.randf() * total
	var act := "outside"
	for a: Array in acts:
		r -= float(a[1])
		if r <= 0.0:
			act = String(a[0])
			break
	if act == "market" and (st.stalls as Array).is_empty():
		act = "visit"
	_step_out(p)
	p.act = act
	var speed := WALK_SPEED * _rng.randf_range(0.8, 1.1)
	match act:
		"outside":
			var d: Vector3 = (p.pos as Vector3) + Vector3(_rng.randf_range(-2, 2), 0, _rng.randf_range(-2, 2))
			d.y = float(world.ground_height(d.x, d.z))
			p.stay = _rng.randf_range(300.0, 2400.0)
			_go(p, d, "stay", speed)
		"market":
			var c: Vector3 = st.stalls[_rng.randi() % (st.stalls as Array).size()]
			c += Vector3(_rng.randf_range(-1.5, 1.5), 0, _rng.randf_range(-1.5, 1.5))
			p.stay = _rng.randf_range(600.0, 2700.0)
			_go(p, c, "stay", speed)
		"visit":
			var home_o: Vector3 = (town.houses[int(p.home)].xform as Transform3D).origin
			var hi := -1
			for _try in 12:
				var cand: int = st.houses[_rng.randi() % (st.houses as Array).size()]
				var o: Vector3 = (town.houses[cand].xform as Transform3D).origin
				if cand != int(p.home) and bool(town.houses[cand].alive) and o.distance_to(home_o) < 300.0:
					hi = cand
					break
			if hi < 0:
				p.act = "outside"
				p.stay = _rng.randf_range(300.0, 1200.0)
				_go(p, p.pos, "stay", speed)
			else:
				_go(p, _door(hi), "house", speed, hi)
		_:
			# Stroll to a street corner in the settlement, chat, come back.
			var c2: Vector3 = st.centre
			var best := c2
			for _try in 8:
				var k := _rng.randi() % _gpos.size()
				var q := _gpos[k]
				if Vector2(q.x - c2.x, q.z - c2.z).length() < float(st.radius):
					best = q
					break
			p.stay = _rng.randf_range(60.0, 600.0)
			_go(p, best + Vector3(_rng.randf_range(-3, 3), 0, _rng.randf_range(-3, 3)), "stay", speed)


func _end_stay(p: Dictionary, h: float) -> void:
	if String(p.act) == "outside" and int(p.home) >= 0 and (p.pos as Vector3).distance_to(_door(int(p.home))) < 6.0:
		_enter(p, int(p.home))
		return
	# Chain another outing now and then while the streets are busy.
	if _rng.randf() < 0.35 * _profile(h, String(p.role)) / 0.4 and int(p.home) >= 0:
		_start_outing(p)
	else:
		_go_home(p)


func _enter(p: Dictionary, hi: int) -> void:
	p.state = State.IN
	p.inside = hi
	p.timer = _rng.randf_range(600.0, 1200.0) if hi == int(p.home) else _rng.randf_range(1200.0, 5400.0)
	_show(p, false)


func _arrive(p: Dictionary) -> void:
	_arrive_goal(p)
	if bool(p.get("scripted", false)):
		if int(p.state) == State.IN or int(p.state) == State.STAY:
			p.timer = INF
		script_arrived.emit(p)


func _arrive_goal(p: Dictionary) -> void:
	match String(p.goal):
		"home":
			_enter(p, int(p.home))
		"house":
			if bool(town.houses[int(p.goal_house)].alive):
				_enter(p, int(p.goal_house))
			else:
				_go_home(p)
		"house_wait":
			# A driver at the house beside the parked car: waits for the call.
			_enter(p, int(p.goal_house))
			p.timer = INF
			if bool(p.car_called):
				_board_now(p)
		"mosque":
			p.state = State.IN
			p.inside = -2
			var pr := String(p.get("prayer", "dhuhr"))
			var end_h := float(prayers.get(pr, _local_h())) + PRAYER_LEN_H
			p.timer = maxf(_hdiff(end_h, _local_h()) * 3600.0, 120.0) + _rng.randf_range(0.0, 240.0)
			_show(p, false)
		"car":
			p.state = State.CAR
			_show(p, false)
			if traffic and int(p.vehicle) >= 0:
				traffic.vehicles[int(p.vehicle)].ready = true
			p.car_called = false
		_:
			p.state = State.STAY
			p.timer = float(p.stay)
			_play(p, "idle", 1.0)
			p.dirty = true


func _walk(p: Dictionary, dt: float) -> void:
	var path: PackedVector3Array = p.path
	if path.size() < 2:
		_arrive(p)
		return
	var pi: int = p.pi
	var pt: float = float(p.pt) + float(p.speed) * dt
	var seg_len := path[pi].distance_to(path[pi + 1])
	while pt > seg_len:
		pt -= seg_len
		pi += 1
		if pi >= path.size() - 1:
			p.pos = path[path.size() - 1]
			p.pi = pi
			p.dirty = true
			_arrive(p)
			return
		seg_len = path[pi].distance_to(path[pi + 1])
	p.pi = pi
	p.pt = pt
	var a := path[pi]
	var b := path[pi + 1]
	p.pos = a.lerp(b, pt / maxf(seg_len, 1e-4))
	p.yaw = atan2(b.x - a.x, b.z - a.z)
	p.dirty = true


## Morning start, or the clock jumped: put everyone where the routine says
## they'd be now (out of doors with the profile's probability, part way into
## an outing), instead of all leaving home at once.
func _warm_start(h: float) -> void:
	for p: Dictionary in persons:
		if int(p.sett) < 0 or int(p.home) < 0 or int(p.vehicle) >= 0 or bool(p.get("scripted", false)):
			continue
		var st: int = p.state
		if st == State.DOWN or st == State.KNOCKED or st == State.FLEE:
			continue
		p.mosque_at = -1.0
		if st != State.IN:
			_show(p, false)
		p.state = State.IN
		p.inside = int(p.home)
		p.pos = _door(int(p.home))
		if _rng.randf() < _profile(h, String(p.role)):
			_start_outing(p)
			if int(p.state) == State.WALK:
				# Somewhere along the way already.
				var path: PackedVector3Array = p.path
				var total := 0.0
				for k in path.size() - 1:
					total += path[k].distance_to(path[k + 1])
				_walk(p, _rng.randf() * total / maxf(float(p.speed), 0.1))
		else:
			p.timer = _rng.randf_range(0.0, 1200.0)
	# Inside the mosque now if a prayer is on.
	for name: String in prayers:
		if not MOSQUE_P.has(name):
			continue
		var into := _hdiff(h, float(prayers[name]))
		if into > -MOSQUE_LEAD_H and into < PRAYER_LEN_H:
			_call(name, (into + MOSQUE_LEAD_H) * 3600.0)


# ---------------------------------------------------------------- drivers ---

func _on_parked(v: Dictionary) -> void:
	var pid := int(v.get("driver", -1))
	if pid < 0 or bool(v.get("scripted", false)):
		return
	var p: Dictionary = persons[pid]
	if int(p.state) != State.CAR:
		return
	var door := traffic.door_point(v)
	var hi := _house_for_car(door, 60.0)
	if hi < 0:
		return                                  # no house a short walk away: stays in the car
	p.pos = door
	p.yaw = atan2(-(v.fwd as Vector3).x, -(v.fwd as Vector3).z)
	p.sett = _sett_of(door)
	p.home = hi
	p.car_called = false
	_go(p, _door(hi), "house_wait", WALK_SPEED * _rng.randf_range(0.85, 1.05), hi)


## A vehicle a mission claimed (TrafficManager.claim_vehicle) while its
## driver was aboard: he gets out where the car now stands and goes to wait in
## a house nearby, for good (the car never calls him back). Without this he
## rode along unseen with the mission's target, a civilian in every CDE.
func evict_driver(v: Dictionary) -> void:
	var pid := int(v.get("former_driver", -1))
	if pid < 0:
		return
	var p: Dictionary = persons[pid]
	if int(p.state) != State.CAR:
		return
	var door := traffic.door_point(v)
	p.pos = door
	p.sett = _sett_of(door)
	var hi := _house_for_car(door, 400.0)
	if hi < 0:
		# No house near (open road): he stands beside the car.
		p.state = State.STAY
		p.timer = 1e9
		_play(p, "idle", 1.0)
		_show(p, true)
		return
	p.home = hi
	p.car_called = false
	_go(p, _door(hi), "house_wait", WALK_SPEED, hi)


func _on_leaving(v: Dictionary) -> void:
	var pid := int(v.get("driver", -1))
	if pid < 0 or bool(v.get("scripted", false)):
		return
	var p: Dictionary = persons[pid]
	match int(p.state):
		State.CAR:
			return                              # aboard already
		State.IN, State.WALK:
			v.ready = false
			p.car_called = true
			if int(p.state) == State.IN:
				_board_now(p)
			elif String(p.goal) != "house_wait":
				_board_now(p)
		_:
			v.ready = true                      # down or fled: the car goes on without them


func _board_now(p: Dictionary) -> void:
	var v: Dictionary = traffic.vehicles[int(p.vehicle)]
	_step_out(p)
	_go(p, traffic.door_point(v), "car", WALK_SPEED * _rng.randf_range(0.9, 1.1))


# -------------------------------------------------------------- rendering ---

## Start a clip from its first frame at `rate` x the authored speed.
func _play(p: Dictionary, clip: String, rate: float) -> void:
	if p.clip == clip and is_equal_approx(float(p.rate), rate):
		return
	p.clip = clip
	p.rate = rate
	p.phase = -crowd_time * rate
	p.dirty = true


## Give a person a slot in their MultiMesh (out of doors) or take it away
## (indoors, in a car). The last visible person moves into a freed slot; a
## person who changes slot is written with previous = current, so physics
## interpolation never streaks them across from another person's place.
func _show(p: Dictionary, on: bool) -> void:
	var g: Dictionary = _gv[p.gv]
	var vis: Array = g.vis
	if on:
		if int(p.slot) < 0:
			p.slot = vis.size()
			vis.append(p)
			p.fresh = true
		p.dirty = true
	elif int(p.slot) >= 0:
		var i := int(p.slot)
		var last: Dictionary = vis[vis.size() - 1]
		vis[i] = last
		last.slot = i
		last.fresh = true
		last.dirty = true
		vis.pop_back()
		p.slot = -1
	g.changed = true


func _build_meshes() -> void:
	var meshes := {}
	for key: String in _gv:
		var g: Dictionary = _gv[key]
		var v := String(g.variant)
		if not meshes.has(v):
			meshes[v] = _variant_mesh(v)
		if meshes[v] == null:
			continue
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_custom_data = true
		mm.mesh = meshes[v]
		mm.instance_count = (g.members as Array).size()
		mm.visible_instance_count = 0
		# Culling box: the settlement (+500 m for fleeing and visiting), or the
		# whole map for the drivers.
		var aabb := AABB(Vector3(-30000, 0, -30000), Vector3(60000, 3000, 60000))
		for st: Dictionary in _sets:
			if st.name == g.group:
				var c: Vector3 = st.centre
				var r: float = float(st.radius) + 500.0
				aabb = AABB(Vector3(c.x - r, -100.0, c.z - r), Vector3(r * 2.0, 3000.0, r * 2.0))
		mm.custom_aabb = aabb
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Crowd_" + key.replace("/", "_")
		mmi.multimesh = mm
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(mmi)
		g.mm = mm
		var buf := PackedFloat32Array()
		buf.resize(mm.instance_count * FLOATS)
		g.buf = buf


## One model's mesh: every mesh and surface of the model merged into one
## mesh whose UV2.x is the vertex's column in the animation textures (same
## order as the bake: find_children, then surfaces).
func _variant_mesh(v: String) -> ArrayMesh:
	var info: Dictionary = vat_meta.variants[v]
	var root: Node3D = (load(MODELS % v) as PackedScene).instantiate()
	var vat_pos := ImageTexture.create_from_image(load(VAT_DIR + v + "_pos.res") as Image)
	var vat_nrm := ImageTexture.create_from_image(load(VAT_DIR + v + "_nrm.res") as Image)
	var fps := float(vat_meta.bake_fps)
	var mesh := ArrayMesh.new()
	var col := 0
	var si := 0
	var mats := {}
	var counts: Array = info.surfaces
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		var xf := _local_xf(root, mi)
		for s in mi.mesh.get_surface_count():
			var arr := mi.mesh.surface_get_arrays(s)
			var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
			if si >= counts.size() or int(counts[si]) != verts.size():
				push_error("PeopleManager: %s does not match its baked animation (re-run bake_people_vat.gd)" % v)
				root.free()
				return null
			var uv2 := PackedVector2Array()
			uv2.resize(verts.size())
			for i in verts.size():
				uv2[i] = Vector2(col + i, 0.0)
			arr[Mesh.ARRAY_TEX_UV2] = uv2
			arr[Mesh.ARRAY_VERTEX] = xf * verts       # rest pose in model space: only the mesh AABB uses it
			arr[Mesh.ARRAY_BONES] = null
			arr[Mesh.ARRAY_WEIGHTS] = null
			arr[Mesh.ARRAY_TANGENT] = null
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arr)
			var src := mi.mesh.surface_get_material(s)
			if src == null:
				src = mi.mesh.surface_get_material(0)
			var tex: Texture2D = (src as BaseMaterial3D).albedo_texture if src is BaseMaterial3D else null
			var key := tex.get_instance_id() if tex else 0
			if not mats.has(key):
				mats[key] = WorldMaterial.crowd(tex, ThermalModel.Cls.PERSON, vat_pos, vat_nrm, fps)
			mesh.surface_set_material(mesh.get_surface_count() - 1, mats[key])
			col += verts.size()
			si += 1
	root.free()
	return mesh


func _local_xf(root: Node3D, n: Node3D) -> Transform3D:
	var xf := Transform3D()
	var cur: Node = n
	while cur and cur != root:
		if cur is Node3D:
			xf = (cur as Node3D).transform * xf
		cur = cur.get_parent()
	return xf


## Visible people into their MultiMesh buffers: only those that moved or
## changed. Godot interpolates between the previous and current buffers
## (physics interpolation); packed arrays are values (lesson 29), so buffers
## are filled in locals. Models face +Z (Blender -Y via glTF).
func _write() -> void:
	for key: String in _gv:
		var g: Dictionary = _gv[key]
		if not g.has("mm"):
			continue
		var vis: Array = g.vis
		var mm: MultiMesh = g.mm
		var anims: Dictionary = _anims[g.variant]
		var need := false
		for p: Dictionary in vis:
			if bool(p.fresh) or (bool(p.dirty) and bool(p.moved)):
				need = true
				break
		if not need and bool(g.settled) and not bool(g.get("changed", false)):
			continue
		var old: PackedFloat32Array = g.buf
		var buf := old.duplicate()
		var prev := old.duplicate()
		var wrote := false
		for p: Dictionary in vis:
			# A person moved into a freed slot (fresh) is written now, whatever
			# their update group: the slot still shows whoever left it.
			if not bool(p.fresh) and not (bool(p.dirty) and bool(p.moved)):
				continue
			p.dirty = false
			wrote = true
			var bs := Basis(Vector3.UP, float(p.yaw))
			var o: Vector3 = p.pos
			if bool(p.lying):
				bs = bs * Basis(Vector3.RIGHT, -PI * 0.5)
				o += Vector3(0, 0.15, 0)
			var anim: Dictionary = anims[p.clip]
			var i := int(p.slot) * FLOATS
			buf[i] = bs.x.x
			buf[i + 1] = bs.y.x
			buf[i + 2] = bs.z.x
			buf[i + 3] = o.x
			buf[i + 4] = bs.x.y
			buf[i + 5] = bs.y.y
			buf[i + 6] = bs.z.y
			buf[i + 7] = o.y
			buf[i + 8] = bs.x.z
			buf[i + 9] = bs.y.z
			buf[i + 10] = bs.z.z
			buf[i + 11] = o.z
			buf[i + 12] = float(anim.row)
			buf[i + 13] = float(anim.rows)
			buf[i + 14] = float(p.phase)
			buf[i + 15] = float(p.rate)
			if bool(p.fresh):
				for k in FLOATS:
					prev[i + k] = buf[i + k]
				p.fresh = false
		if bool(g.get("changed", false)):
			mm.visible_instance_count = vis.size()
			g.changed = false
		# Nothing moved this tick and nothing last tick: leave it alone. After
		# a tick with movement, one more call with previous = current stops
		# the interpolation from replaying the last step.
		if not wrote and bool(g.settled):
			continue
		mm.set_buffer_interpolated(buf, prev)
		g.buf = buf
		g.settled = not wrote


## Lying on the back along the facing direction (or standing up again).
func _lie(p: Dictionary, down: bool) -> void:
	p.lying = down
	p.dirty = true
	if down:
		_play(p, "down", 0.0)


# ---------------------------------------------------------------- queries ---

# ------------------------------------------------------- mission scripting ---

## Take a resident out of the routines for a mission: of `variant` (else any
## man) living in `settlement`, re-homed in the house nearest `near`, indoors.
## Script commands then move them (script_walk / script_board / ...).
func claim_person(variant: String, settlement: String, near: Vector3) -> Dictionary:
	var si := -1
	for i in _sets.size():
		if String(_sets[i].name) == settlement:
			si = i
	var cand: Dictionary = {}
	for pass_i in 3:
		for p: Dictionary in persons:
			if bool(p.get("scripted", false)) or int(p.vehicle) >= 0 or int(p.sett) < 0:
				continue
			var st: int = p.state
			if st == State.DOWN or st == State.KNOCKED or st == State.FLEE:
				continue
			if pass_i == 0 and (String(p.variant) != variant or int(p.sett) != si):
				continue
			if pass_i == 1 and String(p.variant) != variant:
				continue
			cand = p
			break
		if not cand.is_empty():
			break
	if cand.is_empty():
		return {}
	var hi := _house_near(near, 250.0)
	if hi < 0:
		return {}
	_show(cand, false)
	cand.scripted = true
	# A mission takes them anywhere (out on a road, into another settlement):
	# their crowd MultiMesh is culled by a box around the home settlement, so
	# widen that group's box to the whole map or they vanish there.
	var g: Dictionary = _gv[cand.gv]
	if g.has("mm"):
		(g.mm as MultiMesh).custom_aabb = AABB(Vector3(-30000, -100, -30000), Vector3(60000, 3100, 60000))
	cand.mosque_at = -1.0
	cand.sett = _sett_of((town.houses[hi].xform as Transform3D).origin)
	cand.home = hi
	cand.state = State.IN
	cand.inside = hi
	cand.pos = _door(hi)
	cand.timer = INF
	return cand


## The house nearest p (missions name places by coordinates).
func house_near(p: Vector3, r: float = 250.0) -> int:
	return _house_near(p, r)


func door(hi: int) -> Vector3:
	return _door(hi)


## Where a person is for the sensor: out of doors their position, indoors the
## house (or mosque), in a car the car.
func person_world_pos(p: Dictionary) -> Vector3:
	match int(p.state):
		State.IN:
			if int(p.inside) >= 0:
				return (town.houses[int(p.inside)].xform as Transform3D).origin
			return p.pos
		State.CAR:
			if traffic and int(p.vehicle) >= 0:
				var v: Dictionary = traffic.vehicles[int(p.vehicle)]
				if v.has("pos"):
					return v.pos
			return p.pos
	return p.pos


func is_outdoors(p: Dictionary) -> bool:
	return int(p.slot) >= 0


## Script: walk to `target` and then "stay" (stand there), "house" (go into
## house goal_house) or "car" (get into vehicle p.vehicle).
func script_walk(p: Dictionary, target: Vector3, goal: String, goal_house: int = -1) -> void:
	if int(p.state) == State.CAR:
		script_alight(p)
	_step_out(p)
	p.stay = INF
	_go(p, target, goal, WALK_SPEED * _rng.randf_range(0.9, 1.05), goal_house)


func script_board(p: Dictionary, v: Dictionary) -> void:
	p.vehicle = int(v.id)
	v.driver = int(p.id)
	script_walk(p, traffic.door_point(v), "car")


## Out of the car, standing beside it.
func script_alight(p: Dictionary) -> void:
	if int(p.state) != State.CAR or traffic == null or int(p.vehicle) < 0:
		return
	var v: Dictionary = traffic.vehicles[int(p.vehicle)]
	p.pos = traffic.door_point(v)
	p.sett = _sett_of(p.pos)
	p.state = State.STAY
	p.timer = INF
	_play(p, "idle", 1.0)
	_show(p, true)


## Script: hold a pose where the person stands ("dig": kneeling, working at
## the ground; "kneel": kneeling still; "idle": standing), facing `face`
## (INF: as they are).
func script_pose(p: Dictionary, clip: String, face: Vector3 = Vector3.INF) -> void:
	if int(p.state) == State.CAR:
		script_alight(p)
	elif int(p.state) == State.IN:
		_step_out(p)
	p.state = State.STAY
	p.timer = INF
	p.lying = false
	if face.is_finite():
		var d := face - (p.pos as Vector3)
		if Vector2(d.x, d.z).length() > 0.2:
			p.yaw = atan2(d.x, d.z)          # models face +Z
	# "kneel": the dig clip held on its first frame (kneeling upright: a
	# firing position at sensor range).
	if clip == "kneel":
		_play(p, "dig", 0.0)
	else:
		_play(p, clip, 1.0)
	_show(p, true)
	p.fresh = true                          # written next tick whatever its update group


## Script: put a person straight into vehicle v (a passenger at the start of
## a mission: a patrol already mounted). No walk; they ride unseen until
## script_alight().
func script_seat(p: Dictionary, v: Dictionary) -> void:
	_step_out(p)
	p.vehicle = int(v.id)
	if int(v.get("driver", -1)) < 0:
		v.driver = int(p.id)
	p.state = State.CAR
	p.timer = INF
	p.pos = v.get("pos", p.pos)
	_show(p, false)


## Script: stand a person out of doors at `pos` at once (a mission's start
## positions: fighters already in their firing point).
func script_place(p: Dictionary, pos: Vector3) -> void:
	if int(p.state) == State.CAR:
		script_alight(p)
	_step_out(p)
	pos.y = float(world.ground_height(pos.x, pos.z))
	p.pos = pos
	p.sett = _sett_of(pos)
	p.state = State.STAY
	p.timer = INF
	p.lying = false
	_play(p, "idle", 1.0)
	_show(p, true)
	p.fresh = true


## Script: run (or walk) straight across open ground to `target`, not along
## the streets (fighters breaking contact across the plain), then stay.
## The path is cut every 20 m so it follows the ground.
func script_cross(p: Dictionary, target: Vector3, run: bool) -> void:
	if int(p.state) == State.CAR:
		script_alight(p)
	_step_out(p)
	var a: Vector3 = p.pos
	var path := PackedVector3Array()
	var n := maxi(int(Vector2(target.x - a.x, target.z - a.z).length() / 20.0), 1)
	for k in n + 1:
		var q := a.lerp(target, float(k) / n)
		q.y = float(world.ground_height(q.x, q.z))
		path.append(q)
	var speed := RUN_SPEED * _rng.randf_range(0.9, 1.0) if run else WALK_SPEED
	p.path = path
	p.pi = 0
	p.pt = 0.0
	p.goal = "stay"
	p.goal_house = -1
	p.speed = speed
	p.stay = INF
	p.state = State.WALK
	p.lying = false
	_play(p, "walk", speed / WALK_SPEED)
	_show(p, true)


## Where people go in and out of settlement si's mosque (INF: none).
func mosque_door(si: int) -> Vector3:
	return _sets[si].mosque if si >= 0 and si < _sets.size() else Vector3.INF


## People out of doors (visible), for tours and missions.
func outdoors() -> Array:
	return persons.filter(func(p: Dictionary) -> bool: return int(p.slot) >= 0)


## Counts for the perf log and tests: {out, walking, mosque, home, car}.
func census() -> Dictionary:
	var c := {"out": 0, "walking": 0, "mosque": 0, "home": 0, "visiting": 0, "car": 0, "down": 0}
	for p: Dictionary in persons:
		match int(p.state):
			State.IN:
				if int(p.inside) == -2:
					c.mosque += 1
				elif int(p.inside) == int(p.home):
					c.home += 1
				else:
					c.visiting += 1
			State.CAR:
				c.car += 1
			State.DOWN:
				c.down += 1
			_:
				c.out += 1
				if int(p.state) == State.WALK:
					c.walking += 1
	return c


## Blast reaction around `centre` (world). Returns {casualties, knocked}.
## Inside a destroyed house counts as inside the blast.
func blast(centre: Vector3, radius: float, destroyed_houses: Array, wrecked_vehicles: Array = []) -> Dictionary:
	var cas := 0
	var kn := 0
	for p: Dictionary in persons:
		var st: int = p.state
		if st == State.DOWN:
			continue
		if st == State.CAR:
			# In a vehicle the strike wrecked: a casualty, beside the hulk.
			if traffic and wrecked_vehicles.has(int(p.vehicle)):
				var v: Dictionary = traffic.vehicles[int(p.vehicle)]
				p.pos = traffic.door_point(v)
				p.state = State.DOWN
				p.mosque_at = -1.0
				_show(p, true)
				_lie(p, true)
				cas += 1
			continue
		var pos: Vector3 = p.pos
		if st == State.IN and int(p.inside) >= 0:
			pos = (town.houses[int(p.inside)].xform as Transform3D).origin
		var r := Vector2(pos.x - centre.x, pos.z - centre.z).length()
		var in_house := st == State.IN and int(p.inside) >= 0 and destroyed_houses.has(int(p.inside))
		if st == State.IN and not in_house:
			continue                         # indoors in a standing house: sheltered
		if r < radius or in_house:
			p.pos = pos
			p.state = State.DOWN
			p.mosque_at = -1.0
			_show(p, true)
			_lie(p, true)
			cas += 1
		elif r < radius * 2.0:
			p.state = State.KNOCKED
			p.timer = _rng.randf_range(2.0, 8.0)
			p.mosque_at = -1.0
			var away := Vector3(pos.x - centre.x, 0, pos.z - centre.z).normalized()
			p.flee = away
			p.yaw = atan2(away.x, away.z)
			_lie(p, true)
			kn += 1
		elif r < PANIC_M and (st == State.STAY or st == State.WALK):
			p.mosque_at = -1.0
			if String(p.goal) != "car":
				_go_home(p, RUN_SPEED)
	casualties += cas
	return {"casualties": cas, "knocked": kn}
