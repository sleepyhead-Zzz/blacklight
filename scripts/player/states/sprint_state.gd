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

	if not move_dir.is_zero_approx() and player.is_on_floor():
		var vault_info: Dictionary = player.probe_vault_obstacle()
		if bool(vault_info.get("can_vault", false)):
			var forward: Vector3 = player.get_body_forward()
			var entry_speed: float = maxf(pre_slide_speed, player.get_horizontal_speed())
			var retained_speed: float = maxf(cfg.vault_forward_speed, entry_speed * cfg.vault_momentum_retention)
			var obs_h: float = float(vault_info.get("height", 0.95))
			var needed_up: float = sqrt(maxf(2.0 * cfg.gravity * (obs_h + 0.30), 0.0))
			var vault_up: float = maxf(cfg.vault_up_speed, needed_up)
			var vault_vel: Vector3 = forward * retained_speed + Vector3.UP * vault_up
			state_machine.transition_to(&"JumpState", {
				"override_velocity": vault_vel,
				"vault_dir": forward,
				"vault_speed": retained_speed,
				"is_vault": true,
			})
			return

	if not player.is_on_floor():
		if player.is_sprint_pressed():
			var descent_info: Dictionary = player.probe_roof_edge_wall_descent()
			if bool(descent_info.get("can_descend", false)):
				state_machine.transition_to(&"WallSprintState", {
					"wall_normal": descent_info["normal"],
					"descent_entry": true,
				})
				return
		state_machine.transition_to(&"FallState")
		return

	if player.is_jump_requested():
		player.consume_jump_buffer()
		if player.is_jump_held():
			state_machine.transition_to(&"ChargeJumpState", {
				"entry_speed": maxf(pre_slide_speed, player.get_horizontal_speed()),
			})
		else:
			state_machine.transition_to(&"JumpState", {"charge_ratio": 0.0})
		return

	if not player.is_sprint_pressed():
		var next_state: StringName = &"MoveState" if not move_dir.is_zero_approx() else &"IdleState"
		state_machine.transition_to(next_state)
		return

	if move_dir.is_zero_approx() and player.get_horizontal_speed() <= cfg.stop_speed_threshold:
		state_machine.transition_to(&"IdleState")
