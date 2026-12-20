shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Slice 1.6 Daylight Manhattan skyscraper facade shader.
// 4 architectural NYC daylight styles (facade_style 0..3):
//   0: Classic pre-war red-brown brick apartment (samples nyc_brick PBR + stone sills/lintels)
//   1: Warm limestone Art Deco office tower (fluted vertical piers)
//   2: Cool gray modern concrete office tower (strong horizontal spandrels)
//   3: Blue-gray curtain-wall financial glass tower (wide reflective bays + anodized mullions)
// Strict daytime optics: EMISSION = vec3(0.0), cool sky Schlick Fresnel reflection over
// shaded ray-projected parallax interior depth with subtle Venetian blinds.

uniform sampler2D brick_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D brick_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D brick_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform sampler2D concrete_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D concrete_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D concrete_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform sampler2D interior_atlas : source_color, filter_linear_mipmap, repeat_disable;

uniform vec3 facade_tint : source_color = vec3(0.76, 0.73, 0.67);
uniform vec3 stone_trim_color : source_color = vec3(0.70, 0.68, 0.64);
uniform vec3 glass_sky_reflect : source_color = vec3(0.56, 0.68, 0.82);
uniform vec3 glass_deep_tint : source_color = vec3(0.07, 0.10, 0.14);
uniform float facade_style = 0.0;
uniform float floor_height = 3.5;
uniform float bay_width = 2.8;
uniform float building_seed = 1.0;
uniform float room_depth = 1.50;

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
	bool x_facing = n_abs.x > 0.5;
	float dist_cam = length(CAMERA_POSITION_WORLD - world_pos);
	float detail_fade = 1.0 - smoothstep(45.0, 150.0, dist_cam);

	// Orthonormal wall frame: T horizontal along wall, B +Y, N outward wall normal.
	vec3 wall_n = normalize(world_normal);
	vec3 wall_t = x_facing ? vec3(0.0, 0.0, wall_n.x > 0.0 ? -1.0 : 1.0) : vec3(wall_n.z > 0.0 ? 1.0 : -1.0, 0.0, 0.0);
	vec3 wall_b = vec3(0.0, 1.0, 0.0);

	float u = dot(world_pos, wall_t);
	float v = max(world_pos.y, 0.0);

	// Sample PBR maps in world meters.
	vec2 conc_uv = vec2(u, v) * 0.22 + vec2(building_seed * 0.37, 0.0);
	vec3 conc_tex = texture(concrete_albedo, conc_uv).rgb;
	vec3 conc_nrm = texture(concrete_normal, conc_uv).rgb;
	float conc_rgh = texture(concrete_roughness, conc_uv).r;

	vec2 brick_uv = vec2(u, v) * 0.44 + vec2(building_seed * 0.23, 0.0);
	vec3 brick_tex = texture(brick_albedo, brick_uv).rgb;
	vec3 brick_nrm = texture(brick_normal, brick_uv).rgb;
	float brick_rgh = texture(brick_roughness, brick_uv).r;

	// Style proportions:
	// 0 = Pre-war red-brown brick apartment
	// 1 = Warm limestone Art Deco
	// 2 = Cool gray modern concrete office
	// 3 = Blue-gray curtain-wall glass tower
	bool is_brick = facade_style < 0.5;
	bool is_deco = facade_style >= 0.5 && facade_style < 1.5;
	bool is_concrete = facade_style >= 1.5 && facade_style < 2.5;
	bool is_curtain = facade_style >= 2.5;

	float spandrel_bot = 0.28;
	float spandrel_top = 0.90;
	float pier_edge = 0.16;

	if (is_brick) {
		spandrel_bot = 0.26;
		spandrel_top = 0.87;
		pier_edge = 0.22;
	} else if (is_deco) {
		spandrel_bot = 0.30;
		spandrel_top = 0.91;
		pier_edge = 0.20;
	} else if (is_concrete) {
		spandrel_bot = 0.36;
		spandrel_top = 0.90;
		pier_edge = 0.10;
	} else {
		spandrel_bot = 0.12;
		spandrel_top = 0.96;
		pier_edge = 0.055;
	}

	// Ground-floor retail storefront zone (0..4.5m).
	float in_storefront = 1.0 - step(4.5, v);
	float upper_v = max(v - 4.5, 0.0);
	float floor_idx = floor(upper_v / floor_height);
	float fy = fract(upper_v / floor_height);
	float bay_idx = floor(u / bay_width);
	float fx = fract(u / bay_width);

	// Weathering variation & street-level dust.
	float grime_macro = value_noise(vec2(u * 0.14 + building_seed * 4.3, v * 0.08));
	float dirt_base = 1.0 - smoothstep(0.0, 9.0, v);

	vec3 wall_col = vec3(0.5);
	vec3 wall_nrm = conc_nrm;
	float wall_rgh = 0.82;
	float wall_met = 0.04;

	if (is_brick) {
		vec3 brick_base = mix(vec3(0.46, 0.22, 0.16), brick_tex * vec3(1.08, 0.84, 0.74), 0.72);
		wall_col = brick_base * mix(0.86, 1.12, grime_macro);
		wall_nrm = brick_nrm;
		wall_rgh = clamp(mix(0.84, brick_rgh * 0.35 + 0.62, 0.65), 0.74, 0.94);
		wall_met = 0.02;
	} else if (is_deco) {
		vec3 lime_base = mix(vec3(0.76, 0.73, 0.67), conc_tex * vec3(1.12, 1.08, 1.00), 0.45);
		// Fluted vertical Art Deco ribs on piers.
		float flute = 0.93 + 0.07 * sin(fx * 37.699);
		wall_col = lime_base * mix(0.90, 1.08, grime_macro) * mix(1.0, flute, step(fx, pier_edge) + step(1.0 - pier_edge, fx));
		wall_nrm = conc_nrm;
		wall_rgh = clamp(conc_rgh * 0.30 + 0.66, 0.68, 0.90);
		wall_met = 0.04;
	} else if (is_concrete) {
		vec3 slate_base = mix(vec3(0.58, 0.60, 0.63), conc_tex * vec3(0.92, 0.95, 1.00), 0.52);
		wall_col = slate_base * mix(0.88, 1.08, grime_macro);
		wall_nrm = conc_nrm;
		wall_rgh = clamp(conc_rgh * 0.30 + 0.66, 0.68, 0.92);
		wall_met = 0.05;
	} else {
		// Dark anodized aluminum curtain-wall frame.
		wall_col = vec3(0.18, 0.21, 0.25) * mix(0.90, 1.08, grime_macro);
		wall_nrm = vec3(0.5, 0.5, 1.0);
		wall_rgh = 0.36;
		wall_met = 0.62;
	}
	wall_col *= 1.0 - dirt_base * 0.14;

	// Upper floor window frame mask.
	float spandrel = step(fy, spandrel_bot) + step(spandrel_top, fy);
	float pier = step(fx, pier_edge) + step(1.0 - pier_edge, fx);
	float upper_mullion_v = (1.0 - smoothstep(0.012, 0.032, abs(fx - 0.5))) * (is_curtain ? 0.95 : 0.72);
	float upper_mullion_h = (is_brick ? (1.0 - smoothstep(0.014, 0.030, abs(fy - 0.56))) : 0.0);
	float upper_mullion = clamp(max(upper_mullion_v, upper_mullion_h), 0.0, 1.0);

	// Ground-floor retail storefront framing: stone plinth + wide tall display glass.
	float sf_plinth = step(v, 0.55);
	float sf_transom = step(3.95, v);
	float sf_pier = step(fx, 0.10) + step(0.90, fx);
	float sf_frame = clamp(sf_plinth + sf_transom + sf_pier, 0.0, 1.0);

	float is_wall = clamp(mix(max(spandrel, pier), sf_frame, in_storefront), 0.0, 1.0);
	float is_glass = (1.0 - is_wall) * (1.0 - upper_mullion * (1.0 - in_storefront) * 0.85);

	// Stone window sills and lintels on brick & Art Deco styles.
	if (is_brick || is_deco) {
		float in_win_x = step(pier_edge - 0.03, fx) * step(fx, 1.0 - pier_edge + 0.03);
		float sill = in_win_x * step(spandrel_bot - 0.055, fy) * step(fy, spandrel_bot + 0.01) * (1.0 - in_storefront);
		float lintel = in_win_x * step(spandrel_top - 0.01, fy) * step(fy, spandrel_top + 0.065) * (1.0 - in_storefront);
		float trim_mask = clamp(max(sill, lintel), 0.0, 1.0);
		wall_col = mix(wall_col, stone_trim_color * mix(0.88, 1.02, grime_macro), trim_mask * 0.90);
		wall_rgh = mix(wall_rgh, 0.78, trim_mask);
	}

	// Stone plinth on storefront base.
	vec3 plinth_col = is_curtain ? vec3(0.24, 0.26, 0.29) : vec3(0.52, 0.50, 0.47);
	wall_col = mix(wall_col, plinth_col, sf_plinth * in_storefront * 0.85);

	// Crisp subtle AO shadow directly beneath horizontal spandrels & lintels.
	float ledge_ao = smoothstep(spandrel_top - 0.08, spandrel_top, fy) * (1.0 - in_storefront);
	wall_col *= 1.0 - ledge_ao * 0.22;

	// Curtain-wall subtle inter-panel glass color variation.
	float face_id = x_facing ? (wall_n.x > 0.0 ? 1.0 : 2.0) : (wall_n.z > 0.0 ? 3.0 : 4.0);
	vec2 win_cell = vec2(bay_idx + building_seed * 19.0 + face_id * 7.0, floor_idx + building_seed * 37.0);
	float h_tone = hash21(win_cell + vec2(91.3, 17.9));
	float h_quad = hash21(win_cell + vec2(13.7, 53.1));
	float h_blind = hash21(win_cell + vec2(29.1, 71.4));

	// === True Ray-Projected Parallax Interior Mapping (shaded daytime rooms) ===
	vec2 pane_uv = vec2(
		clamp((fx - pier_edge) / max(1.0 - pier_edge * 2.0, 0.05), 0.001, 0.999),
		clamp((fy - spandrel_bot) / max(spandrel_top - spandrel_bot, 0.05), 0.001, 0.999)
	);
	if (in_storefront > 0.5) {
		pane_uv = vec2(
			clamp((fx - 0.10) / 0.80, 0.001, 0.999),
			clamp((v - 0.55) / 3.40, 0.001, 0.999)
		);
	}

	vec3 view_dir_world = normalize(world_pos - CAMERA_POSITION_WORLD);
	vec3 rd = vec3(
		dot(view_dir_world, wall_t),
		dot(view_dir_world, wall_b),
		max(dot(view_dir_world, -wall_n), 0.05)
	);

	// Safe non-negative intersection guards against division-by-zero & negative hits.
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

	vec3 room_col = vec3(0.05, 0.065, 0.085);
	if (t_hit == tz) {
		vec2 local_xy = vec2(clamp(hit_p.x, 0.03, 0.97), clamp(1.0 - hit_p.y, 0.03, 0.97));
		vec2 atlas_uv = quad_offset + local_xy * 0.48 + vec2(0.01);
		vec3 tex_room = texture(interior_atlas, atlas_uv).rgb;
		room_col = tex_room * mix(0.24, 0.40, h_tone) * vec3(0.86, 0.93, 1.04);
	} else if (t_hit == ty && rd.y > 0.0) {
		float depth_ao = mix(0.82, 0.30, clamp(hit_p.z / room_depth, 0.0, 1.0));
		room_col = vec3(0.16, 0.18, 0.21) * depth_ao;
	} else if (t_hit == ty && rd.y <= 0.0) {
		float depth_ao = mix(0.75, 0.22, clamp(hit_p.z / room_depth, 0.0, 1.0));
		room_col = vec3(0.05, 0.055, 0.065) * depth_ao;
	} else {
		float depth_ao = mix(0.72, 0.26, clamp(hit_p.z / room_depth, 0.0, 1.0));
		room_col = vec3(0.08, 0.095, 0.115) * depth_ao;
	}

	// Subtle Venetian blinds on upper portion of select office windows.
	float blind_drop = mix(0.52, 0.86, h_blind);
	float has_blinds = step(0.42, h_tone) * (1.0 - in_storefront);
	float blind_band = smoothstep(blind_drop - 0.02, blind_drop + 0.02, pane_uv.y) * has_blinds;
	float slat = 0.80 + 0.20 * sin(pane_uv.y * 84.0);
	room_col = mix(room_col, vec3(0.22, 0.24, 0.26) * slat, blind_band * 0.62);

	// Daylight cool sky Schlick Fresnel reflection over dark shaded interior rooms.
	vec3 V = normalize(CAMERA_POSITION_WORLD - world_pos);
	float ndv = clamp(dot(wall_n, V), 0.0, 1.0);
	float fresnel = pow(1.0 - ndv, 3.2);
	float sky_bias = is_curtain ? (0.44 + fresnel * 0.52) : (0.24 + fresnel * 0.62);
	vec3 panel_tint = mix(glass_deep_tint, glass_sky_reflect, mix(0.65, 1.0, h_tone));
	vec3 glass_albedo = mix(room_col, panel_tint, sky_bias);

	// Mullion framing over glass.
	vec3 mullion_col = is_curtain ? vec3(0.11, 0.13, 0.16) : vec3(0.18, 0.19, 0.21);
	vec3 wall_albedo = mix(wall_col, glass_albedo, is_glass);
	wall_albedo = mix(wall_albedo, mullion_col, upper_mullion * (1.0 - is_wall) * (1.0 - in_storefront));

	// Rooftop weathered tar-and-gravel concrete slab using true planar world XZ UVs.
	vec2 roof_uv = world_pos.xz * 0.16 + vec2(building_seed * 0.19, building_seed * 0.11);
	vec3 roof_tex = texture(concrete_albedo, roof_uv).rgb;
	vec3 roof_nrm = texture(concrete_normal, roof_uv).rgb;
	float roof_rgh = texture(concrete_roughness, roof_uv).r;
	float roof_macro = value_noise(world_pos.xz * 0.09 + vec2(building_seed * 3.1));
	float roof_grit = value_noise(world_pos.xz * 0.72 + vec2(building_seed * 7.7));
	vec2 roof_tile = abs(fract(world_pos.xz * 0.125) - 0.5);
	float roof_seam = 1.0 - smoothstep(0.478, 0.496, max(roof_tile.x, roof_tile.y));
	vec3 roof_albedo = vec3(0.20, 0.208, 0.220) * mix(0.76, 1.18, roof_macro) * mix(0.84, 1.14, roof_grit) * mix(vec3(0.78), vec3(1.18), roof_tex);
	roof_albedo *= mix(0.72, 1.0, roof_seam);

	vec3 final_nrm = mix(mix(vec3(0.5, 0.5, 1.0), wall_nrm, detail_fade * 0.85), vec3(0.5, 0.5, 1.0), is_glass);
	float glass_rgh = is_curtain ? 0.065 : 0.105;
	float glass_met = is_curtain ? 0.62 : 0.48;

	ALBEDO = mix(wall_albedo, roof_albedo, is_roof);
	NORMAL_MAP = mix(final_nrm, roof_nrm, is_roof);
	NORMAL_MAP_DEPTH = mix(mix(0.75, 0.05, is_glass), 0.90, is_roof);
	ROUGHNESS = mix(mix(wall_rgh, glass_rgh, is_glass), clamp(roof_rgh * 0.28 + 0.74, 0.78, 0.95), is_roof);
	METALLIC = mix(mix(wall_met, glass_met, is_glass), 0.02, is_roof);
	SPECULAR = mix(mix(0.28, 0.85, is_glass), 0.18, is_roof);
	EMISSION = vec3(0.0);
}
