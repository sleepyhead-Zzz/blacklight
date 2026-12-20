shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Slice 1.5 Rain-slicked Manhattan dusk asphalt & puddle shader.
// Combines real Poly Haven PBR maps, distance-faded detail (anti-motion-sickness),
// low-roughness SSR rain puddles with subtle animated raindrop ripples,
// weathered NYC lane paint, crosswalks, curbs, and cast-iron manhole covers.

uniform sampler2D asphalt_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform sampler2D sidewalk_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sidewalk_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sidewalk_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 asphalt_tint : source_color = vec3(0.42, 0.44, 0.49);
uniform vec3 sidewalk_tint : source_color = vec3(0.54, 0.56, 0.60);
uniform vec3 marking_white : source_color = vec3(0.48, 0.49, 0.51);
uniform vec3 marking_amber : source_color = vec3(0.54, 0.40, 0.16);
uniform float road_half_width = 7.8;
uniform float puddle_coverage = 0.56;
uniform float rain_ripple_strength = 0.22;

varying vec3 world_pos;

float hash21(vec2 p) {
	p = fract(p * vec2(234.34, 435.345));
	p += dot(p, p + 34.23);
	return fract(p.x * p.y);
}

float value_noise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	vec2 u = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), u.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), u.x),
		u.y
	);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * value_noise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

vec2 rain_ripples(vec2 p, float t) {
	vec2 cell = floor(p);
	vec2 local = fract(p) - 0.5;
	float rnd = hash21(cell + vec2(17.3, 41.7));
	float phase = fract(t * 0.85 + rnd);
	vec2 center = (vec2(hash21(cell + vec2(3.1, 7.9)), hash21(cell + vec2(11.5, 2.3))) - 0.5) * 0.35;
	vec2 d = local - center;
	float dist = length(d);
	float ring = sin((dist - phase * 0.42) * 58.0);
	float env = exp(-abs(dist - phase * 0.42) * 20.0) * (1.0 - phase) * step(dist, 0.46);
	vec2 dir = dist > 0.001 ? d / dist : vec2(0.0);
	return dir * ring * env;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 xz = world_pos.xz;
	float dist_cam = length(CAMERA_POSITION_WORLD - world_pos);
	// Smoothly attenuate high-frequency tiling at distance to prevent sprint moire/strobing.
	float fine_fade = 1.0 - smoothstep(22.0, 88.0, dist_cam);

	vec2 uv_road = xz * 0.22;
	vec2 uv_walk = xz * 0.28;

	vec3 road_alb = texture(asphalt_albedo, uv_road).rgb * asphalt_tint;
	vec3 road_nrm = texture(asphalt_normal, uv_road).rgb;
	float road_rgh = texture(asphalt_roughness, uv_road).r;

	vec3 walk_alb = texture(sidewalk_albedo, uv_walk).rgb * sidewalk_tint;
	vec3 walk_nrm = texture(sidewalk_normal, uv_walk).rgb;
	float walk_rgh = texture(sidewalk_roughness, uv_walk).r;

	float macro_wear = fbm(xz * 0.065);
	float mid_patch = value_noise(xz * 0.26 + vec2(11.4, -7.2));

	float on_ns_road = 1.0 - smoothstep(road_half_width - 0.14, road_half_width + 0.14, abs(xz.x));
	float on_ew_road = 1.0 - smoothstep(road_half_width - 0.14, road_half_width + 0.14, abs(xz.y));
	float is_road = clamp(max(on_ns_road, on_ew_road), 0.0, 1.0);

	// Darken tire tracks slightly and add organic oil/wear patches near center intersection.
	float ns_tracks = (1.0 - smoothstep(0.0, 1.35, abs(abs(xz.x) - 3.6))) * on_ns_road;
	float ew_tracks = (1.0 - smoothstep(0.0, 1.35, abs(abs(xz.y) - 3.6))) * on_ew_road;
	float track_mask = clamp(max(ns_tracks, ew_tracks), 0.0, 1.0);
	road_alb *= mix(0.86, 1.08, macro_wear) * (1.0 - track_mask * 0.18);

	// Sidewalk concrete slabs (4m expansion joints) with soft rain dampening.
	vec2 slab_uv = abs(fract(xz * 0.25) - 0.5);
	float slab_seam = (1.0 - smoothstep(0.47, 0.495, max(slab_uv.x, slab_uv.y))) * fine_fade;
	walk_alb *= mix(0.86, 1.08, macro_wear) * mix(0.76, 1.0, slab_seam);

	// Curb transition strip where road meets sidewalk.
	float curb_ns = (1.0 - smoothstep(0.0, 0.34, abs(abs(xz.x) - road_half_width))) * step(road_half_width - 0.3, abs(xz.y));
	float curb_ew = (1.0 - smoothstep(0.0, 0.34, abs(abs(xz.y) - road_half_width))) * step(road_half_width - 0.3, abs(xz.x));
	float curb = clamp(max(curb_ns, curb_ew), 0.0, 1.0);

	vec3 col = mix(walk_alb, road_alb, is_road);
	col = mix(col, walk_alb * 1.15, curb * 0.55);

	// Weathered NYC road paint markings (double amber centerline, dashes, crosswalks, stop bars).
	float paint_wear = mix(0.46, 0.90, mid_patch) * (1.0 - smoothstep(65.0, 125.0, dist_cam));
	float outside_box_ns = smoothstep(11.2, 11.8, abs(xz.y));
	float outside_box_ew = smoothstep(11.2, 11.8, abs(xz.x));

	float ns_center_line = (1.0 - smoothstep(0.04, 0.10, abs(abs(xz.x) - 0.20))) * outside_box_ns * on_ns_road;
	float ew_center_line = (1.0 - smoothstep(0.04, 0.10, abs(abs(xz.y) - 0.20))) * outside_box_ew * on_ew_road;
	float amber_mask = clamp(max(ns_center_line, ew_center_line), 0.0, 1.0) * paint_wear * 0.78;
	col = mix(col, marking_amber, amber_mask);

	float ns_dash = step(0.45, fract(xz.y * 0.14)) * (1.0 - smoothstep(0.03, 0.09, abs(abs(xz.x) - 3.9))) * outside_box_ns * on_ns_road;
	float ew_dash = step(0.45, fract(xz.x * 0.14)) * (1.0 - smoothstep(0.03, 0.09, abs(abs(xz.y) - 3.9))) * outside_box_ew * on_ew_road;

	float cw_band_ns = smoothstep(8.1, 8.3, abs(xz.y)) * (1.0 - smoothstep(10.5, 10.7, abs(xz.y))) * on_ns_road;
	float cw_stripes_ns = smoothstep(0.28, 0.34, abs(fract(xz.x * 0.72) - 0.5)) * cw_band_ns * step(abs(xz.x), road_half_width - 0.6);

	float cw_band_ew = smoothstep(8.1, 8.3, abs(xz.x)) * (1.0 - smoothstep(10.5, 10.7, abs(xz.x))) * on_ew_road;
	float cw_stripes_ew = smoothstep(0.28, 0.34, abs(fract(xz.y * 0.72) - 0.5)) * cw_band_ew * step(abs(xz.y), road_half_width - 0.6);

	float stop_ns = (1.0 - smoothstep(0.08, 0.20, abs(abs(xz.y) - 11.1))) * step(abs(xz.x), road_half_width - 0.5) * on_ns_road;
	float stop_ew = (1.0 - smoothstep(0.08, 0.20, abs(abs(xz.x) - 11.1))) * step(abs(xz.y), road_half_width - 0.5) * on_ew_road;

	float white_mask = clamp(max(max(ns_dash, ew_dash), max(max(cw_stripes_ns, cw_stripes_ew), max(stop_ns, stop_ew))), 0.0, 1.0);
	col = mix(col, marking_white, white_mask * paint_wear * 0.66);

	// Four cast-iron NYC manhole covers at intersection approaches.
	vec2 mh_d1 = xz - vec2(-3.2, -5.0);
	vec2 mh_d2 = xz - vec2(4.4, -14.5);
	vec2 mh_d3 = xz - vec2(-4.8, 12.6);
	vec2 mh_d4 = xz - vec2(14.0, 2.8);
	float mh_min = min(min(length(mh_d1), length(mh_d2)), min(length(mh_d3), length(mh_d4)));
	float is_manhole = 1.0 - smoothstep(0.42, 0.48, mh_min);
	float mh_rim = (1.0 - smoothstep(0.38, 0.46, abs(mh_min - 0.42) * 8.0)) * is_manhole;
	col = mix(col, vec3(0.06, 0.062, 0.068), is_manhole * 0.92);
	col += vec3(0.04, 0.042, 0.045) * mh_rim;

	// Rain puddles concentrated along road low spots, tire tracks, and curb edges.
	float curb_pool = (1.0 - smoothstep(0.0, 2.8, abs(abs(xz.x) - road_half_width))) * on_ns_road
		+ (1.0 - smoothstep(0.0, 2.8, abs(abs(xz.y) - road_half_width))) * on_ew_road;
	curb_pool = clamp(curb_pool, 0.0, 1.0);
	float puddle_noise = fbm(xz * 0.085 + vec2(3.7, -9.2));
	float puddle_bias = track_mask * 0.14 + curb_pool * 0.18 + 0.08;
	float puddle_raw = smoothstep(puddle_coverage, puddle_coverage + 0.14, puddle_noise + puddle_bias);
	float puddle_road = puddle_raw * is_road * (1.0 - is_manhole);
	// Sparse shallow damp sheen puddles on sidewalks too.
	float puddle_walk = smoothstep(puddle_coverage + 0.10, puddle_coverage + 0.24, puddle_noise) * (1.0 - is_road) * 0.7;
	float puddle = clamp(max(puddle_road, puddle_walk), 0.0, 1.0);

	// Wet darkening inside puddles so SSR sky/lamp/crimson reflections pop strongly.
	col *= mix(1.0, 0.56, puddle);

	// Base damp roughness vs silky rain puddle roughness (clamped >= 0.08 to prevent blinding specular glare blobs).
	float base_rgh = mix(clamp(walk_rgh * 0.78 + 0.26, 0.44, 0.80), clamp(road_rgh * 0.72 + 0.24, 0.36, 0.66), is_road);
	base_rgh = mix(base_rgh, 0.46, is_manhole);
	float final_rgh = mix(base_rgh, 0.085, puddle);

	// Blend base normal map, flatten in puddles, and add animated raindrop ripples.
	vec3 base_nrm = mix(walk_nrm, road_nrm, is_road);
	vec3 flat_nrm = vec3(0.5, 0.5, 1.0);
	vec2 rip = (rain_ripples(xz * 1.45, TIME) + rain_ripples(xz * 2.15 + vec2(4.7, 2.9), TIME * 1.17)) * fine_fade * puddle * rain_ripple_strength;
	vec3 puddle_nrm = normalize(vec3(rip.x, rip.y, 1.0)) * 0.5 + 0.5;
	vec3 final_nrm = mix(mix(flat_nrm, base_nrm, fine_fade * 0.85), puddle_nrm, puddle * 0.92);

	ALBEDO = col;
	NORMAL_MAP = final_nrm;
	NORMAL_MAP_DEPTH = mix(0.95, 0.62, puddle);
	ROUGHNESS = final_rgh;
	METALLIC = mix(0.03, 0.35, is_manhole);
	SPECULAR = mix(0.42, 0.88, puddle);
}
