class_name TrafficManager
extends Node3D
## Road traffic (M6 ground life / missions step 1). Vehicles drive the road
## graph (data/world/road_graph.json, tools/world/build_road_graph.py):
##   routing     next-hop tables (Dijkstra from every node), so a vehicle
##               decides at each node; destinations: the town, the villages,
##               the map exits (through traffic leaves and re-enters later)
##   following   Intelligent Driver Model (Treiber et al.): free-road
##               acceleration toward the speed limit, braking to keep a
##               time gap to the leader (same lane, or the first car on the
##               next edge), comfortable deceleration
##   junctions   one vehicle in a junction at a time (reserved until it is
##               clear), slower through turns; U-turn at dead ends
##   parking     at the destination: pull to the kerb for minutes, engine
##               cools, then a new trip
##   rendering   one MultiMesh per vehicle type (world/vehicle_kit.gd),
##               written once per physics tick and interpolated by Godot;
##               instance colour = paint, custom.r = engine heat (IR)
## Speeds and densities are ESTIMATES for a rural Saharan-margin valley.

const GRAPH := "res://data/world/road_graph.json"
const N_VEHICLES := 140
const SPEED := {"paved": 22.0, "gravel": 14.0, "street": 8.3}   ## m/s: 80 / 50 / 30 km/h
const SETTLEMENT_SPEED := 11.0     ## 40 km/h on the highway through a settlement
const TURN_SPEED := 5.0            ## m/s through a turn (> 35 deg)
const IDM_A := 1.4                 ## max acceleration, m/s^2
const IDM_B := 2.2                 ## comfortable deceleration
const IDM_T := 1.4                 ## time gap, s
const IDM_S0 := 2.5                ## standstill gap, m
const JUNCTION_HOLD_M := 8.0       ## stop this far before a busy junction
const RESAMPLE_M := 6.0            ## edge geometry spacing (heights from ground_height)
const FLOATS := 16
const CALL_DRIVER_S := 120.0       ## a parked car calls its driver this long before it leaves (the walk back via the compound gate can take 2-3 min)

## A vehicle parked (its driver may get out: world/people.gd) / is about to
## leave (its driver walks back). A car leaves only once v.ready is true
## (driver aboard); after DRIVER_WAIT_S it goes anyway.
signal parked(v: Dictionary)
signal leaving(v: Dictionary)
## A mission-scripted vehicle (claim_vehicle) reached the place drive_to sent
## it to and parked; it stays until told to drive again.
signal arrived(v: Dictionary)
## A vehicle was wrecked by a strike (blast()): it stays as a burning hulk.
signal wrecked(v: Dictionary)
const WRECK_COLOR := Color(0.07, 0.065, 0.06)   ## burnt-out paint
const WRECK_HEAT := 3.0                         ## engine-heat units: the whole hulk ~+24 K, burning parts saturate (estimate)
const WRECK_COOL_S := 1200.0                    ## cools over ~20 min toward WRECK_HEAT_MIN
const WRECK_HEAT_MIN := 0.35
const DRIVER_WAIT_S := 120.0
const DETOUR_AFTER_S := 45.0
const DETOUR_MAX_M := 500.0
const SHORT_LINK_M := 30.0         ## a link this short between two junctions is reserved with them       ## head of a queue this long at a junction: take another way out
var detours := 0                   ## how often the gridlock breaker fired (tests, perf log)

var world: Node3D
var vehicles: Array = []           ## Dictionary per vehicle (see _new_vehicle)
var _edges: Array = []             ## {a, b, cls, width, pts: PackedVector3Array, cum: PackedFloat32Array, len, settle: bool}
var _out := {}                     ## node -> Array of [edge, dir]
var _node_pos := {}                ## node -> Vector3
var _node_kind := {}
var _nodes: Array = []             ## drivable nodes (largest component)
var _next := {}                    ## src node -> {dst node: [edge, dir]}
var _dests: Array = []             ## [node, weight] (all destination nodes)
var _dest_groups: Array = []       ## {nodes, w, cap, centre: Vector2, radius}: settlements, exits, open road
var _exits: Array = []
var _reserve := {}                 ## node -> vehicle id holding the junction
var _types := {}                   ## type -> {mm, count, buf}
var _rng := RandomNumberGenerator.new()
var _settlements: Array = []       ## [Vector2 (x, z), radius]
var _lanes_cache := {}
## Simulation level of detail (performance): vehicles within focus_radius of
## the sensor's look point step every physics tick; the rest step in
## FAR_GROUPS round-robin groups with FAR_GROUPS x dt (6 x 1/60 s = 0.1 s,
## the step the headless tests run everything at). Off-screen cars moving at
## 10 Hz cost a sixth and nobody sees it. No focus (tests): all near.
const FAR_GROUPS := 6
var focus: Node3D
var focus_radius := 1500.0
var _tick := 0
var sim_ms := 0.0                  ## smoothed cost per physics tick (perf log)
var write_ms := 0.0
var lanes_ms := 0.0


func build(p_world: Node3D, settlements: Array) -> void:
	world = p_world
	_settlements = settlements
	_rng.seed = 4242
	if not FileAccess.file_exists(GRAPH):
		push_warning("TrafficManager: no road graph (tools/world/build_road_graph.py)")
		return
	var g: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(GRAPH))
	for n: Dictionary in g.nodes:
		var e := float(n.p[0])
		var no := float(n.p[1])
		_node_pos[int(n.id)] = Vector3(e, float(world.ground_height(e, -no)), -no)
		_node_kind[int(n.id)] = String(n.kind)
	for e: Dictionary in g.edges:
		_edges.append(_make_edge(e))
	_build_network()
	_build_routes()
	_spawn_all()
	_build_meshes()
	_write(true)


func _make_edge(e: Dictionary) -> Dictionary:
	# Densify to RESAMPLE_M with ground heights, so the car follows the
	# terrain between the polyline's vertices.
	var src: Array = e.points
	var pts := PackedVector3Array()
	for i in src.size() - 1:
		var a := Vector2(float(src[i][0]), -float(src[i][1]))
		var b := Vector2(float(src[i + 1][0]), -float(src[i + 1][1]))
		var n := maxi(int(ceil(a.distance_to(b) / RESAMPLE_M)), 1)
		for k in n:
			var p := a.lerp(b, float(k) / n)
			pts.append(Vector3(p.x, float(world.ground_height(p.x, p.y)), p.y))
	var last := Vector2(float(src[-1][0]), -float(src[-1][1]))
	pts.append(Vector3(last.x, float(world.ground_height(last.x, last.y)), last.y))
	var cum := PackedFloat32Array()
	cum.resize(pts.size())
	for i in range(1, pts.size()):
		cum[i] = cum[i - 1] + pts[i].distance_to(pts[i - 1])
	var mid := pts[pts.size() / 2]
	var cls := String(e["class"])
	var settle := _in_settlement(Vector2(mid.x, mid.z), 150.0)
	var lim: float = float(SPEED.get(cls, 10.0))
	if settle and cls == "paved":
		lim = SETTLEMENT_SPEED
	var n := pts.size()
	# Precomputed per edge (performance pass): the speed limit and the
	# horizontal directions at both ends (a -> b), for turn angles.
	var t0 := Vector2(pts[1].x - pts[0].x, pts[1].z - pts[0].z).normalized()
	var t1 := Vector2(pts[n - 1].x - pts[n - 2].x, pts[n - 1].z - pts[n - 2].z).normalized()
	return {"a": int(e.a), "b": int(e.b), "cls": cls, "width": float(e.width_m), "veh": bool(e.veh),
		"pts": pts, "cum": cum, "len": cum[cum.size() - 1], "settle": settle, "lim": lim, "t_start": t0, "t_end": t1}


func _in_settlement(p: Vector2, margin: float) -> bool:
	for s: Array in _settlements:
		if p.distance_to(s[0]) < float(s[1]) + margin:
			return true
	return false


## Drivable edges of the largest connected component.
func _build_network() -> void:
	var adj := {}
	for i in _edges.size():
		var e: Dictionary = _edges[i]
		if not e.veh:
			continue
		for pair: Array in [[e.a, e.b], [e.b, e.a]]:
			if not adj.has(pair[0]):
				adj[pair[0]] = []
			(adj[pair[0]] as Array).append(pair[1])
	var best: Array = []
	var seen := {}
	for n in adj:
		if seen.has(n):
			continue
		var comp: Array = [n]
		seen[n] = true
		var k := 0
		while k < comp.size():
			for m in adj[comp[k]]:
				if not seen.has(m):
					seen[m] = true
					comp.append(m)
			k += 1
		if comp.size() > best.size():
			best = comp
	var keep := {}
	for n in best:
		keep[n] = true
	_nodes = best
	for i in _edges.size():
		var e: Dictionary = _edges[i]
		if not e.veh or not keep.has(e.a):
			continue
		for pair: Array in [[e.a, i, 1], [e.b, i, -1]]:
			if not _out.has(pair[0]):
				_out[pair[0]] = []
			(_out[pair[0]] as Array).append([pair[1], pair[2]])


## Next-hop tables: Dijkstra from every destination backwards would be the
## same graph (roads are two-way), so from every node.
func _build_routes() -> void:
	for src in _nodes:
		var dist := {src: 0.0}
		var first := {}
		var open := [src]
		while not open.is_empty():
			var bi := 0
			for i in range(1, open.size()):
				if dist[open[i]] < dist[open[bi]]:
					bi = i
			var u = open[bi]
			open.remove_at(bi)
			for ed: Array in _out.get(u, []):
				var e: Dictionary = _edges[ed[0]]
				var v = e.b if ed[1] > 0 else e.a
				var w: float = float(e.len) / float(SPEED.get(e.cls, 10.0))
				var nd: float = dist[u] + w
				if not dist.has(v) or nd < dist[v]:
					dist[v] = nd
					first[v] = ed if u == src else first[u]
					if not open.has(v):
						open.append(v)
		_next[src] = first
	# Destinations, by group: each settlement, the map exits, the open road.
	# Shares per group (ESTIMATES), not per node: the town has 43 street-end
	# nodes, and weighting nodes sent ~85 % of trips into it, which jammed
	# its short streets solid after ~15 min (lesson 62).
	var groups := {}
	for n in _nodes:
		var p: Vector3 = _node_pos[n]
		var key := "road"
		if String(_node_kind[n]) == "exit":
			_exits.append(n)
			key = "exit"
		else:
			for si in _settlements.size():
				var st: Array = _settlements[si]
				if p.distance_to(Vector3((st[0] as Vector2).x, p.y, (st[0] as Vector2).y)) < float(st[1]) + 60.0:
					key = "s%d" % si
					break
		if not groups.has(key):
			groups[key] = []
		(groups[key] as Array).append(n)
		_dests.append([n, 1.0])
	for key: String in groups:
		var w := 0.04
		var cap := 1000
		var centre := Vector2.ZERO
		var radius := 0.0
		if key == "exit":
			w = 0.20
		elif key.begins_with("s"):
			var st2: Array = _settlements[int(key.substr(1))]
			centre = st2[0]
			radius = float(st2[1])
			w = 0.40 if radius > 300.0 else 0.12        # the town, a village
			cap = int(6.0 + radius / 20.0)              # cars driving inside at most (town 23, village 15)
		_dest_groups.append({"nodes": groups[key], "w": w, "cap": cap, "centre": centre, "radius": radius + 60.0})


func _pick_dest(not_node: int) -> int:
	# Groups that still have room (a full settlement isn't a destination now).
	var open: Array = []
	var total := 0.0
	for g: Dictionary in _dest_groups:
		if int(g.cap) < 1000 and _driving_in(g.centre, float(g.radius)) >= int(g.cap):
			continue
		open.append(g)
		total += float(g.w)
	for _try in 6:
		var r := _rng.randf() * total
		for g: Dictionary in open:
			r -= float(g.w)
			if r <= 0.0:
				var ns: Array = g.nodes
				var n: int = ns[_rng.randi() % ns.size()]
				if n != not_node:
					return n
				break
	return int(_exits[0]) if not _exits.is_empty() and int(_exits[0]) != not_node else int(_dests[0][0])


func _driving_in(c: Vector2, r: float) -> int:
	var n := 0
	for v: Dictionary in vehicles:
		if v.state == "drive" and v.has("pos"):
			var p: Vector3 = v.pos
			if absf(p.x - c.x) < r and absf(p.z - c.y) < r and Vector2(p.x - c.x, p.z - c.y).length() < r:
				n += 1
	return n


# --------------------------------------------------------------- vehicles ---

func _new_vehicle(id: int) -> Dictionary:
	var t := VehicleKit.pick_type(_rng.randf())
	if not _types.has(t):
		_types[t] = {"count": 0, "members": []}
	var v := {"id": id, "type": t, "slot": int(_types[t].count), "len": float(VehicleKit.TYPES[t].l),
		"paint": VehicleKit.pick_paint(_rng.randf()), "edge": 0, "dir": 1, "s": 0.0, "v": 0.0,
		"dest": 0, "state": "drive", "timer": 0.0, "heat": _rng.randf(), "hidden": false, "teleport": true,
		"reserved": -1, "tag": "", "driver": -1, "ready": true, "called": false}
	_types[t].count = int(_types[t].count) + 1
	(_types[t].members as Array).append(v)
	return v


func _spawn_all() -> void:
	# Edges weighted by length, settlement streets four times as likely.
	var cands: Array = []
	var total := 0.0
	for i in _edges.size():
		var e: Dictionary = _edges[i]
		if not e.veh or not _out.has(e.a):
			continue
		var w: float = float(e.len) * (4.0 if e.settle else 1.0)
		cands.append([i, w])
		total += w
	for k in N_VEHICLES:
		var v := _new_vehicle(k)
		for _try in 10:
			var r := _rng.randf() * total
			var ei: int = cands[0][0]
			for c: Array in cands:
				r -= float(c[1])
				if r <= 0.0:
					ei = int(c[0])
					break
			var e: Dictionary = _edges[ei]
			v.edge = ei
			v.dir = 1 if _rng.randf() < 0.5 else -1
			v.s = _rng.randf_range(5.0, maxf(float(e.len) - 5.0, 5.1))
			if _clear_at(v):
				break
		var e2: Dictionary = _edges[v.edge]
		if e2.settle and _rng.randf() < 0.35:
			v.state = "park"
			v.timer = _rng.randf_range(30.0, 900.0)
			v.heat = _rng.randf() * 0.4
		else:
			v.v = _limit(v)
		v.dest = _pick_dest(_end_node(v))
		vehicles.append(v)


func _clear_at(v: Dictionary) -> bool:
	for o: Dictionary in vehicles:
		if int(o.edge) == int(v.edge) and int(o.dir) == int(v.dir) and absf(float(o.s) - float(v.s)) < 15.0:
			return false
	return true


func _end_node(v: Dictionary) -> int:
	var e: Dictionary = _edges[v.edge]
	return int(e.b) if int(v.dir) > 0 else int(e.a)


## Position and forward direction of vehicle v, remembering the polyline
## segment it is on (s only moves forward, so the segment changes by one at
## a time: no search per tick).
func _vpose(v: Dictionary) -> void:
	var e: Dictionary = _edges[v.edge]
	var cum: PackedFloat32Array = e.cum
	var pts: PackedVector3Array = e.pts
	var L: float = e.len
	var dir := int(v.dir)
	var u := clampf(float(v.s) if dir > 0 else L - float(v.s), 0.0, L)
	var seg: int = clampi(int(v.get("seg", 0)), 0, cum.size() - 2)
	while seg < cum.size() - 2 and cum[seg + 1] < u:
		seg += 1
	while seg > 0 and cum[seg] > u:
		seg -= 1
	v.seg = seg
	var f := (u - cum[seg]) / maxf(cum[seg + 1] - cum[seg], 1e-4)
	v.pos = pts[seg].lerp(pts[seg + 1], f)
	v.fwd = (pts[seg + 1] - pts[seg]).normalized() * float(dir)


## Position and forward direction at distance s along edge e travelled in
## direction dir (general lookup: queries, not the per-tick path).
func _pose(e: Dictionary, dir: int, s: float) -> Array:
	var cum: PackedFloat32Array = e.cum
	var pts: PackedVector3Array = e.pts
	var L: float = e.len
	var u := clampf(s if dir > 0 else L - s, 0.0, L)
	var lo := 0
	var hi := cum.size() - 1
	while hi - lo > 1:
		var mid := (lo + hi) >> 1
		if cum[mid] <= u:
			lo = mid
		else:
			hi = mid
	var seg := maxf(cum[hi] - cum[lo], 1e-4)
	var f := (u - cum[lo]) / seg
	var p := pts[lo].lerp(pts[hi], f)
	var fwd := (pts[hi] - pts[lo]).normalized() * float(dir)
	return [p, fwd]


func _limit(v: Dictionary) -> float:
	return float(_edges[v.edge].lim)


func _turn_angle(v: Dictionary, nxt: Array) -> float:
	var e: Dictionary = _edges[v.edge]
	var a: Vector2 = e.t_end if int(v.dir) > 0 else -(e.t_start as Vector2)
	var e2: Dictionary = _edges[nxt[0]]
	var b: Vector2 = e2.t_start if int(nxt[1]) > 0 else -(e2.t_end as Vector2)
	return rad_to_deg(acos(clampf(a.dot(b), -1.0, 1.0)))


## The edge after this one: toward the destination; a U-turn at a dead end.
func _next_edge(v: Dictionary) -> Array:
	var node := _end_node(v)
	if v.has("detour") and int(v.detour[2]) == node:
		return [int(v.detour[0]), int(v.detour[1])]
	if node == int(v.dest) or not _next.has(node) or not (_next[node] as Dictionary).has(int(v.dest)):
		return []
	var nx: Array = _next[node][int(v.dest)]
	return nx


func _physics_process(delta: float) -> void:
	if vehicles.is_empty():
		return
	var t0 := Time.get_ticks_usec()
	# Lanes: driving vehicles per (edge, direction), unordered. Kept current
	# by _lane_move() on every lane change; rebuilt once a second anyway as
	# a safety net.
	if _tick % 60 == 0 or _lanes_cache.is_empty():
		var fresh := {}
		for v: Dictionary in vehicles:
			if v.state != "drive":
				continue
			var key := _lane_key(v)
			if not fresh.has(key):
				fresh[key] = []
			(fresh[key] as Array).append(v)
		_lanes_cache = fresh
	var lanes := _lanes_cache
	# A reservation whose holder no longer claims it (moved on to another
	# junction, parked, left the map) is stale: drop it. Vehicle ids are
	# their index in `vehicles`.
	for node in _reserve.keys():
		var h: Dictionary = vehicles[int(_reserve[node])]
		if (int(h.reserved) != int(node) and int(h.get("reserved2", -1)) != int(node)) or h.state != "drive":
			_reserve.erase(node)
	var tl := Time.get_ticks_usec()
	lanes_ms = lerpf(lanes_ms, (tl - t0) / 1000.0, 0.05)
	_tick += 1
	var has_focus := focus != null and is_instance_valid(focus)
	var fp := focus.global_position if has_focus else Vector3.ZERO
	var r2 := focus_radius * focus_radius
	var group := _tick % FAR_GROUPS
	for v: Dictionary in vehicles:
		var dt := delta
		if has_focus:
			var near := false
			if v.state == "drive" and v.has("pos"):
				var p: Vector3 = v.pos
				near = (p.x - fp.x) * (p.x - fp.x) + (p.z - fp.z) * (p.z - fp.z) < r2
			if not near:
				if int(v.id) % FAR_GROUPS != group:
					v.moved = false
					continue
				dt = delta * FAR_GROUPS
		v.moved = true
		match String(v.state):
			"drive":
				_drive(v, dt, lanes)
			"park":
				v.timer = float(v.timer) - dt
				v.heat = float(v.heat) * exp(-dt / 900.0)
				if float(v.timer) <= CALL_DRIVER_S and not bool(v.called):
					v.called = true
					leaving.emit(v)
				if float(v.timer) < -DRIVER_WAIT_S:
					v.ready = true
				if float(v.timer) <= 0.0 and bool(v.ready) and _gap_free(v, lanes, 18.0, 8.0):
					v.called = false
					v.state = "drive"
					v.dest = _pick_dest(_end_node(v))
					_lane_move(v, -1)
			"wreck":
				# A burnt hulk cools slowly; nothing else happens to it.
				v.heat = WRECK_HEAT_MIN + (float(v.heat) - WRECK_HEAT_MIN) * exp(-dt / WRECK_COOL_S)
				if _tick % 120 == 0:
					v.written = ""            # rewrite now and then: the IR heat is in the instance data
			"away":
				v.timer = float(v.timer) - dt
				if float(v.timer) <= 0.0:
					_reenter(v)
	var t1 := Time.get_ticks_usec()
	_write(false)
	var t2 := Time.get_ticks_usec()
	sim_ms = lerpf(sim_ms, (t1 - t0) / 1000.0, 0.05)
	write_ms = lerpf(write_ms, (t2 - t1) / 1000.0, 0.05)


func _drive(v: Dictionary, dt: float, lanes: Dictionary) -> void:
	var e: Dictionary = _edges[v.edge]
	var L: float = e.len
	var s: float = v.s
	var vel: float = v.v
	if v.has("halt_d"):
		# Halting (missions: halt()): a standing obstacle that comes closer as
		# the car rolls on; stopped, it parks where it is.
		v.halt_d = float(v.halt_d) - vel * dt
		if vel < 0.3 and float(v.halt_d) < 12.0:
			v.erase("halt_d")
			v.v = 0.0
			_arrive(v)
			return
	var v0 := _limit(v)
	var nx := _next_edge(v)
	var remaining := L - s
	# Slow for a turn ahead, and for a lower limit on the next edge (drivers
	# brake before the sign, not after: comfortable deceleration over the
	# remaining distance, v^2 = v_next^2 + 2 b d).
	if not nx.is_empty():
		if remaining < 30.0 and _turn_angle(v, nx) > 35.0:
			v0 = minf(v0, TURN_SPEED + remaining * 0.25)
		var lim2: float = float(_edges[nx[0]].lim)
		if lim2 < v0:
			v0 = minf(v0, sqrt(lim2 * lim2 + 2.0 * IDM_B * 0.8 * maxf(remaining - 5.0, 0.0)))
	# Gap to the leader: same lane, else the last car on the next edge.
	var gap := 1e4
	var lead_v := v0
	# Lanes are short lists (140 vehicles on ~130 lanes): scanning for the
	# nearest car ahead beats sorting every lane every tick.
	var lane: Array = lanes.get(int(v.edge) * 2 + (1 if int(v.dir) > 0 else 0), [])
	var ld: Dictionary = {}
	var best_s := INF
	for o: Dictionary in lane:
		var os := float(o.s)
		if (os > s or (os == s and int(o.id) > int(v.id))) and os < best_s and int(o.id) != int(v.id):
			best_s = os
			ld = o
	if not ld.is_empty():
		gap = best_s - s - float(ld.len)
		lead_v = float(ld.v)
	elif not nx.is_empty():
		var lane2: Array = lanes.get(int(nx[0]) * 2 + (1 if int(nx[1]) > 0 else 0), [])
		var ld2: Dictionary = {}
		var low := INF
		for o: Dictionary in lane2:
			if float(o.s) < low:
				low = float(o.s)
				ld2 = o
		if not ld2.is_empty():
			gap = remaining + low - float(ld2.len)
			lead_v = float(ld2.v)
	if v.has("halt_d") and float(v.halt_d) < gap:
		gap = maxf(float(v.halt_d), 0.1)
		lead_v = 0.0
	# Junction: one vehicle at a time. A busy junction is a standing
	# obstacle at the stop line.
	var node := _end_node(v)
	var is_junction := String(_node_kind.get(node, "end")) == "junction"
	if is_junction and remaining < 40.0:
		var holder: int = _reserve.get(node, -1)
		# Reserve only with room to clear the junction on the other side
		# ("don't block the box"): otherwise close junctions deadlock.
		var room := true
		if not nx.is_empty():
			var lane3: Array = lanes.get(int(nx[0]) * 2 + (1 if int(nx[1]) > 0 else 0), [])
			for o: Dictionary in lane3:
				if float(o.s) - float(o.len) <= float(v.len) + IDM_S0:
					room = false
		var out_key := -1 if nx.is_empty() else int(nx[0]) * 2 + (1 if int(nx[1]) > 0 else 0)
		# A short link to another junction (< SHORT_LINK_M) is held together
		# with this one: two cars entering a 14 m link from both ends, each
		# with its tail still in the junction behind, deadlocked for good.
		var far := -1
		if not nx.is_empty() and float(_edges[int(nx[0])].len) < SHORT_LINK_M:
			var e2: Dictionary = _edges[int(nx[0])]
			var k: int = int(e2.b) if int(nx[1]) > 0 else int(e2.a)
			if String(_node_kind.get(k, "")) == "junction" and k != node:
				far = k
				if _reserve.get(k, -1) != -1 and _reserve.get(k, -1) != int(v.id):
					room = false
		if holder == -1 and remaining < 14.0 and room:
			_free(v)                 # one junction at a time: drop an older hold
			_reserve[node] = int(v.id)
			v.reserved = node
			v.reserved2 = far
			if far >= 0:
				_reserve[far] = int(v.id)
			v.res_in = _lane_key(v)
			v.res_out = out_key
			holder = int(v.id)
		if holder == -1 and remaining < 14.0 and not room:
			holder = -2              # treat as busy: wait at the line
		# Platoon: a car from the same lane going the same way out may follow
		# the holder through (its car-following keeps the distance). One car
		# per junction capped the town's queues at a crawl.
		if holder >= 0 and holder != int(v.id) and room:
			var h: Dictionary = vehicles[holder]
			if int(h.get("res_in", -9)) == _lane_key(v) and int(h.get("res_out", -9)) == out_key:
				holder = -1
		if holder != -1 and holder != int(v.id):
			var stop := remaining - JUNCTION_HOLD_M
			if stop < gap:
				gap = maxf(stop, 0.1)
				lead_v = 0.0
	# Arriving at the destination: stop ~3 m before the node. (The IDM keeps
	# its standstill gap s0 to an obstacle, so the obstacle sits s0 - 3 m
	# past the stop point; asking for 2 m short of the node stopped cars at
	# 4.5 m, short of the arrival test, and they waited there for ever.)
	if nx.is_empty() and node == int(v.dest) and remaining + IDM_S0 - 3.0 < gap:
		gap = maxf(remaining + IDM_S0 - 3.0, 0.1)
		lead_v = 0.0
	# IDM.
	var dv := vel - lead_v
	var s_star := IDM_S0 + maxf(0.0, vel * IDM_T + vel * dv / (2.0 * sqrt(IDM_A * IDM_B)))
	var acc := IDM_A * (1.0 - pow(vel / maxf(v0, 0.1), 4.0) - pow(s_star / maxf(gap, 0.1), 2.0))
	acc = clampf(acc, -8.0, IDM_A)
	vel = maxf(vel + acc * dt, 0.0)
	s += vel * dt
	v.heat = float(v.heat) + (1.0 - float(v.heat)) * (dt / 300.0)
	v.v = vel
	if s >= L:
		_cross_node(v, s - L, nx)
	else:
		v.s = s
		if nx.is_empty() and node == int(v.dest) and remaining < 6.0 and vel < 0.5:
			_arrive(v)
	# Gridlock breaker: at the head of a queue for a junction for 45 s (the
	# streets beyond are a ring of short edges that can lock each other),
	# take another way out; the next-hop tables route on from there.
	if is_junction and remaining < 20.0 and vel < 0.3 and gap >= remaining - JUNCTION_HOLD_M - 1.0:
		v.wait = float(v.get("wait", 0.0)) + dt
		if float(v.wait) > DETOUR_AFTER_S:
			v.wait = 0.0
			_pick_detour(v, node, nx, lanes)
	else:
		v.wait = 0.0
	# A holder that hasn't moved for a while (stuck behind a queue before
	# entering) lets the junction go.
	if int(v.reserved) >= 0 and int(v.reserved) == _end_node(v) and vel < 0.3:
		v.stuck = float(v.get("stuck", 0.0)) + dt
		if float(v.stuck) > 6.0 and remaining > 3.0:
			_free(v)
			v.stuck = 0.0
	else:
		v.stuck = 0.0
	# Release a junction once the whole vehicle is past it (rear bumper
	# beyond the node). Waiting for 10 m deadlocked the town: a holder that
	# stopped just past one junction, queued at the next, kept the first.
	if int(v.reserved) >= 0 and int(v.reserved) != _end_node(v) and float(v.s) > float(v.len) + 0.5:
		if _reserve.get(int(v.reserved), -1) == int(v.id):
			_reserve.erase(int(v.reserved))
		# The far junction of a short link (held together with this one)
		# becomes the one held.
		v.reserved = int(v.get("reserved2", -1))
		v.reserved2 = -1


func _pick_detour(v: Dictionary, node: int, nx: Array, lanes: Dictionary) -> void:
	var opts: Array = []
	for o: Array in _out.get(node, []):
		if int(o[0]) == int(v.edge):
			continue                                  # not back the way it came
		if float(_edges[int(o[0])].len) > DETOUR_MAX_M:
			continue                                  # round the block, not out of town
		if not nx.is_empty() and int(o[0]) == int(nx[0]):
			continue
		var room := true
		for c: Dictionary in lanes.get(int(o[0]) * 2 + (1 if int(o[1]) > 0 else 0), []):
			if float(c.s) - float(c.len) <= float(v.len) + IDM_S0:
				room = false
		if room:
			opts.append(o)
	if opts.is_empty():
		return
	var o2: Array = opts[_rng.randi() % opts.size()]
	v.detour = [int(o2[0]), int(o2[1]), node]
	detours += 1


func _cross_node(v: Dictionary, over: float, nx: Array) -> void:
	var node := _end_node(v)
	var old_key := _lane_key(v)
	v.erase("detour")
	if String(_node_kind.get(node, "")) == "exit":
		# Through traffic leaves the map; it comes back in a while.
		v.state = "away"
		v.hidden = true
		v.timer = _rng.randf_range(60.0, 300.0)
		_free(v)
		_lane_move(v, old_key)
		return
	if nx.is_empty():
		# Dead end or no route: turn round (stopping at the end until the
		# other lane is clear).
		var turned := {"edge": v.edge, "dir": -int(v.dir), "s": 0.0}
		if not _gap_free(turned, _lanes_cache, 0.0, 12.0):
			v.s = float(_edges[v.edge].len) - 0.1
			v.v = 0.0
			return
		v.dir = -int(v.dir)
		v.s = 0.0
		v.v = 0.0
		v.seg = 0 if int(v.dir) > 0 else 1 << 20
		if not bool(v.get("scripted", false)):
			v.dest = _pick_dest(node)
		_lane_move(v, old_key)
		return
	v.edge = int(nx[0])
	v.dir = int(nx[1])
	v.s = minf(over, 1.0)
	v.seg = 0 if int(v.dir) > 0 else 1 << 20
	_lane_move(v, old_key)


func _lane_key(v: Dictionary) -> int:
	return int(v.edge) * 2 + (1 if int(v.dir) > 0 else 0)


## Keep the tick's lane lists true when a vehicle changes lane mid-tick
## (crossed a node, turned round, re-entered, pulled out): later vehicles
## in the same tick must see it where it now is.
func _lane_move(v: Dictionary, old_key: int) -> void:
	if old_key >= 0 and _lanes_cache.has(old_key):
		(_lanes_cache[old_key] as Array).erase(v)
	if v.state != "drive":
		return
	var k := _lane_key(v)
	if not _lanes_cache.has(k):
		_lanes_cache[k] = []
	(_lanes_cache[k] as Array).append(v)


## No driving vehicle in v's lane from `behind` metres back to `ahead`
## metres forward of v.s (pulling out / turning into a lane).
func _gap_free(v: Dictionary, lanes: Dictionary, behind: float, ahead: float) -> bool:
	var lane: Array = lanes.get(int(v.edge) * 2 + (1 if int(v.dir) > 0 else 0), [])
	for o: Dictionary in lane:
		if int(o.id) == int(v.get("id", -1)):
			continue
		var d := float(o.s) - float(v.s)
		if d > -behind - float(o.len) and d < ahead + float(o.len):
			return false
	return true


func _arrive(v: Dictionary) -> void:
	_free(v)
	var node := _end_node(v)
	if bool(v.get("scripted", false)):
		v.state = "park"
		v.timer = INF
		v.v = 0.0
		v.called = true
		_lane_move(v, _lane_key(v))
		arrived.emit(v)
		return
	if String(_node_kind.get(node, "")) != "exit" and _rng.randf() < 0.8:
		v.state = "park"
		v.timer = _rng.randf_range(60.0, 1200.0)
		v.v = 0.0
		v.called = false
		parked.emit(v)
		_lane_move(v, _lane_key(v))
	v.dest = _pick_dest(node)


func _free(v: Dictionary) -> void:
	for key: String in ["reserved", "reserved2"]:
		var n := int(v.get(key, -1))
		if n >= 0 and _reserve.get(n, -1) == int(v.id):
			_reserve.erase(n)
		v[key] = -1


func _reenter(v: Dictionary) -> void:
	if _exits.is_empty():
		return
	var ex: int = _exits[_rng.randi() % _exits.size()]
	var outs: Array = _out.get(ex, [])
	if outs.is_empty():
		return
	var ed: Array = outs[0]
	v.edge = int(ed[0])
	v.dir = int(ed[1])
	v.s = 2.0
	v.seg = 0 if int(v.dir) > 0 else 1 << 20
	v.v = _limit(v)
	v.state = "drive"
	v.hidden = false
	v.teleport = true
	v.dest = _pick_dest(ex)
	_lane_move(v, -1)


# -------------------------------------------------------------- rendering ---

func _build_meshes() -> void:
	var mat := WorldMaterial.vehicle()
	for t: String in _types:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.use_colors = true
		mm.use_custom_data = true
		mm.mesh = VehicleKit.mesh(t)
		mm.instance_count = int(_types[t].count)
		# The whole map: vehicles are everywhere; per-type count is small.
		mm.custom_aabb = AABB(Vector3(-30000, 0, -30000), Vector3(60000, 3000, 60000))
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "Traffic_" + t
		mmi.multimesh = mm
		mmi.material_override = mat
		mmi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
		add_child(mmi)
		_types[t].mm = mm


## Kerbside offset: drive on the right; parked cars pull further over.
func _lateral(v: Dictionary) -> float:
	var e: Dictionary = _edges[v.edge]
	var w: float = e.width
	return w * 0.25 + (w * 0.2 + 0.6 if v.state == "park" or v.state == "wreck" else 0.0)


## One buffer per type: 3x4 transform, colour (paint), custom (heat).
## Only vehicles that move (or changed state) are rewritten: the buffer is
## carried over from the last tick. Packed arrays are values (lesson 29):
## filled in locals.
func _write(first: bool) -> void:
	for t: String in _types:
		var td: Dictionary = _types[t]
		if not td.has("mm"):
			continue
		var n := int(td.count) * 20
		var prev: PackedFloat32Array = td.get("buf", PackedFloat32Array())
		var has_prev := prev.size() == n and not first
		var buf := prev.duplicate() if has_prev else PackedFloat32Array()
		if not has_prev:
			buf.resize(n)
		var prev_fixed := prev.duplicate() if has_prev else PackedFloat32Array()
		for v: Dictionary in td.members:
			var st := String(v.state)
			var dirty := not has_prev or (st == "drive" and bool(v.get("moved", true))) or String(v.get("written", "")) != st or bool(v.teleport)
			if not dirty:
				continue
			v.written = st
			var i := int(v.slot) * 20
			if bool(v.hidden):
				for k in 20:
					buf[i + k] = 0.0
				continue
			if st == "drive" or not v.has("pos"):
				_vpose(v)
			var fwd: Vector3 = v.fwd
			# right = fwd x up, up = right x fwd; model nose is -Z.
			var right := Vector3(-fwd.z, 0.0, fwd.x).normalized()
			var up := right.cross(fwd).normalized()
			var p: Vector3 = (v.pos as Vector3) + right * _lateral(v) + Vector3(0, 0.05, 0)
			buf[i] = right.x
			buf[i + 1] = up.x
			buf[i + 2] = -fwd.x
			buf[i + 3] = p.x
			buf[i + 4] = right.y
			buf[i + 5] = up.y
			buf[i + 6] = -fwd.y
			buf[i + 7] = p.y
			buf[i + 8] = right.z
			buf[i + 9] = up.z
			buf[i + 10] = -fwd.z
			buf[i + 11] = p.z
			var c: Color = v.paint
			buf[i + 12] = c.r
			buf[i + 13] = c.g
			buf[i + 14] = c.b
			buf[i + 15] = 1.0
			buf[i + 16] = float(v.heat)
			# A vehicle that jumped (re-entered at a map exit) must not be
			# interpolated across the map: its previous state = its current.
			if bool(v.teleport) and has_prev:
				for k in 20:
					prev_fixed[i + k] = buf[i + k]
			v.teleport = false
		(td.mm as MultiMesh).set_buffer_interpolated(buf, prev_fixed if has_prev else buf)
		td.buf = buf


# ------------------------------------------------------- mission scripting ---

## The drivable node nearest to p (largest connected part of the network).
func nearest_node(p: Vector3) -> int:
	var best := -1
	var bd := INF
	for n: int in _nodes:
		var q: Vector3 = _node_pos[n]
		var d := Vector2(q.x - p.x, q.z - p.z).length_squared()
		if d < bd and _out.has(n):
			bd = d
			best = n
	return best


## Take a vehicle of `type` out of the free traffic for a mission and park it
## at the drivable node nearest `near`. It stays parked (no timer, no driver
## calls) until drive_to(). Its own driver is retired: if he was aboard,
## PeopleManager.evict_driver() gets him out (the mission director calls it).
func claim_vehicle(type: String, near: Vector3, paint: Color = Color(0, 0, 0, 0)) -> Dictionary:
	var cand: Dictionary = {}
	for pass_i in 2:
		for v: Dictionary in vehicles:
			if bool(v.get("scripted", false)) or v.state == "wreck":
				continue
			if pass_i == 0 and String(v.type) != type:
				continue
			cand = v
			break
		if not cand.is_empty():
			break
	if cand.is_empty():
		return {}
	var node := nearest_node(near)
	if node < 0:
		return {}
	_free(cand)
	if cand.state == "drive":
		var k := _lane_key(cand)
		if _lanes_cache.has(k):
			(_lanes_cache[k] as Array).erase(cand)
	cand.scripted = true
	cand.former_driver = int(cand.driver)    # PeopleManager.evict_driver() puts him out
	cand.driver = -1
	# Arrive along an edge that ends at the node: the reverse of one leaving it.
	var ed: Array = (_out[node] as Array)[0]
	cand.edge = int(ed[0])
	cand.dir = -int(ed[1])
	# Cars already parked here by a mission take the kerb slots nearest the
	# node; this one goes behind them (7 m slots), not on top of them.
	var taken := 0
	for o: Dictionary in vehicles:
		if bool(o.get("scripted", false)) and o.state == "park" and int(o.id) != int(cand.id) and int(o.edge) == int(ed[0]) and int(o.dir) == -int(ed[1]):
			taken += 1
	cand.s = maxf(float(_edges[cand.edge].len) - 4.0 - 7.0 * taken, 0.0)
	cand.seg = 0 if int(cand.dir) > 0 else 1 << 20
	cand.state = "park"
	cand.timer = INF
	cand.v = 0.0
	cand.hidden = false
	cand.teleport = true
	cand.ready = true
	cand.called = true
	cand.dest = node
	cand.written = ""
	if paint.a > 0.0:
		cand.paint = paint
	_vpose(cand)
	return cand


## Send a scripted vehicle to the drivable node nearest p; `arrived` fires
## when it has parked there.
func drive_to(v: Dictionary, p: Vector3) -> void:
	var node := nearest_node(p)
	if node < 0:
		return
	v.dest = node
	v.ready = true
	if v.state == "park":
		v.state = "drive"
		v.timer = 0.0
		v.written = ""
		_lane_move(v, -1)


## Mission: stop a driving vehicle on the road where it is, braking
## comfortably (stopping distance at IDM_B plus a margin), then park it
## there (state "park", arrived emitted). Vehicles behind it queue up.
func halt(v: Dictionary) -> void:
	if v.state != "drive":
		return
	var vel := float(v.v)
	v.halt_d = vel * vel / (2.0 * IDM_B) + 15.0


## Mission: turn a parked or halted vehicle round on the spot (onto the
## other lane of the same road), so drive_to() can send it back the way it
## came. Long edges have no node to turn at (the town-village highway is one
## 14 km edge).
func u_turn(v: Dictionary) -> void:
	if v.state == "wreck":
		return
	var old_key := _lane_key(v)
	_free(v)
	v.dir = -int(v.dir)
	v.s = float(_edges[v.edge].len) - float(v.s)
	v.seg = 0 if int(v.dir) > 0 else 1 << 20
	v.written = ""
	v.teleport = true
	_lane_move(v, old_key)


## A weapon detonated at pos: every vehicle with any part within `reach`
## (centre distance minus half its length) is wrecked: stopped, pushed to
## the kerb, charred, hot. Returns the wrecked vehicle ids (the people in
## them are the people manager's business: PeopleManager.blast). A
## gameplay abstraction: no partial damage, no blast push.
func blast(pos: Vector3, reach: float) -> Array:
	var out: Array = []
	for v: Dictionary in vehicles:
		if v.state == "wreck" or bool(v.hidden) or not v.has("pos"):
			continue
		var p: Vector3 = v.pos
		var d := Vector2(p.x - pos.x, p.z - pos.z).length() - float(v.len) * 0.5
		if d > reach:
			continue
		var old_key := _lane_key(v) if v.state == "drive" else -1
		_free(v)
		v.state = "wreck"
		v.v = 0.0
		v.timer = 0.0
		v.paint = WRECK_COLOR
		v.heat = WRECK_HEAT
		v.written = ""
		v.teleport = false
		_lane_move(v, old_key)
		out.append(int(v.id))
		wrecked.emit(v)
	return out


## Where the driver gets in or out: beside the driver's door (left, the
## region drives on the right), at ground level. World coordinates.
func door_point(v: Dictionary) -> Vector3:
	if not v.has("pos"):
		_vpose(v)
	var fwd: Vector3 = v.fwd
	var right := Vector3(-fwd.z, 0.0, fwd.x).normalized()
	var p: Vector3 = (v.pos as Vector3) + right * (_lateral(v) - float(VehicleKit.TYPES[v.type].w) * 0.5 - 0.6) + fwd * 0.4
	p.y = float(world.ground_height(p.x, p.z))
	return p


## Vehicles near a point (missions, sensor tasks): [{vehicle, pos}].
func vehicles_near(p: Vector3, r: float) -> Array:
	var out: Array = []
	for v: Dictionary in vehicles:
		if bool(v.hidden):
			continue
		var pos: Vector3 = _pose(_edges[v.edge], int(v.dir), float(v.s))[0]
		if Vector2(pos.x - p.x, pos.z - p.z).length() < r:
			out.append({"vehicle": v, "pos": pos})
	return out
