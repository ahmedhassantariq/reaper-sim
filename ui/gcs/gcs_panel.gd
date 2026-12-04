class_name GcsPanel
extends Control
## Base for dashboard panels: draws the reference-style frame and gives
## subclasses immediate-mode buttons. A subclass implements _draw_content(r)
## and calls btn(...) while drawing; clicks come back through _on_button(id).
## Immediate mode keeps every panel one readable _draw function, and the
## layout follows the panel size, so the dashboard scales with the window.

var gcs: Node            ## GcsScreen
var title := ""
var subtitle := ""
var _buttons: Array = []  # [Rect2, id, enabled]
## Page tabs in the header, [[label, page], ...]: panels sharing one screen
## slot (the pilot's AUTOPILOT / STORES pages). Clicking calls
## gcs.show_page(page); `page` is this panel's own page name.
var tabs: Array = []
var page := ""
var _hover := Vector2(-1, -1)
## Draw-time profiling (tools/capture_tour.gd --tour=baseperf): name ->
## [calls, total ms, worst ms]. Off unless a profiling run switches it on.
static var profiling := false
static var prof := {}


static func prof_add(key: String, t0: int) -> void:
	var ms := (Time.get_ticks_usec() - t0) / 1000.0
	var e: Array = prof.get(key, [0, 0.0, 0.0])
	e[0] = int(e[0]) + 1
	e[1] = float(e[1]) + ms
	e[2] = maxf(float(e[2]), ms)
	prof[key] = e


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_exited.connect(func() -> void: _hover = Vector2(-1, -1))


## Redraw rate. Status panels on a real GCS refresh at a few to ~20 Hz, and
## redrawing every panel every frame cost ~11 ms of GDScript per frame
## (measured, 1080p). The sensor video's HUD is not a GcsPanel and still
## redraws every frame. Mouse input forces an immediate redraw.
var redraw_hz := 15.0
var _since := randf()   # random phase so panels don't all redraw on one frame
## At most one panel redraws per frame (performance pass): a panel redraw is
## 1.7-2.5 ms of GDScript, and two or three landing on the same frame were
## the GCS's frame spikes. A panel that is due waits for a free frame; with
## 7 panels at 10-15 Hz and 120+ fps there are free frames to spare.
static var _redraw_frame := -1


func _process(delta: float) -> void:
	_since += delta * redraw_hz
	if _since >= 1.0:
		var f := Engine.get_process_frames()
		if f != _redraw_frame:
			_redraw_frame = f
			_since = fmod(_since, 1.0)
			queue_redraw()


func _draw() -> void:
	var t0 := Time.get_ticks_usec()
	_draw_panel()
	if profiling:
		prof_add(title if title != "" else name, t0)


func _draw_panel() -> void:
	_buttons.clear()
	var inner := GcsStyle.panel(self, Rect2(Vector2.ZERO, size), title, subtitle)
	if tabs.size() > 0:
		var x := 18.0 + GcsStyle.text_width(title, 13)
		for t: Array in tabs:
			var r := Rect2(Vector2(x, 3), Vector2(52, 17))
			var on: bool = t[1] == page
			draw_rect(r, Color(GcsStyle.ACCENT, 0.18) if on else GcsStyle.PANEL)
			draw_rect(r, GcsStyle.ACCENT if on else GcsStyle.LINE, false, 1.0)
			GcsStyle.text(self, Vector2(r.get_center().x, r.end.y - 4), t[0], 10, GcsStyle.ACCENT if on else GcsStyle.TEXT_DIM, 0)
			_buttons.append([r, "tab:" + String(t[1]), true])
			x += 56.0
	_draw_content(inner)


func _draw_content(_r: Rect2) -> void:
	pass


func _on_button(_id: String) -> void:
	pass


## Draw a button and register it for clicks.
func btn(r: Rect2, label: String, id: String, active: bool = false, enabled: bool = true) -> void:
	GcsStyle.button(self, r, label, active, enabled, r.has_point(_hover))
	_buttons.append([r, id, enabled])


func _gui_input(event: InputEvent) -> void:
	_handle_buttons(event)


## Hover tracking and button clicks. Returns true if a button consumed the
## event, so subclasses with their own mouse handling (the map) can skip it.
## (Viewport.is_input_handled() is not a reliable signal for this: it reports
## on whatever event the viewport last processed.)
func _handle_buttons(event: InputEvent) -> bool:
	if event is InputEventMouseMotion or event is InputEventMouseButton:
		queue_redraw()
	if event is InputEventMouseMotion:
		_hover = (event as InputEventMouseMotion).position
	elif event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			for b: Array in _buttons:
				if (b[0] as Rect2).has_point(mb.position) and b[2]:
					if String(b[1]).begins_with("tab:"):
						gcs.show_page(String(b[1]).trim_prefix("tab:"))
					else:
						_on_button(b[1])
					accept_event()
					return true
	return false
