shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_disabled, unshaded;

// Slice 1.6 translucent pale-gray daylight concrete dust pressure wave shader.

uniform vec3 core_color : source_color = vec3(0.86, 0.85, 0.82);
uniform vec3 outer_color : source_color = vec3(0.58, 0.58, 0.56);
uniform float progress = 0.0; // 0..1 over ring lifetime
uniform float ring_thickness = 0.18;
uniform float alpha_strength = 0.50;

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
	vec2 p = UV * 2.0 - 1.0;
	float r = length(p);
	vec2 dir = p / max(r, 0.001);

	// Use continuous unit-circle coords to eliminate atan(-PI/+PI) branch-cut seam.
	float n = noise2(dir * 2.8 + vec2(r * 3.5 - TIME * 1.8, r * 2.2 + TIME * 1.1));
	float n2 = noise2(dir * 6.4 - vec2(progress * 3.0 + 3.1, r * 4.5));
	float jagged = (n * 0.65 + n2 * 0.35 - 0.5) * 0.14;

	float wave_pos = mix(0.24, 0.86, clamp(progress, 0.0, 1.0));
	float dist = r - wave_pos + jagged;
	float width = mix(ring_thickness, ring_thickness * 0.55, progress);

	float band = 1.0 - smoothstep(0.0, width, abs(dist));
	float dust_front = exp(-abs(dist - 0.02) * 24.0);
	float fade = pow(clamp(1.0 - progress, 0.0, 1.0), 1.45);
	float edge_clip = 1.0 - smoothstep(0.88, 1.0, r);

	vec3 col = mix(outer_color, core_color, clamp(dust_front * 1.05, 0.0, 1.0));
	float alpha = clamp((band * 0.78 + dust_front * 0.65) * fade * edge_clip * alpha_strength, 0.0, 1.0);
	// Erode trailing edge with organic dusty noise.
	alpha *= smoothstep(0.18, 0.68, n + (1.0 - progress) * 0.48);

	ALBEDO = col;
	ALPHA = alpha;
}
