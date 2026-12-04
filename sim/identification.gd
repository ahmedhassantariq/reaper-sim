class_name Identification
extends RefCounted
## How well the crew can see what the sensor is on: the Johnson criteria with
## the target transfer probability function (TTPF). Engine-light, tested
## headless (tests/sensor_tests.gd).
##
## Resolvable cycles across a target's critical dimension:
##   pixel footprint = slant range x (FOV / detector lines)
##   cycles = critical dimension / footprint / 2
## Probability of a task with N50 cycles needed for 50 %:
##   P = (N/N50)^E / (1 + (N/N50)^E),  E = 2.7 + 0.7 N/N50
## N50: detection 1.0, recognition 4.0, identification 6.4 cycles (Johnson
## 1958, the classic values; modern NVThermIP-style models differ, and this
## leaves out atmosphere, contrast and noise: a gameplay abstraction).
##
## Lines (vertical, across the FOV): ESTIMATES for an MTS-B class ball:
## colour/mono daylight TV 720 (HD), low-light TV 576, IR 512 (640 x 512).
## Critical dimensions (ESTIMATES, the usual textbook ones): a standing person
## 0.75 m, a light vehicle 2.3 m.

const N50 := {"detect": 1.0, "recognize": 4.0, "identify": 6.4}
const LINES := [720, 576, 512, 512]          ## by SensorTurret.Channel: DTV, LLTV, IR, FUSE (IR resolution limits)
const CRITICAL_M := {"person": 0.75, "vehicle": 2.3}


static func cycles(critical_m: float, slant_m: float, fov_deg: float, lines: int) -> float:
	var footprint := slant_m * deg_to_rad(fov_deg) / float(lines)
	return critical_m / maxf(footprint, 1e-6) * 0.5


static func probability(n: float, n50: float) -> float:
	var r := n / n50
	var e := 2.7 + 0.7 * r
	var x := pow(r, e)
	return x / (1.0 + x)


## {detect, recognize, identify} probabilities and the cycles, for a target
## of `kind` ("person" / "vehicle") seen at slant_m with the channel's FOV.
static func assess(kind: String, slant_m: float, fov_deg: float, channel: int) -> Dictionary:
	var n := cycles(float(CRITICAL_M.get(kind, 1.0)), slant_m, fov_deg, int(LINES[clampi(channel, 0, LINES.size() - 1)]))
	return {"cycles": n, "pixels": n * 2.0, "detect": probability(n, N50.detect),
		"recognize": probability(n, N50.recognize), "identify": probability(n, N50.identify)}


## The highest task at 50 % or better: "", "DETECT", "RECOGNIZE", "IDENTIFY".
static func level(a: Dictionary) -> String:
	if float(a.identify) >= 0.5:
		return "IDENTIFY"
	if float(a.recognize) >= 0.5:
		return "RECOGNIZE"
	if float(a.detect) >= 0.5:
		return "DETECT"
	return ""
