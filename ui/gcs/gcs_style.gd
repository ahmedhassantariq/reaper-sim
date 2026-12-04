class_name GcsStyle
extends RefCounted
## One visual language for every in-mission screen (CLAUDE.md): monochrome
## green symbology on charcoal, taken from the sensor-video reference (ref 3),
## with the panel construction of the dashboard references (tabbed header,
## hairline frame, corner ticks). Amber = caution, red = warning, nothing
## else is coloured. Change the palette here only.

# Palette (sRGB).
const BG := Color(0.055, 0.060, 0.062)            # screen background
const PANEL := Color(0.090, 0.098, 0.100)         # panel body
const PANEL_HI := Color(0.125, 0.135, 0.137)      # header strip / raised areas
const LINE := Color(0.30, 0.34, 0.33)             # hairlines, frames
const LINE_DIM := Color(0.18, 0.20, 0.20)         # grid, inactive ticks
const TEXT := Color(0.80, 0.86, 0.83)             # labels
const TEXT_DIM := Color(0.48, 0.53, 0.51)         # secondary labels, units
const GREEN := Color(0.66, 0.95, 0.66)            # live values and symbology (ref 3)
const GREEN_DIM := Color(0.36, 0.55, 0.38)
const ACCENT := Color(0.47, 0.86, 0.52)           # active buttons, header tab
const CAUTION := Color(1.00, 0.72, 0.20)
const WARNING := Color(1.00, 0.30, 0.25)
const SHADOW := Color(0, 0, 0, 0.75)              # outline behind video symbology

static var _sans: SystemFont
static var _mono: SystemFont


## Condensed sans for titles and labels (the references use a DIN-like face).
static func sans() -> Font:
	if _sans == null:
		_sans = SystemFont.new()
		_sans.font_names = PackedStringArray(["Bahnschrift", "Roboto Condensed", "Arial Narrow", "DejaVu Sans Condensed", "sans-serif"])
		_sans.font_weight = 400
	return _sans


## Monospace for numbers, so digits don't jitter as values change.
static func mono() -> Font:
	if _mono == null:
		_mono = SystemFont.new()
		_mono.font_names = PackedStringArray(["Consolas", "JetBrains Mono", "DejaVu Sans Mono", "Menlo", "monospace"])
	return _mono


## Shaped-text cache (performance pass). Every draw_string / get_string_size
## shapes its string (HarfBuzz) unless the font's own small cache has it, and
## a panel draws a few hundred strings per redraw: that was most of the 2-3
## ms a panel redraw cost. Labels repeat every redraw, numbers change slowly,
## so a TextLine per (font, size, string) is reused; the cache is dropped
## when it grows past TEXT_CACHE_MAX (changing values pile up).
const TEXT_CACHE_MAX := 6000
static var _lines := {}


static func line(f: Font, s: String, size: int) -> TextLine:
	var key := "%d|%d|%s" % [f.get_instance_id(), size, s]
	var tl: TextLine = _lines.get(key)
	if tl == null:
		if _lines.size() >= TEXT_CACHE_MAX:
			_lines.clear()
		tl = TextLine.new()
		tl.add_string(s, f, size)
		_lines[key] = tl
	return tl


static func text_width(s: String, size: int, font: Font = null) -> float:
	return line(font if font else sans(), s, size).get_size().x


## Text with its left baseline at pos. align: -1 left, 0 centre, 1 right
## (pos.x is then the centre / right edge).
static func text(ci: CanvasItem, pos: Vector2, s: String, size: int, col: Color = TEXT, align: int = -1, font: Font = null) -> void:
	var tl := line(font if font else sans(), s, size)
	var w := tl.get_size().x
	var x := pos.x - (w * 0.5 if align == 0 else (w if align == 1 else 0.0))
	tl.draw(ci.get_canvas_item(), Vector2(x, pos.y - tl.get_line_ascent()), col)


## Video symbology: green text with a dark outline so it reads on any ground.
static func hud_text(ci: CanvasItem, pos: Vector2, s: String, size: int, col: Color = GREEN, align: int = -1) -> void:
	var tl := line(mono(), s, size)
	var w := tl.get_size().x
	var x := pos.x - (w * 0.5 if align == 0 else (w if align == 1 else 0.0))
	var at := Vector2(x, pos.y - tl.get_line_ascent())
	tl.draw_outline(ci.get_canvas_item(), at, 4, SHADOW)
	tl.draw(ci.get_canvas_item(), at, col)


static func hud_line(ci: CanvasItem, a: Vector2, b: Vector2, col: Color = GREEN, w: float = 1.5) -> void:
	ci.draw_line(a, b, SHADOW, w + 2.0, true)
	ci.draw_line(a, b, col, w, true)


static func hud_rect(ci: CanvasItem, r: Rect2, col: Color = GREEN, w: float = 1.5) -> void:
	ci.draw_rect(r.grow(1.0), SHADOW, false, w + 2.0)
	ci.draw_rect(r, col, false, w)


## Panel frame in the reference style: body, header strip with a short accent
## tab at the top-left, hairline border and L-shaped corner ticks.
static func panel(ci: CanvasItem, r: Rect2, title: String, sub: String = "") -> Rect2:
	ci.draw_rect(r, PANEL)
	var head := Rect2(r.position, Vector2(r.size.x, 22))
	ci.draw_rect(head, PANEL_HI)
	ci.draw_rect(Rect2(r.position + Vector2(0, -3), Vector2(46, 3)), ACCENT)
	ci.draw_rect(r, LINE, false, 1.0)
	text(ci, r.position + Vector2(10, 16), title, 13, TEXT)
	if sub != "":
		text(ci, Vector2(r.end.x - 10, r.position.y + 16), sub, 11, TEXT_DIM, 1)
	corner_ticks(ci, r.grow(4), 8, LINE)
	return Rect2(r.position + Vector2(10, 30), r.size - Vector2(20, 38))


static func corner_ticks(ci: CanvasItem, r: Rect2, l: float, col: Color) -> void:
	for c: Vector2 in [r.position, Vector2(r.end.x, r.position.y), r.end, Vector2(r.position.x, r.end.y)]:
		var sx := 1.0 if c.x == r.position.x else -1.0
		var sy := 1.0 if c.y == r.position.y else -1.0
		ci.draw_line(c, c + Vector2(l * sx, 0), col, 1.0)
		ci.draw_line(c, c + Vector2(0, l * sy), col, 1.0)


## Label above a value: the readout block used across the dashboard.
static func readout(ci: CanvasItem, pos: Vector2, label: String, value: String, unit: String = "", col: Color = GREEN, value_size: int = 20) -> void:
	text(ci, pos + Vector2(0, 11), label, 10, TEXT_DIM)
	text(ci, pos + Vector2(0, 13 + value_size), value, value_size, col, -1, mono())
	if unit != "":
		var w := text_width(value, value_size, mono())
		text(ci, pos + Vector2(w + 4, 13 + value_size), unit, 10, TEXT_DIM)


## Button drawn in panel style. Returns its rect so callers can hit-test.
static func button(ci: CanvasItem, r: Rect2, label: String, active: bool, enabled: bool = true, hover: bool = false) -> Rect2:
	var fill := PANEL_HI if not active else Color(ACCENT, 0.18)
	if hover and enabled:
		fill = fill.lightened(0.08)
	ci.draw_rect(r, fill)
	ci.draw_rect(r, ACCENT if active else LINE, false, 1.0)
	if active:
		ci.draw_rect(Rect2(r.position, Vector2(3, r.size.y)), ACCENT)
	var col := (ACCENT if active else TEXT) if enabled else LINE
	text(ci, Vector2(r.get_center().x, r.position.y + r.size.y * 0.5 + 5), label, 12, col, 0)
	return r


## Seconds of sim time -> "HH:MM:SSZ".
static func clock(seconds: float) -> String:
	var s := int(fposmod(seconds, 86400.0))
	return "%02d:%02d:%02dZ" % [s / 3600, (s / 60) % 60, s % 60]
