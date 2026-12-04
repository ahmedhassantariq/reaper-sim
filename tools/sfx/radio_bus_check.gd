extends SceneTree
## Plays every generated radio line through the game's Radio bus (App.radio_bus
## + RadioVoice: squelch, hiss, the effect chain) and records the Master bus,
## to hear and measure the in-game radio without flying a mission.
##   godot --path . --script res://tools/sfx/radio_bus_check.gd -- <out.wav>
## Needs a real audio device (not --headless).

var _rv: RadioVoice
var _rec := AudioEffectRecord.new()
var _out := ""
var _t := 0.0


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	_out = args[0] if args.size() > 0 else "user://radio_bus_check.wav"
	var app: Node = root.get_node_or_null("App")
	if app == null:
		app = load("res://app/app.gd").new()
	app.call("radio_bus")
	AudioServer.add_bus_effect(0, _rec)
	_rec.set_recording_active(true)
	_rv = RadioVoice.new()
	root.add_child(_rv)
	var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(RadioVoice.MANIFEST))
	var n := 0
	for e: Dictionary in m.lines:
		if FileAccess.file_exists(String(e.file)) and not e.has("match"):
			_rv._queue.append(String(e.file))
			n += 1
	print("RADIO CHECK  %d lines queued" % n)
	var rb := AudioServer.get_bus_index("Radio")
	var fx: Array = []
	for k in AudioServer.get_bus_effect_count(rb):
		fx.append("%s%s" % [AudioServer.get_bus_effect(rb, k).get_class(), "" if AudioServer.is_bus_effect_enabled(rb, k) else "(off)"])
	print("RADIO CHECK  bus %d of %d, volume %.1f dB, mute %s, send %s, effects %s" % [rb, AudioServer.bus_count, AudioServer.get_bus_volume_db(rb),
		AudioServer.is_bus_mute(rb), AudioServer.get_bus_send(rb), str(fx)])
	process_frame.connect(_tick)


func _tick() -> void:
	_t += 1.0 / 60.0
	var rb := AudioServer.get_bus_index("Radio")
	if int(_t * 60.0) % 60 == 0 and _rv.busy():
		print("RADIO CHECK  t %.0f s: radio bus peak %.1f dB, master %.1f dB, voice player bus %s playing %s" % [_t,
			AudioServer.get_bus_peak_volume_left_db(rb, 0), AudioServer.get_bus_peak_volume_left_db(0, 0), _rv._voice.bus, _rv._voice.playing])
	if _t > 1.0 and not _rv.busy():
		_rec.set_recording_active(false)
		var w := _rec.get_recording()
		w.save_to_wav(_out)
		print("RADIO CHECK  %d spoken, %.1f s recorded -> %s" % [_rv.spoken, w.get_length(), _out])
		quit(0)
