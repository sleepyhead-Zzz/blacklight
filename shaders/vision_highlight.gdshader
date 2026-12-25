shader_type spatial;
render_mode blend_add, depth_draw_never, cull_back, unshaded;

// Prototype 1 Viral & Thermal Vision Entity Silhouette Highlight Overlay.
// Applied via MeshInstance3D.material_overlay for crisp Fresnel rim + restrained body fill
// without blowing out into flat neon blocks.

uniform vec3 highlight_color : source_color = vec3(1.0, 0.25, 0.08);
uniform float intensity : hint_range(0.0, 2.0) = 1.0;
uniform float pulse_speed : hint_range(0.0, 8.0) = 2.5;
uniform float comfort_scale : hint_range(0.0, 1.0) = 1.0;

void fragment() {
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	float ndotv = clamp(dot(n, v), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, 2.2);

	float eff_speed = pulse_speed * mix(0.25, 1.0, comfort_scale);
	float pulse_amp = mix(0.04, 0.16, comfort_scale);
	float pulse = 1.0 + sin(TIME * eff_speed) * pulse_amp;

	float shape_weight = 0.34 + 0.66 * fresnel;
	vec3 col = highlight_color * intensity * shape_weight * pulse;

	ALBEDO = col;
	ALPHA = clamp((0.55 + 0.45 * fresnel) * min(intensity, 1.2), 0.0, 0.92);
}
