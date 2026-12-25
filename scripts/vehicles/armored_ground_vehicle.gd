class_name ArmoredGroundVehicle
extends VehicleBase

## Blackwatch Tank (M1A2 Abrams) & APC (Stryker 8x8) ground combat vehicle controller.
## Drives smoothly with articulated Wheel_* rotation/steering, smooth TurretYaw + GunPitch tracking,
## primary cannon/autocannon + coaxial MG firing (Layer 4 when piloted, Layer 5 when AI-owned),
## and autonomous Blackwatch patrol/combat AI.

@export_group("Drive Physics")
@export var drive_max_speed: float = 14.0
@export var reverse_max_speed: float = 7.0
@export var drive_acceleration: float = 16.0
@export var drive_deceleration: float = 22.0
@export var turn_speed_rad: float = 1.45
@export var gravity: float = 24.0
@export var wheel_radius: float = 0.56
@export var max_front_steer_deg: float = 22.0

@export_group("Turret & Weapons")
@export var turret_yaw_speed: float = 2.4
@export var gun_pitch_speed: float = 1.8
@export var gun_pitch_min_deg: float = -10.0
@export var gun_pitch_max_deg: float = 28.0
@export var primary_cooldown: float = 1.8
@export var primary_damage: float = 140.0
@export var primary_splash_radius: float = 6.5
@export var primary_projectile_speed: float = 68.0
@export var primary_armor_pierce: float = 0.80
@export var primary_knockback: float = 20.0
@export var primary_sfx: StringName = &"tank_cannon"

@export var secondary_cooldown: float = 0.12
@export var secondary_damage: float = 14.0
@export var secondary_projectile_speed: float = 90.0
@export var secondary_armor_pierce: float = 0.25
@export var secondary_knockback: float = 4.5
@export var secondary_sfx: StringName = &"rifle_burst"

@export_group("AI Patrol")
@export var patrol_waypoints: Array[Vector3] = []
@export var ai_preferred_min_dist: float = 16.0
@export var ai_preferred_max_dist: float = 42.0
@export var ai_fire_cone_deg: float = 14.0

var _current_forward_speed: float = 0.0
var _current_steer: float = 0.0
var _wheel_spin_rad: float = 0.0
var _primary_cd_timer: float = 0.0
var _secondary_cd_timer: float = 0.0
var _patrol_index: int = 0
var _shots_fired_primary: int = 0
var _shots_fired_secondary: int = 0


func _physics_process(delta: float) -> void:
	_primary_cd_timer = maxf(_primary_cd_timer - delta, 0.0)
	_secondary_cd_timer = maxf(_secondary_cd_timer - delta, 0.0)

	if _is_dead:
		_apply_dead_settle(delta)
		return

	var throttle: float = 0.0
	var steer: float = 0.0
	var aim_world: Vector3 = global_position - global_transform.basis.z * 35.0 + Vector3(0.0, 1.8, 0.0)
	var want_primary: bool = false
	var want_secondary: bool = false

	if _pilot != null:
		throttle = clampf(-_pilot_move_input.y, -1.0, 1.0)
		steer = clampf(-_pilot_move_input.x, -1.0, 1.0)
		if _pilot_has_aim_point:
			aim_world = _pilot_aim_point
		want_primary = _pilot_fire_primary
		want_secondary = _pilot_fire_secondary
	elif ai_enabled and _hijacker == null:
		var ai_cmd: Dictionary = _compute_ai_commands(delta)
		throttle = float(ai_cmd["throttle"])
		steer = float(ai_cmd["steer"])
		aim_world = ai_cmd["aim_world"] as Vector3
		want_primary = bool(ai_cmd["fire_primary"])
		want_secondary = bool(ai_cmd["fire_secondary"])

	_step_ground_locomotion(throttle, steer, delta)
	_step_wheel_visuals(steer, delta)
	var aim_error_deg: float = _step_turret_aim(aim_world, delta)

	if want_primary and _primary_cd_timer <= 0.0 and (_pilot != null or aim_error_deg <= ai_fire_cone_deg):
		fire_primary_weapon(aim_world)
	if want_secondary and _secondary_cd_timer <= 0.0 and (_pilot != null or aim_error_deg <= ai_fire_cone_deg * 1.4):
		fire_secondary_weapon(aim_world)


func _apply_dead_settle(delta: float) -> void:
	_current_forward_speed = move_toward(_current_forward_speed, 0.0, drive_deceleration * delta)
	velocity.x = move_toward(velocity.x, 0.0, drive_deceleration * delta)
	velocity.z = move_toward(velocity.z, 0.0, drive_deceleration * delta)
	if not is_on_floor():
		velocity.y = maxf(velocity.y - gravity * delta, -40.0)
	else:
		velocity.y = 0.0
	move_and_slide()


func _step_ground_locomotion(throttle: float, steer: float, delta: float) -> void:
	var target_speed: float = 0.0
	if throttle > 0.01:
		target_speed = throttle * drive_max_speed
	elif throttle < -0.01:
		target_speed = throttle * reverse_max_speed

	var accel: float = drive_acceleration if absf(target_speed) > absf(_current_forward_speed) else drive_deceleration
	_current_forward_speed = move_toward(_current_forward_speed, target_speed, accel * delta)

	# Tank can neutral-steer in place; wheeled APC scales steering slightly at standstill while staying responsive.
	var steer_factor: float = 1.0 if vehicle_type == &"tank" else lerpf(0.55, 1.0, clampf(absf(_current_forward_speed) / 4.0, 0.0, 1.0))
	var reverse_sign: float = -1.0 if _current_forward_speed < -0.5 else 1.0
	rotation.y += steer * turn_speed_rad * steer_factor * reverse_sign * delta

	var forward_dir: Vector3 = -global_transform.basis.z
	forward_dir.y = 0.0
	if forward_dir.length_squared() > 0.0001:
		forward_dir = forward_dir.normalized()
	else:
		forward_dir = Vector3.FORWARD

	velocity.x = forward_dir.x * _current_forward_speed
	velocity.z = forward_dir.z * _current_forward_speed
	if not is_on_floor():
		velocity.y = maxf(velocity.y - gravity * delta, -40.0)
	elif velocity.y < 0.0:
		velocity.y = 0.0

	move_and_slide()


func _step_wheel_visuals(steer: float, delta: float) -> void:
	if _wheels.is_empty():
		return
	var r: float = maxf(wheel_radius, 0.15)
	_wheel_spin_rad = wrapf(_wheel_spin_rad - (_current_forward_speed * delta) / r, -TAU, TAU)
	_current_steer = lerpf(_current_steer, steer, clampf(8.0 * delta, 0.0, 1.0))
	var steer_rad: float = deg_to_rad(max_front_steer_deg) * _current_steer

	for wheel: Node3D in _wheels:
		if not is_instance_valid(wheel):
			continue
		var yaw_y: float = steer_rad if (wheel in _front_wheels) else 0.0
		wheel.rotation = Vector3(_wheel_spin_rad, yaw_y, 0.0)


func _step_turret_aim(aim_world: Vector3, delta: float) -> float:
	if _turret_yaw == null or not is_instance_valid(_turret_yaw):
		return 0.0

	var to_target_world: Vector3 = aim_world - _turret_yaw.global_position
	var local_in_hull: Vector3 = global_transform.basis.inverse() * to_target_world
	var desired_yaw: float = atan2(-local_in_hull.x, -local_in_hull.z)
	var yaw_diff: float = angle_difference(_turret_yaw.rotation.y, desired_yaw)
	var max_yaw_step: float = turret_yaw_speed * delta
	_turret_yaw.rotation.y += clampf(yaw_diff, -max_yaw_step, max_yaw_step)

	var pitch_err_deg: float = 0.0
	if _gun_pitch != null and is_instance_valid(_gun_pitch):
		var to_target_gun: Vector3 = aim_world - _gun_pitch.global_position
		var local_in_turret: Vector3 = _turret_yaw.global_transform.basis.inverse() * to_target_gun
		var horiz: float = maxf(Vector2(local_in_turret.x, local_in_turret.z).length(), 0.01)
		var desired_pitch: float = clampf(
			atan2(local_in_turret.y, horiz),
			deg_to_rad(gun_pitch_min_deg),
			deg_to_rad(gun_pitch_max_deg)
		)
		var pitch_diff: float = desired_pitch - _gun_pitch.rotation.x
		var max_pitch_step: float = gun_pitch_speed * delta
		_gun_pitch.rotation.x += clampf(pitch_diff, -max_pitch_step, max_pitch_step)
		pitch_err_deg = rad_to_deg(absf(desired_pitch - _gun_pitch.rotation.x))

	var remaining_yaw_deg: float = rad_to_deg(absf(angle_difference(_turret_yaw.rotation.y, desired_yaw)))
	return maxf(remaining_yaw_deg, pitch_err_deg)


func _compute_ai_commands(delta: float) -> Dictionary:
	_update_ai_target_scan(delta)

	var cmd: Dictionary = {
		"throttle": 0.0,
		"steer": 0.0,
		"aim_world": global_position - global_transform.basis.z * 30.0 + Vector3(0.0, 1.8, 0.0),
		"fire_primary": false,
		"fire_secondary": false,
	}

	if _ai_target != null and is_instance_valid(_ai_target):
		var target_pos: Vector3 = _ai_target.global_position + Vector3(0.0, 1.0, 0.0)
		cmd["aim_world"] = target_pos
		var delta_xz: Vector3 = target_pos - global_position
		delta_xz.y = 0.0
		var dist: float = delta_xz.length()
		if dist > ai_preferred_max_dist:
			var steer_val: float = _steer_toward_point(target_pos)
			cmd["steer"] = steer_val
			cmd["throttle"] = 0.75 if absf(steer_val) < 0.6 else 0.3
		elif dist < ai_preferred_min_dist:
			cmd["throttle"] = -0.45
		if dist <= ai_engage_range:
			cmd["fire_primary"] = true
			cmd["fire_secondary"] = (dist <= ai_engage_range * 0.75)
		return cmd

	if not patrol_waypoints.is_empty():
		var wp: Vector3 = patrol_waypoints[_patrol_index % patrol_waypoints.size()]
		var d_wp: Vector3 = wp - global_position
		d_wp.y = 0.0
		if d_wp.length() < 4.0:
			_patrol_index = (_patrol_index + 1) % patrol_waypoints.size()
			wp = patrol_waypoints[_patrol_index]
		var steer_wp: float = _steer_toward_point(wp)
		cmd["steer"] = steer_wp
		cmd["throttle"] = 0.65 if absf(steer_wp) < 0.5 else 0.25
		cmd["aim_world"] = wp + Vector3(0.0, 1.8, 0.0)

	return cmd


func _steer_toward_point(world_pt: Vector3) -> float:
	var local_dir: Vector3 = global_transform.basis.inverse() * (world_pt - global_position)
	var yaw_err: float = atan2(-local_dir.x, -local_dir.z)
	return clampf(yaw_err * 1.5, -1.0, 1.0)


func get_muzzle_world_position() -> Vector3:
	if _muzzle_point != null and is_instance_valid(_muzzle_point):
		return _muzzle_point.global_position
	if _gun_pitch != null and is_instance_valid(_gun_pitch):
		return _gun_pitch.global_position - _gun_pitch.global_transform.basis.z * 2.4
	return global_position + Vector3(0.0, 2.2, 0.0) - global_transform.basis.z * 3.0


func fire_primary_weapon(aim_world: Vector3) -> OrdnanceProjectile:
	if _is_dead:
		return null
	_primary_cd_timer = primary_cooldown
	if primary_ammo > 0:
		primary_ammo = maxi(primary_ammo - 1, 0)
	_shots_fired_primary += 1

	var origin: Vector3 = get_muzzle_world_position()
	var dir: Vector3 = (aim_world - origin).normalized() if origin.distance_squared_to(aim_world) > 1.0 else -global_transform.basis.z.normalized()
	if GameEventBus.instance != null and is_player_piloted():
		GameEventBus.instance.camera_shake_requested.emit(0.28 if vehicle_type == &"tank" else 0.10)
	return _spawn_ordnance(
		origin,
		dir,
		primary_projectile_speed,
		primary_damage,
		primary_splash_radius,
		primary_armor_pierce,
		primary_knockback,
		&"explosive",
		primary_sfx
	)


func fire_secondary_weapon(aim_world: Vector3) -> OrdnanceProjectile:
	if _is_dead:
		return null
	_secondary_cd_timer = secondary_cooldown
	if secondary_ammo > 0:
		secondary_ammo = maxi(secondary_ammo - 1, 0)
	_shots_fired_secondary += 1

	var origin: Vector3 = get_muzzle_world_position()
	var dir: Vector3 = (aim_world - origin).normalized() if origin.distance_squared_to(aim_world) > 1.0 else -global_transform.basis.z.normalized()
	return _spawn_ordnance(
		origin,
		dir,
		secondary_projectile_speed,
		secondary_damage,
		0.0,
		secondary_armor_pierce,
		secondary_knockback,
		&"bullet",
		secondary_sfx
	)


func get_turret_yaw_rad() -> float:
	return _turret_yaw.rotation.y if (_turret_yaw != null and is_instance_valid(_turret_yaw)) else 0.0


func get_gun_pitch_rad() -> float:
	return _gun_pitch.rotation.x if (_gun_pitch != null and is_instance_valid(_gun_pitch)) else 0.0
