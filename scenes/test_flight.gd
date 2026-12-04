extends Node3D
## M0/M1 test scene: builds the world, aircraft, cameras and debug UI in code,
## and handles keyboard input and console commands.

const FT := 0.3048
const KT := 0.514444
const TIME_SCALES := [1.0, 2.0, 4.0, 8.0, 16.0]
const HELP := """REAPER SIM  -  M1 flight test                       F1 hide help

MODES        1 manual   2 hold   3 orbit here   4 demo route
AUTOPILOT    Up/Down altitude +-500 ft   Left/Right course +-10 deg
             PgUp/PgDn or +/- airspeed +-5 kt
MANUAL       W/S pitch   A/D roll   Q/E rudder   Shift/Ctrl throttle
CAMERA       C cycle chase/sensor/tower   right-drag look   wheel zoom
SIM          T time x1..x16   P pause   R reset   F3 graphs   ` console

Console examples:  orbit 3000 L   alt 18000   spd 110   wind 300 25 2
                   wind layered 250 8 30   isa 15   tp 8000 100   help"""

## TerrainWorld (default) or TestWorld (flat M1 world, `-- --world=flat`).
## Both provide `sun` and `ground_height(x, z)`.
var world: Node3D
var aircraft: Aircraft
var visual: AircraftVisual
var cam: CameraRig
var graphs: TelemetryGraphs
var console: DebugConsole
var status: Label
var help_label: Label
var banner: Label
var crosshair: Control
## Ground control station (the in-mission screen). F2 toggles it against the
## M1 development view (chase/sensor-preview/tower cameras, graphs, help).
var gcs: GcsScreen
var gcs_mode := true
var _dev_layer: CanvasLayer
var _time_idx := 0
var _status_accum := 0.0
var pause_menu: PauseMenu


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	InputSetup.register()

	if "--world=flat" in OS.get_cmdline_user_args():
		world = TestWorld.new()
	else:
		world = TerrainWorld.new()
	add_child(world)

	aircraft = Aircraft.new()
	aircraft.process_mode = Node.PROCESS_MODE_PAUSABLE
	aircraft.ground_height_func = world.ground_height
	aircraft.crashed.connect(_on_crashed)
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--loadout="):
			aircraft.loadout = arg.trim_prefix("--loadout=")
	if String(App.launch.get("kind", "")) == "free":
		aircraft.loadout = String(App.launch.loadout)
	elif String(App.launch.get("kind", "")) == "mission":
		aircraft.loadout = String((App.launch.mission.aircraft as Dictionary).get("loadout", "clean"))
	add_child(aircraft)

	visual = AircraftVisual.new()
	visual.aircraft = aircraft
	aircraft.add_child(visual)

	cam = CameraRig.new()
	cam.aircraft = aircraft
	cam.sun = world.sun
	if world is TerrainWorld:
		(world as TerrainWorld).set_camera(cam)
		(world as TerrainWorld).set_lod_focus(cam.lod_focus)
	# Tower camera stands 12 m above whatever ground is under it.
	cam.tower_position.y = world.ground_height(cam.tower_position.x, cam.tower_position.z) + 12.0
	add_child(cam)

	_build_ui()
	_build_gcs()
	pause_menu = PauseMenu.new()
	pause_menu.scene = self
	add_child(pause_menu)
	apply_settings()
	if not App.launch.is_empty():
		_apply_launch.call_deferred(App.launch)

	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--capture="):
			var tour := CaptureTour.new()
			tour.scene = self
			tour.out_dir = arg.trim_prefix("--capture=")
			DirAccess.make_dir_recursive_absolute(tour.out_dir)
			add_child(tour)


## Free flight setup (ui/menu/free_flight_screen.gd) -> the sim, through the
## same console commands a tester would type.
func _apply_launch(cfg: Dictionary) -> void:
	if String(cfg.get("kind", "")) == "mission":
		_start_mission(cfg.mission)
		return
	if String(cfg.get("kind", "")) != "free":
		return
	execute("date %d" % int(cfg.day))
	execute("clock %02d:%02d" % [int(cfg.utc_h), int(cfg.utc_m)])
	execute("wind %d %d %d" % [int(cfg.wind_dir), int(cfg.wind_kt), ["none", "light", "moderate", "severe"].find(String(cfg.turb))])
	var start := String(cfg.start)
	if start == "centre":
		execute("tp %d" % int(cfg.alt_ft))
		return
	_start_orbit(start, float(cfg.alt_ft), 2800.0)


## Established on an orbit of radius r east of a settlement ("town" or a
## village name), heading north, the sensor on the site.
func _start_orbit(start: String, alt_ft: float, r: float, at := Vector2.INF) -> void:
	var alt := alt_ft * FT
	var site := Vector2.ZERO          # (east, north)
	if at.is_finite():
		site = at
	elif start == "town" and FileAccess.file_exists("res://data/world/town_site.json"):
		var t: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/town_site.json"))
		site = Vector2(float(t.centre_east_north[0]), float(t.centre_east_north[1]))
	elif FileAccess.file_exists("res://data/world/villages.json"):
		var vj: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/villages.json"))
		for v: Dictionary in vj.villages:
			if String(v.name) == start:
				site = Vector2(float(v.centre_east_north[0]), float(v.centre_east_north[1]))
	# On an orbit east of the site, heading north (orbiting right), the
	# sensor staring at the site: the usual way a sortie arrives on station.
	aircraft.fm.trim_level(Vector3(site.x + r, alt, -site.y), aircraft.spawn_ias, PI)
	aircraft.reset_physics_interpolation()
	execute("orbitat %.0f %.0f %.0f" % [site.x, site.y, r])
	aircraft.ap.target_alt = alt
	if gcs:
		var gx := site.x
		var gz := -site.y
		gcs.cue_sensor(Vector3(gx, world.ground_height(gx, gz), gz))


var mission: MissionDirector


## A mission (mission/*.json via the missions screen): clock, weather and
## the start orbit through the console commands, then the director places
## its actors and runs it.
func _start_mission(m: Dictionary) -> void:
	var st: Dictionary = m.setting
	execute("date %d" % int(st.get("day", 105)))
	execute("clock %s" % String(st.get("utc", "07:40")))
	var w: Array = st.get("wind", [262, 10, 0])
	execute("wind %d %d %d" % [int(w[0]), int(w[1]), int(w[2])])
	var ac: Dictionary = m.aircraft
	var at := Vector2.INF
	if ac.has("orbit_at"):                 # [east, north]: an orbit over open country (a route)
		at = Vector2(float(ac.orbit_at[0]), float(ac.orbit_at[1]))
	_start_orbit(String(ac.get("orbit", "town")), float(ac.get("alt_ft", 15000)), float(ac.get("radius_m", 2800)), at)
	mission = MissionDirector.new()
	mission.name = "Mission"
	mission.process_mode = Node.PROCESS_MODE_PAUSABLE
	mission.max_skip_scale = float(App.get_value("sim", "max_time_scale"))
	add_child(mission)
	var err := mission.setup(world, m, gcs.turret if gcs else null, aircraft, gcs.weapons if gcs else null, gcs.tracker if gcs else null)
	if err != "":
		if gcs:
			gcs.log_event("MISSION ERROR  " + err, GcsStyle.WARNING)
		push_error("mission: " + err)
		return
	if gcs:
		if ac.has("cue") and mission.places.has(String(ac.cue)):
			gcs.cue_sensor(mission.places[String(ac.cue)].pos)
		gcs.attach_mission(mission)
	mission.ended.connect(_on_mission_ended)


func _on_mission_ended(r: Dictionary) -> void:
	App.record_result(r)
	# A moment to read the last radio call, then the debrief (sim paused).
	await get_tree().create_timer(2.5, true, false, true).timeout
	var db := DebriefScreen.new()
	db.result = r
	add_child(db)
	get_tree().paused = true


## Settings that live in the flight scene (re-applied when the pause menu's
## settings close).
func apply_settings() -> void:
	if "effects" in world and world.effects:
		world.effects.sound_delay_by_distance = bool(App.get_value("audio", "sound_delay"))
	var cap := float(App.get_value("sim", "max_time_scale"))
	if Engine.time_scale > cap:
		Engine.time_scale = cap
		_time_idx = TIME_SCALES.find(cap) if TIME_SCALES.has(cap) else 0


func _build_gcs() -> void:
	var gl := CanvasLayer.new()
	gl.layer = 0
	add_child(gl)
	gcs = GcsScreen.new()
	gcs.setup(self)
	gl.add_child(gcs)
	set_gcs_mode(true)


## GCS on: the sensor turret's camera drives Terrain3D's LOD, the main 3D view
## stops rendering (nothing behind the dashboard), dev overlays hide.
## GCS off: the M1 development view, unchanged.
func set_gcs_mode(on: bool) -> void:
	gcs_mode = on
	gcs.visible = on
	gcs.video.viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if on else SubViewport.UPDATE_DISABLED
	gcs.turret.set_process(on)
	cam.set_process(not on)
	cam.current = not on
	# The root viewport keeps a camera even when none is current; without this
	# it renders a full-screen 3D frame nobody sees behind the dashboard.
	get_viewport().disable_3d = on
	for c: Control in [status, help_label, graphs]:
		c.visible = not on
	if world is TerrainWorld:
		var tw := world as TerrainWorld
		tw.set_camera(gcs.video.camera if on else cam)
		tw.set_lod_focus(gcs.turret.lod_focus if on else cam.lod_focus)


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	layer.layer = 1   # above the GCS: console and banners stay usable in both views
	_dev_layer = layer
	add_child(layer)

	status = _mono_label(14)
	status.position = Vector2(16, 12)
	layer.add_child(status)

	help_label = _mono_label(13)
	help_label.text = HELP
	help_label.set_anchors_preset(Control.PRESET_BOTTOM_LEFT)
	help_label.position = Vector2(16, -250)
	help_label.grow_vertical = Control.GROW_DIRECTION_BEGIN
	layer.add_child(help_label)

	graphs = TelemetryGraphs.new()
	graphs.source = aircraft.telemetry
	graphs.set_anchors_preset(Control.PRESET_RIGHT_WIDE)
	graphs.offset_left = -380
	graphs.offset_right = -12
	graphs.offset_top = 12
	graphs.offset_bottom = -12
	layer.add_child(graphs)

	banner = _mono_label(28)
	banner.set_anchors_preset(Control.PRESET_CENTER_TOP)
	banner.position.y = 120
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_theme_color_override("font_color", Color(1.0, 0.45, 0.35))
	layer.add_child(banner)

	crosshair = Control.new()
	crosshair.set_anchors_preset(Control.PRESET_FULL_RECT)
	crosshair.mouse_filter = Control.MOUSE_FILTER_IGNORE
	crosshair.draw.connect(_draw_crosshair)
	layer.add_child(crosshair)

	console = DebugConsole.new()
	console.set_anchors_preset(Control.PRESET_BOTTOM_WIDE)
	console.offset_left = 12
	console.offset_right = -400
	console.offset_top = -230
	console.offset_bottom = -12
	console.command_entered.connect(_on_command)
	layer.add_child(console)


func _mono_label(size: int) -> Label:
	var l := Label.new()
	l.add_theme_font_override("font", UiFonts.mono())
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", Color(0.80, 1.0, 0.88))
	l.add_theme_color_override("font_shadow_color", Color(0, 0, 0, 0.85))
	l.add_theme_constant_override("shadow_offset_x", 1)
	l.add_theme_constant_override("shadow_offset_y", 1)
	return l


# ---------------------------------------------------------------- input ----

func _physics_process(delta: float) -> void:
	if console.is_open():
		aircraft.pilot_pitch = 0.0
		aircraft.pilot_roll = 0.0
		aircraft.pilot_yaw = 0.0
		return
	# Keyboard "stick": springs back to centre when released.
	var pitch := Input.get_axis("pitch_down", "pitch_up")
	var roll := Input.get_axis("roll_left", "roll_right")
	var yaw := Input.get_axis("yaw_left", "yaw_right")
	aircraft.pilot_pitch = move_toward(aircraft.pilot_pitch, pitch * 0.6, delta * 2.0)
	aircraft.pilot_roll = move_toward(aircraft.pilot_roll, roll * 0.7, delta * 3.0)
	aircraft.pilot_yaw = move_toward(aircraft.pilot_yaw, yaw * 0.8, delta * 3.0)
	var thr := Input.get_axis("throttle_down", "throttle_up")
	aircraft.pilot_throttle = clampf(aircraft.pilot_throttle + thr * delta * 0.4, 0.0, 1.0)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("menu") and not console.is_open():
		if pause_menu.is_open():
			pause_menu.close()
		else:
			pause_menu.open()
		get_viewport().set_input_as_handled()
		return
	if pause_menu and pause_menu.is_open():
		return
	if event.is_action_pressed("screenshot"):
		_screenshot()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("key_reference") and gcs_mode:
		pause_menu.toggle_keys()
		get_viewport().set_input_as_handled()
		return
	if event.is_action_pressed("console"):
		console.toggle()
		get_viewport().set_input_as_handled()
		return
	if console.is_open() or not (event is InputEventKey) or event.is_echo():
		return
	var ap := aircraft.ap
	if event.is_action_pressed("mode_manual"):
		aircraft.set_mode(Autopilot.Mode.MANUAL)
	elif event.is_action_pressed("mode_hold"):
		aircraft.set_mode(Autopilot.Mode.HOLD)
	elif event.is_action_pressed("mode_orbit"):
		ap.orbit_here(aircraft.fm, 2500.0, 1)
	elif event.is_action_pressed("mode_route"):
		_load_demo_route()
	elif event.is_action_pressed("ap_alt_up"):
		_ensure_targets_mode()
		ap.target_alt = snappedf(ap.target_alt / FT + 500.0, 500.0) * FT
	elif event.is_action_pressed("ap_alt_down"):
		_ensure_targets_mode()
		ap.target_alt = maxf(snappedf(ap.target_alt / FT - 500.0, 500.0), 1000.0) * FT
	elif event.is_action_pressed("ap_crs_left"):
		_ensure_hold()
		ap.target_course = fposmod(ap.target_course - deg_to_rad(10.0), TAU)
	elif event.is_action_pressed("ap_crs_right"):
		_ensure_hold()
		ap.target_course = fposmod(ap.target_course + deg_to_rad(10.0), TAU)
	elif event.is_action_pressed("ap_spd_up"):
		ap.target_ias = minf(ap.target_ias + 5.0 * KT, 120.0)
	elif event.is_action_pressed("ap_spd_down"):
		ap.target_ias = maxf(ap.target_ias - 5.0 * KT, 50.0)
	elif event.is_action_pressed("toggle_gcs"):
		set_gcs_mode(not gcs_mode)
	elif gcs_mode and event.is_action_pressed("sensor_zoom_in"):
		gcs.uplink(func() -> void: gcs.turret.set_fov_step(gcs.turret.fov_index + 1))
	elif gcs_mode and event.is_action_pressed("sensor_zoom_out"):
		gcs.uplink(func() -> void: gcs.turret.set_fov_step(gcs.turret.fov_index - 1))
	elif gcs_mode and event.is_action_pressed("sensor_laser"):
		gcs.fire_laser()
	elif gcs_mode and event.is_action_pressed("sensor_channel"):
		gcs.set_channel((int(gcs.turret.channel) + 1) % SensorTurret.CHANNEL_NAMES.size())
	elif gcs_mode and event.is_action_pressed("sensor_polarity"):
		gcs.turret.ir_white_hot = not gcs.turret.ir_white_hot
	elif gcs_mode and event.is_action_pressed("wpn_arm"):
		gcs.log_event(gcs.weapons.set_arm(not gcs.weapons.sim.master_arm), GcsStyle.CAUTION)
	elif gcs_mode and event.is_action_pressed("wpn_next"):
		gcs.log_event(gcs.weapons.select_next())
	elif gcs_mode and event.is_action_pressed("wpn_release"):
		# Consent goes up the link: the release check runs when it arrives.
		gcs.uplink(func() -> void: gcs.log_event(gcs.weapons.release(), GcsStyle.CAUTION))
	elif gcs_mode and event.is_action_pressed("sensor_track"):
		gcs.toggle_track()
	elif gcs_mode and event.is_action_pressed("sensor_lase"):
		gcs.uplink(func() -> void: gcs.log_event(gcs.turret.set_designate(not gcs.turret.designating), GcsStyle.GREEN))
	elif gcs_mode and event.is_action_pressed("sensor_mode"):
		gcs.uplink(func() -> void: gcs.turret.set_mode(SensorTurret.Mode.RATE if gcs.turret.mode == SensorTurret.Mode.GEO else SensorTurret.Mode.GEO))
	elif event.is_action_pressed("cycle_camera"):
		if gcs_mode:
			set_gcs_mode(false)
		cam.cycle_view()
	elif event.is_action_pressed("toggle_help"):
		help_label.visible = not help_label.visible
	elif event.is_action_pressed("toggle_graphs"):
		graphs.visible = not graphs.visible
	elif event.is_action_pressed("time_scale"):
		# Cycles x1 .. the highest compression allowed in the settings.
		var cap := float(App.get_value("sim", "max_time_scale"))
		_time_idx = (_time_idx + 1) % TIME_SCALES.size()
		if TIME_SCALES[_time_idx] > cap:
			_time_idx = 0
		Engine.time_scale = TIME_SCALES[_time_idx]
	elif event.is_action_pressed("pause"):
		get_tree().paused = not get_tree().paused
	elif event.is_action_pressed("reset"):
		_reset()


## F12: the window as it is, to user://screenshots/ (the path goes to the
## event log).
func _screenshot() -> void:
	var dir := "user://screenshots"
	DirAccess.make_dir_recursive_absolute(ProjectSettings.globalize_path(dir))
	var stamp := Time.get_datetime_string_from_system().replace(":", "").replace("-", "").replace("T", "_")
	var path := "%s/reaper_%s.png" % [dir, stamp]
	get_viewport().get_texture().get_image().save_png(path)
	if gcs:
		gcs.log_event("SCREENSHOT  " + ProjectSettings.globalize_path(path))


func _ensure_targets_mode() -> void:
	if aircraft.ap.mode == Autopilot.Mode.MANUAL:
		aircraft.set_mode(Autopilot.Mode.HOLD)


func _ensure_hold() -> void:
	if aircraft.ap.mode != Autopilot.Mode.HOLD:
		aircraft.set_mode(Autopilot.Mode.HOLD)


func _reset() -> void:
	aircraft.reset()
	graphs.clear()
	banner.text = ""
	get_tree().paused = false


func _load_demo_route() -> void:
	# An 8 x 8 km box over the main town, with a climb on the second leg.
	var alt := aircraft.fm.position.y
	aircraft.ap.waypoints = [
		Vector3(-2500.0, alt, -6500.0),
		Vector3(5500.0, alt + 300.0, -6500.0),
		Vector3(5500.0, alt + 300.0, 1500.0),
		Vector3(-2500.0, alt, 1500.0),
	]
	aircraft.ap.wp_index = 0
	aircraft.set_mode(Autopilot.Mode.WAYPOINT)


func _on_crashed(reason: String) -> void:
	banner.text = "AIRCRAFT LOST - %s\npress R to reset" % reason


# --------------------------------------------------------------- status ----

func _process(delta: float) -> void:
	crosshair.visible = not gcs_mode and cam.view == CameraRig.View.SENSOR
	if crosshair.visible:
		crosshair.queue_redraw()
	_status_accum += delta
	if _status_accum < 0.1:
		return
	_status_accum = 0.0
	status.text = _status_text()


func _status_text() -> String:
	var fm := aircraft.fm
	var ap := aircraft.ap
	var t := aircraft.telemetry()
	var flags := ""
	if fm.stall_amount > 0.3:
		flags += "  [STALL]"
	elif fm.alpha > deg_to_rad(fm.p.alpha_stall_deg - 2.0):
		flags += "  [STALL WARN]"
	if ap.alpha_protect_active:
		flags += "  [AOA LIMIT]"
	if fm.fuel_kg < 150.0:
		flags += "  [LOW FUEL]"
	if get_tree().paused:
		flags += "  [PAUSED]"
	var tgt := ap.mode != Autopilot.Mode.MANUAL
	var endurance := fm.fuel_kg / maxf(fm.fuel_flow * 3600.0, 0.1)
	var lines: PackedStringArray = []
	lines.append("%s   MODE %s   VIEW %s%s" % [fm.p.display_name, ap.mode_name(), cam.view_name(), flags])
	lines.append("ALT %6.0f ft %s  AGL %6.0f   VS %+5.0f fpm %s" % [
		t.alt_ft, ("(tgt %6.0f)" % (ap.target_alt / FT)) if tgt else "", t.agl_ft, t.vs_fpm,
		("(tgt %+5.0f)" % (ap.vs_target / FT * 60.0)) if tgt else ""])
	lines.append("IAS %5.1f kt %s  TAS %5.1f  GS %5.1f  M %.3f" % [
		t.ias_kt, ("(tgt %5.1f)" % (ap.target_ias / KT)) if tgt else "", t.tas_kt, t.gs_kt, fm.mach])
	lines.append("HDG %03.0f  CRS %03.0f %s  BANK %+5.1f %s  PITCH %+5.1f  AOA %4.1f  BETA %+4.1f  %.2f g" % [
		t.hdg_deg, t.crs_deg, ("(tgt %03.0f)" % rad_to_deg(ap.target_course)) if tgt else "",
		t.bank_deg, ("(tgt %+5.1f)" % rad_to_deg(ap.bank_target)) if tgt else "", t.pitch_deg, t.aoa_deg, t.beta_deg, t.g])
	lines.append("THR %3.0f%%  PWR %4.0f kW  FUEL %5.0f kg  FLOW %3.0f kg/h  ENDURANCE %4.1f h  MASS %4.0f kg" % [
		t.thr_pct, t.power_kw, t.fuel_kg, t.fuel_flow_kgh, endurance, t.mass_kg])
	lines.append("WIND %s   ISA %+.0f C   OAT %+.0f C" % [
		aircraft.wind.describe(aircraft.agl()), fm.atmosphere.isa_deviation_k, fm.atmosphere.temperature_k - 273.15])
	match ap.mode:
		Autopilot.Mode.ORBIT:
			lines.append("ORBIT  radius %.0f m %s   off-circle %+.0f m" % [ap.orbit_radius, "right" if ap.orbit_dir > 0 else "left", ap.orbit_error])
		Autopilot.Mode.WAYPOINT:
			lines.append("ROUTE  to wp %d/%d   cross-track %+.0f m" % [ap.wp_index + 1, ap.waypoints.size(), ap.cross_track])
	lines.append("TIME x%s   FPS %d   POS E%+.1f N%+.1f km" % [
		str(TIME_SCALES[_time_idx]), Engine.get_frames_per_second(), fm.position.x / 1000.0, -fm.position.z / 1000.0])
	return "\n".join(lines)


func _draw_crosshair() -> void:
	var c := crosshair.size * 0.5
	var col := Color(0.85, 1.0, 0.85, 0.85)
	for d: Vector2 in [Vector2.LEFT, Vector2.RIGHT, Vector2.UP, Vector2.DOWN]:
		crosshair.draw_line(c + d * 14.0, c + d * 60.0, col, 1.5)
	var fov_txt := "FOV %.1f deg  (preview; real sensor in M3)" % cam.sensor_fov
	crosshair.draw_string(UiFonts.mono(), c + Vector2(-150, 90), fov_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, col)


# -------------------------------------------------------------- console ----

func _on_command(text: String) -> void:
	console.log_line(execute(text))


## Console command interpreter. Returns a reply string.
func execute(text: String) -> String:
	var a := text.split(" ", false)
	var cmd := a[0].to_lower()
	var ap := aircraft.ap
	var fm := aircraft.fm
	const MIN_ARGS := {"alt": 1, "spd": 1, "crs": 1, "orbitat": 2, "wind": 2, "turb": 1,
		"isa": 1, "fuel": 1, "tp": 1, "time": 1, "clock": 1, "date": 1}
	if a.size() - 1 < int(MIN_ARGS.get(cmd, 0)):
		return "'%s' needs %d argument(s) - try help" % [cmd, MIN_ARGS[cmd]]
	if cmd == "wind" and a[1] == "layered" and a.size() < 5:
		return "usage: wind layered <from_deg> <surface_kt> <aloft_kt>"
	if cmd == "route" and a.size() > 1 and a[1] == "add" and a.size() < 5:
		return "usage: route add <east_m> <north_m> <alt_ft>"
	match cmd:
		"help":
			return "alt <ft> | spd <kt> | crs <deg> | orbit [m] [L|R] | orbitat <E_m> <N_m> [m]\n" \
				+ "route demo|clear|go|add <E_m> <N_m> <ft> | wind <from> <kt> [turb0-3]\n" \
				+ "wind layered <from> <sfc_kt> <aloft_kt> | turb <0-3> | isa <dC> | fuel <kg>\n" \
				+ "mode manual|hold|orbit|route | tp <ft> [kt] | time <x> | clock HH:MM | date <day> | view | reset
" 				+ "loadout [%s]  (resets the sortie)" % "|".join(Stores.PRESET_ORDER)
		"alt":
			_ensure_targets_mode()
			ap.target_alt = float(a[1]) * FT
			return "target altitude %d ft" % int(a[1])
		"spd":
			ap.target_ias = clampf(float(a[1]) * KT, 50.0, 120.0)
			return "target IAS %.0f kt" % (ap.target_ias / KT)
		"crs":
			_ensure_hold()
			ap.target_course = deg_to_rad(float(a[1]))
			return "target course %03d" % int(a[1])
		"orbit":
			var r := float(a[1]) if a.size() > 1 else 2500.0
			var d := -1 if a.size() > 2 and a[2].to_upper() == "L" else 1
			ap.orbit_here(fm, r, d)
			return "orbit radius %.0f m %s%s" % [ap.orbit_radius, "right" if d > 0 else "left",
				" (enlarged to bank-limited minimum)" if ap.orbit_radius > r else ""]
		"orbitat":
			ap.orbit_center = Vector2(float(a[1]), float(a[2]))
			ap.orbit_radius = maxf(float(a[3]) if a.size() > 3 else 2500.0, ap.min_orbit_radius(fm))
			aircraft.set_mode(Autopilot.Mode.ORBIT)
			return "orbiting E%.0f N%.0f r %.0f m" % [ap.orbit_center.x, ap.orbit_center.y, ap.orbit_radius]
		"route":
			var sub := a[1] if a.size() > 1 else "demo"
			match sub:
				"demo":
					_load_demo_route()
					return "demo route loaded (4 legs)"
				"clear":
					ap.waypoints.clear()
					aircraft.set_mode(Autopilot.Mode.HOLD)
					return "route cleared"
				"add":
					ap.waypoints.append(Vector3(float(a[2]), float(a[4]) * FT, -float(a[3])))
					return "wp %d added" % ap.waypoints.size()
				"go":
					if ap.waypoints.size() < 2:
						return "need at least 2 waypoints"
					ap.wp_index = 0
					aircraft.set_mode(Autopilot.Mode.WAYPOINT)
					return "flying route"
		"wind":
			if a.size() > 1 and a[1] == "layered":
				aircraft.wind.set_layered(float(a[2]), float(a[3]) * KT, float(a[4]) * KT)
			else:
				aircraft.wind.set_uniform(float(a[1]), float(a[2]) * KT)
				if a.size() > 3:
					aircraft.wind.turbulence = clampi(int(a[3]), 0, 3)
			return "wind " + aircraft.wind.describe(aircraft.agl())
		"turb":
			aircraft.wind.turbulence = clampi(int(a[1]), 0, 3)
			return "turbulence " + WindModel.TURB_NAMES[aircraft.wind.turbulence]
		"isa":
			fm.atmosphere.isa_deviation_k = float(a[1])
			return "ISA %+.0f C (hot = less power, longer take-off later)" % float(a[1])
		"fuel":
			fm.fuel_kg = clampf(float(a[1]), 0.0, fm.fuel_capacity())
			return "fuel %.0f kg" % fm.fuel_kg
		"mode":
			var m: String = a[1] if a.size() > 1 else ""
			match m:
				"manual": aircraft.set_mode(Autopilot.Mode.MANUAL)
				"hold": aircraft.set_mode(Autopilot.Mode.HOLD)
				"orbit": ap.orbit_here(fm, 2500.0, 1)
				"route": _load_demo_route()
				_: return "modes: manual hold orbit route"
			return "mode " + ap.mode_name()
		"tp":
			var ias := float(a[2]) * KT if a.size() > 2 else fm.ias
			fm.trim_level(Vector3(fm.position.x, float(a[1]) * FT, fm.position.z), ias, fm.heading())
			aircraft.set_mode(Autopilot.Mode.HOLD)
			aircraft.reset_physics_interpolation()
			return "teleported to %s ft, trimmed at %.0f kt" % [a[1], ias / KT]
		"time":
			Engine.time_scale = clampf(float(a[1]), 0.1, 32.0)
			return "time x%.1f" % Engine.time_scale
		"clock":
			# Mission UTC, e.g. "clock 16:30". Moves the sun with it.
			if not ("sky" in world and world.sky):
				return "no sky in this world"
			var hm := a[1].split(":")
			world.sky.set_time(float(hm[0]) + (float(hm[1]) / 60.0 if hm.size() > 1 else 0.0))
			return "clock %s  sun el %.1f az %.0f" % [a[1], world.sky.sun_elevation, world.sky.sun_azimuth]
		"date":
			if not ("sky" in world and world.sky):
				return "no sky in this world"
			world.sky.set_day(int(a[1]))
			return "day %d  sun el %.1f az %.0f" % [world.sky.day_of_year, world.sky.sun_elevation, world.sky.sun_azimuth]
		"view":
			cam.cycle_view()
			return "view " + cam.view_name()
		"reset":
			_reset()
			return "reset"
		"loadout":
			# Stores are loaded on the ground; phase 1 starts airborne, so a
			# new loadout means a new sortie (reset), never a mid-air swap.
			if a.size() < 2:
				return fm.stores.summary() + "   presets: " + " ".join(Stores.PRESET_ORDER)
			if not Stores.PRESETS.has(a[1]):
				return "unknown loadout '%s' - have: %s" % [a[1], " ".join(Stores.PRESET_ORDER)]
			aircraft.loadout = a[1]
			_reset()
			return "SMS  LOADOUT %s  (sortie reset)  gross %.0f kg, fuel %.0f kg" % [
				aircraft.fm.stores.summary(), aircraft.fm.mass(), aircraft.fm.fuel_kg]
	return "unknown command '%s' - try help" % cmd
