extends Node
## App (autoload): settings, their application, and the flow between
## screens (main menu -> free flight / mission setup -> loading -> flight ->
## back). One place, so the menu, the pause menu and the flight scene read
## and write the same settings.
##
## Settings live in user://settings.cfg (ConfigFile), grouped:
##   display     window mode, resolution, vsync, frame cap, interface scale
##   audio       master volume, mute, explosion sound delayed by distance, radio voice on/off and volume
##   controls    key bindings (action -> physical keycodes), slew sensitivity/invert
##   sim         highest time compression, sensor noise level
##   free_flight the last free-flight setup (remembered between runs)
##   missions    best result per mission id: {outcome, score, utc of the run}
## Defaults reproduce the behaviour before the menu existed (vsync on, no
## frame cap), so measurements and capture tours are unchanged.

const SETTINGS_PATH := "user://settings.cfg"
const FLIGHT_SCENE := "res://scenes/test_flight.tscn"
const MENU_SCENE := "res://scenes/main_menu.tscn"

const DEFAULTS := {
	"display": {"window_mode": "windowed", "resolution": "1600x900", "vsync": "on", "max_fps": 0, "ui_scale": 1.0},
	"audio": {"master_db": 0.0, "muted": false, "sound_delay": false, "radio_voice": true, "radio_db": 0.0},
	"controls": {"bindings": {}, "slew_sensitivity": 1.0, "slew_invert": false},
	"sim": {"max_time_scale": 16.0, "sensor_noise": 1.0, "datalink": "SATCOM"},
	"free_flight": {"loadout": "hf4", "start": "town", "alt_ft": 15000, "utc_h": 7, "utc_m": 40, "day": 105,
		"wind_dir": 262, "wind_kt": 14, "turb": "none"},
	"missions": {"results": {}},
}
const RESOLUTIONS := ["1280x720", "1600x900", "1920x1080", "2560x1440", "3840x2160"]
const FPS_CAPS := [0, 60, 120, 144, 180, 240]

var settings := {}
## What the next flight starts with: {"kind": "free", ...free_flight values}
## or {"kind": "mission", "mission": <the mission file's Dictionary>}.
## Empty = the old default start.
var launch := {}


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	load_settings()
	InputSetup.register()
	apply_all()
	# `-- --mission=<id>`: straight into a mission (tours, testing).
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--mission="):
			var id := arg.trim_prefix("--mission=")
			for m: Dictionary in mission_files():
				if String(m.id) == id or String(m.id).begins_with(id):
					launch = {"kind": "mission", "mission": m, "title": String(m.title)}


# ---------------------------------------------------------------- settings ---

func load_settings() -> void:
	settings = DEFAULTS.duplicate(true)
	var cf := ConfigFile.new()
	if cf.load(SETTINGS_PATH) != OK:
		return
	for section: String in DEFAULTS:
		for key: String in DEFAULTS[section]:
			if cf.has_section_key(section, key):
				settings[section][key] = cf.get_value(section, key)


func save_settings() -> void:
	var cf := ConfigFile.new()
	for section: String in settings:
		for key: String in settings[section]:
			cf.set_value(section, key, settings[section][key])
	cf.save(SETTINGS_PATH)


func get_value(section: String, key: String) -> Variant:
	return settings.get(section, {}).get(key, DEFAULTS.get(section, {}).get(key))


func set_value(section: String, key: String, value: Variant) -> void:
	if not settings.has(section):
		settings[section] = {}
	settings[section][key] = value


func apply_all() -> void:
	apply_display()
	apply_audio()
	apply_bindings()


## Window settings are skipped headless (tests) and when the command line
## asks for a resolution (capture tours set their own).
func apply_display() -> void:
	var d: Dictionary = settings.display
	Engine.max_fps = int(d.max_fps)
	if DisplayServer.get_name() == "headless":
		return
	var vs := {"off": DisplayServer.VSYNC_DISABLED, "on": DisplayServer.VSYNC_ENABLED, "adaptive": DisplayServer.VSYNC_ADAPTIVE,
		"mailbox": DisplayServer.VSYNC_MAILBOX}
	DisplayServer.window_set_vsync_mode(vs.get(String(d.vsync), DisplayServer.VSYNC_ENABLED))
	get_tree().root.content_scale_factor = float(d.ui_scale)
	if "--resolution" in OS.get_cmdline_args() or _cli_skips_menu():
		return
	match String(d.window_mode):
		"fullscreen":
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_EXCLUSIVE_FULLSCREEN)
		"borderless":
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_FULLSCREEN)
		_:
			DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
			var parts := String(d.resolution).split("x")
			if parts.size() == 2:
				var size := Vector2i(int(parts[0]), int(parts[1]))
				var screen := DisplayServer.screen_get_size()
				size = Vector2i(mini(size.x, screen.x), mini(size.y, screen.y))
				DisplayServer.window_set_size(size)
				DisplayServer.window_set_position((screen - size) / 2)


func apply_audio() -> void:
	var a: Dictionary = settings.audio
	AudioServer.set_bus_volume_db(0, float(a.master_db))
	AudioServer.set_bus_mute(0, bool(a.muted))
	var rb := radio_bus()
	AudioServer.set_bus_volume_db(rb, float(a.get("radio_db", 0.0)))
	AudioServer.set_bus_mute(rb, not bool(a.get("radio_voice", true)))


## The "Radio" bus: mission radio voices (mission/radio_voice.gd) go through
## it, so the clean ElevenLabs lines sound like a radio net. The chain matches
## the user's reference clip (measured: speech in ~330 Hz - 2.9 kHz, peak
## near 700 Hz, crest factor ~10 dB): band-pass, mid boost, heavy
## compression, light overdrive, a second low-pass for the overdrive's
## overtones, limiter. Values are tuned by ear and measurement (estimates).
func radio_bus() -> int:
	var i := AudioServer.get_bus_index("Radio")
	if i >= 0:
		return i
	AudioServer.add_bus()
	i = AudioServer.bus_count - 1
	AudioServer.set_bus_name(i, "Radio")
	AudioServer.set_bus_send(i, "Master")
	var hp := AudioEffectHighPassFilter.new()
	hp.cutoff_hz = 380.0
	hp.db = AudioEffectFilter.FILTER_24DB
	var lp := AudioEffectLowPassFilter.new()
	lp.cutoff_hz = 2900.0
	lp.db = AudioEffectFilter.FILTER_24DB
	var eq := AudioEffectEQ10.new()
	eq.set_band_gain_db(4, 3.0)        # 500 Hz
	eq.set_band_gain_db(5, 5.0)        # 1 kHz
	var comp := AudioEffectCompressor.new()
	comp.threshold = -32.0
	comp.ratio = 20.0
	comp.attack_us = 100.0
	comp.release_ms = 40.0
	comp.gain = 18.0
	var dist := AudioEffectDistortion.new()
	dist.mode = AudioEffectDistortion.MODE_OVERDRIVE
	dist.drive = 0.5
	dist.post_gain = -3.0
	var lp2 := AudioEffectLowPassFilter.new()
	lp2.cutoff_hz = 3000.0
	lp2.db = AudioEffectFilter.FILTER_12DB
	var lim := AudioEffectHardLimiter.new()
	lim.ceiling_db = -1.0
	lim.pre_gain_db = 24.0            # the median arrives at ~-36 dB (measured per stage, tools/sfx/radio_stage_check.gd): +24 dB puts it near -12 and the limiter flattens the peaks (the transmitter limiter)
	var hp2 := AudioEffectHighPassFilter.new()
	hp2.cutoff_hz = 380.0             # the overdrive's low intermodulation
	hp2.db = AudioEffectFilter.FILTER_12DB
	for fx: AudioEffect in [hp, lp, eq, comp, dist, lp2, hp2, lim]:
		AudioServer.add_bus_effect(i, fx)
	return i


## Key bindings: the defaults (InputSetup.BINDINGS) with the user's
## overrides on top. An override replaces an action's keys entirely.
func apply_bindings() -> void:
	var over: Dictionary = settings.controls.bindings
	for action: String in InputSetup.BINDINGS:
		if not InputMap.has_action(action):
			continue
		InputMap.action_erase_events(action)
		var keys: Array = over.get(action, InputSetup.BINDINGS[action])
		for key: int in keys:
			var ev := InputEventKey.new()
			ev.physical_keycode = key
			InputMap.action_add_event(action, ev)


func set_binding(action: String, keys: Array) -> void:
	var b: Dictionary = settings.controls.bindings
	if keys == InputSetup.BINDINGS.get(action, []):
		b.erase(action)
	else:
		b[action] = keys
	apply_bindings()


func reset_bindings() -> void:
	settings.controls.bindings = {}
	apply_bindings()


## Keys bound to an action, as text ("W", "PgUp / =").
static func keys_text(action: String) -> String:
	var names: Array = []
	for ev in InputMap.action_get_events(action) if InputMap.has_action(action) else []:
		if ev is InputEventKey:
			var k := (ev as InputEventKey).physical_keycode
			names.append(OS.get_keycode_string(k) if k != 0 else "?")
	return " / ".join(names) if not names.is_empty() else "-"


# ---------------------------------------------------------------- missions ---

const MISSION_DIR := "res://mission"


## Every mission file, parsed, in their "order"; each gets "_path" and
## "_error" (MissionDirector.validate, "" when fine).
func mission_files() -> Array:
	var out: Array = []
	for f in DirAccess.get_files_at(MISSION_DIR):
		if not f.ends_with(".json"):
			continue
		var m = JSON.parse_string(FileAccess.get_file_as_string(MISSION_DIR + "/" + f))
		if not (m is Dictionary):
			continue
		m["_path"] = MISSION_DIR + "/" + f
		m["_error"] = MissionDirector.validate(m)
		out.append(m)
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("order", 99)) < int(b.get("order", 99)))
	return out


## Keep the best result per mission (a success beats a failure, then score).
func record_result(r: Dictionary) -> void:
	if _cli_skips_menu():
		return                       # capture tours and command-line starts don't count
	var res: Dictionary = get_value("missions", "results")
	var id := String(r.get("mission", ""))
	var old: Dictionary = res.get(id, {})
	var better: bool = old.is_empty() or (r.outcome == "success" and old.get("outcome", "") != "success") 		or (r.outcome == old.get("outcome", "") and int(r.score) > int(old.get("score", 0)))
	if better:
		res[id] = {"outcome": String(r.outcome), "score": int(r.score)}
		set_value("missions", "results", res)
		save_settings()


func start_mission(m: Dictionary) -> void:
	start_flight({"kind": "mission", "mission": m, "title": String(m.get("title", "MISSION"))})


# ---------------------------------------------------------------- flow -------

## True when the command line runs a tour, a test world or a loadout: the
## old direct start, no menu (capture tours, scripted checks).
func _cli_skips_menu() -> bool:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--capture") or a.begins_with("--tour") or a.begins_with("--world") or a.begins_with("--loadout") or a.begins_with("--mission") or a == "--direct":
			return true
	return false


func skips_menu() -> bool:
	return _cli_skips_menu()


func start_flight(cfg: Dictionary) -> void:
	launch = cfg
	_load_with_screen(FLIGHT_SCENE, String(cfg.get("title", "FREE FLIGHT")))


func to_menu() -> void:
	get_tree().paused = false
	Engine.time_scale = 1.0
	launch = {}
	get_tree().change_scene_to_file(MENU_SCENE)


func restart_flight() -> void:
	get_tree().paused = false
	Engine.time_scale = 1.0
	_load_with_screen(FLIGHT_SCENE, String(launch.get("title", "FREE FLIGHT")))


## The flight scene loads the terrain synchronously (8-10 s from the region
## cache): show a loading screen first and swap once it has been drawn.
func _load_with_screen(path: String, title: String) -> void:
	var ls := LoadingScreen.new()
	ls.title = title
	ls.target = path
	get_tree().change_scene_to_node(ls)
