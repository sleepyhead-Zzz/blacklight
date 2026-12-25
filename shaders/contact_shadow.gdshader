shader_type spatial;
render_mode blend_mix, depth_draw_never, cull_back, unshaded;

// Analytic soft-edged contact/grounding shadow for characters (circular) & ground vehicles (rounded box).
// Strictly zero hard rectangular edges (alpha reaches 0.0 before quad perimeter).

uniform vec3 shadow_color : source_color = vec3(0.012, 0.014, 0.018);
uniform float opacity : hint_range(0.0, 1.0) = 0.54;
uniform float corner_roundness : hint_range(0.08, 1.0) = 1.0;
uniform float edge_softness : hint_range(0.15, 1.0) = 0.88;
uniform float falloff_power : hint_range(0.25, 4.0) = 1.75;

void fragment() {
	vec2 p = UV * 2.0 - vec2(1.0);
	float r_corner = clamp(corner_roundness, 0.08, 1.0);
	vec2 half_box = vec2(1.0 - r_corner);
	vec2 q = abs(p) - half_box;
	float sdf = length(max(q, vec2(0.0))) + min(max(q.x, q.y), 0.0) - r_corner;
	float inset = clamp(-sdf, 0.0, 1.0);
	float radial = smoothstep(0.0, clamp(edge_softness, 0.15, 1.0), inset);
	float falloff = pow(radial, max(falloff_power, 0.25));

	ALBEDO = shadow_color;
	ALPHA = clamp(falloff * opacity, 0.0, 0.92);
}
