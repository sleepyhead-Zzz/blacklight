shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_disabled, diffuse_burley, specular_schlick_ggx;

// Prototype (2009) ART_BIBLE-compliant Biomass Tendril Shader (de-neonized!).
// Glossy wet jet-black obsidian chitin with subtle recessed dark-crimson organic sinew.
// Strictly zero emission when dormant (erupt_factor <= 0.05) and ultra-restrained dark
// arterial crevice tint ONLY during brief AirDash / HeavyLand / Combat flare moments.

uniform vec3 carapace_color : source_color = vec3(0.018, 0.015, 0.019);
uniform vec3 ridge_highlight : source_color = vec3(0.085, 0.082, 0.095);
uniform vec3 sinew_crevice_color : source_color = vec3(0.18, 0.025, 0.026);
uniform vec3 vein_color : source_color = vec3(0.32, 0.032, 0.030);
uniform float erupt_factor = 0.0;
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
	float n1 = noise2(vec2(UV.x * 5.0 + phase_offset, v_t * 6.5 - TIME * 1.6));
	float n2 = noise2(vec2(UV.x * 11.0 - TIME * 0.5, v_t * 14.0 - TIME * 2.6));
	float vein = pow(clamp(1.0 - abs(n1 * 2.0 - 1.0), 0.0, 1.0), 7.5);
	float ridge = pow(clamp(1.0 - abs(n2 * 2.0 - 1.0), 0.0, 1.0), 3.0);

	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndv, 3.2);

	vec3 col = mix(carapace_color, ridge_highlight, ridge * 0.35 + fresnel * 0.32);
	col = mix(col, sinew_crevice_color, clamp(vein * 0.72, 0.0, 1.0));

	// Strictly zero emission at rest; capped dark arterial crevice tint ONLY on active surge
	float active_gate = smoothstep(0.05, 0.35, erupt_factor);
	vec3 emis = vein_color * vein * active_gate * 0.22;

	ALBEDO = col;
	ROUGHNESS = mix(0.14, 0.28, vein);
	METALLIC = mix(0.36, 0.08, vein);
	SPECULAR = 0.90;
	CLEARCOAT = 0.45;
	CLEARCOAT_ROUGHNESS = 0.16;
	EMISSION = emis;
}
