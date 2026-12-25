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
	await _test_ground_pound_dive_and_radial_aoe()
	await _test_devastator_critical_mass_and_eruption()
	await _test_grab_carry_musclemass_throw_and_impact()
	await _test_targeting_lock_on_and_auto_clear()

	_teardown_arena()
	if BlacklightGameState.instance != null:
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
	var raw_hit: DamageInfo = DamageInfo.create(50.0, null, &"blackwatch", Vector3.ZERO, Vector3.ZERO, &"bullet", 0.0, 0.0)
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

	# Verify Disguise visual model swap & revert back to Alex Mercer.
	var trooper_path: String = "res://assets/remodeled/characters/blackwatch/blackwatch_trooper.glb"
	if ResourceLoader.exists(trooper_path):
		var swapped_in: bool = _player.set_disguise_visual(trooper_path)
		var disguise_clean: bool = not subtree_has_collider(_player.visual_root) and vc._anim_player != null and vc._anim_player.has_animation(&"Idle")
		var swapped_back: bool = _player.set_disguise_visual("")
		var hero_back_clean: bool = not subtree_has_collider(_player.visual_root) and vc._skeleton != null
		assert_true(
			swapped_in and disguise_clean and swapped_back and hero_back_clean,
			"Track 2B: Player.set_disguise_visual swaps to Blackwatch rig and reverts to Alex Mercer with 0 colliders"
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
	var hitstop_fired: bool = _player.hitstop_controller.hitstop_trigger_count > before_hitstop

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
		hitstop_fired and time_scale_remained_one,
		"Track 2B: Melee impact triggers local HitstopController without mutating global Engine.time_scale"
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
	_player.apply_damage(DamageInfo.create(30.0, null, &"blackwatch", Vector3.ZERO, Vector3.ZERO, &"bullet", 0.0, 0.0))
	var hp_after_buffer_hit: float = _player.health_component.current_hp
	var cm_after_buffer_hit: float = _player.health_component.critical_mass
	_player.health_component.invulnerable_timer = 0.0
	_player.apply_damage(DamageInfo.create(30.0, null, &"blackwatch", Vector3.ZERO, Vector3.ZERO, &"bullet", 0.0, 0.0))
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
