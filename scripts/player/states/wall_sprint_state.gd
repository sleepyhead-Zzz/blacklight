class_name WallSprintState
extends PlayerState

## Vertical wall-running state using dual forward RayCast3Ds, supporting tangent strafing, wall jump, and ledge top-out.

var _wall_normal: Vector3 = Vector3.BACK


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	var cfg := get_config()
	player.set_target_fov(cfg.sprint_fov)
	player.consume_coyote_time()

	var wall := player.get_wall_sensor_state()
	var normal: Vector3 = wall["normal"]
	normal.y = 0.0
	if normal.length_squared() > 0.0001:
		_wall_normal = normal.normalized()
	else:
		_wall_normal = -player.get_body_forward()


func exit() -> void:
	player.set_target_fov(get_config().base_fov)


func physics_update(delta: float) -> void:
	var cfg := get_config()

	if player.is_jump_requested():
		player.consume_jump_buffer()
		player.start_wall_reattach_cooldown()
		var launch_vel := _wall_normal * cfg.wall_jump_horizontal_speed + Vector3.UP * cfg.wall_jump_vertical_speed
		player.rotate_body_toward(_wall_normal, 1.0, cfg.wall_turn_speed)
		state_machine.transition_to(&"JumpState", {"override_velocity": launch_vel})
		return

	if not Input.is_action_pressed(&"move_forward") or not player.is_sprint_pressed():
		state_machine.transition_to(&"FallState")
		return

	var pre_wall := player.get_wall_sensor_state()
	if bool(pre_wall["any_hit"]):
		var sampled_normal: Vector3 = pre_wall["normal"]
		sampled_normal.y = 0.0
		if sampled_normal.length_squared() > 0.0001:
			_wall_normal = _wall_normal.lerp(sampled_normal.normalized(), clampf(cfg.wall_turn_speed * delta, 0.0, 1.0)).normalized()

	player.rotate_body_toward(-_wall_normal, delta, cfg.wall_turn_speed)

	var wall_right := Vector3.UP.cross(_wall_normal)
	if wall_right.length_squared() > 0.0001:
		wall_right = wall_right.normalized()
	else:
		wall_right = Vector3.RIGHT

	var strafe_input := Input.get_axis(&"move_left", &"move_right")
	var climb_vel := Vector3.UP * cfg.wall_climb_speed
	var strafe_vel := wall_right * (strafe_input * cfg.wall_climb_speed * cfg.wall_strafe_speed_ratio)
	var stick_vel := -_wall_normal * cfg.wall_stick_speed

	player.velocity = climb_vel + strafe_vel + stick_vel
	player.move_and_slide()

	player.wall_ray_chest.force_raycast_update()
	player.wall_ray_foot.force_raycast_update()
	var post_wall := player.get_wall_sensor_state()
	var chest_hit := bool(post_wall["chest_hit"])
	var foot_hit := bool(post_wall["foot_hit"])

	if not chest_hit and foot_hit:
		player.start_wall_reattach_cooldown()
		var topout_dir := -_wall_normal
		player.velocity = (topout_dir * cfg.ledge_topout_forward_speed) + (Vector3.UP * cfg.ledge_topout_up_speed)
		state_machine.transition_to(&"FallState", {"topout_dir": topout_dir})
		return

	if not chest_hit and not foot_hit:
		state_machine.transition_to(&"FallState")
