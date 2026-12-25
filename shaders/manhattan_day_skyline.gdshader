shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Slice 1.6 Daylight Manhattan distant skyline shader for MultiMeshInstance3D.
// Zero glowing nighttime squares (EMISSION = vec3(0.0)).
// Low-contrast cool blue-gray silhouettes with subtle horizontal window bands,
// stepped tonal variation per INSTANCE_CUSTOM.x, and atmospheric mist blend.

uniform vec3 base_cool_dark : source_color = vec3(0.28, 0.33, 0.40);
uniform vec3 base_cool_light : source_color = vec3(0.46, 0.52, 0.59);
uniform vec3 horizon_mist : source_color = vec3(0.54, 0.58, 0.63);
uniform float mist_start = 155.0;
uniform float mist_end = 480.0;

varying vec3 world_pos;
varying vec3 world_normal;
varying float tower_seed;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 43.17);
	return fract(p.x * p.y);
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
	tower_seed = INSTANCE_CUSTOM.x;
}

void fragment() {
	vec3 n = abs(world_normal);
	float is_roof = smoothstep(0.65, 0.85, n.y);
	float u = (n.x > 0.5) ? world_pos.z : world_pos.x;
	float v = max(world_pos.y, 0.0);

	// Per-tower stepped architectural tone.
	float tone_step = floor(hash21(vec2(tower_seed * 1.7, 3.1)) * 4.0) / 3.0;
	vec3 body = mix(base_cool_dark, base_cool_light, tone_step);

	// Crisp dark horizontal window bands + vertical mullions (zero emission!).
	float fy = fract(v / 4.2);
	float fx = fract(u / 3.8);
	float band_mask = step(0.28, fy) * step(fy, 0.78) * (1.0 - is_roof);
	float mullion_mask = step(0.16, fx) * step(fx, 0.84);
	float floor_var = 0.84 + 0.16 * hash21(vec2(floor(v / 4.2) + tower_seed, floor(u / 12.0)));
	vec3 facade_col = mix(body, body * 0.62 * floor_var, band_mask * mullion_mask * 0.68);

	// Slightly lighter flat roof cap for readable sunlit city silhouette.
	vec3 roof_col = body * 1.06;
	vec3 col = mix(facade_col, roof_col, is_roof);

	// Atmospheric perspective distance blend into cool slate-blue horizon mist.
	float dist_cam = length(CAMERA_POSITION_WORLD - world_pos);
	float mist_t = smoothstep(mist_start, mist_end, dist_cam);
	col = mix(col, horizon_mist, mist_t * 0.82);

	ALBEDO = col;
	ROUGHNESS = mix(0.68, 0.86, mist_t);
	METALLIC = mix(0.14, 0.04, mist_t);
	SPECULAR = 0.32;
	EMISSION = vec3(0.0);
}
