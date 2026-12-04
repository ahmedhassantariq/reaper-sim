class_name SensorTurret
extends Node3D
## The gimballed EO/IR ball under the nose (MTS-B class), as seen by the
## sensor operator. Drives the sensor camera that lives in the GCS's
## SubViewport, and answers "where is the crosshair on the ground".
##
## Pointing modes:
##   GEO  - stares at a ground point (the SPI, sensor point of interest). The
##          aircraft can orbit and the point stays under the crosshair: this
##          is the normal surveillance mode and M3's "point lock".
##   RATE - holds a world direction; the ground slides through the view as the
##          aircraft moves. Slewing in RATE is how an operator scans.
##
## Numbers below are estimates for a believable ball, not data for the real
## system: FOV steps, 60 deg/s slew, elevation +20..-110 deg.
## Body frame (CLAUDE.md): X right wing, Y up, -Z nose.

enum Mode { GEO, RATE }
## Imaging channels of an MTS-B class ball [DS]: daylight TV (mono or colour),
## image-intensified low-light TV, infrared, and IR fused with TV. The image
## processing lives in ui/gcs/sensor_video.gd; this is the operator's state.
enum Channel { DTV, LLTV, IR, FUSE }
const CHANNEL_NAMES := ["DTV", "LLTV", "IR", "FUSE"]
const FOV_STEPS := [
	{"name": "WIDE", "deg": 22.0},
	{"name": "MEDM", "deg": 6.0},
	{"name": "NARO", "deg": 1.6},
	{"name": "ULTN", "deg": 0.5},
]
## Ball centre in the body frame (m). Read from the aircraft model's data
## (drone.json, the MTS ball of the CAD model) so the camera sits exactly in
## the modelled ball; the camera's 5 m near plane keeps the ball and nose out
## of the picture.
var mount := Vector3(0.0, -0.72, -3.4)
const MAX_RATE := deg_to_rad(60.0)          ## gimbal slew limit
const EL_MIN := deg_to_rad(-110.0)          ## looking back under the belly
const EL_MAX := deg_to_rad(20.0)            ## above the horizon is blocked by the nose
const FOV_MIN := 0.4
const FOV_MAX := 30.0

var aircraft: Aircraft
var world: Node3D                ## TerrainWorld (or TestWorld): ground_height / raycast
var camera: Camera3D             ## lives in the GCS SubViewport
var sun: DirectionalLight3D
var lod_focus := Node3D.new()    ## Terrain3D finest LOD sits here (see TerrainWorld.set_lod_focus)

var mode := Mode.GEO
var fov_index := 1
var fov_target := 6.0
var fov_deg := 6.0
var spi := Vector3.INF           ## GEO stare point
var rate_dir := Vector3.FORWARD  ## RATE held direction (world)

# Outputs, refreshed every frame.
var eye := Vector3.ZERO
var los := Vector3.FORWARD       ## actual line of sight (world, unit)
var hit := Vector3.INF           ## crosshair ground point, INF = sky
var slant := 0.0
var az_deg := 0.0                ## gimbal azimuth, + right of the nose
var el_deg := 0.0                ## gimbal elevation, - below the wings' plane
var at_limit := false
var footprint: PackedVector3Array = []   ## ground under the 4 video corners (TL, TR, BR, BL)
var laser_range := -1.0
var laser_time := -100.0

# ---- Imaging (operator settings; applied by SensorVideo) -------------------
var channel := Channel.DTV
var ir_white_hot := true
var dtv_color := false
var gain_auto := true          ## AGC on; off = manual level / gain below
var man_level := 0.0           ## manual offset, display units (-0.5..0.5)
var man_gain := 1.0            ## manual contrast multiplier on the AGC's last stretch
var fuse_weight := 0.5         ## IR share in FUSE
var nuc_auto := true           ## periodic IR non-uniformity correction (brief freeze)

# ---- Laser designator ------------------------------------------------------
## Designation is continuous lasing on the crosshair's ground point with a
## PRF code, for laser-guided weapons (later step) and spot trackers. Limits
## are ESTIMATES for gameplay: a duty limit, then a cool-down; no spot
## beyond LASE_MAX_RANGE or when the crosshair is on the sky.
const LASE_LIMIT_S := 90.0
const LASE_COOL_S := 30.0
const LASE_MAX_RANGE := 15000.0
var laser_code := 1688         ## 4-digit PRF code (1st digit 1, others 1-8)
var designating := false
var lase_elapsed := 0.0
var lase_cool := 0.0
var spot := Vector3.INF        ## designated ground point while lasing


## Start/stop designating. Returns a log line.
func set_designate(on: bool) -> String:
	if on and lase_cool > 0.0:
		return "LD  COOLING %d S" % ceili(lase_cool)
	designating = on
	if not on:
		spot = Vector3.INF
		return "LD  OFF  (%d S USED)" % roundi(lase_elapsed)
	return "LD  ON  CODE %d" % laser_code


## Step the laser code to the next valid one (digits 2-4 in 1..8).
func next_laser_code() -> void:
	var c := laser_code
	while true:
		c = 1111 if c >= 1888 else c + 1
		var ok := true
		for d in str(c).substr(1):
			if int(d) < 1 or int(d) > 8:
				ok = false
		if ok:
			break
	laser_code = c


func _update_designator(delta: float) -> void:
	if lase_cool > 0.0:
		lase_cool = maxf(lase_cool - delta, 0.0)
		if lase_cool == 0.0:
			lase_elapsed = 0.0
	if not designating:
		lase_elapsed = maxf(lase_elapsed - delta * LASE_LIMIT_S / LASE_COOL_S, 0.0)
		return
	lase_elapsed += delta
	if lase_elapsed >= LASE_LIMIT_S:
		designating = false
		spot = Vector3.INF
		lase_cool = LASE_COOL_S
		return
	if hit.is_finite() and slant <= LASE_MAX_RANGE:
		spot = hit
		laser_range = roundf(slant)        # continuous ranging while lasing
		laser_time = Time.get_ticks_msec() / 1000.0
	else:
		spot = Vector3.INF
var _inited := false


func _ready() -> void:
	var info := AircraftVisual.load_info()
	if info.has("sensor_ball"):
		var b: Array = info.sensor_ball
		mount = Vector3(float(b[0]), float(b[1]), float(b[2]))
	lod_focus.name = "SensorLodFocus"
	lod_focus.top_level = true
	add_child(lod_focus)


func set_fov_step(i: int) -> void:
	fov_index = clampi(i, 0, FOV_STEPS.size() - 1)
	fov_target = FOV_STEPS[fov_index].deg


func fov_name() -> String:
	return FOV_STEPS[fov_index].name


## Continuous zoom (mouse wheel); the step index follows the nearest step.
func zoom(factor: float) -> void:
	fov_target = clampf(fov_target * factor, FOV_MIN, FOV_MAX)
	var best := 0
	for i in FOV_STEPS.size():
		if absf(log(FOV_STEPS[i].deg / fov_target)) < absf(log(FOV_STEPS[best].deg / fov_target)):
			best = i
	fov_index = best


func set_mode(m: Mode) -> void:
	mode = m
	if mode == Mode.RATE:
		rate_dir = los
	elif hit.is_finite():
		spi = hit


## Cue the sensor to a world point (map click, "slew to coordinates").
func point_at(p: Vector3) -> void:
	spi = p
	mode = Mode.GEO


## Slew by a screen displacement (pixels) in a view of height view_h pixels.
## Angles scale with the FOV, so a drag moves the picture under the cursor at
## any zoom level.
func slew(dx: float, dy: float, view_h: float) -> void:
	var rad_per_px := deg_to_rad(fov_deg) / maxf(view_h, 1.0)
	var dir := _desired_dir()
	var right := dir.cross(Vector3.UP).normalized()
	dir = dir.rotated(Vector3.UP, -dx * rad_per_px)
	dir = dir.rotated(right, -dy * rad_per_px).normalized()
	if mode == Mode.RATE:
		rate_dir = dir
	else:
		var p: Vector3 = world.raycast(eye, dir) if world.has_method("raycast") else Vector3.INF
		if p.is_finite():
			spi = p
		else:
			mode = Mode.RATE   # slewed above the horizon: nothing to stare at
			rate_dir = dir


## Laser rangefinder: true slant range to the crosshair, quantised to 1 m.
func fire_laser() -> float:
	laser_time = Time.get_ticks_msec() / 1000.0
	laser_range = roundf(slant) if hit.is_finite() else -1.0
	return laser_range


func lasing() -> bool:
	return Time.get_ticks_msec() / 1000.0 - laser_time < 1.0


func _desired_dir() -> Vector3:
	if mode == Mode.GEO and spi.is_finite():
		return (spi - eye).normalized()
	return rate_dir


func _process(delta: float) -> void:
	if aircraft == null or camera == null:
		return
	_update_designator(delta)
	var xf := aircraft.get_global_transform_interpolated()
	eye = xf * mount
	if not _inited:
		# Start looking ~35 deg down ahead of the aircraft, staring at that point.
		var fwd := Vector3(-xf.basis.z.x, 0.0, -xf.basis.z.z).normalized()
		rate_dir = (fwd * cos(deg_to_rad(35.0)) - Vector3.UP * sin(deg_to_rad(35.0))).normalized()
		los = rate_dir
		var p: Vector3 = world.raycast(eye, rate_dir) if world.has_method("raycast") else Vector3.INF
		# Keep a cue made before the first frame (a mission or free-flight
		# start stares at its site); it used to be overwritten here.
		if p.is_finite() and not spi.is_finite():
			spi = p
		_inited = true

	# Gimbal: rotate the line of sight toward the demanded one at most MAX_RATE.
	var want := _desired_dir()
	var ang := los.angle_to(want)
	if ang > 1e-6:
		var axis := los.cross(want)
		if axis.length() < 1e-9:
			axis = los.cross(Vector3.UP if absf(los.y) < 0.9 else Vector3.RIGHT)
		los = los.rotated(axis.normalized(), minf(ang, MAX_RATE * delta)).normalized()

	# Gimbal angles in the body frame, and the elevation stop.
	var b := xf.basis.inverse() * los
	var horiz := Vector2(b.x, b.z).length()
	var el := atan2(b.y, horiz)
	at_limit = el > EL_MAX or el < EL_MIN
	if at_limit:
		el = clampf(el, EL_MIN, EL_MAX)
		var azr := atan2(b.x, -b.z)
		b = Vector3(sin(azr) * cos(el), sin(el), -cos(azr) * cos(el))
		los = (xf.basis * b).normalized()
	az_deg = rad_to_deg(atan2(b.x, -b.z))
	el_deg = rad_to_deg(el)

	fov_deg = lerpf(fov_deg, fov_target, 1.0 - exp(-delta * 4.0))
	var up := Vector3.UP if absf(los.y) < 0.999 else Vector3.FORWARD
	camera.global_transform = Transform3D(Basis.looking_at(los, up), eye)
	camera.near = 5.0
	camera.far = 90000.0
	if fov_deg >= 1.0:
		camera.projection = Camera3D.PROJECTION_PERSPECTIVE
		camera.fov = fov_deg
	else:
		# Camera3D.fov must be >= 1 deg (CLAUDE.md lesson 14).
		camera.projection = Camera3D.PROJECTION_FRUSTUM
		camera.size = 2.0 * camera.near * tan(deg_to_rad(fov_deg) * 0.5)
		camera.frustum_offset = Vector2.ZERO

	hit = world.raycast(eye, los) if world.has_method("raycast") else Vector3.INF
	slant = eye.distance_to(hit) if hit.is_finite() else 0.0
	lod_focus.global_position = hit if hit.is_finite() else eye + los * 8000.0
	_update_footprint()
	_update_shadows()


func _update_footprint() -> void:
	footprint.clear()
	if not world.has_method("raycast"):
		return
	var vp := camera.get_viewport()
	var aspect := 4.0 / 3.0
	if vp:
		var sz := vp.get_visible_rect().size
		aspect = sz.x / maxf(sz.y, 1.0)
	var tv := tan(deg_to_rad(fov_deg) * 0.5)
	var th := tv * aspect
	var bs := camera.global_transform.basis
	for c: Vector2 in [Vector2(-1, 1), Vector2(1, 1), Vector2(1, -1), Vector2(-1, -1)]:
		var d := (-bs.z + bs.x * c.x * th + bs.y * c.y * tv).normalized()
		var p: Vector3 = world.raycast(eye, d, 30000.0)
		if not p.is_finite():
			# Above the horizon: draw the edge at 30 km along the ground direction.
			var g := Vector3(d.x, 0.0, d.z).normalized()
			p = Vector3(eye.x, 0.0, eye.z) + g * 30000.0
		footprint.append(p)


## Sensor-view shadows (CLAUDE.md lesson 3): pack the cascades around the
## slant range, where the ground the sensor sees actually is.
func _update_shadows() -> void:
	if sun == null:
		return
	var s := slant if slant > 0.0 else 8000.0
	var dist := s + 1500.0
	sun.directional_shadow_max_distance = dist
	sun.directional_shadow_split_1 = clampf((s - 2500.0) / dist, 0.05, 0.80)
	sun.directional_shadow_split_2 = clampf((s - 700.0) / dist, sun.directional_shadow_split_1 + 0.01, 0.90)
	sun.directional_shadow_split_3 = clampf((s + 400.0) / dist, sun.directional_shadow_split_2 + 0.01, 0.98)
