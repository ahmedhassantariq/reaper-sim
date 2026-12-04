class_name FreeFlightScreen
extends VBoxContainer
## Free flight setup: loadout, where to start (map centre, or established in
## an orbit over the town or a village), altitude, mission clock (UTC) and
## date, wind and turbulence. LAUNCH hands the values to App.start_flight;
## the flight scene applies them (scenes/test_flight.gd _apply_launch). The
## last setup is remembered (settings section free_flight).

## The App autoload, looked up rather than named: autoload names don't
## exist when scripts compile under --script (headless tests).
@onready var App: Node = get_tree().root.get_node("App")

const TURB := ["none", "light", "moderate", "severe"]

var _loadout: OptionButton
var _start: OptionButton
var _starts: Array = []          ## [id, label]
var _alt: SpinBox
var _utc_h: SpinBox
var _utc_m: SpinBox
var _day: SpinBox
var _wind_dir: SpinBox
var _wind_kt: SpinBox
var _turb: OptionButton
var _date_label: Label


func _ready() -> void:
	add_theme_constant_override("separation", 12)
	add_child(MenuTheme.header("FREE FLIGHT"))
	add_child(MenuTheme.dim_label("SANDBOX SORTIE OVER THE DRAA SECTOR. STORES ARE LOADED ON THE GROUND: THE SORTIE STARTS AIRBORNE.", 12))
	var ff: Dictionary = App.settings.free_flight

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 24)
	grid.add_theme_constant_override("v_separation", 10)
	add_child(grid)

	_loadout = OptionButton.new()
	for k: String in Stores.PRESETS:
		_loadout.add_item(k.to_upper())
		_loadout.set_item_metadata(_loadout.item_count - 1, k)
		if k == String(ff.loadout):
			_loadout.select(_loadout.item_count - 1)
	_row(grid, "LOADOUT", _loadout)

	_starts = [["centre", "MAP CENTRE, HEADING NORTH"], ["town", "ORBIT OVER THE TOWN"]]
	if FileAccess.file_exists("res://data/world/villages.json"):
		var vj: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/world/villages.json"))
		for v: Dictionary in vj.get("villages", []):
			_starts.append([String(v.name), "ORBIT OVER VILLAGE " + String(v.name).get_slice("_", 1)])
	_start = OptionButton.new()
	for s: Array in _starts:
		_start.add_item(s[1])
		if s[0] == String(ff.start):
			_start.select(_start.item_count - 1)
	_row(grid, "START", _start)

	_alt = _spin(1000, 45000, 500, float(ff.alt_ft), " FT")
	_row(grid, "ALTITUDE", _alt)
	var hb := HBoxContainer.new()
	_utc_h = _spin(0, 23, 1, float(ff.utc_h), " H")
	_utc_m = _spin(0, 59, 5, float(ff.utc_m), " M")
	hb.add_child(_utc_h)
	hb.add_child(_utc_m)
	hb.add_child(MenuTheme.dim_label("UTC  (LOCAL SOLAR ~ UTC - 22 MIN)", 12))
	_row(grid, "TIME", hb)
	var hd := HBoxContainer.new()
	_day = _spin(1, 365, 1, float(ff.day), "")
	_date_label = MenuTheme.dim_label("", 12)
	_day.value_changed.connect(func(_v: float) -> void: _update_date())
	hd.add_child(_day)
	hd.add_child(_date_label)
	_row(grid, "DAY OF YEAR", hd)
	_update_date()
	var hw := HBoxContainer.new()
	_wind_dir = _spin(0, 359, 10, float(ff.wind_dir), " DEG")
	_wind_kt = _spin(0, 60, 1, float(ff.wind_kt), " KT")
	hw.add_child(_wind_dir)
	hw.add_child(_wind_kt)
	hw.add_child(MenuTheme.dim_label("FROM", 12))
	_row(grid, "WIND", hw)
	_turb = OptionButton.new()
	for k: String in TURB:
		_turb.add_item(k.to_upper())
		if k == String(ff.turb):
			_turb.select(_turb.item_count - 1)
	_row(grid, "TURBULENCE", _turb)

	var filler := Control.new()
	filler.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(filler)
	var go := Button.new()
	go.text = "LAUNCH"
	go.custom_minimum_size = Vector2(220, 48)
	go.add_theme_font_size_override("font_size", 20)
	go.add_theme_color_override("font_color", GcsStyle.GREEN)
	go.size_flags_horizontal = Control.SIZE_SHRINK_END
	go.pressed.connect(_launch)
	add_child(go)


func _row(grid: GridContainer, label: String, c: Control) -> void:
	var l := Label.new()
	l.text = label
	l.add_theme_color_override("font_color", GcsStyle.TEXT_DIM)
	l.add_theme_font_size_override("font_size", 14)
	grid.add_child(l)
	grid.add_child(c)


func _spin(lo: float, hi: float, step: float, v: float, suffix: String) -> SpinBox:
	var s := SpinBox.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = v
	s.suffix = suffix
	s.custom_minimum_size = Vector2(130, 0)
	return s


func _update_date() -> void:
	var d := int(_day.value)
	var months := [["JAN", 31], ["FEB", 28], ["MAR", 31], ["APR", 30], ["MAY", 31], ["JUN", 30], ["JUL", 31], ["AUG", 31],
		["SEP", 30], ["OCT", 31], ["NOV", 30], ["DEC", 31]]
	for mo: Array in months:
		if d <= int(mo[1]):
			_date_label.text = "%d %s" % [d, mo[0]]
			return
		d -= int(mo[1])


func values() -> Dictionary:
	return {
		"loadout": String(_loadout.get_item_metadata(_loadout.selected)),
		"start": String(_starts[_start.selected][0]),
		"alt_ft": int(_alt.value), "utc_h": int(_utc_h.value), "utc_m": int(_utc_m.value), "day": int(_day.value),
		"wind_dir": int(_wind_dir.value), "wind_kt": int(_wind_kt.value), "turb": TURB[_turb.selected],
	}


func _launch() -> void:
	var v := values()
	App.settings.free_flight = v
	App.save_settings()
	var cfg := v.duplicate()
	cfg.kind = "free"
	cfg.title = "FREE FLIGHT"
	App.start_flight(cfg)
