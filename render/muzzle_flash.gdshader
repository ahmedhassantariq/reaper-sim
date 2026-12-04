// Muzzle flash (mission fighters firing: MissionDirector._update_fire).
// A camera-facing star, shown for one physics tick per shot. HDR values
// well over 1: bright in DTV and saturated white-hot in IR (the IR camera
// reads the output as temperature; a flash is far hotter than anything on
// the ground), so the same material serves both cameras.
shader_type spatial;
render_mode unshaded, blend_add, cull_disabled, depth_draw_never, shadows_disabled;

void vertex() {
	// Billboard: keep the node's position, take the camera's orientation.
	MODELVIEW_MATRIX = VIEW_MATRIX * mat4(INV_VIEW_MATRIX[0], INV_VIEW_MATRIX[1], INV_VIEW_MATRIX[2], MODEL_MATRIX[3]);
}

void fragment() {
	vec2 q = UV * 2.0 - 1.0;
	float r = length(q);
	// Core plus four short spikes (a flash suppressor's star).
	float core = exp(-r * r * 9.0);
	float spikes = exp(-abs(q.x) * 18.0) * exp(-abs(q.y) * 3.0) + exp(-abs(q.y) * 18.0) * exp(-abs(q.x) * 3.0);
	float a = clamp(core + 0.6 * spikes * (1.0 - r), 0.0, 1.0);
	ALBEDO = vec3(6.0, 4.6, 2.4) * a;
	ALPHA = a;
}
