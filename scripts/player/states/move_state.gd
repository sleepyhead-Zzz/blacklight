class_name MoveState
extends PlayerState

## Grounded locomotion state driven by camera-relative horizontal input.
## Intentionally never triggers WallSprintState to prevent accidental climbing while walking near walls.


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	player.set_target_fov(get_config().base_fov)


func physics_update(delta: float) -> void:
	var cfg := get_config()
	var move_dir := player.get_camera_relative_direction()

	if not move_dir.is_zero_approx():
		player.apply_horizontal_velocity(move_dir * cfg.move_speed, cfg.ground_acceleration, delta)
		player.rotate_body_toward(move_dir, delta)
	else:
		player.apply_horizontal_velocity(Vector3.ZERO, cfg.ground_deceleration, delta)

	player.apply_gravity(delta, 1.0)
	player.move_and_slide()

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

	if not move_dir.is_zero_approx() and player.is_sprint_pressed():
		state_machine.transition_to(&"SprintState")
		return

	if move_dir.is_zero_approx() and player.get_horizontal_speed() <= cfg.stop_speed_threshold:
		state_machine.transition_to(&"IdleState")
