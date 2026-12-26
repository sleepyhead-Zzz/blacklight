extends TestSuiteBase

## Track 2B Headless Test Suite:
## Verifies all 8 PowerConfigs, biomass weapon/armor BoneAttachment3D mounting (zero idle glow,
## zero colliders in VisualRoot), Disguise model swap, Layer 4 active-window hitbox & single-hit dedup,
## non-blocking HitstopController, Whipfist range, GroundPound radial AoE, Devastator Critical Mass,
## Layer 6 Grab/Throw + Musclemass multiplier, and TargetingComponent hard lock-on.

var _arena: Node3D = null
var _player: Player = null


func suite_name() -> String:
	return "powers_combat"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	_setup_arena()
	if _player == null:
		assert_true(false, "Track 2B: Instantiate Player in test arena")
		return

	await step_physics(10)

	_test_power_resources_and_collision_contracts()
	await _test_power_morph_weapons_armor_and_disguise_swap()
	await _test_melee_attack_window_dedup_hitstop_and_whipfist()
	await _test_true_hitstop_pauses_visuals_and_target_while_camera_works()
	await _test_distinct_power_combos_charge_moves_and_air_attacks()
	await _test_active_shield_block_and_power_config_fields()
	await _test_devastator_cycling_and_trigger_forwarding()
	await _test_combat_upgrade_modifiers_live_scaling()
	await _test_ground_pound_dive_and_radial_aoe()
	await _test_devastator_critical_mass_and_eruption()
	await _test_grab_carry_musclemass_throw_and_impact()
	await _test_targeting_lock_on_and_auto_clear()

	_teardown_arena()
	if BlacklightGameState.instance != null:
		if BlacklightGameState.instance.has_meta("upgrade_modifiers"):
			BlacklightGameState.instance.remove_meta("upgrade_modifiers")
		BlacklightGameState.instance.reset_to_defaults()


func _setup_arena() -> void:
	_arena = Node3D.new()
	_arena.name = "CombatTestArena"
	add_child(_arena)

	var floor_body := StaticBody3D.new()
	floor_body.name = "ArenaFloor"
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var floor_col := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(120.0, 1.0, 120.0)
	floor_col.shape = floor_box
	floor_col.position = Vector3(0.0, -0.5, 0.0)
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


func _reset_combat_player(pos: Vector3, yaw: float = 0.0) -> void:
	release_all_inputs()
	_player.velocity = Vector3.ZERO
	_player.global_position = pos
	_player.body_pivot.rotation = Vector3(0.0, yaw, 0.0)
	_player.camera_pivot.rotation = Vector3(0.0, yaw, 0.0)
	_player.reset_visual_pose()
	_player.reset_camera_offset()
	_player.health_component.reset_vitals()
	_player.hitstop_controller.clear()
	_player.targeting_component.clear_lock()
	_player.state_machine.transition_to(&"IdleState")


func _spawn_dummy(pos: Vector3, hp: float = 100.0, armor: float = 0.0) -> TrainingDummy:
	var dummy_scene: PackedScene = ResourceLoader.load("res://scenes/entities/training_dummy.tscn") as PackedScene
	var dummy: TrainingDummy = dummy_scene.instantiate() as TrainingDummy
	dummy.max_hp = hp
	dummy.armor_mitigation = armor
	dummy.position = pos
	_arena.add_child(dummy)
	return dummy


func _test_power_resources_and_collision_contracts() -> void:
	var pc: BiomassPowerComponent = _player.power_component
	var expected_ids: Array[StringName] = [
		&"fists", &"claws", &"blade", &"hammerfist", &"whipfist", &"musclemass", &"shield", &"armor"
	]
	var all_loaded: bool = pc != null
	for pid: StringName in expected_ids:
		if pc == null or pc.get_power_config(pid) == null:
			all_loaded = false
	assert_true(
		all_loaded,
		"Track 2B: All 8 PowerConfig .tres resources load cleanly in BiomassPowerComponent"
	)

	var hitbox: Area3D = _player.combat_component.hitbox_area if _player.combat_component != null else null
	assert_true(
		_player.collision_layer == 2
		and _player.collision_mask == 1
		and hitbox != null
		and hitbox.collision_layer == 8
		and hitbox.collision_mask == 36
		and not hitbox.monitoring
		and not subtree_has_collider(_player.visual_root),
		"Track 2B: Player keeps Layer 2/Mask 1, HitboxArea is Layer 4 disabled at rest, VisualRoot has 0 colliders",
		"p_layer=%d p_mask=%d hb_layer=%d hb_mon=%s" % [
			_player.collision_layer,
			_player.collision_mask,
			hitbox.collision_layer if hitbox != null else -1,
			str(hitbox.monitoring) if hitbox != null else "null",
		]
	)


func _test_power_morph_weapons_armor_and_disguise_swap() -> void:
	var pc: BiomassPowerComponent = _player.power_component
	var vc: PlayerVisualController = _player.visual_root as PlayerVisualController
	pc.unlock_all_powers()

	var power_events: Array[String] = []
	var on_power: Callable = func(slot: StringName, pid: StringName) -> void:
		power_events.append("%s:%s" % [String(slot), String(pid)])
	if GameEventBus.instance != null:
		GameEventBus.instance.power_changed.connect(on_power)

	assert_true(pc.select_power(&"claws"), "Track 2B: Equipping unlocked Claws succeeds")
	await step_physics(2)
	var claw_nodes: Array[Node3D] = vc.get_active_weapon_nodes()
	var claw_clean: bool = not subtree_has_collider(_player.visual_root)

	pc.select_power(&"blade")
	await step_physics(2)
	var blade_nodes: Array[Node3D] = vc.get_active_weapon_nodes()

	pc.select_power(&"armor")
	await step_physics(2)
	var armor_nodes: Array[Node3D] = vc.get_active_weapon_nodes()
	var visual_clean_after_morphs: bool = not subtree_has_collider(_player.visual_root)

	# Verify Armor 65% damage mitigation vs unarmored baseline.
	_player.health_component.reset_vitals()
	var raw_hit: DamageInfo = DamageInfo.create(50.0, null, &"aegis", Vector3.ZERO, Vector3.ZERO, &"bullet", 0.0, 0.0)
	_player.apply_damage(raw_hit)
	var hp_after_armor_hit: float = _player.health_component.current_hp

	pc.select_power(&"shield")
	_player.health_component.reset_vitals()
	_player.apply_damage(raw_hit)
	var hp_after_shield_hit: float = _player.health_component.current_hp

	pc.equip_power(&"defensive", &"none")
	pc.select_power(&"fists")
	if GameEventBus.instance != null and GameEventBus.instance.power_changed.is_connected(on_power):
		GameEventBus.instance.power_changed.disconnect(on_power)

	assert_true(
		claw_nodes.size() >= 2 and blade_nodes.size() >= 1 and armor_nodes.size() >= 2 and claw_clean and visual_clean_after_morphs,
		"Track 2B: Claws/Blade/Armor remodeled GLBs mount on BoneAttachment3D with 0 colliders in VisualRoot",
		"claws=%d blade=%d armor=%d clean=%s" % [claw_nodes.size(), blade_nodes.size(), armor_nodes.size(), str(visual_clean_after_morphs)]
	)
	assert_true(
		hp_after_armor_hit > 80.0 and hp_after_shield_hit > 70.0 and hp_after_armor_hit > hp_after_shield_hit,
		"Track 2B: Armor (65%) and Shield (45%) mitigate incoming DamageInfo accurately",
		"hp_armor=%.1f hp_shield=%.1f" % [hp_after_armor_hit, hp_after_shield_hit]
	)
	assert_true(
		power_events.has("offensive:claws") and power_events.has("offensive:blade") and power_events.has("defensive:armor"),
		"Track 2B: Morphing powers broadcasts EventBus.power_changed",
		"events=%s" % str(power_events)
	)

	# Verify Disguise visual model swap & revert back to Subject Zero.
	var trooper_path: String = "res://assets/remodeled/characters/aegis/aegis_trooper.glb"
	if ResourceLoader.exists(trooper_path):
		var swapped_in: bool = _player.set_disguise_visual(trooper_path)
		var disguise_clean: bool = not subtree_has_collider(_player.visual_root) and vc._anim_player != null and vc._anim_player.has_animation(&"Idle")
		var swapped_back: bool = _player.set_disguise_visual("")
		var hero_back_clean: bool = not subtree_has_collider(_player.visual_root) and vc._skeleton != null
		assert_true(
			swapped_in and disguise_clean and swapped_back and hero_back_clean,
			"Track 2B: Player.set_disguise_visual swaps to Aegis rig and reverts to Subject Zero with 0 colliders"
		)


func _test_melee_attack_window_dedup_hitstop_and_whipfist() -> void:
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.unlock_all_powers()
	_player.power_component.select_power(&"claws")
	await step_physics(4)

	var dummy: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -1.9), 150.0, 0.0)
	await step_physics(6)

	var attack_events: Array[StringName] = []
	var damage_events: Array[Dictionary] = []
	var on_attack: Callable = func(_a: Node, _t: StringName, pid: StringName) -> void:
		attack_events.append(pid)
	var on_dmg: Callable = func(target: Node, d: Dictionary) -> void:
		if target == dummy:
			damage_events.append(d)

	GameEventBus.instance.attack_performed.connect(on_attack)
	GameEventBus.instance.damage_dealt.connect(on_dmg)

	var before_hitstop: int = _player.hitstop_controller.hitstop_trigger_count
	var hitbox_was_off_before: bool = not _player.combat_component.is_hitbox_active()
	var saw_hitbox_on: bool = false
	var time_scale_remained_one: bool = true

	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"light", "combo_step": 1})
	for _i: int in range(45):
		await get_tree().physics_frame
		if _player.combat_component.is_hitbox_active():
			saw_hitbox_on = true
		if not is_equal_approx(Engine.time_scale, 1.0):
			time_scale_remained_one = false
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break

	var hitbox_off_after: bool = not _player.combat_component.is_hitbox_active()
	var hitstop_delta: int = _player.hitstop_controller.hitstop_trigger_count - before_hitstop

	GameEventBus.instance.attack_performed.disconnect(on_attack)
	GameEventBus.instance.damage_dealt.disconnect(on_dmg)

	assert_true(
		hitbox_was_off_before and saw_hitbox_on and hitbox_off_after,
		"Track 2B: AttackState activates Layer 4 PlayerHitbox strictly during active window and disables on exit",
		"before_off=%s saw_on=%s after_off=%s" % [str(hitbox_was_off_before), str(saw_hitbox_on), str(hitbox_off_after)]
	)
	assert_true(
		dummy.total_hits_received == 1 and dummy.current_hp < dummy.max_hp and damage_events.size() == 1 and attack_events == [&"claws"],
		"Track 2B: Single melee swing hits Layer 3 target exactly once (deduplicated) and emits combat EventBus signals",
		"hits=%d hp=%.1f dmg_ev=%d atk_ev=%s" % [dummy.total_hits_received, dummy.current_hp, damage_events.size(), str(attack_events)]
	)
	assert_true(
		hitstop_delta == 1 and time_scale_remained_one,
		"Track 2B: Melee impact triggers local HitstopController exactly once without mutating global Engine.time_scale",
		"hitstop_delta=%d time_scale_one=%s" % [hitstop_delta, str(time_scale_remained_one)]
	)

	dummy.queue_free()
	await step_physics(2)

	# Verify Whipfist reaches a far target at 7.5m.
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.select_power(&"whipfist")
	var far_dummy: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -7.5), 100.0, 0.0)
	await step_physics(6)
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"heavy", "combo_step": 1})
	for _i: int in range(55):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break
	assert_true(
		far_dummy.total_hits_received == 1 and far_dummy.current_hp < far_dummy.max_hp,
		"Track 2B: Whipfist long-range sweep hits target at 7.5m",
		"hits=%d hp=%.1f" % [far_dummy.total_hits_received, far_dummy.current_hp]
	)
	far_dummy.queue_free()
	await step_physics(2)


func _test_ground_pound_dive_and_radial_aoe() -> void:
	_reset_combat_player(Vector3(0.0, 14.0, 0.0), 0.0)
	_player.power_component.select_power(&"hammerfist")

	var dummy: TrainingDummy = _spawn_dummy(Vector3(3.2, 0.05, 0.0), 200.0, 0.0)
	var crate_scene: PackedScene = ResourceLoader.load("res://scenes/props/throwable_crate.tscn") as PackedScene
	var crate: ThrowableObject = crate_scene.instantiate() as ThrowableObject
	crate.position = Vector3(-3.0, 0.05, 0.0)
	_arena.add_child(crate)
	await step_physics(4)

	var start_crate_x: float = crate.global_position.x
	var heavy_fired: Array[float] = []
	var on_heavy: Callable = func(_p: Vector3, ratio: float) -> void:
		heavy_fired.append(ratio)
	GameEventBus.instance.player_heavy_landed.connect(on_heavy)

	_player.state_machine.transition_to(&"GroundPoundState")
	for _i: int in range(95):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"GroundPoundState":
			break
	await step_physics(8)

	GameEventBus.instance.player_heavy_landed.disconnect(on_heavy)

	assert_true(
		not heavy_fired.is_empty() and dummy.current_hp < dummy.max_hp and crate.global_position.x < start_crate_x - 0.35,
		"Track 2B: GroundPoundState slams from midair, emits heavy landing, damages Layer 3 enemy, and blasts Layer 6 crate outward",
		"heavy=%d dummy_hp=%.1f crate_dx=%.2f" % [heavy_fired.size(), dummy.current_hp, crate.global_position.x - start_crate_x]
	)
	dummy.queue_free()
	crate.queue_free()
	await step_physics(2)


func _test_devastator_critical_mass_and_eruption() -> void:
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	await step_physics(4)

	assert_true(
		not _player.health_component.can_use_devastator(),
		"Track 2B: Devastator is gated when Critical Mass is 0.0"
	)

	# Prototype 1 authentic Critical Mass blue overcharge buffer: absorbs damage before core red HP!
	_player.health_component.reset_vitals()
	_player.health_component.add_critical_mass(1.0) # 50 HP buffer at default capacity
	_player.health_component.invulnerable_timer = 0.0
	_player.apply_damage(DamageInfo.create(30.0, null, &"aegis", Vector3.ZERO, Vector3.ZERO, &"bullet", 0.0, 0.0))
	var hp_after_buffer_hit: float = _player.health_component.current_hp
	var cm_after_buffer_hit: float = _player.health_component.critical_mass
	_player.health_component.invulnerable_timer = 0.0
	_player.apply_damage(DamageInfo.create(30.0, null, &"aegis", Vector3.ZERO, Vector3.ZERO, &"bullet", 0.0, 0.0))
	var hp_after_overflow_hit: float = _player.health_component.current_hp
	var cm_after_overflow_hit: float = _player.health_component.critical_mass
	assert_true(
		is_equal_approx(hp_after_buffer_hit, 100.0)
		and is_equal_approx(cm_after_buffer_hit, 0.4)
		and is_equal_approx(hp_after_overflow_hit, 90.0)
		and is_equal_approx(cm_after_overflow_hit, 0.0),
		"Track 2B: Critical Mass blue overcharge buffer absorbs incoming damage before core red HP",
		"hit1=(hp=%.1f,cm=%.2f) hit2=(hp=%.1f,cm=%.2f)" % [hp_after_buffer_hit, cm_after_buffer_hit, hp_after_overflow_hit, cm_after_overflow_hit]
	)

	# Adrenaline Surge: one-shot emergency Devastator at <=25% HP, locked out until HP recovers; dead player rejected!
	_player.health_component.reset_vitals()
	_player.health_component.current_hp = 20.0
	var surge_ready: bool = _player.health_component.is_adrenaline_surge_active() and _player.health_component.can_use_devastator()
	var surge_first_ok: bool = _player.health_component.consume_critical_mass()
	var surge_second_blocked: bool = (not _player.health_component.can_use_devastator()) and (not _player.health_component.consume_critical_mass())
	_player.health_component.heal(40.0) # Recover above threshold re-arms Adrenaline Surge
	_player.health_component.current_hp = 20.0
	var surge_rearmed: bool = _player.health_component.is_adrenaline_surge_active()
	_player.health_component.is_dead_flag = true
	_player.health_component.current_hp = 0.0
	var dead_rejected: bool = (not _player.health_component.can_use_devastator()) and (not _player.health_component.consume_critical_mass())
	assert_true(
		surge_ready and surge_first_ok and surge_second_blocked and surge_rearmed and dead_rejected,
		"Track 2B: Adrenaline Surge grants one-shot low-HP Devastator, re-arms on heal, and rejects dead players",
		"ready=%s first=%s blocked=%s rearmed=%s dead_rej=%s" % [
			str(surge_ready), str(surge_first_ok), str(surge_second_blocked), str(surge_rearmed), str(dead_rejected)
		]
	)
	_player.health_component.reset_vitals()

	var dummy: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -6.0), 140.0, 0.5)
	await step_physics(4)

	var dev_events: Array[StringName] = []
	var on_dev: Callable = func(dev_id: StringName, _pos: Vector3, _r: float) -> void:
		dev_events.append(dev_id)
	GameEventBus.instance.devastator_triggered.connect(on_dev)

	_player.health_component.add_critical_mass(1.0)
	_player.state_machine.transition_to(&"DevastatorState", {"devastator_id": &"groundspike_graveyard"})
	for _i: int in range(70):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"DevastatorState":
			break

	GameEventBus.instance.devastator_triggered.disconnect(on_dev)

	assert_true(
		is_equal_approx(_player.health_component.critical_mass, 0.0)
		and dev_events == [&"groundspike_graveyard"]
		and dummy.is_dead(),
		"Track 2B: DevastatorState consumes Critical Mass, emits devastator_triggered, and obliterates armored target in radius",
		"cm=%.2f events=%s dummy_hp=%.1f dead=%s" % [_player.health_component.critical_mass, str(dev_events), dummy.current_hp, str(dummy.is_dead())]
	)
	dummy.queue_free()
	await step_physics(2)


func _test_grab_carry_musclemass_throw_and_impact() -> void:
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.unlock_all_powers()
	await step_physics(4)

	var crate_scene: PackedScene = ResourceLoader.load("res://scenes/props/throwable_crate.tscn") as PackedScene
	var car_scene: PackedScene = ResourceLoader.load("res://scenes/props/throwable_car.tscn") as PackedScene
	var crate: ThrowableObject = crate_scene.instantiate() as ThrowableObject
	var car: ThrowableObject = car_scene.instantiate() as ThrowableObject
	crate.position = Vector3(0.0, 0.05, -1.6)
	car.position = Vector3(12.0, 0.05, -12.0)
	_arena.add_child(crate)
	_arena.add_child(car)
	await step_physics(4)

	var car_visual: Node = car.get_node_or_null("VisualSlot")
	var crate_visual: Node = crate.get_node_or_null("VisualSlot")
	assert_true(
		crate.collision_layer == 32
		and car.collision_layer == 32
		and not subtree_has_collider(crate_visual)
		and not subtree_has_collider(car_visual),
		"Track 2B: ThrowableCrate & ThrowableCar are Layer 6 RigidBody3Ds with collider-free remodeled VisualSlots"
	)

	var dummy: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -6.5), 180.0, 0.0)
	await step_physics(4)

	var grab_events: Array[Node3D] = []
	var throw_speeds: Array[float] = []
	var on_grab: Callable = func(_g: Node, t: Node3D) -> void:
		grab_events.append(t)
	var on_throw: Callable = func(_g: Node, _t: Node3D, vel: Vector3) -> void:
		throw_speeds.append(vel.length())
	GameEventBus.instance.object_grabbed.connect(on_grab)
	GameEventBus.instance.object_thrown.connect(on_throw)

	_player.power_component.select_power(&"musclemass")
	_player.targeting_component.acquire_lock()
	_player.state_machine.transition_to(&"GrabState", {"target": crate})
	await step_physics(4)

	var carried_ok: bool = (
		_player.state_machine.get_current_state_name() == &"GrabState"
		and crate.is_grabbed()
		and grab_events.size() == 1
	)

	var grab_state: GrabState = _player.state_machine.current_state as GrabState
	var launch_vel: Vector3 = grab_state.throw_held_object()
	for _i: int in range(45):
		await get_tree().physics_frame
		if dummy.total_hits_received > 0:
			break

	GameEventBus.instance.object_grabbed.disconnect(on_grab)
	GameEventBus.instance.object_thrown.disconnect(on_throw)

	assert_true(
		carried_ok
		and launch_vel.length() > 35.0
		and throw_speeds.size() == 1
		and dummy.total_hits_received >= 1
		and dummy.current_hp < dummy.max_hp,
		"Track 2B: GrabState picks up Layer 6 crate, Musclemass boosts throw speed (>35 m/s), and impact damages Layer 3 enemy",
		"carried=%s speed=%.1f hits=%d hp=%.1f" % [str(carried_ok), launch_vel.length(), dummy.total_hits_received, dummy.current_hp]
	)

	crate.queue_free()
	car.queue_free()
	dummy.queue_free()
	await step_physics(2)


func _test_targeting_lock_on_and_auto_clear() -> void:
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	var near_center: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -10.0), 50.0, 0.0)
	var far_side: TrainingDummy = _spawn_dummy(Vector3(14.0, 0.05, -22.0), 50.0, 0.0)
	await step_physics(4)

	var lock_history: Array[Node3D] = []
	var on_lock: Callable = func(t: Node3D) -> void:
		lock_history.append(t)
	GameEventBus.instance.target_lock_changed.connect(on_lock)

	var first_lock: Node3D = _player.targeting_component.toggle_lock_on()
	var after_toggle_off: Node3D = _player.targeting_component.toggle_lock_on()
	var re_locked: Node3D = _player.targeting_component.toggle_lock_on()
	# Killing locked target must auto-clear lock on next physics tick.
	near_center.apply_damage(DamageInfo.create(999.0, _player, &"player"))
	await step_physics(2)
	var after_kill_lock: Node3D = _player.targeting_component.get_locked_target()

	GameEventBus.instance.target_lock_changed.disconnect(on_lock)

	assert_true(
		first_lock == near_center
		and after_toggle_off == null
		and re_locked == near_center
		and after_kill_lock == null
		and lock_history.size() >= 4,
		"Track 2B: TargetingComponent locks nearest centered Layer 3 target, toggles off, and auto-clears on target death",
		"first=%s off=%s kill_lock=%s hist=%d" % [str(first_lock), str(after_toggle_off), str(after_kill_lock), lock_history.size()]
	)

	near_center.queue_free()
	far_side.queue_free()
	await step_physics(2)


func _test_true_hitstop_pauses_visuals_and_target_while_camera_works() -> void:
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.unlock_all_powers()
	_player.power_component.select_power(&"blade")
	await step_physics(4)

	var vc: PlayerVisualController = _player.visual_root as PlayerVisualController
	var dummy: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -2.1), 400.0, 0.0)
	var pause_probe := _HitstopProbeActor.new()
	_arena.add_child(pause_probe)
	await step_physics(4)

	# 1. Verify single-triggered hitstop on actual melee impact & PlayerVisualController pause + camera orbit responsiveness
	var bus_hits: Array[float] = []
	var on_hs: Callable = func(dur: float, _actors: Array) -> void:
		bus_hits.append(dur)
	GameEventBus.instance.hitstop_requested.connect(on_hs)

	var before_count: int = _player.hitstop_controller.hitstop_trigger_count
	var saw_vc_paused: bool = false
	var cam_rotated_during_hitstop: bool = false
	var yaw_before_hs: float = _player.camera_pivot.rotation.y

	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"heavy", "combo_step": 1, "skip_charge": true})
	for _i: int in range(55):
		await get_tree().physics_frame
		if _player.hitstop_controller.is_actor_frozen(_player):
			if vc != null and vc.is_hitstop_paused():
				saw_vc_paused = true
			_player._apply_camera_look(Vector2(18.0, 0.0))
			if absf(_player.camera_pivot.rotation.y - yaw_before_hs) > 0.01:
				cam_rotated_during_hitstop = true
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break

	await step_physics(10)
	var vc_resumed: bool = vc != null and not vc.is_hitstop_paused()
	var trigger_delta: int = _player.hitstop_controller.hitstop_trigger_count - before_count
	GameEventBus.instance.hitstop_requested.disconnect(on_hs)

	# 2. Verify HitstopController pauses and unpauses struck actors exposing set_hitstop_paused(bool)
	GameEventBus.instance.hitstop_requested.emit(0.08, [_player, pause_probe])
	var probe_paused_during: bool = pause_probe.is_paused and pause_probe.pause_calls == 1
	var vc_paused_during: bool = vc != null and vc.is_hitstop_paused()
	await step_physics(10)
	var probe_resumed_after: bool = (not pause_probe.is_paused) and pause_probe.resume_calls == 1
	var vc_resumed_after: bool = vc != null and not vc.is_hitstop_paused()

	# 3. Verify cached SphereShape3D reuse in perform_radial_aoe (zero per-call heap allocation)
	var sphere_before: SphereShape3D = _player.combat_component.get_cached_aoe_sphere()
	var sphere_id_before: int = sphere_before.get_instance_id()
	_player.combat_component.perform_radial_aoe(Vector3.ZERO, 4.0, 20.0, 5.0)
	_player.combat_component.perform_radial_aoe(Vector3.ZERO, 8.5, 20.0, 5.0)
	var sphere_after: SphereShape3D = _player.combat_component.get_cached_aoe_sphere()
	var sphere_reused: bool = sphere_after.get_instance_id() == sphere_id_before and is_equal_approx(sphere_after.radius, 8.5)

	assert_true(
		bus_hits.size() == 1 and trigger_delta == 1 and saw_vc_paused and vc_resumed and cam_rotated_during_hitstop,
		"W3: Single-triggered true hitstop pauses PlayerVisualController during impact, resumes after, and keeps camera orbit responsive",
		"bus=%d trig=%d saw_vc=%s resumed=%s cam=%s" % [bus_hits.size(), trigger_delta, str(saw_vc_paused), str(vc_resumed), str(cam_rotated_during_hitstop)]
	)
	assert_true(
		probe_paused_during and vc_paused_during and probe_resumed_after and vc_resumed_after and sphere_reused,
		"W3: HitstopController calls set_hitstop_paused(true/false) on struck targets & Player; perform_radial_aoe reuses cached SphereShape3D",
		"probe_p=%s probe_r=%s vc_p=%s vc_r=%s sphere=%s" % [str(probe_paused_during), str(probe_resumed_after), str(vc_paused_during), str(vc_resumed_after), str(sphere_reused)]
	)

	pause_probe.queue_free()
	dummy.queue_free()
	await step_physics(2)


func _test_distinct_power_combos_charge_moves_and_air_attacks() -> void:
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.unlock_all_powers()
	var atk_state: AttackState = _player.state_machine.get_node_or_null("AttackState") as AttackState

	# 1. Distinct light combo lengths & non-duplicate animations across powers
	var claws_max: int = atk_state.get_max_combo_steps(&"claws")
	var hammer_max: int = atk_state.get_max_combo_steps(&"hammerfist")
	var blade_max: int = atk_state.get_max_combo_steps(&"blade")
	var fists_cfg: PowerConfig = _player.power_component.get_power_config(&"fists")
	var hammer_cfg: PowerConfig = _player.power_component.get_power_config(&"hammerfist")
	var whip_cfg: PowerConfig = _player.power_component.get_power_config(&"whipfist")

	assert_true(
		claws_max == 4 and hammer_max == 2 and blade_max == 3
		and fists_cfg.anim_heavy != &"Sword_Attack"
		and hammer_cfg.anim_light_1 != hammer_cfg.anim_light_2
		and whip_cfg.anim_light_1 != whip_cfg.anim_light_2,
		"W3: Powers have distinct combo lengths (Claws 4, Hammerfist 2, Blade 3) and differentiated animation clips",
		"claws=%d hammer=%d blade=%d fists_h=%s" % [claws_max, hammer_max, blade_max, String(fists_cfg.anim_heavy)]
	)

	# 2. Claws bleed DoT on light rend
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.select_power(&"claws")
	var bleed_dummy: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -2.0), 300.0, 0.0)
	await step_physics(4)
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"light", "combo_step": 1})
	for _i: int in range(40):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break
	var hp_right_after_slash: float = bleed_dummy.current_hp
	var bleed_active: bool = _player.combat_component.get_active_bleed_count() >= 1
	await step_physics(35) # ~0.58s -> at least 1 bleed tick
	var hp_after_bleed: float = bleed_dummy.current_hp
	assert_true(
		bleed_active and hp_after_bleed < hp_right_after_slash - 1.0,
		"W3: Claws rend applies bleed DoT that ticks extra damage after initial slash",
		"bleed_active=%s hp_slash=%.1f hp_bleed=%.1f" % [str(bleed_active), hp_right_after_slash, hp_after_bleed]
	)
	bleed_dummy.queue_free()
	await step_physics(2)

	# 3. Hold-RMB Charge Move: Claws Groundspike ranged forward line AoE (hits target 10.5m ahead!)
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.select_power(&"claws")
	var line_dummy: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -10.5), 250.0, 0.0)
	await step_physics(4)
	Input.action_press(&"attack_heavy")
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"heavy", "combo_step": 1})
	await step_physics(25) # > 0.35s hold
	var was_charging: bool = atk_state.is_charging()
	Input.action_release(&"attack_heavy")
	for _i: int in range(55):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break
	var claws_charge_move: StringName = atk_state.get_active_move_id()
	var claws_line_hit: bool = line_dummy.total_hits_received >= 1 and line_dummy.current_hp < line_dummy.max_hp
	line_dummy.queue_free()
	await step_physics(2)

	# 4. Hold-RMB Charge Move: Whipfist 360° Street Sweeper hits enemies BOTH in front AND behind player!
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.select_power(&"whipfist")
	var front_d: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -6.5), 200.0, 0.0)
	var back_d: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, 6.5), 200.0, 0.0)
	await step_physics(4)
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"charge", "charge_time": 0.45})
	for _i: int in range(55):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break
	var whip_charge_move: StringName = atk_state.get_active_move_id()
	var whip_360_hit: bool = front_d.total_hits_received >= 1 and back_d.total_hits_received >= 1
	front_d.queue_free()
	back_d.queue_free()
	await step_physics(2)

	# 5. Hold-RMB Charge Move: Hammerfist Hammertoss frontal shockwave & Blade Spinning AP Cleave
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.select_power(&"hammerfist")
	var toss_d: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -7.5), 250.0, 0.5)
	await step_physics(4)
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"charge", "charge_time": 0.45})
	for _i: int in range(60):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break
	var hammer_charge_move: StringName = atk_state.get_active_move_id()
	var hammer_toss_hit: bool = toss_d.total_hits_received >= 1 and toss_d.current_hp < toss_d.max_hp
	toss_d.queue_free()
	await step_physics(2)

	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.select_power(&"blade")
	var spin_d: TrainingDummy = _spawn_dummy(Vector3(2.2, 0.05, -1.5), 300.0, 0.6)
	await step_physics(4)
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"charge", "charge_time": 0.45})
	for _i: int in range(60):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break
	var blade_charge_move: StringName = atk_state.get_active_move_id()
	var blade_spin_hit: bool = spin_d.total_hits_received >= 1 and spin_d.current_hp < spin_d.max_hp
	spin_d.queue_free()
	await step_physics(2)

	assert_true(
		was_charging and claws_charge_move == &"claws_groundspike" and claws_line_hit
		and whip_charge_move == &"whipfist_street_sweeper" and whip_360_hit
		and hammer_charge_move == &"hammerfist_hammertoss" and hammer_toss_hit
		and blade_charge_move == &"blade_spin_cleave" and blade_spin_hit,
		"W3: Hold-RMB Charge Moves execute distinct movesets (Claws Groundspike line, Whipfist 360° Sweeper, Hammerfist Hammertoss, Blade Spin Cleave)",
		"chg=%s claws=%s/%s whip=%s/%s ham=%s/%s bld=%s/%s" % [
			str(was_charging), String(claws_charge_move), str(claws_line_hit),
			String(whip_charge_move), str(whip_360_hit),
			String(hammer_charge_move), str(hammer_toss_hit),
			String(blade_charge_move), str(blade_spin_hit),
		]
	)

	# 6. Dedicated Air Attacks: Blade Air Slice (1.8x armored crit!) & Hammerfist Elbow Drop
	_reset_combat_player(Vector3(0.0, 5.5, 0.0), 0.0)
	_player.power_component.select_power(&"blade")
	var soft_target: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -2.0), 500.0, 0.0)
	await step_physics(2)
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"air"})
	var saw_blade_air: bool = atk_state.is_air_attack() and atk_state.get_active_move_id() == &"blade_air_slice"
	for _i: int in range(60):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break
	var soft_dmg_taken: float = soft_target.max_hp - soft_target.current_hp
	soft_target.queue_free()
	await step_physics(2)

	_reset_combat_player(Vector3(0.0, 5.5, 0.0), 0.0)
	_player.power_component.select_power(&"blade")
	var armored_target: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -2.0), 500.0, 0.35)
	armored_target.add_to_group(&"tank")
	await step_physics(2)
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"air"})
	for _i: int in range(60):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break
	var armored_dmg_taken: float = armored_target.max_hp - armored_target.current_hp
	armored_target.queue_free()
	await step_physics(2)

	_reset_combat_player(Vector3(0.0, 6.0, 0.0), 0.0)
	_player.power_component.select_power(&"hammerfist")
	var elbow_target: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -2.5), 400.0, 0.4)
	await step_physics(2)
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"air"})
	var saw_elbow_drop: bool = atk_state.is_air_attack() and atk_state.get_active_move_id() == &"hammerfist_elbow_drop"
	for _i: int in range(60):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break
	var elbow_hit: bool = elbow_target.total_hits_received >= 1 and elbow_target.current_hp < elbow_target.max_hp
	elbow_target.queue_free()
	await step_physics(2)

	assert_true(
		saw_blade_air and soft_dmg_taken > 10.0 and armored_dmg_taken > soft_dmg_taken * 1.35
		and saw_elbow_drop and elbow_hit,
		"W3: Dedicated Air Attacks execute Blade Air Slice (1.8x armored/tank crit) and Hammerfist Elbow Drop dive slam",
		"blade_air=%s soft_dmg=%.1f armor_dmg=%.1f elbow=%s hit=%s" % [
			str(saw_blade_air), soft_dmg_taken, armored_dmg_taken, str(saw_elbow_drop), str(elbow_hit)
		]
	)


func _test_active_shield_block_and_power_config_fields() -> void:
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.unlock_all_powers()
	_player.power_component.select_power(&"shield")
	await step_physics(3)

	var front_attacker := Node3D.new()
	front_attacker.position = Vector3(0.0, 0.05, -6.0)
	_arena.add_child(front_attacker)

	# Passive frontal baseline (not holding shield_block)
	_player.health_component.reset_vitals()
	_player.health_component.invulnerable_timer = 0.0
	_player.apply_damage(DamageInfo.create(100.0, front_attacker, &"aegis", Vector3(0.0, 1.0, -0.5)))
	var passive_frontal_dmg: float = 100.0 - _player.health_component.current_hp
	var passive_nonblock_dr: float = _player.power_component.get_damage_reduction(false)

	# Active Shield Block via shield_block input (Alt)
	var blocked_events: Array[Dictionary] = []
	var on_dmg: Callable = func(target: Node, d: Dictionary) -> void:
		if target == _player:
			blocked_events.append(d)
	GameEventBus.instance.damage_dealt.connect(on_dmg)

	Input.action_press(&"shield_block")
	await step_physics(2)
	var is_blocking: bool = _player.power_component.is_shield_blocking()
	var active_dr_reported: float = _player.power_component.get_damage_reduction(true)
	var vc: PlayerVisualController = _player.visual_root as PlayerVisualController
	var guard_overlay_ok: bool = vc != null and vc._action_anim_override == "Guard_Block_Loop"

	_player.health_component.reset_vitals()
	_player.health_component.invulnerable_timer = 0.0
	_player.apply_damage(DamageInfo.create(100.0, front_attacker, &"aegis", Vector3(0.0, 1.0, -0.5)))
	var active_block_dmg: float = 100.0 - _player.health_component.current_hp

	Input.action_release(&"shield_block")
	await step_physics(2)
	var stopped_blocking: bool = not _player.power_component.is_shield_blocking()
	GameEventBus.instance.damage_dealt.disconnect(on_dmg)

	# Verify previously ignored PowerConfig fields are actively consumed
	_player.power_component.equip_power(&"defensive", &"none")
	_player.power_component.select_power(&"claws")
	var claw_meshes: Array[String] = _player.power_component.get_active_weapon_mesh_paths()
	var claw_flare: float = _player.power_component.get_active_tendril_flare()
	var dev_compat: bool = _player.power_component.is_devastator_compatible()

	front_attacker.queue_free()
	await step_physics(2)

	assert_true(
		is_blocking and stopped_blocking and guard_overlay_ok
		and is_equal_approx(active_dr_reported, 0.90)
		and is_equal_approx(passive_nonblock_dr, 0.45)
		and active_block_dmg <= 15.1 and active_block_dmg < passive_frontal_dmg - 10.0
		and blocked_events.size() == 1 and bool(blocked_events[0].get("blocked", false)),
		"W3: Active Shield Block (Alt) enables 90% frontal DR, Guard_Block_Loop overlay, deflect flag, and reads shield.tres 0.45 passive DR",
		"blk=%s stop=%s guard=%s dr=%.2f pass_dr=%.2f act_dmg=%.1f pass_dmg=%.1f" % [
			str(is_blocking), str(stopped_blocking), str(guard_overlay_ok), active_dr_reported, passive_nonblock_dr, active_block_dmg, passive_frontal_dmg
		]
	)
	assert_true(
		claw_meshes.size() == 2 and claw_flare > 0.15 and dev_compat,
		"W3: BiomassPowerComponent consumes PowerConfig weapon_mesh_path, secondary_mesh_path, tendril_flare, and is_devastator_compatible",
		"meshes=%s flare=%.2f compat=%s" % [str(claw_meshes), claw_flare, str(dev_compat)]
	)


func _test_devastator_cycling_and_trigger_forwarding() -> void:
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	var pc: BiomassPowerComponent = _player.biomass_power
	pc.unlock_all_devastators()

	var initial_id: StringName = pc.get_active_devastator_id()
	send_action_event(&"devastator_cycle", true)
	send_action_event(&"devastator_cycle", false)
	var second_id: StringName = pc.get_active_devastator_id()
	send_action_event(&"devastator_cycle", true)
	send_action_event(&"devastator_cycle", false)
	var third_id: StringName = pc.get_active_devastator_id()
	send_action_event(&"devastator_cycle", true)
	send_action_event(&"devastator_cycle", false)
	var wrapped_id: StringName = pc.get_active_devastator_id()

	# Set to tendril_barrage and confirm try_trigger_devastator() forwards it instead of hardcoded groundspike_graveyard!
	pc.set_active_devastator(&"tendril_barrage")
	_player.health_component.add_critical_mass(1.0)
	var emitted_ids: Array[StringName] = []
	var on_dev: Callable = func(dev_id: StringName, _pos: Vector3, _r: float) -> void:
		emitted_ids.append(dev_id)
	GameEventBus.instance.devastator_triggered.connect(on_dev)

	var triggered: bool = _player.try_trigger_devastator()
	for _i: int in range(65):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"DevastatorState":
			break
	GameEventBus.instance.devastator_triggered.disconnect(on_dev)
	pc.set_active_devastator(&"groundspike_graveyard")

	assert_true(
		initial_id == &"groundspike_graveyard"
		and second_id == &"tendril_barrage"
		and third_id == &"critical_pain"
		and wrapped_id == &"groundspike_graveyard"
		and triggered and emitted_ids == [&"tendril_barrage"],
		"W3: devastator_cycle (X) cycles groundspike_graveyard -> tendril_barrage -> critical_pain and try_trigger_devastator forwards active ID",
		"seq=[%s,%s,%s,%s] trig=%s emitted=%s" % [
			String(initial_id), String(second_id), String(third_id), String(wrapped_id), str(triggered), str(emitted_ids)
		]
	)


func _test_combat_upgrade_modifiers_live_scaling() -> void:
	_reset_combat_player(Vector3(0.0, 0.05, 0.0), 0.0)
	_player.power_component.unlock_all_powers()
	var gs: BlacklightGameState = BlacklightGameState.instance
	var claws_cfg: PowerConfig = _player.power_component.get_power_config(&"claws")
	var whip_cfg: PowerConfig = _player.power_component.get_power_config(&"whipfist")

	# Baseline (no modifiers)
	gs.set_meta("upgrade_modifiers", {})
	var base_claw_dmg: float = _player.combat_component.get_combo_damage(claws_cfg, &"light", 1)
	var base_whip_range: float = _player.power_component.get_effective_range(whip_cfg)
	_player.power_component.select_power(&"armor")
	var base_armor_dr: float = _player.power_component.get_damage_reduction()
	_player.power_component.select_power(&"shield")
	var base_shield_dr: float = _player.power_component.get_damage_reduction(false)

	# Apply combat modifiers matching real UpgradeDefinition .tres keys
	gs.set_meta("upgrade_modifiers", {
		"melee_damage_mult": 1.25,
		"claws_damage_mult": 1.25,
		"attack_speed_mult": 1.20,
		"whipfist_range_mult": 1.25,
		"armor_reduction_bonus": 0.20,
		"shield_reduction_bonus": 0.15,
		"critical_mass_gain_mult": 1.50,
	})
	var boosted_claw_dmg: float = _player.combat_component.get_combo_damage(claws_cfg, &"light", 1)
	var boosted_whip_range: float = _player.power_component.get_effective_range(whip_cfg)
	_player.power_component.select_power(&"armor")
	var boosted_armor_dr: float = _player.power_component.get_damage_reduction()
	_player.power_component.select_power(&"shield")
	var boosted_shield_dr: float = _player.power_component.get_damage_reduction(false)

	# Confirm Whipfist hitbox geometry & Critical Mass gain actually scale in live swing
	_player.power_component.equip_power(&"defensive", &"none")
	_player.power_component.select_power(&"whipfist")
	_player.combat_component.begin_attack(&"light", whip_cfg, 1)
	var whip_box_len: float = (_player.combat_component.hitbox_shape.shape as BoxShape3D).size.z
	_player.combat_component.end_attack()

	_player.health_component.reset_vitals()
	_player.power_component.select_power(&"claws")
	var cm_dummy: TrainingDummy = _spawn_dummy(Vector3(0.0, 0.05, -2.0), 300.0, 0.0)
	await step_physics(4)
	_player.state_machine.transition_to(&"AttackState", {"attack_type": &"light", "combo_step": 1})
	for _i: int in range(40):
		await get_tree().physics_frame
		if _player.state_machine.get_current_state_name() != &"AttackState":
			break
	var cm_gained_boosted: float = _player.health_component.critical_mass
	cm_dummy.queue_free()

	# Clean up meta
	gs.remove_meta("upgrade_modifiers")
	await step_physics(2)

	assert_true(
		is_equal_approx(boosted_claw_dmg, base_claw_dmg * 1.25 * 1.25)
		and is_equal_approx(boosted_whip_range, base_whip_range * 1.25)
		and whip_box_len >= whip_cfg.range_m * 1.20
		and boosted_armor_dr > base_armor_dr + 0.15
		and boosted_shield_dr > base_shield_dr + 0.10
		and cm_gained_boosted >= 0.055,
		"W3: Combat upgrade modifiers scale melee/power damage, Whipfist hitbox range, Armor/Shield DR, and Critical Mass gain live",
		"dmg=%.1f->%.1f whip_r=%.1f->%.1f box_z=%.1f arm=%.2f->%.2f shd=%.2f->%.2f cm=%.3f" % [
			base_claw_dmg, boosted_claw_dmg, base_whip_range, boosted_whip_range, whip_box_len,
			base_armor_dr, boosted_armor_dr, base_shield_dr, boosted_shield_dr, cm_gained_boosted
		]
	)


class _HitstopProbeActor extends Node3D:
	var is_paused: bool = false
	var pause_calls: int = 0
	var resume_calls: int = 0

	func set_hitstop_paused(paused: bool) -> void:
		is_paused = paused
		if paused:
			pause_calls += 1
		else:
			resume_calls += 1
