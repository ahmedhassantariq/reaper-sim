class_name AutoGain
extends RefCounted
## Automatic gain control for the sensor video (IR and low-light): pick a
## level and gain so the scene's useful range fills the display, the way a
## real imager's AGC does. Pure maths, so it is testable headless; the video
## feeds it a small downsampled frame a few times a second.
##
## Method: histogram percentiles (default 1 % and 99 %) of the frame, so a
## few very hot or cold pixels (sky, sun glints, later engines) don't crush
## the rest; then exponential smoothing so the picture doesn't pump.
## Output maps raw value v to display (v - low) * gain.

var low_pct := 0.01
var high_pct := 0.99
var min_span := 0.02         ## raw units; floor on the stretch (noise would explode)
var smooth_s := 0.8          ## time constant of the adaptation
var low := 0.0               ## smoothed raw value shown black (white-hot)
var high := 1.0              ## smoothed raw value shown white
var _inited := false


## Percentiles of an unsorted sample set.
static func percentiles(samples: PackedFloat32Array, lo_p: float, hi_p: float) -> Vector2:
	if samples.is_empty():
		return Vector2(0.0, 1.0)
	var s := samples.duplicate()
	s.sort()
	var n := s.size()
	return Vector2(s[clampi(int(lo_p * (n - 1)), 0, n - 1)], s[clampi(int(hi_p * (n - 1)), 0, n - 1)])


## Feed a frame's samples; dt = time since the last update (s).
func update(samples: PackedFloat32Array, dt: float) -> void:
	var p := percentiles(samples, low_pct, high_pct)
	var mid := (p.x + p.y) * 0.5
	var span := maxf(p.y - p.x, min_span)
	var lo := mid - span * 0.5
	var hi := mid + span * 0.5
	if not _inited:
		low = lo
		high = hi
		_inited = true
		return
	var k := 1.0 - exp(-dt / smooth_s)
	low += (lo - low) * k
	high += (hi - high) * k


func gain() -> float:
	return 1.0 / maxf(high - low, 1e-4)


## Display value 0..1 for a raw value.
func apply(v: float) -> float:
	return clampf((v - low) * gain(), 0.0, 1.0)
