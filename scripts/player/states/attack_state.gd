class_name AttackState
extends PlayerState

## Data-driven melee combat FSM state supporting 3-hit light combos, heavy finishers,
## soft/locked target homing, strict active-window Layer 4 hitbox activation, and local hitstop.

@export var combo_buffer_start_ratio: float = 0.40
@export var lunge_speed_light: float = 6.5
@export var lunge_speed_heavy: float = 8.5

var _attack_type: StringName = &"light"
var _combo_step: int = 1
var _power_cfg: PowerConfig = null
var _elapsed: float = 0.0
var _duration: float = 0.36
var _queued_attack: StringName = &""
var _queued_dodge: bool = false
var _lunge_dir: Vector3 = Vector3.FORWARD


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_attack_type = StringName(str(data.get("attack_type", "light")))
	_combo_step = clampi(int(data.get("combo_step", 1)), 1, 3)
	_queued_dodge = false
	_start_swing()


func exit() -> void:
	if player.combat_component != null:
		player.combat_component.end_attack()
	if player.visual_root != null and player.visual_root.has_method("clear_action_animation"):
		player.visual_root.call("clear_action_animation")
	_queued_attack = &""
	_queued_dodge = false


func handle_input(event: InputEvent) -> void:
	if _duration <= 0.01:
		return
	var ratio: float = _elapsed / _duration
	if event.is_action_pressed(&"sprint") and not event.is_echo():
		var min_ratio: float = get_config().dodge_cancel_min_ratio if get_config() != null else 0.25
		if ratio >= min_ratio:
			_queued_dodge = true
			return
	if ratio < combo_buffer_start_ratio:
		return
	if event.is_action_pressed(&"attack_light") and not event.is_echo():
		_queued_attack = &"light"
	elif event.is_action_pressed(&"attack_heavy") and not event.is_echo():
		_queued_attack = &"heavy"


func physics_update(delta: float) -> void:
	if _queued_dodge:
		_execute_dodge_cancel()
		return

	if player.hitstop_controller != null and player.hitstop_controller.is_actor_frozen(player):
		return

	_elapsed += delta
	var t: float = clampf(_elapsed / maxf(_duration, 0.01), 0.0, 1.0)

	# Strictly gate Layer 4 PlayerHitbox monitoring to the configured active window.
	var in_window: bool = (
		_power_cfg != null
		and t >= _power_cfg.active_window_start
		and t <= _power_cfg.active_window_end
	)
	if player.combat_component != null:
		player.combat_component.set_hitbox_active(in_window)

	# Forward combat lunge decays smoothly after active swing begins.
	var lunge_factor: float = clampf(1.0 - t * 1.65, 0.0, 1.0)
	var base_lunge: float = lunge_speed_heavy if _attack_type == &"heavy" else lunge_speed_light
	var target_horiz: Vector3 = _lunge_dir * (base_lunge * lunge_factor)
	player.apply_horizontal_velocity(target_horiz, get_config().ground_acceleration * 1.4, delta)
	player.rotate_body_toward(_lunge_dir, delta, get_config().turn_speed * 2.0)

	var pre_slide_vy: float = player.velocity.y
	player.apply_gravity(delta, 1.0)
	player.move_and_slide()
	if player.is_on_floor() and pre_slide_vy < -get_config().heavy_land_speed_threshold:
		player.notify_landing(pre_slide_vy)

	if t >= 1.0:
		if player.combat_component != null:
			player.combat_component.end_attack()

		if _queued_attack != &"" and _combo_step < 3:
			_attack_type = _queued_attack
			_combo_step += 1
			_queued_attack = &""
			_start_swing()
			return

		_exit_to_locomotion()


func _start_swing() -> void:
	_elapsed = 0.0
	_queued_attack = &""
	_queued_dodge = false
	_power_cfg = player.power_component.get_active_offensive_config() if player.power_component != null else PowerConfig.new()
	if _power_cfg == null:
		_power_cfg = PowerConfig.new()

	var heavy_mult: float = 1.25 if _attack_type == &"heavy" else 1.0
	_duration = maxf(_power_cfg.attack_duration * heavy_mult, 0.16)

	_lunge_dir = _compute_attack_direction()
	player.rotate_body_toward(_lunge_dir, 1.0, 60.0)

	if player.combat_component != null:
		player.combat_component.begin_attack(_attack_type, _power_cfg, _combo_step)

	var anim_name: StringName = _pick_attack_animation(_power_cfg, _attack_type, _combo_step)
	if player.visual_root != null:
		if player.visual_root.has_method("play_action_animation"):
			player.visual_root.call("play_action_animation", String(anim_name), 1.15 if _attack_type == &"light" else 0.95)
		if player.visual_root.has_method("trigger_weapon_surge"):
			player.visual_root.call("trigger_weapon_surge", 0.72 if _attack_type == &"heavy" else 0.42)


func _compute_attack_direction() -> Vector3:
	if player.targeting_component != null:
		var target: Node3D = player.targeting_component.get_soft_target(maxf(_power_cfg.range_m + 3.5, 8.0))
		if target != null and is_instance_valid(target):
			var to_t: Vector3 = target.global_position - player.global_position
			to_t.y = 0.0
			if to_t.length_squared() > 0.01:
				return to_t.normalized()
	var input_dir: Vector3 = player.get_camera_relative_direction()
	if not input_dir.is_zero_approx():
		return input_dir
	return player.get_camera_forward()


func _pick_attack_animation(cfg: PowerConfig, attack_type: StringName, step: int) -> StringName:
	if attack_type == &"heavy" or step >= 3:
		return cfg.anim_heavy if cfg.anim_heavy != &"" else &"Sword_Attack"
	if step == 2:
		return cfg.anim_light_2 if cfg.anim_light_2 != &"" else &"Punch_Cross"
	return cfg.anim_light_1 if cfg.anim_light_1 != &"" else &"Punch_Jab"


func _execute_dodge_cancel() -> void:
	_queued_dodge = false
	var cfg: PlayerMovementConfig = get_config()
	if player.combat_component != null:
		player.combat_component.end_attack()
	if player.health_component != null:
		player.health_component.set_invulnerable(cfg.dodge_iframe_duration)

	var input_dir: Vector3 = player.get_camera_relative_direction()
	var dodge_dir: Vector3 = input_dir if not input_dir.is_zero_approx() else -player.get_body_forward()
	dodge_dir.y = 0.0
	if dodge_dir.length_squared() > 0.0001:
		dodge_dir = dodge_dir.normalized()
	else:
		dodge_dir = Vector3.BACK

	player.velocity.x = dodge_dir.x * cfg.dodge_burst_speed
	player.velocity.z = dodge_dir.z * cfg.dodge_burst_speed
	player.rotate_body_toward(dodge_dir, 1.0, 60.0)
	player.air_horizontal_speed_cap = maxf(cfg.move_speed, cfg.dodge_burst_speed)

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"air_dash", player.global_position, 0.7)

	if not player.is_on_floor():
		if player.can_air_dash() and state_machine.has_state(&"AirDashState"):
			state_machine.transition_to(&"AirDashState")
		else:
			state_machine.transition_to(&"FallState")
		return

	if player.is_sprint_pressed() and not input_dir.is_zero_approx():
		state_machine.transition_to(&"SprintState")
	elif not input_dir.is_zero_approx():
		state_machine.transition_to(&"MoveState")
	else:
		state_machine.transition_to(&"IdleState")


func _exit_to_locomotion() -> void:
	if not player.is_on_floor():
		state_machine.transition_to(&"FallState")
		return
	var move_dir: Vector3 = player.get_camera_relative_direction()
	if not move_dir.is_zero_approx():
		var next_st: StringName = &"SprintState" if player.is_sprint_pressed() else &"MoveState"
		state_machine.transition_to(next_st)
	else:
		state_machine.transition_to(&"IdleState")
