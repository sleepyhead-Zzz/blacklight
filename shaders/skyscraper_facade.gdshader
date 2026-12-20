shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Slice 1.5 Manhattan skyscraper facade shader with real ray-projected
// Parallax Interior Mapping (3D virtual office depth per window),
// Poly Haven concrete PBR normal/roughness maps, rain-grime streaks,
// Schlick Fresnel glass reflections, and 4 architectural style presets.

uniform sampler2D concrete_albedo : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D concrete_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D concrete_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D interior_atlas : source_color, filter_linear_mipmap, repeat_disable;

uniform vec3 concrete_color : source_color = vec3(0.24, 0.25, 0.28);
uniform vec3 concrete_dark : source_color = vec3(0.11, 0.12, 0.14);
uniform vec3 glass_color : source_color = vec3(0.045, 0.068, 0.095);
uniform vec3 warm_window_color : source_color = vec3(1.0, 0.72, 0.38);
uniform vec3 cool_window_color : source_color = vec3(0.66, 0.82, 0.98);
uniform float facade_style = 0.0; // 0: Steel-Glass, 1: Limestone Art Deco, 2: Brutalist Concrete, 3: Dark Brick-Loft
uniform float floor_height = 3.5;
uniform float bay_width = 2.8;
uniform float building_seed = 1.0;
uniform float lit_probability = 0.24;
uniform float emission_strength = 0.92;
uniform float room_depth = 1.45;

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

	// Build orthonormal wall tangent frame (T = horizontal along wall, B = +Y, N = outward wall normal).
	vec3 wall_n = normalize(world_normal);
	vec3 wall_t = x_facing ? vec3(0.0, 0.0, wall_n.x > 0.0 ? -1.0 : 1.0) : vec3(wall_n.z > 0.0 ? 1.0 : -1.0, 0.0, 0.0);
	vec3 wall_b = vec3(0.0, 1.0, 0.0);

	float u = dot(world_pos, wall_t);
	float v = max(world_pos.y, 0.0);

	// Sample real Poly Haven concrete PBR maps in world meters.
	vec2 conc_uv = vec2(u, v) * 0.24 + vec2(building_seed * 0.37, 0.0);
	vec3 conc_tex = texture(concrete_albedo, conc_uv).rgb;
	vec3 conc_nrm = texture(concrete_normal, conc_uv).rgb;
	float conc_rgh = texture(concrete_roughness, conc_uv).r;

	// Style-based window frame proportions.
	float spandrel_bot = 0.28;
	float pier_edge = 0.13;
	if (facade_style > 0.5 && facade_style < 1.5) {
		// Limestone Art Deco: slightly narrower framed windows.
		spandrel_bot = 0.32;
		pier_edge = 0.17;
	} else if (facade_style >= 1.5 && facade_style < 2.5) {
		// Brutalist concrete: heavy horizontal spandrels & wide recessed ribbons.
		spandrel_bot = 0.38;
		pier_edge = 0.09;
	} else if (facade_style >= 2.5) {
		// Dark Brick-Loft: tall loft panes.
		spandrel_bot = 0.24;
		pier_edge = 0.16;
	}

	// Ground floor lobby zone (0..4.2m) vs upper office floors.
	float in_lobby = 1.0 - step(4.2, v);
	float upper_v = max(v - 4.2, 0.0);
	float floor_idx = floor(upper_v / floor_height);
	float fy = fract(upper_v / floor_height);
	float bay_idx = floor(u / bay_width);
	float fx = fract(u / bay_width);

	// Weathering grime & vertical rain streaks dripping under spandrels.
	float grime_macro = value_noise(vec2(u * 0.16 + building_seed * 5.0, v * 0.10));
	float rain_streak = value_noise(vec2(u * 2.1 + building_seed * 13.0, v * 0.16));
	float streak_mask = smoothstep(0.55, 0.85, rain_streak) * (1.0 - smoothstep(0.0, 0.65, fy));
	float street_dirt = 1.0 - smoothstep(0.0, 10.0, v);

	vec3 conc = mix(concrete_dark, concrete_color, 0.48 + grime_macro * 0.52) * mix(vec3(0.65), vec3(1.25), conc_tex);
	conc *= 1.0 - street_dirt * 0.28;
	conc *= 1.0 - streak_mask * 0.22;

	// Window mask & steel mullion framing.
	float spandrel = step(fy, spandrel_bot) + step(0.93, fy);
	float pier = step(fx, pier_edge) + step(1.0 - pier_edge, fx);
	float mullion = 1.0 - smoothstep(0.015, 0.036, abs(fx - 0.5));
	float lobby_frame = step(v, 0.40) + step(3.70, v) + step(fx, 0.16) + step(0.84, fx);

	float is_concrete = clamp(mix(max(spandrel, pier), lobby_frame, in_lobby), 0.0, 1.0);
	float is_glass = (1.0 - is_concrete) * (1.0 - mullion * 0.90);

	// Slight ledge drop shadow beneath each horizontal concrete sill.
	float ledge_shadow = smoothstep(0.84, 0.93, fy) * (1.0 - in_lobby);
	conc *= 1.0 - ledge_shadow * 0.34;

	// Per-window deterministic attributes.
	float face_id = x_facing ? (wall_n.x > 0.0 ? 1.0 : 2.0) : (wall_n.z > 0.0 ? 3.0 : 4.0);
	vec2 win_cell = vec2(bay_idx + building_seed * 19.0 + face_id * 7.0, floor_idx + building_seed * 37.0);
	float h_lit = hash21(win_cell);
	float h_tone = hash21(win_cell + vec2(91.3, 17.9));
	float h_quad = hash21(win_cell + vec2(13.7, 53.1));
	float h_blind = hash21(win_cell + vec2(29.1, 71.4));

	float lit_chance = mix(lit_probability, lit_probability * 1.45, in_lobby);
	float is_lit = step(1.0 - lit_chance, h_lit) * is_glass;
	vec3 light_tint = mix(warm_window_color, cool_window_color, step(0.55, h_tone));

	// === True Ray-Projected Parallax Interior Mapping ===
	vec2 pane_uv = vec2(
		clamp((fx - pier_edge) / max(1.0 - pier_edge * 2.0, 0.05), 0.001, 0.999),
		clamp((fy - spandrel_bot) / max(0.93 - spandrel_bot, 0.05), 0.001, 0.999)
	);
	if (in_lobby > 0.5) {
		pane_uv = vec2(
			clamp((fx - 0.16) / 0.68, 0.001, 0.999),
			clamp((v - 0.40) / 3.30, 0.001, 0.999)
		);
	}

	// View ray pointing INTO the virtual room.
	vec3 view_dir_world = normalize(world_pos - CAMERA_POSITION_WORLD);
	vec3 rd = vec3(
		dot(view_dir_world, wall_t),
		dot(view_dir_world, wall_b),
		max(dot(view_dir_world, -wall_n), 0.05)
	);

	// Ray origin on the window plane inside normalized room box: X,Y in [0,1], Z in [0,room_depth].
	float tx = (abs(rd.x) > 0.0001) ? ((rd.x > 0.0 ? (1.0 - pane_uv.x) : -pane_uv.x) / rd.x) : 10000.0;
	float ty = (abs(rd.y) > 0.0001) ? ((rd.y > 0.0 ? (1.0 - pane_uv.y) : -pane_uv.y) / rd.y) : 10000.0;
	float tz = room_depth / rd.z;

	float t_hit = min(tz, min(tx, ty));
	vec3 hit_p = vec3(pane_uv.x + rd.x * t_hit, pane_uv.y + rd.y * t_hit, rd.z * t_hit);

	// Choose one of the 4 quadrants of office_interior_atlas.png per window.
	vec2 quad_offset;
	if (h_quad < 0.25) {
		quad_offset = vec2(0.0, 0.0);
	} else if (h_quad < 0.50) {
		quad_offset = vec2(0.5, 0.0);
	} else if (h_quad < 0.75) {
		quad_offset = vec2(0.0, 0.5);
	} else {
		quad_offset = vec2(0.5, 0.5);
	}

	vec3 room_col = vec3(0.02, 0.025, 0.035);
	vec3 room_emit = vec3(0.0);

	if (t_hit == tz) {
		// Back wall: sample 2x2 interior atlas quadrant (flip Y because image UV v=0 is top).
		vec2 local_xy = vec2(clamp(hit_p.x, 0.03, 0.97), clamp(1.0 - hit_p.y, 0.03, 0.97));
		vec2 atlas_uv = quad_offset + local_xy * 0.48 + vec2(0.01);
		vec3 tex_room = texture(interior_atlas, atlas_uv).rgb;
		room_col = tex_room * (is_lit > 0.5 ? 1.25 : 0.30);
		if (is_lit > 0.5) {
			room_emit = tex_room * light_tint * 0.85;
		}
	} else if (t_hit == ty && rd.y > 0.0) {
		// Ceiling plane: recessed fluorescent light panels!
		vec2 ceil_uv = vec2(hit_p.x, clamp(hit_p.z / room_depth, 0.0, 1.0));
		float panel_x = step(0.18, ceil_uv.x) * step(ceil_uv.x, 0.82);
		float panel_z = step(0.24, ceil_uv.y) * step(ceil_uv.y, 0.72);
		float panel_strip = panel_x * panel_z;
		float depth_ao = mix(0.85, 0.35, ceil_uv.y);
		room_col = mix(vec3(0.08, 0.085, 0.10), light_tint * 0.9, panel_strip * is_lit) * depth_ao;
		room_emit = light_tint * panel_strip * is_lit * 0.85;
	} else if (t_hit == ty && rd.y <= 0.0) {
		// Floor plane with warm/cool interior spill.
		float depth_ao = mix(0.85, 0.25, clamp(hit_p.z / room_depth, 0.0, 1.0));
		room_col = mix(vec3(0.03, 0.032, 0.038), light_tint * 0.20, is_lit) * depth_ao;
		room_emit = light_tint * is_lit * 0.18 * depth_ao;
	} else {
		// Side walls inside room box.
		float depth_ao = mix(0.75, 0.28, clamp(hit_p.z / room_depth, 0.0, 1.0));
		room_col = mix(vec3(0.04, 0.045, 0.055), light_tint * 0.28, is_lit) * depth_ao;
		room_emit = light_tint * is_lit * 0.25 * depth_ao;
	}

	// Venetian blinds on top strip of select windows.
	float blind_drop = mix(0.55, 0.88, h_blind);
	float has_blinds = step(0.45, h_tone) * (1.0 - in_lobby);
	float blind_band = smoothstep(blind_drop - 0.02, blind_drop + 0.02, pane_uv.y) * has_blinds;
	float slat = 0.78 + 0.22 * sin(pane_uv.y * 85.0);
	room_col = mix(room_col, mix(vec3(0.08), light_tint * 0.35, is_lit) * slat, blind_band * 0.68);
	room_emit *= mix(1.0, 0.32, blind_band);

	// Schlick Fresnel glass blend: glancing angles reflect dusk HDRI, head-on sees deep inside rooms.
	vec3 V = normalize(CAMERA_POSITION_WORLD - world_pos);
	float fresnel = pow(1.0 - clamp(dot(wall_n, V), 0.0, 1.0), 3.6);
	vec3 glass_surface = mix(room_col, glass_color * 1.35, 0.28 + fresnel * 0.65);

	vec3 wall_albedo = mix(conc, glass_surface, is_glass);
	wall_albedo = mix(wall_albedo, concrete_dark * 0.45, mullion * (1.0 - is_concrete));

	// Roof surface: dark tar & gravel concrete.
	float roof_noise = value_noise(world_pos.xz * 0.32 + vec2(building_seed * 3.1));
	vec3 roof_albedo = concrete_dark * (0.68 + roof_noise * 0.32) * mix(0.75, 1.15, conc_tex.r);

	vec3 final_nrm = mix(conc_nrm, vec3(0.5, 0.5, 1.0), is_glass);
	ALBEDO = mix(wall_albedo, roof_albedo, is_roof);
	NORMAL_MAP = mix(final_nrm, conc_nrm, is_roof);
	NORMAL_MAP_DEPTH = mix(mix(0.85, 0.12, is_glass), 0.75, is_roof);
	ROUGHNESS = mix(mix(clamp(conc_rgh * 0.85 + 0.12, 0.58, 0.90), 0.07, is_glass), 0.92, is_roof);
	METALLIC = mix(mix(0.05, 0.55, is_glass), 0.03, is_roof);
	SPECULAR = mix(mix(0.32, 0.88, is_glass), 0.18, is_roof);
	EMISSION = room_emit * (is_glass * emission_strength * (1.0 - is_roof) * (1.0 - fresnel * 0.35));
}
