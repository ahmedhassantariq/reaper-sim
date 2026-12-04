shader_type spatial;
// Blast mark on the ground: a disc just above the terrain. EO: darkened,
// soot-streaked earth with a ragged edge. IR: the ground's own temperature
// (SCORCH class from the heat model, so a dark scar soaks more sun) plus
// the impact's fresh heat, decaying over minutes (time constant set per
// weapon, estimate).
render_mode blend_mix, depth_draw_never, cull_back, shadows_disabled;

#include "res://render/ir.gdshaderinc"

uniform float age_s = 0.0;          // seconds since impact, driven from GDScript
uniform float heat0 = 1.2;          // render units over the scorch baseline at t = 0 (120 K)
uniform float tau_s = 90.0;
uniform float seed = 0.0;

float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7)) + seed) * 43758.5453);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

void fragment() {
	vec2 d = UV * 2.0 - 1.0;
	float r = length(d);
	float ang = atan(d.y, d.x);
	float edge = 0.75 + 0.25 * noise(vec2(ang * 3.0, seed));
	float m = 1.0 - smoothstep(edge * 0.6, edge, r);
	float streak = noise(vec2(ang * 9.0, r * 3.0 + seed));
	if (ir_camera(CAMERA_VISIBLE_LAYERS)) {
		vec2 h = ir_class(21);    // ThermalModel.Cls.SCORCH
		float t = age_s;
		ALBEDO = vec3(h.y * ir_sun_k);
		EMISSION = vec3(h.x + heat0 * exp(-t / tau_s) * (1.0 - r * 0.7));
		ROUGHNESS = 1.0;
		SPECULAR = 0.0;
		ALPHA = m;
	} else {
		ALBEDO = vec3(0.07, 0.06, 0.05) * (0.7 + 0.6 * streak);
		ROUGHNESS = 1.0;
		ALPHA = m * (0.75 + 0.25 * streak);
	}
}
