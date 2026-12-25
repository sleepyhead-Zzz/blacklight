shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Prototype (2009) Red-Zone Infected Hive & Building Biomass Growth Shader (Round 2).
// Dark clotted dried-blood maroon & black-crimson fibrous vascular webbing with wet
// specular mucus sheen and restrained deep-crimson vein throb (emission <= 0.42, zero neon orange).

uniform sampler2D tissue_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tissue_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tissue_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 necrotic_crust_color : source_color = vec3(0.030, 0.014, 0.017);
uniform vec3 raw_flesh_color : source_color = vec3(0.165, 0.022, 0.025);
uniform vec3 blister_subsurface_color : source_color = vec3(0.46, 0.042, 0.038);

uniform float uv_scale : hint_range(0.2, 8.0) = 1.6;
uniform float pulse_speed : hint_range(0.0, 4.0) = 1.25;
uniform float pulse_displacement : hint_range(0.0, 0.08) = 0.018;
uniform float blister_warmth : hint_range(0.0, 0.42) = 0.36;
uniform float damage_ratio : hint_range(0.0, 1.0) = 0.0;

varying vec3 v_world_pos;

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

void vertex() {
	float wave = sin(TIME * pulse_speed + VERTEX.y * 2.2 + VERTEX.x * 1.7);
	float breath = (0.5 + 0.5 * wave) * pulse_displacement * (1.0 + damage_ratio * 0.65);
	VERTEX += NORMAL * breath;
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv_t = UV * uv_scale;
	vec3 tex_alb = texture(tissue_albedo, uv_t).rgb;
	vec3 tex_nrm = texture(tissue_normal, uv_t).rgb;
	float tex_rgh = texture(tissue_roughness, uv_t).r;

	float macro = noise3(v_world_pos * 0.62);
	float mid_muscle = noise3(v_world_pos * 2.1 + vec3(0.0, TIME * 0.04, 0.0));
	// Fibrous vascular webbing along vertical/diagonal organic cords
	vec3 warp = vec3(macro * 0.65, 0.0, mid_muscle * 0.65);
	float web_a = noise3(v_world_pos * vec3(2.8, 1.1, 2.8) + warp);
	float web_b = noise3(v_world_pos * vec3(5.6, 2.3, 5.6) - warp * 0.7);
	float tendon_strands = pow(clamp(1.0 - abs(web_a * 2.0 - 1.0), 0.0, 1.0), 4.2);
	float fine_fibers = pow(clamp(1.0 - abs(web_b * 2.0 - 1.0), 0.0, 1.0), 3.4);
	float veins = clamp(tendon_strands * 0.72 + fine_fibers * 0.42, 0.0, 1.0);
	float pulse = 0.58 + 0.42 * sin(TIME * pulse_speed * 1.3 - v_world_pos.y * 1.05 + macro * 4.2);

	float tex_luma = dot(tex_alb, vec3(0.299, 0.587, 0.114));
	float tex_red = clamp((tex_alb.r - max(tex_alb.g, tex_alb.b) * 1.05) * 2.2, 0.0, 1.0);
	float damp_sinew = smoothstep(0.24, 0.78, tex_red * 0.45 + mid_muscle * 0.35 + veins * 0.35);

	// Shift texture albedo away from bright orange toward dried-blood maroon & black-crimson
	vec3 tex_maroon = vec3(tex_alb.r * 0.46, tex_alb.g * 0.22, tex_alb.b * 0.30);
	vec3 base_tissue = mix(necrotic_crust_color, raw_flesh_color, smoothstep(0.22, 0.80, macro * 0.48 + damp_sinew * 0.52));
	vec3 tissue_col = mix(base_tissue, tex_maroon, 0.48);
	tissue_col *= mix(0.68, 1.12, smoothstep(0.14, 0.86, tex_luma));
	tissue_col = mix(tissue_col, blister_subsurface_color * 0.34, veins * 0.55);

	// Restrained deep-crimson vascular throb strictly capped at <= 0.42 (zero neon orange)
	float cavity_mask = smoothstep(0.40, 0.88, macro) * tendon_strands;
	float vein_throb = clamp(cavity_mask * 0.85 + tex_red * veins * 0.28, 0.0, 1.0) * pulse;
	float em_gain = min(blister_warmth, 0.42) * (1.0 + damage_ratio * 0.35);
	vec3 emis = clamp(blister_subsurface_color * vein_throb * em_gain, vec3(0.0), vec3(0.42));

	// Wet specular mucus highlights over dark fibrous webbing (0.18..0.72 roughness, wet clearcoat)
	float final_rgh = clamp(mix(0.46, 0.70, tex_rgh) - damp_sinew * 0.26 - veins * 0.10, 0.18, 0.72);

	ALBEDO = tissue_col;
	NORMAL_MAP = tex_nrm;
	NORMAL_MAP_DEPTH = 1.18;
	ROUGHNESS = final_rgh;
	METALLIC = 0.0;
	SPECULAR = mix(0.32, 0.62, damp_sinew);
	CLEARCOAT = mix(0.12, 0.54, damp_sinew);
	CLEARCOAT_ROUGHNESS = 0.16;
	EMISSION = emis;
}
