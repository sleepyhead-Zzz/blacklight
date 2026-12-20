class_name FallState
extends PlayerState

## Descending airborne state with coyote jump, jump buffering, heavier fall gravity, ledge top-out carry, and wall-sprint entry.

var _topout_timer: float = 0.0
var _topout_dir: Vector3 = Vector3.ZERO


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	var cfg := get_config()
	player.air_horizontal_speed_cap = maxf(cfg.move_speed, player.get_horizontal_speed())
	if data.has("topout_dir"):
		var dir: Vector3 = data["topout_dir"]
		dir.y = 0.0
		_topout_dir = dir.normalized() if dir.length_squared() > 0.0001 else Vector3.ZERO
		_topout_timer = cfg.ledge_topout_assist_time
	else:
		_topout_dir = Vector3.ZERO
		_topout_timer = 0.0


func exit() -> void:
	_topout_timer = 0.0
	_topout_dir = Vector3.ZERO


func physics_update(delta: float) -> void:
	var cfg := get_config()

	if player.is_jump_requested() and player.has_coyote_time():
		player.consume_jump_buffer()
		player.consume_coyote_time()
		state_machine.transition_to(&"JumpState", {"charge_ratio": 0.0})
		return

	if player.is_air_dash_requested() and player.can_air_dash():
		state_machine.transition_to(&"AirDashState")
		return

	if (
		player.is_glide_toggle_requested()
		and not player.has_coyote_time()
		and player.has_glide_clearance()
	):
		player.consume_glide_toggle()
		state_machine.transition_to(&"GlideState")
		return

	var move_dir := player.get_camera_relative_direction()
	var air_cap := maxf(cfg.move_speed, player.air_horizontal_speed_cap)

	if _topout_timer > 0.0 and not _topout_dir.is_zero_approx():
		_topout_timer = maxf(_topout_timer - delta, 0.0)
		player.velocity.x = _topout_dir.x * cfg.ledge_topout_forward_speed
		player.velocity.z = _topout_dir.z * cfg.ledge_topout_forward_speed
	elif not move_dir.is_zero_approx():
		player.apply_horizontal_velocity(move_dir * air_cap, cfg.air_acceleration, delta)
		player.rotate_body_toward(move_dir, delta)
	else:
		player.apply_horizontal_velocity(Vector3.ZERO, cfg.air_deceleration, delta)

	var pre_slide_speed := player.get_horizontal_speed()
	var gravity_mult := cfg.fall_gravity_multiplier if player.velocity.y <= 0.0 else 1.0
	player.apply_gravity(delta, gravity_mult)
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
