class_name JumpState
extends PlayerState

## Ascending airborne state supporting charged jumps, wall jumps, momentum inheritance, and midair wall-sprint entry.


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	var cfg := get_config()
	player.consume_coyote_time()
	player.consume_jump_buffer()
	player.consume_glide_toggle()

	if data.has("override_velocity"):
		player.velocity = data["override_velocity"]
	else:
		var charge_ratio := clampf(float(data.get("charge_ratio", 0.0)), 0.0, 1.0)
		var target_height := lerpf(cfg.normal_jump_height, cfg.max_charge_jump_height, charge_ratio)
		player.velocity.y = player.compute_jump_velocity_for_height(target_height)

	player.air_horizontal_speed_cap = maxf(cfg.move_speed, player.get_horizontal_speed())


func physics_update(delta: float) -> void:
	var cfg := get_config()

	if player.is_air_dash_requested() and player.can_air_dash():
		state_machine.transition_to(&"AirDashState")
		return

	if player.is_glide_toggle_requested() and player.has_glide_clearance():
		player.consume_glide_toggle()
		state_machine.transition_to(&"GlideState")
		return

	var move_dir := player.get_camera_relative_direction()
	var air_cap := maxf(cfg.move_speed, player.air_horizontal_speed_cap)

	if not move_dir.is_zero_approx():
		player.apply_horizontal_velocity(move_dir * air_cap, cfg.air_acceleration, delta)
		player.rotate_body_toward(move_dir, delta)
	else:
		player.apply_horizontal_velocity(Vector3.ZERO, cfg.air_deceleration, delta)

	var pre_slide_speed := player.get_horizontal_speed()
	player.apply_gravity(delta, 1.0)
	var pre_slide_vy := player.velocity.y
	player.move_and_slide()

	if player.can_start_wall_sprint(maxf(pre_slide_speed, player.get_horizontal_speed())):
		state_machine.transition_to(&"WallSprintState")
		return

	if player.is_on_floor():
		player.notify_landing(pre_slide_vy)
		if player.is_jump_requested():
			player.consume_jump_buffer()
			if player.is_jump_held():
				state_machine.transition_to(&"ChargeJumpState")
			else:
				state_machine.transition_to(&"JumpState", {"charge_ratio": 0.0})
			return
		var next_state: StringName = &"IdleState"
		if not move_dir.is_zero_approx():
			next_state = &"SprintState" if player.is_sprint_pressed() else &"MoveState"
		state_machine.transition_to(next_state)
		return

	if player.velocity.y <= 0.0:
		state_machine.transition_to(&"FallState")
