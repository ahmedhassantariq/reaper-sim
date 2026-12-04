class_name MenuTheme
extends RefCounted
## Theme for the menus, built from the GCS palette (ui/gcs/gcs_style.gd), so
## menu and in-mission screens speak one visual language (CLAUDE.md): green
## on charcoal, hairline frames, amber only for cautions.

static var _theme: Theme


static func get_theme() -> Theme:
	if _theme:
		return _theme
	var t := Theme.new()
	t.default_font = GcsStyle.sans()
	t.default_font_size = 16
	var flat := func(bg: Color, border: Color, bw: int = 1) -> StyleBoxFlat:
		var sb := StyleBoxFlat.new()
		sb.bg_color = bg
		sb.border_color = border
		sb.set_border_width_all(bw)
		sb.content_margin_left = 12
		sb.content_margin_right = 12
		sb.content_margin_top = 6
		sb.content_margin_bottom = 6
		return sb
	# Buttons: panel-style, accent bar when hovered/pressed.
	t.set_stylebox("normal", "Button", flat.call(GcsStyle.PANEL_HI, GcsStyle.LINE))
	t.set_stylebox("hover", "Button", flat.call(GcsStyle.PANEL_HI.lightened(0.06), GcsStyle.ACCENT))
	t.set_stylebox("pressed", "Button", flat.call(Color(GcsStyle.ACCENT, 0.18), GcsStyle.ACCENT, 2))
	t.set_stylebox("focus", "Button", flat.call(Color(0, 0, 0, 0), GcsStyle.ACCENT))
	t.set_stylebox("disabled", "Button", flat.call(GcsStyle.PANEL, GcsStyle.LINE_DIM))
	t.set_color("font_color", "Button", GcsStyle.TEXT)
	t.set_color("font_hover_color", "Button", GcsStyle.ACCENT)
	t.set_color("font_pressed_color", "Button", GcsStyle.ACCENT)
	t.set_color("font_focus_color", "Button", GcsStyle.TEXT)
	t.set_color("font_disabled_color", "Button", GcsStyle.LINE)
	for cls in ["OptionButton", "SpinBox", "LineEdit"]:
		t.set_stylebox("normal", cls, flat.call(GcsStyle.BG, GcsStyle.LINE))
		t.set_stylebox("hover", cls, flat.call(GcsStyle.BG, GcsStyle.ACCENT))
		t.set_stylebox("focus", cls, flat.call(Color(0, 0, 0, 0), GcsStyle.ACCENT))
		t.set_stylebox("pressed", cls, flat.call(GcsStyle.BG, GcsStyle.ACCENT))
		t.set_color("font_color", cls, GcsStyle.GREEN)
		t.set_font("font", cls, GcsStyle.mono())
	t.set_stylebox("read_only", "LineEdit", flat.call(GcsStyle.BG, GcsStyle.LINE_DIM))
	t.set_color("font_color", "Label", GcsStyle.TEXT)
	# Check boxes: just the box and its label (not the button frame).
	for st in ["normal", "hover", "pressed", "focus", "hover_pressed"]:
		t.set_stylebox(st, "CheckBox", StyleBoxEmpty.new())
	t.set_color("font_color", "CheckBox", GcsStyle.TEXT)
	t.set_color("font_hover_color", "CheckBox", GcsStyle.ACCENT)
	t.set_stylebox("panel", "PanelContainer", flat.call(GcsStyle.PANEL, GcsStyle.LINE))
	t.set_stylebox("panel", "Panel", flat.call(GcsStyle.PANEL, GcsStyle.LINE))
	t.set_stylebox("panel", "PopupMenu", flat.call(GcsStyle.PANEL_HI, GcsStyle.ACCENT))
	t.set_color("font_color", "PopupMenu", GcsStyle.TEXT)
	t.set_color("font_hover_color", "PopupMenu", GcsStyle.ACCENT)
	t.set_stylebox("hover", "PopupMenu", flat.call(Color(GcsStyle.ACCENT, 0.15), GcsStyle.ACCENT))
	# Tabs: header strip like the GCS panels.
	t.set_stylebox("panel", "TabContainer", flat.call(GcsStyle.PANEL, GcsStyle.LINE))
	t.set_stylebox("tab_selected", "TabContainer", flat.call(Color(GcsStyle.ACCENT, 0.18), GcsStyle.ACCENT))
	t.set_stylebox("tab_unselected", "TabContainer", flat.call(GcsStyle.PANEL_HI, GcsStyle.LINE))
	t.set_stylebox("tab_hovered", "TabContainer", flat.call(GcsStyle.PANEL_HI, GcsStyle.ACCENT))
	t.set_color("font_selected_color", "TabContainer", GcsStyle.ACCENT)
	t.set_color("font_unselected_color", "TabContainer", GcsStyle.TEXT_DIM)
	t.set_color("font_hovered_color", "TabContainer", GcsStyle.TEXT)
	# Sliders.
	var rail := StyleBoxFlat.new()
	rail.bg_color = GcsStyle.LINE_DIM
	rail.content_margin_top = 2
	rail.content_margin_bottom = 2
	t.set_stylebox("slider", "HSlider", rail)
	var fill := rail.duplicate() as StyleBoxFlat
	fill.bg_color = GcsStyle.GREEN_DIM
	t.set_stylebox("grabber_area", "HSlider", fill)
	t.set_stylebox("grabber_area_highlight", "HSlider", fill)
	_theme = t
	return t


## Title strip in the GCS panel style: accent tab, text, hairline.
static func header(text: String, size := 22) -> Control:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", GcsStyle.GREEN)
	return l


static func dim_label(text: String, size := 13) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", GcsStyle.TEXT_DIM)
	return l


## Full-screen charcoal background with the frame ticks of the GCS backdrop.
static func backdrop() -> Control:
	var c := Control.new()
	c.set_anchors_preset(Control.PRESET_FULL_RECT)
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	c.draw.connect(func() -> void:
		c.draw_rect(Rect2(Vector2.ZERO, c.size), GcsStyle.BG)
		for x in range(20, int(c.size.x) - 20, 40):
			c.draw_line(Vector2(x, c.size.y - 4), Vector2(x, c.size.y - (8 if x % 200 == 20 else 6)), GcsStyle.LINE_DIM, 1.0)
		GcsStyle.corner_ticks(c, Rect2(Vector2(16, 16), c.size - Vector2(32, 32)), 14, GcsStyle.LINE))
	c.resized.connect(c.queue_redraw)
	return c
