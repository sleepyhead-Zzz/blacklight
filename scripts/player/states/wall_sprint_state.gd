class_name WallSprintState
extends PlayerState

## Prototype 1-style omnidirectional wall-running state:
## maps WASD onto the wall plane, plants VisualRig feet perpendicular to the wall normal,
## wraps seamlessly around 90 deg outer building corners, supports rooftop downward wall-descent,
## directional wall-kick steering, ledge top-out, and smooth VisualRoot exit transitions.

var _wall_normal: Vector3 = Vector3.BACK
var _corner_wrap_active: bool = false
var _corner_wrap_elapsed: float = 0.0
var _corner_from_normal: Vector3 = Vector3.BACK
var _corner_target_normal: Vector3 = Vector3.BACK
var _corner_anchor_point: Vector3 = Vector3.ZERO
var _descent_mode: bool = false
var _descent_grace_timer: float = 0.0


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	var cfg := get_config()
	player.cancel_visual_pose_reset()
	player.set_target_fov(cfg.sprint_fov)
	player.consume_coyote_time()
	player.refresh_air_dashes()

	_corner_wrap_active = false
	_corner_wrap_elapsed = 0.0
	_descent_mode = bool(data.get("descent_entry", false))
	_descent_grace_timer = 0.28 if _descent_mode else 0.0

	if data.has("wall_normal") and data["wall_normal"] is Vector3:
		var provided: Vector3 = data["wall_normal"] as Vector3
		provided.y = 0.0
		if provided.length_squared() > 0.0001:
			_wall_normal = provided.normalized()
		else:
			_wall_normal = -player.get_body_forward()
	else:
		var wall := player.get_wall_sensor_state()
		var normal: Vector3 = wall["normal"]
		normal.y = 0.0
		if normal.length_squared() > 0.0001:
			_wall_normal = normal.normalized()
		else:
			_wall_normal = -player.get_body_forward()

	player.set_camera_offset(
		_wall_normal * cfg.wall_camera_normal_offset + Vector3.UP * cfg.wall_camera_up_offset
	)


func exit() -> void:
	_corner_wrap_active = false
	_corner_wrap_elapsed = 0.0
	_descent_mode = false
	_descent_grace_timer = 0.0
	player.set_target_fov(get_config().base_fov)
	player.set_camera_offset(Vector3.ZERO)
	player.reset_visual_pose(true)


func physics_update(delta: float) -> void:
	var cfg := get_config()

	if player.is_jump_requested():
		player.consume_jump_buffer()
		player.start_wall_reattach_cooldown()
		var kick_dir := _compute_directional_wall_kick_dir(cfg)
		var launch_vel := kick_dir * cfg.wall_jump_horizontal_speed + Vector3.UP * cfg.wall_jump_vertical_speed
		player.rotate_body_toward(kick_dir, 1.0, cfg.wall_turn_speed)
		state_machine.transition_to(&"JumpState", {"override_velocity": launch_vel})
		return

	var forward_input := Input.get_axis(&"move_backward", &"move_forward")
	var strafe_input := Input.get_axis(&"move_left", &"move_right")
	var vertical_input := forward_input
	if _descent_mode:
		if player.get_camera_forward().dot(_wall_normal) > 0.15 or _descent_grace_timer > 0.0:
			vertical_input = -forward_input
		else:
			_descent_mode = false
	var plane_input := Vector2(strafe_input * cfg.wall_strafe_speed_ratio, vertical_input)

	if not player.is_sprint_pressed() or plane_input.length_squared() < 0.01:
		state_machine.transition_to(&"FallState")
		return

	if _descent_grace_timer > 0.0:
		_descent_grace_timer = maxf(_descent_grace_timer - delta, 0.0)

	if _corner_wrap_active:
		_corner_wrap_elapsed += delta
		var wrap_dur := maxf(cfg.wall_corner_wrap_lerp_duration, 0.01)
		var wrap_t := clampf(_corner_wrap_elapsed / wrap_dur, 0.0, 1.0)
		var from_yaw := atan2(_corner_from_normal.x, _corner_from_normal.z)
		var to_yaw := atan2(_corner_target_normal.x, _corner_target_normal.z)
		var cur_yaw := lerp_angle(from_yaw, to_yaw, wrap_t)
		_wall_normal = Vector3(sin(cur_yaw), 0.0, cos(cur_yaw)).normalized()
		if wrap_t >= 1.0:
			_wall_normal = _corner_target_normal
			_corner_wrap_active = false
	else:
		var pre_wall := player.get_wall_sensor_state()
		if bool(pre_wall["any_hit"]):
			var sampled_normal: Vector3 = pre_wall["normal"]
			sampled_normal.y = 0.0
			if sampled_normal.length_squared() > 0.0001:
				_wall_normal = _wall_normal.lerp(
					sampled_normal.normalized(),
					clampf(cfg.wall_turn_speed * delta, 0.0, 1.0)
				).normalized()

	player.rotate_body_toward(-_wall_normal, delta, cfg.wall_turn_speed)
	player.set_camera_offset(
		_wall_normal * cfg.wall_camera_normal_offset + Vector3.UP * cfg.wall_camera_up_offset
	)

	var wall_right := Vector3.UP.cross(_wall_normal)
	if wall_right.length_squared() > 0.0001:
		wall_right = wall_right.normalized()
	else:
		wall_right = Vector3.RIGHT

	var move_2d := plane_input.normalized()
	var wall_move_dir := (wall_right * move_2d.x + Vector3.UP * move_2d.y).normalized()
	var stick_vel := -_wall_normal * cfg.wall_stick_speed

	if _corner_wrap_active:
		# Guide player cleanly around the 90 deg corner onto the target face standoff without drifting off.
		var target_right := Vector3.UP.cross(_corner_target_normal).normalized()
		var target_move_dir := (target_right * move_2d.x + Vector3.UP * move_2d.y).normalized()
		wall_move_dir = wall_move_dir.lerp(target_move_dir, 0.65).normalized()
		var to_face_dist: float = (player.global_position - _corner_anchor_point).dot(_corner_target_normal)
		var desired_standoff: float = 0.45
		var pull_error: float = to_face_dist - desired_standoff
		stick_vel = -_corner_target_normal * clampf(pull_error * 12.0 + cfg.wall_stick_speed, cfg.wall_stick_speed, 16.0)

	_update_perpendicular_pose(move_2d, delta)

	player.velocity = wall_move_dir * cfg.wall_climb_speed + stick_vel
	player.move_and_slide()

	if _descent_mode and _descent_grace_timer <= 0.0 and player.is_on_floor() and wall_move_dir.y < -0.1:
		state_machine.transition_to(&"SprintState")
		return

	player.wall_ray_chest.force_raycast_update()
	player.wall_ray_foot.force_raycast_update()
	var post_wall := player.get_wall_sensor_state()
	var chest_hit := bool(post_wall["chest_hit"])
	var foot_hit := bool(post_wall["foot_hit"])

	if _corner_wrap_active or _descent_grace_timer > 0.0:
		return

	if not chest_hit and foot_hit and vertical_input > 0.0:
		player.start_wall_reattach_cooldown()
		var topout_dir := -_wall_normal
		player.velocity = (topout_dir * cfg.ledge_topout_forward_speed) + (Vector3.UP * cfg.ledge_topout_up_speed)
		state_machine.transition_to(&"FallState", {"topout_dir": topout_dir})
		return

	if not chest_hit:
		var corner_info: Dictionary = _probe_outer_corner(wall_right, move_2d, cfg)
		if bool(corner_info.get("found", false)):
			_corner_from_normal = _wall_normal
			_corner_target_normal = (corner_info["normal"] as Vector3).normalized()
			_corner_anchor_point = corner_info["hit_point"] as Vector3
			_corner_wrap_elapsed = 0.0
			_corner_wrap_active = true
			return

	if not chest_hit and not foot_hit:
		if player.is_glide_toggle_requested() and player.has_glide_clearance():
			player.consume_glide_toggle()
			state_machine.transition_to(&"GlideState")
		else:
			state_machine.transition_to(&"FallState")


func _compute_directional_wall_kick_dir(cfg: PlayerMovementConfig) -> Vector3:
	var steer_dir: Vector3 = player.get_camera_relative_direction()
	if steer_dir.is_zero_approx():
		var cam_fwd: Vector3 = player.get_camera_forward()
		if cam_fwd.dot(_wall_normal) > -0.25:
			steer_dir = cam_fwd
	if steer_dir.is_zero_approx():
		return _wall_normal

	var out_dot: float = steer_dir.dot(_wall_normal)
	var tangent: Vector3 = steer_dir - _wall_normal * out_dot
	if tangent.length_squared() < 0.0025:
		return _wall_normal

	var outward_weight: float = maxf(out_dot, 0.45)
	var blended: Vector3 = _wall_normal * outward_weight + tangent * cfg.wall_kick_input_blend
	return blended.normalized() if blended.length_squared() > 0.0001 else _wall_normal


func _probe_outer_corner(wall_right: Vector3, move_2d: Vector2, cfg: PlayerMovementConfig) -> Dictionary:
	var world: World3D = player.get_world_3d()
	if world == null or world.direct_space_state == null:
		return {"found": false}

	var exclude: Array[RID] = [player.get_rid()]
	var chest_origin: Vector3 = player.global_position + Vector3(0.0, cfg.wall_ray_chest_height, 0.0)

	# Determine candidate lateral wrap directions (prioritize active strafe direction).
	var signs: Array[float] = []
	if absf(move_2d.x) > 0.08:
		signs.append(signf(move_2d.x))
	else:
		signs.append(1.0)
		signs.append(-1.0)

	# 1. Check angled corner RayCast3D nodes first if they detect a perpendicular wall face.
	for corner_ray: RayCast3D in [player.wall_ray_corner_l, player.wall_ray_corner_r]:
		if corner_ray == null:
			continue
		corner_ray.force_raycast_update()
		if corner_ray.is_colliding():
			var c_norm: Vector3 = corner_ray.get_collision_normal()
			if absf(c_norm.y) < 0.35:
				c_norm.y = 0.0
				if c_norm.length_squared() > 0.0001:
					c_norm = c_norm.normalized()
					if _wall_normal.dot(c_norm) < 0.65:
						return {
							"found": true,
							"normal": c_norm,
							"hit_point": corner_ray.get_collision_point(),
						}

	# 2. Tucked wrap-around ray past the building edge scanning inward for the 90 deg adjacent face.
	for s: float in signs:
		var lateral_dir: Vector3 = wall_right * s
		var corner_probe_start: Vector3 = chest_origin - _wall_normal * 0.95 + lateral_dir * 0.35
		# Ensure the wrap path from chest to probe start is clear (not starting inside solid geometry).
		var clear_q := PhysicsRayQueryParameters3D.create(chest_origin, corner_probe_start, 1, exclude)
		if not world.direct_space_state.intersect_ray(clear_q).is_empty():
			continue

		var corner_probe_end: Vector3 = corner_probe_start - lateral_dir * cfg.wall_corner_probe_distance
		var wrap_q := PhysicsRayQueryParameters3D.create(corner_probe_start, corner_probe_end, 1, exclude)
		var hit: Dictionary = world.direct_space_state.intersect_ray(wrap_q)
		if hit.is_empty():
			continue

		var norm_v: Variant = hit.get("normal", Vector3.ZERO)
		if not (norm_v is Vector3):
			continue
		var raw_norm: Vector3 = norm_v as Vector3
		if absf(raw_norm.y) > 0.35:
			continue
		var horiz_norm: Vector3 = Vector3(raw_norm.x, 0.0, raw_norm.z)
		if horiz_norm.length_squared() < 0.0001:
			continue
		horiz_norm = horiz_norm.normalized()
		if _wall_normal.dot(horiz_norm) < 0.65:
			return {
				"found": true,
				"normal": horiz_norm,
				"hit_point": hit.get("position", player.global_position),
			}

	return {"found": false}


func _update_perpendicular_pose(move_2d: Vector2, delta: float) -> void:
	var cfg := get_config()
	var visual_up := Vector3(0.0, 0.0, 1.0)
	var visual_fwd := Vector3(move_2d.x, move_2d.y, 0.0).normalized()
	var visual_z := -visual_fwd
	var visual_x := visual_up.cross(visual_z).normalized()
	var target_basis := Basis(visual_x, visual_up, visual_z).orthonormalized()

	var blend := clampf(cfg.wall_pose_lerp_speed * delta, 0.0, 1.0)
	player.visual_rig.basis = player.visual_rig.basis.orthonormalized().slerp(target_basis, blend)
	var target_pos := Vector3(0.0, 0.9, cfg.wall_visual_outward_offset)
	player.visual_rig.position = player.visual_rig.position.lerp(target_pos, blend)
