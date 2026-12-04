class_name TelemetryGraphs
extends Control
## Rolling strip charts for tuning the flight model (F3 to toggle).
## Samples a telemetry Dictionary at 10 Hz and shows the last 60 s.

const SAMPLE_HZ := 10.0
const WINDOW_S := 60.0
const CHANNELS := [
	{"key": "alt_ft", "label": "ALT ft", "min_span": 200.0},
	{"key": "vs_fpm", "label": "VS fpm", "min_span": 400.0},
	{"key": "ias_kt", "label": "IAS kt", "min_span": 10.0},
	{"key": "pitch_deg", "label": "PITCH deg", "min_span": 4.0},
	{"key": "bank_deg", "label": "BANK deg", "min_span": 6.0},
	{"key": "aoa_deg", "label": "AOA deg", "min_span": 4.0},
	{"key": "g", "label": "LOAD g", "min_span": 0.3},
	{"key": "thr_pct", "label": "THR %", "min_span": 10.0},
]

var source: Callable          ## returns the telemetry Dictionary
var _buffers: Array[PackedFloat32Array] = []
var _accum := 0.0
var _font: Font


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_font = ThemeDB.fallback_font
	for _c in CHANNELS:
		_buffers.append(PackedFloat32Array())


func _process(delta: float) -> void:
	if not visible or not source.is_valid():
		return
	_accum += delta
	if _accum < 1.0 / SAMPLE_HZ:
		return
	_accum = 0.0
	var t: Dictionary = source.call()
	var cap := int(SAMPLE_HZ * WINDOW_S)
	for i in CHANNELS.size():
		var buf := _buffers[i]
		buf.append(float(t.get(CHANNELS[i].key, 0.0)))
		if buf.size() > cap:
			buf = buf.slice(buf.size() - cap)
		_buffers[i] = buf
	queue_redraw()


func clear() -> void:
	for i in _buffers.size():
		_buffers[i] = PackedFloat32Array()


func _draw() -> void:
	var n := CHANNELS.size()
	var gap := 6.0
	var h := (size.y - gap * (n - 1)) / n
	var cap := SAMPLE_HZ * WINDOW_S
	for i in n:
		var top := i * (h + gap)
		var rect := Rect2(0, top, size.x, h)
		draw_rect(rect, Color(0.02, 0.04, 0.05, 0.72))
		draw_rect(rect, Color(0.3, 0.55, 0.5, 0.35), false, 1.0)
		var buf := _buffers[i]
		if buf.size() < 2:
			continue
		var lo := INF
		var hi := -INF
		for v in buf:
			lo = minf(lo, v)
			hi = maxf(hi, v)
		var span := maxf(hi - lo, float(CHANNELS[i].min_span))
		var mid := (hi + lo) * 0.5
		lo = mid - span * 0.55
		hi = mid + span * 0.55
		var pts := PackedVector2Array()
		var x0 := size.x - (buf.size() - 1) / cap * size.x
		for k in buf.size():
			var x := x0 + k / cap * size.x
			var y := top + h - (buf[k] - lo) / (hi - lo) * h
			pts.append(Vector2(x, y))
		draw_polyline(pts, Color(0.55, 1.0, 0.75), 1.5, true)
		var label := "%s  %.1f   [%.1f .. %.1f]" % [CHANNELS[i].label, buf[buf.size() - 1], lo, hi]
		draw_string(_font, Vector2(6, top + 14), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 12, Color(0.8, 0.95, 0.9))
