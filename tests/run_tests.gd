extends Node

## Zero-dependency headless automated test suite for Slice 1.1, 1.2 & 1.3 physics, FSM, EventBus, and scene contracts.

var _passed: int = 0
var _failed: int = 0
var _gym: Node3D
var _player: Player
var _observed_transitions: Array[String] = []


func _ready() -> void:
	call_deferred("_run_all_tests")


func _run_all_tests() -> void:
	print("=== Blacklight Slice 1.3 Headless Test Suite ===")

	_test_layer_names_and_config()

	var gym_scene := load("res://scenes/gym_movement.tscn") as PackedScene
	_assert(gym_scene != null, "Load gym_movement.tscn")
	if gym_scene == null:
		_finish()
		return

	_gym = gym_scene.instantiate() as Node3D
	add_child(_gym)
	_player = _gym.get_node_or_null("Player") as Player
	_assert(_player != null, "Player node exists in gym_movement.tscn")
	if _player == null:
		_finish()
		return

	_assert(GameEventBus.instance != null, "EventBus Autoload initialized")
	if GameEventBus.instance != null:
		GameEventBus.instance.player_state_changed.connect(_on_state_changed)

	# Slice 1.1 regression suite
	_test_scene_geometry_and_layers()
	await _test_ground_settlement_no_clipping()
	await _test_fsm_full_locomotion_loop()
	await _test_camera_yaw_pitch_and_hud_toggle()
	await _test_forward_wall_rays_and_no_climbing()

	# Slice 1.2 high-mobility suite
	await _test_sprint_speed_and_fov()
	await _test_charge_jump_height_and_gravity()
	await _test_wall_sprint_climb_no_clipping()
	await _test_wall_jump_and_reattach_cooldown()
	await _test_ledge_topout_onto_roof()

	# Slice 1.3 aerial mobility, Prototype 1 feel & heavy landing feedback suite
	await _test_glide_slow_descent_and_forward_motion()
	await _test_glide_mouse_follow_steering()
	await _test_air_dash_burst_limit_and_refresh()
	await _test_glide_seamless_wall_sprint()
	await _test_low_speed_and_omnidirectional_wall_run()
	await _test_heavy_landing_signal_and_low_jump_filter()

	_finish()


func _on_state_changed(previous_state: StringName, current_state: StringName) -> void:
	_observed_transitions.append("%s->%s" % [String(previous_state), String(current_state)])


func _step_physics(frames: int) -> void:
	for _i in range(frames):
		await get_tree().physics_frame


func _release_all_inputs() -> void:
	for action in [&"move_forward", &"move_backward", &"move_left", &"move_right", &"sprint", &"jump"]:
		if Input.is_action_pressed(action):
			Input.action_release(action)


func _reset_player(pos: Vector3, yaw: float = 0.0) -> void:
	_release_all_inputs()
	_player.velocity = Vector3.ZERO
	_player.global_position = pos
	_player.body_pivot.rotation = Vector3(0.0, yaw, 0.0)
	_player.reset_visual_pose()
	_player.reset_camera_offset()
	_player.camera_pivot.rotation.y = yaw
	_player.coyote_timer = 0.0
	_player.jump_buffer_timer = 0.0
	_player.wall_reattach_timer = 0.0
	_player.jump_charge_ratio = 0.0
	_player.air_dashes_remaining = _player.config.air_dash_max_charges
	_player.air_dash_cooldown_timer = 0.0
	_player.last_impact_speed = 0.0
	_player.reset_camera_shake()
	_player.camera.fov = _player.config.base_fov
	_player.set_target_fov(_player.config.base_fov)
	_player.state_machine.transition_to(&"IdleState")


func _send_action_event(action: StringName, pressed: bool) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = pressed
	Input.parse_input_event(ev)
	Input.flush_buffered_events()


func _assert(condition: bool, label: String, detail: String = "") -> void:
	if condition:
		_passed += 1
		print("[PASS] %s" % label)
	else:
		_failed += 1
		var suffix := (" -- " + detail) if not detail.is_empty() else ""
		printerr("[FAIL] %s%s" % [label, suffix])


func _test_layer_names_and_config() -> void:
	var expected_layers := {
		"layer_names/3d_physics/layer_1": "World",
		"layer_names/3d_physics/layer_2": "Player",
		"layer_names/3d_physics/layer_3": "Enemy",
		"layer_names/3d_physics/layer_4": "PlayerHitbox",
		"layer_names/3d_physics/layer_5": "EnemyHitbox",
		"layer_names/3d_physics/layer_6": "Throwable",
	}
	for key in expected_layers:
		var actual := str(ProjectSettings.get_setting(key, ""))
		_assert(
			actual == expected_layers[key],
			"Collision layer name %s == %s" % [key, expected_layers[key]],
			"got '%s'" % actual
		)

	var cfg := load("res://resources/default_player_movement.tres") as PlayerMovementConfig
	_assert(cfg != null, "Load default_player_movement.tres")
	if cfg != null:
		_assert(cfg.move_speed > 0.0 and cfg.jump_velocity > 0.0 and cfg.gravity > 0.0, "Config physics parameters are positive")
		_assert(cfg.wall_ray_length > 0.5, "Config wall ray length > 0.5m")
		_assert(
			cfg.sprint_speed > cfg.move_speed and cfg.sprint_fov > cfg.base_fov,
			"Config sprint speed and FOV exceed base values"
		)
		_assert(
			cfg.max_charge_jump_height >= 12.0 and cfg.wall_climb_speed > 10.0 and cfg.wall_reattach_cooldown > 0.0,
			"Config Slice 1.2 jump charge and wall sprint parameters valid"
		)
		_assert(
			cfg.glide_horizontal_speed > cfg.move_speed and cfg.glide_max_fall_speed > 0.0 and cfg.glide_max_fall_speed < 10.0,
			"Config Slice 1.3 glide parameters valid"
		)
		_assert(
			cfg.air_dash_speed > cfg.sprint_speed and cfg.air_dash_duration > 0.0 and cfg.air_dash_max_charges >= 1,
			"Config Slice 1.3 air dash parameters valid"
		)
		_assert(
			cfg.heavy_land_speed_threshold > 10.0 and cfg.shockwave_max_radius > 2.0 and cfg.camera_shake_decay_rate > 0.0,
			"Config Slice 1.3 heavy landing & shake parameters valid"
		)


func _test_scene_geometry_and_layers() -> void:
	var floor_body := _gym.get_node_or_null("Floor") as StaticBody3D
	_assert(floor_body != null and floor_body.collision_layer == 1, "Floor is StaticBody3D on Layer 1")
	var floor_col := floor_body.get_node_or_null("FloorCollision") as CollisionShape3D
	var floor_box := floor_col.shape as BoxShape3D if floor_col != null else null
	_assert(
		floor_box != null and is_equal_approx(floor_box.size.x, 120.0) and is_equal_approx(floor_box.size.z, 120.0),
		"Floor BoxShape3D is 120m x 120m"
	)

	var buildings_root := _gym.get_node_or_null("Buildings")
	_assert(buildings_root != null, "Buildings container exists")
	var building_count := 0
	var all_box_and_layer1 := true
	var all_heights_valid := true
	if buildings_root != null:
		for child in buildings_root.get_children():
			if child is StaticBody3D:
				building_count += 1
				var body := child as StaticBody3D
				if body.collision_layer != 1:
					all_box_and_layer1 = false
				var col := body.get_node_or_null("CollisionShape3D") as CollisionShape3D
				if col == null or not (col.shape is BoxShape3D):
					all_box_and_layer1 = false
				else:
					var h := (col.shape as BoxShape3D).size.y
					if h < 15.0 or h > 60.0:
						all_heights_valid = false

	_assert(building_count == 8, "Gym has exactly 8 buildings", "got %d" % building_count)
	_assert(all_box_and_layer1, "All 8 buildings are StaticBody3D with BoxShape3D on Layer 1")
	_assert(all_heights_valid, "All 8 buildings have height in [15m, 60m]")
	_assert(_player.collision_layer == 2 and _player.collision_mask == 1, "Player is Layer 2 colliding with Layer 1")
	_assert(_player.spring_arm.collision_mask == 1, "SpringArm3D mask is Layer 1 only")
	_assert(
		_player.wall_ray_chest.collision_mask == 1 and _player.wall_ray_foot.collision_mask == 1,
		"Dual wall RayCast3Ds mask Layer 1 only"
	)


func _test_ground_settlement_no_clipping() -> void:
	await _step_physics(25)
	_assert(_player.is_on_floor(), "Player settles on floor")
	_assert(
		absf(_player.global_position.y) < 0.05,
		"Player feet rest at y ~= 0 without floor clipping",
		"got y=%.4f" % _player.global_position.y
	)
	_assert(
		_player.state_machine.get_current_state_name() == &"IdleState",
		"Player rests in IdleState",
		"got %s" % _player.state_machine.get_current_state_name()
	)


func _test_fsm_full_locomotion_loop() -> void:
	_observed_transitions.clear()
	var start_pos := _player.global_position

	Input.action_press(&"move_forward")
	await _step_physics(12)
	_assert(
		_player.state_machine.get_current_state_name() == &"MoveState",
		"Forward input transitions to MoveState",
		"got %s" % _player.state_machine.get_current_state_name()
	)
	_assert(
		_player.global_position.z < start_pos.z - 0.5,
		"Player moves along -Z camera forward",
		"start_z=%.2f now_z=%.2f" % [start_pos.z, _player.global_position.z]
	)
	Input.action_release(&"move_forward")

	# Verify grounded deceleration returns MoveState -> IdleState without jumping
	await _step_physics(20)
	_assert(
		_player.state_machine.get_current_state_name() == &"IdleState",
		"Releasing move input decelerates back to IdleState",
		"got %s" % _player.state_machine.get_current_state_name()
	)

	# Trigger jump via InputEventAction so is_action_just_pressed fires deterministically
	_send_action_event(&"jump", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)
	await _step_physics(1)

	var saw_jump := _observed_transitions.any(func(t: String) -> bool: return t.ends_with("->JumpState"))
	_assert(saw_jump, "Jump input triggers transition to JumpState", "transitions=%s" % [str(_observed_transitions)])

	# Step until player lands back on floor
	await _step_physics(80)
	var saw_fall := _observed_transitions.any(func(t: String) -> bool: return t.ends_with("->FallState"))
	var landed_idle := _player.is_on_floor() and _player.state_machine.get_current_state_name() == &"IdleState"
	_assert(saw_fall, "Apex transitions into FallState", "transitions=%s" % [str(_observed_transitions)])
	_assert(
		landed_idle,
		"Player lands back into IdleState",
		"state=%s on_floor=%s y=%.2f" % [_player.state_machine.get_current_state_name(), str(_player.is_on_floor()), _player.global_position.y]
	)


func _test_camera_yaw_pitch_and_hud_toggle() -> void:
	# Verify camera-relative direction obeys camera yaw (90 deg yaw -> forward maps to -X)
	_player.camera_pivot.rotation.y = PI * 0.5
	Input.action_press(&"move_forward")
	var dir := _player.get_camera_relative_direction()
	Input.action_release(&"move_forward")
	_assert(dir.x < -0.95 and absf(dir.z) < 0.05, "Move direction follows rotated camera yaw", "got %s" % str(dir))
	_player.camera_pivot.rotation.y = 0.0

	# Verify camera pitch clamps to configured min/max bounds
	_player._apply_camera_look(Vector2(0.0, 99999.0))
	var min_rad := deg_to_rad(_player.config.camera_min_pitch_deg)
	var max_rad := deg_to_rad(_player.config.camera_max_pitch_deg)
	_assert(
		is_equal_approx(_player.camera_pivot.rotation.x, min_rad),
		"Camera pitch clamps at min_pitch_deg",
		"got %.4f expected %.4f" % [_player.camera_pivot.rotation.x, min_rad]
	)
	_player._apply_camera_look(Vector2(0.0, -99999.0))
	_assert(
		is_equal_approx(_player.camera_pivot.rotation.x, max_rad),
		"Camera pitch clamps at max_pitch_deg",
		"got %.4f expected %.4f" % [_player.camera_pivot.rotation.x, max_rad]
	)

	# Verify DebugHUD F3 toggle updates visibility and emits EventBus signal
	var hud := _gym.get_node_or_null("DebugHUD") as CanvasLayer
	_assert(hud != null and hud.visible, "DebugHUD is visible by default")
	if hud != null and GameEventBus.instance != null:
		var toggled_states: Array[bool] = []
		GameEventBus.instance.debug_hud_toggled.connect(func(v: bool) -> void: toggled_states.append(v))
		var f3_ev := InputEventAction.new()
		f3_ev.action = &"toggle_debug_hud"
		f3_ev.pressed = true
		hud._unhandled_input(f3_ev)
		_assert(not hud.visible and toggled_states == [false], "F3 hides DebugHUD and emits EventBus signal")
		hud._unhandled_input(f3_ev)
		_assert(hud.visible and toggled_states == [false, true], "Second F3 restores DebugHUD visibility")


func _test_forward_wall_rays_and_no_climbing() -> void:
	# Building_01_15m is at (-16, 7.5, -18) with size (12, 15, 12), so its +Z face is at z = -12.
	_reset_player(Vector3(-16.0, 0.02, -11.3), 0.0)
	_player.wall_ray_chest.force_raycast_update()
	_player.wall_ray_foot.force_raycast_update()
	await _step_physics(3)

	var wall := _player.get_wall_sensor_state()
	_assert(bool(wall["chest_hit"]) and bool(wall["foot_hit"]), "Both chest and foot wall rays hit Building_01 +Z wall", str(wall))
	var n: Vector3 = wall["normal"]
	_assert(
		is_equal_approx(n.length(), 1.0) and n.z > 0.95,
		"Wall normal points outward along +Z",
		"got %s" % str(n)
	)
	_assert(
		_player.state_machine.get_current_state_name() == &"IdleState",
		"Idle wall contact does NOT trigger WallSprintState",
		"got %s" % _player.state_machine.get_current_state_name()
	)


func _test_sprint_speed_and_fov() -> void:
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	await _step_physics(8)

	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	await _step_physics(35)

	var state_name := _player.state_machine.get_current_state_name()
	var h_speed := _player.get_horizontal_speed()
	var fov := _player.camera.fov
	_release_all_inputs()

	_assert(state_name == &"SprintState", "Forward + sprint enters SprintState", "got %s" % state_name)
	_assert(
		h_speed > _player.config.move_speed + 4.0,
		"Sprint horizontal speed significantly exceeds normal move_speed",
		"got %.2f vs move_speed=%.2f" % [h_speed, _player.config.move_speed]
	)
	_assert(
		fov > _player.config.base_fov + 2.0,
		"Sprint expands Camera3D FOV",
		"got fov=%.2f base=%.2f" % [fov, _player.config.base_fov]
	)

	await _step_physics(30)
	_assert(
		_player.camera.fov < fov,
		"Exiting sprint smoothly returns Camera3D FOV toward base_fov",
		"now=%.2f peak=%.2f" % [_player.camera.fov, fov]
	)


func _test_charge_jump_height_and_gravity() -> void:
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	await _step_physics(10)

	# 1. Short tap jump
	_send_action_event(&"jump", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)

	var tap_max_y := 0.0
	for _i in range(70):
		await get_tree().physics_frame
		tap_max_y = maxf(tap_max_y, _player.global_position.y)
		if _player.is_on_floor() and tap_max_y > 0.5:
			break

	await _step_physics(5)

	# 2. Full 0.8s charge jump
	_send_action_event(&"jump", true)
	await _step_physics(52)
	var in_charge := _player.state_machine.get_current_state_name() == &"ChargeJumpState"
	var ratio_before_release := _player.jump_charge_ratio
	_send_action_event(&"jump", false)

	var charge_max_y := 0.0
	for _i in range(150):
		await get_tree().physics_frame
		charge_max_y = maxf(charge_max_y, _player.global_position.y)
		if _player.is_on_floor() and charge_max_y > 2.0:
			break

	_assert(in_charge and ratio_before_release >= 0.95, "Holding jump charges in ChargeJumpState to full ratio", "in_charge=%s ratio=%.2f" % [str(in_charge), ratio_before_release])
	_assert(
		charge_max_y > tap_max_y + 6.0 and charge_max_y >= 12.0,
		"Full charge jump apex significantly exceeds tap jump and reaches >= 12.0m",
		"tap_max_y=%.2f charge_max_y=%.2f" % [tap_max_y, charge_max_y]
	)
	_assert(_player.is_on_floor(), "Player lands cleanly after full charge jump", "y=%.2f" % _player.global_position.y)


func _test_wall_sprint_climb_no_clipping() -> void:
	# Building_07_60m is at (38, 30, 16) with size (22, 60, 22), so its +Z face is at z = 27.0.
	_reset_player(Vector3(38.0, 0.05, 31.0), 0.0)
	await _step_physics(5)

	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")

	var entered_wall_sprint := false
	var min_z := 999.0
	for _i in range(120):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() == &"WallSprintState":
			entered_wall_sprint = true
		min_z = minf(min_z, _player.global_position.z)

	var final_y := _player.global_position.y
	_release_all_inputs()

	_assert(entered_wall_sprint, "Sprinting into 60m building enters WallSprintState")
	_assert(
		final_y > 8.0,
		"Wall sprint climbs higher than 8.0m in 120 physics frames",
		"got y=%.2f" % final_y
	)
	_assert(
		min_z >= 26.95,
		"Player does not clip into 60m building (+Z wall at z=27.0)",
		"min_z=%.3f" % min_z
	)


func _test_wall_jump_and_reattach_cooldown() -> void:
	_reset_player(Vector3(38.0, 0.05, 31.0), 0.0)
	await _step_physics(5)

	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	for _i in range(60):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() == &"WallSprintState" and _player.global_position.y > 2.5:
			break

	_assert(
		_player.state_machine.get_current_state_name() == &"WallSprintState",
		"Player enters WallSprintState before wall jump test",
		"got %s" % _player.state_machine.get_current_state_name()
	)

	_send_action_event(&"jump", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)

	var state_after_jump := _player.state_machine.get_current_state_name()
	var vel_after_jump := _player.velocity
	var cooldown_after_jump := _player.wall_reattach_timer

	var reattached_during_cooldown := false
	for _i in range(6):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() == &"WallSprintState":
			reattached_during_cooldown = true

	_release_all_inputs()

	_assert(state_after_jump == &"JumpState", "Wall jump transitions WallSprintState -> JumpState", "got %s" % state_after_jump)
	_assert(
		vel_after_jump.z > 5.0 and vel_after_jump.y > 5.0,
		"Wall jump launches away from +Z wall normal and upward",
		"vel=%s" % str(vel_after_jump)
	)
	_assert(
		cooldown_after_jump > 0.0 and not reattached_during_cooldown,
		"Wall reattach cooldown prevents immediate re-stick to same wall",
		"cd=%.3f reattached=%s" % [cooldown_after_jump, str(reattached_during_cooldown)]
	)


func _test_ledge_topout_onto_roof() -> void:
	# Building_01_15m is at (-16, 7.5, -18) with size (12, 15, 12), top y = 15.0, +Z face z = -12.0.
	_reset_player(Vector3(-16.0, 10.5, -11.3), 0.0)
	_player.velocity = Vector3(0.0, 0.0, -14.0)
	_player.wall_ray_chest.force_raycast_update()
	_player.wall_ray_foot.force_raycast_update()

	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")

	var saw_wall_sprint := false
	var saw_topout_fall := false
	for _i in range(100):
		await get_tree().physics_frame
		var st := _player.state_machine.get_current_state_name()
		if st == &"WallSprintState":
			saw_wall_sprint = true
		elif saw_wall_sprint and st == &"FallState":
			saw_topout_fall = true
		if saw_topout_fall and _player.global_position.y >= 14.8:
			_release_all_inputs()
		if saw_topout_fall and _player.is_on_floor():
			break

	_release_all_inputs()

	_assert(saw_wall_sprint and saw_topout_fall, "Wall sprint near roof triggers ledge top-out into FallState", "wall=%s topout=%s" % [str(saw_wall_sprint), str(saw_topout_fall)])
	_assert(
		_player.is_on_floor() and _player.global_position.y >= 14.5,
		"Ledge top-out lands safely on 15m roof",
		"on_floor=%s pos=%s" % [str(_player.is_on_floor()), str(_player.global_position)]
	)


func _test_glide_slow_descent_and_forward_motion() -> void:
	_reset_player(Vector3(0.0, 35.0, 20.0), 0.0)
	_player.velocity = Vector3(0.0, -10.0, -4.0)
	_player.state_machine.transition_to(&"FallState")
	await _step_physics(2)
	_player.coyote_timer = 0.0

	var start_z := _player.global_position.z
	Input.action_press(&"jump")
	Input.action_press(&"move_forward")
	await _step_physics(45)

	var state_name := _player.state_machine.get_current_state_name()
	var vy := _player.velocity.y
	var h_speed := _player.get_horizontal_speed()
	var forward_dist := start_z - _player.global_position.z
	var visual_pitch := _player.visual_rig.rotation.x
	_release_all_inputs()

	_assert(state_name == &"GlideState", "Holding jump while falling at y=35 enters GlideState", "got %s" % state_name)
	_assert(
		vy <= 0.0 and vy >= -_player.config.glide_max_fall_speed - 0.5,
		"Glide caps vertical descent within glide_min_fall_speed..glide_max_fall_speed",
		"vy=%.2f max_cap=-%.2f" % [vy, _player.config.glide_max_fall_speed]
	)
	_assert(
		forward_dist > 8.0 and h_speed >= _player.config.glide_min_speed,
		"Glide produces sustained high-speed forward flight along -Z",
		"dist=%.2f h_speed=%.2f" % [forward_dist, h_speed]
	)
	_assert(visual_pitch < -0.7, "Glide pitches VisualRig into flat horizontal dive pose", "pitch=%.3f" % visual_pitch)

	await _step_physics(3)
	_assert(
		_player.state_machine.get_current_state_name() == &"FallState",
		"Releasing jump exits GlideState back to FallState",
		"got %s" % _player.state_machine.get_current_state_name()
	)
	_assert(
		is_equal_approx(_player.visual_rig.rotation.x, 0.0),
		"Exiting GlideState resets VisualRig pitch to 0",
		"pitch=%.3f" % _player.visual_rig.rotation.x
	)


func _test_glide_mouse_follow_steering() -> void:
	_reset_player(Vector3(0.0, 35.0, 20.0), 0.0)
	_player.velocity = Vector3(0.0, -4.0, -16.0)
	_player.state_machine.transition_to(&"FallState")
	await _step_physics(2)

	Input.action_press(&"jump")
	await _step_physics(8)
	# Rotate camera 90 degrees left (+PI/2 -> looking toward -X) without pressing WASD
	_player.camera_pivot.rotation.y = PI * 0.5
	var start_x := _player.global_position.x
	await _step_physics(35)
	var end_x := _player.global_position.x
	_release_all_inputs()

	_assert(
		end_x < start_x - 3.0,
		"Glide smoothly steers toward camera look direction without requiring WASD",
		"start_x=%.2f end_x=%.2f" % [start_x, end_x]
	)


func _test_air_dash_burst_limit_and_refresh() -> void:
	_reset_player(Vector3(0.0, 35.0, 20.0), 0.0)
	_player.velocity = Vector3(0.0, -4.0, 0.0)
	_player.state_machine.transition_to(&"FallState")
	await _step_physics(2)

	var start_z := _player.global_position.z
	_send_action_event(&"sprint", true)
	await _step_physics(2)
	var entered_dash := _player.state_machine.get_current_state_name() == &"AirDashState"
	var dashes_after_first := _player.air_dashes_remaining
	var burst_speed := _player.get_horizontal_speed()
	_send_action_event(&"sprint", false)

	await _step_physics(16)
	var dash_dist := start_z - _player.global_position.z

	# Consume remaining air dash charges (Prototype 1 supports 2 charges)
	var exhausted_correctly := true
	while _player.air_dashes_remaining > 0:
		_player.air_dash_cooldown_timer = 0.0
		_send_action_event(&"sprint", true)
		await _step_physics(2)
		if _player.state_machine.get_current_state_name() != &"AirDashState":
			exhausted_correctly = false
			_send_action_event(&"sprint", false)
			break
		_send_action_event(&"sprint", false)
		await _step_physics(16)

	# Attempt an extra air dash when remaining == 0 (should be rejected)
	_player.air_dash_cooldown_timer = 0.0
	_send_action_event(&"sprint", true)
	await _step_physics(2)
	var extra_dash_blocked := _player.state_machine.get_current_state_name() != &"AirDashState"
	_send_action_event(&"sprint", false)

	_assert(entered_dash, "Pressing sprint midair enters AirDashState")
	_assert(
		burst_speed >= _player.config.air_dash_speed * 0.75 and dash_dist > 3.0,
		"AirDash produces high-speed horizontal burst displacement",
		"burst=%.2f dist=%.2f" % [burst_speed, dash_dist]
	)
	_assert(
		dashes_after_first == _player.config.air_dash_max_charges - 1 and exhausted_correctly and _player.air_dashes_remaining == 0 and extra_dash_blocked,
		"AirDash supports configured charges (2x) and blocks extra midair dash once exhausted",
		"after_first=%d remaining=%d blocked=%s" % [dashes_after_first, _player.air_dashes_remaining, str(extra_dash_blocked)]
	)

	# Verify refresh on entering WallSprintState
	_player.global_position = Vector3(38.0, 15.0, 29.0)
	_player.velocity = Vector3(0.0, 0.0, -14.0)
	_player.body_pivot.rotation = Vector3.ZERO
	_player.camera_pivot.rotation.y = 0.0
	_player.state_machine.transition_to(&"FallState")
	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	for _i in range(40):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() == &"WallSprintState":
			break
	var refreshed_on_wall := (
		_player.state_machine.get_current_state_name() == &"WallSprintState"
		and _player.air_dashes_remaining == _player.config.air_dash_max_charges
	)
	_release_all_inputs()
	_assert(refreshed_on_wall, "Entering WallSprintState refreshes air_dashes_remaining", "state=%s dashes=%d" % [_player.state_machine.get_current_state_name(), _player.air_dashes_remaining])

	# Verify refresh on landing on floor
	_player.consume_air_dash()
	_player.global_position = Vector3(0.0, 3.0, 0.0)
	_player.velocity = Vector3(0.0, -6.0, 0.0)
	_player.state_machine.transition_to(&"FallState")
	for _i in range(60):
		await get_tree().physics_frame
		if _player.is_on_floor():
			break
	_assert(
		_player.is_on_floor() and _player.air_dashes_remaining == _player.config.air_dash_max_charges,
		"Landing on floor refreshes air_dashes_remaining",
		"on_floor=%s dashes=%d" % [str(_player.is_on_floor()), _player.air_dashes_remaining]
	)


func _test_glide_seamless_wall_sprint() -> void:
	# Building_07_60m +Z face is at z = 27.0, height = 60m. Start gliding at y = 35.0, z = 34.0 toward -Z.
	_reset_player(Vector3(38.0, 35.0, 34.0), 0.0)
	_player.velocity = Vector3(0.0, -4.0, -12.0)
	_player.state_machine.transition_to(&"FallState")
	_observed_transitions.clear()

	# Hold W + Shift + Space (Prototype parkour+glide hold) so AirDash does not fire via just_pressed once held
	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	Input.action_press(&"jump")

	var saw_glide := false
	var saw_glide_to_wall := false
	for _i in range(80):
		await get_tree().physics_frame
		var st := _player.state_machine.get_current_state_name()
		if st == &"GlideState":
			saw_glide = true
		if _observed_transitions.has("GlideState->WallSprintState"):
			saw_glide_to_wall = true
			break

	_release_all_inputs()

	_assert(saw_glide, "High-altitude glide toward 60m building enters GlideState")
	_assert(
		saw_glide_to_wall,
		"Gliding face-on into 60m building seamlessly transitions GlideState -> WallSprintState",
		"transitions=%s" % [str(_observed_transitions)]
	)


func _test_low_speed_and_omnidirectional_wall_run() -> void:
	# Stand right in front of Building_07_60m (+Z face at z=27.0) with zero initial speed
	_reset_player(Vector3(35.0, 0.05, 27.6), 0.0)
	await _step_physics(4)

	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	await _step_physics(15)

	var entered_from_standstill := _player.state_machine.get_current_state_name() == &"WallSprintState"
	var cam_offset_z := _player.camera_pivot.position.z
	var visual_up_z := _player.visual_rig.basis.y.z

	# Switch to pure horizontal wall run along +X (right across the 60m facade)
	Input.action_release(&"move_forward")
	Input.action_press(&"move_right")
	var start_x := _player.global_position.x
	var start_y := _player.global_position.y
	await _step_physics(25)
	var end_x := _player.global_position.x
	var end_y := _player.global_position.y
	var still_on_wall := _player.state_machine.get_current_state_name() == &"WallSprintState"
	_release_all_inputs()

	_assert(entered_from_standstill, "Holding W+Shift from standstill near wall snaps directly into WallSprintState")
	_assert(
		visual_up_z > 0.7 and cam_offset_z > 0.5,
		"WallSprint aligns VisualRig perpendicular to wall normal and offsets camera outward",
		"visual_up_z=%.2f cam_offset_z=%.2f" % [visual_up_z, cam_offset_z]
	)
	_assert(
		still_on_wall and (end_x - start_x) > 3.5 and absf(end_y - start_y) < 1.0,
		"WallSprint supports pure horizontal wall running along +X without forced vertical climb",
		"dx=%.2f dy=%.2f state=%s" % [end_x - start_x, end_y - start_y, _player.state_machine.get_current_state_name()]
	)


func _test_heavy_landing_signal_and_low_jump_filter() -> void:
	var heavy_events: Array[Dictionary] = []
	var shake_events: Array[float] = []
	var on_heavy := func(world_pos: Vector3, impact_ratio: float) -> void:
		heavy_events.append({"pos": world_pos, "ratio": impact_ratio})
	var on_shake := func(trauma: float) -> void:
		shake_events.append(trauma)

	GameEventBus.instance.player_heavy_landed.connect(on_heavy)
	GameEventBus.instance.camera_shake_requested.connect(on_shake)

	# 1. Free-fall drop from y = 35.0 must emit heavy landing + camera shake and spawn shockwave
	_reset_player(Vector3(0.0, 35.0, 0.0), 0.0)
	_player.state_machine.transition_to(&"FallState")
	for _i in range(180):
		await get_tree().physics_frame
		if _player.is_on_floor():
			break

	var vfx_spawner := _gym.get_node_or_null("VfxSpawner")
	var spawned_shockwave := vfx_spawner != null and vfx_spawner.get_child_count() > 0

	_assert(
		heavy_events.size() == 1 and float(heavy_events[0]["ratio"]) > 0.0,
		"Free fall from y=35 emits EventBus.player_heavy_landed with impact_ratio > 0",
		"events=%s last_impact=%.2f" % [str(heavy_events), _player.last_impact_speed]
	)
	_assert(
		shake_events.size() == 1 and shake_events[0] > 0.0,
		"Heavy landing emits EventBus.camera_shake_requested with positive trauma",
		"shakes=%s" % [str(shake_events)]
	)
	_assert(spawned_shockwave, "VfxSpawner instantiates LandingShockwave on heavy landing")

	# 2. Normal low tap jump landing must NOT trigger heavy landing
	heavy_events.clear()
	shake_events.clear()
	await _step_physics(5)
	_send_action_event(&"jump", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)
	for _i in range(90):
		await get_tree().physics_frame
		if _player.is_on_floor() and _player.state_machine.get_current_state_name() == &"IdleState":
			break

	_assert(
		heavy_events.is_empty() and shake_events.is_empty(),
		"Normal low tap jump landing does NOT trigger heavy landing or camera shake",
		"heavy=%d shake=%d last_impact=%.2f" % [heavy_events.size(), shake_events.size(), _player.last_impact_speed]
	)

	GameEventBus.instance.player_heavy_landed.disconnect(on_heavy)
	GameEventBus.instance.camera_shake_requested.disconnect(on_shake)


func _finish() -> void:
	_release_all_inputs()
	print("=== Test Summary: %d passed, %d failed ===" % [_passed, _failed])
	if _failed > 0 or _passed == 0:
		get_tree().quit(1)
	else:
		get_tree().quit(0)
