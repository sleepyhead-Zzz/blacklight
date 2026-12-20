class_name ChargeJumpState
extends PlayerState

## Grounded jump-charging state: quick tap launches immediately; holding up to max_charge_time scales jump height.

var _charge_elapsed: float = 0.0


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	_charge_elapsed = 0.0
	player.jump_charge_ratio = 0.0
	player.consume_glide_toggle()
	player.set_target_fov(get_config().base_fov)


func exit() -> void:
	_charge_elapsed = 0.0
	player.jump_charge_ratio = 0.0


func handle_input(event: InputEvent) -> void:
	if event.is_action_released(&"jump"):
		_release_jump()


func physics_update(delta: float) -> void:
	var cfg := get_config()
	if not player.is_jump_held():
		_release_jump()
		return

	_charge_elapsed = minf(_charge_elapsed + delta, cfg.max_charge_time)
	player.jump_charge_ratio = clampf(_charge_elapsed / maxf(cfg.max_charge_time, 0.001), 0.0, 1.0)

	var base_speed := cfg.sprint_speed if player.is_sprint_pressed() else cfg.move_speed
	var charge_speed := base_speed * cfg.charge_move_speed_multiplier
	var move_dir := player.get_camera_relative_direction()

	if not move_dir.is_zero_approx():
		player.apply_horizontal_velocity(move_dir * charge_speed, cfg.ground_acceleration, delta)
		player.rotate_body_toward(move_dir, delta)
	else:
		player.apply_horizontal_velocity(Vector3.ZERO, cfg.ground_deceleration, delta)

	player.apply_gravity(delta, 1.0)
	player.move_and_slide()

	if not player.is_on_floor():
		state_machine.transition_to(&"FallState")


func _release_jump() -> void:
	var ratio := player.jump_charge_ratio
	state_machine.transition_to(&"JumpState", {"charge_ratio": ratio})
