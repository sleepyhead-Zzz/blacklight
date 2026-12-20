shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Slice 1.5 Erupting wet-obsidian & molten-crimson Blacklight biomass tendril/spike shader.

uniform vec3 carapace_color : source_color = vec3(0.018, 0.009, 0.012);
uniform vec3 vein_color : source_color = vec3(1.55, 0.045, 0.055);
uniform float erupt_factor = 0.6;
uniform float phase_offset = 0.0;
uniform float wriggle_strength = 0.14;
uniform float wriggle_speed = 6.5;

varying float v_t;
varying vec3 v_local;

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

void vertex() {
	float t = clamp(UV.y, 0.0, 1.0);
	v_t = t;
	float wave_amp = wriggle_strength * t * t * clamp(erupt_factor, 0.05, 1.2);
	float sway_x = sin(TIME * wriggle_speed + t * 5.2 + phase_offset) * wave_amp;
	float sway_z = cos(TIME * wriggle_speed * 0.87 + t * 4.4 + phase_offset * 1.37) * wave_amp;
	VERTEX.x += sway_x;
	VERTEX.z += sway_z;
	VERTEX *= max(erupt_factor, 0.001);
	v_local = VERTEX;
}

void fragment() {
	float n1 = noise2(vec2(UV.x * 5.0 + phase_offset, v_t * 6.5 - TIME * 1.8));
	float n2 = noise2(vec2(UV.x * 11.0 - TIME * 0.6, v_t * 14.0 - TIME * 3.1));
	float vein = pow(clamp(1.0 - abs(n1 * 2.0 - 1.0), 0.0, 1.0), 9.0);
	float micro_vein = pow(clamp(1.0 - abs(n2 * 2.0 - 1.0), 0.0, 1.0), 11.0);
	float hot_tip = smoothstep(0.78, 1.0, v_t) * 0.38;
	float base_glow = (1.0 - smoothstep(0.0, 0.20, v_t)) * 0.24;
	float glow = clamp((vein * 0.85 + micro_vein * 0.45 + hot_tip + base_glow) * clamp(erupt_factor, 0.0, 1.0), 0.0, 1.0);

	ALBEDO = mix(carapace_color, vec3(0.16, 0.012, 0.016), clamp(glow * 0.55, 0.0, 1.0));
	ROUGHNESS = mix(0.13, 0.24, vein);
	METALLIC = 0.35;
	SPECULAR = 0.96;
	EMISSION = vein_color * glow * 0.92;
}
