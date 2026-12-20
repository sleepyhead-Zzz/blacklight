class_name AirDashState
extends PlayerState

## High-speed horizontal midair burst with zeroed gravity, nonlinear velocity decay,
## and seamless exit into GlideState, FallState, or WallSprintState.

var _dash_dir: Vector3 = Vector3.FORWARD
var _dash_timer: float = 0.0
var _resume_glide: bool = false


func enter(previous_state: StringName, _data: Dictionary = {}) -> void:
	var cfg := get_config()
	_resume_glide = (previous_state == &"GlideState")
	if player.is_glide_toggle_requested():
		player.consume_glide_toggle()
		_resume_glide = not _resume_glide
	player.consume_air_dash()
	player.set_target_fov(cfg.base_fov + cfg.air_dash_fov_offset)

	var input_dir := player.get_camera_relative_direction()
	_dash_dir = input_dir if not input_dir.is_zero_approx() else player.get_camera_forward()
	_dash_timer = cfg.air_dash_duration

	player.velocity = _dash_dir * cfg.air_dash_speed
	player.rotate_body_toward(_dash_dir, 1.0, cfg.wall_turn_speed)


func exit() -> void:
	var cfg := get_config()
	player.set_target_fov(cfg.base_fov)
	player.air_horizontal_speed_cap = maxf(cfg.move_speed, player.get_horizontal_speed())
	_dash_timer = 0.0
	_resume_glide = false


func physics_update(delta: float) -> void:
	var cfg := get_config()
	if player.is_glide_toggle_requested():
		player.consume_glide_toggle()
		_resume_glide = not _resume_glide
	var duration := maxf(cfg.air_dash_duration, 0.01)
	var progress := clampf(1.0 - (_dash_timer / duration), 0.0, 1.0)
	var decay_t := pow(progress, cfg.air_dash_decay_exponent)
	var end_speed := maxf(cfg.air_dash_exit_speed, cfg.move_speed)
	var current_speed := lerpf(cfg.air_dash_speed, end_speed, decay_t)

	player.velocity.x = _dash_dir.x * current_speed
	player.velocity.z = _dash_dir.z * current_speed
	player.velocity.y = 0.0
	player.rotate_body_toward(_dash_dir, delta, cfg.wall_turn_speed)

	player.move_and_slide()
	_dash_timer = maxf(_dash_timer - delta, 0.0)

	player.wall_ray_chest.force_raycast_update()
	player.wall_ray_foot.force_raycast_update()
	if player.can_start_wall_sprint(current_speed):
		state_machine.transition_to(&"WallSprintState")
		return

	if player.is_on_floor():
		player.notify_landing(0.0)
		var move_dir := player.get_camera_relative_direction()
		var next_state: StringName = &"IdleState"
		if not move_dir.is_zero_approx():
			next_state = &"SprintState" if player.is_sprint_pressed() else &"MoveState"
		state_machine.transition_to(next_state)
		return

	if _dash_timer <= 0.0:
		if _resume_glide and player.has_glide_clearance():
			state_machine.transition_to(&"GlideState")
		else:
			state_machine.transition_to(&"FallState")
