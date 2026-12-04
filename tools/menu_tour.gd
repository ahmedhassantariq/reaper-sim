extends Node
## Screenshot tour of the menus: `godot --path . -- --menushots=<abs dir>`.
## Main menu (free flight page), settings (display, controls tabs), credits,
## then launches a free flight over the town and shoots the GCS with the
## pause menu and the key reference open. Lives on the root, so it survives
## the scene changes.

var out_dir := ""
var _t := 0.0
var _step := 0
var _steps: Array = [
	[1.5, "shot", "m0_main_free_flight"],
	[1.6, "call", "_open_settings"],
	[2.4, "shot", "m1_settings_display"],
	[2.5, "call", "_settings_tab_controls"],
	[3.2, "shot", "m2_settings_controls"],
	[3.3, "call", "_open_credits"],
	[4.0, "shot", "m3_credits"],
	[4.1, "call", "_open_missions"],
	[4.8, "shot", "m3b_missions"],
	[4.9, "call", "_launch"],
	[22.8, "shot", "m4_flight_town"],
	[22.9, "call", "_pause"],
	[23.8, "shot", "m5_pause"],
	[23.9, "call", "_keys"],
	[24.8, "shot", "m6_key_reference"],
	[25.0, "quit", null],
]


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS


func _process(delta: float) -> void:
	_t += minf(delta, 0.1)        # the flight scene's load is one long frame: don't count it
	while _step < _steps.size() and _t >= float(_steps[_step][0]):
		var s: Array = _steps[_step]
		_step += 1
		match s[1]:
			"shot":
				var img := get_viewport().get_texture().get_image()
				img.save_png(out_dir.path_join(str(s[2]) + ".png"))
				print("MENUTOUR saved ", s[2], "  fps ", Engine.get_frames_per_second())
			"call":
				call(String(s[2]))
			"quit":
				get_tree().quit()


func _menu() -> Node:
	return get_tree().current_scene


func _open_missions() -> void:
	_menu().call("_show_missions")


func _open_settings() -> void:
	_menu().call("_show_settings")


func _settings_tab_controls() -> void:
	var tabs := _menu().find_children("*", "TabContainer", true, false)
	if tabs.size() > 0:
		(tabs[0] as TabContainer).current_tab = 2


func _open_credits() -> void:
	_menu().call("_show_credits")


func _launch() -> void:
	var app := get_tree().root.get_node("App")
	var cfg: Dictionary = app.settings.free_flight.duplicate()
	cfg.start = "town"
	cfg.kind = "free"
	cfg.title = "FREE FLIGHT"
	app.start_flight(cfg)


func _pause() -> void:
	var pm = _menu().get("pause_menu")
	if pm:
		pm.open()


func _keys() -> void:
	var pm = _menu().get("pause_menu")
	if pm:
		pm.toggle_keys()
