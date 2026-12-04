// Lit world material with an infrared branch: the replacement for the
// StandardMaterial3D settings the world builders used (vertex colour as
// sRGB albedo, optional albedo/normal texture, world triplanar mapping).
// The triplanar maths and tangent basis follow Godot's BaseMaterial3D so
// the EO picture matches what it was. Variants are made by
// render/world_material.gd with #defines (TRIPLANAR, NORMALMAP, TEXTURED).

#include "res://render/ir.gdshaderinc"

uniform vec4 albedo_color : source_color = vec4(1.0);
uniform float roughness : hint_range(0.0, 1.0) = 0.95;
uniform float metallic : hint_range(0.0, 1.0) = 0.0;
uniform float specular : hint_range(0.0, 1.0) = 0.5;
uniform bool use_vertex_color = true;
#ifdef TEXTURED
uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
#endif
#ifdef NORMALMAP
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float normal_scale = 1.0;
#endif
#ifdef TRIPLANAR
uniform vec3 uv_scale = vec3(1.0);
varying vec3 tri_pos;
varying vec3 tri_power;
#endif
// Thermal class (sim/thermal_model.gd Cls). ir_roof_class >= 0: surfaces
// facing up (world normal y > 0.7) use it instead (roofs of walled boxes).
uniform int ir_class_id = 0;
uniform int ir_roof_class = -1;
varying float world_up;
#ifdef VEHICLE
// Traffic (world/traffic.gd): vertex alpha = engine-bay mask
// (world/vehicle_kit.gd), INSTANCE_CUSTOM.r = engine heat 0..1 (rises
// while running, decays when parked). IR: the bonnet and exhaust run tens
// of kelvin over the body (ESTIMATE ~40 K at full heat), tyres and brakes
// ~12 K (mask 0.3), the whole vehicle ~8 K (cabin, engine compartment).
varying float engine_mask;
varying float engine_heat;
#endif
#ifdef VAT
// Vertex animation textures (tools/models/bake_people_vat.gd): one column
// per vertex (UV2.x holds the column), one row per baked frame, model-space
// positions and normals. Per instance (MultiMesh custom data):
//   r = first row of the clip, g = rows in the clip (looping),
//   b = phase offset (s), a = playback rate (0 = hold the first row).
// crowd_time is the sim clock (world/people.gd sets it; shader TIME is not
// the engine clock, lesson 42).
uniform sampler2D vat_pos : filter_nearest, repeat_disable;
uniform sampler2D vat_nrm : filter_nearest, repeat_disable;
uniform float vat_fps = 20.0;
global uniform float crowd_time;
#endif
#ifdef RIGID
// Rigid pieces of one mesh (strike debris, world/strike_effects.gd): UV2.x
// is the piece index, the transform texture holds each piece's 3x4 matrix
// rows (rows 0-2: current physics tick, rows 3-5: previous), in the mesh
// instance's space. debris_frac blends them like physics interpolation.
uniform sampler2D chunk_xf : filter_nearest, repeat_disable;
global uniform float debris_frac;
#endif

void vertex() {
#ifdef VEHICLE
	engine_mask = COLOR.a;
	engine_heat = INSTANCE_CUSTOM.r;
	COLOR.a = 1.0;
#endif
#ifdef RIGID
	{
		int k = int(UV2.x + 0.5);
		vec4 r0 = mix(texelFetch(chunk_xf, ivec2(k, 3), 0), texelFetch(chunk_xf, ivec2(k, 0), 0), debris_frac);
		vec4 r1 = mix(texelFetch(chunk_xf, ivec2(k, 4), 0), texelFetch(chunk_xf, ivec2(k, 1), 0), debris_frac);
		vec4 r2 = mix(texelFetch(chunk_xf, ivec2(k, 5), 0), texelFetch(chunk_xf, ivec2(k, 2), 0), debris_frac);
		vec3 v = VERTEX;
		VERTEX = vec3(dot(r0.xyz, v) + r0.w, dot(r1.xyz, v) + r1.w, dot(r2.xyz, v) + r2.w);
		vec3 n = NORMAL;
		NORMAL = normalize(vec3(dot(r0.xyz, n), dot(r1.xyz, n), dot(r2.xyz, n)));
	}
#endif
#ifdef VAT
	{
		float rows = max(INSTANCE_CUSTOM.g, 1.0);
		float f = mod((crowd_time * INSTANCE_CUSTOM.a + INSTANCE_CUSTOM.b) * vat_fps, rows);
		int f0 = int(floor(f));
		int f1 = (f0 + 1) % int(rows);
		float k = fract(f);
		int col = int(UV2.x + 0.5);
		int r0 = int(INSTANCE_CUSTOM.r + 0.5);
		VERTEX = mix(texelFetch(vat_pos, ivec2(col, r0 + f0), 0).xyz, texelFetch(vat_pos, ivec2(col, r0 + f1), 0).xyz, k);
		NORMAL = normalize(mix(texelFetch(vat_nrm, ivec2(col, r0 + f0), 0).xyz, texelFetch(vat_nrm, ivec2(col, r0 + f1), 0).xyz, k));
	}
#endif
	if (use_vertex_color) {
		// Vertex colours are authored as sRGB (CLAUDE.md lesson 2).
		COLOR.rgb = mix(pow((COLOR.rgb + vec3(0.055)) * (1.0 / 1.055), vec3(2.4)), COLOR.rgb * (1.0 / 12.92), lessThan(COLOR.rgb, vec3(0.04045)));
	}
	vec3 wn = normalize(mat3(MODEL_MATRIX) * NORMAL);
	world_up = wn.y;
#ifdef TRIPLANAR
	// Same tangent basis as BaseMaterial3D's triplanar mode.
	TANGENT = vec3(0.0, 0.0, -1.0) * abs(NORMAL.x);
	TANGENT += vec3(1.0, 0.0, 0.0) * abs(NORMAL.y);
	TANGENT += vec3(1.0, 0.0, 0.0) * abs(NORMAL.z);
	TANGENT = normalize(TANGENT);
	BINORMAL = vec3(0.0, 1.0, 0.0) * abs(NORMAL.x);
	BINORMAL += vec3(0.0, 0.0, -1.0) * abs(NORMAL.y);
	BINORMAL += vec3(0.0, 1.0, 0.0) * abs(NORMAL.z);
	BINORMAL = normalize(BINORMAL);
	tri_power = abs(wn);
	tri_power /= dot(tri_power, vec3(1.0));
	tri_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz * uv_scale;
	tri_pos *= vec3(1.0, -1.0, 1.0);
#endif
}

#ifdef TRIPLANAR
vec4 triplanar_tex(sampler2D s, vec3 w, vec3 p) {
	vec4 c = vec4(0.0);
	c += texture(s, p.xy) * w.z;
	c += texture(s, p.xz) * w.y;
	c += texture(s, p.zy * vec2(-1.0, 1.0)) * w.x;
	return c;
}
#endif

void fragment() {
	vec4 base = albedo_color;
	if (use_vertex_color) {
		base *= COLOR;
	}
#ifdef TEXTURED
#ifdef TRIPLANAR
	base *= triplanar_tex(albedo_tex, tri_power, tri_pos);
#else
	base *= texture(albedo_tex, UV);
#endif
#endif
	float up = world_up;
#ifdef FIX_NORMALS
	// The house models (CC-BY pack) ship without normals; the ones generated
	// on import are smoothed across corners and disagree between the
	// model's overlapping faces, which z-fight. In EO that hardly shows; in
	// daytime IR (sun term, no ambient) it was a speckle of hot and cold.
	// The models are flat-shaded low-poly: use the true face normal from
	// screen-space derivatives of the position, turned toward the camera.
	vec3 gn = normalize(cross(dFdx(VERTEX), dFdy(VERTEX)));
	if (dot(gn, VIEW) < 0.0) {
		gn = -gn;
	}
	NORMAL = gn;
	up = (INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).y;
#endif
	if (ir_camera(CAMERA_VISIBLE_LAYERS)) {
		int c = (ir_roof_class >= 0 && up > 0.7) ? ir_roof_class : ir_class_id;
		vec2 h = ir_class(c);
		ALBEDO = vec3(ir_absorb(h.y, base.rgb) * ir_sun_k);
		EMISSION = vec3(h.x);
#ifdef VEHICLE
		EMISSION += vec3(engine_heat * (0.40 * engine_mask + 0.08));
#endif
		ROUGHNESS = 1.0;
		METALLIC = 0.0;
		SPECULAR = 0.0;
	} else {
		ALBEDO = base.rgb;
		ROUGHNESS = roughness;
		METALLIC = metallic;
		SPECULAR = specular;
#ifdef NORMALMAP
#ifdef TRIPLANAR
		NORMAL_MAP = triplanar_tex(normal_tex, tri_power, tri_pos).rgb;
#else
		NORMAL_MAP = texture(normal_tex, UV).rgb;
#endif
		NORMAL_MAP_DEPTH = normal_scale;
#endif
	}
}
