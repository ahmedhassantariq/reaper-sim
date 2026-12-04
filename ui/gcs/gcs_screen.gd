class_name GcsScreen
extends Control
## Ground control station: the in-mission screen. One display combining the
## MQ-9 crew's two seats (pilot left, sensor operator centre/right):
##
##   +------------------------------------------------------------------+
##   | top bar: callsign, mission, UTC, time scale, datalink, cautions  |
##   +-----------+----------------------------------+-------------------+
##   | PRIMARY   |                                  | TACTICAL MAP      |
##   | FLIGHT    |        SENSOR VIDEO (ref 3)      |                   |
##   |           |                                  |                   |
##   +-----------+                                  +-------------------+
##   | AUTOPILOT +----------------------------------+ EVENT LOG         |
##   |           | SENSOR controls                  |                   |
##   +-----------+----------------------------------+-------------------+
##
## The scene owns the simulation; this node only reads it and issues the
## same commands the keyboard and console do (scene.execute()).

const START_UTC := 7.0 * 3600.0 + 40.0 * 60.0   ## mission clock at t = 0 (07:40Z)

var scene: Node          ## test_flight controller: aircraft, world, execute()
var aircraft: Aircraft
var world: Node3D
var turret: SensorTurret
var thermal: ThermalController     ## IR heat model -> shaders (null in the flat M1 world)
var weapons: WeaponsSystem         ## arming, release, rounds, BDA (entities/weapons_system.gd)
var tracker: SensorTracker         ## video tracker + identification (entities/sensor_tracker.gd)

var flight := FlightPanel.new()
var autopilot := AutopilotPanel.new()
var stores := StoresPanel.new()     ## shares the autopilot's slot (tabs AP / SMS)
var video := SensorVideo.new()
var sensor := SensorPanel.new()
var map := TacticalMap.new()
var log_panel := EventLog.new()
var comms := CommsPanel.new()       ## shares the event log's slot (tabs LOG / COMMS)
var mission: MissionDirector        ## the running mission (null in free flight)
var radio: RadioVoice               ## speaks the mission radio (mission/radio_voice.gd)
## Command and video link to the aircraft (sim/datalink.gd): commands sent
## with uplink() reach it one link delay later; SensorVideo delays the video.
## Mode: settings SIMULATION (default SATCOM), `--link=off|los|sat` on the
## command line; capture tours run with it off unless they pass --link.
var link := DataLink.new()
var _link_was_up := true
var follow_track := false           ## the loiter follows the tracked target (AUTOPILOT: FOLLOW TRACK)
var _follow_t := 0.0

var _elapsed := 0.0
var _last_mode := -1
var _cautions: Array = []        # [[text, color], ...] currently active
var _last_caution_set := ""


func setup(p_scene: Node) -> void:
	scene = p_scene
	var app: Node = (Engine.get_main_loop() as SceneTree).root.get_node_or_null("App")
	link.mode = DataLink.mode_from_name(String(app.get_value("sim", "datalink")) if app else "SATCOM")
	var args := OS.get_cmdline_user_args()
	for a: String in args:
		if a.begins_with("--capture="):
			link.mode = DataLink.Mode.OFF
	for a: String in args:
		if a.begins_with("--link="):
			link.mode = DataLink.mode_from_name(a.substr(7))
	aircraft = scene.aircraft
	world = scene.world
	turret = SensorTurret.new()
	turret.name = "SensorTurret"
	turret.aircraft = aircraft
	turret.world = world
	turret.sun = world.sun
	scene.add_child(turret)
	if "sky" in world and world.sky:
		thermal = ThermalController.new()
		thermal.name = "ThermalController"
		thermal.sky = world.sky
		thermal.sun = world.sun
		scene.add_child(thermal)
	tracker = SensorTracker.new()
	tracker.name = "SensorTracker"
	tracker.turret = turret
	tracker.world = world
	tracker.process_mode = Node.PROCESS_MODE_PAUSABLE
	tracker.event.connect(func(t: String, warn: bool) -> void: log_event(t, GcsStyle.CAUTION if warn else GcsStyle.GREEN))
	scene.add_child(tracker)
	weapons = WeaponsSystem.new()
	weapons.visual = scene.get("visual")
	weapons.name = "WeaponsSystem"
	weapons.aircraft = aircraft
	weapons.turret = turret
	weapons.world = world
	if "effects" in world and world.effects:
		weapons.effects = world.effects
		world.effects.thermal = thermal
		world.effects.warm_turret = turret
		var ac := aircraft
		var w := world
		world.effects.listener_func = func() -> Vector3: return ac.fm.position
		# Plume drift: the sim's mean wind at the plume's height above ground.
		world.effects.wind_func = func(p: Vector3) -> Vector3: return ac.wind.mean_wind(p.y - float(w.ground_height(p.x, p.z)))
	weapons.event.connect(func(t: String, warn: bool) -> void: log_event(t, GcsStyle.CAUTION if warn else GcsStyle.GREEN))
	scene.add_child(weapons)


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_PASS
	for p: Control in [flight, autopilot, stores, video, sensor, map, log_panel, comms]:
		p.set("gcs", self)
		add_child(p)
	turret.camera = video.camera
	stores.visible = false
	log_panel.tabs = [["LOG", "log"], ["COMMS", "comms"]]
	log_panel.page = "log"
	comms.tabs = log_panel.tabs
	comms.page = "comms"
	comms.visible = false
	resized.connect(_layout)
	_layout()
	log_event("GCS-1 ONLINE  R21 MQ-9A  LINK UP")
	log_event("SENSOR  MTS EO DTV  GEO STARE")


func _layout() -> void:
	var W := size.x
	var H := size.y
	var top := 44.0
	var g := 10.0
	var lw := clampf(W * 0.215, 340.0, 470.0)
	var rw := clampf(W * 0.25, 380.0, 540.0)
	var cw := W - lw - rw - g * 4.0
	var body_h := H - top - g * 2.0
	var sensor_h := 168.0
	flight.position = Vector2(g, top + g)
	flight.size = Vector2(lw, body_h * 0.62 - g * 0.5)
	autopilot.position = Vector2(g, flight.position.y + flight.size.y + g)
	autopilot.size = Vector2(lw, body_h - flight.size.y - g)
	stores.position = autopilot.position
	stores.size = autopilot.size
	video.position = Vector2(g * 2.0 + lw, top + g)
	video.size = Vector2(cw, body_h - sensor_h - g)
	sensor.position = Vector2(video.position.x, video.position.y + video.size.y + g)
	sensor.size = Vector2(cw, sensor_h)
	map.position = Vector2(W - rw - g, top + g)
	map.size = Vector2(rw, body_h * 0.62 - g * 0.5)
	log_panel.position = Vector2(map.position.x, map.position.y + map.size.y + g)
	log_panel.size = Vector2(rw, body_h - map.size.y - g)
	comms.position = log_panel.position
	comms.size = log_panel.size


var _laid_out_size := Vector2.ZERO
var _redraw_t := 0.0
var _cam_logged := false



func _process(delta: float) -> void:
	# Under a CanvasLayer the full-rect size only settles after the first
	# frame (and on window resizes); lay out whenever it changes.
	if size != _laid_out_size:
		_laid_out_size = size
		_layout()
	if not _cam_logged and visible:
		_cam_logged = true
		var c := get_viewport().get_camera_3d()
		print("GCS: main viewport camera = ", c.get_path() if c else "none", ", sensor camera current in its viewport = ", video.camera.is_current())
	if not get_tree().paused:
		_elapsed += delta
		link.update(delta)
	if aircraft == null:
		return
	if link.up() != _link_was_up:
		_link_was_up = link.up()
		if not _link_was_up:
			log_event("LINK  VIDEO DROPOUT", GcsStyle.CAUTION)
	if int(aircraft.ap.mode) != _last_mode:
		if _last_mode >= 0:
			log_event("AP  MODE " + aircraft.ap.mode_name())
		_last_mode = int(aircraft.ap.mode)
	_update_cautions()
	_update_follow(delta)
	# Top bar and backdrop: clock seconds, cautions, fps text. 10 Hz is plenty
	# (it was every frame).
	_redraw_t += delta
	if _redraw_t >= 0.1:
		_redraw_t = 0.0
		queue_redraw()


## FOLLOW TRACK: every few seconds, re-centre the loiter on the target once
## it has moved 300 m from the centre (the autopilot's L1 guidance takes the
## new circle smoothly). Ends with the track.
func _update_follow(delta: float) -> void:
	if not follow_track:
		return
	if tracker == null or not tracker.active():
		follow_track = false
		log_event("AP  FOLLOW TRACK OFF (NO TRACK)", GcsStyle.CAUTION)
		return
	_follow_t += delta
	if _follow_t < 4.0:
		return
	_follow_t = 0.0
	var p: Vector3 = tracker.last_pos
	if not p.is_finite():
		return
	var c := Vector2(p.x, -p.z)
	if aircraft.ap.mode != Autopilot.Mode.ORBIT:
		scene.execute("orbitat %.0f %.0f %.0f" % [c.x, c.y, aircraft.ap.orbit_radius])
	elif aircraft.ap.orbit_center.distance_to(c) > 300.0:
		aircraft.ap.orbit_center = c


## Mission UTC (s): the world's clock (SkyController), which also drives the
## sun. Falls back to a local clock in the flat M1 world.
func utc() -> float:
	if world and "sky" in world and world.sky:
		return world.sky.utc
	return START_UTC + _elapsed


func geo() -> GeoRef:
	return world.geo if "geo" in world else null


## Pilot's lower display: "ap" (autopilot) or "sms" (stores management).
func show_page(id: String) -> void:
	if id == "log" or id == "comms":
		log_panel.visible = id == "log"
		comms.visible = id == "comms"
		(comms if id == "comms" else log_panel).queue_redraw()
		return
	autopilot.visible = id == "ap"
	stores.visible = id == "sms"


## A mission starts: its radio goes to COMMS (and the event log), which
## comes to the front whenever someone calls.
func attach_mission(d: MissionDirector) -> void:
	mission = d
	comms.mission = d
	comms.on_cue = cue_sensor
	radio = RadioVoice.new()
	radio.name = "RadioVoice"
	add_child(radio)
	d.radio_message.connect(radio.say)
	d.radio_message.connect(func(from: String, text: String) -> void:
		log_event("%s: %s" % [from, text], GcsStyle.GREEN if from != "R21" else GcsStyle.TEXT_DIM)
		if from != "R21":
			show_page("comms")
		comms.queue_redraw())
	d.objectives_changed.connect(comms.queue_redraw)
	show_page("comms")
	queue_redraw()


func log_event(msg: String, col: Color = GcsStyle.TEXT) -> void:
	log_panel.add(utc(), msg, col)


func execute(cmd: String) -> void:
	var out: String = scene.execute(cmd)
	log_event(out)


## A command for the aircraft (sensor, weapons): runs one link delay from
## now, at once with the link model off.
func uplink(cmd: Callable) -> void:
	link.uplink(cmd)


## The operator points the sensor somewhere else (map click, tour, mission
## cue): an active track is dropped first. Goes up the link.
func cue_sensor(p: Vector3) -> void:
	uplink(func() -> void:
		if tracker and tracker.active():
			log_event(tracker.drop())
		turret.point_at(p)
		var ll := geo().to_latlon(p) if geo() else Vector2.ZERO
		log_event("SENSOR  CUED %s %s" % [GeoRef.dms(ll.x, true), GeoRef.dms(ll.y, false)]))


## V / TRACK: tag what is under the crosshair, or drop the track. The
## tracker runs on the aircraft, so it tags what is under the crosshair when
## the command arrives (a link delay after the key).
func toggle_track() -> void:
	uplink(func() -> void:
		if tracker.active():
			log_event(tracker.drop())
		else:
			log_event(tracker.tag_at(turret.hit), GcsStyle.GREEN))


func set_channel(ch: int) -> void:
	turret.channel = ch as SensorTurret.Channel
	if ch == SensorTurret.Channel.IR or ch == SensorTurret.Channel.FUSE:
		video.start_nuc()       # the detector calibrates when the IR channel comes up
	log_event("SENSOR  CHANNEL " + SensorTurret.CHANNEL_NAMES[ch])


func fire_laser() -> void:
	uplink(func() -> void:
		var r := turret.fire_laser()
		if r > 0.0:
			log_event("LRF  RANGE %d M" % roundi(r), GcsStyle.GREEN)
		else:
			log_event("LRF  NO RETURN", GcsStyle.CAUTION))


func _update_cautions() -> void:
	var t := aircraft.telemetry()
	var c: Array = []
	if aircraft.fm.crashed:
		c.append(["AIRCRAFT LOST", GcsStyle.WARNING])
	if t.stall > 0.05:
		c.append(["STALL", GcsStyle.WARNING])
	if t.agl_ft < 1500.0 and not aircraft.fm.crashed:
		c.append(["TERRAIN", GcsStyle.WARNING])
	if t.fuel_kg < 150.0:
		c.append(["FUEL LOW", GcsStyle.CAUTION])
	if turret.at_limit:
		c.append(["GIMBAL LIMIT", GcsStyle.CAUTION])
	if aircraft.ap.alpha_protect_active:
		c.append(["AOA PROT", GcsStyle.CAUTION])
	_cautions = c
	var key := ",".join(c.map(func(x: Array) -> String: return x[0]))
	if key != _last_caution_set:
		for x: Array in c:
			if not _last_caution_set.contains(x[0]):
				log_event(("WARNING  " if x[1] == GcsStyle.WARNING else "CAUTION  ") + x[0], x[1])
		_last_caution_set = key


func _draw() -> void:
	var t0 := Time.get_ticks_usec()
	draw_rect(Rect2(Vector2.ZERO, size), GcsStyle.BG)
	_draw_backdrop()
	_draw_top_bar()
	if GcsPanel.profiling:
		GcsPanel.prof_add("screen + top bar", t0)


## Faint frame furniture from the dashboard references: hairline rules and
## tick rows along the screen edges.
func _draw_backdrop() -> void:
	var col := GcsStyle.LINE_DIM
	for x in range(20, int(size.x) - 20, 40):
		draw_line(Vector2(x, size.y - 4), Vector2(x, size.y - (8 if x % 200 == 20 else 6)), col, 1.0)
	GcsStyle.text(self, Vector2(12, size.y - 8), "GCS-1  //  MQ-9A R21  //  SECTOR DRAA  //  M5 PREVIEW  //  %d FPS  //  F2 DEV VIEW" % Engine.get_frames_per_second(), 9, GcsStyle.LINE)


func _draw_top_bar() -> void:
	var h := 44.0
	draw_rect(Rect2(0, 0, size.x, h), GcsStyle.PANEL)
	draw_line(Vector2(0, h), Vector2(size.x, h), GcsStyle.LINE, 1.0)
	draw_rect(Rect2(10, 0, 60, 3), GcsStyle.ACCENT)
	GcsStyle.text(self, Vector2(14, 29), "R21", 22, GcsStyle.GREEN, -1, GcsStyle.mono())
	GcsStyle.text(self, Vector2(70, 19), "MQ-9A  ·  GCS-1", 12, GcsStyle.TEXT)
	GcsStyle.text(self, Vector2(70, 35), "PILOT + SENSOR OPERATOR", 10, GcsStyle.TEXT_DIM)
	_sep(250)
	GcsStyle.text(self, Vector2(264, 19), "MISSION", 10, GcsStyle.TEXT_DIM)
	var mtitle := "ISR  ·  SECTOR DRAA"
	if mission:
		mtitle = "%s  ·  %s" % [String(mission.mission.get("type", "ISR")), String(mission.mission.get("title", ""))]
	GcsStyle.text(self, Vector2(264, 36), mtitle, 15, GcsStyle.TEXT)
	# Centre: mission clock.
	var cx := size.x * 0.5
	GcsStyle.text(self, Vector2(cx, 32), GcsStyle.clock(utc()), 24, GcsStyle.GREEN, 0, GcsStyle.mono())
	var ts := "PAUSED" if get_tree().paused else ("TIME x%d" % roundi(Engine.time_scale) if Engine.time_scale > 1.01 else "REAL TIME")
	GcsStyle.text(self, Vector2(cx + 110, 28), ts, 12, GcsStyle.CAUTION if get_tree().paused or Engine.time_scale > 1.01 else GcsStyle.TEXT_DIM)
	# Right: datalink and master caution.
	var rx := size.x - 470
	_sep(rx - 14)
	GcsStyle.text(self, Vector2(rx, 19), "DATALINK", 10, GcsStyle.TEXT_DIM)
	var link_ok := not aircraft.fm.crashed
	var lname := "C-BAND LOS" if link.mode == DataLink.Mode.LOS else "Ku SATCOM"
	var ltxt := "%s  ·  %s" % [lname, "UP" if link_ok else "LOST"]
	var lcol := GcsStyle.GREEN if link_ok else GcsStyle.WARNING
	var bars := 4 if link_ok else 0
	if link_ok and link.active():
		# Latency and the encoder's quality (bars) while the link model runs.
		ltxt = "%s  %d MS" % [lname, roundi(link.delay() * 1000.0)]
		var q := video.link_quality
		bars = 4 if q > 0.85 else (3 if q > 0.6 else (2 if q > 0.35 else 1))
		if not link.up():
			ltxt = lname + "  DROPOUT"
			lcol = GcsStyle.CAUTION
			bars = 0
	GcsStyle.text(self, Vector2(rx, 36), ltxt, 14, lcol)
	_signal_bars(Vector2(rx + 170, 36), bars)
	var mc := Rect2(Vector2(size.x - 250, 8), Vector2(238, 28))
	if _cautions.is_empty():
		draw_rect(mc, GcsStyle.PANEL_HI)
		draw_rect(mc, GcsStyle.LINE, false, 1.0)
		GcsStyle.text(self, Vector2(mc.get_center().x, mc.end.y - 9), "NO CAUTIONS", 13, GcsStyle.TEXT_DIM, 0)
	else:
		var worst: Color = GcsStyle.WARNING if _cautions.any(func(x: Array) -> bool: return x[1] == GcsStyle.WARNING) else GcsStyle.CAUTION
		var blink := fmod(_elapsed, 1.0) < 0.6
		draw_rect(mc, Color(worst, 0.85 if blink else 0.35))
		var label := "WARNING" if worst == GcsStyle.WARNING else "CAUTION"
		GcsStyle.text(self, Vector2(mc.get_center().x, mc.end.y - 9), "%s  %s" % [label, _cautions[0][0]], 13, GcsStyle.BG, 0)


func _sep(x: float) -> void:
	draw_line(Vector2(x, 8), Vector2(x, 36), GcsStyle.LINE, 1.0)


func _signal_bars(at: Vector2, n: int) -> void:
	for i in 4:
		var hh := 4.0 + i * 3.0
		draw_rect(Rect2(at + Vector2(i * 5, -hh), Vector2(3, hh)), GcsStyle.GREEN if i < n else GcsStyle.LINE_DIM)
