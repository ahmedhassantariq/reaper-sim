shader_type canvas_item;
// Datalink video encoder (gameplay look of block-based video compression,
// H.264-like), run once per downlinked frame into a slot of the delay ring
// (SensorVideo). TEXTURE = the frame as the aircraft sends it: the processed
// sensor video with the symbology burned in. prev_tex = the frame before it.
//   - 8 x 8 blocks: the block mean (DC) and the detail around it (AC) are
//     quantised, coarser as quality falls; detail is also thinned out. A still
//     picture at quality ~0.95 is visually clean.
//   - 16 x 16 macroblocks: a share is skipped (kept from the previous frame:
//     the smear behind a fast slew), and after a dropout a share is corrupt
//     (copied from a wrong place, wrong level).
// Not a real transform codec: a cheap approximation that only renders when a
// frame is captured (30 Hz). Numbers are look-tuned estimates.

uniform sampler2D prev_tex : filter_nearest;
uniform float q = 1.0;          // encoder quality 0..1 (DataLink.encode)
uniform float stale = 0.0;      // share of macroblocks kept from the previous frame
uniform float broken = 0.0;     // share of macroblocks corrupt
uniform float seed = 0.0;       // per frame
uniform bool first = false;     // no previous frame yet

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

void fragment() {
	vec2 px = TEXTURE_PIXEL_SIZE;
	vec2 frag = floor(UV / px);
	vec2 mb = floor(frag / 16.0);
	float h = hash(mb + vec2(seed * 0.173, seed * 0.311));
	if (!first && h < broken) {
		// Corrupt macroblock: a block from somewhere else, level shifted.
		vec2 off = (vec2(hash(mb + seed), hash(mb.yx - seed)) - 0.5) * 80.0;
		vec3 c = texture(TEXTURE, (frag + off + 0.5) * px).rgb;
		COLOR = vec4(clamp(c * 0.7 + vec3(0.12, 0.16, 0.12) * hash(mb * 3.1 + seed), 0.0, 1.0), 1.0);
	} else if (!first && h < broken + stale) {
		// Skipped macroblock: the previous frame shows through.
		COLOR = vec4(texture(prev_tex, UV).rgb, 1.0);
	} else {
		vec3 pix = texture(TEXTURE, UV).rgb;
		if (q < 0.985) {
			// Block mean from a 4 x 4 grid of taps inside the 8 x 8 block.
			vec2 b0 = floor(frag / 8.0) * 8.0;
			vec3 mean = vec3(0.0);
			for (int j = 0; j < 4; j++) {
				for (int i = 0; i < 4; i++) {
					mean += texture(TEXTURE, (b0 + vec2(float(i), float(j)) * 2.0 + 1.0) * px).rgb;
				}
			}
			mean /= 16.0;
			float dc_step = mix(0.05, 0.0, q);
			float ac_step = mix(0.12, 0.004, q);
			float keep = mix(0.3, 1.0, sqrt(q));
			vec3 dc = dc_step > 0.0005 ? floor(mean / dc_step + 0.5) * dc_step : mean;
			vec3 ac = (pix - mean) * keep;
			ac = floor(ac / ac_step + 0.5) * ac_step;
			pix = clamp(dc + ac, 0.0, 1.0);
		}
		COLOR = vec4(pix, 1.0);
	}
}
