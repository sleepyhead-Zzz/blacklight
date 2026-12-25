extends TestSuiteBase

## Milestone M2 Black-Box Acceptance Suite:
## Verifies Traversal & Combat Flow Parity:
##   - Parkour vault over <= 1.15m Layer 1 BoxShape3D obstacle without horizontal stall
##   - Glide dive pitch (-35 deg) vs level pitch (-10 deg) aerodynamics
##   - AttackState sprint dodge-cancel (0.25 min ratio, hitstop safety, hitbox off, 0.20s i-frame, grounded vs airborne exit)
##   - Shield directional frontal block (0.72 reduction + "blocked": true) vs rear vs directionless fallback (0.45 + false)
##   - Whipfist 12.0m grab & reel (> 2.5m reel vs <= 2.5m instant dock, abort freeze restore, 12.0m consume)
##   - Lock-on camera yaw assist with camera.rotation.z == 0.0


class MockWhipConsumable extends CharacterBody3D:
	var consumable_flag: bool = true
	var dead_flag: bool = false
	var grappled: bool = false
	var consumed: bool = false
	var consume_payload: Dictionary = {
		"archetype": &"blackwatch_trooper",
		"disguise_id": &"blackwatch_trooper",
		"faction": &"blackwatch",
		"heal": 30.0,
		"ep_reward": 200,
		"critical_mass": 0.2,
		"web_node_id": &"",
	}

	func _ready() -> void:
		collision_layer = 4
		collision_mask = 1
		add_to_group(&"consumable")
		add_to_group(&"damageable")
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.4
		cap.height = 1.8
		col.shape = cap
		col.position = Vector3(0.0, 0.9, 0.0)
		add_child(col)

	func can_be_consumed() -> bool:
		return consumable_flag and not dead_flag

	func is_dead() -> bool:
		return dead_flag

	func get_faction() -> StringName:
		return &"blackwatch"

	func get_consume_data() -> Dictionary:
		return consume_payload

	func begin_consume_grapple(_consumer: Node3D) -> void:
		grappled = true

	func cancel_consume_grapple() -> void:
		grappled = false

	func finish_consumed() -> void:
		consumed = true
		dead_flag = true


var _arena: Node3D = null
var _player: Player = null


func suite_name() -> String:
	return "prototype_parity_m2_gameplay"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	_setup_arena()
	if _player == null:
		assert_true(false, "M2: Instantiate Player in test arena")
		return

	await step_physics(8)

	_test_m2_config_defaults()
	await _test_parkour_vault_low_obstacle()
	await _test_glide_dive_vs_level_pitch()
	await _test_attack_dodge_cancel()
	await _test_shield_frontal_block_and_fallback()
	await _test_whipfist_grab_reel_and_consume()
	await _test_lock_on_camera_yaw_assist()

	await _teardown_arena()
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _setup_arena() -> void:
	_arena = Node3D.new()
	_arena.name = "M2GameplayTestArena"
	add_child(_arena)

	var floor_body := StaticBody3D.new()
	floor_body.name = "TestFloor"
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var floor_col := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(160.0, 2.0, 160.0)
	floor_col.shape = floor_box
	floor_col.position = Vector3(0.0, -1.0, 0.0)
	floor_body.add_child(floor_col)
	_arena.add_child(floor_body)

	var player_scene: PackedScene = ResourceLoader.load("res://scenes/player.tscn") as PackedScene
	if player_scene != null:
		_player = player_scene.instantiate() as Player
		_player.capture_mouse_on_ready = false
		_player.position = Vector3(0.0, 0.05, 0.0)
		_arena.add_child(_player)


func _teardown_arena() -> void:
	release_all_inputs()
	if _arena != null and is_instance_valid(_arena):
		_arena.queue_free()
		_arena = null
		_player = null
	await get_tree().process_frame
	await get_tree().physics_frame


func _reset_player(pos: Vector3, yaw: float = 0.0) -> void:
	release_all_inputs()
	_player.velocity = Vector3.ZERO
	_player.global_position = pos
	_player.body_pivot.rotation = Vector3(0.0, yaw, 0.0)
	_player.camera_pivot.rotation = Vector3(deg_to_rad(_player.config.camera_initial_pitch_deg), yaw, 0.0)
	_player._camera_pitch = _player.camera_pivot.rotation.x
	_player.reset_visual_pose()
	_player.reset_camera_offset()
	_player.set_comfort_mode(false)
	_player.coyote_timer = 0.0
	_player.consume_glide_toggle()
	_player.wall_reattach_timer = 0.0
	_player.air_dash_cooldown_timer = 0.0
	_player.refresh_air_dashes()
	_player.health_component.reset_vitals()
	_player.health_component.invulnerable_timer = 0.0
	_player.hitstop_controller.clear()
	_player.targeting_component.clear_lock()
	_player.power_component.unlock_all_powers()
	_player.power_component.equip_power(&"defensive", &"none")
	_player.power_component.select_power(&"fists")
	_player.state_machine.transition_to(&"IdleState")


func _test_m2_config_defaults() -> void:
	var cfg_def: PlayerMovementConfig = ResourceLoader.load("res://resources/default_player_movement.tres") as PlayerMovementConfig
	var cfg_mht: PlayerMovementConfig = ResourceLoader.load("res://resources/manhattan_player_movement.tres") as PlayerMovementConfig
	var both_ok: bool = cfg_def != null and cfg_mht != null
	if both_ok:
		for cfg: PlayerMovementConfig in [cfg_def, cfg_mht]:
			if not (
				cfg.vault_max_height > 0.5 and cfg.vault_max_height <= 1.15
				and cfg.vault_forward_speed > 8.0 and cfg.vault_up_speed > 4.0 and cfg.vault_assist_time > 0.05
				and is_equal_approx(cfg.dodge_cancel_min_ratio, 0.25)
				and cfg.dodge_burst_speed >= 16.0 and cfg.dodge_iframe_duration >= 0.15
				and cfg.glide_dive_pitch_threshold_deg <= -12.0 and cfg.glide_dive_speed_boost > 1.0
				and cfg.whipfist_grab_range >= 12.0 and cfg.whipfist_reel_speed > 10.0
				and cfg.shield_frontal_damage_reduction >= 0.70 and cfg.lock_on_camera_assist_speed > 0.5
			):
				both_ok = false
	assert_true(
		both_ok,
		"M2: default_player_movement.tres and manhattan_player_movement.tres expose valid M2 gameplay parameters"
	)


func _test_parkour_vault_low_obstacle() -> void:
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	await step_physics(4)

	var barricade := StaticBody3D.new()
	barricade.name = "LowBarricade"
	barricade.collision_layer = 1
	barricade.collision_mask = 0
	var b_col := CollisionShape3D.new()
	var b_box := BoxShape3D.new()
	b_box.size = Vector3(6.0, 0.95, 0.8)
	b_col.shape = b_box
	barricade.add_child(b_col)
	barricade.position = Vector3(0.0, 0.475, -6.0)
	_arena.add_child(barricade)
	await step_physics(2)

	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")

	var saw_jump_vault: bool = false
	var saw_wall_sprint: bool = false
	var max_y: float = 0.0
	for _i: int in range(85):
		await get_tree().physics_frame
		var st: StringName = _player.state_machine.get_current_state_name()
		if st == &"JumpState":
			saw_jump_vault = true
		elif st == &"WallSprintState":
			saw_wall_sprint = true
		max_y = maxf(max_y, _player.global_position.y)
		if _player.global_position.z < -7.5:
			break

	var final_z: float = _player.global_position.z
	release_all_inputs()

	# Also verify taller 2.4m wall rejects low-obstacle vault
	var tall_wall := StaticBody3D.new()
	tall_wall.collision_layer = 1
	tall_wall.collision_mask = 0
	var t_col := CollisionShape3D.new()
	var t_box := BoxShape3D.new()
	t_box.size = Vector3(6.0, 2.4, 0.8)
	t_col.shape = t_box
	tall_wall.add_child(t_col)
	tall_wall.position = Vector3(20.0, 1.2, -4.0)
	_arena.add_child(tall_wall)
	_reset_player(Vector3(20.0, 0.05, -2.9), 0.0)
	_player.wall_ray_chest.force_raycast_update()
	_player.wall_ray_foot.force_raycast_update()
	await step_physics(2)
	var tall_rejected: bool = not _player.can_vault_low_obstacle()

	barricade.queue_free()
	tall_wall.queue_free()
	await step_physics(2)

	assert_true(
		saw_jump_vault and not saw_wall_sprint and max_y >= 0.95 and final_z < -6.6 and tall_rejected,
		"M2: Sprinting into <=1.15m obstacle vaults cleanly via JumpState without stall; tall wall rejected",
		"vault=%s wall_sprint=%s max_y=%.2f z=%.2f tall_rej=%s" % [
			str(saw_jump_vault), str(saw_wall_sprint), max_y, final_z, str(tall_rejected)
		]
	)


func _test_glide_dive_vs_level_pitch() -> void:
	# 1. Level pitch (-10 deg)
	_reset_player(Vector3(0.0, 50.0, 20.0), 0.0)
	_player.camera_pivot.rotation.x = deg_to_rad(-10.0)
	_player._camera_pitch = _player.camera_pivot.rotation.x
	_player.velocity = Vector3(0.0, -4.0, -14.0)
	_player.state_machine.transition_to(&"GlideState")
	await step_physics(25)
	var level_speed: float = _player.get_horizontal_speed()
	var level_vy: float = _player.velocity.y

	# 2. Steep dive pitch (-35 deg)
	_reset_player(Vector3(0.0, 50.0, 20.0), 0.0)
	_player.camera_pivot.rotation.x = deg_to_rad(-35.0)
	_player._camera_pitch = _player.camera_pivot.rotation.x
	_player.velocity = Vector3(0.0, -4.0, -14.0)
	_player.state_machine.transition_to(&"GlideState")
	await step_physics(25)
	var dive_speed: float = _player.get_horizontal_speed()
	var dive_vy: float = _player.velocity.y

	assert_true(
		dive_speed > level_speed + 1.5
		and dive_speed <= _player.config.glide_max_speed + 0.1
		and dive_vy < level_vy
		and absf(level_vy) <= _player.config.glide_max_fall_speed + 0.6,
		"M2: Glide dive pitch (-35 deg) accelerates horizontal & descent speed vs level (-10 deg) within max cap",
		"level_spd=%.2f dive_spd=%.2f level_vy=%.2f dive_vy=%.2f max_spd=%.2f" % [
			level_speed, dive_speed, level_vy, dive_vy, _player.config.glide_max_speed
		]
	)


func _test_attack_dodge_cancel() -> void:
	# 1. Early (< 0.25 ratio) sprint press must NOT cancel AttackState
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.select_power(&"claws")
	await step_physics(3)
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"heavy", "combo_step": 1})
	await step_physics(1)
	send_action_event(&"sprint", true)
	await step_physics(1)
	send_action_event(&"sprint", false)
	var held_early: bool = _player.state_machine.get_current_state_name() == &"AttackState"

	# 2. Grounded cancel at >= 0.25 ratio EVEN DURING HITSTOP freeze
	await step_physics(10)
	_player.hitstop_controller.trigger(0.14, [_player])
	var was_frozen: bool = _player.hitstop_controller.is_actor_frozen(_player)
	Input.action_press(&"move_left")
	send_action_event(&"sprint", true)
	await step_physics(2)
	var post_grounded_state: StringName = _player.state_machine.get_current_state_name()
	var grounded_speed: float = _player.get_horizontal_speed()
	var hitbox_off_grounded: bool = not _player.combat_component.is_hitbox_active()
	var iframe_grounded: float = _player.health_component.invulnerable_timer
	release_all_inputs()

	assert_true(
		held_early and was_frozen and post_grounded_state != &"AttackState"
		and (post_grounded_state == &"SprintState" or post_grounded_state == &"MoveState")
		and grounded_speed >= _player.config.dodge_burst_speed * 0.72
		and hitbox_off_grounded and iframe_grounded >= 0.12,
		"M2: Grounded AttackState sprint dodge-cancel respects 0.25 gate, bypasses hitstop, disables hitbox, grants i-frames & burst",
		"early=%s frozen=%s st=%s spd=%.1f hb_off=%s ifr=%.2f" % [
			str(held_early), str(was_frozen), String(post_grounded_state), grounded_speed, str(hitbox_off_grounded), iframe_grounded
		]
	)

	# 3. Airborne cancel -> AirDashState when charges > 0, else FallState
	_reset_player(Vector3(0.0, 22.0, 0.0), 0.0)
	_player.power_component.select_power(&"claws")
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"light", "combo_step": 1})
	await step_physics(10)
	send_action_event(&"sprint", true)
	await step_physics(2)
	send_action_event(&"sprint", false)
	var air_dash_exit: StringName = _player.state_machine.get_current_state_name()

	_reset_player(Vector3(0.0, 22.0, 0.0), 0.0)
	_player.power_component.select_power(&"claws")
	_player.air_dashes_remaining = 0
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"light", "combo_step": 1})
	await step_physics(10)
	send_action_event(&"sprint", true)
	await step_physics(2)
	send_action_event(&"sprint", false)
	var fall_exit: StringName = _player.state_machine.get_current_state_name()

	assert_true(
		air_dash_exit == &"AirDashState" and fall_exit == &"FallState",
		"M2: Airborne AttackState dodge-cancel transitions to AirDashState (charges>0) or FallState (exhausted)",
		"dash_exit=%s fall_exit=%s" % [String(air_dash_exit), String(fall_exit)]
	)


func _test_shield_frontal_block_and_fallback() -> void:
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.select_power(&"shield")
	await step_physics(3)

	var recorded_payloads: Array[Dictionary] = []
	var on_dmg: Callable = func(target: Node, info_dict: Dictionary) -> void:
		if target == _player:
			recorded_payloads.append(info_dict)
	GameEventBus.instance.damage_dealt.connect(on_dmg)

	var front_attacker := Node3D.new()
	front_attacker.position = Vector3(0.0, 0.05, -6.0)
	_arena.add_child(front_attacker)

	var rear_attacker := Node3D.new()
	rear_attacker.position = Vector3(0.0, 0.05, 6.0)
	_arena.add_child(rear_attacker)

	# 1. Directional frontal hit -> 0.72 reduction + blocked=true
	_player.health_component.reset_vitals()
	_player.health_component.invulnerable_timer = 0.0
	var hp_before_front: float = _player.health_component.current_hp
	_player.apply_damage(DamageInfo.create(100.0, front_attacker, &"blackwatch", Vector3(0.0, 1.0, -0.5)))
	var dmg_front: float = hp_before_front - _player.health_component.current_hp

	# 2. Directional rear hit -> blocked=false, full/fallback damage (> frontal)
	_player.health_component.reset_vitals()
	_player.health_component.invulnerable_timer = 0.0
	var hp_before_rear: float = _player.health_component.current_hp
	_player.apply_damage(DamageInfo.create(100.0, rear_attacker, &"blackwatch", Vector3(0.0, 1.0, 0.5)))
	var dmg_rear: float = hp_before_rear - _player.health_component.current_hp

	# 3. Directionless fallback (source==null and hit_position==ZERO) -> 0.45 reduction + blocked=false
	_player.health_component.reset_vitals()
	_player.health_component.invulnerable_timer = 0.0
	var hp_before_null: float = _player.health_component.current_hp
	_player.apply_damage(DamageInfo.create(100.0, null, &"blackwatch", Vector3.ZERO))
	var dmg_null: float = hp_before_null - _player.health_component.current_hp

	GameEventBus.instance.damage_dealt.disconnect(on_dmg)
	front_attacker.queue_free()
	rear_attacker.queue_free()
	await step_physics(2)

	var payloads_ok: bool = (
		recorded_payloads.size() == 3
		and bool(recorded_payloads[0].get("blocked", false)) == true
		and bool(recorded_payloads[1].get("blocked", false)) == false
		and bool(recorded_payloads[2].get("blocked", false)) == false
	)
	assert_true(
		payloads_ok
		and absf(dmg_front - 28.0) < 2.0
		and dmg_rear > dmg_front + 20.0
		and absf(dmg_null - 55.0) < 2.0,
		"M2: Shield blocks frontal attacks (0.72, blocked=true), skips rear, preserves directionless 0.45 fallback",
		"dmg_front=%.1f dmg_rear=%.1f dmg_null=%.1f payloads=%s" % [dmg_front, dmg_rear, dmg_null, str(recorded_payloads)]
	)


func _test_whipfist_grab_reel_and_consume() -> void:
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	var crate_scene: PackedScene = ResourceLoader.load("res://scenes/props/throwable_crate.tscn") as PackedScene
	var crate: ThrowableObject = crate_scene.instantiate() as ThrowableObject
	crate.position = Vector3(0.0, 0.05, -10.0)
	_arena.add_child(crate)
	await step_physics(4)

	var unarmed_miss: Node3D = _player.find_nearest_grabbable()
	_player.power_component.select_power(&"whipfist")
	var whip_hit: Node3D = _player.find_nearest_grabbable()
	var explicit_miss: Node3D = _player.find_nearest_grabbable(3.8)
	assert_true(
		unarmed_miss == null and whip_hit == crate and explicit_miss == null,
		"M2: Whipfist extends default find_nearest_grabbable() to 12.0m while honoring explicit max_radius",
		"unarmed=%s whip=%s explicit=%s" % [str(unarmed_miss), str(whip_hit), str(explicit_miss)]
	)

	# Long-range reel (> 2.5m): blocks throw until docked, abort restores freeze=false & collision_layer=32
	_player.state_machine.transition_to(&"GrabState", {"target": crate})
	await step_physics(2)
	var grab_st: GrabState = _player.state_machine.current_state as GrabState
	var early_throw: Vector3 = grab_st.throw_held_object() if grab_st != null else Vector3.ONE
	var blocked_before_dock: bool = early_throw.is_zero_approx() and _player.state_machine.get_current_state_name() == &"GrabState"
	if grab_st != null:
		grab_st.drop_held_object()
	await step_physics(2)
	var abort_restored: bool = (not crate.freeze) and crate.collision_layer == 32

	# Complete reel -> dock -> throw
	crate.global_position = Vector3(0.0, 0.05, -8.5)
	await step_physics(2)
	_player.state_machine.transition_to(&"GrabState", {"target": crate})
	for _i: int in range(35):
		await get_tree().physics_frame
		if crate.global_position.distance_to(_player.grab_hold_point.global_position) <= 1.25:
			break
	var docked_dist: float = crate.global_position.distance_to(_player.grab_hold_point.global_position)
	grab_st = _player.state_machine.current_state as GrabState
	var launch_vel: Vector3 = grab_st.throw_held_object() if grab_st != null else Vector3.ZERO
	await step_physics(2)

	# Short-range instant dock (<= 2.5m)
	crate.global_position = Vector3(0.0, 0.05, -1.8)
	crate.linear_velocity = Vector3.ZERO
	await step_physics(2)
	_player.state_machine.transition_to(&"GrabState", {"target": crate})
	await step_physics(1)
	grab_st = _player.state_machine.current_state as GrabState
	var short_launch: Vector3 = grab_st.throw_held_object() if grab_st != null else Vector3.ZERO
	await step_physics(2)

	assert_true(
		blocked_before_dock and abort_restored and docked_dist <= 1.25 and launch_vel.length() > 15.0 and short_launch.length() > 15.0,
		"M2: Whipfist >2.5m reels & gates throw until docked, restores freeze/layers on abort, <=2.5m docks immediately",
		"blocked=%s restored=%s dist=%.2f long_v=%.1f short_v=%.1f" % [
			str(blocked_before_dock), str(abort_restored), docked_dist, launch_vel.length(), short_launch.length()
		]
	)
	crate.queue_free()
	await step_physics(2)

	# Long-range Whipfist Consume (> 3.4m, <= 12.0m) -> GrabState reel -> ConsumeState -> consumed
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.select_power(&"whipfist")
	var victim := MockWhipConsumable.new()
	victim.position = Vector3(0.0, 0.05, -9.0)
	_arena.add_child(victim)
	await step_physics(4)

	var found_consume: Node3D = _player.find_nearest_consumable()
	send_action_event(&"consume", true)
	await step_physics(2)
	send_action_event(&"consume", false)
	var entered_reel_grab: bool = _player.state_machine.get_current_state_name() == &"GrabState"
	var saw_consume_state: bool = false
	for _i: int in range(95):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() == &"ConsumeState":
			saw_consume_state = true
		if victim.consumed:
			break

	assert_true(
		found_consume == victim and entered_reel_grab and saw_consume_state and victim.consumed,
		"M2: Whipfist 12.0m consume reels victim via GrabState into ConsumeState and completes absorption",
		"found=%s grab=%s consume=%s finished=%s" % [
			str(found_consume == victim), str(entered_reel_grab), str(saw_consume_state), str(victim.consumed)
		]
	)
	victim.queue_free()
	await step_physics(2)


func _test_lock_on_camera_yaw_assist() -> void:
	_reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	var dummy_scene: PackedScene = ResourceLoader.load("res://scenes/entities/training_dummy.tscn") as PackedScene
	var dummy: TrainingDummy = dummy_scene.instantiate() as TrainingDummy
	dummy.position = Vector3(8.0, 0.05, -8.0)
	_arena.add_child(dummy)
	await step_physics(4)

	_player.targeting_component.acquire_lock()
	var locked: Node3D = _player.targeting_component.get_locked_target()
	var start_yaw: float = _player.camera_pivot.rotation.y
	await step_physics(30)
	var assisted_yaw: float = _player.camera_pivot.rotation.y
	var cam_roll: float = _player.camera.rotation.z
	var pivot_roll: float = _player.camera_pivot.rotation.z

	# Comfort Mode must suppress camera yaw assist
	_player.set_comfort_mode(true)
	_player.camera_pivot.rotation.y = 0.0
	await step_physics(20)
	var comfort_yaw: float = _player.camera_pivot.rotation.y

	dummy.queue_free()
	await step_physics(2)

	assert_true(
		locked == dummy
		and assisted_yaw < start_yaw - 0.15
		and is_equal_approx(cam_roll, 0.0)
		and is_equal_approx(pivot_roll, 0.0)
		and is_equal_approx(comfort_yaw, 0.0),
		"M2: Lock-on smoothly assists camera yaw toward target with zero roll, suppressed in Comfort Mode",
		"start=%.3f assisted=%.3f roll=%.3f/%.3f comfort=%.3f" % [start_yaw, assisted_yaw, cam_roll, pivot_roll, comfort_yaw]
	)
