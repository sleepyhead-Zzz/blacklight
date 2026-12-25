shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

// Prototype (2009) Restrained Dark-Crimson & Ash High-Speed Slipstream Ribbon Shader.
// Matches docs/references/alex_mercer_glide.jpg & rooftop_skyline.jpg:
// thin wispy dark-crimson/smoke-ash aerodynamic strands, zero neon glow.

uniform vec3 hot_core_color : source_color = vec3(0.34, 0.26, 0.26);
uniform vec3 mid_crimson_color : source_color = vec3(0.28, 0.055, 0.058);
uniform vec3 smoke_dark_color : source_color = vec3(0.14, 0.145, 0.16);
uniform float scroll_speed = 3.6;
uniform float alpha_cap : hint_range(0.05, 0.65) = 0.36;

float hash21(vec2 p) {
	p = fract(p * vec2(127.1, 311.7));
	p += dot(p, p + 43.17);
	return fract(p.x * p.y);
}

float noise2(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(hash21(i), hash21(i + vec2(1.0, 0.0)), f.x),
		mix(hash21(i + vec2(0.0, 1.0)), hash21(i + vec2(1.0, 1.0)), f.x),
		f.y
	);
}

void fragment() {
	// UV.x: 0 = tail, 1 = leading tip behind hero. UV.y: 0..1 across ribbon width.
	float u = UV.x;
	float v_center = abs(UV.y * 2.0 - 1.0);

	float n1 = noise2(vec2(u * 10.0 - TIME * scroll_speed, UV.y * 5.0));
	float n2 = noise2(vec2(u * 22.0 - TIME * (scroll_speed * 1.7), UV.y * 11.0 + 2.7));
	float strand = smoothstep(0.25, 0.85, n1 * 0.60 + n2 * 0.40);

	float edge_erode = smoothstep(0.18 + (1.0 - u) * 0.46, 0.92, (1.0 - v_center) * (0.55 + strand * 0.82));
	float core_line = exp(-v_center * v_center * 12.0) * smoothstep(0.18, 0.88, u);

	vec3 col = mix(smoke_dark_color, mid_crimson_color, smoothstep(0.12, 0.74, u * (0.58 + strand * 0.55)));
	col = mix(col, hot_core_color, clamp(core_line * (0.65 + strand * 0.40), 0.0, 1.0));

	float alpha = edge_erode * COLOR.a * smoothstep(0.0, 0.14, u) * smoothstep(1.0, 0.88, u) * alpha_cap;
	ALBEDO = col;
	ALPHA = clamp(alpha, 0.0, alpha_cap);
}
