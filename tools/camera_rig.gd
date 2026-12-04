class_name CameraRig
extends Camera3D
## Development cameras.
##   CHASE  - orbits the aircraft; right-drag to look around, wheel to zoom.
##   SENSOR - preview of the M3 sensor view: from the ball under the nose,
##            narrow FOV, looking at the orbit centre (or ahead and below).
##   TOWER  - fixed on the ground near the runway, tracking the aircraft.

enum View { CHASE, SENSOR, TOWER }
const VIEW_NAMES := ["CHASE", "SENSOR (preview)", "TOWER"]

var aircraft: Aircraft
var sun: DirectionalLight3D
var view := View.CHASE

var chase_yaw := deg_to_rad(200.0)    ## relative to aircraft heading
var chase_pitch := deg_to_rad(-12.0)
var chase_distance := 48.0
var sensor_fov := 6.0                 ## degrees, wheel to zoom
var tower_position := Vector3(-2950.0, 12.0, 1500.0)

var _dragging := false
var _sensor_look := Vector3.ZERO
var _sensor_initialised := false
## World point the sensor preview stares at instead of its automatic target
## (orbit centre / ahead). INF = automatic. Used by the capture tour.
var sensor_target_override := Vector3.INF
## Where the terrain renders its finest detail (see TerrainWorld.set_lod_focus):
## the sensor's look point in SENSOR view, the camera otherwise.
var lod_focus := Node3D.new()


func _ready() -> void:
	lod_focus.name = "LodFocus"
	lod_focus.top_level = true
	add_child(lod_focus)
	far = 90000.0
	current = true


func cycle_view() -> void:
	view = ((view + 1) % View.size()) as View
	_sensor_initialised = false


func view_name() -> String:
	return VIEW_NAMES[view]


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_RIGHT:
			_dragging = mb.pressed
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_zoom(0.88)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_zoom(1.0 / 0.88)
	elif event is InputEventMouseMotion and _dragging and view == View.CHASE:
		var mm := event as InputEventMouseMotion
		chase_yaw -= mm.relative.x * 0.005
		chase_pitch = clampf(chase_pitch - mm.relative.y * 0.005, -1.45, 1.45)


func _zoom(f: float) -> void:
	match view:
		View.CHASE:
			chase_distance = clampf(chase_distance * f, 18.0, 3000.0)
		View.SENSOR:
			sensor_fov = clampf(sensor_fov * f, 0.4, 40.0)
		View.TOWER:
			fov = clampf(fov * f, 1.0, 70.0)


func _process(delta: float) -> void:
	if aircraft == null:
		return
	var xf := aircraft.get_global_transform_interpolated()
	var shadow_range := 2500.0
	match view:
		View.CHASE:
			projection = PROJECTION_PERSPECTIVE
			near = 0.5
			fov = 60.0
			var hdg := aircraft.fm.heading()
			var orbit := Basis(Vector3.UP, -hdg + chase_yaw) * Basis(Vector3.RIGHT, chase_pitch)
			global_position = xf.origin + orbit * Vector3(0, 0, chase_distance)
			look_at(xf.origin + Vector3.UP * 1.5, Vector3.UP)
		View.SENSOR:
			near = 5.0
			_set_narrow_fov(sensor_fov)
			var eye := xf.origin + xf.basis * Vector3(0, -0.72, -3.4)
			var target := _sensor_target(xf)
			if not _sensor_initialised:
				_sensor_look = target
				_sensor_initialised = true
			_sensor_look = _sensor_look.lerp(target, 1.0 - exp(-delta * 2.0))
			global_position = eye
			if (_sensor_look - eye).normalized().abs().y < 0.999:
				look_at(_sensor_look, Vector3.UP)
			# Narrow frustum: shadows can stretch to the ground at slant range.
			shadow_range = eye.distance_to(_sensor_look) + 1500.0
			lod_focus.global_position = _sensor_look
		View.TOWER:
			projection = PROJECTION_PERSPECTIVE
			near = 1.0
			global_position = tower_position
			look_at(xf.origin, Vector3.UP)
			var d := tower_position.distance_to(xf.origin)
			fov = clampf(rad_to_deg(2.0 * atan(60.0 / d)), 0.5, 60.0) if d > 200.0 else 60.0
	if view != View.SENSOR:
		lod_focus.global_position = global_position
	if sun:
		sun.directional_shadow_max_distance = shadow_range
		if view == View.SENSOR:
			# The ground the sensor sees is ~slant range away. Pack the shadow
			# cascades around that distance instead of near the camera, so
			# buildings and vehicles get sharp shadows at high zoom.
			var slant := shadow_range - 1500.0
			sun.directional_shadow_split_1 = clampf((slant - 2500.0) / shadow_range, 0.05, 0.80)
			sun.directional_shadow_split_2 = clampf((slant - 700.0) / shadow_range, sun.directional_shadow_split_1 + 0.01, 0.90)
			sun.directional_shadow_split_3 = clampf((slant + 400.0) / shadow_range, sun.directional_shadow_split_2 + 0.01, 0.98)
		else:
			sun.directional_shadow_split_1 = 0.1
			sun.directional_shadow_split_2 = 0.2
			sun.directional_shadow_split_3 = 0.5


## Camera3D.fov is limited to 1..179 deg, but a targeting sensor's narrowest
## field of view is ~0.5 deg. Below 1 deg we switch to a frustum projection
## with the same angular size: vertical extent at the near plane =
## 2 * near * tan(fov / 2), matching fov's KEEP_HEIGHT meaning.
func _set_narrow_fov(fov_deg: float) -> void:
	if fov_deg >= 1.0:
		projection = PROJECTION_PERSPECTIVE
		fov = fov_deg
	else:
		projection = PROJECTION_FRUSTUM
		size = 2.0 * near * tan(deg_to_rad(fov_deg) * 0.5)
		frustum_offset = Vector2.ZERO


func _sensor_target(xf: Transform3D) -> Vector3:
	if sensor_target_override.is_finite():
		return sensor_target_override
	var ap := aircraft.ap
	var gh := float(aircraft.ground_height_func.call(xf.origin.x, xf.origin.z))
	if ap.mode == Autopilot.Mode.ORBIT:
		return Vector3(ap.orbit_center.x, gh, -ap.orbit_center.y)
	# Otherwise look ahead and down at ~35 deg depression.
	var fwd := Vector3(-xf.basis.z.x, 0.0, -xf.basis.z.z).normalized()
	var height := xf.origin.y - gh
	return Vector3(xf.origin.x, gh, xf.origin.z) + fwd * height / tan(deg_to_rad(35.0))
