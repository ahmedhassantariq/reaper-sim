shader_type spatial;
// Blast shock front (world/strike_effects.gd): a hemisphere around the burst,
// radius = the front's distance R(t). Air is compressed in a thin shell
// behind the front; its refractive index jump bends the light passing
// through it, so the background seen through the shell's rim is displaced
// outward: the "ripple" visible in strike footage. Drawn as a screen-space
// refraction: the scene behind (screen texture) is sampled with an offset
// along the shell's projected normal, weighted to the rim, where the line of
// sight runs longest through the compressed layer. strength follows the
// overpressure (ESTIMATE of visibility: ~0 below a few kPa).
// IR: the same refraction (the shell bends thermal radiation too).
render_mode unshaded, blend_mix, depth_draw_never, cull_back, shadows_disabled;

uniform sampler2D screen_tex : hint_screen_texture, filter_linear;
uniform float strength = 0.0;      // 0..1
uniform float px_shift = 3.0;      // displacement at full strength, in pixels

void fragment() {
	float facing = abs(dot(NORMAL, VIEW));
	float rim = 1.0 - facing;
	// A thin bright-ish band near the silhouette, none in the middle.
	float band = smoothstep(0.55, 0.9, rim) * (1.0 - smoothstep(0.95, 1.0, rim));
	vec2 n2 = NORMAL.xy;
	float l = length(n2);
	vec2 dir = l > 1e-4 ? n2 / l : vec2(0.0);
	dir.y = -dir.y;                                     // view space y up -> screen y down
	vec2 px = 1.0 / vec2(textureSize(screen_tex, 0));
	vec2 uv = SCREEN_UV - dir * px * px_shift * strength * band;
	ALBEDO = texture(screen_tex, uv).rgb;
	ALPHA = clamp(band * strength, 0.0, 1.0);
}
