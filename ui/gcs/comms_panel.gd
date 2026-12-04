class_name CommsPanel
extends GcsPanel
## Mission comms (shares the event log's slot: tabs LOG / COMMS). Real MQ-9
## crews coordinate largely by text chat; this is that window:
##   - the mission's current objectives (done / active / failed, progress);
##   - the radio traffic with OPS, INTEL and the ground controller;
##   - the crew's reply buttons (the mission's replies) and SKIP, which runs
##     time compression until the next thing happens.
## A report reply is checked against the crosshair (MissionDirector.reply).
## With a 9-line in force (close air support) the message area can show the
## card instead (9-LINE / RADIO toggle): the lines, the restrictions, the
## live attack heading against the final attack heading window, and CUE L6.
## While a BDA objective is active a form sits above the radio: the crew's
## counts (- / +), the primary target's state and SEND BDA.

var mission: MissionDirector
var on_cue: Callable                 ## GcsScreen.cue_sensor (drops a track first)
var show_card := false
var _card_seen := -1.0               ## the card's time when it last switched the view
var _wrap_cache := {}                ## "width|text" -> Array[String]


func _init() -> void:
	title = "COMMS"
	redraw_hz = 6.0


func _draw_content(r: Rect2) -> void:
	if mission == null:
		GcsStyle.text(self, r.position + Vector2(0, 16), "NO MISSION  //  FREE FLIGHT", 12, GcsStyle.TEXT_DIM)
		return
	subtitle = String(mission.mission.get("title", ""))
	var x := r.position.x
	var w := r.size.x
	var y := r.position.y + 12.0
	# Objectives.
	for ob: Array in mission.objective_lines():
		var st := String(ob[1])
		var col: Color = GcsStyle.GREEN if st == "done" else (GcsStyle.WARNING if st == "failed" else GcsStyle.TEXT)
		var mark := "[X]" if st == "done" else ("[!]" if st == "failed" else "[ ]")
		var prog := ""
		if st == "active" and (String(ob[3]) == "observe" or String(ob[3]) == "custody"):
			prog = "  %d%%" % int(clampf(float(ob[2]), 0.0, 1.0) * 100.0)
		var line := _fit("%s %s%s" % [mark, ob[0], "" if bool(ob[4]) else "  (OPT)"], w - GcsStyle.text_width(prog, 11) - 4.0, 11)
		GcsStyle.text(self, Vector2(x, y), line, 11, col)
		if prog != "":
			GcsStyle.text(self, Vector2(r.end.x, y), prog, 11, GcsStyle.GREEN, 1, GcsStyle.mono())
		y += 15.0
	draw_line(Vector2(x, y - 6.0), Vector2(r.end.x, y - 6.0), GcsStyle.LINE_DIM, 1.0)
	var card := mission.card
	if not card.is_empty():
		if float(card.t) != _card_seen:
			_card_seen = float(card.t)
			show_card = true                # a new 9-line comes up by itself
		btn(Rect2(Vector2(r.end.x - 64.0, y - 2.0), Vector2(64.0, 18.0)), "RADIO" if show_card else "9-LINE", "card")
		if show_card and card.has("cue") and on_cue.is_valid():
			btn(Rect2(Vector2(r.end.x - 134.0, y - 2.0), Vector2(64.0, 18.0)), "CUE L6", "cue")
		y += 20.0
	# Buttons along the bottom.
	var bh := 24.0
	var by := r.end.y - bh
	var bx := x
	var skip_w := 74.0
	for rep: Array in mission.replies():
		var label := String(rep[0])
		var bw := maxf(GcsStyle.text_width(label, 12) + 22.0, 56.0)
		if bx + bw > r.end.x - skip_w - 6.0:
			break
		btn(Rect2(Vector2(bx, by), Vector2(bw, bh)), label, "reply:" + String(rep[0]))
		bx += bw + 6.0
	btn(Rect2(Vector2(r.end.x - skip_w, by), Vector2(skip_w, bh)), "SKIPPING" if mission.skipping else "SKIP >>", "skip", mission.skipping,
		mission.result.is_empty())
	var lh := 14.0
	var bottom := by - 8.0
	if show_card and not card.is_empty():
		_draw_card(card, Rect2(Vector2(x, y), Vector2(w, bottom - y)))
		return
	# Battle damage assessment: the crew's counts, above the radio.
	var bo := mission.bda_active()
	if not bo.is_empty():
		y = _draw_bda(bo, x, y, w) + 6.0
	# Messages, newest at the bottom, wrapped.
	var lines: Array = []
	for i in range(mission.messages.size() - 1, -1, -1):
		var m: Dictionary = mission.messages[i]
		var from := String(m.from)
		var col2: Color = GcsStyle.TEXT_DIM if from == "R21" else GcsStyle.GREEN
		var head := "%s %s: " % [GcsStyle.clock(float(m.utc)).substr(0, 5), from]
		var wrapped := _wrap(head + String(m.text), w, 11)
		for k in range(wrapped.size() - 1, -1, -1):
			lines.append([wrapped[k], col2])
		if bottom - lines.size() * lh < y + 2.0:
			break
	var yy := bottom
	for ln: Array in lines:
		if yy - lh < y - 2.0:
			break
		GcsStyle.text(self, Vector2(x, yy), String(ln[0]), 11, ln[1], -1, GcsStyle.mono())
		yy -= lh


## The 9-line card: line number, content; remarks wrapped; then the live
## attack heading (aircraft to the crosshair, or to line 6) against the
## final attack heading window, and the readback state.
func _draw_card(card: Dictionary, r: Rect2) -> void:
	var x := r.position.x
	var y := r.position.y + 2.0
	var lh := 14.0
	GcsStyle.text(self, Vector2(x, y), "9-LINE  " + String(card.from), 11, GcsStyle.GREEN)
	y += lh + 2.0
	for ln: Array in card.lines:
		if y > r.end.y - lh * 2.0:
			break
		GcsStyle.text(self, Vector2(x, y), String(ln[0]), 11, GcsStyle.TEXT_DIM, -1, GcsStyle.mono())
		GcsStyle.text(self, Vector2(x + 34.0, y), _fit(String(ln[1]), r.size.x - 34.0, 11), 11, GcsStyle.TEXT, -1, GcsStyle.mono())
		y += lh
	for wl: String in _wrap("RMK " + String(card.get("remarks", "")), r.size.x, 11):
		if y > r.end.y - lh:
			break
		GcsStyle.text(self, Vector2(x, y), wl, 11, GcsStyle.CAUTION, -1, GcsStyle.mono())
		y += lh
	var aim: Vector3 = mission.sensor.get("hit") if mission.sensor else Vector3.INF
	if not aim.is_finite():
		aim = mission.card_point()
	var ah := mission.attack_heading(aim)
	var status := "READBACK DONE" if bool(card.read) else "READBACK DUE"
	if ah >= 0.0 and card.has("fah"):
		var inside := mission.in_fah(ah)
		var s := "ATK %03d  %s" % [roundi(ah), "IN FAH" if inside else "OUT OF FAH"]
		GcsStyle.text(self, Vector2(x, r.end.y), s, 11, GcsStyle.GREEN if inside else GcsStyle.CAUTION, -1, GcsStyle.mono())
	GcsStyle.text(self, Vector2(r.end.x, r.end.y), status, 11, GcsStyle.GREEN if bool(card.read) else GcsStyle.CAUTION, 1, GcsStyle.mono())


## The BDA form: three counts with - / +, the primary target's state (when
## the objective names one) and SEND BDA. Returns the y below it.
func _draw_bda(o: Dictionary, x: float, y: float, w: float) -> float:
	var f := mission.bda_form
	GcsStyle.text(self, Vector2(x, y + 2.0), "BDA", 11, GcsStyle.GREEN)
	y += 8.0
	for row: Array in [["structures", "STRUCTURES DESTROYED"], ["vehicles", "VEHICLES DESTROYED"], ["persons", "PERSONS DOWN"]]:
		var key := String(row[0])
		GcsStyle.text(self, Vector2(x, y + 13.0), String(row[1]), 11, GcsStyle.TEXT)
		var bx := x + w - 86.0
		btn(Rect2(Vector2(bx, y), Vector2(22.0, 18.0)), "-", "bda-:" + key, false, int(f[key]) > 0)
		GcsStyle.text(self, Vector2(bx + 43.0, y + 13.0), str(int(f[key])), 12, GcsStyle.GREEN, 0, GcsStyle.mono())
		btn(Rect2(Vector2(bx + 64.0, y), Vector2(22.0, 18.0)), "+", "bda+:" + key)
		y += 21.0
	if o.has("target"):
		GcsStyle.text(self, Vector2(x, y + 13.0), "PRIMARY TARGET", 11, GcsStyle.TEXT)
		var dest := bool(f.destroyed)
		btn(Rect2(Vector2(x + w - 86.0, y), Vector2(86.0, 18.0)), "DESTROYED" if dest else "INTACT", "bda:tgt", dest)
		y += 21.0
	btn(Rect2(Vector2(x + w - 86.0, y), Vector2(86.0, 20.0)), "SEND BDA", "bda:send")
	y += 24.0
	draw_line(Vector2(x, y), Vector2(x + w, y), GcsStyle.LINE_DIM, 1.0)
	return y + 6.0


func _on_button(id: String) -> void:
	if mission == null:
		return
	if id.begins_with("bda"):
		var f := mission.bda_form
		if id.begins_with("bda+:"):
			f[id.trim_prefix("bda+:")] = mini(int(f[id.trim_prefix("bda+:")]) + 1, 99)
		elif id.begins_with("bda-:"):
			f[id.trim_prefix("bda-:")] = maxi(int(f[id.trim_prefix("bda-:")]) - 1, 0)
		elif id == "bda:tgt":
			f.destroyed = not bool(f.destroyed)
		elif id == "bda:send":
			mission.send_bda()
		queue_redraw()
		return
	if id == "card":
		show_card = not show_card
	elif id == "cue":
		var p := mission.card_point()
		if p.is_finite() and on_cue.is_valid():
			on_cue.call(p)
	elif id == "skip":
		mission.skip()
	elif id.begins_with("reply:"):
		mission.reply(id.trim_prefix("reply:"))
	queue_redraw()


## Word wrap in the mono font (cached: the text never changes once sent).
func _wrap(s: String, w: float, size: int) -> Array:
	var key := "%d|%s" % [int(w), s]
	if _wrap_cache.has(key):
		return _wrap_cache[key]
	var out: Array = []
	var cur := ""
	for word in s.split(" "):
		var cand := word if cur == "" else cur + " " + word
		if cur != "" and GcsStyle.text_width(cand, size, GcsStyle.mono()) > w:
			out.append(cur)
			cur = "    " + word
		else:
			cur = cand
	if cur != "":
		out.append(cur)
	_wrap_cache[key] = out
	return out


func _fit(s: String, w: float, size: int) -> String:
	if GcsStyle.text_width(s, size) <= w:
		return s
	while s.length() > 4 and GcsStyle.text_width(s + "...", size) > w:
		s = s.substr(0, s.length() - 1)
	return s + "..."
