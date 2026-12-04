class_name EventLog
extends GcsPanel
## Mission event log (ref 5's console strip): timestamped mode changes,
## sensor actions, laser returns, cautions and console command results.

var lines: Array[String] = []
var colors: Array[Color] = []


func _init() -> void:
	title = "EVENT LOG"


func add(utc: float, msg: String, col: Color = GcsStyle.TEXT) -> void:
	for part in msg.split("\n"):
		lines.append("%s  %s" % [GcsStyle.clock(utc), part])
		colors.append(col)
	while lines.size() > 200:
		lines.remove_at(0)
		colors.remove_at(0)


func _draw_content(r: Rect2) -> void:
	subtitle = "%d" % lines.size()
	var lh := 15.0
	var n := int(r.size.y / lh)
	var start := maxi(0, lines.size() - n)
	var y := r.position.y + 11
	for i in range(start, lines.size()):
		GcsStyle.text(self, Vector2(r.position.x, y), lines[i], 11, colors[i], -1, GcsStyle.mono())
		y += lh
