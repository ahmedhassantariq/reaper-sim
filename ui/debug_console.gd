class_name DebugConsole
extends PanelContainer
## Backtick (`) opens a one-line command console. The scene controller
## connects command_entered and prints replies with log_line().

signal command_entered(text: String)

const MAX_LINES := 10

var _input: LineEdit
var _log: Label
var _lines: PackedStringArray = []
var _history: PackedStringArray = []
var _history_pos := 0


func _ready() -> void:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.02, 0.03, 0.04, 0.85)
	style.border_color = Color(0.3, 0.55, 0.5, 0.6)
	style.set_border_width_all(1)
	style.set_content_margin_all(8)
	add_theme_stylebox_override("panel", style)
	var vb := VBoxContainer.new()
	add_child(vb)
	_log = Label.new()
	_log.add_theme_font_override("font", UiFonts.mono())
	_log.add_theme_font_size_override("font_size", 13)
	_log.add_theme_color_override("font_color", Color(0.75, 0.95, 0.85))
	vb.add_child(_log)
	_input = LineEdit.new()
	_input.placeholder_text = "type 'help' and press Enter"
	_input.add_theme_font_override("font", UiFonts.mono())
	_input.text_submitted.connect(_on_submit)
	_input.gui_input.connect(_on_input_key)
	vb.add_child(_input)
	visible = false


func toggle() -> void:
	visible = not visible
	if visible:
		_input.clear()
		_input.grab_focus()
	else:
		_input.release_focus()


func is_open() -> bool:
	return visible


func log_line(text: String) -> void:
	for line in text.split("\n"):
		_lines.append(line)
	while _lines.size() > MAX_LINES:
		_lines.remove_at(0)
	_log.text = "\n".join(_lines)


func _on_submit(text: String) -> void:
	_input.clear()
	var t := text.strip_edges().trim_prefix("`")
	if t.is_empty():
		return
	_history.append(t)
	_history_pos = _history.size()
	log_line("> " + t)
	command_entered.emit(t)


func _on_input_key(event: InputEvent) -> void:
	if not (event is InputEventKey and event.pressed):
		return
	var k := (event as InputEventKey).physical_keycode
	if k == KEY_QUOTELEFT or k == KEY_ESCAPE:
		toggle()
		_input.accept_event()
	elif k == KEY_UP and not _history.is_empty():
		_history_pos = maxi(_history_pos - 1, 0)
		_input.text = _history[_history_pos]
		_input.caret_column = _input.text.length()
		_input.accept_event()
	elif k == KEY_DOWN and not _history.is_empty():
		_history_pos = mini(_history_pos + 1, _history.size())
		_input.text = _history[_history_pos] if _history_pos < _history.size() else ""
		_input.caret_column = _input.text.length()
		_input.accept_event()
