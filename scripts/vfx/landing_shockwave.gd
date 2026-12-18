class_name LandingShockwave
extends Node3D

## Pure procedural heavy-landing shockwave ring (crimson outer + white inner core).
## Expands radially over duration with alpha fade-out and frees itself automatically.

@onready var outer_ring: MeshInstance3D = $OuterRing
@onready var inner_ring: MeshInstance3D = $InnerRing

var _max_radius: float = 6.0
var _duration: float = 0.35
var _elapsed: float = 0.0
var _outer_mat: StandardMaterial3D
var _inner_mat: StandardMaterial3D
var _outer_base_alpha: float = 0.92
var _inner_base_alpha: float = 0.90


func _ready() -> void:
	_setup_unique_materials()
	_apply_progress(0.0)


func setup(max_radius: float, duration: float, impact_ratio: float) -> void:
	var scale_factor := lerpf(0.75, 1.0, clampf(impact_ratio, 0.0, 1.0))
	_max_radius = maxf(max_radius * scale_factor, 1.0)
	_duration = maxf(duration, 0.05)
	_elapsed = 0.0
	if is_node_ready():
		_apply_progress(0.0)


func _setup_unique_materials() -> void:
	_outer_mat = StandardMaterial3D.new()
	_outer_mat.albedo_color = Color(0.95, 0.12, 0.16, _outer_base_alpha)
	_outer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_outer_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_outer_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	outer_ring.material_override = _outer_mat

	_inner_mat = StandardMaterial3D.new()
	_inner_mat.albedo_color = Color(0.98, 0.98, 1.0, _inner_base_alpha)
	_inner_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_inner_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_inner_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	inner_ring.material_override = _inner_mat


func _process(delta: float) -> void:
	_elapsed += delta
	var t := clampf(_elapsed / _duration, 0.0, 1.0)
	_apply_progress(t)
	if t >= 1.0:
		queue_free()


func _apply_progress(t: float) -> void:
	var ease_out := 1.0 - pow(1.0 - t, 3.0)
	var radius := lerpf(0.45, _max_radius, ease_out)
	outer_ring.scale = Vector3(radius, 0.18, radius)
	inner_ring.scale = Vector3(radius * 0.78, 0.14, radius * 0.78)

	var alpha_factor := clampf(1.0 - t * t, 0.0, 1.0)
	if _outer_mat != null:
		var c := _outer_mat.albedo_color
		c.a = _outer_base_alpha * alpha_factor
		_outer_mat.albedo_color = c
	if _inner_mat != null:
		var c := _inner_mat.albedo_color
		c.a = _inner_base_alpha * alpha_factor
		_inner_mat.albedo_color = c
