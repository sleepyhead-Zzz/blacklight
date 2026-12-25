shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Prototype (2009) Red-Zone Infected Hive & Building Biomass Growth Shader (Round 2).
// Eliminates metallic gold/bronze tinsel reflection under smog sky:
// - Matte-to-damp charred charcoal crust (roughness 0.50..0.78, METALLIC = 0.0, SPECULAR <= 0.40, CLEARCOAT <= 0.20)
// - Deep dried-blood necrotic crimson sinew tissue
// - Recessed warm smoldering volcanic ember-orange core veins & pod fissures (street_wallrun.jpg)

uniform sampler2D tissue_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tissue_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D tissue_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 necrotic_crust_color : source_color = vec3(0.070, 0.036, 0.030);
uniform vec3 raw_flesh_color : source_color = vec3(0.24, 0.048, 0.034);
uniform vec3 blister_subsurface_color : source_color = vec3(0.95, 0.28, 0.055);

uniform float uv_scale : hint_range(0.2, 8.0) = 1.6;
uniform float pulse_speed : hint_range(0.0, 4.0) = 1.40;
uniform float pulse_displacement : hint_range(0.0, 0.08) = 0.020;
uniform float blister_warmth : hint_range(0.0, 0.85) = 0.54;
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

	float macro = noise3(v_world_pos * 0.58);
	float mid_muscle = noise3(v_world_pos * 1.9 + vec3(0.0, TIME * 0.06, 0.0));
	float fissure_n = noise3(v_world_pos * 2.8 + vec3(0.0, TIME * 0.14, 0.0));
	float veins = pow(clamp(1.0 - abs(fissure_n * 2.0 - 1.0), 0.0, 1.0), 6.0);
	float pulse = 0.62 + 0.38 * sin(TIME * pulse_speed * 1.4 - v_world_pos.y * 1.1 + macro * 4.0);

	float tex_luma = dot(tex_alb, vec3(0.299, 0.587, 0.114));
	float tex_warm = clamp((tex_alb.r - tex_alb.b * 1.15) * 2.6, 0.0, 1.0);
	float damp_sinew = smoothstep(0.28, 0.78, tex_warm * 0.60 + mid_muscle * 0.40);

	// Matte-damp charred organic crust contrasted against dried-blood crimson muscle cords
	vec3 base_tissue = mix(necrotic_crust_color, raw_flesh_color, smoothstep(0.24, 0.78, macro * 0.55 + damp_sinew * 0.45));
	vec3 tissue_col = mix(base_tissue, tex_alb * vec3(0.70, 0.46, 0.42), 0.58);
	tissue_col *= mix(0.72, 1.14, smoothstep(0.15, 0.85, tex_luma));
	tissue_col = mix(tissue_col, blister_subsurface_color * 0.38, veins * 0.45);

	// Deep recessed volcanic ember-orange fissures & tumor cracks (street_wallrun.jpg)
	float cavity_mask = smoothstep(0.42, 0.88, macro) * veins;
	float tex_ember = smoothstep(0.45, 0.86, tex_warm) * veins * 0.50;
	float ember_core = clamp(cavity_mask + tex_ember, 0.0, 1.0) * pulse;
	vec3 emis = blister_subsurface_color * ember_core * clamp(blister_warmth, 0.0, 0.85) * (1.0 + damage_ratio * 0.65);

	// Matte rough necrotic crust (0.50..0.78) + damp dark-crimson sinew (0.34..0.46) -> ZERO gold tinsel glare!
	float final_rgh = clamp(mix(0.52, 0.78, tex_rgh) - damp_sinew * 0.16, 0.34, 0.82);

	ALBEDO = tissue_col;
	NORMAL_MAP = tex_nrm;
	NORMAL_MAP_DEPTH = 1.05;
	ROUGHNESS = final_rgh;
	METALLIC = 0.0;
	SPECULAR = mix(0.24, 0.40, damp_sinew);
	CLEARCOAT = mix(0.04, 0.20, damp_sinew);
	CLEARCOAT_ROUGHNESS = 0.38;
	EMISSION = emis;
}
