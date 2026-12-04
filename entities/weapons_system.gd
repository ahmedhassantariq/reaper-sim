class_name WeaponsSystem
extends Node3D
## Weapons employment in the scene: master arm, station select, the release
## check (sim/weapons.gd fly-out), release from the stores (mass and drag
## leave the flight model), rounds in flight (drawn), impacts handed to the
## world's StrikeEffects, and a BDA line in the GCS log.
## Gameplay abstraction throughout (CLAUDE.md).

signal event(text: String, warn: bool)

var aircraft: Aircraft
var turret: SensorTurret
var world: Node3D
var effects: StrikeEffects
var sim := Weapons.new()
var selected := -1                ## station index (Stores.STATIONS)
var zone := {"ok": false, "reason": "NO WEAPON"}
var tof_left := -1.0              ## s to impact of the last round released
var _zone_t := 0.0
var _zone_job := {}               ## release-zone fly-out in progress (sim.check_begin)
const ZONE_STEPS_PER_TICK := 120  ## ~1 ms of script per physics tick
var _round_nodes := {}            ## Round.id -> Node3D
var _round_mesh: Mesh
var _round_mat: Material
var visual: AircraftVisual        ## the aircraft model: weapons in flight use the same store models (GcsScreen sets it)
var _round_store := {}            ## Round.id -> store type it left the rail as
var release_log: Array = []       ## {t, station, kind, mass_before, mass_after, cg_before, cg_after}: SMS page
var _trails := {}                 ## Round.id -> GPUParticles3D smoke trail (rocket motors)
## Collateral damage estimate at the aim point for the selected weapon
## (estimate_cde), refreshed 4 times a second while armed. cde_exclude: the
## mission's designated targets ([kind, id]), not counted as civilians.
var cde: Dictionary = {}
var cde_exclude: Array = []
var _cde_t := 0.0


func _ready() -> void:
	var c := CylinderMesh.new()
	c.top_radius = 0.09
	c.bottom_radius = 0.13
	c.height = 1.8
	_round_mesh = c
	_round_mat = WorldMaterial.solid(Color(0.33, 0.36, 0.28), 0.6, 0.4, ThermalModel.Cls.METAL)


func stores() -> Stores:
	return aircraft.fm.stores


## Weapon kind on the selected station ("" if none).
func selected_kind() -> String:
	if selected < 0:
		return ""
	var st := stores()
	if st.loaded[selected] == "" or int(st.rounds[selected]) <= 0:
		return ""
	return Weapons.STORE_WEAPON.get(st.loaded[selected], "")


## Next station with a releasable round (cycles).
func select_next() -> String:
	var st := stores()
	for k in range(1, Stores.STATIONS.size() + 1):
		var i := (selected + k) % Stores.STATIONS.size()
		if st.loaded[i] != "" and int(st.rounds[i]) > 0 and Weapons.STORE_WEAPON.has(st.loaded[i]):
			selected = i
			return "SMS  STA %d  %s  (%d)" % [i + 1, Weapons.SPECS[selected_kind()].name, int(st.rounds[i])]
	selected = -1
	return "SMS  NO WEAPON"


func select_station(i: int) -> String:
	var st := stores()
	if st.loaded[i] != "" and int(st.rounds[i]) > 0 and Weapons.STORE_WEAPON.has(st.loaded[i]):
		selected = i
		return "SMS  STA %d  %s" % [i + 1, Weapons.SPECS[selected_kind()].name]
	return "SMS  STA %d  NOTHING TO RELEASE" % (i + 1)


func set_arm(on: bool) -> String:
	if on and aircraft.fm.on_ground:
		return "SMS  ARM INHIBITED ON GROUND"
	sim.master_arm = on
	if on and selected_kind() == "":
		select_next()
	return "SMS  MASTER " + ("ARM" if on else "SAFE")


func _aim_coords() -> Vector3:
	if turret.spi.is_finite():
		return turret.spi
	return turret.hit


## Collateral damage estimate (gameplay abstraction, ESTIMATES): who would
## be hurt if weapon `kind` hit `aim`. Same radii as the strike effects
## (world/strike_effects.gd): casualties inside 0.9 x the house reach, people
## knocked down out to twice that, houses within the reach (plus half their
## size) come down with whoever is inside. People in a car count where the
## car is. `exclude`: [kind, id] pairs not counted (the designated target).
## Returns {level 1-4, civ (inside), near (out to 2 x), houses, radius}.
##   1: nobody and no building in reach   2: people near or buildings, nobody inside
##   3: one or two inside                 4: three or more inside
static func estimate_cde(w: Node3D, kind: String, aim: Vector3, exclude: Array = []) -> Dictionary:
	if kind == "" or not aim.is_finite() or w == null or w.get("people") == null:
		return {}
	var k: Dictionary = StrikeEffects.KIND.get(kind, StrikeEffects.KIND["GBU12"])
	var reach := float(k.reach)
	var r := reach * 0.9
	var pm: PeopleManager = w.people
	var houses := {}
	for hi in pm.town.houses.size():
		var h: Dictionary = pm.town.houses[hi]
		if not bool(h.alive):
			continue
		var o: Vector3 = (h.xform as Transform3D).origin
		if absf(o.x - aim.x) > reach + 12.0 or absf(o.z - aim.z) > reach + 12.0:
			continue
		var sz: Vector3 = h.size
		if Vector2(o.x - aim.x, o.z - aim.z).length() < reach + maxf(sz.x, sz.z) * 0.5:
			houses[hi] = true
	var skip := {}
	for e: Array in exclude:
		skip["%s:%d" % [e[0], int(e[1])]] = true
	var civ := 0
	var near := 0
	for p: Dictionary in pm.persons:
		var st: int = p.state
		if st == PeopleManager.State.DOWN or skip.has("person:%d" % int(p.id)):
			continue
		if st == PeopleManager.State.CAR and skip.has("vehicle:%d" % int(p.vehicle)):
			continue
		if st == PeopleManager.State.IN:
			if int(p.inside) >= 0 and houses.has(int(p.inside)):
				civ += 1
			continue
		var q := pm.person_world_pos(p)
		var d := Vector2(q.x - aim.x, q.z - aim.z).length()
		if d < r:
			civ += 1
		elif d < r * 2.0:
			near += 1
	var level := 1
	if civ >= 3:
		level = 4
	elif civ >= 1:
		level = 3
	elif near > 0 or not houses.is_empty():
		level = 2
	return {"level": level, "civ": civ, "near": near, "houses": houses.size(), "radius": r}


## Release the selected weapon if the check passes. Returns a log line.
func release() -> String:
	var kind := selected_kind()
	if kind == "":
		return "SMS  NO WEAPON SELECTED"
	var fm := aircraft.fm
	var chk := sim.check_release(kind, fm.position, fm.velocity, turret.spot, _aim_coords(), world.ground_height)
	if not chk.ok:
		return "SMS  NO RELEASE: " + String(chk.reason)
	var station: int = selected
	var store := stores().release_round(station)
	if store == "":
		return "SMS  NO RELEASE: EMPTY"
	var st_pos: Vector3 = fm.basis * (Stores.STATIONS[station].pos as Vector3)
	var mass_after := fm.mass()
	var cg_after := stores().lateral_moment() / maxf(mass_after, 1.0)    # lateral CG, m (+ = right)
	var r := sim.release(kind, fm.position + st_pos, fm.velocity, turret.spot, _aim_coords())
	r.station = station
	_round_store[r.id] = store
	tof_left = float(chk.get("tof", 0.0))
	release_log.append({"age": 0.0, "station": station, "kind": kind,
		"mass_drop": float(Weapons.SPECS[kind].mass_kg), "mass_after": mass_after, "cg_after": cg_after,
		"alt0": fm.position.y, "dalt_max": 0.0, "bank_max": 0.0,
		"bank0": rad_to_deg(atan2(-fm.basis.x.y, fm.basis.y.y)), "aim": _aim_coords()})
	if selected_kind() == "":
		select_next()
	# The release changes the aircraft: lighter (it zooms up a little until
	# the autopilot settles it) and, off a wing station, a rolling moment.
	event.emit("REL  STA %d %s  -%d KG  GROSS %d KG  CG %+.2f M" % [station + 1, Weapons.SPECS[kind].name,
		roundi(float(Weapons.SPECS[kind].mass_kg)), roundi(mass_after), cg_after], false)
	return "WPN  %s AWAY  STA %d  TOF %d S" % [Weapons.SPECS[kind].name, station + 1, roundi(tof_left)]


func _physics_process(delta: float) -> void:
	if aircraft == null or turret == null:
		return
	_cde_t += delta
	if _cde_t >= 0.25:
		_cde_t = 0.0
		var k := selected_kind()
		cde = estimate_cde(world, k, _aim_coords(), cde_exclude) if sim.master_arm and k != "" else {}
	sim.step(delta, turret.spot, world.ground_height)
	# The aircraft's response to the last release, for the SMS page: the
	# lighter aircraft balloons up until the autopilot settles it; an
	# off-centre store leaves a rolling moment the autopilot trims out.
	if not release_log.is_empty():
		var rl: Dictionary = release_log[-1]
		if float(rl.age) < 30.0:
			rl.age = float(rl.age) + delta
			var fm2 := aircraft.fm
			var dalt := fm2.position.y - float(rl.alt0)
			if absf(dalt) > absf(float(rl.dalt_max)):
				rl.dalt_max = dalt
			var bank := rad_to_deg(atan2(-fm2.basis.x.y, fm2.basis.y.y))
			# Change from the bank held at release (an orbit already banks ~20 deg).
			rl.bank_max = maxf(float(rl.bank_max), absf(bank - float(rl.bank0)))
	if tof_left > 0.0:
		tof_left = maxf(tof_left - delta, 0.0)
	# Release zone: a fly-out of an identical round, run in slices of
	# ZONE_STEPS_PER_TICK (a whole GBU-12 fly-out in one go was ~6 ms, 4
	# times a second: the GCS's last regular frame spike). A new check starts
	# every 0.25 s or when the last one finishes, whichever is later.
	_zone_t += delta
	if not _zone_job.is_empty():
		sim.check_step(_zone_job, world.ground_height, ZONE_STEPS_PER_TICK)
		if _zone_job.done:
			zone = _zone_job.result
			_zone_job = {}
	if _zone_job.is_empty() and _zone_t > 0.25:
		_zone_t = 0.0
		var kind := selected_kind()
		if kind == "":
			zone = {"ok": false, "reason": "NO WEAPON"}
		else:
			var fm := aircraft.fm
			_zone_job = sim.check_begin(kind, fm.position, fm.velocity, turret.spot, _aim_coords())
			if _zone_job.done:
				zone = _zone_job.result
				_zone_job = {}
	_draw_rounds()
	while not sim.impacts.is_empty():
		var imp: Dictionary = sim.impacts.pop_front()
		if _round_nodes.has(imp.id):
			(_round_nodes[imp.id] as Node3D).queue_free()
			_round_nodes.erase(imp.id)
		var rec := effects.impact(imp.pos, imp.kind) if effects else {}
		var geo: GeoRef = world.geo if "geo" in world else null
		var ll := geo.to_latlon(imp.pos) if geo else Vector2.ZERO
		var miss := "MISS %d M" % roundi(imp.miss_m) if float(imp.miss_m) >= 0.0 else ""
		event.emit("BDA  %s IMPACT %s %s  %s  %d STRUCT  %d VEH  %d PERS DOWN" % [Weapons.SPECS[imp.kind].name,
			GeoRef.dms(ll.x, true), GeoRef.dms(ll.y, false), miss, int(rec.get("houses", 0)), int(rec.get("vehicles", 0)),
			int(rec.get("casualties", 0))], false)


## Weapons in flight in 3D: the store's own model, nose along the velocity;
## a rocket motor gets a flame and a smoke trail while it burns (visible to
## the sensor; the flame is hot in IR).
func _draw_rounds() -> void:
	var live := {}
	for r: Weapons.Round in sim.rounds:
		live[r.id] = true
		if not _round_nodes.has(r.id):
			var n: Node3D = visual.round_model(String(_round_store.get(r.id, ""))) if visual else null
			if n == null:
				var mi := MeshInstance3D.new()
				mi.mesh = _round_mesh
				mi.material_override = _round_mat
				n = mi
			add_child(n)
			_round_nodes[r.id] = n
			if float((r.spec.boost as Array)[0]) > 0.0:
				_add_motor(n, r.id)
		var node: Node3D = _round_nodes[r.id]
		var v := r.vel.normalized() if r.vel.length() > 1.0 else Vector3.DOWN
		var up := Vector3.UP if absf(v.y) < 0.99 else Vector3.FORWARD
		# Models are nose -Z: looking_at points -Z along v. The plain cylinder
		# fallback (axis +Y) gets the extra turn.
		var b := Basis.looking_at(v, up)
		if node is MeshInstance3D and (node as MeshInstance3D).mesh == _round_mesh:
			b = b * Basis(Vector3.RIGHT, -PI * 0.5)
		node.global_transform = Transform3D(b, r.pos)
		var burning: bool = r.t < float((r.spec.boost as Array)[1])
		var flame := node.get_node_or_null("Flame") as Node3D
		if flame:
			flame.visible = burning
		if _trails.has(r.id):
			var tr: GPUParticles3D = _trails[r.id]
			tr.emitting = burning or r.t < float((r.spec.boost as Array)[1]) + 1.5
			tr.global_position = r.pos - v * 1.0
	for id in _round_nodes.keys():
		if not live.has(id):
			(_round_nodes[id] as Node).queue_free()
			_round_nodes.erase(id)
			if _trails.has(id):
				var tr: GPUParticles3D = _trails[id]
				tr.emitting = false
				get_tree().create_timer(tr.lifetime + 0.5).timeout.connect(tr.queue_free)
				_trails.erase(id)


func _add_motor(n: Node3D, id: int) -> void:
	var flame := MeshInstance3D.new()
	flame.name = "Flame"
	var cone := CylinderMesh.new()
	cone.top_radius = 0.09
	cone.bottom_radius = 0.0
	cone.height = 1.6
	flame.mesh = cone
	flame.transform = Transform3D(Basis(Vector3.RIGHT, -PI * 0.5), Vector3(0, 0, 1.6))   # behind the nozzle (+Z = aft)
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.albedo_color = Color(1.0, 0.8, 0.5)
	flame.material_override = sm
	flame.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.add_child(flame)
	# Smoke trail: world-space particles left behind the motor (rocket
	# exhaust; grey-white, spreading and fading over ~6 s).
	var gp := GPUParticles3D.new()
	gp.amount = 220
	gp.lifetime = 6.0
	gp.local_coords = false
	gp.fixed_fps = 30
	gp.visibility_aabb = AABB(Vector3(-2000, -2000, -2000), Vector3(4000, 4000, 4000))
	var pm := ParticleProcessMaterial.new()
	pm.gravity = Vector3(0, 0.3, 0)
	pm.initial_velocity_min = 0.0
	pm.initial_velocity_max = 1.0
	pm.spread = 180.0
	pm.damping_min = 0.5
	pm.damping_max = 1.0
	pm.scale_min = 0.8
	pm.scale_max = 1.4
	var sc := Curve.new()
	sc.add_point(Vector2(0, 0.5))
	sc.add_point(Vector2(1, 4.0))
	var sct := CurveTexture.new()
	sct.curve = sc
	pm.scale_curve = sct
	var grad := Gradient.new()
	grad.set_color(0, Color(1, 1, 1, 0.55))
	grad.set_color(grad.get_point_count() - 1, Color(1, 1, 1, 0.0))
	var gt := GradientTexture1D.new()
	gt.gradient = grad
	pm.color_ramp = gt
	gp.process_material = pm
	var q := QuadMesh.new()
	q.size = Vector2(1, 1)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.albedo_color = Color(0.78, 0.77, 0.74)
	q.material = mat
	gp.draw_pass_1 = q
	gp.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(gp)
	_trails[id] = gp


## Predicted impact of each round in flight: [{round, impact}] (map, video).
func predictions() -> Array:
	var out: Array = []
	for r: Weapons.Round in sim.rounds:
		out.append({"round": r, "impact": sim.predict_impact(r, world.ground_height)})
	return out


## Laser weapons in flight that need the designator right now.
func needs_laser() -> bool:
	for r: Weapons.Round in sim.rounds:
		if int(r.spec.guide) == Weapons.Guide.LASER:
			return true
	return false
