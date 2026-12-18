class_name IdleState
extends PlayerState

## Grounded stationary state. Decelerates residual horizontal motion and listens for move/sprint/jump/fall.


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	player.set_target_fov(get_config().base_fov)


func physics_update(delta: float) -> void:
	var cfg := get_config()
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

	var move_dir := player.get_camera_relative_direction()
	if not move_dir.is_zero_approx():
		var next_state: StringName = &"SprintState" if player.is_sprint_pressed() else &"MoveState"
		state_machine.transition_to(next_state)
