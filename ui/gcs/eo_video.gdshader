shader_type canvas_item;
// Sensor video image processing for every channel (SensorTurret.Channel):
//   0 DTV   daylight TV: monochrome with a faint green cast (ref 3), or colour
//   1 LLTV  image-intensified TV: the EO render amplified by an automatic
//           gain, with photon (shot) noise that grows as the light falls
//   2 IR    thermal: HDR temperature render (ir_tex, value = (T-250K)/100K)
//           stretched by the AGC window, white- or black-hot, detector noise
//   3 FUSE  IR blended onto DTV
// Then the monitor: vignette and the rounded edge.
// TEXTURE is the EO viewport, ir_tex the IR viewport. Both are HDR (float,
// linear): the EO one so starlight-level values survive for the LLTV
// (an 8-bit buffer rounds a night scene to 0); DTV converts back to sRGB.

uniform sampler2D ir_tex : filter_linear;
uniform int channel = 0;
uniform bool dtv_color = false;
uniform float gain = 1.25;      // DTV contrast around mid-grey
uniform float level = 0.0;      // DTV brightness offset
uniform float ll_gain = 1.0;    // LLTV intensifier gain (applied as exposure; sets the noise here)
uniform float ir_low = 0.3;     // IR value shown black (white-hot)
uniform float ir_gain = 5.0;    // 1 / AGC window
uniform float ir_offset = 0.0;  // manual level, display units
uniform bool ir_white_hot = true;
uniform float fuse_w = 0.5;
uniform float noise_amount = 0.03;
uniform float noise_scale = 1.0;   // settings: SENSOR NOISE (0 = clean, 1 = modelled)
// Detector noise in IR value units: 0.0006 = 0.06 K (NETD-like, estimate)
// temporal, plus a weaker fixed column pattern left after calibration.
uniform float ir_netd = 0.0006;
uniform float ir_fpn = 0.0003;
uniform float vignette = 0.35;
uniform float corner_radius = 0.035;   // fraction of the shorter side
uniform vec3 tint = vec3(0.90, 1.00, 0.92);

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

// Per-pixel, per-frame (30 Hz) noise in -0.5..0.5. The frame number goes
// through a second hash so successive frames don't shift one pattern
// (that showed as horizontal streaks in the LLTV).
float frame_noise(vec2 frag, float salt) {
	float f = floor(TIME * 30.0);
	vec2 o = vec2(hash(vec2(f, salt)), hash(vec2(salt, f + 0.5))) * 4096.0;
	return fract(sin(dot(floor(frag) + o, vec2(12.9898, 78.233))) * 43758.5453) - 0.5;
}

float dtv_mono(vec3 c) {
	float l = dot(c, vec3(0.299, 0.587, 0.114));
	return (l - 0.5) * gain + 0.5 + level;
}

float ir_display(vec2 uv, vec2 frag) {
	float raw = texture(ir_tex, uv).r;
	raw += frame_noise(frag, 1.0) * 2.0 * ir_netd * 1.7 * noise_scale;           // ~uniform noise, rms ~ netd
	raw += (hash(vec2(floor(frag.x), 7.0)) - 0.5) * 2.0 * ir_fpn * noise_scale;   // column pattern
	float v = (raw - ir_low) * ir_gain + ir_offset;
	return ir_white_hot ? v : 1.0 - v;
}

vec3 to_srgb(vec3 c) {
	c = max(c, vec3(0.0));
	return mix(1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, c * 12.92, lessThan(c, vec3(0.0031308)));
}

void fragment() {
	vec3 lin = texture(TEXTURE, UV).rgb;
	vec3 c = to_srgb(lin);
	vec3 outc;
	if (channel == 2) {
		outc = vec3(clamp(ir_display(UV, FRAGCOORD.xy), 0.0, 1.0)) * tint;
	} else if (channel == 3) {
		float e = clamp(dtv_mono(c), 0.0, 1.0);
		float i = clamp(ir_display(UV, FRAGCOORD.xy), 0.0, 1.0);
		outc = vec3(mix(e, i, fuse_w)) * tint;
	} else if (channel == 1) {
		// Intensifier: the gain is applied as the sensor camera's exposure
		// (before tone mapping, which would otherwise crush a night scene to
		// black; SensorVideo), so here it is display gamma plus photon (shot)
		// noise: a pixel at display level a collects ~ 800 / gain
		// photo-events per frame (estimate), so the picture is clean in
		// daylight and boils under starlight; plus scintillation sparkle.
		float l = dot(lin, vec3(0.2126, 0.7152, 0.0722));
		float a = to_srgb(vec3(l)).r;
		float events = max(800.0 / ll_gain, 1.0);   // estimate: x20+ (starlight here) boils
		float sn = frame_noise(FRAGCOORD.xy, 2.0) * sqrt(max(a, 0.02) / events) * 1.7 * noise_scale;
		float spark = step(0.9994, hash(floor(FRAGCOORD.xy) * 1.37 + vec2(floor(TIME * 30.0) * 0.731, 7.1))) * 0.7 * clamp(ll_gain / 20.0, 0.0, 1.0);
		outc = vec3(clamp(a + sn + spark, 0.0, 1.0)) * tint;
	} else {
		if (dtv_color) {
			outc = clamp((c - 0.5) * gain + 0.5 + level, 0.0, 1.0);
			outc += frame_noise(FRAGCOORD.xy, 0.0) * noise_amount * noise_scale;
		} else {
			float l = dtv_mono(c) + frame_noise(FRAGCOORD.xy, 0.0) * noise_amount * noise_scale;
			outc = vec3(clamp(l, 0.0, 1.0)) * tint;
		}
	}
	vec2 d = UV - 0.5;
	float v = 1.0 - vignette * smoothstep(0.15, 0.75, dot(d, d) * 2.0);
	// Rounded-rectangle mask (aspect-correct radius).
	vec2 px = 1.0 / TEXTURE_PIXEL_SIZE;
	float r = corner_radius * min(px.x, px.y);
	vec2 q = abs(UV * px - px * 0.5) - (px * 0.5 - vec2(r));
	float sd = length(max(q, 0.0)) - r;
	float mask = 1.0 - smoothstep(-1.5, 0.5, sd);
	COLOR = vec4(outc * v * mask, 1.0);
}
