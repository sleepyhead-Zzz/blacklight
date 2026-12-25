extends Node

## Modular headless test orchestrator:
## Runs all 125 Slice 1.1–1.6 baseline assertions plus auto-discovered suites in res://tests/suites/test_*.gd.
## Optional CLI filter: `--suite=<substring>` (e.g. `--suite=baseline`, `--suite=foundation_contracts`).

var _passed: int = 0
var _failed: int = 0
var _gym: Node3D
var _player: Player
var _observed_transitions: Array[String] = []
var _suite_filter: String = ""


func _ready() -> void:
	_suite_filter = _parse_suite_filter()
	call_deferred("_run_all_tests")


func _parse_suite_filter() -> String:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg: String in all_args:
		if arg.begins_with("--suite="):
			return arg.substr("--suite=".length()).strip_edges().to_lower()
	return ""


func _matches_filter(target_name: String) -> bool:
	if _suite_filter.is_empty():
		return true
	return target_name.to_lower().contains(_suite_filter)


func _run_all_tests() -> void:
	print("=== Blacklight Prototype Remake Headless Test Suite ===")

	if _matches_filter("baseline") or _matches_filter("locomotion"):
		await _run_baseline_suite()

	await _run_modular_suites()
	_finish()


func _run_baseline_suite() -> void:
	_test_layer_names_and_config()

	var gym_scene := load("res://scenes/gym_movement.tscn") as PackedScene
	_assert(gym_scene != null, "Load gym_movement.tscn")
	if gym_scene == null:
		return

	_gym = gym_scene.instantiate() as Node3D
	add_child(_gym)
	_player = _gym.get_node_or_null("Player") as Player
	_assert(_player != null, "Player node exists in gym_movement.tscn")
	if _player == null:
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

	# Slice 1.4 anti-motion-sickness, visual swap slot & procedural audio suite
	_test_slice14_visual_root_and_building_collision_contract()
	await _test_slice14_fov_limits_zero_roll_and_comfort_mode()
	await _test_slice14_spring_arm_damping_and_biomass_trail()
	await _test_slice14_procedural_audio_headless_safety()

	# Slice 1.5 next-gen dusk Manhattan visual remaster contract suite
	_test_slice15_rigged_hero_skyline_and_shockwave()

	# Slice 1.6 daylight Manhattan vertical slice & DropinAssetLoader contract suite
	await _test_slice16_manhattan_dropin_and_daylight_contracts()


func _run_modular_suites() -> void:
	var suites_dir: String = "res://tests/suites"
	if not DirAccess.dir_exists_absolute(suites_dir):
		return
	var dir: DirAccess = DirAccess.open(suites_dir)
	if dir == null:
		return

	var suite_paths: Array[String] = []
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and entry.begins_with("test_") and entry.ends_with(".gd"):
			suite_paths.append("%s/%s" % [suites_dir, entry])
		entry = dir.get_next()
	dir.list_dir_end()
	suite_paths.sort()

	for script_path: String in suite_paths:
		var basename: String = script_path.get_file().get_basename()
		if not _suite_filter.is_empty() and not _matches_filter(basename):
			continue
		var script_res: Resource = ResourceLoader.load(script_path)
		var gd_script: GDScript = script_res as GDScript
		if gd_script == null or not gd_script.can_instantiate():
			_assert(false, "Load modular test suite %s" % script_path)
			continue
		var suite_inst: Variant = gd_script.new()
		if not (suite_inst is TestSuiteBase):
			_assert(false, "Suite %s extends TestSuiteBase" % script_path)
			if suite_inst is Object and not (suite_inst is RefCounted):
				(suite_inst as Object).free()
			continue
		var suite: TestSuiteBase = suite_inst as TestSuiteBase
		suite.name = basename
		print("--- Running Suite: %s ---" % suite.suite_name())
		add_child(suite)
		await suite.run_suite()
		_passed += suite.passed
		_failed += suite.failed
		suite.release_all_inputs()
		remove_child(suite)
		suite.free()
		await get_tree().process_frame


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
	_player.consume_glide_toggle()
	_player.wall_reattach_timer = 0.0
	_player.jump_charge_ratio = 0.0
	_player.air_dashes_remaining = _player.config.air_dash_max_charges
	_player.air_dash_cooldown_timer = 0.0
	_player.last_impact_speed = 0.0
	_player.set_comfort_mode(false)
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
	_send_action_event(&"jump", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)
	Input.action_press(&"move_forward")
	await _step_physics(45)

	var state_name := _player.state_machine.get_current_state_name()
	var vy := _player.velocity.y
	var h_speed := _player.get_horizontal_speed()
	var forward_dist := start_z - _player.global_position.z
	var visual_pitch := _player.visual_rig.rotation.x
	_release_all_inputs()

	_assert(state_name == &"GlideState", "Single jump tap while falling at y=35 toggles into GlideState and stays gliding after release", "got %s" % state_name)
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

	# Second tap cancels GlideState back to FallState
	_send_action_event(&"jump", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)
	await _step_physics(1)
	_assert(
		_player.state_machine.get_current_state_name() == &"FallState",
		"Tapping jump a second time exits GlideState back to FallState",
		"got %s" % _player.state_machine.get_current_state_name()
	)
	_assert(
		is_equal_approx(_player.visual_rig.rotation.x, 0.0),
		"Exiting GlideState resets VisualRig pitch to 0",
		"pitch=%.3f" % _player.visual_rig.rotation.x
	)

	# Ascending JumpState tap toggles into GlideState cleanly
	_reset_player(Vector3(0.0, 35.0, 20.0), 0.0)
	_player.velocity = Vector3(0.0, 8.0, -8.0)
	_player.state_machine.transition_to(&"JumpState", {"override_velocity": Vector3(0.0, 8.0, -8.0)})
	await _step_physics(2)
	_send_action_event(&"jump", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)
	await _step_physics(4)
	_assert(
		_player.state_machine.get_current_state_name() == &"GlideState",
		"Single jump tap while ascending in JumpState toggles into GlideState",
		"got %s vy=%.2f" % [_player.state_machine.get_current_state_name(), _player.velocity.y]
	)

	# AirDash chained from GlideState resumes GlideState automatically when dash finishes
	_send_action_event(&"sprint", true)
	await _step_physics(2)
	var entered_dash_from_glide := _player.state_machine.get_current_state_name() == &"AirDashState"
	_send_action_event(&"sprint", false)
	await _step_physics(18)
	_assert(
		entered_dash_from_glide and _player.state_machine.get_current_state_name() == &"GlideState",
		"AirDash chained from GlideState resumes GlideState automatically after dash ends",
		"entered_dash=%s end_state=%s" % [str(entered_dash_from_glide), _player.state_machine.get_current_state_name()]
	)

	# Same-frame Space + Shift from GlideState cancels glide resume instead of trapping back in GlideState
	_player.air_dash_cooldown_timer = 0.0
	_player.refresh_air_dashes()
	_send_action_event(&"jump", true)
	_send_action_event(&"sprint", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)
	_send_action_event(&"sprint", false)
	await _step_physics(18)
	_assert(
		_player.state_machine.get_current_state_name() == &"FallState",
		"Same-frame Space+Shift from GlideState honors toggle-off and exits dash into FallState",
		"got %s" % _player.state_machine.get_current_state_name()
	)

	# WallSprint exit off wall edge while holding Space does NOT trap player in toggle GlideState
	_reset_player(Vector3(38.0, 20.0, 27.6), 0.0)
	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	Input.action_press(&"jump")
	await _step_physics(2)
	_player.consume_glide_toggle()
	_player.state_machine.transition_to(&"WallSprintState")
	await _step_physics(1)
	_player.global_position = Vector3(60.0, 25.0, 27.6)
	await _step_physics(2)
	var wall_edge_state := _player.state_machine.get_current_state_name()
	_release_all_inputs()
	_assert(
		wall_edge_state == &"FallState",
		"Exiting WallSprintState edge with Space held falls cleanly without trapping in GlideState",
		"got %s" % wall_edge_state
	)

	# ChargeJump from floor -> rapid tap Space inside 0.12s coyote window once clear enters GlideState
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	await _step_physics(6)
	_send_action_event(&"jump", true)
	await _step_physics(52)
	_send_action_event(&"jump", false)
	await _step_physics(6)
	_send_action_event(&"jump", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)
	await _step_physics(2)
	_assert(
		_player.state_machine.get_current_state_name() == &"GlideState",
		"Tapping Space within 0.12s of a full ground ChargeJump enters GlideState (no stale coyote block)",
		"got %s y=%.2f" % [_player.state_machine.get_current_state_name(), _player.global_position.y]
	)


func _test_glide_mouse_follow_steering() -> void:
	_reset_player(Vector3(0.0, 35.0, 20.0), 0.0)
	_player.velocity = Vector3(0.0, -4.0, -16.0)
	_player.state_machine.transition_to(&"FallState")
	await _step_physics(2)

	_send_action_event(&"jump", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)
	await _step_physics(6)
	# Rotate camera 90 degrees left (+PI/2 -> looking toward -X) without pressing WASD or holding Space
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
	await _step_physics(2)
	_player.coyote_timer = 0.0
	_observed_transitions.clear()

	# Hold W + Shift and tap Space once to toggle into glide toward 60m building
	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	_send_action_event(&"jump", true)
	await _step_physics(1)
	_send_action_event(&"jump", false)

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


func _subtree_has_collider(node: Node) -> bool:
	for child in node.get_children():
		if child is CollisionShape3D or child is CollisionObject3D:
			return true
		if _subtree_has_collider(child):
			return true
	return false


func _test_slice14_visual_root_and_building_collision_contract() -> void:
	# 1. Verify VisualRoot swap slot exists under BodyPivot and contains zero physics colliders.
	var visual_root := _player.get_node_or_null("BodyPivot/VisualRoot")
	_assert(visual_root != null, "Slice 1.4: Player BodyPivot/VisualRoot node exists")
	_assert(
		visual_root != null and not _subtree_has_collider(visual_root),
		"Slice 1.4: VisualRoot subtree contains zero CollisionShape3D or CollisionObject3D"
	)

	# 2. Verify all 8 buildings preserve BoxShape3D, height in [15, 60], layer 1, and rooftop props add zero colliders.
	var buildings_root := _gym.get_node_or_null("Buildings")
	var valid_buildings := 0
	var rooftops_collider_free := true
	if buildings_root != null:
		for child in buildings_root.get_children():
			if child is StaticBody3D:
				var body := child as StaticBody3D
				var col := body.get_node_or_null("CollisionShape3D") as CollisionShape3D
				var mesh_node := body.get_node_or_null("MeshInstance3D")
				if body.collision_layer == 1 and col != null and col.shape is BoxShape3D:
					var h := (col.shape as BoxShape3D).size.y
					if h >= 15.0 and h <= 60.0:
						valid_buildings += 1
				if mesh_node != null and _subtree_has_collider(mesh_node):
					rooftops_collider_free = false

	_assert(
		valid_buildings == 8 and rooftops_collider_free,
		"Slice 1.4: All 8 buildings keep BoxShape3D [15,60] Layer 1 and visual rooftops are collider-free",
		"valid=%d rooftops_clean=%s" % [valid_buildings, str(rooftops_collider_free)]
	)

	# 3. Verify always-on center anchor dot remains visible even when F3 hides DebugHUD.
	var reticle := _gym.get_node_or_null("ComfortReticle") as CanvasLayer
	var hud := _gym.get_node_or_null("DebugHUD") as CanvasLayer
	_assert(reticle != null and reticle.visible, "Slice 1.4: ComfortReticle center anchor is visible by default")
	if reticle != null and hud != null:
		var f3_ev := InputEventAction.new()
		f3_ev.action = &"toggle_debug_hud"
		f3_ev.pressed = true
		hud._unhandled_input(f3_ev)
		var dot_visible_while_hud_hidden := (not hud.visible) and reticle.visible
		hud._unhandled_input(f3_ev)
		_assert(
			dot_visible_while_hud_hidden,
			"Slice 1.4: Center anti-motion-sickness dot remains visible when F3 hides DebugHUD"
		)

	# 4. Verify DebugHUD immediately updates COMFORT [F4] text on EventBus.comfort_mode_toggled
	if hud != null and GameEventBus.instance != null:
		var metrics_label := hud.get_node_or_null("RootPanel/Margin/VBox/MetricsLabel") as Label
		GameEventBus.instance.comfort_mode_toggled.emit(true)
		var text_on := metrics_label.text if metrics_label != null else ""
		GameEventBus.instance.comfort_mode_toggled.emit(false)
		var text_off := metrics_label.text if metrics_label != null else ""
		_assert(
			text_on.contains("COMFORT [F4] : ON") and text_off.contains("COMFORT [F4] : OFF"),
			"Slice 1.4: DebugHUD immediately reflects COMFORT [F4] ON/OFF on EventBus signal",
			"on_has=%s off_has=%s" % [str(text_on.contains("COMFORT [F4] : ON")), str(text_off.contains("COMFORT [F4] : OFF"))]
		)


func _test_slice14_fov_limits_zero_roll_and_comfort_mode() -> void:
	var cfg := _player.config
	var sprint_delta_cfg := cfg.sprint_fov - cfg.base_fov
	_assert(
		sprint_delta_cfg > 0.0 and sprint_delta_cfg <= 5.05 and cfg.glide_fov_offset <= 3.05 and cfg.air_dash_fov_offset <= 4.05,
		"Slice 1.4: Config dynamic FOV offsets stay within gentle anti-motion-sickness caps",
		"sprint=+%.2f glide=+%.2f dash=+%.2f" % [sprint_delta_cfg, cfg.glide_fov_offset, cfg.air_dash_fov_offset]
	)

	# 1. Sprint FOV stays within configured cap
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	await _step_physics(6)
	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	var max_sprint_fov := cfg.base_fov
	for _i in range(45):
		await get_tree().physics_frame
		max_sprint_fov = maxf(max_sprint_fov, _player.camera.fov)
	_release_all_inputs()
	_assert(
		max_sprint_fov <= cfg.base_fov + 5.05,
		"Slice 1.4: SprintState FOV never exceeds base_fov + 5.0",
		"max_fov=%.2f base=%.2f" % [max_sprint_fov, cfg.base_fov]
	)

	# 2. Glide FOV stays within configured cap and camera Roll stays strictly 0 while banking
	_reset_player(Vector3(0.0, 35.0, 20.0), 0.0)
	_player.velocity = Vector3(0.0, -5.0, -14.0)
	_player.state_machine.transition_to(&"FallState")
	await _step_physics(2)
	_send_action_event(&"jump", true)
	await _step_physics(2)
	_send_action_event(&"jump", false)
	Input.action_press(&"move_forward")
	var max_glide_fov := cfg.base_fov
	var max_glide_cam_roll := 0.0
	for i in range(40):
		if i == 10:
			_player.camera_pivot.rotation.y = 0.65
		await get_tree().physics_frame
		max_glide_fov = maxf(max_glide_fov, _player.camera.fov)
		max_glide_cam_roll = maxf(max_glide_cam_roll, maxf(absf(_player.camera.rotation.z), absf(_player.camera_pivot.rotation.z)))
	_release_all_inputs()
	_assert(
		max_glide_fov <= cfg.base_fov + 3.05,
		"Slice 1.4: GlideState FOV never exceeds base_fov + 3.0",
		"max_fov=%.2f base=%.2f" % [max_glide_fov, cfg.base_fov]
	)
	_assert(
		max_glide_cam_roll < 0.001,
		"Slice 1.4: Camera roll remains strictly 0 during banked GlideState",
		"max_roll=%.5f" % max_glide_cam_roll
	)

	# 3. WallSprint camera Roll stays strictly 0
	_reset_player(Vector3(38.0, 0.05, 31.0), 0.0)
	await _step_physics(4)
	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	var max_wall_cam_roll := 0.0
	for _i in range(45):
		await get_tree().physics_frame
		max_wall_cam_roll = maxf(max_wall_cam_roll, maxf(absf(_player.camera.rotation.z), absf(_player.camera_pivot.rotation.z)))
	_release_all_inputs()
	_assert(
		max_wall_cam_roll < 0.001,
		"Slice 1.4: Camera roll remains strictly 0 during WallSprintState",
		"max_roll=%.5f" % max_wall_cam_roll
	)

	# 3b. AirDash runtime FOV stays within configured cap
	_reset_player(Vector3(0.0, 35.0, 20.0), 0.0)
	_player.velocity = Vector3(0.0, -4.0, 0.0)
	_player.state_machine.transition_to(&"FallState")
	await _step_physics(2)
	_send_action_event(&"sprint", true)
	var max_dash_fov := cfg.base_fov
	for _i in range(14):
		await get_tree().physics_frame
		max_dash_fov = maxf(max_dash_fov, _player.camera.fov)
	_send_action_event(&"sprint", false)
	_assert(
		max_dash_fov <= cfg.base_fov + 4.05,
		"Slice 1.4: AirDashState FOV never exceeds base_fov + 4.0",
		"max_fov=%.2f base=%.2f" % [max_dash_fov, cfg.base_fov]
	)

	# 4. F4 Comfort Mode toggle emits EventBus signal, locks Sprint FOV to base_fov, and cuts shake trauma by 70%
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	await _step_physics(5)
	var comfort_events: Array[bool] = []
	var on_comfort := func(enabled: bool) -> void:
		comfort_events.append(enabled)
	GameEventBus.instance.comfort_mode_toggled.connect(on_comfort)

	var f4_ev := InputEventAction.new()
	f4_ev.action = &"toggle_comfort_mode"
	f4_ev.pressed = true
	_player._unhandled_input(f4_ev)

	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")
	var max_comfort_fov_delta := 0.0
	for _i in range(35):
		await get_tree().physics_frame
		max_comfort_fov_delta = maxf(max_comfort_fov_delta, absf(_player.camera.fov - cfg.base_fov))
	_release_all_inputs()

	# Verify heavy landing shake trauma attenuation in comfort mode (70% reduction -> 0.3x)
	_player.reset_camera_shake()
	GameEventBus.instance.camera_shake_requested.emit(1.0)
	var comfort_trauma: float = _player._camera_trauma
	await _step_physics(3)
	var shake_roll := absf(_player.camera.rotation.z)

	# Toggle F4 again to turn Comfort Mode off
	_player._unhandled_input(f4_ev)
	GameEventBus.instance.comfort_mode_toggled.disconnect(on_comfort)

	_assert(
		comfort_events == [true, false],
		"Slice 1.4: F4 toggle_comfort_mode emits EventBus.comfort_mode_toggled [true, false]",
		"events=%s" % str(comfort_events)
	)
	_assert(
		max_comfort_fov_delta < 0.05,
		"Slice 1.4: Comfort Mode locks SprintState FOV strictly to base_fov",
		"max_delta=%.4f" % max_comfort_fov_delta
	)
	_assert(
		is_equal_approx(comfort_trauma, cfg.comfort_mode_shake_multiplier) and shake_roll < 0.001,
		"Slice 1.4: Comfort Mode scales trauma by 0.3x (70% cut) and keeps camera roll at 0",
		"trauma=%.3f roll=%.5f" % [comfort_trauma, shake_roll]
	)


func _test_slice14_spring_arm_damping_and_biomass_trail() -> void:
	# 1. Verify BiomassTrail uses identity world transform (zero double-transform offset) and gates emission by state
	var trail := _player.get_node_or_null("BodyPivot/VisualRoot/BiomassTrail") as BiomassTrail
	_assert(
		trail != null and trail.global_transform.is_equal_approx(Transform3D.IDENTITY),
		"Slice 1.4: BiomassTrail top_level global_transform is IDENTITY (no spawn offset)",
		"got %s" % (str(trail.global_transform) if trail != null else "null")
	)

	if trail != null:
		_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
		trail.clear_trail()
		await _step_physics(5)
		var idle_points := trail._points.size()
		Input.action_press(&"move_forward")
		Input.action_press(&"sprint")
		await _step_physics(25)
		var sprint_points := trail._points.size()
		var last_pt_y := float((trail._points[sprint_points - 1]["pos"] as Vector3).y) if sprint_points > 0 else -99.0
		_release_all_inputs()
		_assert(
			idle_points == 0 and sprint_points >= 2 and absf(last_pt_y - _player.visual_root.global_position.y) < 0.6,
			"Slice 1.4: BiomassTrail stays hidden at idle and emits world-space ribbon points near VisualRoot while sprinting",
			"idle=%d sprint=%d pt_y=%.2f root_y=%.2f" % [idle_points, sprint_points, last_pt_y, _player.visual_root.global_position.y]
		)

	# 2. Verify SpringArm3D close-wall collision (including hit_len == 0.0) pulls Camera3D in front of wall instead of snapping to 5m
	# Building_01_15m +Z face is at z = -12.0; place player at z = -11.75 facing +Z (yaw = PI) so camera +Z casts directly into -Z wall (~0.25m away).
	_reset_player(Vector3(-16.0, 0.05, -11.75), PI)
	await _step_physics(25)
	_assert(
		_player.camera.position.z < 1.0,
		"Slice 1.4: SpringArm3D close-wall collision pulls Camera3D cleanly in front of wall (no 5m snap)",
		"cam_z=%.3f hit_len=%.3f" % [_player.camera.position.z, _player.spring_arm.get_hit_length()]
	)


func _test_slice14_procedural_audio_headless_safety() -> void:
	var audio_node := _gym.get_node_or_null("ProceduralAudio") as ProceduralAudio
	_assert(
		audio_node != null and audio_node.is_initialized,
		"Slice 1.4: ProceduralAudio initializes cleanly under headless mode"
	)
	if audio_node != null and GameEventBus.instance != null:
		# Verify wind loop WAV seamless boundary continuity & speed modulation
		var wind_player := audio_node.get_node_or_null("WindLoopPlayer") as AudioStreamPlayer
		var wind_wav := wind_player.stream as AudioStreamWAV if wind_player != null else null
		var loop_clean := false
		if wind_wav != null and wind_wav.data.size() >= 4:
			var sample_count := wind_wav.data.size() / 2
			var s0 := wind_wav.data.decode_s16(0) / 32767.0
			var s_last := wind_wav.data.decode_s16((sample_count - 1) * 2) / 32767.0
			loop_clean = wind_wav.loop_end == sample_count and absf(s0 - s_last) < 0.08
		_assert(
			loop_clean,
			"Slice 1.4: Procedural wind AudioStreamWAV loop boundary is continuous without click jump"
		)

		var before_land := audio_node.heavy_land_play_count
		var before_dash := audio_node.air_dash_play_count
		# Drive real high-speed sprint so Player telemetry ramps wind volume & pitch end-to-end
		_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
		await _step_physics(4)
		Input.action_press(&"move_forward")
		Input.action_press(&"sprint")
		await _step_physics(30)
		var wind_active := wind_player != null and wind_player.volume_db > -60.0 and wind_player.pitch_scale > audio_node.wind_min_pitch
		var sprint_wind_db := wind_player.volume_db if wind_player != null else -80.0
		var sprint_wind_pitch := wind_player.pitch_scale if wind_player != null else 0.0
		_release_all_inputs()
		GameEventBus.instance.player_heavy_landed.emit(Vector3.ZERO, 0.8)
		GameEventBus.instance.player_state_changed.emit(&"FallState", &"AirDashState")
		await _step_physics(2)
		_assert(
			wind_active and audio_node.heavy_land_play_count == before_land + 1 and audio_node.air_dash_play_count == before_dash + 1,
			"Slice 1.4: ProceduralAudio modulates wind with speed and handles heavy_land + AirDash cleanly",
			"wind_db=%.1f pitch=%.2f land=%d->%d dash=%d->%d" % [
				sprint_wind_db,
				sprint_wind_pitch,
				before_land,
				audio_node.heavy_land_play_count,
				before_dash,
				audio_node.air_dash_play_count,
			]
		)


func _find_first_by_type(root: Node, target_type: Variant) -> Node:
	if is_instance_of(root, target_type):
		return root
	for child in root.get_children():
		var found := _find_first_by_type(child, target_type)
		if found != null:
			return found
	return null


func _test_slice15_rigged_hero_skyline_and_shockwave() -> void:
	# 1. Rigged humanoid under ModelSlot with Skeleton3D (>=20 bones) and AnimationPlayer, still zero colliders.
	var model_slot := _player.get_node_or_null("BodyPivot/VisualRoot/ModelSlot")
	var skel := _find_first_by_type(model_slot, Skeleton3D) as Skeleton3D if model_slot != null else null
	var anim_p := _find_first_by_type(model_slot, AnimationPlayer) as AnimationPlayer if model_slot != null else null
	_assert(
		skel != null and skel.get_bone_count() >= 20 and anim_p != null,
		"Slice 1.5: Protagonist ModelSlot hosts rigged Skeleton3D (>=20 bones) and AnimationPlayer",
		"bones=%d anim=%s" % [skel.get_bone_count() if skel != null else 0, str(anim_p != null)]
	)
	_assert(
		not _subtree_has_collider(model_slot),
		"Slice 1.5: Rigged ModelSlot subtree contains zero colliders"
	)

	# 2. EnvironmentDress hosts StreetProps + DistantSkyline MultiMesh (>=40 towers) with zero colliders.
	var env_dress := _gym.get_node_or_null("EnvironmentDress")
	var skyline := env_dress.get_node_or_null("DistantSkyline") as MultiMeshInstance3D if env_dress != null else null
	var street_props := env_dress.get_node_or_null("StreetProps") if env_dress != null else null
	_assert(
		env_dress != null and street_props != null and skyline != null and skyline.multimesh != null and skyline.multimesh.instance_count >= 40,
		"Slice 1.5: EnvironmentDress hosts StreetProps and DistantSkyline (>=40 towers)",
		"count=%d" % (skyline.multimesh.instance_count if (skyline != null and skyline.multimesh != null) else 0)
	)
	_assert(
		env_dress != null and not _subtree_has_collider(env_dress),
		"Slice 1.5: EnvironmentDress subtree contains zero colliders"
	)

	# 3. LandingShockwave scene contains 5-layer nodes, updates CraterDecal.size once in setup(),
	#    attenuates ImpactFlash in Comfort Mode, triggers burst exactly once, and hides rings after completion.
	var shock_scene := load("res://scenes/vfx/landing_shockwave.tscn") as PackedScene
	var shock_inst := shock_scene.instantiate() as LandingShockwave if shock_scene != null else null
	if shock_inst != null:
		add_child(shock_inst)
		var decal := shock_inst.get_node_or_null("CraterDecal") as Decal
		var spikes := shock_inst.get_node_or_null("BiomassSpikes")
		var flash := shock_inst.get_node_or_null("ImpactFlash") as OmniLight3D
		var outer_r := shock_inst.get_node_or_null("OuterRing") as MeshInstance3D
		var spike_count := spikes.get_child_count() if spikes != null else 0
		_assert(
			decal != null and spikes != null and flash != null and spike_count >= 8 and decal.cull_mask == 2,
			"Slice 1.5: LandingShockwave contains CraterDecal (cull_mask=2), BiomassSpikes (>=8), and ImpactFlash",
			"decal=%s mask=%d spikes=%d flash=%s" % [str(decal != null), decal.cull_mask if decal != null else -1, spike_count, str(flash != null)]
		)

		shock_inst.setup(10.0, 0.4, 1.0, 0.3)
		var expected_decal := 10.0 * 1.08 * 1.45
		var flash_comfort := flash.light_energy if flash != null else -1.0
		shock_inst._on_comfort_mode_toggled(false)
		var flash_normal := flash.light_energy if flash != null else -1.0
		var burst_once := shock_inst._burst_count == 1
		shock_inst._apply_progress(1.0)
		var ring_hidden_after := outer_r != null and not outer_r.visible
		_assert(
			decal != null and absf(decal.size.x - expected_decal) < 0.05 and burst_once and is_equal_approx(flash_comfort, flash_normal * 0.3) and ring_hidden_after,
			"Slice 1.5: LandingShockwave setup() sizes decal, bursts once, attenuates flash in Comfort Mode, and hides finished rings",
			"decal_x=%.2f expected=%.2f bursts=%d flash_c=%.2f flash_n=%.2f ring_hidden=%s" % [
				decal.size.x if decal != null else -1.0,
				expected_decal,
				shock_inst._burst_count,
				flash_comfort,
				flash_normal,
				str(ring_hidden_after),
			]
		)
		shock_inst.queue_free()
	else:
		_assert(false, "Slice 1.5: Failed to instantiate landing_shockwave.tscn")

	# 4. CityVisualBuilder scales rain amount_ratio down in Comfort Mode, and FloorMesh exposes visual layer 2 for CraterDecal.
	var floor_mesh := _gym.get_node_or_null("Floor/FloorMesh") as MeshInstance3D
	var builder := env_dress as CityVisualBuilder
	var rain_ok := false
	if builder != null and builder._rain_particles != null and GameEventBus.instance != null:
		GameEventBus.instance.comfort_mode_toggled.emit(true)
		var r_on := builder._rain_particles.amount_ratio
		GameEventBus.instance.comfort_mode_toggled.emit(false)
		var r_off := builder._rain_particles.amount_ratio
		rain_ok = is_equal_approx(r_on, builder.config.rain_comfort_ratio) and is_equal_approx(r_off, 1.0)
	_assert(
		floor_mesh != null and (floor_mesh.layers & 2) != 0 and rain_ok,
		"Slice 1.5: FloorMesh accepts decal visual layer 2 and DuskRain reduces ratio in Comfort Mode",
		"layers=%d rain_ok=%s" % [floor_mesh.layers if floor_mesh != null else -1, str(rain_ok)]
	)

	# 5. Coat-tail flare rotates positively (+X) in mixamorig:Hips space when using legacy rig,
	#    or remodeled/dropin hero carries its own rigged coat-tails with loaded animations.
	var vc := _player.visual_root as PlayerVisualController
	var flare_ok := false
	if vc != null and vc._coat_tail_left != null and vc._coat_tail_right != null:
		var prev_state := vc._current_state
		vc._current_state = &"GlideState"
		vc._process(0.016)
		flare_ok = vc._coat_tail_left.rotation.x > 0.5 and vc._coat_tail_right.rotation.x > 0.5
		vc._current_state = prev_state
	elif vc != null and vc.model_slot != null and vc.model_slot.get_node_or_null("DropinHero") != null:
		flare_ok = vc._skeleton != null and vc._anim_player != null and vc._anim_player.has_animation(&"Idle")
	_assert(
		flare_ok,
		"Slice 1.5: Hero rig coat-tail flare (+X on legacy rig) or remodeled/dropin animated rig verified"
	)


func _test_slice16_manhattan_dropin_and_daylight_contracts() -> void:
	# 1. DropinAssetLoader safety whether assets/dropin/ or assets/remodeled/ are empty OR populated.
	var hero_path: String = DropinAssetLoader.resolve_asset_path("hero/alex_mercer.glb", "hero")
	var hero_inst: Node3D = DropinAssetLoader.load_hero_instance()
	var taxi_path: String = DropinAssetLoader.resolve_asset_path("vehicles/nyc_taxi.glb", "taxi")
	var taxi_inst: Node3D = DropinAssetLoader.load_taxi_instance()
	var dropin_buildings: PackedStringArray = DropinAssetLoader.list_dropin_buildings()
	var anim_count: int = DropinAssetLoader.load_extra_animations(null)
	var hero_ok: bool = (hero_path.is_empty() and hero_inst == null) or (not hero_path.is_empty() and hero_inst != null and not _subtree_has_collider(hero_inst))
	var taxi_ok: bool = (taxi_path.is_empty() and taxi_inst == null) or (not taxi_path.is_empty() and taxi_inst != null and not _subtree_has_collider(taxi_inst))
	var buildings_ok: bool = true
	for bp: String in dropin_buildings:
		if not ResourceLoader.exists(bp):
			buildings_ok = false
	_assert(
		hero_ok and taxi_ok and buildings_ok and anim_count == 0,
		"Slice 1.6: DropinAssetLoader safely handles empty or populated remodeled/drop-in assets without colliders",
		"hero_ok=%s taxi_ok=%s buildings=%d anims=%d" % [
			str(hero_ok),
			str(taxi_ok),
			dropin_buildings.size(),
			anim_count,
		]
	)
	if hero_inst != null:
		hero_inst.free()
	if taxi_inst != null:
		taxi_inst.free()

	# Free gym_movement.tscn before loading manhattan_slice.tscn so origin colliders cannot overlap.
	if GameEventBus.instance != null and GameEventBus.instance.player_state_changed.is_connected(_on_state_changed):
		GameEventBus.instance.player_state_changed.disconnect(_on_state_changed)
	if _gym != null and is_instance_valid(_gym):
		_gym.queue_free()
		_gym = null
		await get_tree().process_frame
		await get_tree().physics_frame

	# 2. Load & instantiate res://scenes/manhattan_slice.tscn.
	var slice_res: Resource = ResourceLoader.load("res://scenes/manhattan_slice.tscn")
	var slice_scene: PackedScene = slice_res as PackedScene
	_assert(slice_scene != null, "Slice 1.6: Load res://scenes/manhattan_slice.tscn")
	if slice_scene == null:
		return

	var city: Node3D = slice_scene.instantiate() as Node3D
	add_child(city)
	await get_tree().process_frame

	var city_player: Player = city.get_node_or_null("Player") as Player
	var floor_mesh: MeshInstance3D = city.get_node_or_null("Floor/FloorMesh") as MeshInstance3D
	_assert(
		city_player != null and floor_mesh != null and (floor_mesh.layers & 2) != 0,
		"Slice 1.6: manhattan_slice has Player and Floor/FloorMesh with decal visual layer 2",
		"player=%s floor_layers=%d" % [str(city_player != null), floor_mesh.layers if floor_mesh != null else -1]
	)

	# 3. Step 15 physics frames: player settles on floor, wide SpringArm, zero camera roll.
	await _step_physics(15)
	if city_player != null:
		var settled_ok: bool = city_player.is_on_floor() and absf(city_player.global_position.y) < 0.25
		var arm_ok: bool = city_player.spring_arm != null and city_player.spring_arm.spring_length >= 6.0
		var roll_ok: bool = city_player.camera != null and absf(city_player.camera.rotation.z) < 0.001
		_assert(
			settled_ok and arm_ok and roll_ok,
			"Slice 1.6: Player settles on floor with spring_length >= 6.0 and zero camera roll",
			"on_floor=%s y=%.3f arm=%.2f roll=%.5f" % [
				str(city_player.is_on_floor()),
				city_player.global_position.y,
				city_player.spring_arm.spring_length if city_player.spring_arm != null else -1.0,
				city_player.camera.rotation.z if city_player.camera != null else -1.0,
			]
		)

	# 4. Buildings contract: >= 16 StaticBody3D tier bodies, all layer 1 + BoxShape3D, visual children collider-free.
	var buildings_root: Node = city.get_node_or_null("Buildings")
	var tier_count: int = 0
	var all_tiers_valid: bool = buildings_root != null
	var visual_subtrees_clean: bool = buildings_root != null
	if buildings_root != null:
		for child: Node in buildings_root.get_children():
			if child is StaticBody3D:
				tier_count += 1
				var body: StaticBody3D = child as StaticBody3D
				if body.collision_layer != 1:
					all_tiers_valid = false
				var has_box_col: bool = false
				for sub: Node in body.get_children():
					if sub is CollisionShape3D:
						var col_shape: CollisionShape3D = sub as CollisionShape3D
						if col_shape.shape is BoxShape3D:
							has_box_col = true
						else:
							all_tiers_valid = false
						if _subtree_has_collider(sub):
							visual_subtrees_clean = false
					elif sub is CollisionObject3D:
						all_tiers_valid = false
						visual_subtrees_clean = false
					else:
						if _subtree_has_collider(sub):
							visual_subtrees_clean = false
				if not has_box_col:
					all_tiers_valid = false
	_assert(
		tier_count >= 16 and all_tiers_valid and visual_subtrees_clean,
		"Slice 1.6: Buildings has >=16 StaticBody3D tier bodies (Layer 1, BoxShape3D) with collider-free visuals",
		"tiers=%d valid=%s visuals_clean=%s" % [tier_count, str(all_tiers_valid), str(visual_subtrees_clean)]
	)

	# 5. EnvironmentDress + DistantSkyline >= 80 + zero colliders in EnvironmentDress and VisualRoot.
	var env_dress: Node = city.get_node_or_null("EnvironmentDress")
	var skyline: MultiMeshInstance3D = env_dress.get_node_or_null("DistantSkyline") as MultiMeshInstance3D if env_dress != null else null
	var skyline_count: int = skyline.multimesh.instance_count if (skyline != null and skyline.multimesh != null) else 0
	var visual_root: Node = city.get_node_or_null("Player/BodyPivot/VisualRoot")
	var env_clean: bool = env_dress != null and not _subtree_has_collider(env_dress)
	var hero_clean: bool = visual_root != null and not _subtree_has_collider(visual_root)
	_assert(
		env_dress != null and skyline_count >= 80 and env_clean and hero_clean,
		"Slice 1.6: EnvironmentDress DistantSkyline >= 80 and EnvironmentDress + VisualRoot are collider-free",
		"env=%s skyline=%d env_clean=%s hero_clean=%s" % [str(env_dress != null), skyline_count, str(env_clean), str(hero_clean)]
	)

	# 6. LandingShockwave daylight rubble & Comfort Mode flash contract.
	var shock_res: Resource = ResourceLoader.load("res://scenes/vfx/landing_shockwave.tscn")
	var shock_scene: PackedScene = shock_res as PackedScene
	var shock_inst: LandingShockwave = shock_scene.instantiate() as LandingShockwave if shock_scene != null else null
	if shock_inst != null:
		add_child(shock_inst)
		var decal: Decal = shock_inst.get_node_or_null("CraterDecal") as Decal
		var spikes: Node = shock_inst.get_node_or_null("BiomassSpikes")
		var flash: OmniLight3D = shock_inst.get_node_or_null("ImpactFlash") as OmniLight3D
		var spike_count: int = spikes.get_child_count() if spikes != null else 0
		var spikes_matte_ok: bool = spike_count >= 8
		if spikes != null:
			for sp_child: Node in spikes.get_children():
				if sp_child is MeshInstance3D:
					var sp_mi: MeshInstance3D = sp_child as MeshInstance3D
					var sp_mat: StandardMaterial3D = sp_mi.material_override as StandardMaterial3D
					if sp_mat == null and sp_mi.mesh != null and sp_mi.mesh.get_surface_count() > 0:
						sp_mat = sp_mi.mesh.surface_get_material(0) as StandardMaterial3D
					if sp_mat == null or sp_mat.emission_enabled:
						spikes_matte_ok = false
		shock_inst.setup(10.0, 0.4, 1.0, 0.3)
		var flash_comfort: float = flash.light_energy if flash != null else -1.0
		shock_inst._on_comfort_mode_toggled(false)
		var flash_normal: float = flash.light_energy if flash != null else -1.0
		var flash_ok: bool = flash != null and flash_normal > 0.0 and flash_comfort > 0.0 and is_equal_approx(flash_comfort, flash_normal * 0.3)
		_assert(
			decal != null and decal.cull_mask == 2 and spikes_matte_ok and flash_ok,
			"Slice 1.6: LandingShockwave keeps CraterDecal (cull_mask=2), matte non-emissive BiomassSpikes (>=8), and 0.3x ImpactFlash",
			"decal_mask=%d spikes=%d matte_ok=%s flash_c=%.3f flash_n=%.3f" % [
				decal.cull_mask if decal != null else -1,
				spike_count,
				str(spikes_matte_ok),
				flash_comfort,
				flash_normal,
			]
		)
		shock_inst.queue_free()
	else:
		_assert(false, "Slice 1.6: Failed to instantiate landing_shockwave.tscn")

	# 7. Collider stripping preserves visual meshes wrapped inside StaticBody3D (both root & nested).
	var root_sb: StaticBody3D = StaticBody3D.new()
	root_sb.name = "WrappedProp"
	var root_mesh: MeshInstance3D = MeshInstance3D.new()
	root_mesh.name = "PropVisual"
	root_mesh.mesh = BoxMesh.new()
	var root_col: CollisionShape3D = CollisionShape3D.new()
	root_col.shape = BoxShape3D.new()
	root_sb.add_child(root_mesh)
	root_sb.add_child(root_col)
	var cleaned_root: Node = DropinAssetLoader.strip_colliders_safe(root_sb)
	var root_mesh_kept: bool = cleaned_root != null and not (cleaned_root is CollisionObject3D) and cleaned_root.get_node_or_null("PropVisual") is MeshInstance3D and not _subtree_has_collider(cleaned_root)
	if cleaned_root != null:
		cleaned_root.free()

	var holder: Node3D = Node3D.new()
	var nested_sb: StaticBody3D = StaticBody3D.new()
	nested_sb.position = Vector3(2.0, 0.0, -1.0)
	var nested_mesh: MeshInstance3D = MeshInstance3D.new()
	nested_mesh.name = "NestedVisual"
	nested_mesh.mesh = BoxMesh.new()
	var nested_col: CollisionShape3D = CollisionShape3D.new()
	nested_col.shape = BoxShape3D.new()
	nested_sb.add_child(nested_mesh)
	nested_sb.add_child(nested_col)
	holder.add_child(nested_sb)
	var cleaned_holder: Node = DropinAssetLoader.strip_colliders_safe(holder)
	var promoted_mesh: MeshInstance3D = cleaned_holder.get_node_or_null("NestedVisual") as MeshInstance3D if cleaned_holder != null else null
	var nested_mesh_kept: bool = promoted_mesh != null and promoted_mesh.position.is_equal_approx(Vector3(2.0, 0.0, -1.0)) and not _subtree_has_collider(cleaned_holder)
	if cleaned_holder != null:
		cleaned_holder.free()
	_assert(
		root_mesh_kept and nested_mesh_kept,
		"Slice 1.6: DropinAssetLoader.strip_colliders_safe preserves meshes wrapped in StaticBody3D and removes colliders",
		"root_ok=%s nested_ok=%s" % [str(root_mesh_kept), str(nested_mesh_kept)]
	)

	# 8. LandingShockwave.setup() called BEFORE add_child() still sizes CraterDecal and bursts once after _ready().
	var pre_shock: LandingShockwave = shock_scene.instantiate() as LandingShockwave if shock_scene != null else null
	var pre_setup_ok: bool = false
	var pre_detail: String = "null"
	if pre_shock != null:
		pre_shock.setup(10.0, 0.4, 1.0, 0.3)
		add_child(pre_shock)
		var pre_decal: Decal = pre_shock.get_node_or_null("CraterDecal") as Decal
		var expected_pre_decal: float = 10.0 * 1.08 * 1.45
		pre_setup_ok = pre_decal != null and absf(pre_decal.size.x - expected_pre_decal) < 0.05 and pre_shock._burst_count == 1
		pre_detail = "decal_x=%.2f expected=%.2f bursts=%d" % [
			pre_decal.size.x if pre_decal != null else -1.0,
			expected_pre_decal,
			pre_shock._burst_count,
		]
		pre_shock.queue_free()
	_assert(
		pre_setup_ok,
		"Slice 1.6: LandingShockwave.setup() called before add_child() sizes CraterDecal and bursts once after _ready()",
		pre_detail
	)

	# 9. VfxSpawner.config in manhattan_slice.tscn references manhattan_player_movement.tres (camera_spring_length >= 6.0).
	var vfx_spawner: VfxSpawner = city.get_node_or_null("VfxSpawner") as VfxSpawner
	var spawner_cfg: PlayerMovementConfig = vfx_spawner.config if vfx_spawner != null else null
	var spawner_cfg_ok: bool = (
		spawner_cfg != null
		and spawner_cfg.resource_path == "res://resources/manhattan_player_movement.tres"
		and spawner_cfg.camera_spring_length >= 6.0
	)
	_assert(
		spawner_cfg_ok,
		"Slice 1.6: manhattan_slice VfxSpawner.config points to manhattan_player_movement.tres (spring >= 6.0)",
		"path='%s' spring=%.2f" % [
			spawner_cfg.resource_path if spawner_cfg != null else "",
			spawner_cfg.camera_spring_length if spawner_cfg != null else -1.0,
		]
	)

	city.queue_free()
	await get_tree().process_frame


func _finish() -> void:
	_release_all_inputs()
	print("=== Test Summary: %d passed, %d failed ===" % [_passed, _failed])
	if _failed > 0 or _passed == 0:
		get_tree().quit(1)
	else:
		get_tree().quit(0)
