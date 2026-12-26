class_name GlideState
extends PlayerState

## Prototype 1-style momentum aerial glide:
## high initial speed with near-flat lift that gradually decays into a stall arc,
## mouse-follow + WASD steering, deep horizontal dive pose with turn banking,
## 2x Air Dash chaining, and seamless WallSprintState entry.

var _glide_dir: Vector3 = Vector3.FORWARD
var _entry_speed: float = 19.0
var _glide_elapsed: float = 0.0
var _current_bank: float = 0.0
var _dive_reserve: float = 0.0
var _flare_timer: float = 0.0
var _flare_strength: float = 0.0


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	var cfg := get_config()
	player.cancel_visual_pose_reset()
	_glide_elapsed = 0.0
	_current_bank = 0.0
	_dive_reserve = 0.0
	_flare_timer = 0.0
	_flare_strength = 0.0
	_entry_speed = clampf(
		maxf(cfg.glide_horizontal_speed, player.get_horizontal_speed()),
		cfg.glide_horizontal_speed,
		cfg.glide_max_speed
	)
	player.set_target_fov(cfg.base_fov + cfg.glide_fov_offset, cfg.glide_fov_lerp_speed)

	var horiz := Vector3(player.velocity.x, 0.0, player.velocity.z)
	if horiz.length_squared() > 1.0:
		_glide_dir = horiz.normalized()
	else:
		var input_dir := player.get_camera_relative_direction()
		_glide_dir = input_dir if not input_dir.is_zero_approx() else player.get_camera_forward()

	# Crisp "catch the air" lift arrest on glide entry
	if player.velocity.y < -cfg.glide_min_fall_speed:
		player.velocity.y = maxf(player.velocity.y * 0.35, -cfg.glide_max_fall_speed)
	elif player.velocity.y > 0.0:
		player.velocity.y = minf(player.velocity.y * 0.35, 2.0)


func exit() -> void:
	_dive_reserve = 0.0
	_flare_timer = 0.0
	_flare_strength = 0.0
	player.reset_visual_pose(true)
	player.set_target_fov(get_config().base_fov)


func physics_update(delta: float) -> void:
	var cfg := get_config()

	if player.is_air_dash_requested() and player.can_air_dash():
		state_machine.transition_to(&"AirDashState")
		return

	if player.is_glide_toggle_requested():
		player.consume_glide_toggle()
		state_machine.transition_to(&"FallState")
		return

	_glide_elapsed += delta
	var stall_t := clampf(_glide_elapsed / maxf(cfg.glide_stall_duration, 0.1), 0.0, 1.0)
	var stall_curve := stall_t * stall_t
	var target_speed := lerpf(_entry_speed, cfg.glide_min_speed, stall_curve)
	var target_fall := lerpf(cfg.glide_min_fall_speed, cfg.glide_max_fall_speed, stall_curve)

	var pitch_deg: float = rad_to_deg(player.camera_pivot.rotation.x) if player.camera_pivot != null else 0.0
	var dive_ratio: float = 0.0
	if pitch_deg < cfg.glide_dive_pitch_threshold_deg:
		var min_pitch_deg: float = minf(cfg.camera_min_pitch_deg, cfg.glide_dive_pitch_threshold_deg - 1.0)
		dive_ratio = clampf(
			(cfg.glide_dive_pitch_threshold_deg - pitch_deg) / maxf(cfg.glide_dive_pitch_threshold_deg - min_pitch_deg, 1.0),
			0.0,
			1.0
		)
		_dive_reserve = clampf(
			_dive_reserve + cfg.glide_dive_reserve_build_rate * lerpf(0.65, 1.0, dive_ratio) * delta,
			0.0,
			1.0
		)
		_flare_timer = 0.0
		_flare_strength = 0.0
	elif pitch_deg > cfg.glide_climb_pitch_threshold_deg:
		if _dive_reserve >= 0.15 and _flare_timer <= 0.0:
			_flare_strength = _dive_reserve
			_flare_timer = cfg.glide_flare_duration * lerpf(0.6, 1.0, _flare_strength)
			_dive_reserve = 0.0
			_glide_elapsed = maxf(_glide_elapsed - cfg.glide_stall_duration * 0.4 * _flare_strength, 0.0)
	else:
		_dive_reserve = maxf(_dive_reserve - cfg.glide_dive_reserve_decay_rate * delta, 0.0)

	target_speed = minf(target_speed + cfg.glide_dive_speed_boost * dive_ratio, cfg.glide_max_speed)
	target_fall *= lerpf(1.0, cfg.glide_dive_fall_multiplier, dive_ratio)

	var target_vy: float = -target_fall
	var flare_curve: float = 0.0
	if _flare_timer > 0.0:
		_flare_timer = maxf(_flare_timer - delta, 0.0)
		var flare_t: float = clampf(_flare_timer / maxf(cfg.glide_flare_duration, 0.01), 0.0, 1.0)
		flare_curve = sin(flare_t * PI * 0.5)
		var flare_lift: float = (target_fall + cfg.glide_flare_lift_vy) * _flare_strength * flare_curve
		target_vy = -target_fall + flare_lift
		target_speed = minf(target_speed + cfg.glide_flare_speed_boost * _flare_strength * flare_curve, cfg.glide_max_speed)

	# Mouse-follow steering by default; WASD blends/overrides smoothly relative to camera
	var input_dir := player.get_camera_relative_direction()
	var desired_dir := input_dir if not input_dir.is_zero_approx() else player.get_camera_forward()

	var current_yaw := atan2(-_glide_dir.x, -_glide_dir.z)
	var target_yaw := atan2(-desired_dir.x, -desired_dir.z)
	var yaw_diff := angle_difference(current_yaw, target_yaw)
	var next_yaw := lerp_angle(current_yaw, target_yaw, clampf(cfg.glide_turn_speed * delta, 0.0, 1.0))
	_glide_dir = Vector3(-sin(next_yaw), 0.0, -cos(next_yaw)).normalized()

	player.apply_horizontal_velocity(_glide_dir * target_speed, cfg.ground_acceleration, delta)
	player.rotate_body_toward(_glide_dir, delta, cfg.glide_turn_speed * 2.5)

	var pose_blend := clampf(cfg.glide_pitch_lerp_speed * delta, 0.0, 1.0)
	var target_pitch := -deg_to_rad(cfg.glide_pitch_deg - 18.0 * _flare_strength * flare_curve)
	var max_bank := deg_to_rad(cfg.glide_max_bank_deg)
	var target_bank := clampf(yaw_diff * 1.6, -max_bank, max_bank)
	_current_bank = lerpf(_current_bank, target_bank, pose_blend)
	var cur_pitch := lerpf(player.visual_rig.rotation.x, target_pitch, pose_blend)
	player.visual_rig.rotation = Vector3(cur_pitch, 0.0, _current_bank)

	var damp_weight := 1.0 - exp(-cfg.glide_vertical_damp_rate * delta)
	player.velocity.y = lerpf(player.velocity.y, target_vy, damp_weight)

	var pre_slide_vy := player.velocity.y
	var pre_slide_speed := player.get_horizontal_speed()
	player.move_and_slide()

	player.wall_ray_chest.force_raycast_update()
	player.wall_ray_foot.force_raycast_update()
	if player.can_start_wall_sprint(maxf(pre_slide_speed, player.get_horizontal_speed())):
		state_machine.transition_to(&"WallSprintState")
		return

	if player.is_on_floor():
		player.notify_landing(pre_slide_vy)
		var next_state: StringName = &"IdleState"
		if not input_dir.is_zero_approx():
			next_state = &"SprintState" if player.is_sprint_pressed() else &"MoveState"
		state_machine.transition_to(next_state)
