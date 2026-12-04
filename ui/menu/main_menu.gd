class_name MainMenu
extends Control
## Main menu (the game's start screen): FREE FLIGHT, MISSIONS,
## SETTINGS, CREDITS, QUIT. Sub-screens open in the right-hand area. With a
## tour / test world / loadout on the command line the menu is skipped and
## the flight starts directly (capture tours and checks are unchanged).

var _content: Control
var _buttons: Array = []


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if arg.begins_with("--menushots=") and get_tree().root.get_node_or_null("MenuTour") == null:
			var tour: Node = load("res://tools/menu_tour.gd").new()
			tour.name = "MenuTour"
			tour.out_dir = arg.trim_prefix("--menushots=")
			DirAccess.make_dir_recursive_absolute(tour.out_dir)
			get_tree().root.add_child.call_deferred(tour)
	if App.skips_menu():
		get_tree().change_scene_to_file.call_deferred(App.FLIGHT_SCENE)
		return
	theme = MenuTheme.get_theme()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(MenuTheme.backdrop())
	_add_map_backdrop()

	var root := HBoxContainer.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.offset_left = 64
	root.offset_top = 56
	root.offset_right = -64
	root.offset_bottom = -56
	root.add_theme_constant_override("separation", 48)
	add_child(root)

	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(340, 0)
	left.add_theme_constant_override("separation", 10)
	root.add_child(left)
	var t := MenuTheme.header("REAPER SIM", 44)
	left.add_child(t)
	left.add_child(MenuTheme.dim_label("MQ-9A CLASS RPA  //  GROUND CONTROL STATION", 14))
	var sp := Control.new()
	sp.custom_minimum_size = Vector2(0, 36)
	left.add_child(sp)
	for item: Array in [["FREE FLIGHT", _show_free_flight, true], ["MISSIONS", _show_missions, true],
			["SETTINGS", _show_settings, true], ["CREDITS", _show_credits, true], ["QUIT", _quit, true]]:
		var b := Button.new()
		b.text = item[0]
		b.custom_minimum_size = Vector2(300, 46)
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.add_theme_font_size_override("font_size", 18)
		b.disabled = not item[2]
		if item[2]:
			b.pressed.connect(item[1])
		else:
			b.tooltip_text = "Mission scenarios come in part 2."
		left.add_child(b)
		_buttons.append(b)
	var filler := Control.new()
	filler.size_flags_vertical = Control.SIZE_EXPAND_FILL
	left.add_child(filler)
	left.add_child(MenuTheme.dim_label("GODOT %s  //  %s" % [Engine.get_version_info().string, OS.get_name().to_upper()], 11))

	_content = PanelContainer.new()
	_content.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_child(_content)
	_show_free_flight()
	(_buttons[0] as Button).grab_focus()


## The tactical map image, dimmed, behind the menu (the area you will fly).
func _add_map_backdrop() -> void:
	var path := "res://data/map/tactical_map.png"
	if not FileAccess.file_exists(path):
		return
	var tr := TextureRect.new()
	tr.texture = ImageTexture.create_from_image(Image.load_from_file(ProjectSettings.globalize_path(path)))
	tr.set_anchors_preset(Control.PRESET_FULL_RECT)
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
	tr.modulate = Color(0.32, 0.36, 0.34, 0.55)
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tr)


func _set_content(c: Control) -> void:
	for ch in _content.get_children():
		ch.queue_free()
	_content.add_child(c)


func _show_free_flight() -> void:
	_set_content(FreeFlightScreen.new())


func _show_missions() -> void:
	_set_content(MissionsScreen.new())


func _show_settings() -> void:
	var s := SettingsScreen.new()
	s.closed.connect(_show_free_flight)
	_set_content(s)


func _show_credits() -> void:
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	box.add_child(MenuTheme.header("CREDITS"))
	var rt := RichTextLabel.new()
	rt.size_flags_vertical = Control.SIZE_EXPAND_FILL
	rt.bbcode_enabled = false
	rt.add_theme_color_override("default_color", GcsStyle.TEXT)
	rt.add_theme_font_override("normal_font", GcsStyle.mono())
	rt.add_theme_font_size_override("normal_font_size", 13)
	rt.text = FileAccess.get_file_as_string("res://CREDITS.md") if FileAccess.file_exists("res://CREDITS.md") else "CREDITS.md missing"
	box.add_child(rt)
	_set_content(box)


func _quit() -> void:
	get_tree().quit()
