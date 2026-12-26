extends TestSuiteBase

## Regression & Wave 3 Parity Verification Suite:
##   1. GrabState.throw_held_object() 3-arg call vs CivilianTrafficCar.throw_with_velocity(launch_vel) 1-arg signature
##   2. GrabState.enter(auto_consume=true) at dist <= 2.5m causal signal order
##   3. Human Shield: frontal 120 deg absorption onto grabbed humanoid vs rear hit bypass & clean death exit
##   4. Charge-to-Throw power curve (0.0 -> 1.0 over 0.65s), throw_impulse_mult & whipfist_range_mult upgrades
##   5. Thrown CharacterBody3D humanoid flight collision impact against enemies & walls
##   6. ThrowableObject cached SphereShape3D reuse (zero per-frame allocations)
##   7. All 3 distinct Devastators (groundspike_graveyard, tendril_barrage hitting airborne heli at y=16m,
##      critical_pain 28m frontal beam hitting 24m forward & missing behind), upgrade scaling & pooled VFX


class MockAutoConsumeVictim extends CharacterBody3D:
	var consumed: bool = false

	func _ready() -> void:
		collision_layer = 4
		collision_mask = 1
		add_to_group(&"consumable")
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.4
		cap.height = 1.8
		col.shape = cap
		col.position = Vector3(0.0, 0.9, 0.0)
		add_child(col)

	func can_be_consumed() -> bool:
		return not consumed

	func is_dead() -> bool:
		return consumed

	func get_consume_data() -> Dictionary:
		return {
			"archetype_id": &"aegis_trooper",
			"disguise_id": &"aegis_trooper",
			"faction": &"aegis",
			"heal_amount": 25.0,
			"critical_mass_gain": 0.2,
			"ep_reward": 100,
			"web_node_id": &"",
		}

	func begin_consume_grapple(_consumer: Node3D) -> void:
		pass

	func cancel_consume_grapple() -> void:
		pass

	func finish_consumed() -> void:
		consumed = true


class MockHumanoidEnemy extends CharacterBody3D:
	var max_hp: float = 120.0
	var current_hp: float = 120.0
	var total_damage_taken: float = 0.0
	var hits_received: int = 0
	var last_damage_source: Node = null
	var dead_flag: bool = false
	var grappled: bool = false

	func _ready() -> void:
		current_hp = max_hp
		collision_layer = 4
		collision_mask = 1
		add_to_group(&"damageable")
		add_to_group(&"consumable")
		add_to_group(&"ai_actor")
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.45
		cap.height = 1.8
		col.shape = cap
		col.position = Vector3(0.0, 0.9, 0.0)
		add_child(col)

	func can_be_consumed() -> bool:
		return not dead_flag

	func is_dead() -> bool:
		return dead_flag

	func get_faction() -> StringName:
		return &"aegis"

	func begin_consume_grapple(_consumer: Node3D) -> void:
		grappled = true

	func cancel_consume_grapple() -> void:
		grappled = false

	func apply_damage(info: DamageInfo) -> void:
		if dead_flag or info == null:
			return
		last_damage_source = info.source
		take_damage(info.amount)

	func take_damage(amount: float) -> void:
		if dead_flag:
			return
		hits_received += 1
		total_damage_taken += amount
		current_hp = maxf(current_hp - amount, 0.0)
		if current_hp <= 0.0:
			dead_flag = true


var _arena: Node3D = null
var _player: Player = null


func suite_name() -> String:
	return "blacklight_parity_regressions"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()
		BlacklightGameState.instance.set_meta("upgrade_modifiers", {})

	_setup_arena()
	if _player == null:
		assert_true(false, "Regressions: Instantiate Player in test arena")
		return

	await step_physics(6)

	await _test_grab_throw_civilian_traffic_car()
	await _test_grab_throw_civilian_car_hits_distant_enemy_zero_self_damage()
	await _test_grab_auto_consume_close_range_transition_order()
	await _test_human_shield_frontal_absorb_rear_bypass_and_death_exit()
	await _test_charge_to_throw_and_upgrade_multipliers()
	await _test_thrown_humanoid_flight_collision_enemy_and_wall()
	await _test_throwable_object_cached_sphere_zero_per_frame_alloc()
	await _test_all_three_devastators_geometry_upgrades_and_pooled_vfx()

	await _teardown_arena()
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()
		BlacklightGameState.instance.set_meta("upgrade_modifiers", {})


func _setup_arena() -> void:
	_arena = Node3D.new()
	_arena.name = "ParityRegressionsArena"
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
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_meta("upgrade_modifiers", {})
	_player.velocity = Vector3.ZERO
	_player.global_position = pos
	_player.body_pivot.rotation = Vector3(0.0, yaw, 0.0)
	_player.camera_pivot.rotation = Vector3(deg_to_rad(_player.config.camera_initial_pitch_deg), yaw, 0.0)
	_player._camera_pitch = _player.camera_pivot.rotation.x
	_player.reset_visual_pose()
	_player.reset_camera_offset()
	_player.set_comfort_mode(false)
	_player.targeting_component.clear_lock()
	_player.health_component.reset_vitals()
	_player.power_component.unlock_all_powers()
	_player.power_component.equip_power(&"defensive", &"none")
	_player.power_component.select_power(&"fists")
	_player.state_machine.transition_to(&"IdleState")
	await step_physics(3)


func _test_grab_throw_civilian_traffic_car() -> void:
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)

	var car_scene: PackedScene = ResourceLoader.load("res://scenes/vehicles/nyc_traffic_car.tscn") as PackedScene
	assert_true(car_scene != null, "Regressions: Load nyc_traffic_car.tscn")
	if car_scene == null:
		return

	var car: CivilianTrafficCar = car_scene.instantiate() as CivilianTrafficCar
	car.traffic_enabled = false
	car.position = Vector3(0.0, 0.05, -2.0)
	_arena.add_child(car)
	await step_physics(3)

	var found: Node3D = _player.find_nearest_grabbable()
	_player.state_machine.transition_to(&"GrabState", {"target": car})
	await step_physics(2)

	var grab_st: GrabState = _player.state_machine.current_state as GrabState
	var was_grabbed: bool = grab_st != null and car.is_grabbed()
	var launch_vel: Vector3 = grab_st.throw_held_object() if grab_st != null else Vector3.ZERO
	await step_physics(3)

	var post_state: StringName = _player.state_machine.get_current_state_name()
	var still_grabbed: bool = car.is_grabbed()
	var in_flight: bool = car.is_thrown_in_flight()
	var car_layer: int = car.collision_layer
	var car_mask: int = car.collision_mask
	var layer_restored: bool = car_layer == 32 and car_mask == 1

	car.queue_free()
	await step_physics(2)

	assert_true(
		found == car
		and was_grabbed
		and launch_vel.length() > 10.0
		and post_state != &"GrabState"
		and not still_grabbed
		and in_flight
		and layer_restored,
		"Regressions: GrabState throws CivilianTrafficCar cleanly, exits GrabState, and restores Layer 6 collision",
		"found=%s grabbed=%s vel=%s state=%s still_grabbed=%s in_flight=%s layer=%d/%d" % [
			str(found == car), str(was_grabbed), str(launch_vel), String(post_state),
			str(still_grabbed), str(in_flight), car_layer, car_mask
		]
	)


func _test_grab_throw_civilian_car_hits_distant_enemy_zero_self_damage() -> void:
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)

	var car_scene: PackedScene = ResourceLoader.load("res://scenes/vehicles/nyc_traffic_car.tscn") as PackedScene
	assert_true(car_scene != null, "Wave 6: Load nyc_traffic_car.tscn for Player GrabState throw test")
	if car_scene == null:
		return

	var car: CivilianTrafficCar = car_scene.instantiate() as CivilianTrafficCar
	car.traffic_enabled = false
	car.position = Vector3(0.0, 0.05, -2.0)
	_arena.add_child(car)

	var distant_enemy := MockHumanoidEnemy.new()
	distant_enemy.max_hp = 200.0
	distant_enemy.position = Vector3(0.0, 0.05, -14.0)
	_arena.add_child(distant_enemy)
	await step_physics(3)

	var player_hp_before: float = _player.health_component.current_hp
	_player.state_machine.transition_to(&"GrabState", {"target": car})
	await step_physics(4)

	var grab_st: GrabState = _player.state_machine.current_state as GrabState
	var overhead_carry_ok: bool = (
		grab_st != null
		and car.is_grabbed()
		and car.global_position.y > _player.grab_hold_point.global_position.y + 1.5
	)

	var launch_vel: Vector3 = grab_st.throw_held_object(0.0) if grab_st != null else Vector3.ZERO
	var max_forward_dist: float = 0.0
	for _i: int in range(60):
		await get_tree().physics_frame
		if is_instance_valid(car):
			max_forward_dist = maxf(max_forward_dist, _player.global_position.z - car.global_position.z)
		if distant_enemy.hits_received >= 1:
			break

	var player_hp_after: float = _player.health_component.current_hp
	var player_unharmed: bool = is_equal_approx(player_hp_after, player_hp_before)
	var enemy_hits: int = distant_enemy.hits_received
	var enemy_hp: float = distant_enemy.current_hp
	var enemy_src: Node = distant_enemy.last_damage_source
	var enemy_hit: bool = enemy_hits >= 1 and enemy_hp < distant_enemy.max_hp
	var attributed_to_player: bool = enemy_src == _player

	car.queue_free()
	distant_enemy.queue_free()
	await step_physics(2)

	assert_true(
		overhead_carry_ok
		and launch_vel.length() > 10.0
		and player_unharmed
		and max_forward_dist > 4.0
		and enemy_hit
		and attributed_to_player,
		"Wave 6: Real Player GrabState throws CivilianTrafficCar >4m past player, deals 0 self-damage, and strikes distant enemy with Player damage source",
		"overhead=%s vel=%.1f p_hp=%.1f/%.1f fwd=%.2fm enemy_hits=%d enemy_hp=%.1f src=%s" % [
			str(overhead_carry_ok),
			launch_vel.length(),
			player_hp_after,
			player_hp_before,
			max_forward_dist,
			enemy_hits,
			enemy_hp,
			str(enemy_src),
		]
	)


func _test_grab_auto_consume_close_range_transition_order() -> void:
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)

	var victim := MockAutoConsumeVictim.new()
	victim.position = Vector3(0.0, 0.05, -1.8)
	_arena.add_child(victim)
	await step_physics(2)

	var transitions: Array[Dictionary] = []
	var on_state_changed: Callable = func(prev_st: StringName, curr_st: StringName) -> void:
		transitions.append({"prev": prev_st, "curr": curr_st})

	var bus: GameEventBus = GameEventBus.instance
	bus.player_state_changed.connect(on_state_changed)
	_player.state_machine.transition_to(&"GrabState", {"target": victim, "auto_consume": true})
	await step_physics(1)
	bus.player_state_changed.disconnect(on_state_changed)

	var actual_state: StringName = _player.state_machine.get_current_state_name()
	var exact_sequence_ok: bool = (
		transitions.size() == 2
		and transitions[0]["prev"] == &"IdleState"
		and transitions[0]["curr"] == &"GrabState"
		and transitions[1]["prev"] == &"GrabState"
		and transitions[1]["curr"] == &"ConsumeState"
	)

	_player.state_machine.transition_to(&"IdleState")
	victim.queue_free()
	await step_physics(2)

	assert_true(
		actual_state == &"ConsumeState"
		and exact_sequence_ok,
		"Regressions: GrabState.enter(auto_consume=true) <=2.5m emits exact causal sequence [IdleState->GrabState, GrabState->ConsumeState]",
		"actual=%s exact=%s transitions=%s" % [
			String(actual_state), str(exact_sequence_ok), str(transitions)
		]
	)


func _test_human_shield_frontal_absorb_rear_bypass_and_death_exit() -> void:
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)

	var victim := MockHumanoidEnemy.new()
	victim.max_hp = 80.0
	victim.position = Vector3(0.0, 0.05, -1.5)
	_arena.add_child(victim)

	var front_shooter := Node3D.new()
	front_shooter.position = Vector3(0.0, 1.0, -8.0) # Straight ahead (-Z, dot = 1.0)
	_arena.add_child(front_shooter)

	var cone_edge_shooter := Node3D.new()
	cone_edge_shooter.position = Vector3(4.5, 1.0, -5.5) # ~39 deg off forward (inside 120 deg cone, dot > 0.5)
	_arena.add_child(cone_edge_shooter)

	var rear_shooter := Node3D.new()
	rear_shooter.position = Vector3(0.0, 1.0, 8.0) # Behind player (+Z, dot = -1.0)
	_arena.add_child(rear_shooter)
	await step_physics(2)

	_player.state_machine.transition_to(&"GrabState", {"target": victim})
	await step_physics(2)
	var grab_st: GrabState = _player.state_machine.current_state as GrabState
	var player_hp_start: float = _player.health_component.current_hp

	# 1. Frontal hit (Dictionary) -> absorbed by held humanoid, player HP unchanged
	var frontal_dict: Dictionary = DamageInfo.create(30.0, front_shooter, &"aegis", Vector3(0.0, 1.0, -0.5)).to_dict()
	var front_absorbed: bool = grab_st.try_absorb_frontal_hit(frontal_dict)
	var hp_after_front: float = _player.health_component.current_hp
	var victim_hp_after_front: float = victim.current_hp

	# 2. Angled frontal hit (DamageInfo directly) -> still inside 120 deg cone -> absorbed
	var angled_info: DamageInfo = DamageInfo.create(20.0, cone_edge_shooter, &"aegis", Vector3(0.4, 1.0, -0.5))
	var angled_absorbed: bool = grab_st.try_absorb_frontal_hit(angled_info)
	var victim_hp_after_angled: float = victim.current_hp

	# 3. Rear hit -> outside frontal 120 deg cone -> bypasses human shield!
	var rear_dict: Dictionary = DamageInfo.create(25.0, rear_shooter, &"aegis", Vector3(0.0, 1.0, 0.5)).to_dict()
	var rear_absorbed: bool = grab_st.try_absorb_frontal_hit(rear_dict)
	var victim_hp_after_rear: float = victim.current_hp

	# 4. Lethal frontal hit kills victim -> absorbed (0 player damage) and exits GrabState cleanly
	var lethal_dict: Dictionary = DamageInfo.create(50.0, front_shooter, &"aegis", Vector3(0.0, 1.0, -0.5)).to_dict()
	var lethal_absorbed: bool = grab_st.try_absorb_frontal_hit(lethal_dict)
	await step_physics(1)
	var post_death_state: StringName = _player.state_machine.get_current_state_name()
	var victim_dead: bool = victim.is_dead()

	victim.queue_free()
	front_shooter.queue_free()
	cone_edge_shooter.queue_free()
	rear_shooter.queue_free()
	await step_physics(2)

	assert_true(
		front_absorbed
		and angled_absorbed
		and not rear_absorbed
		and lethal_absorbed
		and is_equal_approx(hp_after_front, player_hp_start)
		and is_equal_approx(victim_hp_after_front, 50.0)
		and is_equal_approx(victim_hp_after_angled, 30.0)
		and is_equal_approx(victim_hp_after_rear, 30.0)
		and victim_dead
		and post_death_state != &"GrabState",
		"Wave 3: Human Shield absorbs frontal 120 deg hits onto held humanoid (0 player HP loss), bypasses rear hits, and exits GrabState cleanly on victim death",
		"front=%s angled=%s rear=%s lethal=%s p_hp=%.1f/%.1f v_hp=%.1f/%.1f/%.1f dead=%s state=%s" % [
			str(front_absorbed), str(angled_absorbed), str(rear_absorbed), str(lethal_absorbed),
			hp_after_front, player_hp_start, victim_hp_after_front, victim_hp_after_angled,
			victim_hp_after_rear, str(victim_dead), String(post_death_state)
		]
	)


func _test_charge_to_throw_and_upgrade_multipliers() -> void:
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	var crate_scene: PackedScene = ResourceLoader.load("res://scenes/props/throwable_crate.tscn") as PackedScene
	var crate: ThrowableObject = crate_scene.instantiate() as ThrowableObject
	crate.position = Vector3(0.0, 0.05, -1.6)
	_arena.add_child(crate)
	await step_physics(3)

	# 1. Tap throw (charge = 0.0)
	_player.state_machine.transition_to(&"GrabState", {"target": crate})
	await step_physics(2)
	var grab_st: GrabState = _player.state_machine.current_state as GrabState
	var tap_vel: Vector3 = grab_st.throw_held_object(0.0)
	var tap_dmg_mult: float = grab_st.get_last_throw_damage_multiplier()
	await step_physics(2)

	# 2. Full Charge-to-Throw (hold attack_light for 0.65s+ -> release)
	crate.linear_velocity = Vector3.ZERO
	crate.angular_velocity = Vector3.ZERO
	crate.global_position = Vector3(0.0, 0.05, -1.6)
	await step_physics(2)
	_player.state_machine.transition_to(&"GrabState", {"target": crate})
	await step_physics(2)
	grab_st = _player.state_machine.current_state as GrabState

	var press_ev := InputEventAction.new()
	press_ev.action = &"attack_light"
	press_ev.pressed = true
	grab_st.handle_input(press_ev)
	await step_physics(44) # ~0.73s at 60Hz -> full 1.0 charge
	var peak_charge_ratio: float = grab_st.get_throw_charge_ratio()
	var charged_vel: Vector3 = grab_st.throw_held_object()
	var charged_dmg_mult: float = grab_st.get_last_throw_damage_multiplier()
	await step_physics(2)

	# 3. Upgrade multipliers: throw_impulse_mult = 1.45 & whipfist_range_mult = 1.25
	var base_whip_range: float = grab_st.get_effective_whipfist_grab_range()
	BlacklightGameState.instance.set_meta("upgrade_modifiers", {
		"throw_impulse_mult": 1.45,
		"whipfist_range_mult": 1.25,
	})
	var upgraded_whip_range: float = grab_st.get_effective_whipfist_grab_range()

	crate.linear_velocity = Vector3.ZERO
	crate.angular_velocity = Vector3.ZERO
	crate.global_position = Vector3(0.0, 0.05, -1.6)
	await step_physics(2)
	_player.state_machine.transition_to(&"GrabState", {"target": crate})
	await step_physics(2)
	grab_st = _player.state_machine.current_state as GrabState
	var upgraded_tap_vel: Vector3 = grab_st.throw_held_object(0.0)
	await step_physics(2)

	crate.queue_free()
	BlacklightGameState.instance.set_meta("upgrade_modifiers", {})
	await step_physics(2)

	var charge_speed_ratio: float = charged_vel.length() / maxf(tap_vel.length(), 0.01)
	var upgrade_speed_ratio: float = upgraded_tap_vel.length() / maxf(tap_vel.length(), 0.01)
	var whip_range_ratio: float = upgraded_whip_range / maxf(base_whip_range, 0.01)

	assert_true(
		peak_charge_ratio >= 0.99
		and charge_speed_ratio >= 1.50
		and charged_dmg_mult >= 1.45
		and is_equal_approx(tap_dmg_mult, 1.0)
		and absf(upgrade_speed_ratio - 1.45) < 0.05
		and absf(whip_range_ratio - 1.25) < 0.05,
		"Wave 3: Charge-to-throw scales speed (~1.55x) & damage (~1.5x) over 0.65s, respecting throw_impulse_mult and whipfist_range_mult",
		"peak=%.2f tap=%.1f charged=%.1f (x%.2f) dmg_m=%.2f upg_v=%.1f (x%.2f) whip=%.1f->%.1f" % [
			peak_charge_ratio, tap_vel.length(), charged_vel.length(), charge_speed_ratio,
			charged_dmg_mult, upgraded_tap_vel.length(), upgrade_speed_ratio,
			base_whip_range, upgraded_whip_range
		]
	)


func _test_thrown_humanoid_flight_collision_enemy_and_wall() -> void:
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	# Level camera pitch so throw flies cleanly straight ahead toward target enemy.
	_player.camera_pivot.rotation = Vector3(0.0, 0.0, 0.0)
	_player._camera_pitch = 0.0

	var thrown_victim := MockHumanoidEnemy.new()
	thrown_victim.max_hp = 200.0
	thrown_victim.position = Vector3(0.0, 0.05, -1.5)
	_arena.add_child(thrown_victim)

	var target_enemy := MockHumanoidEnemy.new()
	target_enemy.max_hp = 200.0
	target_enemy.position = Vector3(0.0, 0.05, -6.5)
	_arena.add_child(target_enemy)
	await step_physics(3)

	_player.state_machine.transition_to(&"GrabState", {"target": thrown_victim})
	await step_physics(2)
	var grab_st: GrabState = _player.state_machine.current_state as GrabState
	var launch_vel: Vector3 = grab_st.throw_held_object(0.5)

	for _i: int in range(45):
		await get_tree().physics_frame
		if target_enemy.hits_received > 0 and thrown_victim.hits_received > 0:
			break

	var enemy_hit_ok: bool = target_enemy.hits_received >= 1 and target_enemy.current_hp < target_enemy.max_hp
	var victim_hit_ok: bool = thrown_victim.hits_received >= 1 and thrown_victim.current_hp < thrown_victim.max_hp

	thrown_victim.queue_free()
	target_enemy.queue_free()
	await step_physics(2)

	# Also verify Layer 1 Wall splat impact damages thrown humanoid
	await _reset_player(Vector3(20.0, 0.05, 0.0), 0.0)
	_player.camera_pivot.rotation = Vector3(0.0, 0.0, 0.0)
	_player._camera_pitch = 0.0

	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var w_col := CollisionShape3D.new()
	var w_box := BoxShape3D.new()
	w_box.size = Vector3(8.0, 6.0, 1.0)
	w_col.shape = w_box
	wall.add_child(w_col)
	wall.position = Vector3(20.0, 3.0, -5.5)
	_arena.add_child(wall)

	var wall_victim := MockHumanoidEnemy.new()
	wall_victim.max_hp = 200.0
	wall_victim.position = Vector3(20.0, 0.05, -1.5)
	_arena.add_child(wall_victim)
	await step_physics(3)

	_player.state_machine.transition_to(&"GrabState", {"target": wall_victim})
	await step_physics(2)
	grab_st = _player.state_machine.current_state as GrabState
	grab_st.throw_held_object(0.5)
	for _j: int in range(45):
		await get_tree().physics_frame
		if wall_victim.hits_received > 0:
			break

	var wall_splat_ok: bool = wall_victim.hits_received >= 1 and wall_victim.current_hp < wall_victim.max_hp

	wall.queue_free()
	wall_victim.queue_free()
	await step_physics(2)

	assert_true(
		launch_vel.length() > 20.0 and enemy_hit_ok and victim_hit_ok and wall_splat_ok,
		"Wave 3: Thrown CharacterBody3D humanoid tracks flight and deals impact damage to both struck enemy and thrown victim (plus wall splat)",
		"vel=%.1f enemy_hit=%s victim_hit=%s wall_splat=%s" % [
			launch_vel.length(), str(enemy_hit_ok), str(victim_hit_ok), str(wall_splat_ok)
		]
	)


func _test_throwable_object_cached_sphere_zero_per_frame_alloc() -> void:
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	var crate_scene: PackedScene = ResourceLoader.load("res://scenes/props/throwable_crate.tscn") as PackedScene
	var crate: ThrowableObject = crate_scene.instantiate() as ThrowableObject
	crate.position = Vector3(0.0, 2.0, -2.0)
	_arena.add_child(crate)
	await step_physics(2)

	var shape_before: SphereShape3D = crate.get_cached_proximity_shape()
	var allocs_before: int = crate.get_proximity_shape_alloc_count()

	crate.throw_with_velocity(Vector3(0.0, 4.0, -26.0), _player, 0.0)
	await step_physics(18)

	var shape_after: SphereShape3D = crate.get_cached_proximity_shape()
	var allocs_after: int = crate.get_proximity_shape_alloc_count()

	crate.queue_free()
	await step_physics(2)

	assert_true(
		shape_before != null
		and shape_after == shape_before
		and allocs_before == 1
		and allocs_after == 1,
		"Wave 3: ThrowableObject reuses single cached SphereShape3D across thrown flight (zero per-frame allocations)",
		"same_ref=%s allocs=%d->%d" % [str(shape_after == shape_before), allocs_before, allocs_after]
	)


func _run_devastator_cast(dev_id: StringName) -> void:
	_player.health_component.reset_vitals()
	_player.health_component.add_critical_mass(1.0)
	_player.state_machine.transition_to(&"DevastatorState", {"devastator_id": dev_id})
	for _i: int in range(65):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"DevastatorState":
			break


func _test_all_three_devastators_geometry_upgrades_and_pooled_vfx() -> void:
	var spawner := CombatVfxSpawner.new()
	spawner.max_active_vfx = 16
	_arena.add_child(spawner)
	var vfx_allocs_before: int = int(spawner.get_cached_resource_stats().get("alloc_count", -1))

	# --- 1. Groundspike Graveyard (r=14m ground-level radial): hits ground enemy at 10m, MISSES airborne heli at y=16m ---
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	var heli_scene: PackedScene = ResourceLoader.load("res://scenes/vehicles/aegis_heli.tscn") as PackedScene
	var heli: AttackHelicopter = heli_scene.instantiate() as AttackHelicopter
	heli.ai_enabled = false
	heli.position = Vector3(0.0, 16.0, -4.0)
	_arena.add_child(heli)

	var ground_near := MockHumanoidEnemy.new()
	ground_near.max_hp = 500.0
	ground_near.position = Vector3(0.0, 0.05, -10.0)
	_arena.add_child(ground_near)
	await step_physics(3)

	var heli_hp_before_gs: float = heli.current_hp
	await _run_devastator_cast(&"groundspike_graveyard")
	var gs_hit_ground: bool = ground_near.total_damage_taken > 100.0
	var gs_missed_heli: bool = is_equal_approx(heli.current_hp, heli_hp_before_gs)
	var gs_base_damage: float = ground_near.total_damage_taken

	# --- 2. Tendril Barrage (r=22m full 3D sphere): hits BOTH airborne heli at y=16m AND far ground enemy at 18m ---
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	heli.global_position = Vector3(0.0, 16.0, -4.0)
	heli.velocity = Vector3.ZERO
	var ground_far := MockHumanoidEnemy.new()
	ground_far.max_hp = 500.0
	ground_far.position = Vector3(18.0, 0.05, 0.0)
	_arena.add_child(ground_far)
	await step_physics(3)

	var heli_hp_before_tb: float = heli.current_hp
	await _run_devastator_cast(&"tendril_barrage")
	var tb_hit_heli: bool = heli.current_hp < heli_hp_before_tb - 80.0
	var tb_hit_far_ground: bool = ground_far.total_damage_taken > 80.0

	heli.queue_free()
	ground_near.queue_free()
	ground_far.queue_free()
	await step_physics(2)

	# --- 3. Critical Pain (28m frontal beam r=3.2m): hits target at 24m forward, MISSES behind & wide side ---
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	var front_24m := MockHumanoidEnemy.new()
	front_24m.max_hp = 800.0
	front_24m.position = Vector3(0.0, 0.05, -24.0)
	_arena.add_child(front_24m)

	var behind_target := MockHumanoidEnemy.new()
	behind_target.max_hp = 500.0
	behind_target.position = Vector3(0.0, 0.05, 5.0)
	_arena.add_child(behind_target)

	var side_target := MockHumanoidEnemy.new()
	side_target.max_hp = 500.0
	side_target.position = Vector3(11.0, 0.05, -10.0)
	_arena.add_child(side_target)
	await step_physics(3)

	await _run_devastator_cast(&"critical_pain")
	var cp_hit_front_24m: bool = front_24m.total_damage_taken >= 300.0
	var cp_missed_behind: bool = behind_target.hits_received == 0
	var cp_missed_side: bool = side_target.hits_received == 0

	front_24m.queue_free()
	behind_target.queue_free()
	side_target.queue_free()
	await step_physics(2)

	# --- 4. Upgrade scaling: devastator_damage_mult=1.5 & devastator_radius_mult=1.25 ---
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)
	BlacklightGameState.instance.set_meta("upgrade_modifiers", {
		"devastator_damage_mult": 1.5,
		"devastator_radius_mult": 1.25,
	})
	var upg_near := MockHumanoidEnemy.new()
	upg_near.max_hp = 900.0
	upg_near.position = Vector3(0.0, 0.05, -10.0)
	_arena.add_child(upg_near)

	var upg_outer := MockHumanoidEnemy.new()
	upg_outer.max_hp = 900.0
	upg_outer.position = Vector3(0.0, 0.05, -16.0) # Outside base 14.0m, inside 14.0 * 1.25 = 17.5m
	_arena.add_child(upg_outer)
	await step_physics(3)

	await _run_devastator_cast(&"groundspike_graveyard")
	var dmg_scaled_ok: bool = upg_near.total_damage_taken >= gs_base_damage * 1.40
	var radius_scaled_ok: bool = upg_outer.total_damage_taken > 100.0

	upg_near.queue_free()
	upg_outer.queue_free()
	BlacklightGameState.instance.set_meta("upgrade_modifiers", {})

	# --- 5. Pooled VFX verification for all 3 Devastators ---
	var vfx_allocs_after: int = int(spawner.get_cached_resource_stats().get("alloc_count", -1))
	var vfx_counts_ok: bool = (
		int(spawner.spawn_counts.get("devastator_groundspike", 0)) >= 2
		and int(spawner.spawn_counts.get("devastator_tendril_barrage", 0)) >= 1
		and int(spawner.spawn_counts.get("devastator_critical_pain", 0)) >= 1
	)
	var vfx_no_colliders: bool = not subtree_has_collider(spawner)
	spawner.clear_active_vfx()
	spawner.queue_free()
	await step_physics(2)

	assert_true(
		gs_hit_ground and gs_missed_heli and tb_hit_heli and tb_hit_far_ground,
		"Wave 3: Groundspike Graveyard hits ground targets & misses airborne heli (y=16m); Tendril Barrage (3D sphere r=22m) hits airborne heli & 18m targets",
		"gs_gnd=%s gs_miss_heli=%s tb_heli=%s tb_far=%s" % [
			str(gs_hit_ground), str(gs_missed_heli), str(tb_hit_heli), str(tb_hit_far_ground)
		]
	)
	assert_true(
		cp_hit_front_24m and cp_missed_behind and cp_missed_side,
		"Wave 3: Critical Pain (28m frontal beam) devastates target at 24m forward (>=300 dmg) while missing rear & side targets",
		"front_24m=%s behind_miss=%s side_miss=%s" % [
			str(cp_hit_front_24m), str(cp_missed_behind), str(cp_missed_side)
		]
	)
	assert_true(
		dmg_scaled_ok and radius_scaled_ok and vfx_counts_ok and vfx_no_colliders and vfx_allocs_after == vfx_allocs_before,
		"Wave 3: Devastators scale with devastator_damage_mult & devastator_radius_mult and spawn pooled zero-alloc, zero-collider VFX for all 3 types",
		"dmg_ok=%s rad_ok=%s vfx_ok=%s no_col=%s allocs=%d->%d" % [
			str(dmg_scaled_ok), str(radius_scaled_ok), str(vfx_counts_ok), str(vfx_no_colliders),
			vfx_allocs_before, vfx_allocs_after
		]
	)
