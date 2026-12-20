shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

// Slice 1.6 understated ash-gray + subtle dark crimson high-speed slipstream shader.

uniform vec3 hot_core_color : source_color = vec3(0.46, 0.42, 0.42);
uniform vec3 mid_crimson_color : source_color = vec3(0.26, 0.13, 0.13);
uniform vec3 smoke_dark_color : source_color = vec3(0.20, 0.21, 0.23);
uniform float scroll_speed = 3.4;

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

	float n1 = noise2(vec2(u * 9.0 - TIME * scroll_speed, UV.y * 4.5));
	float n2 = noise2(vec2(u * 19.0 - TIME * (scroll_speed * 1.65), UV.y * 9.0 + 2.7));
	float wisp = n1 * 0.65 + n2 * 0.35;

	float edge_erode = smoothstep(0.15 + (1.0 - u) * 0.48, 0.92, (1.0 - v_center) * (0.65 + wisp * 0.72));
	float core_line = exp(-v_center * v_center * 9.5) * smoothstep(0.18, 0.88, u);

	vec3 col = mix(smoke_dark_color, mid_crimson_color, smoothstep(0.12, 0.72, u * (0.6 + wisp * 0.55)));
	col = mix(col, hot_core_color, clamp(core_line * (0.75 + wisp * 0.45), 0.0, 1.0));

	float alpha = edge_erode * COLOR.a * smoothstep(0.0, 0.14, u) * 0.42;
	ALBEDO = col;
	ALPHA = clamp(alpha, 0.0, 1.0);
}
