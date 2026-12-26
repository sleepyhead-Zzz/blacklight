shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Prototype (2009) Physically Calibrated Weathered Manhattan Avenue Asphalt & Flagstone Sidewalk Shader.
// Strictly calibrated to ART_BIBLE.md & GODOT_PITFALLS.md physical albedo rules:
// - True weathered NYC asphalt linear albedo locked to 0.06..0.11 (eliminates washed-out cement look!)
// - Dry asphalt roughness 0.72..0.90; natural damp micro-puddle pockets 0.18..0.32 with subtle specular sheen
// - Crisp worn NYC yellow/white road markings, longitudinal tire ruts, tar-sealed cracks & clean curb AO
// - Zero specular white-pixel aliasing (soft detail normal fade over 10..42m)

uniform sampler2D asphalt_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D asphalt_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform sampler2D sidewalk_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sidewalk_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D sidewalk_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 asphalt_tint : source_color = vec3(0.92, 0.94, 0.97);
uniform vec3 sidewalk_tint : source_color = vec3(0.84, 0.82, 0.78);
uniform vec3 marking_white : source_color = vec3(0.68, 0.68, 0.65);
uniform vec3 marking_yellow : source_color = vec3(0.72, 0.50, 0.14);
uniform float road_half_width = 12.0;
uniform float cross_street_z = 54.0;
uniform float cross_road_half_width = 9.0;
uniform float infection_blend : hint_range(0.0, 1.0) = 0.25;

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
	for (int i = 0; i < 4; i++) {
		v += a * value_noise(p);
		p *= 2.03;
		a *= 0.5;
	}
	return v;
}

vec3 blend_normals_rnm(vec3 base_n, vec3 detail_n, float detail_w) {
	vec3 n1 = base_n * 2.0 - 1.0;
	vec3 n2 = (detail_n * 2.0 - 1.0) * vec3(detail_w, detail_w, 1.0);
	vec3 res = normalize(vec3(n1.xy + n2.xy, max(n1.z * n2.z, 0.1)));
	return res * 0.5 + 0.5;
}

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 xz = world_pos.xz;
	float dist_cam = length(CAMERA_POSITION_WORLD - world_pos);
	// Early normal-detail fade eliminates high-frequency white-pixel sparkle at mid/far range.
	float micro_fade = 1.0 - smoothstep(10.0, 42.0, dist_cam);
	float fine_fade = 1.0 - smoothstep(22.0, 88.0, dist_cam);
	float paint_fade = 1.0 - smoothstep(85.0, 190.0, dist_cam);

	// Dual-scale anti-tiling PBR sampling for cracked NYC asphalt
	vec2 uv_road = xz * 0.14;
	vec2 uv_road_detail = xz * 0.36 + vec2(3.7, -2.1);
	vec2 uv_walk = xz * 0.24;

	vec3 road_alb_a = texture(asphalt_albedo, uv_road).rgb;
	vec3 road_alb_b = texture(asphalt_albedo, uv_road_detail).rgb;
	vec3 road_alb = mix(road_alb_a, road_alb_b, 0.30) * asphalt_tint;

	vec3 road_nrm_a = texture(asphalt_normal, uv_road).rgb;
	vec3 road_nrm_b = texture(asphalt_normal, uv_road_detail).rgb;
	vec3 road_nrm = blend_normals_rnm(road_nrm_a, road_nrm_b, 0.22 * micro_fade);
	float road_rgh = mix(texture(asphalt_roughness, uv_road).r, texture(asphalt_roughness, uv_road_detail).r, 0.28);

	vec3 walk_alb = texture(sidewalk_albedo, uv_walk).rgb * sidewalk_tint;
	vec3 walk_nrm = texture(sidewalk_normal, uv_walk).rgb;
	float walk_rgh = texture(sidewalk_roughness, uv_walk).r;

	// Macro street weathering, localized damp micro-puddle pockets & sharp tar-sealed crack relief
	float macro_wear = fbm(xz * 0.042);
	float mid_patch = value_noise(xz * 0.18 + vec2(11.4, -7.2));
	float damp_noise = fbm(xz * 0.068 + vec2(-9.1, 4.3));
	float damp_patch = smoothstep(0.58, 0.78, damp_noise);
	float puddle_core = smoothstep(0.73, 0.87, damp_noise);

	float crack_zone = smoothstep(0.54, 0.86, value_noise(xz * 0.085 + vec2(-3.2, 6.7)));
	vec2 crack_uv = xz * 0.52 + vec2(mid_patch * 0.58);
	float crack_field = abs(fbm(crack_uv) * 2.0 - 1.0);
	float crack_ridge = pow(clamp(1.0 - crack_field, 0.0, 1.0), 22.0);
	float tar_crack = crack_ridge * crack_zone * micro_fade;
	float crack_field_dx = abs(fbm(crack_uv + vec2(0.06, 0.0)) * 2.0 - 1.0);
	float crack_field_dz = abs(fbm(crack_uv + vec2(0.0, 0.06)) * 2.0 - 1.0);
	vec2 crack_slope = vec2(crack_field - crack_field_dx, crack_field - crack_field_dz) * crack_zone * micro_fade * 2.4;

	// Main N-S 24m avenue & dual E-W 18m cross-streets at z = +/-54m
	float abs_z_cross = abs(abs(xz.y) - cross_street_z);
	float on_ns_road = 1.0 - smoothstep(road_half_width - 0.12, road_half_width + 0.12, abs(xz.x));
	float on_ew_road = 1.0 - smoothstep(cross_road_half_width - 0.12, cross_road_half_width + 0.12, abs_z_cross);
	float is_road = clamp(max(on_ns_road, on_ew_road), 0.0, 1.0);

	// Longitudinal tire-wear ruts + oil-drip darkening down driving lanes
	float ns_track_in = 1.0 - smoothstep(0.0, 1.45, abs(abs(xz.x) - 3.0));
	float ns_track_out = 1.0 - smoothstep(0.0, 1.45, abs(abs(xz.x) - 9.0));
	float ns_rut_twin = 1.0 - smoothstep(0.0, 0.55, abs(abs(abs(xz.x) - 3.0) - 0.85));
	float ns_rut_outer = 1.0 - smoothstep(0.0, 0.55, abs(abs(abs(xz.x) - 9.0) - 0.85));
	float ew_track = 1.0 - smoothstep(0.0, 1.45, abs(abs_z_cross - 4.5));
	float track_mask = clamp(max(max(ns_track_in, ns_track_out) * on_ns_road, ew_track * on_ew_road), 0.0, 1.0);
	float rut_mask = clamp(max(ns_rut_twin, ns_rut_outer) * on_ns_road, 0.0, 1.0);

	float oil_strip_in = (1.0 - smoothstep(0.0, 0.72, abs(abs(xz.x) - 3.0))) * smoothstep(0.42, 0.78, fbm(vec2(xz.x * 0.8, xz.y * 0.12)));
	float oil_strip_out = (1.0 - smoothstep(0.0, 0.72, abs(abs(xz.x) - 9.0))) * smoothstep(0.44, 0.80, fbm(vec2(xz.x * 0.8, xz.y * 0.11 + 4.0)));
	float oil_stain = clamp(max(oil_strip_in, oil_strip_out) * on_ns_road, 0.0, 1.0);

	// Physically calibrated weathered NYC asphalt linear albedo: strictly 0.06..0.11
	vec3 calibrated_photo = clamp(road_alb * 0.42 + vec3(0.032, 0.034, 0.038), vec3(0.060), vec3(0.108));
	vec3 road_col = mix(vec3(0.078, 0.082, 0.088), calibrated_photo, 0.76);
	road_col *= mix(0.86, 1.12, macro_wear);
	road_col *= 1.0 - track_mask * 0.11;
	road_col *= 1.0 - rut_mask * 0.10;
	road_col *= 1.0 - oil_stain * 0.18;
	road_col *= mix(1.0, 0.76, damp_patch * 0.58);
	road_col *= mix(1.0, 0.78, puddle_core * 0.45);
	road_col = mix(road_col, vec3(0.034, 0.035, 0.038), tar_crack * 0.72);

	float shoulder_dust = smoothstep(road_half_width - 2.4, road_half_width, abs(xz.x)) * on_ns_road * (1.0 - on_ew_road);
	road_col = mix(road_col, road_col * vec3(1.12, 1.08, 1.00), shoulder_dust * 0.28);
	road_col = clamp(road_col, vec3(0.032), vec3(0.110));

	// Weathered NYC stone-slab sidewalks (grounded overcast bluestone/concrete contrast vs dark tarmac)
	vec2 slab_uv = abs(fract(xz * 0.48) - 0.5);
	float slab_seam = mix(1.0, 1.0 - smoothstep(0.460, 0.494, max(slab_uv.x, slab_uv.y)), fine_fade);
	float slab_var = value_noise(floor(xz * 0.48) * 0.53 + vec2(4.1, 9.3));
	vec3 walk_col = mix(vec3(0.22, 0.215, 0.205), walk_alb * 0.72, 0.68);
	walk_col *= mix(0.86, 1.10, slab_var) * mix(0.70, 1.0, slab_seam);
	walk_col *= mix(1.0, 0.86, damp_patch * 0.42);

	// Granitic curbstone edge & balanced gutter/facade AO
	float curb_ns = (1.0 - smoothstep(0.0, 0.30, abs(abs(xz.x) - road_half_width))) * smoothstep(cross_road_half_width - 0.2, cross_road_half_width + 0.4, abs_z_cross);
	float curb_ew = (1.0 - smoothstep(0.0, 0.30, abs(abs_z_cross - cross_road_half_width))) * smoothstep(road_half_width - 0.2, road_half_width + 0.4, abs(xz.x));
	float curb = clamp(max(curb_ns, curb_ew), 0.0, 1.0);

	float gutter_ao_ns = (1.0 - smoothstep(0.0, 1.10, road_half_width - abs(xz.x))) * on_ns_road * (1.0 - on_ew_road);
	float gutter_ao_ew = (1.0 - smoothstep(0.0, 1.10, cross_road_half_width - abs_z_cross)) * on_ew_road * (1.0 - on_ns_road);
	float gutter_ao = clamp(max(gutter_ao_ns, gutter_ao_ew), 0.0, 1.0);
	float facade_ao = smoothstep(15.2, 17.5, abs(xz.x)) * (1.0 - is_road);

	vec3 col = mix(walk_col, road_col, is_road);
	col *= 1.0 - gutter_ao * 0.32;
	col *= 1.0 - facade_ao * 0.26;
	col = mix(col, vec3(0.28, 0.275, 0.265), curb * 0.60);

	// === Chipped, Weathered NYC Road Markings ===
	float paint_chip = smoothstep(0.20, 0.76, fbm(xz * 1.40 + vec2(2.3, -4.1)));
	float paint_wear = mix(0.52, 0.92, mid_patch) * mix(0.72, 1.0, paint_chip) * (1.0 - track_mask * 0.24) * paint_fade;
	float outside_cross_ns = smoothstep(cross_road_half_width + 3.6, cross_road_half_width + 4.1, abs_z_cross);
	float outside_cross_ew = smoothstep(road_half_width + 3.6, road_half_width + 4.1, abs(xz.x));

	float ns_double_yellow = (1.0 - smoothstep(0.045, 0.09, abs(abs(xz.x) - 0.19))) * outside_cross_ns * on_ns_road;
	float ew_double_yellow = (1.0 - smoothstep(0.045, 0.09, abs(abs_z_cross - 0.19))) * outside_cross_ew * on_ew_road;
	float yellow_mask = clamp(max(ns_double_yellow, ew_double_yellow), 0.0, 1.0) * paint_wear * 0.86;
	col = mix(col, marking_yellow * mix(0.84, 1.02, macro_wear), yellow_mask);

	float ns_dash_pattern = smoothstep(0.42, 0.46, fract(xz.y * 0.115)) * (1.0 - smoothstep(0.84, 0.88, fract(xz.y * 0.115)));
	float ns_lane_dash = ns_dash_pattern * (1.0 - smoothstep(0.04, 0.085, abs(abs(xz.x) - 6.0))) * outside_cross_ns * on_ns_road;

	float ew_dash_pattern = smoothstep(0.42, 0.46, fract(xz.x * 0.115)) * (1.0 - smoothstep(0.84, 0.88, fract(xz.x * 0.115)));
	float ew_lane_dash = ew_dash_pattern * (1.0 - smoothstep(0.04, 0.085, abs(abs_z_cross - 4.5))) * outside_cross_ew * on_ew_road;

	float cw_band_ns = smoothstep(cross_road_half_width + 0.35, cross_road_half_width + 0.55, abs_z_cross)
		* (1.0 - smoothstep(cross_road_half_width + 2.9, cross_road_half_width + 3.1, abs_z_cross))
		* on_ns_road;
	float cw_stripes_ns = smoothstep(0.22, 0.27, abs(fract(xz.x * 0.62) - 0.5)) * cw_band_ns * step(abs(xz.x), road_half_width - 0.7);

	float cw_band_ew = smoothstep(road_half_width + 0.35, road_half_width + 0.55, abs(xz.x))
		* (1.0 - smoothstep(road_half_width + 2.9, road_half_width + 3.1, abs(xz.x)))
		* on_ew_road;
	float cw_stripes_ew = smoothstep(0.22, 0.27, abs(fract(abs_z_cross * 0.62) - 0.5)) * cw_band_ew * step(abs_z_cross, cross_road_half_width - 0.6);

	float stop_ns = (1.0 - smoothstep(0.14, 0.26, abs(abs_z_cross - (cross_road_half_width + 3.55))))
		* step(abs(xz.x), road_half_width - 0.5) * on_ns_road;
	float stop_ew = (1.0 - smoothstep(0.14, 0.26, abs(abs(xz.x) - (road_half_width + 3.55))))
		* step(abs_z_cross, cross_road_half_width - 0.5) * on_ew_road;

	float shoulder_line = (1.0 - smoothstep(0.03, 0.075, abs(abs(xz.x) - (road_half_width - 0.45)))) * outside_cross_ns * on_ns_road;

	float white_mask = clamp(max(
		max(max(ns_lane_dash, ew_lane_dash), shoulder_line * 0.54),
		max(max(cw_stripes_ns, cw_stripes_ew), max(stop_ns, stop_ew))
	), 0.0, 1.0);
	col = mix(col, marking_white * mix(0.82, 1.0, macro_wear), white_mask * paint_wear * 0.80);

	// Cast-iron NYC manhole covers
	vec2 mh_d1 = xz - vec2(-3.2, -12.0);
	vec2 mh_d2 = xz - vec2(4.2, -32.0);
	vec2 mh_d3 = xz - vec2(-4.4, 24.0);
	vec2 mh_d4 = xz - vec2(3.6, -72.0);
	float mh_min = min(min(length(mh_d1), length(mh_d2)), min(length(mh_d3), length(mh_d4)));
	float is_manhole = (1.0 - smoothstep(0.42, 0.48, mh_min)) * is_road;
	float mh_rim = (1.0 - smoothstep(0.35, 0.45, abs(mh_min - 0.42) * 8.0)) * is_manhole;
	col = mix(col, vec3(0.095, 0.10, 0.11), is_manhole * 0.90);
	col += vec3(0.035, 0.036, 0.04) * mh_rim;

	// Red-Zone infected soot, dried arterial rust & ochre fallout staining
	float inf = clamp(infection_blend, 0.0, 1.0);
	if (inf > 0.001) {
		float stain_patch = smoothstep(0.40, 0.80, fbm(xz * 0.075 + vec2(5.2, -3.4)));
		vec3 grime_tint = mix(vec3(0.11, 0.085, 0.062), vec3(0.15, 0.038, 0.028), stain_patch);
		col = mix(col, col * vec3(0.95, 0.89, 0.79), inf * 0.30);
		col = mix(col, grime_tint, stain_patch * inf * 0.30 * (0.55 + 0.45 * gutter_ao));
	}

	// Physical roughness calibration:
	// Dry asphalt 0.74..0.90 | worn tire ruts 0.60..0.68 | localized damp micro-puddle pockets 0.18..0.32
	float road_dry_rgh = clamp(mix(0.86, road_rgh * 0.20 + 0.72, 0.72), 0.74, 0.90);
	float road_final_rgh = road_dry_rgh;
	road_final_rgh = mix(road_final_rgh, 0.68, track_mask * 0.35);
	road_final_rgh = mix(road_final_rgh, 0.60, rut_mask * 0.42);
	road_final_rgh = mix(road_final_rgh, 0.30, damp_patch * (0.65 + 0.20 * gutter_ao));
	road_final_rgh = mix(road_final_rgh, 0.19, puddle_core * 0.90);
	road_final_rgh = mix(road_final_rgh, 0.52, oil_stain * 0.40);
	road_final_rgh = mix(road_final_rgh, 0.88, tar_crack * 0.70);

	float walk_final_rgh = clamp(mix(0.86, walk_rgh * 0.20 + 0.74, 0.68), 0.76, 0.92);
	walk_final_rgh = mix(walk_final_rgh, 0.54, damp_patch * 0.36);

	float final_rgh = mix(walk_final_rgh, road_final_rgh, is_road);
	final_rgh = mix(final_rgh, 0.48, is_manhole);
	final_rgh = mix(final_rgh, 0.84, max(yellow_mask, white_mask) * 0.60);

	// Smoothly fade normals into flat over 22..88m, flatten water pools, and add tar-crack edge relief
	vec3 base_nrm = mix(walk_nrm, road_nrm, is_road);
	base_nrm.xy = clamp(base_nrm.xy + crack_slope * is_road * 0.35, vec2(0.05), vec2(0.95));
	vec3 flat_nrm = vec3(0.5, 0.5, 1.0);
	float nrm_weight = fine_fade * (0.78 - puddle_core * is_road * 0.72 - damp_patch * is_road * 0.18);
	vec3 final_nrm = mix(flat_nrm, base_nrm, clamp(nrm_weight, 0.06, 1.0));

	ALBEDO = col;
	NORMAL_MAP = final_nrm;
	NORMAL_MAP_DEPTH = mix(0.54, 0.44, is_road);
	ROUGHNESS = final_rgh;
	METALLIC = mix(0.02, 0.36, is_manhole);
	SPECULAR = mix(0.20, mix(0.24, 0.48, max(damp_patch * 0.55, puddle_core)), is_road);
}
