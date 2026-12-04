class_name SensorPanel
extends GcsPanel
## Sensor operator's control strip under the video, four columns:
##   FIELD OF VIEW   steps and zoom
##   POINTING        GEO stare / RATE, imaging channel (DTV LLTV IR FUSE)
##   IMAGE           polarity or colour, automatic / manual gain, level,
##                   NUC (IR recalibration), fusion weight
##   LASER           rangefinder, designator (code, on/off) and readouts


func _init() -> void:
	title = "SENSOR  MTS"


func _draw_content(r: Rect2) -> void:
	var t: SensorTurret = gcs.turret
	if t == null:
		return
	subtitle = "GIMBAL LIMIT" if t.at_limit else "STAB ON"
	var gap := 12.0
	var col_w := (r.size.x - gap * 3.0) / 4.0
	var x0 := r.position.x
	var y := r.position.y
	var bh := 24.0
	var half := (col_w - 6.0) * 0.5

	# Column 1: FOV steps (2 x 2) and zoom readout.
	GcsStyle.text(self, Vector2(x0, y + 10), "FIELD OF VIEW", 10, GcsStyle.TEXT_DIM)
	for i in SensorTurret.FOV_STEPS.size():
		var s: Dictionary = SensorTurret.FOV_STEPS[i]
		var br := Rect2(Vector2(x0 + (i % 2) * (half + 6), y + 16 + (i / 2) * 30), Vector2(half, bh))
		btn(br, "%s %s°" % [s.name, _fmt_deg(s.deg)], "fov%d" % i, t.fov_index == i)
	GcsStyle.text(self, Vector2(x0, y + 94), "ZOOM %5.2f°" % t.fov_deg, 11, GcsStyle.GREEN, -1, GcsStyle.mono())
	GcsStyle.text(self, Vector2(x0, y + 110), "WHEEL / Z X · DRAG SLEW", 10, GcsStyle.TEXT_DIM)

	# Column 2: pointing mode and channel.
	var x1 := x0 + col_w + gap
	GcsStyle.text(self, Vector2(x1, y + 10), "POINTING", 10, GcsStyle.TEXT_DIM)
	btn(Rect2(Vector2(x1, y + 16), Vector2(half, bh)), "GEO STARE", "geo", t.mode == SensorTurret.Mode.GEO)
	btn(Rect2(Vector2(x1 + half + 6, y + 16), Vector2(half, bh)), "RATE", "rate", t.mode == SensorTurret.Mode.RATE)
	GcsStyle.text(self, Vector2(x1, y + 56), "CHANNEL   I", 10, GcsStyle.TEXT_DIM)
	var qw := (col_w - 3.0 * 4.0) / 4.0
	for i in SensorTurret.CHANNEL_NAMES.size():
		btn(Rect2(Vector2(x1 + i * (qw + 4.0), y + 62), Vector2(qw, bh)), SensorTurret.CHANNEL_NAMES[i], "ch%d" % i, int(t.channel) == i)
	var tk: SensorTracker = gcs.tracker
	btn(Rect2(Vector2(x1, y + 92), Vector2(half, bh)), "TRACK  V" if not (tk and tk.active()) else "DROP  V", "track", tk != null and tk.active())
	var tinfo := "DBL-CLICK STARE"
	if tk and tk.active():
		tinfo = "T%d %s" % [tk.number, tk.state]
	GcsStyle.text(self, Vector2(x1 + half + 10, y + 108), tinfo, 10, GcsStyle.GREEN if tk and tk.active() else GcsStyle.TEXT_DIM)

	# Column 3: image controls (what applies depends on the channel).
	var x2 := x1 + col_w + gap
	var ch := t.channel
	var is_ir := ch == SensorTurret.Channel.IR or ch == SensorTurret.Channel.FUSE
	GcsStyle.text(self, Vector2(x2, y + 10), "IMAGE", 10, GcsStyle.TEXT_DIM)
	if ch == SensorTurret.Channel.DTV:
		btn(Rect2(Vector2(x2, y + 16), Vector2(half, bh)), "MONO", "mono", not t.dtv_color)
		btn(Rect2(Vector2(x2 + half + 6, y + 16), Vector2(half, bh)), "COLOR", "color", t.dtv_color)
	else:
		btn(Rect2(Vector2(x2, y + 16), Vector2(half, bh)), "WHT HOT", "wht", t.ir_white_hot, is_ir)
		btn(Rect2(Vector2(x2 + half + 6, y + 16), Vector2(half, bh)), "BLK HOT", "blk", not t.ir_white_hot, is_ir)
	var third := (col_w - 8.0) / 3.0
	var gain_ok := ch != SensorTurret.Channel.DTV
	btn(Rect2(Vector2(x2, y + 46), Vector2(third, bh)), "AGC" if t.gain_auto else "MAN", "agc", t.gain_auto, gain_ok)
	btn(Rect2(Vector2(x2 + third + 4, y + 46), Vector2(third, bh)), "GAIN -", "gain-", false, gain_ok)
	btn(Rect2(Vector2(x2 + 2 * (third + 4), y + 46), Vector2(third, bh)), "GAIN +", "gain+", false, gain_ok)
	btn(Rect2(Vector2(x2, y + 76), Vector2(third, bh)), "NUC", "nuc", gcs.video.nuc_freeze > 0.0, is_ir)
	if ch == SensorTurret.Channel.FUSE:
		btn(Rect2(Vector2(x2 + third + 4, y + 76), Vector2(third, bh)), "IR -", "fuse-")
		btn(Rect2(Vector2(x2 + 2 * (third + 4), y + 76), Vector2(third, bh)), "IR +", "fuse+")
	else:
		btn(Rect2(Vector2(x2 + third + 4, y + 76), Vector2(third, bh)), "LVL -", "lvl-", false, gain_ok and not t.gain_auto)
		btn(Rect2(Vector2(x2 + 2 * (third + 4), y + 76), Vector2(third, bh)), "LVL +", "lvl+", false, gain_ok and not t.gain_auto)
	var info := ""
	match ch:
		SensorTurret.Channel.LLTV: info = "INTENSIFIER X%d" % roundi(gcs.video.ll_gain)
		SensorTurret.Channel.IR, SensorTurret.Channel.FUSE:
			var a: AutoGain = gcs.video.ir_agc
			info = "SPAN %+.0f..%+.0f°C" % [ThermalController.value_to_c(a.low), ThermalController.value_to_c(a.high)]
		_: info = "EXPOSURE AUTO"
	GcsStyle.text(self, Vector2(x2, y + 116), info, 10, GcsStyle.GREEN, -1, GcsStyle.mono())

	# Column 4: laser rangefinder / designator and gimbal readouts.
	var x3 := x2 + col_w + gap
	GcsStyle.text(self, Vector2(x3, y + 10), "LASER", 10, GcsStyle.TEXT_DIM)
	btn(Rect2(Vector2(x3, y + 16), Vector2(half, bh)), "RANGE  L", "laser", t.lasing() and not t.designating, t.hit.is_finite())
	btn(Rect2(Vector2(x3 + half + 6, y + 16), Vector2(half, bh)), "LASE  K", "lase", t.designating, t.lase_cool <= 0.0)
	btn(Rect2(Vector2(x3, y + 46), Vector2(half, bh)), "CODE %d" % t.laser_code, "code", false, not t.designating)
	var ld := "COOL %dS" % ceili(t.lase_cool) if t.lase_cool > 0.0 else ("ON %02dS" % ceili(SensorTurret.LASE_LIMIT_S - t.lase_elapsed) if t.designating else "SAFE")
	GcsStyle.text(self, Vector2(x3 + half + 10, y + 63), "LD " + ld, 11, GcsStyle.CAUTION if t.lase_cool > 0.0 else GcsStyle.GREEN, -1, GcsStyle.mono())
	var lrf := "%5.0f" % t.laser_range if t.laser_range > 0.0 else " ----"
	var slant_txt := "%5.0f" % t.slant if t.hit.is_finite() else " ----"
	GcsStyle.text(self, Vector2(x3, y + 92), "AZ %+6.1f°  EL %+6.1f°" % [t.az_deg, t.el_deg], 11, GcsStyle.CAUTION if t.at_limit else GcsStyle.GREEN, -1, GcsStyle.mono())
	GcsStyle.text(self, Vector2(x3, y + 110), "SLANT %s  LRF %s M" % [slant_txt, lrf], 11, GcsStyle.GREEN, -1, GcsStyle.mono())


static func _fmt_deg(d: float) -> String:
	return "%.1f" % d if d < 10.0 else "%d" % roundi(d)


func _on_button(id: String) -> void:
	var t: SensorTurret = gcs.turret
	if id.begins_with("fov"):
		var step := int(id.substr(3))
		gcs.uplink(func() -> void:
			t.set_fov_step(step)
			gcs.log_event("SENSOR  FOV %s" % t.fov_name()))
		return
	if id.begins_with("ch"):
		gcs.set_channel(int(id.substr(2)))
		return
	match id:
		"track":
			gcs.toggle_track()
		"geo":
			gcs.uplink(func() -> void:
				t.set_mode(SensorTurret.Mode.GEO)
				gcs.log_event("SENSOR  GEO STARE"))
		"rate":
			gcs.uplink(func() -> void:
				t.set_mode(SensorTurret.Mode.RATE)
				gcs.log_event("SENSOR  RATE"))
		"laser":
			gcs.fire_laser()
		"lase":
			gcs.uplink(func() -> void: gcs.log_event(t.set_designate(not t.designating), GcsStyle.GREEN))
		"code":
			t.next_laser_code()
		"mono", "color":
			t.dtv_color = id == "color"
		"wht", "blk":
			t.ir_white_hot = id == "wht"
			gcs.log_event("SENSOR  IR " + ("WHITE" if t.ir_white_hot else "BLACK") + " HOT")
		"agc":
			t.gain_auto = not t.gain_auto
			t.man_gain = 1.0
			t.man_level = 0.0
		"gain+", "gain-":
			t.gain_auto = false
			t.man_gain = clampf(t.man_gain * (1.25 if id == "gain+" else 0.8), 0.2, 8.0)
		"lvl+", "lvl-":
			t.man_level = clampf(t.man_level + (0.05 if id == "lvl+" else -0.05), -0.5, 0.5)
		"fuse+", "fuse-":
			t.fuse_weight = clampf(t.fuse_weight + (0.1 if id == "fuse+" else -0.1), 0.1, 0.9)
		"nuc":
			gcs.video.start_nuc()
			gcs.log_event("SENSOR  NUC")
