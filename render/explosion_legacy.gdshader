shader_type spatial;
// The first explosion flipbook (one 35 deg look-down bake, 48 frames at
// 12 fps: explosion_vis.png / explosion_ir.png). Kept only as the fallback
// while the multi-angle bake (render/explosion.gdshader) is not installed.
render_mode unshaded, blend_mix, depth_draw_never, cull_disabled, shadows_disabled, skip_vertex_transform;

#include "res://render/ir.gdshaderinc"

uniform sampler2D atlas_vis : source_color, filter_linear_mipmap, repeat_disable;
uniform sampler2D atlas_ir : filter_linear_mipmap, repeat_disable;
uniform int columns = 8;
uniform int rows = 6;
uniform int frames = 48;
uniform float frame = 0.0;
uniform float air_value = 0.55;
uniform float fade = 1.0;
uniform float ground_v = 0.8;
uniform float push_m = 20.0;

varying float frame_f;

void vertex() {
	float s = length(MODEL_MATRIX[0].xyz);
	vec3 centre_view = (VIEW_MATRIX * vec4(MODEL_MATRIX[3].xyz, 1.0)).xyz;
	vec3 v = vec3(VERTEX.x * s, (VERTEX.y + (ground_v - 0.5)) * s, 0.0);
	vec3 p = centre_view + v;
	p += normalize(-centre_view) * push_m;
	VERTEX = p;
	frame_f = clamp(frame, 0.0, float(frames) - 1.001);
}

vec4 sample_atlas(sampler2D a, vec2 uv, float f) {
	int i = int(f);
	vec2 cell = vec2(float(i % columns), float(i / columns));
	return texture(a, (cell + uv) / vec2(float(columns), float(rows)));
}

void fragment() {
	float f = frame_f;
	float k = fract(f);
	if (ir_camera(CAMERA_VISIBLE_LAYERS)) {
		vec4 c = mix(sample_atlas(atlas_ir, UV, f), sample_atlas(atlas_ir, UV, min(f + 1.0, float(frames) - 1.0)), k);
		ALBEDO = vec3(air_value + c.r * 4.0);
		ALPHA = clamp(c.a * 1.2, 0.0, 1.0) * fade;
	} else {
		vec4 c = mix(sample_atlas(atlas_vis, UV, f), sample_atlas(atlas_vis, UV, min(f + 1.0, float(frames) - 1.0)), k);
		ALBEDO = c.rgb;
		ALPHA = c.a * fade;
	}
}
