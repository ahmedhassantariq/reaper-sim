class_name SensorVideo
extends Control
## The sensor operator's main display: the turret camera's video with the
## standard symbology burned in (layout after ref 3):
##   top-left    UTC and sensor modes        top-right   aircraft position, HAT
##   top tape    line-of-sight bearing (T)   left scale  gimbal elevation
##   right scale aircraft altitude (ft MSL)  bottom tape aircraft heading
##   bottom-left FOV / polarity / focus      bottom-right target block (TGT)
##   centre      crosshair, track brackets
## Mouse: drag = slew, wheel = zoom, double-click = stare at that point.
##
## Channels (SensorTurret.Channel). Two cameras look through the same ball:
##   EO viewport  - the normal render (DTV, LLTV, and FUSE's TV half)
##   IR viewport  - same World3D, a camera whose cull mask lacks layer 20, so
##                  every world material outputs temperature (render/ir.gdshaderinc).
##                  HDR (float) target at a 512-line detector-like resolution.
## Only the viewports the channel needs are rendered. A tiny readback of the
## active source feeds the automatic gain (sim/auto_gain.gd) 4 times a second.

## The App autoload, looked up rather than named: autoload names don't
## exist when scripts compile under --script (headless tests).
@onready var App: Node = get_tree().root.get_node("App")
var gcs: Node                    ## GcsScreen: supplies aircraft, turret, world, utc()
var viewport := SubViewport.new()
var camera := Camera3D.new()
var video := TextureRect.new()
var hud := Control.new()
var _dragging := false
var _drag_moved := 0.0

const IR_LINES := 512             ## IR detector-like vertical resolution (estimate: 640 x 512 class)
const AGC_PERIOD := 0.25
const NUC_EVERY_S := 240.0        ## automatic non-uniformity correction interval (estimate)
const NUC_FREEZE_S := 0.4
var ir_viewport := SubViewport.new()
var ir_camera := Camera3D.new()
var _agc_ir_vp := SubViewport.new()
var _agc_eo_vp := SubViewport.new()
var ir_agc := AutoGain.new()
var ll_agc := AutoGain.new()
var ll_gain := 1.0
## LLTV: the intensifier's gain is the sensor camera's exposure multiplier,
## applied before tone mapping (scene-referred), as a real tube amplifies
## photons before anything is displayed.
var _ll_attr := CameraAttributesPractical.new()
var _agc_t := 0.0
var _nuc_t := 0.0
var nuc_freeze := 0.0             ## > 0 while the IR picture is frozen for a NUC
var ir_center_c := 0.0            ## temperature under the crosshair (C), for the HUD


func _ready() -> void:
	clip_contents = true
	mouse_filter = Control.MOUSE_FILTER_STOP
	viewport.name = "SensorViewport"
	viewport.size = Vector2i(1024, 768)
	viewport.msaa_3d = Viewport.MSAA_2X
	viewport.use_hdr_2d = true    # linear float: night scenes survive for the LLTV (eo_video.gdshader)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	viewport.physics_object_picking = false
	camera.name = "SensorCamera"
	viewport.add_child(camera)
	add_child(viewport)
	camera.current = true

	# IR camera: a twin of the sensor camera (transform copied every frame
	# just before drawing), own Environment from the ThermalController.
	ir_viewport.name = "IrViewport"
	ir_viewport.use_hdr_2d = true
	ir_viewport.msaa_3d = Viewport.MSAA_2X
	ir_viewport.size = Vector2i(682, IR_LINES)
	ir_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	ir_camera.name = "IrCamera"
	ir_camera.cull_mask = 0xFFFFF & ~(1 << 19)   # no layer 20 => thermal (render/ir.gdshaderinc)
	if gcs.thermal:
		ir_camera.environment = gcs.thermal.env
	ir_viewport.add_child(ir_camera)
	add_child(ir_viewport)
	ir_camera.current = true
	for pair: Array in [[_agc_ir_vp, ir_viewport, true, "AgcIr"], [_agc_eo_vp, viewport, true, "AgcEo"]]:
		var vp: SubViewport = pair[0]
		vp.name = pair[3]
		vp.size = Vector2i(64, 48)
		vp.use_hdr_2d = pair[2]
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var tr := TextureRect.new()
		tr.texture = (pair[1] as SubViewport).get_texture()
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_SCALE
		tr.size = Vector2(64, 48)
		vp.add_child(tr)
		add_child(vp)
	RenderingServer.frame_pre_draw.connect(_sync_ir_camera)

	# The frame as the aircraft sends it: processed video with the symbology
	# burned in (as on the real ball), in its own 8-bit viewport at the
	# display size. With the link model on it goes through the delay ring
	# (datalink encode, see below); off, it is shown as it is.
	air_vp.name = "AirFrame"
	air_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	air_vp.transparent_bg = false
	add_child(air_vp)
	air_video.texture = viewport.get_texture()
	air_video.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	air_video.stretch_mode = TextureRect.STRETCH_SCALE
	air_video.set_anchors_preset(Control.PRESET_FULL_RECT)
	air_video.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var mat := ShaderMaterial.new()
	mat.shader = load("res://ui/gcs/eo_video.gdshader")
	mat.set_shader_parameter("ir_tex", ir_viewport.get_texture())
	air_video.material = mat
	air_vp.add_child(air_video)
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.draw.connect(_draw_hud)
	air_vp.add_child(hud)

	video.texture = air_vp.get_texture()
	video.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	video.stretch_mode = TextureRect.STRETCH_SCALE
	video.set_anchors_preset(Control.PRESET_FULL_RECT)
	video.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(video)
	resized.connect(_on_resized)


func _on_resized() -> void:
	# Render at the displayed size (capped) so symbology and video share pixels.
	var s := size.min(Vector2(1600, 1200))
	viewport.size = Vector2i(maxi(int(s.x), 64), maxi(int(s.y), 64))
	# Same aspect as the display, IR_LINES tall, so both cameras frame alike.
	ir_viewport.size = Vector2i(maxi(int(IR_LINES * size.x / maxf(size.y, 1.0)), 64), IR_LINES)
	air_vp.size = Vector2i(maxi(int(size.x), 64), maxi(int(size.y), 64))
	for sl: Dictionary in _slots:
		(sl.vp as SubViewport).size = air_vp.size
		sl.stamp = -INF          # contents no longer match the new size
	_head = -1


# ------------------------------------------------------------ datalink ----
# Delay ring: every 1/30 s (the downlink frame rate) the air frame is encoded
# (datalink_encode.gdshader: block quantisation, skipped and corrupt
# macroblocks) into the next slot, stamped with the link clock and the camera
# it was taken with. The display shows the newest slot at least one delay old;
# during a dropout nothing is captured, so the picture freezes.

const RING := 32                  ## 32 frames at 30 Hz = 1.07 s > SATCOM delay + jitter
var air_vp := SubViewport.new()
var air_video := TextureRect.new()
var _slots: Array = []            ## {vp, mat, stamp, xf, fov}
var _head := -1
var _cap_real := 0.0
var _last_cap_xf := Transform3D()
var _last_cap_fov := 0.0
var _last_cap_hit := Vector3.INF
var _shown := -1                  ## slot on screen (-1 = the live air frame)
var _enc_seed := 0.0
var link_quality := 1.0           ## last encoder quality (top bar)


func _link() -> DataLink:
	return gcs.link if gcs and "link" in gcs else null


func _make_slots() -> void:
	var enc: Shader = load("res://ui/gcs/datalink_encode.gdshader")
	for i in RING:
		var vp := SubViewport.new()
		vp.name = "LinkSlot%d" % i
		vp.size = air_vp.size
		vp.transparent_bg = false
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
		var tr := TextureRect.new()
		tr.texture = air_vp.get_texture()
		tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		tr.stretch_mode = TextureRect.STRETCH_SCALE
		tr.set_anchors_preset(Control.PRESET_FULL_RECT)
		var m := ShaderMaterial.new()
		m.shader = enc
		tr.material = m
		vp.add_child(tr)
		add_child(vp)
		_slots.append({"vp": vp, "mat": m, "stamp": -INF, "xf": Transform3D(), "fov": 6.0})
	for i in RING:
		(_slots[i].mat as ShaderMaterial).set_shader_parameter("prev_tex", (_slots[(i + RING - 1) % RING].vp as SubViewport).get_texture())


## Capture and display, once per frame.
func _update_link() -> void:
	var lk := _link()
	if lk == null or not lk.active():
		if _shown != -1:
			_shown = -1
			video.texture = air_vp.get_texture()
		return
	if _slots.is_empty():
		_make_slots()
	var now_r := Time.get_ticks_usec() / 1e6
	if now_r - _cap_real >= 1.0 / DataLink.FRAME_HZ - 0.002 and lk.up():
		_cap_real = now_r
		# Image motion since the last captured frame, in display pixels:
		# where the previous frame's centre ground point lands now (a GEO
		# stare orbit turns the line of sight, but the picture stays put),
		# the picture's roll about its centre, and the edge movement of a zoom.
		var xf := camera.global_transform
		var fov := maxf(gcs.turret.fov_deg, 0.05)
		var motion := 0.0
		if _last_cap_fov > 0.0:
			var rad_px := size.y / deg_to_rad(fov)
			if _last_cap_hit.is_finite():
				var to := (_last_cap_hit - xf.origin).normalized()
				motion = rad_to_deg((-xf.basis.z).angle_to(to)) / fov * size.y
			else:
				motion = rad_to_deg((-xf.basis.z).angle_to(-_last_cap_xf.basis.z)) / fov * size.y
			var roll := xf.basis.x.signed_angle_to(_last_cap_xf.basis.x, -xf.basis.z)
			motion += absf(roll) * size.y * 0.5 + absf(log(fov / _last_cap_fov)) * size.y * 0.5
			motion = minf(motion, rad_px)
		_last_cap_xf = xf
		_last_cap_fov = fov
		_last_cap_hit = gcs.turret.hit
		var e := lk.encode(motion, size.y)
		link_quality = float(e.q)
		var prev := _head
		_head = (_head + 1) % RING
		var sl: Dictionary = _slots[_head]
		var m: ShaderMaterial = sl.mat
		_enc_seed = fmod(_enc_seed + 17.31, 997.0)
		m.set_shader_parameter("q", float(e.q))
		m.set_shader_parameter("stale", float(e.stale))
		m.set_shader_parameter("broken", float(e.broken))
		m.set_shader_parameter("seed", _enc_seed)
		m.set_shader_parameter("first", prev < 0 or not is_finite(float(_slots[prev].stamp)))
		(sl.vp as SubViewport).render_target_update_mode = SubViewport.UPDATE_ONCE
		sl.stamp = lk.time
		sl.xf = xf
		sl.fov = fov
	# Newest frame at least one delay old.
	var due := lk.time - lk.delay()
	var pick := -1
	if _head >= 0:
		for k in RING:
			var i := (_head - k + RING) % RING
			var st: float = _slots[i].stamp
			if not is_finite(st):
				break
			if st <= due:
				pick = i
				break
	if pick >= 0 and pick != _shown:
		_shown = pick
		video.texture = (_slots[pick].vp as SubViewport).get_texture()
	elif pick < 0 and _shown != -2:
		_shown = -2                     # nothing old enough yet: no picture
		video.texture = null


## The camera the frame on screen was taken with: [transform, vertical FOV deg].
func shown_camera() -> Array:
	if _shown >= 0:
		return [_slots[_shown].xf, float(_slots[_shown].fov)]
	return [camera.global_transform, gcs.turret.fov_deg if gcs.turret else camera.fov]


func _exit_tree() -> void:
	if RenderingServer.frame_pre_draw.is_connected(_sync_ir_camera):
		RenderingServer.frame_pre_draw.disconnect(_sync_ir_camera)


## Copy the sensor camera into the IR camera after every _process (the
## turret moves the camera in its own _process), right before rendering.
func _sync_ir_camera() -> void:
	ir_camera.global_transform = camera.global_transform
	ir_camera.projection = camera.projection
	ir_camera.fov = camera.fov
	ir_camera.size = camera.size
	ir_camera.frustum_offset = camera.frustum_offset
	ir_camera.near = camera.near
	ir_camera.far = camera.far
	ir_camera.keep_aspect = camera.keep_aspect


func _process(delta: float) -> void:
	hud.queue_redraw()
	var t: SensorTurret = gcs.turret if gcs else null
	if t == null:
		return
	var ch := t.channel
	var need_ir := ch == SensorTurret.Channel.IR or ch == SensorTurret.Channel.FUSE
	var need_eo := ch != SensorTurret.Channel.IR
	# NUC: the IR picture freezes briefly while the detector recalibrates.
	if need_ir and t.nuc_auto:
		_nuc_t += delta
		if _nuc_t >= NUC_EVERY_S:
			start_nuc()
	nuc_freeze = maxf(nuc_freeze - delta, 0.0)
	ir_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if need_ir and nuc_freeze <= 0.0 else SubViewport.UPDATE_DISABLED
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS if need_eo else SubViewport.UPDATE_DISABLED
	_update_agc(delta, t, need_ir)
	var ll_eff := ll_gain * (t.man_gain if not t.gain_auto else 1.0)
	if ch == SensorTurret.Channel.LLTV:
		_ll_attr.exposure_multiplier = ll_eff
		camera.attributes = _ll_attr
	else:
		camera.attributes = null
	_update_link()
	var mat := air_video.material as ShaderMaterial
	mat.set_shader_parameter("noise_scale", float(App.get_value("sim", "sensor_noise")))
	mat.set_shader_parameter("channel", int(ch))
	mat.set_shader_parameter("dtv_color", t.dtv_color)
	mat.set_shader_parameter("ir_white_hot", t.ir_white_hot)
	mat.set_shader_parameter("fuse_w", t.fuse_weight)
	var lo := ir_agc.low
	var g := ir_agc.gain()
	if not t.gain_auto:
		g *= t.man_gain
	mat.set_shader_parameter("ir_low", lo + (ir_agc.high - lo) * 0.5 - 0.5 / g)   # stretch about the window centre
	mat.set_shader_parameter("ir_gain", g)
	mat.set_shader_parameter("ir_offset", t.man_level if not t.gain_auto else 0.0)
	mat.set_shader_parameter("ll_gain", ll_eff)


func start_nuc() -> void:
	_nuc_t = 0.0
	nuc_freeze = NUC_FREEZE_S


## Automatic gain: read the small copy of the active source a few times a
## second. IR: percentile window of temperatures. LLTV: amplify the mean
## luminance to mid-grey (intensifier gain, capped).
func _update_agc(delta: float, t: SensorTurret, need_ir: bool) -> void:
	_agc_t += delta
	var want_ir := need_ir
	var want_ll := t.channel == SensorTurret.Channel.LLTV
	_agc_ir_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if want_ir else SubViewport.UPDATE_DISABLED
	_agc_eo_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS if want_ll else SubViewport.UPDATE_DISABLED
	if _agc_t < AGC_PERIOD:
		return
	var dt := _agc_t
	_agc_t = 0.0
	if want_ir and nuc_freeze <= 0.0:
		var img := _agc_ir_vp.get_texture().get_image()
		if img:
			var s := PackedFloat32Array()
			for y in range(0, img.get_height(), 2):
				for x in range(0, img.get_width(), 2):
					s.append(img.get_pixel(x, y).r)
			if t.gain_auto:
				ir_agc.update(s, dt)
			ir_center_c = ThermalController.value_to_c(img.get_pixel(img.get_width() / 2, img.get_height() / 2).r)
	if want_ll:
		var img2 := _agc_eo_vp.get_texture().get_image()
		if img2:
			var sum := 0.0
			var n := 0
			for y in range(0, img2.get_height(), 2):
				for x in range(0, img2.get_width(), 2):
					sum += img2.get_pixel(x, y).get_luminance()
					n += 1
			var mean := sum / maxf(n, 1)
			# The image is already exposed by ll_gain: steer it so the mean
			# sits near mid-grey (0.18 linear). x1 in daylight, capped at x1000
			# (estimate; the render needs ~x20-x50 at starlight).
			var ratio := clampf(0.18 / maxf(mean, 1e-6), 0.25, 4.0)
			if t.gain_auto:
				ll_gain = clampf(ll_gain * pow(ratio, 1.0 - exp(-dt / 0.8)), 1.0, 1000.0)


func _gui_input(event: InputEvent) -> void:
	var t: SensorTurret = gcs.turret
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_RIGHT]:
			_dragging = mb.pressed
			_drag_moved = 0.0
			if mb.double_click and mb.button_index == MOUSE_BUTTON_LEFT:
				_stare_at(mb.position)
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			gcs.uplink(t.zoom.bind(0.85))
		elif mb.pressed and mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			gcs.uplink(t.zoom.bind(1.0 / 0.85))
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		var mm := event as InputEventMouseMotion
		# Slewing by hand takes the sensor off a track (after a few pixels:
		# a click alone shouldn't).
		_drag_moved += mm.relative.length()
		var drop := _drag_moved > 6.0
		# Settings: slew sensitivity and vertical invert (App, user://settings.cfg).
		var k := float(App.get_value("controls", "slew_sensitivity"))
		var inv := -1.0 if bool(App.get_value("controls", "slew_invert")) else 1.0
		var dx := mm.relative.x * k
		var dy := mm.relative.y * k * inv
		var vh := size.y
		# The command reaches the ball one link delay later (DataLink).
		gcs.uplink(func() -> void:
			if drop and gcs.tracker and gcs.tracker.active():
				gcs.log_event(gcs.tracker.drop())
			t.slew(dx, dy, vh))
		accept_event()


## Double-click: the point under the cursor in the frame ON SCREEN (with the
## link model that frame is a delay old, so its own camera is used), sent up
## as a stare command.
func _stare_at(local: Vector2) -> void:
	var sc := shown_camera()
	var xf: Transform3D = sc[0]
	var tv := tan(deg_to_rad(float(sc[1])) * 0.5)
	var u := local / size
	var dir_cam := Vector3((u.x * 2.0 - 1.0) * tv * size.x / maxf(size.y, 1.0), (1.0 - u.y * 2.0) * tv, -1.0)
	var o := xf.origin
	var d := (xf.basis * dir_cam).normalized()
	var p: Vector3 = gcs.world.raycast(o, d) if gcs.world.has_method("raycast") else Vector3.INF
	if p.is_finite():
		gcs.uplink(func() -> void:
			if gcs.tracker and gcs.tracker.active():
				gcs.log_event(gcs.tracker.drop())
			gcs.turret.point_at(p)
			gcs.log_event("SENSOR  stare point set"))


# ----------------------------------------------------------------- HUD ----

func _draw_hud() -> void:
	var t0 := Time.get_ticks_usec()
	_draw_hud_inner()
	if GcsPanel.profiling:
		GcsPanel.prof_add("video HUD", t0)


func _draw_hud_inner() -> void:
	var t: SensorTurret = gcs.turret
	var ac: Aircraft = gcs.aircraft
	if t == null or ac == null:
		return
	var w := hud.size.x
	var h := hud.size.y
	var fs := int(clampf(h / 38.0, 12.0, 22.0))       # symbology text size
	var m := Vector2(w * 0.035, h * 0.05)             # margins
	var lh := fs * 1.25
	var c := hud.size * 0.5
	var ci := hud
	var geo: GeoRef = gcs.geo()
	var fm := ac.fm

	# --- top-left: time and modes
	var y := m.y + fs
	for line: String in [
		"UTC " + GcsStyle.clock(gcs.utc()).trim_suffix("Z"),
		"GEO" if t.mode == SensorTurret.Mode.GEO else "RATE",
		_channel_label(t),
		"STAB ON",
	]:
		GcsStyle.hud_text(ci, Vector2(m.x, y), line, fs)
		y += lh

	# --- top-right: aircraft position and height above target
	var acpos := fm.position
	var tgt_elev := t.hit.y if t.hit.is_finite() else float(gcs.world.ground_height(acpos.x, acpos.z))
	var right := w - m.x
	y = m.y + fs
	var ll := geo.to_latlon(acpos) if geo else Vector2.ZERO
	for line: String in [
		"ACFT",
		GeoRef.dms(ll.x, true),
		GeoRef.dms(ll.y, false),
		"%s HAT" % _thousands((acpos.y - tgt_elev) / 0.3048),
	]:
		GcsStyle.hud_text(ci, Vector2(right, y), line, fs, GcsStyle.GREEN, 1)
		y += lh

	# --- top tape: line-of-sight true bearing
	var los_brg := fposmod(rad_to_deg(atan2(t.los.x, -t.los.z)), 360.0)
	_draw_heading_tape(Vector2(c.x, m.y + fs * 2.6), w * 0.42, los_brg, fs, true)

	# --- bottom tape: aircraft heading
	_draw_heading_tape(Vector2(c.x, h - m.y - fs * 0.6), w * 0.42, fposmod(rad_to_deg(fm.heading()), 360.0), fs, false)

	# --- left scale: gimbal elevation (+30 .. -120 deg)
	_draw_vscale(Vector2(m.x + fs * 1.8, c.y), h * 0.42, t.el_deg, -120.0, 30.0, 30.0, 10.0, fs, true, "%d" % roundi(t.el_deg))

	# --- right scale: aircraft altitude, +-1000 ft window
	var alt_ft := acpos.y / 0.3048
	# Labels sit outside this scale (right), so it stands further in than the left one.
	_draw_vscale(Vector2(w - m.x - fs * 4.6, c.y), h * 0.42, alt_ft, alt_ft - 1000.0, alt_ft + 1000.0, 500.0, 100.0, fs, false, _thousands(alt_ft))

	# --- bottom-left: FOV, polarity, focus, exposure
	y = h - m.y - lh * 3.0
	for line: String in [t.fov_name() + " %.1f°" % t.fov_deg, _polarity_label(t), "FOC AUTO", _gain_label(t)]:
		GcsStyle.hud_text(ci, Vector2(m.x, y), line, fs)
		y += lh

	# --- bottom-right: target block
	y = h - m.y - lh * 4.0
	if t.hit.is_finite():
		var tl := geo.to_latlon(t.hit) if geo else Vector2.ZERO
		var brg := fposmod(rad_to_deg(atan2(t.hit.x - acpos.x, -(t.hit.z - acpos.z))), 360.0)
		# Laser range only while it still describes this aim point (the last
		# return is kept, but once the slant range has moved >30 m away from it
		# the display falls back to range computed from the terrain model).
		# "L" marks a laser range.
		var laser_valid := t.laser_range > 0.0 and absf(t.laser_range - t.slant) < 30.0
		var rng_src := t.laser_range if laser_valid else t.slant
		var rng_flag := " L" if laser_valid else "  "
		for line: String in [
			"TGT",
			GeoRef.dms(tl.x, true),
			GeoRef.dms(tl.y, false),
			"ELV %sFT" % _thousands(t.hit.y / 0.3048),
			"BRG %03d T" % roundi(brg),
			"RNG %5.2f NM%s" % [rng_src / 1852.0, rng_flag],
		]:
			GcsStyle.hud_text(ci, Vector2(right, y), line, fs, GcsStyle.GREEN, 1)
			y += lh
	else:
		GcsStyle.hud_text(ci, Vector2(right, y + lh * 2), "TGT  NO GROUND", fs, GcsStyle.GREEN, 1)

	# --- centre: crosshair with a gap and a small box, plus track brackets
	var gap := fs * 0.9
	var arm := minf(w, h) * 0.09
	for dvec: Vector2 in [Vector2.RIGHT, Vector2.LEFT, Vector2.UP, Vector2.DOWN]:
		GcsStyle.hud_line(ci, c + dvec * gap, c + dvec * (gap + arm))
	GcsStyle.hud_rect(ci, Rect2(c - Vector2(fs, fs) * 0.45, Vector2(fs, fs) * 0.9))
	var br := Vector2(w * 0.17, h * 0.2)
	var bl := fs * 1.4
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			var p := c + Vector2(br.x * sx, br.y * sy)
			GcsStyle.hud_line(ci, p, p - Vector2(bl * sx, 0))
			GcsStyle.hud_line(ci, p, p - Vector2(0, bl * sy))

	# --- weapon line (bottom centre, above the heading tape)
	var wsys: WeaponsSystem = gcs.weapons
	if wsys and (wsys.sim.master_arm or not wsys.sim.rounds.is_empty()):
		var kind := wsys.selected_kind()
		var wl := "%s  %s" % [Weapons.SPECS[kind].name if kind != "" else "NO WPN", "ARM" if wsys.sim.master_arm else "SAFE"]
		if kind != "":
			wl += "  " + String(wsys.zone.reason)
			if bool(wsys.zone.ok) and wsys.zone.has("tof"):
				wl += "  TOF %02d" % roundi(float(wsys.zone.tof))
			if not wsys.cde.is_empty():
				wl += "  CDE %d  CIV %d  NEAR %d" % [int(wsys.cde.level), int(wsys.cde.civ), int(wsys.cde.near)]
			var md: MissionDirector = gcs.mission
			if md and md.cleared_left() > 0.0:
				wl += "  CLEARED %d" % ceili(md.cleared_left())
		GcsStyle.hud_text(ci, Vector2(c.x, h - m.y - fs * 2.6), wl, fs, GcsStyle.CAUTION if wsys.sim.master_arm else GcsStyle.GREEN, 0)
		if not wsys.sim.rounds.is_empty():
			var tt := "TIME TO IMPACT %02d" % ceili(wsys.tof_left)
			GcsStyle.hud_text(ci, Vector2(c.x, c.y - h * 0.22), tt, fs, GcsStyle.CAUTION, 0)
			if wsys.needs_laser() and not t.designating and fmod(Time.get_ticks_msec() / 1000.0, 0.6) < 0.35:
				GcsStyle.hud_text(ci, Vector2(c.x, c.y - h * 0.22 + fs * 1.3), "LASE  LASE", fs, GcsStyle.WARNING, 0)
	# --- weapons in flight (weapons tracking): a marker where each round is,
	# an edge arrow when it is outside the field of view, and an X on its
	# predicted impact. The round reaches the picture only in its last
	# seconds at narrow fields of view, as on a real sensor.
	if wsys:
		for pr: Dictionary in wsys.predictions():
			var r: Weapons.Round = pr.round
			var imp: Vector3 = pr.impact
			if imp.is_finite() and not camera.is_position_behind(imp):
				var ip: Vector2 = camera.unproject_position(imp) / Vector2(viewport.size) * hud.size
				if Rect2(Vector2.ZERO, hud.size).has_point(ip):
					GcsStyle.hud_line(ci, ip + Vector2(-7, -7), ip + Vector2(7, 7), GcsStyle.CAUTION, 1.5)
					GcsStyle.hud_line(ci, ip + Vector2(-7, 7), ip + Vector2(7, -7), GcsStyle.CAUTION, 1.5)
			var behind := camera.is_position_behind(r.pos)
			var rp: Vector2 = camera.unproject_position(r.pos) / Vector2(viewport.size) * hud.size
			var inner := Rect2(m, hud.size - m * 2.0)
			if not behind and inner.has_point(rp):
				GcsStyle.hud_rect(ci, Rect2(rp - Vector2(6, 6), Vector2(12, 12)), GcsStyle.CAUTION, 1.5)
				GcsStyle.hud_text(ci, rp + Vector2(10, -6), "W", int(fs * 0.8), GcsStyle.CAUTION)
			else:
				# Edge arrow toward the round (behind the camera: flip).
				var d := (rp - c) * (-1.0 if behind else 1.0)
				if d.length() > 1.0:
					d = d.normalized()
					var e := c + d * minf(inner.size.x, inner.size.y) * 0.46
					var nrm := Vector2(-d.y, d.x)
					ci.draw_colored_polygon(PackedVector2Array([e + d * 10.0, e - d * 4.0 + nrm * 6.0, e - d * 4.0 - nrm * 6.0]), GcsStyle.CAUTION)
	_draw_track(ci, t, fs)
	if nuc_freeze > 0.0:
		GcsStyle.hud_text(ci, Vector2(c.x, c.y - h * 0.18), "NUC", fs, GcsStyle.GREEN, 0)
	if t.channel != SensorTurret.Channel.DTV and t.channel != SensorTurret.Channel.LLTV and t.hit.is_finite():
		GcsStyle.hud_text(ci, Vector2(c.x + fs * 2.2, c.y - fs * 1.2), "%+.0f°C" % ir_center_c, int(fs * 0.85))
	if t.designating:
		# Blinking LASE cue with code and time left; diamond on the spot.
		if fmod(Time.get_ticks_msec() / 1000.0, 0.8) < 0.5:
			GcsStyle.hud_text(ci, Vector2(c.x, c.y + h * 0.22), "LASE %d  %02d S" % [t.laser_code, ceili(SensorTurret.LASE_LIMIT_S - t.lase_elapsed)], fs, GcsStyle.GREEN, 0)
		if t.spot.is_finite() and not camera.is_position_behind(t.spot):
			var sp: Vector2 = camera.unproject_position(t.spot) / Vector2(viewport.size) * hud.size
			var dd := fs * 0.6
			for k in 4:
				var a := Vector2.from_angle(k * PI * 0.5) * dd
				var b2 := Vector2.from_angle((k + 1) * PI * 0.5) * dd
				GcsStyle.hud_line(ci, sp + a, sp + b2)
		elif not t.spot.is_finite():
			GcsStyle.hud_text(ci, Vector2(c.x, c.y + h * 0.22 + fs * 1.3), "NO SPOT", fs, GcsStyle.CAUTION, 0)
	elif t.lase_cool > 0.0:
		GcsStyle.hud_text(ci, Vector2(c.x, c.y + h * 0.22), "LD COOL %d S" % ceili(t.lase_cool), fs, GcsStyle.CAUTION, 0)
	if t.lasing() and not t.designating:
		GcsStyle.hud_text(ci, Vector2(c.x, c.y + h * 0.27), "LASER  RNG %d M" % roundi(t.laser_range), fs, GcsStyle.GREEN, 0)
	if t.at_limit:
		GcsStyle.hud_text(ci, Vector2(c.x, c.y - h * 0.27), "GIMBAL LIMIT", fs, GcsStyle.CAUTION, 0)
	if fm.crashed:
		GcsStyle.hud_text(ci, c + Vector2(0, -h * 0.1), "NO VIDEO - LINK LOST", int(fs * 1.4), GcsStyle.WARNING, 0)


## Track box: brackets round the tracked target, sized by what it covers on
## the screen (at least a readable box), with the track number and state,
## and the identification line: what the crew can say about it and the
## Johnson-criteria probability of the next task.
func _draw_track(ci: CanvasItem, t: SensorTurret, fs: int) -> void:
	var tk: SensorTracker = gcs.tracker
	if tk == null or not tk.active():
		return
	var tg := tk.target()
	var p: Vector3 = tk.last_pos
	if tk.state == "TRACK" and not tg.is_empty() and tg.has("pos"):
		p = (tg.pos as Vector3) + Vector3(0, 1.0, 0)
	if not p.is_finite() or camera.is_position_behind(p):
		return
	var sp: Vector2 = camera.unproject_position(p) / Vector2(viewport.size) * hud.size
	var ext := 2.0 if tk.kind == "person" else (float(tg.get("len", 5.0)) + 1.0)
	var edge: Vector2 = camera.unproject_position(p + camera.global_transform.basis.x * ext * 0.5) / Vector2(viewport.size) * hud.size
	var half := clampf(edge.distance_to(sp), fs * 0.8, hud.size.y * 0.3)
	var col := GcsStyle.GREEN if tk.state == "TRACK" else GcsStyle.CAUTION
	var l := half * 0.45
	for sx: float in [-1.0, 1.0]:
		for sy: float in [-1.0, 1.0]:
			var q := sp + Vector2(half * sx, half * sy)
			GcsStyle.hud_line(ci, q, q - Vector2(l * sx, 0), col)
			GcsStyle.hud_line(ci, q, q - Vector2(0, l * sy), col)
	var fs2 := int(fs * 0.8)
	GcsStyle.hud_text(ci, sp + Vector2(half + 6, -half + fs2), "T%d %s" % [tk.number, tk.state], fs2, col)
	if not tk.assess.is_empty():
		var a := tk.assess
		var next := "ID %d%%" % int(float(a.identify) * 100.0)
		if float(a.recognize) < 0.5:
			next = "REC %d%%" % int(float(a.recognize) * 100.0)
		var what := tk.label() + ("  PID" if tk.identified else "")
		GcsStyle.hud_text(ci, sp + Vector2(half + 6, -half + fs2 * 2.2), what, fs2, col)
		GcsStyle.hud_text(ci, sp + Vector2(half + 6, -half + fs2 * 3.4), "%s  %.1f PX" % [next, float(a.pixels)], fs2, col)


## Horizontal compass tape centred at `at`. Ticks every 5 deg, labels every
## 30 deg (cardinals as letters). Boxed value + caret for the top tape (as in
## ref 3), caret only for the bottom one.
func _draw_heading_tape(at: Vector2, width: float, value: float, fs: int, boxed: bool) -> void:
	var span := 60.0                       # degrees shown across the tape
	var px_per_deg := width / span
	var ci := hud
	var y := at.y
	GcsStyle.hud_line(ci, Vector2(at.x - width * 0.5, y), Vector2(at.x + width * 0.5, y), GcsStyle.GREEN, 1.0)
	var start := int(floor((value - span * 0.5) / 5.0)) * 5
	for d in range(start, int(value + span * 0.5) + 6, 5):
		var x := at.x + (d - value) * px_per_deg
		if absf(x - at.x) > width * 0.5:
			continue
		var dd := posmod(d, 360)
		var major := dd % 30 == 0
		GcsStyle.hud_line(ci, Vector2(x, y), Vector2(x, y - (fs * 0.6 if major else fs * 0.3)), GcsStyle.GREEN, 1.2)
		if major:
			var lab: String = {0: "N", 90: "E", 180: "S", 270: "W"}.get(dd, "%02d" % (dd / 10))
			GcsStyle.hud_text(ci, Vector2(x, y + fs * 1.15), lab, int(fs * 0.85), GcsStyle.GREEN, 0)
	var caret := PackedVector2Array([at + Vector2(-fs * 0.35, -fs * 0.9), at + Vector2(fs * 0.35, -fs * 0.9), at + Vector2(0, -fs * 0.3)])
	ci.draw_colored_polygon(caret, GcsStyle.GREEN)
	if boxed:
		var s := "%03dT" % roundi(value) if roundi(value) < 360 else "000T"
		var box := Rect2(at + Vector2(-fs * 1.6, -fs * 2.3), Vector2(fs * 3.2, fs * 1.3))
		GcsStyle.hud_rect(ci, box, GcsStyle.GREEN, 1.2)
		GcsStyle.hud_text(ci, Vector2(at.x, box.position.y + fs * 1.0), s, fs, GcsStyle.GREEN, 0)


## Vertical scale centred at `at`, `length` px tall, covering lo..hi with
## labelled ticks every `major` and small ones every `minor`. The pointer and
## boxed value sit on the inside (toward the video centre).
func _draw_vscale(at: Vector2, length: float, value: float, lo: float, hi: float, major: float, minor: float,
		fs: int, left_side: bool, label: String) -> void:
	var ci := hud
	var top := at.y - length * 0.5
	var to_y := func(v: float) -> float: return top + (hi - v) / (hi - lo) * length
	var inward := 1.0 if left_side else -1.0
	GcsStyle.hud_line(ci, Vector2(at.x, top), Vector2(at.x, top + length), GcsStyle.GREEN, 1.0)
	var v0 := ceilf(lo / minor) * minor
	var v := v0
	while v <= hi + 0.01:
		var yy: float = to_y.call(v)
		var is_major := is_zero_approx(fposmod(v + 1e-3, major) - 1e-3) or absf(fposmod(v, major)) < 0.01
		GcsStyle.hud_line(ci, Vector2(at.x, yy), Vector2(at.x - inward * (fs * 0.6 if is_major else fs * 0.3), yy), GcsStyle.GREEN, 1.2)
		if is_major:
			var txt := "%d" % roundi(v) if absf(major) < 1000.0 and hi - lo < 1000.0 else _thousands(v)
			GcsStyle.hud_text(ci, Vector2(at.x - inward * fs * 0.9, yy + fs * 0.35), txt, int(fs * 0.85), GcsStyle.GREEN, 1 if left_side else -1)
		v += minor
	var py: float = clampf(to_y.call(value), top, top + length)
	var tri := PackedVector2Array([Vector2(at.x + inward * 2, py), Vector2(at.x + inward * fs * 0.7, py - fs * 0.4), Vector2(at.x + inward * fs * 0.7, py + fs * 0.4)])
	ci.draw_colored_polygon(tri, GcsStyle.GREEN)
	var bw := GcsStyle.text_width(label, fs, GcsStyle.mono()) + fs * 0.8
	var bx := at.x + inward * fs * 0.85 if left_side else at.x + inward * fs * 0.85 - bw
	var box := Rect2(Vector2(bx, py - fs * 0.75), Vector2(bw, fs * 1.5))
	GcsStyle.hud_rect(ci, box, GcsStyle.GREEN, 1.2)
	GcsStyle.hud_text(ci, Vector2(box.get_center().x, py + fs * 0.38), label, fs, GcsStyle.GREEN, 0)


func _channel_label(t: SensorTurret) -> String:
	match t.channel:
		SensorTurret.Channel.LLTV: return "EO LLTV"
		SensorTurret.Channel.IR: return "IR " + ("WHT" if t.ir_white_hot else "BLK")
		SensorTurret.Channel.FUSE: return "FUSE %d%%" % roundi(t.fuse_weight * 100.0)
	return "EO DTV" + (" CLR" if t.dtv_color else "")


func _polarity_label(t: SensorTurret) -> String:
	match t.channel:
		SensorTurret.Channel.LLTV: return "LLTV X%d" % roundi(ll_gain)
		SensorTurret.Channel.IR, SensorTurret.Channel.FUSE: return "WHT" if t.ir_white_hot else "BLK"
	return "DTV"


func _gain_label(t: SensorTurret) -> String:
	if t.channel == SensorTurret.Channel.DTV:
		return "EXP AUTO"
	return "GAIN AUTO" if t.gain_auto else "GAIN MAN"


static func _thousands(v: float) -> String:
	var n := roundi(v)
	var s := str(absi(n))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return ("-" if n < 0 else "") + s + out
