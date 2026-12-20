shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Lightweight distant Manhattan skyline shader for MultiMeshInstance3D rings.
// Provides atmospheric dark skyscraper silhouettes, sparse warm/cool window clusters,
// and crisp blending into dusk volumetric fog.

uniform vec3 body_color : source_color = vec3(0.055, 0.064, 0.082);
uniform vec3 warm_light : source_color = vec3(1.0, 0.72, 0.36);
uniform vec3 cool_light : source_color = vec3(0.58, 0.76, 0.96);
uniform float emission_strength = 1.1;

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

	float fx = fract(u / 3.4);
	float fy = fract(v / 3.8);
	float pane = step(0.18, fx) * step(fx, 0.82) * step(0.32, fy) * step(fy, 0.84);

	vec2 cell = vec2(floor(u / 3.4) + tower_seed * 19.0, floor(v / 3.8) + tower_seed * 41.0);
	float h_lit = hash21(cell);
	float h_band = hash21(vec2(tower_seed * 7.0, floor(v / 14.0)));
	float h_tone = hash21(cell + vec2(37.1, 13.7));

	float lit = step(0.84 - h_band * 0.14, h_lit) * pane * (1.0 - is_roof) * smoothstep(2.0, 9.0, v);
	vec3 lc = mix(warm_light, cool_light, step(0.6, h_tone));

	// Fade lights softly toward ground fog and high silhouette.
	float ground_fade = smoothstep(0.0, 12.0, v);
	ALBEDO = mix(body_color, body_color * 0.65, is_roof);
	ROUGHNESS = 0.86;
	METALLIC = 0.08;
	EMISSION = lc * lit * emission_strength * ground_fade;
}
