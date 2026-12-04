// Placeholder ground for M1: a procedural, semi-arid agricultural landscape
// readable from 15,000 ft and at moderate zoom. Replaced by Terrain3D +
// real elevation data in M2; kept deliberately cheap.
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

uniform float field_size = 240.0;
uniform float road_spacing = 2000.0;
uniform float road_width = 7.0;
// xy = town centre (world x, z), z = radius. w unused.
uniform vec4 towns[4];
uniform vec4 runway = vec4(-3000.0, 2000.0, 22.0, 950.0); // x, z, half-width, half-length

varying vec3 world_pos;

float hash(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), u.x),
			   mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), u.x), u.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 5; i++) {
		v += a * noise(p);
		p = p * 2.03 + vec2(17.0, 9.0);
		a *= 0.5;
	}
	return v;
}

// Anti-aliased band: 1 inside |d| < w, 0 outside.
float band(float d, float w) {
	float fw = max(fwidth(d), 1e-4);
	return 1.0 - smoothstep(w - fw, w + fw, abs(d));
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 p = world_pos.xz;

	// Large-scale land use: irrigated (green) vs dry (tan) regions.
	float region = fbm(p * 0.00025);
	float irrigated = smoothstep(0.45, 0.6, region);

	// Farm blocks (~900 m) each with their own orientation and strip size,
	// subdivided into long narrow fields: the patchwork seen from altitude.
	vec2 q = p + 40.0 * vec2(fbm(p * 0.0012), fbm(p * 0.0012 + 7.3));
	vec2 blk = floor(q / 900.0);
	float hb = hash(blk);
	float ang = (hb - 0.5) * 0.5 + (hash(blk + 3.1) > 0.5 ? 1.5708 : 0.0);
	mat2 rot = mat2(vec2(cos(ang), sin(ang)), vec2(-sin(ang), cos(ang)));
	vec2 lq = rot * q;
	vec2 cell_size = vec2(mix(30.0, 130.0, hash(blk + 5.7)), mix(140.0, 420.0, hash(blk + 9.1)));
	vec2 cell = floor(lq / cell_size) + blk * 37.0;
	float h = hash(cell);
	float h2 = hash(cell + 31.7);

	vec3 dry_a = vec3(0.50, 0.43, 0.33);
	vec3 dry_b = vec3(0.58, 0.51, 0.40);
	vec3 fallow = vec3(0.42, 0.35, 0.27);
	vec3 crop_a = vec3(0.26, 0.33, 0.15);
	vec3 crop_b = vec3(0.36, 0.40, 0.19);
	vec3 orchard = vec3(0.18, 0.24, 0.12);

	vec3 green = h < 0.33 ? crop_a : (h < 0.66 ? crop_b : (h < 0.85 ? orchard : fallow));
	vec3 dry = h2 < 0.5 ? dry_a : (h2 < 0.85 ? dry_b : fallow);
	vec3 col = mix(dry, green, irrigated * step(0.2, h2));
	col *= 0.92 + 0.16 * h2;

	// Field boundaries (ditches, bunds) only in farmed areas.
	vec2 fc = (fract(lq / cell_size) - 0.5) * cell_size;
	float edge = max(band(abs(fc.x) - cell_size.x * 0.5, 1.5), band(abs(fc.y) - cell_size.y * 0.5, 1.5));
	col = mix(col, col * 0.7, edge * irrigated);

	// Crop rows: fine stripes visible only when zoomed in.
	float rows = sin(lq.x * 2.6) * 0.5 + 0.5;
	col *= mix(1.0, 0.9 + 0.1 * rows, irrigated * step(h, 0.66));

	// Fine detail noise so close views are not flat colour.
	col *= 0.85 + 0.3 * fbm(p * 0.35) * (0.6 + 0.4 * fbm(p * 0.04));

	// Packed earth around towns.
	for (int i = 0; i < 4; i++) {
		float d = length(p - towns[i].xy);
		float t = 1.0 - smoothstep(towns[i].z * 0.7, towns[i].z * 1.15, d);
		col = mix(col, vec3(0.62, 0.56, 0.46) * (0.9 + 0.2 * fbm(p * 0.05)), t);
	}

	// Road grid (asphalt) with slight meander, plus dirt tracks.
	vec2 rp = p + 25.0 * vec2(fbm(p * 0.0007 + 3.0), fbm(p * 0.0007 + 9.0)) - 1000.0;
	vec2 rd = mod(rp + road_spacing * 0.5, road_spacing) - road_spacing * 0.5;
	float road = max(band(rd.x, road_width), band(rd.y, road_width));
	col = mix(col, vec3(0.20, 0.20, 0.21), road);
	vec2 td = mod(rp + 500.0, 1000.0) - 500.0;
	float track = max(band(td.x, 2.2), band(td.y, 2.2)) * (1.0 - road);
	col = mix(col, vec3(0.70, 0.64, 0.53), track * 0.8);

	// Runway and apron.
	vec2 r = abs(p - runway.xy);
	float rw = step(r.x, runway.z) * step(r.y, runway.w);
	col = mix(col, vec3(0.16, 0.16, 0.17), rw);
	float centreline = step(r.x, 0.5) * step(0.5, fract(p.y / 60.0)) * rw;
	col = mix(col, vec3(0.85), centreline);

	// Colours above are authored in sRGB; shader albedo is linear.
	ALBEDO = pow(col, vec3(2.2));
	ROUGHNESS = 0.95;
	SPECULAR = 0.25;
}
