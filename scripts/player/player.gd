class_name Player
extends CharacterBody3D

## Thin CharacterBody3D facade owning rig nodes, camera orbit, FOV smoothing, timers, wall sensors, and FSM delegation.
## All locomotion state transitions live strictly under scripts/player/states/*.gd.

@export var config: PlayerMovementConfig = preload("res://resources/default_player_movement.tres")
@export var capture_mouse_on_ready: bool = true

@onready var body_pivot: Node3D = $BodyPivot
@onready var camera_pivot: Node3D = $CameraPivot
@onready var spring_arm: SpringArm3D = $CameraPivot/SpringArm3D
@onready var camera: Camera3D = $CameraPivot/SpringArm3D/Camera3D
@onready var wall_ray_chest: RayCast3D = $BodyPivot/WallRayChest
@onready var wall_ray_foot: RayCast3D = $BodyPivot/WallRayFoot
@onready var state_machine: StateMachine = $StateMachine

var coyote_timer: float = 0.0
var jump_buffer_timer: float = 0.0
var wall_reattach_timer: float = 0.0
var jump_charge_ratio: float = 0.0
var air_horizontal_speed_cap: float = 7.5

var _camera_pitch: float = 0.0
var _target_fov: float = 75.0
var _is_automated_capture: bool = false


func _ready() -> void:
	if config == null:
		config = PlayerMovementConfig.new()
	_apply_config_to_nodes()
	_is_automated_capture = _detect_automated_capture()
	if capture_mouse_on_ready and not _is_automated_capture and DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_emit_telemetry()


func _detect_automated_capture() -> bool:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg in all_args:
		if arg == "--capture" or arg.begins_with("--capture-scenario="):
			return true
	return false


func _apply_config_to_nodes() -> void:
	camera_pivot.position.y = config.camera_pivot_height
	_camera_pitch = clampf(
		deg_to_rad(config.camera_initial_pitch_deg),
		deg_to_rad(config.camera_min_pitch_deg),
		deg_to_rad(config.camera_max_pitch_deg)
	)
	camera_pivot.rotation.x = _camera_pitch
	spring_arm.spring_length = config.camera_spring_length
	camera.fov = config.base_fov
	_target_fov = config.base_fov
	air_horizontal_speed_cap = config.move_speed

	wall_ray_chest.position.y = config.wall_ray_chest_height
	wall_ray_chest.target_position = Vector3(0.0, 0.0, -config.wall_ray_length)
	wall_ray_foot.position.y = config.wall_ray_foot_height
	wall_ray_foot.target_position = Vector3(0.0, 0.0, -config.wall_ray_length)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"toggle_mouse_capture"):
		_toggle_mouse_capture()
		return

	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		_apply_camera_look(motion.relative)

	if event.is_action_pressed(&"jump"):
		jump_buffer_timer = config.jump_buffer_time

	state_machine.handle_input(event)


func _process(delta: float) -> void:
	state_machine.update(delta)


func _physics_process(delta: float) -> void:
	if is_on_floor():
		coyote_timer = config.coyote_time
	else:
		coyote_timer = maxf(coyote_timer - delta, 0.0)

	wall_reattach_timer = maxf(wall_reattach_timer - delta, 0.0)
	if Input.is_action_just_pressed(&"jump"):
		jump_buffer_timer = config.jump_buffer_time

	state_machine.physics_update(delta)

	jump_buffer_timer = maxf(jump_buffer_timer - delta, 0.0)
	var fov_weight := 1.0 - exp(-config.fov_lerp_speed * delta)
	camera.fov = lerpf(camera.fov, _target_fov, fov_weight)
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


func set_target_fov(target_fov: float) -> void:
	_target_fov = target_fov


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


func is_jump_requested() -> bool:
	return jump_buffer_timer > 0.0 or Input.is_action_just_pressed(&"jump")


func is_jump_held() -> bool:
	return Input.is_action_pressed(&"jump")


func is_sprint_pressed() -> bool:
	return Input.is_action_pressed(&"sprint")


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
	if not Input.is_action_pressed(&"move_forward") or not is_sprint_pressed():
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
	return get_body_forward().dot(normal) < config.wall_entry_dot_threshold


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
	}


func _emit_telemetry() -> void:
	if GameEventBus.instance != null:
		GameEventBus.instance.player_telemetry_updated.emit(get_telemetry())
