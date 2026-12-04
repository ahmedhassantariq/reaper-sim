class_name MissionsScreen
extends HBoxContainer
## Mission select and briefing: the missions (mission/*.json, in their order)
## on the left with their best result; the selected one's briefing on the
## right (situation, intel, objectives, rules of engagement, time, weather,
## loadout) and LAUNCH.

@onready var App: Node = get_tree().root.get_node("App")

var _missions: Array = []
var _list: VBoxContainer
var _brief: VBoxContainer
var _selected := 0


func _ready() -> void:
	add_theme_constant_override("separation", 28)
	_missions = App.mission_files()
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(300, 0)
	left.add_theme_constant_override("separation", 8)
	add_child(left)
	left.add_child(MenuTheme.header("MISSIONS"))
	left.add_child(MenuTheme.dim_label("FICTIONAL SCENARIOS, DRAA SECTOR", 12))
	_list = VBoxContainer.new()
	_list.add_theme_constant_override("separation", 6)
	left.add_child(_list)
	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)
	_brief = VBoxContainer.new()
	_brief.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_brief.add_theme_constant_override("separation", 8)
	scroll.add_child(_brief)
	_fill_list()
	if not _missions.is_empty():
		_show(0)


func _fill_list() -> void:
	for c in _list.get_children():
		c.queue_free()
	var results: Dictionary = App.get_value("missions", "results")
	for i in _missions.size():
		var m: Dictionary = _missions[i]
		var r: Dictionary = results.get(String(m.id), {})
		var b := Button.new()
		var status := ""
		if not r.is_empty():
			status = "   DONE %d" % int(r.score) if r.outcome == "success" else "   FAILED"
		b.text = "%d  %s%s" % [int(m.get("order", i + 1)), String(m.title), status]
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.custom_minimum_size = Vector2(290, 40)
		b.toggle_mode = true
		b.button_pressed = i == _selected
		b.pressed.connect(_show.bind(i))
		_list.add_child(b)


func _show(i: int) -> void:
	_selected = i
	for k in _list.get_child_count():
		(_list.get_child(k) as Button).button_pressed = k == i
	for c in _brief.get_children():
		c.queue_free()
	var m: Dictionary = _missions[i]
	_brief.add_child(MenuTheme.header("%s  //  %s" % [String(m.get("type", "")), String(m.title)], 24))
	_brief.add_child(MenuTheme.dim_label(String(m.get("area", "")), 13))
	if String(m.get("_error", "")) != "":
		var e := _para("MISSION FILE ERROR: " + String(m._error))
		e.add_theme_color_override("font_color", GcsStyle.WARNING)
		_brief.add_child(e)
	_section("SITUATION", m.get("situation", []))
	_section("INTELLIGENCE", m.get("intel", []))
	var obs: Array = []
	for o: Dictionary in m.get("objectives", []):
		obs.append(("" if bool(o.get("required", false)) else "(optional) ") + String(o.text))
	_brief.add_child(MenuTheme.header("OBJECTIVES", 15))
	_brief.add_child(MenuTheme.dim_label("SOME ARE GIVEN DURING THE MISSION. THE FIRST:", 11))
	for o: Dictionary in m.get("objectives", []):
		if String(o.get("state", "pending")) == "active":
			_brief.add_child(_para("- " + String(o.text)))
	var roe: Dictionary = m.get("roe", {})
	_section("RULES OF ENGAGEMENT", roe.get("text", []))
	var st: Dictionary = m.get("setting", {})
	var ac: Dictionary = m.get("aircraft", {})
	var w: Array = st.get("wind", [0, 0, 0])
	_section("SORTIE", [
		"Time on station %sZ, day %d. Time limit %d min." % [String(st.get("utc", "")), int(st.get("day", 0)), int(st.get("time_limit_min", 0))],
		"Wind %03d at %d kt. Loadout %s." % [int(w[0]), int(w[1]), String(ac.get("loadout", "clean")).to_upper()],
		"Start: orbit %.1f km over %s at %d ft." % [float(ac.get("radius_m", 2800)) / 1000.0, String(ac.get("orbit", "")).replace("_", " "), int(ac.get("alt_ft", 15000))],
	])
	var go := Button.new()
	go.text = "LAUNCH"
	go.custom_minimum_size = Vector2(220, 48)
	go.add_theme_font_size_override("font_size", 20)
	go.add_theme_color_override("font_color", GcsStyle.GREEN)
	go.size_flags_horizontal = Control.SIZE_SHRINK_END
	go.disabled = String(m.get("_error", "")) != ""
	go.pressed.connect(func() -> void: App.start_mission(m))
	_brief.add_child(go)


func _section(title: String, lines: Array) -> void:
	if lines.is_empty():
		return
	_brief.add_child(MenuTheme.header(title, 15))
	for s in lines:
		_brief.add_child(_para(String(s)))


func _para(s: String) -> Label:
	var l := Label.new()
	l.text = s
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", 14)
	l.add_theme_color_override("font_color", GcsStyle.TEXT)
	return l
