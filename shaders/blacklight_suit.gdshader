shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Slice 1.6 Prototype 1 Alex Mercer daylight palette shader.
// Matte charcoal-black leather jacket, light-medium heather gray hoodie underlayer,
// dark slate-blue denim jeans, and worn dark brown-black boots.
// Strictly zero emission at rest (biomass_intensity = 0.0); understated dark crimson
// veins pulse only when triggered during AirDash or heavy landing impact.

uniform sampler2D leather_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D leather_roughness : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 jacket_color : source_color = vec3(0.075, 0.078, 0.086);
uniform vec3 hoodie_color : source_color = vec3(0.46, 0.48, 0.50);
uniform vec3 jeans_color : source_color = vec3(0.11, 0.13, 0.17);
uniform vec3 boots_color : source_color = vec3(0.06, 0.055, 0.05);
uniform vec3 vein_emission_color : source_color = vec3(0.95, 0.06, 0.06);
uniform float biomass_intensity = 0.0;
uniform float vein_pulse_speed = 3.8;

varying vec3 local_pos;
varying vec3 local_normal;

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
	local_pos = VERTEX;
	local_normal = NORMAL;
}

void fragment() {
	// Soldier.glb vertices are in centimeters before Character 0.01 scale (z ~0..183).
	vec2 tex_uv = UV * 6.0;
	vec3 l_nrm = texture(leather_normal, tex_uv).rgb;
	float l_rgh = texture(leather_roughness, tex_uv).r;

	// Use Soldier bind-pose Z-up in mesh space (z in 0..183, y front/back, x left/right).
	float body_h = clamp(local_pos.z / 183.0, 0.0, 1.0);
	float is_boots = 1.0 - smoothstep(0.11, 0.145, body_h);
	float is_jacket = smoothstep(0.49, 0.55, body_h);
	float is_collar = smoothstep(0.79, 0.85, body_h) * (1.0 - smoothstep(0.88, 0.93, body_h));
	float is_hem = smoothstep(0.45, 0.48, body_h) * (1.0 - smoothstep(0.50, 0.53, body_h)) * (1.0 - smoothstep(16.0, 26.0, abs(local_pos.x)));
	float is_hoodie = clamp(is_collar + is_hem * 0.92, 0.0, 1.0);
	float is_arm = smoothstep(20.0, 34.0, abs(local_pos.x)) * is_jacket;
	float is_spine = (1.0 - smoothstep(4.0, 11.0, abs(local_pos.x))) * smoothstep(0.56, 0.84, body_h);

	// Daylight Alex Mercer palette: boots -> denim jeans -> matte charcoal leather jacket -> heather gray hoodie.
	vec3 base_col = mix(jeans_color, boots_color, is_boots);
	base_col = mix(base_col, jacket_color, is_jacket);
	base_col = mix(base_col, hoodie_color, is_hoodie);

	// Physically believable matte roughness separation across leather, denim, boots, and cotton hoodie.
	float rgh_jeans = clamp(l_rgh * 0.06 + 0.81, 0.80, 0.88);
	float rgh_boots = clamp(l_rgh * 0.14 + 0.68, 0.64, 0.82);
	float rgh_jacket = clamp(l_rgh * 0.18 + 0.62, 0.62, 0.80);
	float rgh = mix(rgh_jeans, rgh_boots, is_boots);
	rgh = mix(rgh, rgh_jacket, is_jacket);
	rgh = mix(rgh, 0.86, is_hoodie);

	float met = mix(0.0, 0.05, is_boots);
	met = mix(met, 0.04, is_jacket);
	met = mix(met, 0.0, is_hoodie);

	float vein_mask = 0.0;
	vec3 emission_out = vec3(0.0);
	if (biomass_intensity > 0.001) {
		vec3 vp = local_pos * 0.11 + vec3(0.0, TIME * 0.25, -TIME * 0.42);
		float n1 = noise3(vp);
		float n2 = noise3(vp * 2.3 + vec3(4.2, 1.7, 3.1));
		float ridge = 1.0 - abs(n1 * 2.0 - 1.0);
		float ridge2 = 1.0 - abs(n2 * 2.0 - 1.0);
		float vein_pattern = pow(clamp(ridge * 0.62 + ridge2 * 0.44, 0.0, 1.0), 15.0);
		float vein_region = clamp(is_arm * 0.9 + is_spine * 0.8 + is_collar * 0.4, 0.0, 1.0);
		float pulse = 0.72 + 0.28 * sin(TIME * vein_pulse_speed - body_h * 9.0);
		float bio_clamped = clamp(biomass_intensity, 0.0, 0.55);
		vein_mask = vein_pattern * vein_region * bio_clamped * pulse;
		emission_out = vein_emission_color * vein_mask * 0.45;
	}

	ALBEDO = mix(base_col, vec3(0.14, 0.02, 0.025), clamp(vein_mask * 0.75, 0.0, 1.0));
	NORMAL_MAP = l_nrm;
	NORMAL_MAP_DEPTH = mix(0.40, 0.68, is_jacket * (1.0 - is_hoodie));
	ROUGHNESS = mix(rgh, 0.35, clamp(vein_mask, 0.0, 1.0));
	METALLIC = met;
	SPECULAR = mix(0.32, 0.42, is_jacket * (1.0 - is_hoodie));
	EMISSION = emission_out;
}
