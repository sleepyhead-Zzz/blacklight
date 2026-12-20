class_name WallSprintState
extends PlayerState

## Prototype 1-style omnidirectional wall-running state:
## maps WASD onto the wall plane, plants VisualRig feet perpendicular to the wall normal,
## offsets camera outward/upward to prevent wall-clipping, and supports wall kick & ledge top-out.

var _wall_normal: Vector3 = Vector3.BACK


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	var cfg := get_config()
	player.set_target_fov(cfg.sprint_fov)
	player.consume_coyote_time()
	player.refresh_air_dashes()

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
	player.set_target_fov(get_config().base_fov)
	player.set_camera_offset(Vector3.ZERO)
	player.reset_visual_pose()


func physics_update(delta: float) -> void:
	var cfg := get_config()

	if player.is_jump_requested():
		player.consume_jump_buffer()
		player.start_wall_reattach_cooldown()
		var launch_vel := _wall_normal * cfg.wall_jump_horizontal_speed + Vector3.UP * cfg.wall_jump_vertical_speed
		player.rotate_body_toward(_wall_normal, 1.0, cfg.wall_turn_speed)
		state_machine.transition_to(&"JumpState", {"override_velocity": launch_vel})
		return

	var forward_input := Input.get_axis(&"move_backward", &"move_forward")
	var strafe_input := Input.get_axis(&"move_left", &"move_right")
	var plane_input := Vector2(strafe_input * cfg.wall_strafe_speed_ratio, forward_input)

	if not player.is_sprint_pressed() or plane_input.length_squared() < 0.01:
		state_machine.transition_to(&"FallState")
		return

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

	_update_perpendicular_pose(move_2d, delta)

	player.velocity = wall_move_dir * cfg.wall_climb_speed + stick_vel
	player.move_and_slide()

	player.wall_ray_chest.force_raycast_update()
	player.wall_ray_foot.force_raycast_update()
	var post_wall := player.get_wall_sensor_state()
	var chest_hit := bool(post_wall["chest_hit"])
	var foot_hit := bool(post_wall["foot_hit"])

	if not chest_hit and foot_hit and forward_input > 0.0:
		player.start_wall_reattach_cooldown()
		var topout_dir := -_wall_normal
		player.velocity = (topout_dir * cfg.ledge_topout_forward_speed) + (Vector3.UP * cfg.ledge_topout_up_speed)
		state_machine.transition_to(&"FallState", {"topout_dir": topout_dir})
		return

	if not chest_hit and not foot_hit:
		if player.is_glide_toggle_requested() and player.has_glide_clearance():
			player.consume_glide_toggle()
			state_machine.transition_to(&"GlideState")
		else:
			state_machine.transition_to(&"FallState")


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
