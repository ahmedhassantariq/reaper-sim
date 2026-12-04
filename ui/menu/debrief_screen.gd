class_name DebriefScreen
extends CanvasLayer
## End-of-mission debrief, over the paused flight: outcome and why, score,
## objectives, the numbers that matter (time, wrong reports, fuel, civilian
## harm, ROE) and the mission's timeline (radio and events). RETRY restarts
## the same mission; MAIN MENU leaves it.

@onready var App: Node = get_tree().root.get_node("App")

var result: Dictionary = {}


func _ready() -> void:
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.72)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(dim)
	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right"]:
		margin.add_theme_constant_override("margin_" + side, 120)
	for side: String in ["top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 60)
	dim.add_child(margin)
	var panel := PanelContainer.new()
	panel.theme = MenuTheme.get_theme()
	margin.add_child(panel)
	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 10)
	panel.add_child(root)

	var ok := String(result.get("outcome", "")) == "success"
	var head := MenuTheme.header("MISSION COMPLETE" if ok else "MISSION FAILED", 30)
	for l in head.find_children("*", "Label", true, false):
		(l as Label).add_theme_color_override("font_color", GcsStyle.GREEN if ok else GcsStyle.WARNING)
	if head is Label:
		(head as Label).add_theme_color_override("font_color", GcsStyle.GREEN if ok else GcsStyle.WARNING)
	root.add_child(head)
	root.add_child(MenuTheme.dim_label(String(result.get("title", "")) + ("" if String(result.get("reason", "")) == "" else "  //  " + String(result.reason).to_upper()), 14))

	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 40)
	cols.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(cols)

	# Left: score, numbers, objectives.
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(460, 0)
	left.add_theme_constant_override("separation", 8)
	cols.add_child(left)
	var score := Label.new()
	score.text = "SCORE  %d / 100" % int(result.get("score", 0))
	score.add_theme_font_size_override("font_size", 22)
	score.add_theme_color_override("font_color", GcsStyle.GREEN)
	left.add_child(score)
	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	left.add_child(grid)
	var dur := float(result.get("duration_s", 0.0))
	var rows := [
		["MISSION TIME", "%d min %02d s" % [int(dur / 60.0), int(fmod(dur, 60.0))]],
		["WRONG REPORTS", str(int(result.get("wrong_reports", 0)))],
		["FUEL USED", "%d kg" % int(result.get("fuel_used_kg", 0.0))],
		["CIVILIAN CASUALTIES", str(int(result.get("casualties", 0)))],
		["RULES OF ENGAGEMENT", "BREACH" if bool(result.get("roe_breach", false)) else "COMPLIED"],
	]
	for row: Array in rows:
		var k := MenuTheme.dim_label(String(row[0]), 13)
		var v := Label.new()
		v.text = String(row[1])
		v.add_theme_font_size_override("font_size", 14)
		var bad: bool = (row[0] == "RULES OF ENGAGEMENT" and row[1] == "BREACH") or (row[0] == "CIVILIAN CASUALTIES" and row[1] != "0")
		v.add_theme_color_override("font_color", GcsStyle.WARNING if bad else GcsStyle.TEXT)
		grid.add_child(k)
		grid.add_child(v)
	left.add_child(MenuTheme.header("OBJECTIVES", 16))
	for o: Dictionary in result.get("objectives", []):
		var st := String(o.state)
		var l := Label.new()
		l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		var prog := ""
		if String(o.kind) == "custody" or String(o.kind) == "observe":
			prog = "  (%d %%)" % int(clampf(float(o.progress), 0.0, 9.99) * 100.0) if String(o.kind) == "custody" else ""
		l.text = "%s  %s%s%s" % [{"done": "DONE", "failed": "FAILED", "active": "OPEN", "pending": "NOT REACHED"}.get(st, st.to_upper()),
			String(o.text), prog, "" if bool(o.required) else "  (optional)"]
		l.add_theme_font_size_override("font_size", 13)
		l.add_theme_color_override("font_color", GcsStyle.GREEN if st == "done" else (GcsStyle.WARNING if st == "failed" else GcsStyle.TEXT_DIM))
		left.add_child(l)
	# Battle damage assessments: what the crew counted against what happened.
	var bdas: Array = result.get("bda", [])
	if not bdas.is_empty():
		left.add_child(MenuTheme.header("BDA  (REPORTED / ACTUAL)", 16))
		var bg := GridContainer.new()
		bg.columns = 1 + bdas.size()
		bg.add_theme_constant_override("h_separation", 24)
		left.add_child(bg)
		bg.add_child(MenuTheme.dim_label("", 13))
		for i in bdas.size():
			bg.add_child(MenuTheme.dim_label("FIRST" if i == 0 else ("FINAL" if i == bdas.size() - 1 else "BDA %d" % (i + 1)), 13))
		var names := {"structures": "STRUCTURES DESTROYED", "vehicles": "VEHICLES DESTROYED", "persons": "PERSONS DOWN"}
		for r in 3:
			bg.add_child(MenuTheme.dim_label(String(names.values()[r]), 13))
			for b: Dictionary in bdas:
				var row: Array = b.rows[r]
				var v := Label.new()
				v.text = "%d / %d" % [int(row[1]), int(row[2])]
				v.add_theme_font_size_override("font_size", 14)
				v.add_theme_color_override("font_color", GcsStyle.GREEN if bool(row[3]) else GcsStyle.WARNING)
				bg.add_child(v)

	# Right: timeline.
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	cols.add_child(right)
	right.add_child(MenuTheme.header("TIMELINE", 16))
	var tl := RichTextLabel.new()
	tl.size_flags_vertical = Control.SIZE_EXPAND_FILL
	tl.scroll_following = false
	tl.add_theme_font_override("normal_font", GcsStyle.mono())
	tl.add_theme_font_size_override("normal_font_size", 12)
	tl.add_theme_color_override("default_color", GcsStyle.TEXT)
	var txt := ""
	for e: Dictionary in result.get("timeline", []):
		txt += "%s  %s\n" % [GcsStyle.clock(float(e.utc)), String(e.text)]
	tl.text = txt
	right.add_child(tl)

	var buttons := HBoxContainer.new()
	buttons.alignment = BoxContainer.ALIGNMENT_END
	buttons.add_theme_constant_override("separation", 12)
	root.add_child(buttons)
	for b: Array in [["RETRY", func() -> void: App.restart_flight()], ["MAIN MENU", func() -> void: App.to_menu()]]:
		var bt := Button.new()
		bt.text = b[0]
		bt.custom_minimum_size = Vector2(180, 44)
		bt.add_theme_font_size_override("font_size", 16)
		bt.pressed.connect(b[1])
		buttons.add_child(bt)
