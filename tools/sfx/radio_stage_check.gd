extends SceneTree
## Debug aid: one radio line through the Radio bus with the effect chain cut
## after stage k (k = 0: no effects ... all), reporting the bus's peak and
## average level for each. Shows which stage loses or gains level.
##   godot --path . --script res://tools/sfx/radio_stage_check.gd

var _player := AudioStreamPlayer.new()
var _stage := 0
var _peaks: Array = []
var _rb := -1
var _n := 0


func _initialize() -> void:
	var app: Node = root.get_node_or_null("App")
	if app == null:
		app = load("res://app/app.gd").new()
	_rb = app.call("radio_bus")
	var m: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/radio/manifest.json"))
	var file := ""
	for e: Dictionary in m.lines:
		if FileAccess.file_exists(String(e.file)) and String(e.callsign) == "OPS" and String(e.text).length() > 60:
			file = String(e.file)
			break
	_player.stream = load(file)
	_player.bus = "Radio"
	root.add_child(_player)
	_start_stage()
	process_frame.connect(_tick)


func _start_stage() -> void:
	for k in AudioServer.get_bus_effect_count(_rb):
		AudioServer.set_bus_effect_enabled(_rb, k, k < _stage)
	_peaks = []
	_player.play()


func _tick() -> void:
	if _player.playing:
		_peaks.append(AudioServer.get_bus_peak_volume_left_db(_rb, 0))
		return
	var p := _peaks.filter(func(v: float) -> bool: return v > -80.0)
	p.sort()
	var names := "none" if _stage == 0 else AudioServer.get_bus_effect(_rb, _stage - 1).get_class().trim_prefix("AudioEffect")
	print("STAGE %d (+%s): bus peak max %.1f dB, median %.1f dB" % [_stage, names, p.max() if p else -99.0, p[p.size() / 2] if p else -99.0])
	_stage += 1
	if _stage > AudioServer.get_bus_effect_count(_rb):
		quit(0)
	else:
		_start_stage()
