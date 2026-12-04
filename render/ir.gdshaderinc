// Infrared rendering, shared by every world shader (render/world_lit.gdshaderinc,
// the Terrain3D override built in world/terrain_world.gd).
//
// One World3D, two kinds of camera. A camera whose cull mask EXCLUDES
// visual layer 20 (IR_LAYER_BIT) is a thermal camera: materials output
// temperature instead of colour. Every ordinary camera keeps Godot's default
// mask (all 20 layers), so the EO sensor, chase and dev views need no
// changes. Objects never sit on layer 20 alone, so the IR camera still sees
// everything, and both views can render the same geometry in one frame.
//
// Temperature encoding (render/thermal_controller.gd, sim/thermal_model.gd):
//   value = (T - 250 K) / 100 K, linear, written to an HDR viewport.
//   EMISSION = class baseline (soaked heat, night cooling, evaporation)
//   ALBEDO   = absorptivity * ir_sun_k, so the scene's sun light adds the
//              immediate solar heating WITH shadows and sun-facing walls.
// The IR camera's own Environment has no ambient light, no sky reflection
// and linear tonemapping, so nothing else leaks into the value.

global uniform sampler2D ir_lut : filter_nearest;
global uniform float ir_sun_k;

const uint IR_LAYER_BIT = 524288u;   // 1 << 19 = visual layer 20

bool ir_camera(uint visible_layers) {
	return (visible_layers & IR_LAYER_BIT) == 0u;
}

// x = baseline value, y = absorptivity for class c (sim/thermal_model.gd Cls).
vec2 ir_class(int c) {
	return texelFetch(ir_lut, ivec2(clamp(c, 0, 31), 0), 0).rg;
}

// Per-pixel absorptivity: the class value scaled by how dark the surface's
// visible albedo is relative to a typical 0.3 (linear), so texture detail
// (varnish patches, gravel, tracks) shows as sun-heating contrast. Bounded
// so a texture can't swap a material's character.
float ir_absorb(float class_absorb, vec3 eo_albedo) {
	float lum = dot(eo_albedo, vec3(0.299, 0.587, 0.114));
	return class_absorb * clamp((1.0 - lum) / 0.7, 0.6, 1.35);
}
