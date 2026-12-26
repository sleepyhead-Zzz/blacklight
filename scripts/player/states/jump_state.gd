class_name JumpState
extends PlayerState

## Ascending airborne state supporting charged jumps, wall jumps, parkour vaults, momentum inheritance, and midair wall-sprint entry.

var _vault_timer: float = 0.0
var _vault_dir: Vector3 = Vector3.ZERO
var _vault_speed: float = 15.0
var _is_vault: bool = false


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	var cfg := get_config()
	player.consume_coyote_time()
	player.consume_jump_buffer()
	player.consume_glide_toggle()
	player.clear_air_precharge()

	if data.has("override_velocity"):
		player.velocity = data["override_velocity"]
	else:
		var charge_ratio := clampf(float(data.get("charge_ratio", 0.0)), 0.0, 1.0)
		var sprint_height_bonus := maxf(float(data.get("sprint_height_bonus", 0.0)), 0.0)
		var base_height := lerpf(cfg.normal_jump_height, cfg.max_charge_jump_height, charge_ratio)
		var target_height := base_height * (1.0 + sprint_height_bonus)
		player.velocity.y = player.compute_jump_velocity_for_height(target_height)

	if data.has("vault_dir"):
		var raw_dir_v: Variant = data.get("vault_dir", Vector3.ZERO)
		var vdir: Vector3 = raw_dir_v as Vector3 if raw_dir_v is Vector3 else Vector3.ZERO
		vdir.y = 0.0
		_vault_dir = vdir.normalized() if vdir.length_squared() > 0.0001 else Vector3.ZERO
		_vault_timer = cfg.vault_assist_time if not _vault_dir.is_zero_approx() else 0.0
		_vault_speed = maxf(float(data.get("vault_speed", cfg.vault_forward_speed)), cfg.vault_forward_speed)
		_is_vault = bool(data.get("is_vault", not _vault_dir.is_zero_approx()))
	else:
		_vault_dir = Vector3.ZERO
		_vault_timer = 0.0
		_vault_speed = cfg.vault_forward_speed
		_is_vault = false

	player.is_vaulting = _is_vault
	if _is_vault and player.visual_root != null:
		if player.visual_root.has_method("trigger_vault_cue"):
			player.visual_root.call("trigger_vault_cue")
		elif player.visual_root.has_method("play_action_animation"):
			player.visual_root.call("play_action_animation", "Vault", 1.15)

	player.air_horizontal_speed_cap = maxf(cfg.move_speed, player.get_horizontal_speed())


func exit() -> void:
	if _is_vault and player.visual_root != null and player.visual_root.has_method("clear_action_animation"):
		player.visual_root.call("clear_action_animation")
	player.is_vaulting = false
	_vault_timer = 0.0
	_vault_dir = Vector3.ZERO
	_is_vault = false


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

	if _vault_timer > 0.0 and not _vault_dir.is_zero_approx():
		_vault_timer = maxf(_vault_timer - delta, 0.0)
		player.velocity.x = _vault_dir.x * _vault_speed
		player.velocity.z = _vault_dir.z * _vault_speed
		player.rotate_body_toward(_vault_dir, delta)
		if _vault_timer <= 0.0 and _is_vault:
			player.is_vaulting = false
			if player.visual_root != null and player.visual_root.has_method("clear_action_animation"):
				player.visual_root.call("clear_action_animation")
			_is_vault = false
	elif not move_dir.is_zero_approx():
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
