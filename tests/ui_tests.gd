extends SceneTree
## Headless checks for the menu layer (app/app.gd, ui/menu/*): settings
## survive a save/load round trip, rebinding a key moves it between actions
## and persists, the screens build without errors, and the free flight setup
## produces a complete launch configuration.
## Run: godot --headless --path . --script res://tests/ui_tests.gd
## (Uses its own settings file; the user's user://settings.cfg is restored.)

var _failures := 0
var _results: Array[String] = []
var _app: Node


func _initialize() -> void:
	process_frame.connect(_run, CONNECT_ONE_SHOT)


func _run() -> void:
	_app = root.get_node_or_null("App")
	if _app == null:
		print("FAIL  App autoload missing")
		quit(1)
		return
	var path := ProjectSettings.globalize_path(_app.SETTINGS_PATH)
	var backup := FileAccess.get_file_as_bytes(_app.SETTINGS_PATH) if FileAccess.file_exists(_app.SETTINGS_PATH) else PackedByteArray()
	test_roundtrip()
	test_rebinding()
	await test_screens()
	# Restore the user's settings.
	if backup.is_empty():
		DirAccess.remove_absolute(path)
	else:
		var f := FileAccess.open(_app.SETTINGS_PATH, FileAccess.WRITE)
		f.store_buffer(backup)
		f.close()
	_app.load_settings()
	_app.apply_bindings()
	print("\n==== UI RESULTS ====")
	for r in _results:
		print(r)
	print("FAILURES: %d" % _failures)
	quit(1 if _failures > 0 else 0)


func _check(name: String, ok: bool, detail: String) -> void:
	_results.append("%s  %-34s %s" % ["PASS" if ok else "FAIL", name, detail])
	if not ok:
		_failures += 1


func test_roundtrip() -> void:
	_app.settings = _app.DEFAULTS.duplicate(true)
	_app.set_value("display", "max_fps", 120)
	_app.set_value("audio", "master_db", -12.0)
	_app.set_value("sim", "sensor_noise", 0.4)
	_app.settings.free_flight.start = "V2_EAST"
	_app.save_settings()
	_app.settings = {}
	_app.load_settings()
	var ok: bool = int(_app.get_value("display", "max_fps")) == 120 and is_equal_approx(float(_app.get_value("audio", "master_db")), -12.0) \
		and is_equal_approx(float(_app.get_value("sim", "sensor_noise")), 0.4) and String(_app.settings.free_flight.start) == "V2_EAST" \
		and String(_app.get_value("display", "vsync")) == "on"
	_check("settings round trip", ok, "fps cap %d, master %+.0f dB, noise %.1f, start %s; untouched keys keep defaults" % [
		int(_app.get_value("display", "max_fps")), float(_app.get_value("audio", "master_db")),
		float(_app.get_value("sim", "sensor_noise")), _app.settings.free_flight.start])


func test_rebinding() -> void:
	_app.settings = _app.DEFAULTS.duplicate(true)
	_app.apply_bindings()
	var before: String = _app.keys_text("wpn_release")
	_app.set_binding("wpn_release", [KEY_SPACE])
	var moved: String = _app.keys_text("wpn_release")
	_app.save_settings()
	_app.settings = {}
	_app.load_settings()
	_app.apply_bindings()
	var after_load: String = _app.keys_text("wpn_release")
	var others_ok: bool = _app.keys_text("wpn_arm") == "M"
	_app.reset_bindings()
	var reset: String = _app.keys_text("wpn_release")
	var ok: bool = before == "F" and moved == "Space" and after_load == "Space" and reset == "F" and others_ok
	_check("key rebinding", ok, "release %s -> %s, after reload %s, after reset %s; master arm still %s" % [
		before, moved, after_load, reset, _app.keys_text("wpn_arm")])


func test_screens() -> void:
	var errors_before := 0
	var menu := FreeFlightScreen.new()
	root.add_child(menu)
	var settings := SettingsScreen.new()
	root.add_child(settings)
	var pause := PauseMenu.new()
	root.add_child(pause)
	await process_frame
	var v: Dictionary = menu.values()
	var keys := ["loadout", "start", "alt_ft", "utc_h", "utc_m", "day", "wind_dir", "wind_kt", "turb"]
	var complete := true
	for k: String in keys:
		complete = complete and v.has(k)
	var tabs := settings.find_children("*", "TabContainer", true, false)
	var tab_count: int = (tabs[0] as TabContainer).get_tab_count() if tabs.size() > 0 else 0
	pause.open()
	var was_paused: bool = self.paused
	pause.close()
	var ok := complete and Stores.PRESETS.has(String(v.loadout)) and tab_count == 4 and was_paused and not self.paused
	_check("menu screens build", ok, "free flight values %s; settings tabs %d; pause menu freezes the sim: %s" % [
		"complete" if complete else "MISSING", tab_count, was_paused])
	menu.queue_free()
	settings.queue_free()
	pause.queue_free()
	await process_frame
