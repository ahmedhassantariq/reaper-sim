shader_type spatial;
// Smoke / dust puffs of the rising plume (GPUParticles3D draw pass). The puff
// image is the last frame of the Mantaflow bake (dust cloud). Billboarded,
// lit softly by the sun via its colour (EO). IR: the gas starts hot and
// cools toward the air over the particle's life (INSTANCE_CUSTOM.y = age
// fraction), so the plume glows in IR at first and then reads only as a
// faint, slightly warm veil.
render_mode blend_mix, depth_draw_never, cull_disabled, shadows_disabled, unshaded;

#include "res://render/ir.gdshaderinc"

uniform sampler2D puff : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 tint : source_color = vec3(0.34, 0.30, 0.26);   // soil + smoke: darker than the desert floor
uniform vec3 sun_dir = vec3(0.4, 0.7, 0.3);                  // world, toward the sun (StrikeEffects sets it)
uniform float air_value = 0.55;
uniform float hot_k = 0.45;        // initial excess heat, render units (45 K)

varying float age;

void vertex() {
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
	MODELVIEW_MATRIX = MODELVIEW_MATRIX * mat4(
		vec4(length(MODEL_MATRIX[0].xyz), 0.0, 0.0, 0.0),
		vec4(0.0, length(MODEL_MATRIX[1].xyz), 0.0, 0.0),
		vec4(0.0, 0.0, length(MODEL_MATRIX[2].xyz), 0.0),
		vec4(0.0, 0.0, 0.0, 1.0));
	age = INSTANCE_CUSTOM.y;
}

void fragment() {
	vec4 p = texture(puff, UV);
	float a = p.a * COLOR.a;
	if (ir_camera(CAMERA_VISIBLE_LAYERS)) {
		ALBEDO = vec3(air_value + hot_k * pow(1.0 - age, 3.0));
		ALPHA = a * 0.7;
	} else {
		// A billow lit by the sun: treat the puff as a sphere facing the
		// camera and shade it (bright sun side, dark underside), so the plume
		// reads against the ground the way real dust and smoke do.
		vec2 d = UV * 2.0 - 1.0;
		vec3 n_view = normalize(vec3(d.x, -d.y, sqrt(max(1.0 - dot(d, d), 0.05))));
		vec3 n_world = (INV_VIEW_MATRIX * vec4(n_view, 0.0)).xyz;
		float lit = 0.35 + 0.9 * max(dot(n_world, normalize(sun_dir)), 0.0);
		float lum = dot(p.rgb, vec3(0.333));
		ALBEDO = tint * lit * (0.6 + 0.8 * lum);
		ALPHA = a;
	}
}
