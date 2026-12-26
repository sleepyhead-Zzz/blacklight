shader_type spatial;
render_mode blend_add, depth_draw_never, cull_back, unshaded;

// Prototype 1 Viral & Thermal Vision Entity Silhouette Highlight Overlay.
// Applied via MeshInstance3D.material_overlay (with elevated render_priority on ShaderMaterial)
// so living heat signatures & infected targets remain crisply readable through smoke plumes and
// thin atmospheric haze while solid opaque buildings still occlude properly via depth testing.

uniform vec3 highlight_color : source_color = vec3(1.0, 0.25, 0.08);
uniform float intensity : hint_range(0.0, 2.0) = 1.0;
uniform float pulse_speed : hint_range(0.0, 8.0) = 2.5;
uniform float comfort_scale : hint_range(0.0, 1.0) = 1.0;
uniform float smoke_pierce_rim : hint_range(0.0, 2.0) = 0.72;
uniform float silhouette_clarity : hint_range(0.0, 1.5) = 0.42;

void fragment() {
	vec3 n = normalize(NORMAL);
	vec3 v = normalize(VIEW);
	float ndotv = clamp(dot(n, v), 0.0, 1.0);
	float fresnel = pow(1.0 - ndotv, 2.0);
	// Crisp contour rim improves target silhouette readability through smoke/dust without flat neon washout.
	float rim_contour = smoothstep(0.28, 0.84, fresnel);
	float view_dist = length(VERTEX);
	float dist_boost = 1.0 + clamp((view_dist - 12.0) * 0.012, 0.0, 0.34);

	float eff_speed = pulse_speed * mix(0.25, 1.0, comfort_scale);
	float pulse_amp = mix(0.04, 0.14, comfort_scale);
	float pulse = 1.0 + sin(TIME * eff_speed) * pulse_amp;

	float core_fill = 0.30 + 0.16 * ndotv * silhouette_clarity;
	float rim_gain = (0.58 * fresnel + 0.36 * rim_contour * smoke_pierce_rim) * dist_boost;
	float shape_weight = clamp(core_fill + rim_gain, 0.0, 1.65);

	// Slightly warmer/brighter thermal core along outer contour for clean smoke separation
	vec3 contour_tint = mix(highlight_color, highlight_color * vec3(1.12, 1.08, 0.96) + vec3(0.06, 0.03, 0.0), rim_contour * 0.35);
	vec3 col = contour_tint * intensity * shape_weight * pulse;

	ALBEDO = col;
	ALPHA = clamp((0.52 + 0.44 * max(fresnel, rim_contour * 0.85)) * min(intensity, 1.2), 0.0, 0.92);
}
