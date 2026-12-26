shader_type sky;

// Prototype (2009) Performance-Slimmed Layered Overcast & Polluted Smog Manhattan Sky Shader.
// Strictly honors GODOT_PITFALLS.md sky budget:
// - Total procedural noise budget: 9 octaves/pixel (2 cirrus + 4 deck + 3 sun-shadow; <= 10 cap)
// - Zero dynamic per-frame clock references -> prevents Forward+ radiance cubemap thrash every frame
// - Clean Green-Zone cool-slate overcast <-> Red-Zone olive-amber smog transition
// - Preserves all DistrictManager & test shader uniforms cleanly.

uniform sampler2D overcast_sky_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform sampler2D infected_smog_tex : source_color, filter_linear_mipmap, repeat_enable;
uniform float use_sky_textures : hint_range(0.0, 1.0) = 1.0;
uniform float infection_blend : hint_range(0.0, 1.0) = 0.28;
uniform float exposure_scale : hint_range(0.4, 2.0) = 1.0;

uniform vec3 green_zenith_color : source_color = vec3(0.14, 0.19, 0.26);
uniform vec3 green_horizon_color : source_color = vec3(0.54, 0.58, 0.63);
uniform vec3 red_zenith_color : source_color = vec3(0.17, 0.19, 0.13);
uniform vec3 red_horizon_color : source_color = vec3(0.64, 0.54, 0.40);

uniform float cloud_coverage : hint_range(0.0, 1.0) = 0.72;
uniform float cloud_speed : hint_range(0.0, 0.08) = 0.006;
uniform float sun_halo_strength : hint_range(0.0, 2.0) = 0.42;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 43.23);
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

// 2-octave fBM for upper cirrus veil
float fbm2(vec2 p) {
	mat2 rot = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));
	float v = 0.62 * value_noise(p);
	p = rot * p * 2.08 + vec2(11.3, 7.1);
	v += 0.38 * value_noise(p);
	return v;
}

// 3-octave fBM for storm stratus deck
float fbm3(vec2 p) {
	mat2 rot = mat2(vec2(0.80, 0.60), vec2(-0.60, 0.80));
	float v = 0.56 * value_noise(p);
	p = rot * p * 2.04 + vec2(11.3, 7.1);
	v += 0.28 * value_noise(p);
	p = rot * p * 2.06 + vec2(5.7, 13.4);
	v += 0.16 * value_noise(p);
	return v;
}

vec2 dir_to_equirect_uv(vec3 d) {
	vec3 n = normalize(d);
	float u = atan(n.z, n.x) / (2.0 * PI) + 0.5;
	float v = acos(clamp(n.y, -1.0, 1.0)) / PI;
	return vec2(u, v);
}

void sky() {
	vec3 dir = normalize(EYEDIR);
	float inf = clamp(infection_blend, 0.0, 1.0);
	float red_haze = smoothstep(0.55, 1.0, inf);
	float elev = max(dir.y, 0.0);

	// Track main DirectionalLight3D cleanly (fallback matches AtmosphereDirector raking sun)
	vec3 sun_dir = LIGHT0_ENABLED ? normalize(LIGHT0_DIRECTION) : normalize(vec3(0.34, 0.54, -0.77));
	float sun_cos = clamp(dot(dir, sun_dir), 0.0, 1.0);

	// Crisp atmospheric background gradient (cool slate-blue NYC storm sky -> olive-amber Red Zone)
	vec3 zenith_col = mix(green_zenith_color, red_zenith_color, red_haze);
	vec3 mid_col = mix(vec3(0.32, 0.38, 0.46), vec3(0.45, 0.41, 0.27), red_haze);
	vec3 horizon_col = mix(green_horizon_color, red_horizon_color, red_haze);

	vec3 sky_grad = mix(horizon_col, mid_col, smoothstep(0.0, 0.24, elev));
	sky_grad = mix(sky_grad, zenith_col, smoothstep(0.20, 0.78, elev));

	// Subtle HDRI overcast/smog tint (keeps cloud silhouette crisp while enriching horizon light)
	if (use_sky_textures > 0.001) {
		vec2 eq_uv = dir_to_equirect_uv(dir);
		vec3 tex_col = mix(texture(overcast_sky_tex, eq_uv).rgb, texture(infected_smog_tex, eq_uv).rgb, red_haze);
		sky_grad = mix(sky_grad, sky_grad * mix(vec3(0.84), vec3(1.16), clamp(tex_col, vec3(0.0), vec3(1.4))), use_sky_textures * 0.16);
	}

	// Restrained smog-diffused sun glow (luminous cloud breaks without blowing out sky)
	vec3 sun_tint = mix(vec3(0.96, 0.92, 0.84), vec3(1.04, 0.80, 0.46), red_haze);
	float mie_wide = pow(sun_cos, 6.0) * 0.22;
	float mie_core = pow(sun_cos, 36.0) * 0.44;
	float sun_disc = smoothstep(0.997, 0.9994, sun_cos) * 0.92;
	vec3 sky_lit = sky_grad + sun_tint * (mie_wide + mie_core + sun_disc) * sun_halo_strength;

	// Perspective-projected Manhattan storm clouds (strictly 9 noise octaves total, static radiance-safe!)
	float above_horizon = smoothstep(-0.01, 0.035, dir.y);
	if (above_horizon > 0.001) {
		vec2 static_drift = vec2(cloud_speed * 26.0, -cloud_speed * 14.0);
		vec2 dome_uv = dir.xz / (elev + 0.22);

		// 1. Upper wispy overcast streaks (2 octaves)
		vec2 high_uv = dome_uv * vec2(0.55, 1.05) + static_drift * 0.6;
		float cirrus = smoothstep(0.36, 0.80, fbm2(high_uv));
		vec3 cirrus_col = mix(vec3(0.62, 0.67, 0.73), vec3(0.74, 0.64, 0.44), red_haze);
		sky_lit = mix(sky_lit, cirrus_col, cirrus * 0.28 * above_horizon);

		// 2. Brooding mid-altitude storm cloud deck (3 + 1 = 4 octaves)
		vec2 deck_uv = vec2(dome_uv.x * 0.68, dome_uv.y * 1.12) + static_drift;
		float stratus = fbm3(deck_uv);
		float billow = value_noise(dome_uv * 2.15 - static_drift * 0.5);
		float raw_dens = stratus * 0.74 + billow * 0.26;
		float thresh = mix(0.62, 0.28, cloud_coverage);
		float dens = smoothstep(thresh, thresh + 0.34, raw_dens);

		// 3. Directional self-shadowing sample toward sun (3 octaves -> 9 total octaves/pixel)
		vec2 sun_step = normalize(sun_dir.xz + vec2(0.0001)) * 0.26;
		vec2 sun_deck_uv = vec2((dome_uv.x + sun_step.x) * 0.68, (dome_uv.y + sun_step.y) * 1.12) + static_drift;
		float dens_sun = smoothstep(thresh, thresh + 0.34, fbm3(sun_deck_uv) * 0.82 + billow * 0.18);

		float light_trans = clamp((dens - dens_sun) * 3.4 + 0.42, 0.0, 1.0);
		float edge_rim = (1.0 - smoothstep(0.15, 0.82, dens)) * pow(sun_cos, 3.2);

		vec3 cloud_dark_green = vec3(0.13, 0.17, 0.23);
		vec3 cloud_lit_green = vec3(0.68, 0.72, 0.76);
		vec3 cloud_dark_red = vec3(0.17, 0.18, 0.12);
		vec3 cloud_lit_red = vec3(0.72, 0.60, 0.38);

		vec3 c_dark = mix(cloud_dark_green, cloud_dark_red, red_haze);
		vec3 c_lit = mix(cloud_lit_green, cloud_lit_red, red_haze);
		vec3 cloud_col = mix(c_dark, c_lit, clamp(light_trans * (0.68 + 0.32 * pow(sun_cos, 1.4)), 0.0, 1.0));
		cloud_col += sun_tint * (edge_rim * 0.50 + pow(sun_cos, 12.0) * (1.0 - dens * 0.78) * 0.26) * sun_halo_strength;

		float cloud_fade = smoothstep(0.015, 0.09, elev);
		sky_lit = mix(sky_lit, cloud_col, dens * cloud_fade * 0.94);
	}

	// Urban ground bounce hemisphere + tight extreme-horizon smog band
	vec3 ground_bounce = mix(vec3(0.20, 0.23, 0.27), vec3(0.28, 0.24, 0.17), red_haze);
	vec3 final_sky = mix(ground_bounce, sky_lit, smoothstep(-0.10, 0.015, dir.y));

	float horizon_band = pow(1.0 - clamp(abs(dir.y), 0.0, 1.0), 11.0);
	vec3 smog_veil = mix(horizon_col * 0.96, horizon_col * 1.02 + sun_tint * 0.06 * pow(sun_cos, 2.5), 0.55);
	final_sky = mix(final_sky, smog_veil, horizon_band * 0.40);

	COLOR = final_sky * exposure_scale;
}
