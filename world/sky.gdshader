shader_type sky;
// Desert sky: zenith-to-horizon gradient (colours driven by the sun's
// elevation from SkyController), sun glow and disc, and a thin high cirrus
// layer projected on a flat sky plane. No TIME: the radiance map is only
// re-rendered when SkyController changes a parameter (the sun moves slowly),
// instead of every frame.

uniform vec3 zenith_color : source_color = vec3(0.30, 0.45, 0.70);
uniform vec3 horizon_color : source_color = vec3(0.76, 0.75, 0.71);
uniform vec3 ground_color : source_color = vec3(0.45, 0.40, 0.34);
uniform vec3 cloud_color : source_color = vec3(0.95, 0.94, 0.92);
uniform float cirrus_cover : hint_range(0.0, 1.0) = 0.35;
uniform vec2 cloud_offset = vec2(0.0);
uniform float sun_size = 0.9997;   // cos of the sun's angular radius (~1.4 deg incl. glare)

float hash(vec2 p) {
	p = fract(p * vec2(234.34, 435.345));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1, 0)), f.x), mix(hash(i + vec2(0, 1)), hash(i + vec2(1, 1)), f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * noise(p);
		p = p * 2.03 + vec2(1.7, 9.2);
		a *= 0.5;
	}
	return v;
}

void sky() {
	vec3 d = EYEDIR;
	vec3 col;
	if (d.y >= 0.0) {
		col = mix(horizon_color, zenith_color, pow(clamp(d.y, 0.0, 1.0), 0.45));
		float sd = max(dot(d, LIGHT0_DIRECTION), 0.0);
		float sun_up = clamp(LIGHT0_DIRECTION.y * 6.0 + 0.3, 0.0, 1.0);
		col += LIGHT0_COLOR * LIGHT0_ENERGY * (pow(sd, 6.0) * 0.18 + pow(sd, 200.0) * 0.8) * sun_up;
		if (sd > sun_size) {
			col += LIGHT0_COLOR * 12.0 * sun_up;
		}
		// Cirrus: streaky fbm on a plane, stretched along one axis (jet-stream cirrus).
		vec2 uv = d.xz / max(d.y, 0.04) * vec2(0.25, 0.9) + cloud_offset;
		float c = fbm(uv * 1.3);
		c = smoothstep(1.0 - cirrus_cover, 1.05, c) * smoothstep(0.02, 0.25, d.y);
		col = mix(col, cloud_color, c * 0.55);
	} else {
		col = mix(horizon_color, ground_color, pow(clamp(-d.y * 3.0, 0.0, 1.0), 0.6));
	}
	COLOR = col;
}
