shader_type spatial;
// Mantaflow explosion flipbooks (tools/fx/bake_explosion.py ->
// pack_flipbook.py) on a camera-facing billboard.
//   - three bakes, rendered looking down 20, 45 and 70 deg: the two nearest
//     to the camera's actual look-down angle at the burst are blended
//   - frames morph along their optical flow (flow atlas) instead of
//     cross-fading, so the 12 fps tail of the bake doesn't step
//   - the tile's ground point (ground_v down the tile) is pinned to the
//     burst, and the quad is pushed toward the camera by push_m so the
//     terrain can't clip the half of the cloud "in front of" the ground line
// Unshaded: the bake is lit. IR camera (render/ir.gdshaderinc): the thermal
// render of the same frames, heat mapped to hundreds of kelvin over the air
// (it saturates the AGC like a real fireball does).
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, skip_vertex_transform;

#include "res://render/ir.gdshaderinc"

uniform sampler2D vis20 : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D vis45 : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D vis70 : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D ir20 : filter_linear_mipmap, repeat_disable;
uniform sampler2D ir45 : filter_linear_mipmap, repeat_disable;
uniform sampler2D ir70 : filter_linear_mipmap, repeat_disable;
uniform sampler2D flow20 : filter_linear, repeat_disable;
uniform sampler2D flow45 : filter_linear, repeat_disable;
uniform sampler2D flow70 : filter_linear, repeat_disable;
uniform int columns = 12;
uniform int rows = 10;
uniform int frames = 120;
uniform float flow_max = 0.12;     // flow atlas encoding: +-flow_max tile widths
uniform float frame = 0.0;         // flipbook frame (fractional), driven from GDScript (StrikeEffects)
uniform float air_value = 0.55;    // IR render value of the air (ThermalModel.to_unit)
uniform float fade = 1.0;
uniform float ground_v = 0.82;     // where the ground point sits down the tile (0 top .. 1 bottom)
uniform float push_m = 40.0;       // toward the camera, so the terrain doesn't clip the cloud

varying float frame_f;
varying vec3 w_views;              // weights of the 20 / 45 / 70 deg bakes

void vertex() {
	float s = length(MODEL_MATRIX[0].xyz);
	vec3 centre_world = MODEL_MATRIX[3].xyz;
	vec3 centre_view = (VIEW_MATRIX * vec4(centre_world, 1.0)).xyz;
	// Camera look-down angle at the burst.
	vec3 to_cam = normalize(INV_VIEW_MATRIX[3].xyz - centre_world);
	float el = degrees(asin(clamp(to_cam.y, -1.0, 1.0)));
	float a = clamp((el - 20.0) / 25.0, 0.0, 1.0);          // 20 -> 45
	float b = clamp((el - 45.0) / 25.0, 0.0, 1.0);          // 45 -> 70
	w_views = vec3(1.0 - a, a * (1.0 - b), b);
	vec3 v = vec3(VERTEX.x * s, (VERTEX.y + (ground_v - 0.5)) * s, 0.0);
	vec3 p = centre_view + v;
	p += normalize(-centre_view) * push_m;
	VERTEX = p;
	frame_f = clamp(frame, 0.0, float(frames) - 1.001);
}

vec2 cell_uv(int i, vec2 uv) {
	vec2 cell = vec2(float(i % columns), float(i / columns));
	return (cell + clamp(uv, vec2(0.002), vec2(0.998))) / vec2(float(columns), float(rows));
}

vec2 flow_at(sampler2D fl, int i, vec2 uv) {
	return (texture(fl, cell_uv(i, uv)).rg - 0.5) * (2.0 * flow_max);
}

// Frame i -> i+1 at fraction k, advected along the flow of frame i.
vec4 morph(sampler2D tex, sampler2D fl, vec2 uv, float f) {
	int i = int(f);
	int j = min(i + 1, frames - 1);
	float k = fract(f);
	vec2 d = flow_at(fl, i, uv);
	vec4 ca = texture(tex, cell_uv(i, uv - d * k));
	vec4 cb = texture(tex, cell_uv(j, uv + d * (1.0 - k)));
	return mix(ca, cb, k);
}

void fragment() {
	float f = frame_f;
	vec2 uv = UV;
	if (ir_camera(CAMERA_VISIBLE_LAYERS)) {
		vec4 c = vec4(0.0);
		if (w_views.x > 0.001) c += w_views.x * morph(ir20, flow20, uv, f);
		if (w_views.y > 0.001) c += w_views.y * morph(ir45, flow45, uv, f);
		if (w_views.z > 0.001) c += w_views.z * morph(ir70, flow70, uv, f);
		// heat 1.0 ~ +400 K over the air: far off the AGC's top, as a fireball is.
		ALBEDO = vec3(air_value + c.r * 4.0);
		// LWIR sees through soot far better than visible light: the cool smoke
		// only veils what is behind it (ESTIMATE ~50 %); the hot core stays opaque.
		ALPHA = clamp(c.a * 0.5 + c.r * 2.0, 0.0, 1.0) * fade;
	} else {
		vec4 c = vec4(0.0);
		if (w_views.x > 0.001) c += w_views.x * morph(vis20, flow20, uv, f);
		if (w_views.y > 0.001) c += w_views.y * morph(vis45, flow45, uv, f);
		if (w_views.z > 0.001) c += w_views.z * morph(vis70, flow70, uv, f);
		ALBEDO = c.rgb;                          // straight alpha (Blender PNG)
		ALPHA = c.a * fade;
	}
}
