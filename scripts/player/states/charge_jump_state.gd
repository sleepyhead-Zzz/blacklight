class_name ChargeJumpState
extends PlayerState

## Grounded jump-charging state: supports mid-air pre-charge carry-over, sprint-speed apex height scaling (+15%),
## and clean horizontal momentum inheritance on launch.

var _charge_elapsed: float = 0.0
var _entry_speed: float = 0.0
var _entry_dir: Vector3 = Vector3.ZERO
var _pending_immediate_release: bool = false


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	var cfg := get_config()
	var pre_ratio: float = clampf(float(data.get("precharge_ratio", 0.0)), 0.0, 1.0)
	_charge_elapsed = pre_ratio * cfg.max_charge_time
	player.jump_charge_ratio = pre_ratio
	_entry_speed = maxf(player.get_horizontal_speed(), float(data.get("entry_speed", 0.0)))
	var horiz := Vector3(player.velocity.x, 0.0, player.velocity.z)
	if horiz.length_squared() > 0.25:
		_entry_dir = horiz.normalized()
	else:
		var input_dir := player.get_camera_relative_direction()
		_entry_dir = input_dir if not input_dir.is_zero_approx() else player.get_body_forward()
	_pending_immediate_release = bool(data.get("immediate_release", false))
	player.clear_air_precharge()
	player.consume_glide_toggle()
	player.set_target_fov(cfg.base_fov)


func exit() -> void:
	_charge_elapsed = 0.0
	_entry_speed = 0.0
	_entry_dir = Vector3.ZERO
	_pending_immediate_release = false
	player.jump_charge_ratio = 0.0


func handle_input(event: InputEvent) -> void:
	if event.is_action_released(&"jump"):
		_release_jump()


func physics_update(delta: float) -> void:
	var cfg := get_config()
	if _pending_immediate_release or not player.is_jump_held():
		_release_jump()
		return

	_charge_elapsed = minf(_charge_elapsed + delta, cfg.max_charge_time)
	player.jump_charge_ratio = clampf(_charge_elapsed / maxf(cfg.max_charge_time, 0.001), 0.0, 1.0)

	var base_speed := cfg.sprint_speed if player.is_sprint_pressed() else cfg.move_speed
	var charge_speed := base_speed * cfg.charge_move_speed_multiplier
	var move_dir := player.get_camera_relative_direction()

	if not move_dir.is_zero_approx():
		_entry_dir = move_dir
		if player.is_sprint_pressed():
			_entry_speed = maxf(_entry_speed, player.get_horizontal_speed())
		player.apply_horizontal_velocity(move_dir * charge_speed, cfg.ground_acceleration, delta)
		player.rotate_body_toward(move_dir, delta)
	else:
		if not player.is_sprint_pressed():
			_entry_speed = move_toward(_entry_speed, player.get_horizontal_speed(), cfg.ground_deceleration * 0.25 * delta)
		player.apply_horizontal_velocity(Vector3.ZERO, cfg.ground_deceleration, delta)

	player.apply_gravity(delta, 1.0)
	player.move_and_slide()

	if not player.is_on_floor():
		state_machine.transition_to(&"FallState")


func _release_jump() -> void:
	var cfg := get_config()
	var ratio := player.jump_charge_ratio
	var effective_speed := maxf(_entry_speed, player.get_horizontal_speed())
	var sprint_ratio := clampf(
		(effective_speed - cfg.move_speed * 0.5) / maxf(cfg.sprint_speed * 0.85 - cfg.move_speed * 0.5, 0.1),
		0.0,
		1.0
	)
	var height_bonus := cfg.sprint_charge_height_bonus * sprint_ratio * ratio

	# Inherit horizontal sprint momentum cleanly on release instead of losing it to charge crouch slow-down.
	var input_dir := player.get_camera_relative_direction()
	var carry_dir := input_dir if not input_dir.is_zero_approx() else _entry_dir
	if not carry_dir.is_zero_approx() and effective_speed > player.get_horizontal_speed() and (player.is_sprint_pressed() or not input_dir.is_zero_approx()):
		var carry_speed := maxf(player.get_horizontal_speed(), effective_speed * 0.92)
		player.velocity.x = carry_dir.x * carry_speed
		player.velocity.z = carry_dir.z * carry_speed

	state_machine.transition_to(&"JumpState", {
		"charge_ratio": ratio,
		"sprint_height_bonus": height_bonus,
	})
