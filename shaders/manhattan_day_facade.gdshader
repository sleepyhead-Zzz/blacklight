shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Prototype (2009) Gritty Overcast Manhattan Skyscraper Facade & Tar-Gravel Rooftop Shader.
// 4 architectural NYC styles (0: Pre-war Brick, 1: Art Deco Limestone, 2: Midtown Concrete, 3: Curtain-Wall Glass).
// Performance-slimmed per GODOT_PITFALLS.md:
// - Strictly branch-samples PBR textures by facade_style and roof vs wall (never samples all 6-10 textures!)
// - Interior atlas sampled only inside glass panes hitting the back wall
// - Strictly daylight optics: EMISSION = vec3(0.0);

uniform sampler2D brick_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D brick_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D brick_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform sampler2D concrete_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D concrete_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D concrete_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform sampler2D rooftop_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rooftop_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D rooftop_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform float use_rooftop_pbr : hint_range(0.0, 1.0) = 0.0;

uniform sampler2D interior_atlas : source_color, filter_linear_mipmap, repeat_disable;

uniform vec3 facade_tint : source_color = vec3(0.66, 0.63, 0.58);
uniform vec3 stone_trim_color : source_color = vec3(0.52, 0.50, 0.46);
uniform vec3 glass_sky_reflect : source_color = vec3(0.38, 0.44, 0.50);
uniform vec3 glass_deep_tint : source_color = vec3(0.025, 0.036, 0.048);
uniform float facade_style = 0.0;
uniform float floor_height = 3.5;
uniform float bay_width = 2.8;
uniform float building_seed = 1.0;
uniform float room_depth = 1.65;
uniform float infection_blend : hint_range(0.0, 1.0) = 0.0;

varying vec3 world_pos;
varying vec3 world_normal;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 43.17);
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

void vertex() {
	world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
	world_normal = normalize((MODEL_MATRIX * vec4(NORMAL, 0.0)).xyz);
}

void fragment() {
	vec3 n_abs = abs(world_normal);
	float is_roof = smoothstep(0.65, 0.85, n_abs.y);
	float dist_cam = length(CAMERA_POSITION_WORLD - world_pos);
	float detail_fade = 1.0 - smoothstep(45.0, 165.0, dist_cam);

	vec3 wall_albedo = vec3(0.14);
	vec3 final_wall_nrm = vec3(0.5, 0.5, 1.0);
	float wall_final_rgh = 0.86;
	float wall_final_met = 0.04;
	float wall_final_spec = 0.28;
	float wall_nrm_depth = 0.90;

	// === WALL BRANCH (skip entirely on pure flat rooftops) ===
	if (is_roof < 0.99) {
		bool x_facing = n_abs.x > 0.5;
		vec3 wall_n = normalize(world_normal);
		vec3 wall_t = x_facing ? vec3(0.0, 0.0, wall_n.x > 0.0 ? -1.0 : 1.0) : vec3(wall_n.z > 0.0 ? 1.0 : -1.0, 0.0, 0.0);
		vec3 wall_b = vec3(0.0, 1.0, 0.0);

		float u = dot(world_pos, wall_t);
		float v = max(world_pos.y, 0.0);

		bool is_brick = facade_style < 0.5;
		bool is_deco = facade_style >= 0.5 && facade_style < 1.5;
		bool is_concrete = facade_style >= 1.5 && facade_style < 2.5;
		bool is_curtain = facade_style >= 2.5;

		float spandrel_bot = 0.28;
		float spandrel_top = 0.89;
		float pier_edge = 0.17;

		if (is_brick) {
			spandrel_bot = 0.26;
			spandrel_top = 0.86;
			pier_edge = 0.22;
		} else if (is_deco) {
			spandrel_bot = 0.30;
			spandrel_top = 0.90;
			pier_edge = 0.20;
		} else if (is_concrete) {
			spandrel_bot = 0.34;
			spandrel_top = 0.89;
			pier_edge = 0.11;
		} else {
			spandrel_bot = 0.14;
			spandrel_top = 0.95;
			pier_edge = 0.055;
		}

		float in_storefront = 1.0 - step(4.5, v);
		float upper_v = max(v - 4.5, 0.0);
		float floor_idx = floor(upper_v / floor_height);
		float fy = fract(upper_v / floor_height);
		float bay_idx = floor(u / bay_width);
		float fx = fract(u / bay_width);

		float spandrel = step(fy, spandrel_bot) + step(spandrel_top, fy);
		float pier = step(fx, pier_edge) + step(1.0 - pier_edge, fx);
		float upper_mullion_v = (1.0 - smoothstep(0.012, 0.032, abs(fx - 0.5))) * (is_curtain ? 0.95 : 0.78);
		float upper_mullion_h = (is_brick ? (1.0 - smoothstep(0.014, 0.030, abs(fy - 0.55))) : 0.0);
		float upper_mullion = clamp(max(upper_mullion_v, upper_mullion_h), 0.0, 1.0);

		float sf_plinth = step(v, 0.60);
		float sf_transom = step(3.92, v);
		float sf_pier = step(fx, 0.11) + step(0.89, fx);
		float sf_frame = clamp(sf_plinth + sf_transom + sf_pier, 0.0, 1.0);

		float is_wall = clamp(mix(max(spandrel, pier), sf_frame, in_storefront), 0.0, 1.0);
		float is_glass = (1.0 - is_wall) * (1.0 - upper_mullion * (1.0 - in_storefront) * 0.85);

		// Heavy Manhattan weathering
		float grime_macro = value_noise(vec2(u * 0.13 + building_seed * 4.3, v * 0.075));
		float rain_streak = value_noise(vec2(u * 1.45 + building_seed * 2.1, v * 0.045));
		float fine_drip = value_noise(vec2(u * 4.20 + building_seed * 5.7, v * 0.14));
		float dirt_base = 1.0 - smoothstep(0.0, 12.0, v);
		float street_splash = (1.0 - smoothstep(0.0, 5.0, v)) * mix(0.60, 1.0, grime_macro * 0.6 + rain_streak * 0.4);

		float under_sill_x = smoothstep(pier_edge - 0.02, pier_edge + 0.06, fx) * (1.0 - smoothstep(1.0 - pier_edge - 0.06, 1.0 - pier_edge + 0.02, fx));
		float under_sill_y = (1.0 - smoothstep(0.0, spandrel_bot, spandrel_bot - fy)) * step(fy, spandrel_bot);
		float sill_drip = under_sill_x * under_sill_y * mix(0.45, 1.0, rain_streak * 0.6 + fine_drip * 0.4) * (1.0 - in_storefront);

		// Style-branched PBR sampling (samples ONLY the active style's masonry textures!)
		vec3 wall_col = vec3(0.36);
		vec3 wall_nrm = vec3(0.5, 0.5, 1.0);
		float wall_rgh = 0.86;
		float wall_met = 0.04;

		if (is_wall > 0.001 || is_glass < 0.999) {
			if (is_brick) {
				vec2 brick_uv = vec2(u, v) * 0.42 + vec2(building_seed * 0.23, 0.0);
				vec3 brick_tex = texture(brick_albedo, brick_uv).rgb;
				vec3 brick_nrm = texture(brick_normal, brick_uv).rgb;
				float brick_rgh = texture(brick_roughness, brick_uv).r;
				vec3 brick_base = mix(vec3(0.28, 0.135, 0.10), brick_tex * vec3(0.86, 0.68, 0.58), 0.78);
				wall_col = brick_base * mix(0.72, 1.12, grime_macro) * mix(0.82, 1.06, rain_streak);
				wall_nrm = brick_nrm;
				wall_rgh = clamp(mix(0.84, brick_rgh * 0.48 + 0.48, 0.76) + (1.0 - grime_macro) * 0.08, 0.58, 0.96);
				wall_met = 0.02;
			} else if (is_deco) {
				vec2 conc_uv = vec2(u, v) * 0.22 + vec2(building_seed * 0.37, 0.0);
				vec3 conc_tex = texture(concrete_albedo, conc_uv).rgb;
				vec3 conc_nrm = texture(concrete_normal, conc_uv).rgb;
				float conc_rgh = texture(concrete_roughness, conc_uv).r;
				vec3 lime_base = mix(vec3(0.46, 0.435, 0.39), conc_tex * vec3(0.90, 0.86, 0.78), 0.64);
				float flute = 0.88 + 0.12 * sin(fx * 37.699);
				wall_col = lime_base * mix(0.74, 1.08, grime_macro) * mix(0.84, 1.05, rain_streak) * mix(1.0, flute, step(fx, pier_edge) + step(1.0 - pier_edge, fx));
				wall_nrm = conc_nrm;
				wall_rgh = clamp(conc_rgh * 0.46 + 0.52 + (1.0 - grime_macro) * 0.08, 0.56, 0.95);
				wall_met = 0.04;
			} else if (is_concrete) {
				vec2 conc_uv = vec2(u, v) * 0.22 + vec2(building_seed * 0.37, 0.0);
				vec3 conc_tex = texture(concrete_albedo, conc_uv).rgb;
				vec3 conc_nrm = texture(concrete_normal, conc_uv).rgb;
				float conc_rgh = texture(concrete_roughness, conc_uv).r;
				vec3 slate_base = mix(vec3(0.32, 0.335, 0.35), conc_tex * vec3(0.76, 0.78, 0.80), 0.64);
				wall_col = slate_base * mix(0.72, 1.08, grime_macro) * mix(0.82, 1.06, rain_streak);
				wall_nrm = conc_nrm;
				wall_rgh = clamp(conc_rgh * 0.44 + 0.54 + (1.0 - grime_macro) * 0.08, 0.58, 0.95);
				wall_met = 0.05;
			} else {
				// Dark anodized gunmetal/bronze Manhattan curtain-wall spandrels (0 texture fetches!)
				wall_col = vec3(0.10, 0.12, 0.145) * mix(0.82, 1.10, grime_macro);
				wall_nrm = vec3(0.5, 0.5, 1.0);
				wall_rgh = 0.34;
				wall_met = 0.68;
			}
			wall_col *= 1.0 - dirt_base * 0.24;
			wall_col *= 1.0 - street_splash * 0.34;
			wall_col *= 1.0 - sill_drip * 0.38;

			// Carved stone sills, lintels, and Art Deco bronze spandrel panels
			if (is_brick || is_deco) {
				float in_win_x = step(pier_edge - 0.03, fx) * step(fx, 1.0 - pier_edge + 0.03);
				float sill = in_win_x * step(spandrel_bot - 0.055, fy) * step(fy, spandrel_bot + 0.012) * (1.0 - in_storefront);
				float lintel = in_win_x * step(spandrel_top - 0.012, fy) * step(fy, spandrel_top + 0.070) * (1.0 - in_storefront);
				float trim_mask = clamp(max(sill, lintel), 0.0, 1.0);
				wall_col = mix(wall_col, stone_trim_color * mix(0.76, 1.02, grime_macro), trim_mask * 0.90);
				wall_rgh = mix(wall_rgh, 0.82, trim_mask);
				if (is_deco) {
					float bronze_panel = in_win_x * step(0.06, fy) * step(fy, spandrel_bot - 0.06) * (1.0 - in_storefront);
					vec3 bronze_col = vec3(0.16, 0.22, 0.20) * mix(0.82, 1.12, rain_streak);
					wall_col = mix(wall_col, bronze_col, bronze_panel * 0.68);
					wall_rgh = mix(wall_rgh, 0.46, bronze_panel * 0.68);
					wall_met = mix(wall_met, 0.52, bronze_panel * 0.68);
				}
			}

			vec3 plinth_col = is_curtain ? vec3(0.14, 0.16, 0.18) : vec3(0.32, 0.30, 0.28);
			wall_col = mix(wall_col, plinth_col, sf_plinth * in_storefront * 0.88);

			float ledge_ao = smoothstep(spandrel_top - 0.14, spandrel_top, fy) * (1.0 - in_storefront);
			float sill_under_shadow = (1.0 - smoothstep(0.0, 0.055, spandrel_bot - 0.055 - fy)) * step(fy, spandrel_bot - 0.055) * (1.0 - in_storefront);
			wall_col *= 1.0 - ledge_ao * 0.44;
			wall_col *= 1.0 - sill_under_shadow * 0.36;

			// Red-Zone creeping organic arterial crust near street level
			float inf = clamp(infection_blend, 0.0, 1.0);
			if (inf > 0.001) {
				float creep = (1.0 - smoothstep(2.0, 24.0, v)) * smoothstep(0.34, 0.76, grime_macro);
				vec3 bio_crust = mix(vec3(0.12, 0.038, 0.028), vec3(0.22, 0.055, 0.032), rain_streak);
				wall_col = mix(wall_col, bio_crust, creep * inf * 0.64);
			}
		}

		// === Per-Window Deep Interior Parallax & Reflective Glass (only executed inside glass panes!) ===
		vec3 glass_albedo = vec3(0.04, 0.05, 0.06);
		if (is_glass > 0.001) {
			float inf = clamp(infection_blend, 0.0, 1.0);
			float face_id = x_facing ? (wall_n.x > 0.0 ? 1.0 : 2.0) : (wall_n.z > 0.0 ? 3.0 : 4.0);
			vec2 win_cell = vec2(bay_idx + building_seed * 19.0 + face_id * 7.0, floor_idx + building_seed * 37.0);
			float h_tone = hash21(win_cell + vec2(91.3, 17.9));
			float h_quad = hash21(win_cell + vec2(13.7, 53.1));
			float h_blind = hash21(win_cell + vec2(29.1, 71.4));
			float h_warm = hash21(win_cell + vec2(61.7, 43.3));
			float h_flip = hash21(win_cell + vec2(11.1, 89.7));

			vec2 pane_uv = vec2(
				clamp((fx - pier_edge) / max(1.0 - pier_edge * 2.0, 0.05), 0.001, 0.999),
				clamp((fy - spandrel_bot) / max(spandrel_top - spandrel_bot, 0.05), 0.001, 0.999)
			);
			if (in_storefront > 0.5) {
				pane_uv = vec2(
					clamp((fx - 0.11) / 0.78, 0.001, 0.999),
					clamp((v - 0.60) / 3.32, 0.001, 0.999)
				);
			}

			vec3 view_dir_world = normalize(world_pos - CAMERA_POSITION_WORLD);
			vec3 rd = vec3(
				dot(view_dir_world, wall_t),
				dot(view_dir_world, wall_b),
				max(dot(view_dir_world, -wall_n), 0.05)
			);

			// Safe non-negative intersection guards (GODOT_PITFALLS.md)
			float tx = (abs(rd.x) > 0.0001) ? ((rd.x > 0.0 ? (1.0 - pane_uv.x) : -pane_uv.x) / rd.x) : 10000.0;
			float ty = (abs(rd.y) > 0.0001) ? ((rd.y > 0.0 ? (1.0 - pane_uv.y) : -pane_uv.y) / rd.y) : 10000.0;
			float tz = room_depth / rd.z;

			float t_hit = min(tz, min(tx, ty));
			vec3 hit_p = vec3(pane_uv.x + rd.x * t_hit, pane_uv.y + rd.y * t_hit, rd.z * t_hit);

			vec2 quad_offset = vec2(0.0, 0.0);
			if (h_quad >= 0.25 && h_quad < 0.50) {
				quad_offset = vec2(0.5, 0.0);
			} else if (h_quad >= 0.50 && h_quad < 0.75) {
				quad_offset = vec2(0.0, 0.5);
			} else if (h_quad >= 0.75) {
				quad_offset = vec2(0.5, 0.5);
			}

			vec3 interior_tint = mix(vec3(0.72, 0.82, 0.94), vec3(1.08, 0.90, 0.66), smoothstep(0.52, 0.92, h_warm));
			float room_luma = mix(0.09, 0.38, h_tone * h_tone);

			vec3 room_col = vec3(0.024, 0.030, 0.038);
			if (t_hit == tz) {
				float sample_x = (h_flip > 0.5) ? (1.0 - hit_p.x) : hit_p.x;
				vec2 local_xy = vec2(clamp(sample_x, 0.03, 0.97), clamp(1.0 - hit_p.y, 0.03, 0.97));
				vec2 atlas_uv = quad_offset + local_xy * 0.48 + vec2(0.01);
				vec3 tex_room = texture(interior_atlas, atlas_uv).rgb;
				room_col = tex_room * room_luma * interior_tint;
			} else if (t_hit == ty && rd.y > 0.0) {
				float depth_ao = mix(0.68, 0.16, clamp(hit_p.z / room_depth, 0.0, 1.0));
				room_col = vec3(0.11, 0.125, 0.145) * depth_ao * interior_tint;
			} else if (t_hit == ty && rd.y <= 0.0) {
				float depth_ao = mix(0.58, 0.12, clamp(hit_p.z / room_depth, 0.0, 1.0));
				room_col = vec3(0.030, 0.034, 0.040) * depth_ao;
			} else {
				float depth_ao = mix(0.56, 0.14, clamp(hit_p.z / room_depth, 0.0, 1.0));
				room_col = vec3(0.052, 0.062, 0.074) * depth_ao * interior_tint;
			}

			float blind_drop = mix(0.36, 0.90, h_blind);
			float has_blinds = step(0.34, h_tone) * (1.0 - in_storefront);
			float blind_band = smoothstep(blind_drop - 0.02, blind_drop + 0.02, pane_uv.y) * has_blinds;
			float slat = 0.72 + 0.28 * sin(pane_uv.y * 88.0);
			room_col = mix(room_col, vec3(0.14, 0.15, 0.165) * slat, blind_band * 0.72);

			float frame_ao_x = smoothstep(0.0, 0.18, pane_uv.x) * smoothstep(0.0, 0.18, 1.0 - pane_uv.x);
			float frame_ao_top = smoothstep(0.0, 0.28, 1.0 - pane_uv.y);
			float frame_ao_bot = smoothstep(0.0, 0.14, pane_uv.y);
			float win_recess_ao = mix(0.24, 1.0, frame_ao_x * frame_ao_top * frame_ao_bot);
			room_col *= win_recess_ao;

			vec3 V = normalize(CAMERA_POSITION_WORLD - world_pos);
			vec2 pane_wobble = vec2(h_tone - 0.5, h_blind - 0.5) * 0.06;
			vec3 glass_n = normalize(wall_n + wall_t * pane_wobble.x + wall_b * pane_wobble.y);
			vec3 refl_dir = reflect(-V, glass_n);
			float refl_elev = clamp(refl_dir.y * 0.5 + 0.5, 0.0, 1.0);
			float refl_clouds = value_noise(refl_dir.xz * 2.4 + vec2(building_seed * 0.7, 1.9));

			vec3 sky_refl_green = mix(vec3(0.18, 0.22, 0.26), vec3(0.46, 0.52, 0.58), smoothstep(0.35, 0.85, refl_elev));
			vec3 sky_refl_red = mix(vec3(0.24, 0.21, 0.15), vec3(0.58, 0.47, 0.28), smoothstep(0.35, 0.85, refl_elev));
			vec3 sky_refl_col = mix(sky_refl_green, sky_refl_red, smoothstep(0.55, 1.0, inf)) * mix(0.76, 1.24, refl_clouds);
			sky_refl_col = mix(sky_refl_col, glass_sky_reflect, 0.22);

			float ndv = clamp(dot(glass_n, V), 0.0, 1.0);
			float fresnel = pow(1.0 - ndv, 3.4);
			float refl_mix = is_curtain ? (0.34 + fresnel * 0.56) : (0.18 + fresnel * 0.62);
			vec3 tinted_glass_refl = mix(glass_deep_tint, sky_refl_col, mix(0.55, 1.0, h_tone));
			glass_albedo = mix(room_col, tinted_glass_refl, refl_mix) * mix(0.76, 1.0, win_recess_ao);
		}

		vec3 mullion_col = is_curtain ? vec3(0.08, 0.095, 0.115) : vec3(0.12, 0.125, 0.135);
		wall_albedo = mix(wall_col, glass_albedo, is_glass);
		wall_albedo = mix(wall_albedo, mullion_col, upper_mullion * (1.0 - is_wall) * (1.0 - in_storefront));

		final_wall_nrm = mix(mix(vec3(0.5, 0.5, 1.0), wall_nrm, detail_fade * 0.90), vec3(0.5, 0.5, 1.0), is_glass);
		float glass_rgh = is_curtain ? 0.05 : 0.08;
		float glass_met = is_curtain ? 0.66 : 0.52;
		wall_final_rgh = mix(wall_rgh, glass_rgh, is_glass);
		wall_final_met = mix(wall_met, glass_met, is_glass);
		wall_final_spec = mix(0.28, 0.88, is_glass);
		wall_nrm_depth = mix(0.90, 0.04, is_glass);
	}

	// === ROOFTOP BRANCH (skip entirely on vertical walls!) ===
	vec3 roof_albedo = vec3(0.14);
	vec3 roof_nrm = vec3(0.5, 0.5, 1.0);
	float roof_final_rgh = 0.82;
	float roof_final_spec = 0.26;
	if (is_roof > 0.01) {
		vec2 roof_uv_a = world_pos.xz * 0.12 + vec2(building_seed * 0.19, building_seed * 0.11);
		vec2 roof_uv_b = world_pos.xz * 0.31 + vec2(building_seed * 0.37, -building_seed * 0.23);
		vec3 roof_tex;
		float roof_rgh;
		if (use_rooftop_pbr > 0.5) {
			roof_tex = mix(texture(rooftop_albedo, roof_uv_a).rgb, texture(rooftop_albedo, roof_uv_b).rgb, 0.45);
			roof_nrm = texture(rooftop_normal, roof_uv_a).rgb;
			roof_rgh = texture(rooftop_roughness, roof_uv_a).r;
		} else {
			roof_tex = mix(texture(concrete_albedo, roof_uv_a).rgb, texture(concrete_albedo, roof_uv_b).rgb, 0.45);
			roof_nrm = texture(concrete_normal, roof_uv_a).rgb;
			roof_rgh = texture(concrete_roughness, roof_uv_a).r;
		}

		float roof_macro = value_noise(world_pos.xz * 0.08 + vec2(building_seed * 3.1));
		float roof_grit = value_noise(world_pos.xz * 0.65 + vec2(building_seed * 7.7));
		float roof_damp = smoothstep(0.58, 0.84, roof_macro);
		vec2 roof_sheet = abs(fract(world_pos.xz * 0.16) - 0.5);
		float roof_seam = 1.0 - smoothstep(0.480, 0.497, max(roof_sheet.x, roof_sheet.y));
		roof_albedo = vec3(0.14, 0.145, 0.15) * mix(0.72, 1.16, roof_macro) * mix(0.84, 1.14, roof_grit) * mix(vec3(0.74), vec3(1.16), roof_tex);
		roof_albedo *= mix(0.68, 1.0, roof_seam) * mix(1.0, 0.72, roof_damp);
		roof_final_rgh = mix(clamp(roof_rgh * 0.28 + 0.74, 0.74, 0.94), 0.36, roof_damp * 0.55);
		roof_final_spec = mix(0.22, 0.52, roof_damp);
	}

	ALBEDO = mix(wall_albedo, roof_albedo, is_roof);
	NORMAL_MAP = mix(final_wall_nrm, roof_nrm, is_roof);
	NORMAL_MAP_DEPTH = mix(wall_nrm_depth, 0.82, is_roof);
	ROUGHNESS = mix(wall_final_rgh, roof_final_rgh, is_roof);
	METALLIC = mix(wall_final_met, 0.02, is_roof);
	SPECULAR = mix(wall_final_spec, roof_final_spec, is_roof);
	EMISSION = vec3(0.0);
}
