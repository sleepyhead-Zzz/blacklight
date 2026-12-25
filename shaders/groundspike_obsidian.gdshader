shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Prototype (2009) Razor-Sharp Wet Obsidian Chitin Groundspike Shader (heavy_land_spikes.jpg).
// High-contrast fluted jet-black volcanic glass/chitin blades with procedural tangent-space
// fluted ridge normal perturbation, crisp directional rim specular sheen, and deep dark
// dried-blood organic roots hugging the asphalt crater base. STRICTLY ZERO EMISSION.

uniform vec3 obsidian_color : source_color = vec3(0.011, 0.012, 0.015);
uniform vec3 ridge_sheen_color : source_color = vec3(0.16, 0.18, 0.22);
uniform vec3 root_sinew_color : source_color = vec3(0.11, 0.018, 0.018);
uniform vec3 base_dust_color : source_color = vec3(0.16, 0.165, 0.175);
uniform float erupt_progress : hint_range(0.0, 1.0) = 1.0;
uniform float wetness : hint_range(0.0, 1.0) = 0.94;

varying vec3 v_local;
varying float v_height;

float hash31(vec3 p) {
	p = fract(p * 0.1031);
	p += dot(p, p.zyx + 31.32);
	return fract((p.x + p.y) * p.z);
}

float noise3(vec3 x) {
	vec3 i = floor(x);
	vec3 f = fract(x);
	f = f * f * (3.0 - 2.0 * f);
	return mix(
		mix(
			mix(hash31(i + vec3(0.0, 0.0, 0.0)), hash31(i + vec3(1.0, 0.0, 0.0)), f.x),
			mix(hash31(i + vec3(0.0, 1.0, 0.0)), hash31(i + vec3(1.0, 1.0, 0.0)), f.x),
			f.y
		),
		mix(
			mix(hash31(i + vec3(0.0, 0.0, 1.0)), hash31(i + vec3(1.0, 0.0, 1.0)), f.x),
			mix(hash31(i + vec3(0.0, 1.0, 1.0)), hash31(i + vec3(1.0, 1.0, 1.0)), f.x),
			f.y
		),
		f.z
	);
}

float fluted_height(vec3 p) {
	// Elongated spiral-fluted chitin ridges running sharply up each spike blade
	vec3 sp = vec3(p.x * 11.5, p.y * 2.4, p.z * 11.5);
	float n1 = noise3(sp);
	float n2 = noise3(sp * 2.4 + vec3(1.7, 0.6, 3.3));
	float ridge_a = pow(clamp(1.0 - abs(n1 * 2.0 - 1.0), 0.0, 1.0), 2.2);
	float ridge_b = pow(clamp(1.0 - abs(n2 * 2.0 - 1.0), 0.0, 1.0), 2.8);
	return ridge_a * 0.68 + ridge_b * 0.32;
}

void vertex() {
	v_local = VERTEX;
	v_height = max(VERTEX.y, 0.0);
	float ep = clamp(erupt_progress, 0.001, 1.0);
	VERTEX.y *= ep;
	VERTEX.xz *= mix(0.62, 1.0, ep);
}

void fragment() {
	float h0 = fluted_height(v_local);
	float hx = fluted_height(v_local + vec3(0.025, 0.0, 0.0));
	float hz = fluted_height(v_local + vec3(0.0, 0.0, 0.025));
	float hy = fluted_height(v_local + vec3(0.0, 0.04, 0.0));

	// View-space tangent-plane fluted obsidian normal perturbation (tangent-attribute independent!)
	vec3 grad_obj = vec3(h0 - hx, (h0 - hy) * 0.35, h0 - hz) * 2.5;
	vec3 grad_view = (VIEW_MATRIX * MODEL_MATRIX * vec4(grad_obj, 0.0)).xyz;
	vec3 tangent_pert = grad_view - NORMAL * dot(grad_view, NORMAL);
	vec3 n_pert = normalize(NORMAL + tangent_pert);

	float micro = noise3(vec3(v_local.x * 20.0, v_height * 4.5, v_local.z * 20.0));
	float height_gloss = smoothstep(0.18, 1.35, v_height);
	float root_mask = (1.0 - smoothstep(0.06, 0.62, v_height)) * smoothstep(0.28, 0.78, micro);
	float dust_mask = (1.0 - smoothstep(0.0, 0.28, v_height)) * (1.0 - root_mask * 0.5);

	float ndv = clamp(dot(n_pert, normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndv, 3.2) * height_gloss;
	float sharp_ridge = smoothstep(0.45, 0.92, h0);

	vec3 col = mix(obsidian_color, ridge_sheen_color, sharp_ridge * 0.42 + fresnel * 0.50 * wetness);
	col = mix(col, root_sinew_color, root_mask * 0.72);
	col = mix(col, base_dust_color, dust_mask * 0.34);

	NORMAL = n_pert;
	ALBEDO = col;
	ROUGHNESS = clamp(mix(0.30, 0.11, sharp_ridge * wetness * height_gloss) + root_mask * 0.16 + dust_mask * 0.36, 0.10, 0.68);
	METALLIC = mix(0.18 * height_gloss, 0.02, clamp(root_mask + dust_mask, 0.0, 1.0));
	SPECULAR = mix(0.42, 0.88, height_gloss) * (1.0 - dust_mask * 0.55);
	CLEARCOAT = wetness * 0.70 * height_gloss * (1.0 - clamp(root_mask * 0.5 + dust_mask, 0.0, 1.0));
	CLEARCOAT_ROUGHNESS = 0.10;
	EMISSION = vec3(0.0);
}
