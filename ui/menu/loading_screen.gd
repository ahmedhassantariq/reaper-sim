class_name LoadingScreen
extends Control
## Shown while the flight scene loads (the terrain alone takes 8-10 s from
## the region cache, ~30 s the first time after a data rebuild). Drawn for a
## few frames, then the target scene is loaded (the window freezes while it
## builds; this screen is what stays visible meanwhile).
##
## The photo (assets/ui/loading_mq9.jpg, supplied by the user) fills the
## window, cropped to cover it; a dark band low across it (under the
## aircraft, which fills the photo's middle) carries the title, centred.
## The layout is sized explicitly from the window: the frame that stays on
## screen while the scene builds was drawn before the Control had a size
## (the first version showed the text at the top left on a bare grey window).

const PHOTO := "res://assets/ui/loading_mq9.jpg"
const SWAP_FRAME := 6                 ## frames drawn before the freeze
const BAND_Y := 0.80                  ## band centre, share of the window height: below the aircraft in the photo

var title := "FREE FLIGHT"
var target := ""
var _frames := 0
var _band: Control
var _box: VBoxContainer


func _ready() -> void:
	theme = MenuTheme.get_theme()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	var bg := ColorRect.new()
	bg.color = GcsStyle.BG
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(bg)
	if ResourceLoader.exists(PHOTO):
		var photo := TextureRect.new()
		photo.texture = load(PHOTO)
		photo.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		photo.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED
		photo.set_anchors_preset(Control.PRESET_FULL_RECT)
		photo.modulate = Color(0.85, 0.88, 0.86)          # a touch darker, toward the GCS greys
		add_child(photo)
	# The band behind the text: dark, fading out at its top and bottom edges.
	_band = Control.new()
	_band.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_band.draw.connect(_draw_band)
	add_child(_band)
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 10)
	add_child(_box)
	var h := MenuTheme.header("LOADING  //  " + title, 30)
	h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_box.add_child(h)
	var cached := DirAccess.dir_exists_absolute(ProjectSettings.globalize_path("user://terrain_cache"))
	var l := MenuTheme.dim_label("TERRAIN, TOWN AND SENSORS" + ("" if cached else "  -  FIRST START BUILDS THE TERRAIN CACHE (~30 S)"), 15)
	l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_box.add_child(l)
	get_viewport().size_changed.connect(_layout)
	_layout()


## Everything from the window size, now: no waiting for container sorting.
func _layout() -> void:
	var vs := get_viewport_rect().size
	position = Vector2.ZERO
	size = vs
	for c in get_children():
		if c is Control and c != _band and c != _box:
			(c as Control).position = Vector2.ZERO
			(c as Control).size = vs
	var bh := 150.0
	_band.position = Vector2(0.0, vs.y * BAND_Y - bh * 0.5)
	_band.size = Vector2(vs.x, bh)
	_band.queue_redraw()
	var ms := _box.get_combined_minimum_size()
	_box.size = ms
	_box.position = Vector2((vs.x - ms.x) * 0.5, vs.y * BAND_Y - ms.y * 0.5).round()


func _draw_band() -> void:
	var s := _band.size
	var fade := 30.0
	var col := Color(GcsStyle.BG, 0.82)
	_band.draw_rect(Rect2(0.0, fade, s.x, s.y - 2.0 * fade), col)
	for i in int(fade):
		var a := col.a * float(i) / fade
		_band.draw_rect(Rect2(0.0, float(i), s.x, 1.0), Color(col, a))
		_band.draw_rect(Rect2(0.0, s.y - 1.0 - float(i), s.x, 1.0), Color(col, a))
	_band.draw_line(Vector2(0.0, fade), Vector2(s.x, fade), GcsStyle.LINE_DIM, 1.0)
	_band.draw_line(Vector2(0.0, s.y - fade), Vector2(s.x, s.y - fade), GcsStyle.LINE_DIM, 1.0)


func _process(_delta: float) -> void:
	_frames += 1
	if _frames == 2:
		_layout()                         # again, after the theme's fonts are in
	if _frames == SWAP_FRAME:
		get_tree().change_scene_to_file(target)
