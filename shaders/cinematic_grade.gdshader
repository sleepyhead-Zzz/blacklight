shader_type canvas_item;

// Prototype (2009) Gritty Filmic Post-Process Color Grading Overlay (Round 2 Calibrated).
// Mounted on CanvasLayer (layer = 1, strictly below GameplayHUD layer = 5).
// Balanced to preserve full shadow detail in Alex's jacket, Hunter anatomy, and Blackwatch vehicles
// while delivering crisp Prototype split-tone grit, subtle vignette, and Comfort-Mode-aware film grain.

uniform sampler2D screen_texture : hint_screen_texture, repeat_disable, filter_linear;

uniform float infection_blend : hint_range(0.0, 1.0) = 0.30;
uniform float comfort_scale : hint_range(0.0, 1.0) = 1.0;
uniform float contrast_strength : hint_range(0.0, 0.6) = 0.10;
uniform float shadow_crush : hint_range(0.0, 0.15) = 0.003;
uniform float sharpen_strength : hint_range(0.0, 0.5) = 0.10;
uniform float saturation_scale : hint_range(0.5, 1.2) = 0.90;
uniform float vignette_strength : hint_range(0.0, 0.7) = 0.20;
uniform float grain_strength : hint_range(0.0, 0.08) = 0.014;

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

	// 3. Selective Prototype (2009) gritty desaturation (preserves crimson blood & fiery orange accents!)
	float luma = dot(col, vec3(0.2126, 0.7152, 0.0722));
	float warm_accent = clamp((col.r - max(col.g * 0.82, col.b)) * 3.0, 0.0, 1.0);
	float eff_sat = mix(saturation_scale, 1.04, warm_accent * 0.65);
	col = mix(vec3(luma), col, eff_sat);

	// 4. Zone-reactive Prototype split-tone grading (neutral-lifted shadows so dark figures read cleanly!)
	float inf = clamp(infection_blend, 0.0, 1.0);
	vec3 shadow_green = vec3(0.96, 0.99, 1.03);
	vec3 shadow_red = vec3(0.96, 0.95, 0.89);
	vec3 high_green = vec3(1.01, 1.00, 0.98);
	vec3 high_red = vec3(1.06, 0.99, 0.86);

	vec3 shadow_tint = mix(shadow_green, shadow_red, inf);
	vec3 high_tint = mix(high_green, high_red, inf);
	float tone_w = smoothstep(0.10, 0.82, luma);
	col *= mix(shadow_tint, high_tint, tone_w);

	// 5. Soft cinematic lens vignette (gently attenuated in Comfort Mode)
	vec2 vig_uv = (uv - vec2(0.5)) * vec2(1.16, 1.0);
	float vig_dist = dot(vig_uv, vig_uv);
	float vig_amt = vignette_strength * mix(0.45, 1.0, comfort_scale);
	float vig = 1.0 - smoothstep(0.22, 0.96, vig_dist) * vig_amt;
	col *= vig;

	// 6. Subtle animated 35mm film grain (heavily damped in Comfort Mode)
	float frame_seed = floor(TIME * 24.0) * 0.037;
	float grain = hash12(FRAGCOORD.xy + vec2(frame_seed * 113.0, frame_seed * 59.0)) - 0.5;
	float grain_w = grain_strength * mix(0.20, 1.0, comfort_scale) * (1.0 - luma * 0.35);
	col += vec3(grain * grain_w);

	COLOR = vec4(clamp(col, vec3(0.0), vec3(1.0)), 1.0);
}
