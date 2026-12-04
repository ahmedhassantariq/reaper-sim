class_name PauseMenu
extends CanvasLayer
## In-flight pause menu (Esc): RESUME, SETTINGS, KEY REFERENCE, RESTART
## SORTIE, ABORT TO MAIN MENU, QUIT TO DESKTOP. Opening it freezes the sim
## (the tree pauses; this layer keeps processing). Also hosts the key
## reference overlay (F1 in the GCS view).

## The App autoload, looked up rather than named: autoload names don't
## exist when scripts compile under --script (headless tests).
@onready var App: Node = get_tree().root.get_node("App")

var scene: Node                   ## the flight scene (scenes/test_flight.gd)
var _dim: ColorRect
var _panel: PanelContainer
var _keys: Control
var _was_paused := false


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	_dim = ColorRect.new()
	_dim.color = Color(0, 0, 0, 0.55)
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.visible = false
	add_child(_dim)
	var cc := CenterContainer.new()
	cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	cc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_dim.add_child(cc)
	_panel = PanelContainer.new()
	_panel.theme = MenuTheme.get_theme()
	cc.add_child(_panel)
	_keys = _key_reference()
	_keys.visible = false
	add_child(_keys)
	_show_main()


func is_open() -> bool:
	return _dim.visible


func open() -> void:
	if is_open():
		return
	_was_paused = get_tree().paused
	get_tree().paused = true
	_dim.visible = true
	_show_main()


func close() -> void:
	_dim.visible = false
	get_tree().paused = _was_paused


## Rebuilt each time it opens, so rebound keys show.
func toggle_keys() -> void:
	var show := not _keys.visible
	_keys.queue_free()
	_keys = _key_reference()
	_keys.visible = show
	add_child(_keys)


func _clear() -> void:
	for c in _panel.get_children():
		c.queue_free()


func _show_main() -> void:
	_clear()
	var box := VBoxContainer.new()
	box.custom_minimum_size = Vector2(360, 0)
	box.add_theme_constant_override("separation", 10)
	_panel.add_child(box)
	box.add_child(MenuTheme.header("PAUSED"))
	box.add_child(MenuTheme.dim_label("SIM FROZEN  //  " + String(App.launch.get("title", "FREE FLIGHT")), 12))
	for item: Array in [["RESUME", close], ["SETTINGS", _show_settings], ["KEY REFERENCE", toggle_keys],
			["RESTART SORTIE", _restart], ["ABORT TO MAIN MENU", _abort], ["QUIT TO DESKTOP", func() -> void: get_tree().quit()]]:
		var b := Button.new()
		b.text = item[0]
		b.custom_minimum_size = Vector2(340, 42)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(item[1])
		box.add_child(b)
	(box.get_child(2) as Button).grab_focus.call_deferred()


func _show_settings() -> void:
	_clear()
	var s := SettingsScreen.new()
	s.custom_minimum_size = Vector2(900, 620)
	s.closed.connect(func() -> void:
		if scene and scene.has_method("apply_settings"):
			scene.apply_settings()
		_show_main())
	_panel.add_child(s)


func _restart() -> void:
	App.restart_flight()


func _abort() -> void:
	App.to_menu()


## Every bound action and its keys, in the settings screen's groups.
func _key_reference() -> Control:
	# Centred and shrunk to its content.
	var cc := CenterContainer.new()
	cc.set_anchors_preset(Control.PRESET_FULL_RECT)
	cc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var p := PanelContainer.new()
	p.theme = MenuTheme.get_theme()
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cc.add_child(p)
	var outer := VBoxContainer.new()
	p.add_child(outer)
	outer.add_child(MenuTheme.header("KEY REFERENCE  //  F1 CLOSES", 18))
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 36)
	outer.add_child(cols)
	var col: VBoxContainer
	var n := 0
	for grp: Array in SettingsScreen.ACTION_GROUPS:
		if col == null or n > 16:
			col = VBoxContainer.new()
			cols.add_child(col)
			n = 0
		col.add_child(MenuTheme.header(String(grp[0]), 14))
		n += 1
		for a: Array in grp[1]:
			if not InputMap.has_action(String(a[0])):
				continue
			var row := HBoxContainer.new()
			var k := Label.new()
			k.text = App.keys_text(String(a[0]))
			k.custom_minimum_size = Vector2(110, 0)
			k.add_theme_font_override("font", GcsStyle.mono())
			k.add_theme_color_override("font_color", GcsStyle.GREEN)
			k.add_theme_font_size_override("font_size", 13)
			row.add_child(k)
			row.add_child(MenuTheme.dim_label(String(a[1]).to_upper(), 12))
			col.add_child(row)
			n += 1
	col = VBoxContainer.new()
	cols.add_child(col)
	col.add_child(MenuTheme.header("MOUSE", 14))
	for line: String in ["VIDEO: DRAG SLEW, WHEEL ZOOM, DOUBLE-CLICK STARE", "MAP: CLICK CUE SENSOR, RIGHT-CLICK LOITER, DRAG PAN, WHEEL ZOOM"]:
		col.add_child(MenuTheme.dim_label(line, 12))
	return cc
