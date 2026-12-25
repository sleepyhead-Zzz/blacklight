shader_type canvas_item;

// Prototype (2009) Gritty Filmic Post-Process Color Grading Overlay (Round 2 Calibrated).
// Mounted on CanvasLayer (layer = 1, strictly below GameplayHUD layer = 5).
// Balanced to preserve full shadow detail in Alex's jacket, Hunter anatomy, and Blackwatch vehicles
// while delivering crisp Prototype split-tone grit, subtle vignette, and Comfort-Mode-aware film grain.

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;

uniform float infection_blend : hint_range(0.0, 1.0) = 0.30;
uniform float comfort_scale : hint_range(0.0, 1.0) = 1.0;
uniform float contrast_strength : hint_range(0.0, 0.6) = 0.13;
uniform float shadow_crush : hint_range(0.0, 0.15) = 0.0015;
uniform float sharpen_strength : hint_range(0.0, 0.5) = 0.13;
uniform float saturation_scale : hint_range(0.5, 1.2) = 0.86;
uniform float vignette_strength : hint_range(0.0, 0.7) = 0.22;
uniform float grain_strength : hint_range(0.0, 0.08) = 0.015;
uniform int vision_mode = 0;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec2 uv = SCREEN_UV;
	vec2 px = SCREEN_PIXEL_SIZE;

	vec3 center = texture(screen_texture, uv).rgb;

	// 1. Subtle 4-tap unsharp micro-contrast (tightly clamped to prevent asphalt noise amplification)
	vec3 n_u = texture(screen_texture, uv + vec2(0.0, -px.y)).rgb;
	vec3 n_d = texture(screen_texture, uv + vec2(0.0, px.y)).rgb;
	vec3 n_l = texture(screen_texture, uv + vec2(-px.x, 0.0)).rgb;
	vec3 n_r = texture(screen_texture, uv + vec2(px.x, 0.0)).rgb;
	vec3 blur = (n_u + n_d + n_l + n_r) * 0.25;
	vec3 detail = clamp(center - blur, vec3(-0.045), vec3(0.045));
	vec3 col = clamp(center + detail * sharpen_strength, vec3(0.0), vec3(1.5));

	// 2. Restrained filmic S-curve contrast (zero crushed black holes!)
	col = max(col - vec3(shadow_crush), vec3(0.0)) / max(1.0 - shadow_crush, 0.001);
	vec3 clamped = clamp(col, vec3(0.0), vec3(1.0));
	vec3 s_curve = clamped * clamped * (3.0 - 2.0 * clamped);
	col = mix(col, s_curve, contrast_strength);

	float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
	vec2 vig_uv = (uv - vec2(0.5)) * vec2(1.16, 1.0);
	float vig_dist = dot(vig_uv, vig_uv);
	float vig_amt = vignette_strength * mix(0.45, 1.0, comfort_scale);
	float frame_seed = floor(TIME * 24.0) * 0.037;
	float grain = hash12(FRAGCOORD.xy + vec2(frame_seed * 113.0, frame_seed * 59.0)) - 0.5;
	float grain_w = grain_strength * mix(0.20, 1.0, comfort_scale) * (1.0 - luma * 0.35);

	if (vision_mode == 1) {
		// Prototype 1 Viral Vision: muted sepia-amber world grading while preserving crimson/amber silhouettes
		float v_luma = clamp(luma, 0.0, 1.0);
		float contrast_luma = smoothstep(0.04, 0.94, v_luma);
		vec3 sepia_dark = vec3(0.11, 0.07, 0.035);
		vec3 sepia_mid = vec3(0.45, 0.33, 0.16);
		vec3 sepia_high = vec3(0.82, 0.65, 0.38);
		vec3 sepia_ramp = (contrast_luma < 0.5)
			? mix(sepia_dark, sepia_mid, contrast_luma * 2.0)
			: mix(sepia_mid, sepia_high, (contrast_luma - 0.5) * 2.0);
		float viral_warm = smoothstep(0.06, 0.38, col.r - max(col.g, col.b));
		vec3 world_sepia = mix(col * vec3(1.02, 0.82, 0.52), sepia_ramp, 0.86);
		vec3 viral_highlight = col * vec3(1.12, 0.94, 0.80);
		col = mix(world_sepia, viral_highlight, viral_warm * 0.88);

		float scan = sin(uv.y * 240.0 + TIME * 4.2) * 0.012 * comfort_scale;
		float viral_pulse = sin(TIME * 2.6) * 0.022 * comfort_scale;
		col *= (1.0 + scan + viral_pulse);

		float viral_vig = 1.0 - smoothstep(0.18, 0.92, vig_dist) * clamp(vig_amt * 1.35, 0.0, 0.55);
		col *= viral_vig;
		col += vec3(grain * grain_w * 1.25);
	} else if (vision_mode == 2) {
		// Prototype 1 Thermal Vision: cold steel-blue/slate world grading while preserving orange-red heat signatures
		float t_luma = clamp(luma, 0.0, 1.0);
		float cold_luma = smoothstep(0.03, 0.95, t_luma);
		vec3 cold_dark = vec3(0.05, 0.09, 0.16);
		vec3 cold_mid = vec3(0.18, 0.31, 0.47);
		vec3 cold_high = vec3(0.54, 0.70, 0.82);
		vec3 thermal_ramp = (cold_luma < 0.5)
			? mix(cold_dark, cold_mid, cold_luma * 2.0)
			: mix(cold_mid, cold_high, (cold_luma - 0.5) * 2.0);
		float thermal_warm = smoothstep(0.05, 0.32, col.r - max(col.g, col.b));
		vec3 world_thermal = mix(col * vec3(0.58, 0.78, 1.08), thermal_ramp, 0.88);
		vec3 heat_highlight = col * vec3(1.14, 0.98, 0.76);
		col = mix(world_thermal, heat_highlight, thermal_warm * 0.92);

		float t_scan = sin(uv.y * 280.0 - TIME * 3.0) * 0.010 * comfort_scale;
		col *= (1.0 + t_scan);

		float thermal_vig = 1.0 - smoothstep(0.18, 0.92, vig_dist) * clamp(vig_amt * 1.30, 0.0, 0.52);
		col *= thermal_vig;
		col += vec3(grain * grain_w * 1.15);
	} else {
		// 3. Selective Prototype (2009) gritty desaturation (preserves crimson blood & fiery orange accents!)
		float warm_accent = clamp((col.r - max(col.g * 0.82, col.b)) * 3.0, 0.0, 1.0);
		float eff_sat = mix(saturation_scale, 1.04, warm_accent * 0.65);
		col = mix(vec3(luma), col, eff_sat);

		// 4. Zone-reactive Prototype split-tone grading (cool overcast slate shadows -> Red-Zone olive-amber)
		float inf = clamp(infection_blend, 0.0, 1.0);
		float red_t = smoothstep(0.55, 1.0, inf);
		vec3 shadow_green = vec3(0.95, 0.98, 1.03);
		vec3 shadow_red = vec3(0.96, 0.94, 0.88);
		vec3 high_green = vec3(1.00, 1.00, 0.99);
		vec3 high_red = vec3(1.05, 0.98, 0.86);

		vec3 shadow_tint = mix(shadow_green, shadow_red, red_t);
		vec3 high_tint = mix(high_green, high_red, red_t);
		float tone_w = smoothstep(0.10, 0.82, luma);
		col *= mix(shadow_tint, high_tint, tone_w);

		// 5. Soft cinematic lens vignette (gently attenuated in Comfort Mode)
		float vig = 1.0 - smoothstep(0.22, 0.96, vig_dist) * vig_amt;
		col *= vig;

		// 6. Subtle animated 35mm film grain (heavily damped in Comfort Mode)
		col += vec3(grain * grain_w);
	}

	COLOR = vec4(clamp(col, vec3(0.0), vec3(1.0)), 1.0);
}
