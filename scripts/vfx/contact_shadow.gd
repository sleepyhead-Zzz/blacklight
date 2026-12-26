class_name ContactShadow3D
extends Node3D

## Reusable raycast-projected soft contact/grounding shadow for Player, AI Actors, and ground vehicles.
## - Casts a Layer 1 (World) ray downward from its host entity onto streets, sidewalks, or rooftops.
## - Scales up and fades smoothly across airborne height (0..max_ray_distance) as an action-game landing cue.
## - Performance-optimized per GODOT_PITFALLS.md:
##     * Sleeps raycasts completely when host is stationary (delta_pos < 0.01m) and grounded.
##     * Throttles active moving/airborne raycasts to ~20Hz (staggered) instead of 60Hz for every entity.
## - Automatically hides during WallSprintState / VehicleHijackState (via EventBus) or when suppressed/dead.
## - Zero CollisionShape3D, cast_shadow = OFF, and clean shader teardown in _exit_tree() (zero RID leaks).

const CONTACT_SHADOW_SHADER_PATH: String = "res://shaders/contact_shadow.gdshader"

@export_group("Appearance")
@export var shadow_size: Vector2 = Vector2(1.08, 1.08)
@export var shadow_color: Color = Color(0.012, 0.014, 0.018, 1.0)
@export_range(0.0, 0.95, 0.01) var base_opacity: float = 0.54
@export_range(0.08, 1.0, 0.01) var corner_roundness: float = 1.0
@export_range(0.15, 1.0, 0.01) var edge_softness: float = 0.88
@export_range(0.25, 4.0, 0.05) var falloff_power: float = 1.75

@export_group("Projection & Airborne Fade")
@export var max_ray_distance: float = 14.0
@export var ray_origin_offset_y: float = 0.65
@export var ground_offset_y: float = 0.018
@export var airborne_scale_max: float = 1.65
@export var fade_curve_power: float = 1.55
@export var min_surface_normal_y: float = 0.45
@export var align_to_surface_normal: bool = true
@export var follow_parent_yaw: bool = false
@export var world_collision_mask: int = 1
@export var max_active_distance: float = 78.0

@export_group("Raycast Throttling & Sleep")
@export var active_raycast_hz: float = 20.0
@export var stationary_pos_epsilon: float = 0.01
@export var stationary_yaw_epsilon: float = 0.02
@export var grounded_height_threshold: float = 0.35

@export_group("State Rules")
@export var listen_player_state_bus: bool = false
@export var hide_on_player_states: PackedStringArray = PackedStringArray([
	"WallSprintState",
	"VehicleHijackState",
])

var _mesh_inst: MeshInstance3D = null
var _mat: ShaderMaterial = null
var _suppressed: bool = false
var _state_hidden: bool = false
var _shadow_active: bool = false
var _current_opacity: float = 0.0
var _projected_height: float = 0.0

var _has_raycast_sample: bool = false
var _last_raycast_pos: Vector3 = Vector3.ZERO
var _last_raycast_yaw: float = 0.0
var _raycast_accum: float = 0.0
var _is_sleeping: bool = false
var _raycast_count: int = 0


func _ready() -> void:
	_build_shadow_mesh()
	# Stagger initial accumulator across instances so moving NPCs don't spike raycasts on the same tick.
	var interval: float = 1.0 / maxf(active_raycast_hz, 1.0)
	_raycast_accum = float(abs(get_instance_id()) % 4) * (interval * 0.25)
	if listen_player_state_bus and GameEventBus.instance != null:
		if not GameEventBus.instance.player_state_changed.is_connected(_on_player_state_changed):
			GameEventBus.instance.player_state_changed.connect(_on_player_state_changed)
	refresh_now()


func _exit_tree() -> void:
	if listen_player_state_bus and GameEventBus.instance != null:
		if GameEventBus.instance.player_state_changed.is_connected(_on_player_state_changed):
			GameEventBus.instance.player_state_changed.disconnect(_on_player_state_changed)
	if _mesh_inst != null and is_instance_valid(_mesh_inst):
		_mesh_inst.material_override = null
	if _mat != null:
		_mat.shader = null
		_mat = null
	_mesh_inst = null


func _physics_process(delta: float) -> void:
	if _suppressed or _state_hidden or not visible:
		if _shadow_active:
			_hide_shadow()
		_is_sleeping = true
		return

	var host: Node3D = get_parent() as Node3D
	if host == null or not is_instance_valid(host) or not host.is_visible_in_tree():
		if _shadow_active:
			_hide_shadow()
		_is_sleeping = true
		return

	var host_pos: Vector3 = host.global_position
	var host_yaw: float = host.global_rotation.y

	var moved: bool = (not _has_raycast_sample) or (_last_raycast_pos.distance_to(host_pos) >= stationary_pos_epsilon)
	var rotated: bool = follow_parent_yaw and _has_raycast_sample and absf(angle_difference(_last_raycast_yaw, host_yaw)) >= stationary_yaw_epsilon
	var grounded: bool = _has_raycast_sample and _shadow_active and _projected_height <= grounded_height_threshold
	if grounded and host is CharacterBody3D:
		var body: CharacterBody3D = host as CharacterBody3D
		if not body.is_on_floor() and absf(body.velocity.y) > 0.05:
			grounded = false

	# Stationary & grounded host: sleep raycasts completely (zero physics queries)!
	if not moved and not rotated and grounded:
		_is_sleeping = true
		return

	# Active moving / airborne host: throttle raycasts to ~active_raycast_hz (default 20Hz).
	_is_sleeping = false
	var interval: float = 1.0 / maxf(active_raycast_hz, 1.0)
	_raycast_accum += delta
	if not _has_raycast_sample or _raycast_accum >= interval:
		_raycast_accum = fmod(_raycast_accum, interval) if _raycast_accum >= interval else 0.0
		refresh_now()


func set_shadow_suppressed(suppressed: bool) -> void:
	_suppressed = suppressed
	if _suppressed:
		_hide_shadow()
		_is_sleeping = true
	else:
		_is_sleeping = false
		refresh_now()


func is_shadow_active() -> bool:
	return _shadow_active


func is_raycast_sleeping() -> bool:
	return _is_sleeping


func get_raycast_count() -> int:
	return _raycast_count


func reset_raycast_count() -> void:
	_raycast_count = 0


func get_current_opacity() -> float:
	return _current_opacity


func get_projected_height() -> float:
	return _projected_height


func get_shadow_mesh() -> MeshInstance3D:
	return _mesh_inst


func _on_player_state_changed(_previous_state: StringName, current_state: StringName) -> void:
	_state_hidden = String(current_state) in hide_on_player_states
	if _state_hidden:
		_hide_shadow()
		_is_sleeping = true
	else:
		_is_sleeping = false
		refresh_now()


func _build_shadow_mesh() -> void:
	if _mesh_inst != null and is_instance_valid(_mesh_inst):
		return
	var quad := PlaneMesh.new()
	quad.size = Vector2.ONE

	_mesh_inst = MeshInstance3D.new()
	_mesh_inst.name = "ContactShadowMesh"
	_mesh_inst.mesh = quad
	_mesh_inst.top_level = true
	_mesh_inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_mesh_inst.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	_mesh_inst.visible = false

	if ResourceLoader.exists(CONTACT_SHADOW_SHADER_PATH):
		var sh: Shader = ResourceLoader.load(CONTACT_SHADOW_SHADER_PATH) as Shader
		if sh != null:
			_mat = ShaderMaterial.new()
			_mat.shader = sh
			_mat.set_shader_parameter("shadow_color", shadow_color)
			_mat.set_shader_parameter("opacity", base_opacity)
			_mat.set_shader_parameter("corner_roundness", corner_roundness)
			_mat.set_shader_parameter("edge_softness", edge_softness)
			_mat.set_shader_parameter("falloff_power", falloff_power)
			_mesh_inst.material_override = _mat

	add_child(_mesh_inst)


func _hide_shadow() -> void:
	_shadow_active = false
	_current_opacity = 0.0
	if _mesh_inst != null and is_instance_valid(_mesh_inst):
		_mesh_inst.visible = false


func refresh_now() -> void:
	if _mesh_inst == null or not is_instance_valid(_mesh_inst) or not is_inside_tree():
		return
	if _suppressed or _state_hidden or not visible:
		_hide_shadow()
		return

	var host: Node3D = get_parent() as Node3D
	if host == null or not is_instance_valid(host) or not host.is_visible_in_tree():
		_hide_shadow()
		return

	var host_pos: Vector3 = host.global_position
	var dist_fade: float = 1.0
	if max_active_distance > 0.0:
		var vp: Viewport = get_viewport()
		var cam: Camera3D = vp.get_camera_3d() if vp != null else null
		if cam != null and is_instance_valid(cam):
			var cam_dist: float = cam.global_position.distance_to(host_pos)
			if cam_dist > max_active_distance:
				_hide_shadow()
				return
			var fade_start: float = max_active_distance * 0.80
			if cam_dist > fade_start:
				dist_fade = clampf(1.0 - (cam_dist - fade_start) / maxf(max_active_distance - fade_start, 0.1), 0.0, 1.0)

	var world: World3D = get_world_3d()
	if world == null or world.direct_space_state == null:
		_hide_shadow()
		return

	_has_raycast_sample = true
	_last_raycast_pos = host_pos
	_last_raycast_yaw = host.global_rotation.y
	_raycast_count += 1

	var ray_start: Vector3 = host_pos + Vector3(0.0, ray_origin_offset_y, 0.0)
	var ray_end: Vector3 = host_pos - Vector3(0.0, max_ray_distance + 0.25, 0.0)
	var exclude: Array[RID] = []
	if host is CollisionObject3D:
		exclude.append((host as CollisionObject3D).get_rid())

	var query := PhysicsRayQueryParameters3D.create(ray_start, ray_end, world_collision_mask, exclude)
	query.collide_with_areas = false
	query.collide_with_bodies = true
	var hit: Dictionary = world.direct_space_state.intersect_ray(query)
	if hit.is_empty():
		_hide_shadow()
		return

	var hit_pos: Vector3 = hit["position"] as Vector3
	var hit_normal: Vector3 = (hit["normal"] as Vector3).normalized()
	if hit_normal.y < min_surface_normal_y:
		_hide_shadow()
		return

	var height_above: float = maxf(host_pos.y - hit_pos.y, 0.0)
	if height_above > max_ray_distance:
		_hide_shadow()
		return

	var height_t: float = clampf(height_above / maxf(max_ray_distance, 0.05), 0.0, 1.0)
	var eff_opacity: float = base_opacity * pow(1.0 - height_t, fade_curve_power) * dist_fade
	if eff_opacity <= 0.005:
		_hide_shadow()
		return

	var scale_mult: float = lerpf(1.0, airborne_scale_max, height_t)
	var up_axis: Vector3 = hit_normal if align_to_surface_normal else Vector3.UP
	var ref_fwd: Vector3 = Vector3.FORWARD
	if follow_parent_yaw:
		var host_fwd: Vector3 = -host.global_transform.basis.z
		host_fwd.y = 0.0
		if host_fwd.length_squared() > 0.0001:
			ref_fwd = host_fwd.normalized()

	var right_axis: Vector3 = up_axis.cross(-ref_fwd)
	if right_axis.length_squared() < 0.0001:
		right_axis = up_axis.cross(Vector3.RIGHT)
	right_axis = right_axis.normalized()
	var back_axis: Vector3 = right_axis.cross(up_axis).normalized()
	var aligned_basis: Basis = Basis(right_axis, up_axis, back_axis)

	var sx: float = maxf(shadow_size.x * scale_mult, 0.1)
	var sz: float = maxf(shadow_size.y * scale_mult, 0.1)
	_mesh_inst.global_position = hit_pos + up_axis * ground_offset_y
	_mesh_inst.global_basis = aligned_basis.scaled_local(Vector3(sx, 1.0, sz))
	_mesh_inst.visible = true

	if _mat != null:
		_mat.set_shader_parameter("shadow_color", shadow_color)
		_mat.set_shader_parameter("opacity", eff_opacity)
		_mat.set_shader_parameter("corner_roundness", corner_roundness)
		_mat.set_shader_parameter("edge_softness", edge_softness)
		_mat.set_shader_parameter("falloff_power", falloff_power)

	_projected_height = height_above
	_current_opacity = eff_opacity
	_shadow_active = true
