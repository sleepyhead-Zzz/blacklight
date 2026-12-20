shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Slice 1.6 Daylight Manhattan avenue asphalt & concrete sidewalk shader.
// 24m-wide 4-lane N-S avenue (road_half_width = 12.0), 5.5m sidewalks (35m facade-to-facade),
// cross-streets at z = +/-54.0m (half-width = 9.0m).
// Dry/weathered daylight roughness (0.68..0.92), zero wet puddles or mirror SSR glare.

uniform sampler2D asphalt_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform sampler2D sidewalk_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sidewalk_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sidewalk_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 asphalt_tint : source_color = vec3(0.72, 0.73, 0.76);
uniform vec3 sidewalk_tint : source_color = vec3(0.80, 0.79, 0.76);
uniform vec3 marking_white : source_color = vec3(0.78, 0.79, 0.80);
uniform vec3 marking_yellow : source_color = vec3(0.86, 0.68, 0.22);
uniform float road_half_width = 12.0;
uniform float cross_street_z = 54.0;
uniform float cross_road_half_width = 9.0;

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

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 xz = world_pos.xz;
	float dist_cam = length(CAMERA_POSITION_WORLD - world_pos);
	// Distance fade prevents high-speed sprint moire and aliasing strobing.
	float fine_fade = 1.0 - smoothstep(28.0, 110.0, dist_cam);
	float paint_fade = 1.0 - smoothstep(85.0, 185.0, dist_cam);

	vec2 uv_road = xz * 0.18;
	vec2 uv_walk = xz * 0.25;

	vec3 road_alb = texture(asphalt_albedo, uv_road).rgb * asphalt_tint;
	vec3 road_nrm = texture(asphalt_normal, uv_road).rgb;
	float road_rgh = texture(asphalt_roughness, uv_road).r;

	vec3 walk_alb = texture(sidewalk_albedo, uv_walk).rgb * sidewalk_tint;
	vec3 walk_nrm = texture(sidewalk_normal, uv_walk).rgb;
	float walk_rgh = texture(sidewalk_roughness, uv_walk).r;

	float macro_wear = fbm(xz * 0.045);
	float mid_patch = value_noise(xz * 0.18 + vec2(11.4, -7.2));

	// Main N-S 24m avenue & dual E-W 18m cross-streets at z = +/-54m.
	float abs_z_cross = abs(abs(xz.y) - cross_street_z);
	float on_ns_road = 1.0 - smoothstep(road_half_width - 0.12, road_half_width + 0.12, abs(xz.x));
	float on_ew_road = 1.0 - smoothstep(cross_road_half_width - 0.12, cross_road_half_width + 0.12, abs_z_cross);
	float is_road = clamp(max(on_ns_road, on_ew_road), 0.0, 1.0);

	// Subtle dry tire-track darkening down the 4 N-S lanes (+/-3m, +/-9m) and E-W cross lanes (+/-4.5m).
	float ns_track_in = 1.0 - smoothstep(0.0, 1.15, abs(abs(xz.x) - 3.0));
	float ns_track_out = 1.0 - smoothstep(0.0, 1.15, abs(abs(xz.x) - 9.0));
	float ew_track = 1.0 - smoothstep(0.0, 1.25, abs(abs_z_cross - 4.5));
	float track_mask = clamp(max(max(ns_track_in, ns_track_out) * on_ns_road, ew_track * on_ew_road), 0.0, 1.0);

	// Lift base asphalt slightly for natural sunlit mid-gray concrete-asphalt tone.
	vec3 sunlit_road = mix(vec3(0.24, 0.248, 0.262), road_alb, 0.72);
	sunlit_road *= mix(0.90, 1.08, macro_wear) * (1.0 - track_mask * 0.11);

	// Subtle aggregate asphalt patchiness near shoulders.
	float shoulder_dust = smoothstep(road_half_width - 2.6, road_half_width, abs(xz.x)) * on_ns_road * (1.0 - on_ew_road);
	sunlit_road = mix(sunlit_road, sunlit_road * vec3(1.07, 1.05, 1.02), shoulder_dust * 0.35);

	// Warm-gray concrete sidewalk slabs with 4m expansion joints.
	vec2 slab_uv = abs(fract(xz * 0.25) - 0.5);
	float slab_seam = mix(1.0, 1.0 - smoothstep(0.472, 0.494, max(slab_uv.x, slab_uv.y)), fine_fade);
	float slab_var = value_noise(floor(xz * 0.25) * 0.37 + vec2(4.1, 9.3));
	vec3 sunlit_walk = mix(vec3(0.48, 0.475, 0.46), walk_alb, 0.68);
	sunlit_walk *= mix(0.92, 1.06, slab_var) * mix(0.82, 1.0, slab_seam);

	// Curb edge highlight & subtle gutter AO shadow where sidewalk meets asphalt.
	float curb_ns = (1.0 - smoothstep(0.0, 0.28, abs(abs(xz.x) - road_half_width))) * smoothstep(cross_road_half_width - 0.2, cross_road_half_width + 0.4, abs_z_cross);
	float curb_ew = (1.0 - smoothstep(0.0, 0.28, abs(abs_z_cross - cross_road_half_width))) * smoothstep(road_half_width - 0.2, road_half_width + 0.4, abs(xz.x));
	float curb = clamp(max(curb_ns, curb_ew), 0.0, 1.0);

	float gutter_ao_ns = (1.0 - smoothstep(0.0, 0.85, road_half_width - abs(xz.x))) * on_ns_road * (1.0 - on_ew_road);
	float gutter_ao_ew = (1.0 - smoothstep(0.0, 0.85, cross_road_half_width - abs_z_cross)) * on_ew_road * (1.0 - on_ns_road);
	float gutter_ao = clamp(max(gutter_ao_ns, gutter_ao_ew), 0.0, 1.0);

	// Subtle contact AO shadow right beside building facade base (|x| >= 17.5).
	float facade_ao = smoothstep(16.0, 17.5, abs(xz.x)) * (1.0 - is_road);

	vec3 col = mix(sunlit_walk, sunlit_road, is_road);
	col *= 1.0 - gutter_ao * 0.18;
	col *= 1.0 - facade_ao * 0.14;
	col = mix(col, vec3(0.54, 0.535, 0.52), curb * 0.58);

	// === NYC Road Markings ===
	float paint_wear = mix(0.68, 0.96, mid_patch) * paint_fade;
	// Clear intersection boxes around z = +/-54m.
	float outside_cross_ns = smoothstep(cross_road_half_width + 3.6, cross_road_half_width + 4.1, abs_z_cross);
	float outside_cross_ew = smoothstep(road_half_width + 3.6, road_half_width + 4.1, abs(xz.x));

	// Center double yellow solid lines on N-S avenue and E-W cross-streets.
	float ns_double_yellow = (1.0 - smoothstep(0.045, 0.09, abs(abs(xz.x) - 0.19))) * outside_cross_ns * on_ns_road;
	float ew_double_yellow = (1.0 - smoothstep(0.045, 0.09, abs(abs_z_cross - 0.19))) * outside_cross_ew * on_ew_road;
	float yellow_mask = clamp(max(ns_double_yellow, ew_double_yellow), 0.0, 1.0) * paint_wear * 0.88;
	col = mix(col, marking_yellow, yellow_mask);

	// 4-lane white dashed dividers at x = +/-6.0m on main avenue.
	float ns_dash_pattern = smoothstep(0.42, 0.46, fract(xz.y * 0.115)) * (1.0 - smoothstep(0.84, 0.88, fract(xz.y * 0.115)));
	float ns_lane_dash = ns_dash_pattern * (1.0 - smoothstep(0.04, 0.085, abs(abs(xz.x) - 6.0))) * outside_cross_ns * on_ns_road;

	// E-W lane guide dashes.
	float ew_dash_pattern = smoothstep(0.42, 0.46, fract(xz.x * 0.115)) * (1.0 - smoothstep(0.84, 0.88, fract(xz.x * 0.115)));
	float ew_lane_dash = ew_dash_pattern * (1.0 - smoothstep(0.04, 0.085, abs(abs_z_cross - 4.5))) * outside_cross_ew * on_ew_road;

	// Crisp wide white zebra crosswalks at both z = +/-54m intersections.
	float cw_band_ns = smoothstep(cross_road_half_width + 0.35, cross_road_half_width + 0.55, abs_z_cross)
		* (1.0 - smoothstep(cross_road_half_width + 2.9, cross_road_half_width + 3.1, abs_z_cross))
		* on_ns_road;
	float cw_stripes_ns = smoothstep(0.22, 0.27, abs(fract(xz.x * 0.62) - 0.5)) * cw_band_ns * step(abs(xz.x), road_half_width - 0.7);

	float cw_band_ew = smoothstep(road_half_width + 0.35, road_half_width + 0.55, abs(xz.x))
		* (1.0 - smoothstep(road_half_width + 2.9, road_half_width + 3.1, abs(xz.x)))
		* on_ew_road;
	float cw_stripes_ew = smoothstep(0.22, 0.27, abs(fract(abs_z_cross * 0.62) - 0.5)) * cw_band_ew * step(abs_z_cross, cross_road_half_width - 0.6);

	// White stop bars just before crosswalks.
	float stop_ns = (1.0 - smoothstep(0.14, 0.26, abs(abs_z_cross - (cross_road_half_width + 3.55))))
		* step(abs(xz.x), road_half_width - 0.5) * on_ns_road;
	float stop_ew = (1.0 - smoothstep(0.14, 0.26, abs(abs(xz.x) - (road_half_width + 3.55))))
		* step(abs_z_cross, cross_road_half_width - 0.5) * on_ew_road;

	// Outer curb edge white shoulder lines.
	float shoulder_line = (1.0 - smoothstep(0.03, 0.075, abs(abs(xz.x) - (road_half_width - 0.45)))) * outside_cross_ns * on_ns_road;

	float white_mask = clamp(max(
		max(max(ns_lane_dash, ew_lane_dash), shoulder_line * 0.55),
		max(max(cw_stripes_ns, cw_stripes_ew), max(stop_ns, stop_ew))
	), 0.0, 1.0);
	col = mix(col, marking_white, white_mask * paint_wear * 0.80);

	// Cast-iron NYC manhole covers spaced cleanly along the avenue.
	vec2 mh_d1 = xz - vec2(-3.2, -12.0);
	vec2 mh_d2 = xz - vec2(4.2, -32.0);
	vec2 mh_d3 = xz - vec2(-4.4, 24.0);
	vec2 mh_d4 = xz - vec2(3.6, -72.0);
	float mh_min = min(min(length(mh_d1), length(mh_d2)), min(length(mh_d3), length(mh_d4)));
	float is_manhole = (1.0 - smoothstep(0.42, 0.48, mh_min)) * is_road;
	float mh_rim = (1.0 - smoothstep(0.35, 0.45, abs(mh_min - 0.42) * 8.0)) * is_manhole;
	col = mix(col, vec3(0.16, 0.165, 0.175), is_manhole * 0.90);
	col += vec3(0.06, 0.06, 0.065) * mh_rim;

	// Dry weathered daylight roughness: strictly 0.68..0.92 (no puddles/glare!).
	float road_final_rgh = clamp(mix(0.76, road_rgh * 0.34 + 0.64, 0.72), 0.68, 0.90);
	float walk_final_rgh = clamp(mix(0.84, walk_rgh * 0.24 + 0.72, 0.68), 0.74, 0.92);
	float final_rgh = mix(walk_final_rgh, road_final_rgh, is_road);
	final_rgh = mix(final_rgh, 0.56, is_manhole);
	// Road paint is slightly more matte-chalky than sealed aggregate.
	final_rgh = mix(final_rgh, 0.80, max(yellow_mask, white_mask) * 0.65);

	vec3 base_nrm = mix(walk_nrm, road_nrm, is_road);
	vec3 flat_nrm = vec3(0.5, 0.5, 1.0);
	vec3 final_nrm = mix(flat_nrm, base_nrm, fine_fade * 0.75);

	ALBEDO = col;
	NORMAL_MAP = final_nrm;
	NORMAL_MAP_DEPTH = mix(0.58, 0.45, is_road);
	ROUGHNESS = final_rgh;
	METALLIC = mix(0.02, 0.36, is_manhole);
	SPECULAR = mix(0.24, 0.30, is_road);
}
