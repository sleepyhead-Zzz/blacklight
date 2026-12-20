class_name Player
extends CharacterBody3D

## Thin CharacterBody3D facade owning rig nodes, camera orbit, FOV smoothing, timers, wall sensors, and FSM delegation.
## All locomotion state transitions live strictly under scripts/player/states/*.gd.

@export var config: PlayerMovementConfig = preload("res://resources/default_player_movement.tres")
@export var capture_mouse_on_ready: bool = true

@onready var body_pivot: Node3D = $BodyPivot
@onready var visual_root: Node3D = $BodyPivot/VisualRoot
@onready var visual_rig: Node3D = $BodyPivot/VisualRoot
@onready var camera_pivot: Node3D = $CameraPivot
@onready var spring_arm: SpringArm3D = $CameraPivot/SpringArm3D
@onready var camera: Camera3D = $CameraPivot/Camera3D
@onready var wall_ray_chest: RayCast3D = $BodyPivot/WallRayChest
@onready var wall_ray_foot: RayCast3D = $BodyPivot/WallRayFoot
@onready var state_machine: StateMachine = $StateMachine

var coyote_timer: float = 0.0
var jump_buffer_timer: float = 0.0
var wall_reattach_timer: float = 0.0
var jump_charge_ratio: float = 0.0
var air_horizontal_speed_cap: float = 7.5
var air_dashes_remaining: int = 1
var air_dash_cooldown_timer: float = 0.0
var last_impact_speed: float = 0.0
var comfort_mode_enabled: bool = false

var _camera_pitch: float = 0.0
var _target_fov: float = 78.0
var _target_fov_lerp_speed: float = 4.0
var _target_camera_offset: Vector3 = Vector3.ZERO
var _current_camera_offset: Vector3 = Vector3.ZERO
var _camera_follow_lag: Vector3 = Vector3.ZERO
var _prev_player_pos: Vector3 = Vector3.ZERO
var _current_spring_length: float = 5.0
var _physics_ticks: int = 0
var _camera_trauma: float = 0.0
var _shake_time: float = 0.0
var _is_automated_capture: bool = false
var _glide_toggle_queued: bool = false


func _ready() -> void:
	if config == null:
		config = PlayerMovementConfig.new()
	_apply_config_to_nodes()
	_is_automated_capture = _detect_automated_capture()
	if capture_mouse_on_ready and not _is_automated_capture and DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if GameEventBus.instance != null and not GameEventBus.instance.camera_shake_requested.is_connected(_on_camera_shake_requested):
		GameEventBus.instance.camera_shake_requested.connect(_on_camera_shake_requested)
	_emit_telemetry()


func _exit_tree() -> void:
	if GameEventBus.instance != null and GameEventBus.instance.camera_shake_requested.is_connected(_on_camera_shake_requested):
		GameEventBus.instance.camera_shake_requested.disconnect(_on_camera_shake_requested)


func _detect_automated_capture() -> bool:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg in all_args:
		if arg == "--capture" or arg.begins_with("--capture-scenario="):
			return true
	return false


func _apply_config_to_nodes() -> void:
	camera_pivot.position = Vector3(0.0, config.camera_pivot_height, 0.0)
	_camera_pitch = clampf(
		deg_to_rad(config.camera_initial_pitch_deg),
		deg_to_rad(config.camera_min_pitch_deg),
		deg_to_rad(config.camera_max_pitch_deg)
	)
	camera_pivot.rotation.x = _camera_pitch
	camera_pivot.rotation.z = 0.0
	spring_arm.spring_length = config.camera_spring_length
	_current_spring_length = config.camera_spring_length
	camera.position = Vector3(0.0, 0.0, _current_spring_length)
	camera.rotation = Vector3.ZERO
	camera.fov = config.base_fov
	_target_fov = config.base_fov
	_target_fov_lerp_speed = config.fov_lerp_speed
	_prev_player_pos = global_position
	_camera_follow_lag = Vector3.ZERO
	comfort_mode_enabled = config.comfort_mode_default
	air_horizontal_speed_cap = config.move_speed
	air_dashes_remaining = config.air_dash_max_charges

	wall_ray_chest.position.y = config.wall_ray_chest_height
	wall_ray_chest.target_position = Vector3(0.0, 0.0, -config.wall_ray_length)
	wall_ray_foot.position.y = config.wall_ray_foot_height
	wall_ray_foot.target_position = Vector3(0.0, 0.0, -config.wall_ray_length)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"toggle_mouse_capture"):
		_toggle_mouse_capture()
		return

	if event.is_action_pressed(&"toggle_comfort_mode"):
		toggle_comfort_mode()
		return

	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		_apply_camera_look(motion.relative)

	if event.is_action_pressed(&"jump") and not event.is_echo():
		jump_buffer_timer = config.jump_buffer_time
		_glide_toggle_queued = not _glide_toggle_queued

	state_machine.handle_input(event)


func _process(delta: float) -> void:
	state_machine.update(delta)


func _physics_process(delta: float) -> void:
	if is_on_floor():
		coyote_timer = config.coyote_time
	else:
		coyote_timer = maxf(coyote_timer - delta, 0.0)

	wall_reattach_timer = maxf(wall_reattach_timer - delta, 0.0)
	air_dash_cooldown_timer = maxf(air_dash_cooldown_timer - delta, 0.0)
	if Input.is_action_just_pressed(&"jump"):
		jump_buffer_timer = config.jump_buffer_time

	state_machine.physics_update(delta)

	_glide_toggle_queued = false
	jump_buffer_timer = maxf(jump_buffer_timer - delta, 0.0)
	_physics_ticks += 1

	var effective_target_fov := config.base_fov if comfort_mode_enabled else _target_fov
	var fov_weight := 1.0 - exp(-_target_fov_lerp_speed * delta)
	camera.fov = lerpf(camera.fov, effective_target_fov, fov_weight)

	var frame_disp := global_position - _prev_player_pos
	_prev_player_pos = global_position
	if frame_disp.length_squared() <= 16.0:
		_camera_follow_lag -= frame_disp
		var max_lag := maxf(config.camera_follow_max_lag, 0.0)
		if max_lag <= 0.0001:
			_camera_follow_lag = Vector3.ZERO
		elif _camera_follow_lag.length() > max_lag:
			_camera_follow_lag = _camera_follow_lag.normalized() * max_lag
	else:
		_camera_follow_lag = Vector3.ZERO
	var follow_weight := 1.0 - exp(-config.camera_follow_damping * delta)
	_camera_follow_lag = _camera_follow_lag.lerp(Vector3.ZERO, follow_weight)

	var cam_offset_weight := 1.0 - exp(-config.wall_camera_offset_lerp_speed * delta)
	_current_camera_offset = _current_camera_offset.lerp(_target_camera_offset, cam_offset_weight)
	camera_pivot.position = Vector3(0.0, config.camera_pivot_height, 0.0) + _current_camera_offset + _camera_follow_lag

	_update_spring_arm_damping(delta)
	_update_camera_shake(delta)
	# Strictly lock camera roll to zero in all states (banking/tilt lives exclusively on VisualRoot).
	camera_pivot.rotation.z = 0.0
	camera.rotation.z = 0.0
	_emit_telemetry()


func _toggle_mouse_capture() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	else:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _apply_camera_look(relative: Vector2) -> void:
	camera_pivot.rotation.y -= relative.x * config.mouse_sensitivity
	_camera_pitch = clampf(
		_camera_pitch - relative.y * config.mouse_sensitivity,
		deg_to_rad(config.camera_min_pitch_deg),
		deg_to_rad(config.camera_max_pitch_deg)
	)
	camera_pivot.rotation.x = _camera_pitch
	camera_pivot.rotation.z = 0.0


func toggle_comfort_mode() -> void:
	set_comfort_mode(not comfort_mode_enabled)


func set_comfort_mode(enabled: bool) -> void:
	if comfort_mode_enabled == enabled:
		return
	comfort_mode_enabled = enabled
	if comfort_mode_enabled:
		if camera != null:
			camera.fov = config.base_fov
		_camera_trauma *= clampf(config.comfort_mode_shake_multiplier, 0.0, 1.0)
	if GameEventBus.instance != null:
		GameEventBus.instance.comfort_mode_toggled.emit(comfort_mode_enabled)
	_emit_telemetry()


func _update_spring_arm_damping(delta: float) -> void:
	if spring_arm == null or camera == null:
		return
	var desired_length := config.camera_spring_length
	if _physics_ticks > 1:
		var hit_len := spring_arm.get_hit_length()
		desired_length = clampf(hit_len, 0.35, config.camera_spring_length)
	var rate := config.camera_spring_in_damping if desired_length < _current_spring_length else config.camera_spring_out_damping
	var weight := 1.0 - exp(-rate * delta)
	_current_spring_length = lerpf(_current_spring_length, desired_length, weight)
	camera.position = Vector3(0.0, 0.0, _current_spring_length)


func set_target_fov(target_fov: float, lerp_speed: float = -1.0) -> void:
	_target_fov = target_fov
	_target_fov_lerp_speed = config.fov_lerp_speed if lerp_speed <= 0.0 else lerp_speed


func set_camera_offset(world_offset: Vector3) -> void:
	_target_camera_offset = world_offset


func reset_camera_offset() -> void:
	_target_camera_offset = Vector3.ZERO
	_current_camera_offset = Vector3.ZERO
	_camera_follow_lag = Vector3.ZERO
	_prev_player_pos = global_position
	_current_spring_length = config.camera_spring_length
	if camera_pivot != null:
		camera_pivot.position = Vector3(0.0, config.camera_pivot_height, 0.0)
		camera_pivot.rotation.z = 0.0
	if camera != null:
		camera.position = Vector3(0.0, 0.0, _current_spring_length)
		camera.rotation.z = 0.0


func reset_visual_pose() -> void:
	if visual_root != null:
		visual_root.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 0.9, 0.0))


func _on_camera_shake_requested(trauma: float) -> void:
	var scaled_trauma := maxf(trauma, 0.0)
	if comfort_mode_enabled:
		scaled_trauma *= clampf(config.comfort_mode_shake_multiplier, 0.0, 1.0)
	_camera_trauma = clampf(_camera_trauma + scaled_trauma, 0.0, 1.0)


func reset_camera_shake() -> void:
	_camera_trauma = 0.0
	_shake_time = 0.0
	if camera != null:
		camera.h_offset = 0.0
		camera.v_offset = 0.0
		camera.rotation.z = 0.0


func _update_camera_shake(delta: float) -> void:
	if camera == null:
		return
	if _camera_trauma <= 0.001:
		if _camera_trauma > 0.0:
			reset_camera_shake()
		camera.rotation.z = 0.0
		return
	_shake_time += delta * config.camera_shake_frequency
	var shake := _camera_trauma * _camera_trauma
	camera.h_offset = sin(_shake_time * 1.0) * config.camera_shake_max_offset * shake
	camera.v_offset = cos(_shake_time * 1.37) * config.camera_shake_max_offset * shake
	# Strictly zero horizontal roll even during heavy impacts.
	camera.rotation.z = 0.0
	_camera_trauma *= exp(-config.camera_shake_decay_rate * delta)
	if _camera_trauma <= 0.001:
		reset_camera_shake()


func get_camera_relative_direction() -> Vector3:
	var input_vec := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_backward")
	if input_vec.is_zero_approx():
		return Vector3.ZERO
	var yaw_basis := Basis(Vector3.UP, camera_pivot.global_rotation.y)
	var world_dir := yaw_basis * Vector3(input_vec.x, 0.0, input_vec.y)
	world_dir.y = 0.0
	return world_dir.normalized()


func get_body_forward() -> Vector3:
	var fwd := -body_pivot.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return Vector3.FORWARD
	return fwd.normalized()


func get_camera_forward() -> Vector3:
	var fwd := -camera_pivot.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return get_body_forward()
	return fwd.normalized()


func is_jump_requested() -> bool:
	return jump_buffer_timer > 0.0 or Input.is_action_just_pressed(&"jump")


func is_jump_held() -> bool:
	return Input.is_action_pressed(&"jump")


func is_glide_toggle_requested() -> bool:
	return _glide_toggle_queued


func consume_glide_toggle() -> void:
	_glide_toggle_queued = false
	jump_buffer_timer = 0.0


func is_sprint_pressed() -> bool:
	return Input.is_action_pressed(&"sprint")


func is_air_dash_requested() -> bool:
	return Input.is_action_just_pressed(&"sprint")


func can_air_dash() -> bool:
	return air_dashes_remaining > 0 and air_dash_cooldown_timer <= 0.0


func consume_air_dash() -> void:
	air_dashes_remaining = maxi(air_dashes_remaining - 1, 0)
	air_dash_cooldown_timer = config.air_dash_cooldown


func refresh_air_dashes() -> void:
	air_dashes_remaining = config.air_dash_max_charges


func has_glide_clearance() -> bool:
	var world := get_world_3d()
	if world == null or world.direct_space_state == null:
		return not is_on_floor()
	var origin := global_position + Vector3(0.0, 0.1, 0.0)
	var target := origin + Vector3.DOWN * (config.glide_min_height + 0.1)
	var query := PhysicsRayQueryParameters3D.create(origin, target, 1, [get_rid()])
	var hit := world.direct_space_state.intersect_ray(query)
	return hit.is_empty()


func notify_landing(impact_vy: float) -> void:
	refresh_air_dashes()
	var impact_speed := absf(minf(impact_vy, 0.0))
	last_impact_speed = impact_speed
	if impact_speed >= config.heavy_land_speed_threshold:
		var denom := maxf(config.heavy_land_max_speed - config.heavy_land_speed_threshold, 0.001)
		var impact_ratio := clampf((impact_speed - config.heavy_land_speed_threshold) / denom, 0.05, 1.0)
		var trauma := lerpf(config.heavy_land_min_trauma, config.heavy_land_max_trauma, impact_ratio)
		if GameEventBus.instance != null:
			GameEventBus.instance.player_heavy_landed.emit(global_position, impact_ratio)
			GameEventBus.instance.camera_shake_requested.emit(trauma)


func consume_jump_buffer() -> void:
	jump_buffer_timer = 0.0


func has_coyote_time() -> bool:
	return coyote_timer > 0.0


func consume_coyote_time() -> void:
	coyote_timer = 0.0


func start_wall_reattach_cooldown() -> void:
	wall_reattach_timer = config.wall_reattach_cooldown


func compute_jump_velocity_for_height(height: float) -> float:
	return sqrt(maxf(2.0 * config.gravity * height, 0.0))


func apply_horizontal_velocity(target_horizontal: Vector3, accel: float, delta: float) -> void:
	var current := Vector3(velocity.x, 0.0, velocity.z)
	var next := current.move_toward(target_horizontal, accel * delta)
	velocity.x = next.x
	velocity.z = next.z


func apply_sprint_horizontal_velocity(target_horizontal: Vector3, delta: float) -> void:
	var current := Vector3(velocity.x, 0.0, velocity.z)
	var blend := 1.0 - exp(-config.sprint_accel_rate * delta)
	var next := current.lerp(target_horizontal, blend)
	velocity.x = next.x
	velocity.z = next.z


func apply_gravity(delta: float, multiplier: float = 1.0) -> void:
	if not is_on_floor():
		velocity.y = maxf(velocity.y - config.gravity * multiplier * delta, -config.max_fall_speed)
	elif velocity.y < 0.0:
		velocity.y = 0.0


func rotate_body_toward(direction: Vector3, delta: float, turn_rate: float = -1.0) -> void:
	if direction.length_squared() < 0.0001:
		return
	var rate := config.turn_speed if turn_rate < 0.0 else turn_rate
	var target_yaw := atan2(-direction.x, -direction.z)
	body_pivot.rotation.y = lerp_angle(
		body_pivot.rotation.y,
		target_yaw,
		clampf(rate * delta, 0.0, 1.0)
	)


func get_horizontal_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()


func get_wall_sensor_state() -> Dictionary:
	var chest_hit := wall_ray_chest.is_colliding()
	var foot_hit := wall_ray_foot.is_colliding()
	var normal := Vector3.ZERO
	if chest_hit:
		normal = wall_ray_chest.get_collision_normal()
	elif foot_hit:
		normal = wall_ray_foot.get_collision_normal()
	return {
		"chest_hit": chest_hit,
		"foot_hit": foot_hit,
		"any_hit": chest_hit or foot_hit,
		"normal": normal,
	}


func can_start_wall_sprint(approach_speed: float = -1.0) -> bool:
	if wall_reattach_timer > 0.0:
		return false
	if not is_sprint_pressed():
		return false
	var input_dir := get_camera_relative_direction()
	if input_dir.is_zero_approx():
		return false
	var speed := approach_speed if approach_speed >= 0.0 else get_horizontal_speed()
	if speed < config.wall_sprint_min_speed:
		return false
	var wall := get_wall_sensor_state()
	if not (bool(wall["chest_hit"]) and bool(wall["foot_hit"])):
		return false
	var normal: Vector3 = wall["normal"]
	normal.y = 0.0
	if normal.length_squared() < 0.0001:
		return false
	normal = normal.normalized()
	var pushing_wall := input_dir.dot(normal) < config.wall_entry_dot_threshold
	var facing_wall := get_body_forward().dot(normal) < config.wall_entry_dot_threshold
	return pushing_wall or facing_wall


func get_telemetry() -> Dictionary:
	var wall := get_wall_sensor_state()
	var state_name := String(state_machine.get_current_state_name())
	return {
		"state": state_name,
		"horizontal_speed": get_horizontal_speed(),
		"vertical_speed": velocity.y,
		"is_on_floor": is_on_floor(),
		"wall_chest_hit": wall["chest_hit"],
		"wall_foot_hit": wall["foot_hit"],
		"wall_any_hit": wall["any_hit"],
		"wall_normal": wall["normal"],
		"position": global_position,
		"jump_charge_ratio": jump_charge_ratio,
		"fov": camera.fov if camera != null else config.base_fov,
		"wall_reattach_cooldown": wall_reattach_timer,
		"is_sprinting": state_name == "SprintState" or state_name == "WallSprintState",
		"air_dashes_remaining": air_dashes_remaining,
		"last_impact_speed": last_impact_speed,
		"comfort_mode": comfort_mode_enabled,
		"total_speed": velocity.length(),
		"camera_roll": camera.rotation.z if camera != null else 0.0,
	}


func _emit_telemetry() -> void:
	if GameEventBus.instance != null:
		GameEventBus.instance.player_telemetry_updated.emit(get_telemetry())
