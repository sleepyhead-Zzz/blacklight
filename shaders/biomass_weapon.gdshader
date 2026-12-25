shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// Prototype (2009) Wet-Obsidian Chitin & Dark Arterial Sinew Biomass Weapon Shader.
// Strictly ART_BIBLE-compliant:
// - Glossy jet-black organic carapace with anisotropic-like fibrous micro-striations
// - Deep recessed dark-crimson/maroon sinew crevices (NO neon red glow or lava skin)
// - EMISSION is strictly vec3(0.0) at rest (surge_intensity = 0.0), with subtle dark
//   arterial pulse strictly capped during active heavy strikes / Devastators.

uniform sampler2D albedo_tex : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D roughness_tex : hint_roughness_r, filter_linear_mipmap_anisotropic, repeat_enable;

uniform vec3 carapace_color : source_color = vec3(0.012, 0.013, 0.016);
uniform vec3 ridge_highlight_color : source_color = vec3(0.14, 0.16, 0.20);
uniform vec3 sinew_color : source_color = vec3(0.14, 0.020, 0.022);
uniform vec3 surge_vein_color : source_color = vec3(0.55, 0.04, 0.035);

uniform float use_textures : hint_range(0.0, 1.0) = 1.0;
uniform float uv_scale : hint_range(0.5, 12.0) = 2.5;
uniform float carapace_roughness : hint_range(0.08, 0.55) = 0.26;
uniform float sinew_roughness : hint_range(0.12, 0.65) = 0.32;
uniform float carapace_metallic : hint_range(0.0, 0.85) = 0.18;
uniform float wetness : hint_range(0.0, 1.0) = 0.72;
uniform float normal_depth : hint_range(0.0, 2.0) = 1.25;

// Gameplay-driven uniforms (0.0 at rest -> strictly zero emission).
uniform float surge_intensity : hint_range(0.0, 1.0) = 0.0;
uniform float morph_progress : hint_range(0.0, 1.0) = 1.0;
uniform float pulse_speed : hint_range(0.0, 8.0) = 2.6;

varying vec3 v_local_pos;
varying vec3 v_local_normal;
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

float fbm3(vec3 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 3; i++) {
		v += a * noise3(p);
		p = p * 2.07 + vec3(1.3, 2.7, 0.9);
		a *= 0.5;
	}
	return v;
}

void vertex() {
	v_local_pos = VERTEX;
	v_local_normal = normalize(NORMAL);

	// Organic morph-in growth ripple along weapon length when morph_progress < 1.0.
	float mp = clamp(morph_progress, 0.0, 1.0);
	if (mp < 0.999) {
		float n = noise3(VERTEX * 7.5 + vec3(0.0, TIME * 4.0, 0.0));
		float swell = sin(mp * 3.14159265) * 0.035 * (n - 0.35);
		VERTEX = VERTEX * mix(0.15, 1.0, smoothstep(0.0, 1.0, mp)) + NORMAL * swell;
	}
	v_world_pos = (MODEL_MATRIX * vec4(VERTEX, 1.0)).xyz;
}

void fragment() {
	vec2 uv_t = UV * uv_scale;
	vec3 tex_alb = texture(albedo_tex, uv_t).rgb;
	vec3 tex_nrm = texture(normal_tex, uv_t).rgb;
	float tex_rgh = texture(roughness_tex, uv_t).r;

	// Anisotropic organic muscle/chitin fiber ridges stretched along primary weapon axis.
	vec3 fiber_p = vec3(v_local_pos.x * 18.0, v_local_pos.y * 5.5, v_local_pos.z * 18.0);
	float f1 = fbm3(fiber_p);
	float f2 = noise3(fiber_p * 2.4 + vec3(3.1, -1.7, 5.4));
	float ridge_raw = 1.0 - abs(f1 * 2.0 - 1.0);
	float ridge = pow(clamp(ridge_raw, 0.0, 1.0), 3.6);

	// Recessed sinew crevices (dark dried-blood/tendon striations between chitin plates).
	float crevice_noise = 1.0 - abs(f2 * 2.0 - 1.0);
	float sinew_mask = smoothstep(0.60, 0.90, (1.0 - ridge) * 0.65 + crevice_noise * 0.40);
	// Vertex color red channel (if painted in Blender) boosts sinew recesses cleanly.
	float vcol_sinew = clamp(1.0 - COLOR.r, 0.0, 1.0) * 0.52;
	sinew_mask = clamp(max(sinew_mask * 0.64, vcol_sinew), 0.0, 1.0);

	// Blend packed texture albedo with deep ink-charcoal obsidian carapace + recessed crimson sinew.
	vec3 base_carapace = mix(carapace_color, ridge_highlight_color, ridge * 0.36);
	vec3 organic_col = mix(base_carapace, sinew_color, sinew_mask);
	vec3 final_albedo = mix(organic_col, organic_col * mix(vec3(0.68), vec3(1.18), tex_alb), use_textures * 0.45);

	// Subtle cool steel-slate grazing Fresnel sheen so dark obsidian bevels read crisply without grey washout.
	vec3 view_dir = normalize(CAMERA_POSITION_WORLD - v_world_pos);
	float ndv = clamp(dot(normalize(NORMAL), normalize(VIEW)), 0.0, 1.0);
	float fresnel = pow(1.0 - ndv, 4.2);
	final_albedo = mix(final_albedo, ridge_highlight_color, fresnel * 0.16 * wetness);

	// Wet ink-black chitin vs slightly rougher sinew crevices.
	float base_rgh = mix(carapace_roughness, sinew_roughness, sinew_mask);
	float tex_rgh_mod = mix(1.0, clamp(tex_rgh * 0.40 + 0.78, 0.76, 1.22), use_textures);
	float final_rgh = clamp(base_rgh * tex_rgh_mod * mix(1.12, 0.92, wetness), 0.12, 0.48);
	float final_met = mix(carapace_metallic, 0.04, sinew_mask);

	// Strictly ZERO emission at rest; understated dark-crimson crevice pulse ONLY on active surge.
	vec3 emission_out = vec3(0.0);
	float surge = clamp(surge_intensity, 0.0, 1.0);
	if (surge > 0.001) {
		float flow = noise3(v_local_pos * 10.0 + vec3(0.0, -TIME * pulse_speed, 0.0));
		float pulse = 0.68 + 0.32 * sin(TIME * pulse_speed * 2.2 - v_local_pos.y * 8.0);
		float vein_hot = smoothstep(0.45, 0.88, sinew_mask * (0.55 + flow * 0.65));
		emission_out = surge_vein_color * vein_hot * pulse * surge * 0.28;
	}

	// Silence unused variable warning in strict GLSL compilers while keeping world pos available.
	float _w_guard = clamp(view_dir.y * 0.0, 0.0, 0.0);

	ALBEDO = final_albedo + vec3(_w_guard);
	NORMAL_MAP = mix(vec3(0.5, 0.5, 1.0), tex_nrm, use_textures);
	NORMAL_MAP_DEPTH = normal_depth * mix(0.75, 1.20, ridge);
	ROUGHNESS = final_rgh;
	METALLIC = final_met;
	SPECULAR = mix(0.48, 0.68, wetness * (1.0 - sinew_mask * 0.4));
	CLEARCOAT = wetness * 0.28 * (1.0 - sinew_mask * 0.5);
	CLEARCOAT_ROUGHNESS = 0.22;
	EMISSION = emission_out;
}
