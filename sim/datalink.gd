class_name DataLink
extends RefCounted
## Command and video link between the aircraft and the GCS (gameplay model).
##
## What a crew lives with, out of line of sight: the video comes down a Ku
## satellite link and arrives late (~0.6-0.9 s commonly cited), commands go up
## the same way, so a slew is seen ~1.5 s after the hand moved. The video is
## compressed to fit the link: a still picture is clean, a fast slew or zoom
## blocks up and smears, and now and then the link drops for a moment.
## Within line of sight (C-band) the delay is a few tens of ms.
## Everything that runs ON the aircraft (the video tracker, the laser, the
## autopilot loops) never waits for the link: that is why crews lean on them.
##
## Every number here is an ESTIMATE for a believable feel, not link data.
## No Nodes: commands are Callables, the video side lives in SensorVideo.

enum Mode { OFF, LOS, SATCOM }
const MODE_NAMES := ["OFF", "LOS", "SATCOM"]

## One-way latency (s): propagation (two geostationary hops ~0.25 s each way
## for SATCOM), encoding, buffering and ground relay. Estimates.
const ONE_WAY_S := [0.0, 0.06, 0.75]
const JITTER_S := [0.0, 0.004, 0.03]
## Video bitrate (Mb/s) available to the sensor stream. Estimates.
const VIDEO_MBPS := [0.0, 8.0, 3.0]
## Mean time between dropouts (s) and their length range (s). Estimates.
const DROP_EVERY_S := [0.0, 1200.0, 240.0]
const DROP_LEN_S := [[0.0, 0.0], [0.1, 0.3], [0.25, 1.2]]
const RECOVER_S := 0.6          ## broken blocks fade out over this after a dropout
const FRAME_HZ := 30.0          ## the downlinked video frame rate

var mode: int = Mode.SATCOM
var time := 0.0                 ## link clock (s, simulation time)
var rng := RandomNumberGenerator.new()
var dropout_left := 0.0         ## > 0 while no frames get through
var recover_left := 0.0         ## > 0 while the decoder repairs after a dropout
var dropouts := 0               ## count, for the tests and the event log
var quality := 1.0              ## smoothed encoder quality 0..1 (1 = clean)
var _queue: Array = []          ## [due time, Callable], in order of sending
var _jitter := 0.0


func _init(p_mode: int = Mode.SATCOM, p_seed: int = 21) -> void:
	mode = p_mode
	rng.seed = p_seed


static func mode_from_name(s: String) -> int:
	match s.to_upper():
		"OFF": return Mode.OFF
		"LOS": return Mode.LOS
	return Mode.SATCOM


func active() -> bool:
	return mode != Mode.OFF


## One-way delay right now (s).
func delay() -> float:
	return ONE_WAY_S[mode] + _jitter


func up() -> bool:
	return dropout_left <= 0.0


## Send a command to the aircraft: it runs one delay from now (at once with
## the link model off). Order is kept even when the jitter moves.
func uplink(cmd: Callable) -> void:
	if mode == Mode.OFF:
		cmd.call()
		return
	var due := time + delay()
	if not _queue.is_empty():
		due = maxf(due, float(_queue[-1][0]))
	_queue.append([due, cmd])


func pending() -> int:
	return _queue.size()


## Advance the link clock: runs due commands, jitter, dropouts.
func update(dt: float) -> void:
	time += dt
	while not _queue.is_empty() and float(_queue[0][0]) <= time:
		var c: Callable = _queue.pop_front()[1]
		if c.is_valid():
			c.call()
	if mode == Mode.OFF:
		dropout_left = 0.0
		recover_left = 0.0
		return
	# Jitter: a slow random walk inside +-JITTER_S.
	var j: float = JITTER_S[mode]
	_jitter = clampf(_jitter + rng.randfn(0.0, j * 0.3) * sqrt(maxf(dt, 0.0) * 10.0), -j, j)
	if dropout_left > 0.0:
		dropout_left -= dt
		if dropout_left <= 0.0:
			recover_left = RECOVER_S
	else:
		recover_left = maxf(recover_left - dt, 0.0)
		# Poisson arrivals: chance of a dropout starting in this step.
		if rng.randf() < dt / float(DROP_EVERY_S[mode]):
			var r: Array = DROP_LEN_S[mode]
			dropout_left = rng.randf_range(r[0], r[1])
			dropouts += 1


## Encoder for one downlinked frame. `motion_px` = how far the picture moved
## since the last frame (pixels of a `lines`-line picture; zoom counts as the
## edge movement it causes). The encoder has a fixed bit budget per frame: a
## still scene is cheap (only the noise changes), motion makes every block
## new. When the budget runs short the quantiser coarsens (quality falls) and
## some blocks are skipped (left from the previous frame: the smear).
## Returns {q: 0..1, stale: share of macroblocks skipped, broken: share of
## macroblocks corrupt (after a dropout)}.
func encode(motion_px: float, lines: float = 720.0) -> Dictionary:
	if mode == Mode.OFF:
		quality = 1.0
		return {"q": 1.0, "stale": 0.0, "broken": 0.0}
	# Budget relative to what a still 720-line picture needs at full quality
	# (SATCOM 3 Mb/s ~ 1.0 by construction). Estimates.
	var budget: float = VIDEO_MBPS[mode] / 3.0 * 720.0 / maxf(lines, 1.0)
	var demand := 1.0 + maxf(motion_px, 0.0) / 6.0
	var ratio := budget / demand
	var q := clampf(pow(ratio, 0.6) * 0.95, 0.0, 1.0)
	# Rate control: quality steps toward the target, it doesn't jump.
	quality += (q - quality) * 0.35
	var stale := clampf((1.0 / maxf(ratio, 0.01) - 2.5) * 0.04, 0.0, 0.35)
	var broken := 0.0
	if recover_left > 0.0:
		broken = 0.35 * recover_left / RECOVER_S
		stale = maxf(stale, 0.25 * recover_left / RECOVER_S)
		quality = minf(quality, 0.35)
	return {"q": quality, "stale": stale, "broken": broken}
