class_name SprintState
extends PlayerState

## High-speed grounded sprint state with ease-out acceleration and FOV expansion.


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	player.set_target_fov(get_config().sprint_fov)


func exit() -> void:
	player.set_target_fov(get_config().base_fov)


func physics_update(delta: float) -> void:
	var cfg := get_config()
	var move_dir := player.get_camera_relative_direction()

	if not move_dir.is_zero_approx():
		player.apply_sprint_horizontal_velocity(move_dir * cfg.sprint_speed, delta)
		player.rotate_body_toward(move_dir, delta)
	else:
		player.apply_horizontal_velocity(Vector3.ZERO, cfg.sprint_deceleration, delta)

	var pre_slide_speed := player.get_horizontal_speed()
	player.apply_gravity(delta, 1.0)
	player.move_and_slide()

	if player.can_start_wall_sprint(maxf(pre_slide_speed, player.get_horizontal_speed())):
		state_machine.transition_to(&"WallSprintState")
		return

	if not move_dir.is_zero_approx() and player.is_on_floor() and player.can_vault_low_obstacle():
		var forward: Vector3 = player.get_body_forward()
		var vault_vel: Vector3 = forward * cfg.vault_forward_speed + Vector3.UP * cfg.vault_up_speed
		state_machine.transition_to(&"JumpState", {
			"override_velocity": vault_vel,
			"vault_dir": forward,
		})
		return

	if not player.is_on_floor():
		state_machine.transition_to(&"FallState")
		return

	if player.is_jump_requested():
		player.consume_jump_buffer()
		if player.is_jump_held():
			state_machine.transition_to(&"ChargeJumpState")
		else:
			state_machine.transition_to(&"JumpState", {"charge_ratio": 0.0})
		return

	if not player.is_sprint_pressed():
		var next_state: StringName = &"MoveState" if not move_dir.is_zero_approx() else &"IdleState"
		state_machine.transition_to(next_state)
		return

	if move_dir.is_zero_approx() and player.get_horizontal_speed() <= cfg.stop_speed_threshold:
		state_machine.transition_to(&"IdleState")
