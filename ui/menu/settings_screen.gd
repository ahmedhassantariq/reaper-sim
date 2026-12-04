class_name SettingsScreen
extends VBoxContainer
## Settings: DISPLAY, AUDIO, CONTROLS, SIMULATION. Every change applies at
## once (App.apply_*) and is written to user://settings.cfg when the screen
## closes. Used by the main menu and by the in-flight pause menu.

## The App autoload, looked up rather than named: autoload names don't
## exist when scripts compile under --script (headless tests).
@onready var App: Node = get_tree().root.get_node("App")

signal closed

## Readable names for the key bindings, grouped (InputSetup.BINDINGS keys).
const ACTION_GROUPS := [
	["SENSOR", [["sensor_zoom_in", "Zoom in"], ["sensor_zoom_out", "Zoom out"], ["sensor_channel", "Channel DTV/LLTV/IR/FUSE"],
		["sensor_polarity", "IR white/black hot"], ["sensor_mode", "GEO stare / RATE"], ["sensor_laser", "Laser rangefinder"],
		["sensor_lase", "Laser designator"], ["sensor_track", "Track / drop track"]]],
	["WEAPONS", [["wpn_arm", "Master arm"], ["wpn_next", "Next weapon"], ["wpn_release", "Release"]]],
	["AUTOPILOT", [["mode_manual", "Manual"], ["mode_hold", "Hold"], ["mode_orbit", "Orbit here"], ["mode_route", "Demo route"],
		["ap_alt_up", "Altitude +500 ft"], ["ap_alt_down", "Altitude -500 ft"], ["ap_crs_left", "Course -10 deg"],
		["ap_crs_right", "Course +10 deg"], ["ap_spd_up", "Airspeed +5 kt"], ["ap_spd_down", "Airspeed -5 kt"]]],
	["MANUAL FLIGHT", [["pitch_down", "Pitch down"], ["pitch_up", "Pitch up"], ["roll_left", "Roll left"], ["roll_right", "Roll right"],
		["yaw_left", "Yaw left"], ["yaw_right", "Yaw right"], ["throttle_up", "Throttle up"], ["throttle_down", "Throttle down"]]],
	["SIM AND VIEWS", [["time_scale", "Time compression"], ["pause", "Freeze sim"], ["menu", "Pause menu"], ["key_reference", "Key reference"],
		["screenshot", "Screenshot"], ["toggle_gcs", "GCS / dev view"], ["cycle_camera", "Cycle camera (dev)"], ["reset", "Reset sortie"],
		["console", "Console"], ["toggle_help", "Dev help"], ["toggle_graphs", "Dev graphs"]]],
]

var _listen_action := ""
var _listen_button: Button
var _bind_buttons := {}           ## action -> Button


func _ready() -> void:
	add_theme_constant_override("separation", 10)
	add_child(MenuTheme.header("SETTINGS"))
	var tabs := TabContainer.new()
	tabs.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(tabs)
	tabs.add_child(_display_tab())
	tabs.add_child(_audio_tab())
	tabs.add_child(_controls_tab())
	tabs.add_child(_sim_tab())
	var back := Button.new()
	back.text = "SAVE AND BACK"
	back.custom_minimum_size = Vector2(200, 40)
	back.size_flags_horizontal = Control.SIZE_SHRINK_END
	back.pressed.connect(_close)
	add_child(back)


func _close() -> void:
	App.save_settings()
	closed.emit()


func _page(title: String) -> GridContainer:
	var g := GridContainer.new()
	g.name = title
	g.columns = 2
	g.add_theme_constant_override("h_separation", 28)
	g.add_theme_constant_override("v_separation", 12)
	return g


func _label(g: GridContainer, text: String) -> void:
	var l := Label.new()
	l.text = text
	l.add_theme_color_override("font_color", GcsStyle.TEXT_DIM)
	l.add_theme_font_size_override("font_size", 14)
	l.custom_minimum_size = Vector2(220, 0)
	g.add_child(l)


func _option(g: GridContainer, text: String, items: Array, current: Variant, on_pick: Callable) -> OptionButton:
	_label(g, text)
	var o := OptionButton.new()
	for it: Array in items:              # [value, label]
		o.add_item(String(it[1]))
		if str(it[0]) == str(current):
			o.select(o.item_count - 1)
	o.item_selected.connect(func(i: int) -> void: on_pick.call(items[i][0]))
	g.add_child(o)
	return o


func _slider(g: GridContainer, text: String, lo: float, hi: float, step: float, v: float, fmt: String, on_change: Callable) -> void:
	_label(g, text)
	var hb := HBoxContainer.new()
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.custom_minimum_size = Vector2(260, 24)
	var val := MenuTheme.dim_label(fmt % v, 13)
	val.custom_minimum_size = Vector2(80, 0)
	s.value_changed.connect(func(x: float) -> void:
		val.text = fmt % x
		on_change.call(x))
	hb.add_child(s)
	hb.add_child(val)
	g.add_child(hb)


func _check(g: GridContainer, text: String, v: bool, on_toggle: Callable) -> void:
	_label(g, text)
	var c := CheckBox.new()
	c.button_pressed = v
	c.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	c.text = "ON" if v else "OFF"
	c.toggled.connect(func(on: bool) -> void: c.text = "ON" if on else "OFF")
	c.toggled.connect(on_toggle)
	g.add_child(c)


# ----------------------------------------------------------------- tabs ----

func _display_tab() -> Control:
	var g := _page("DISPLAY")
	var d: Dictionary = App.settings.display
	var set_d := func(key: String, v: Variant) -> void:
		App.set_value("display", key, v)
		App.apply_display()
	_option(g, "WINDOW", [["windowed", "WINDOWED"], ["borderless", "BORDERLESS FULLSCREEN"], ["fullscreen", "EXCLUSIVE FULLSCREEN"]],
		d.window_mode, func(v: Variant) -> void: set_d.call("window_mode", v))
	var res: Array = []
	for r: String in App.RESOLUTIONS:
		res.append([r, r.replace("x", " x ")])
	_option(g, "RESOLUTION (WINDOWED)", res, d.resolution, func(v: Variant) -> void: set_d.call("resolution", v))
	_option(g, "VSYNC", [["on", "ON"], ["off", "OFF"], ["adaptive", "ADAPTIVE"], ["mailbox", "MAILBOX"]], d.vsync,
		func(v: Variant) -> void: set_d.call("vsync", v))
	var caps: Array = []
	for c: int in App.FPS_CAPS:
		caps.append([c, "UNLIMITED" if c == 0 else "%d FPS" % c])
	_option(g, "FRAME CAP", caps, d.max_fps, func(v: Variant) -> void: set_d.call("max_fps", int(v)))
	_slider(g, "INTERFACE SCALE", 0.75, 1.5, 0.05, float(d.ui_scale), "%.2f x", func(v: float) -> void: set_d.call("ui_scale", v))
	return g


func _audio_tab() -> Control:
	var g := _page("AUDIO")
	var a: Dictionary = App.settings.audio
	_slider(g, "MASTER VOLUME", -40.0, 6.0, 1.0, float(a.master_db), "%+.0f dB", func(v: float) -> void:
		App.set_value("audio", "master_db", v)
		App.apply_audio())
	_check(g, "MUTE", bool(a.muted), func(on: bool) -> void:
		App.set_value("audio", "muted", on)
		App.apply_audio())
	_check(g, "EXPLOSION SOUND DELAYED BY DISTANCE", bool(a.sound_delay), func(on: bool) -> void:
		App.set_value("audio", "sound_delay", on))
	_check(g, "RADIO VOICE (MISSION COMMS)", bool(a.get("radio_voice", true)), func(on: bool) -> void:
		App.set_value("audio", "radio_voice", on)
		App.apply_audio())
	_slider(g, "RADIO VOLUME", -30.0, 6.0, 1.0, float(a.get("radio_db", 0.0)), "%+.0f dB", func(v: float) -> void:
		App.set_value("audio", "radio_db", v)
		App.apply_audio())
	var note := MenuTheme.dim_label("A REAL CREW HEARS NOTHING OVER THE SATELLITE LINK: THE SOUND IS A GAME CHOICE.\nDELAYED = AS AN OBSERVER AT THE AIRCRAFT WOULD HEAR IT (SLANT RANGE / 343 M/S).", 11)
	g.add_child(Control.new())
	g.add_child(note)
	return g


func _controls_tab() -> Control:
	var box := VBoxContainer.new()
	box.name = "CONTROLS"
	box.add_theme_constant_override("separation", 8)
	var g := _page("top")
	var c: Dictionary = App.settings.controls
	_slider(g, "SLEW SENSITIVITY", 0.25, 3.0, 0.05, float(c.slew_sensitivity), "%.2f x", func(v: float) -> void:
		App.set_value("controls", "slew_sensitivity", v))
	_check(g, "INVERT SLEW (VERTICAL)", bool(c.slew_invert), func(on: bool) -> void:
		App.set_value("controls", "slew_invert", on))
	box.add_child(g)
	box.add_child(MenuTheme.dim_label("CLICK A KEY, THEN PRESS THE NEW ONE  (ESC CANCELS, BACKSPACE CLEARS)", 11))
	var sc := ScrollContainer.new()
	sc.size_flags_vertical = Control.SIZE_EXPAND_FILL
	sc.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	box.add_child(sc)
	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sc.add_child(list)
	for grp: Array in ACTION_GROUPS:
		var h := MenuTheme.header(String(grp[0]), 15)
		list.add_child(h)
		var gg := GridContainer.new()
		gg.columns = 2
		gg.add_theme_constant_override("h_separation", 28)
		list.add_child(gg)
		for a: Array in grp[1]:
			var action: String = a[0]
			if not InputMap.has_action(action):
				continue
			var l := Label.new()
			l.text = String(a[1]).to_upper()
			l.custom_minimum_size = Vector2(260, 0)
			l.add_theme_font_size_override("font_size", 13)
			gg.add_child(l)
			var b := Button.new()
			b.text = App.keys_text(action)
			b.custom_minimum_size = Vector2(200, 30)
			b.add_theme_font_override("font", GcsStyle.mono())
			b.pressed.connect(_listen.bind(action, b))
			gg.add_child(b)
			_bind_buttons[action] = b
	var reset := Button.new()
	reset.text = "RESET KEYS TO DEFAULTS"
	reset.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	reset.pressed.connect(func() -> void:
		App.reset_bindings()
		for act: String in _bind_buttons:
			(_bind_buttons[act] as Button).text = App.keys_text(act))
	box.add_child(reset)
	return box


func _sim_tab() -> Control:
	var g := _page("SIMULATION")
	var s: Dictionary = App.settings.sim
	_option(g, "HIGHEST TIME COMPRESSION", [[4.0, "x4"], [8.0, "x8"], [16.0, "x16"]], s.max_time_scale,
		func(v: Variant) -> void: App.set_value("sim", "max_time_scale", float(v)))
	_slider(g, "SENSOR NOISE", 0.0, 2.0, 0.1, float(s.sensor_noise), "%.1f x", func(v: float) -> void:
		App.set_value("sim", "sensor_noise", v))
	g.add_child(Control.new())
	g.add_child(MenuTheme.dim_label("1.0 = THE MODELLED DETECTOR AND INTENSIFIER NOISE (ESTIMATES). 0 = A CLEAN PICTURE.", 11))
	_option(g, "DATALINK", [["SATCOM", "Ku SATCOM (~0.75 S EACH WAY)"], ["LOS", "C-BAND LOS (~0.06 S)"], ["OFF", "OFF (NO DELAY, NO COMPRESSION)"]],
		String(s.get("datalink", "SATCOM")), func(v: Variant) -> void: App.set_value("sim", "datalink", String(v)))
	g.add_child(Control.new())
	g.add_child(MenuTheme.dim_label("VIDEO AND SENSOR COMMANDS TRAVEL THE LINK: SATCOM DELAYS BOTH AND COMPRESSES THE VIDEO. THE TRACKER AND LASER RUN ON THE AIRCRAFT.", 11))
	return g


# ------------------------------------------------------------- rebinding ---

func _listen(action: String, b: Button) -> void:
	if _listen_button:
		_listen_button.text = App.keys_text(_listen_action)
	_listen_action = action
	_listen_button = b
	b.text = "PRESS A KEY..."


func _input(event: InputEvent) -> void:
	if _listen_action == "" or not (event is InputEventKey) or not event.pressed or event.is_echo():
		return
	var k := (event as InputEventKey).physical_keycode
	if k == KEY_ESCAPE:
		pass
	elif k == KEY_BACKSPACE:
		App.set_binding(_listen_action, [])
	else:
		# A key belongs to one action: take it away from any other.
		for act: String in InputSetup.BINDINGS:
			if act == _listen_action:
				continue
			var keys: Array = []
			for ev in InputMap.action_get_events(act):
				if ev is InputEventKey and (ev as InputEventKey).physical_keycode != k:
					keys.append((ev as InputEventKey).physical_keycode)
			if keys.size() != InputMap.action_get_events(act).size():
				App.set_binding(act, keys)
				if _bind_buttons.has(act):
					(_bind_buttons[act] as Button).text = App.keys_text(act)
		App.set_binding(_listen_action, [k])
	_listen_button.text = App.keys_text(_listen_action)
	_listen_action = ""
	_listen_button = null
	get_viewport().set_input_as_handled()
