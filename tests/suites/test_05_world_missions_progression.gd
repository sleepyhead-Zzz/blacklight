extends TestSuiteBase

## Track 5A + 5B + 6A Headless Test Suite:
## Covers Manhattan Districts, InfectedHive & MilitaryBase landmarks, Population/Traffic/Skirmish
## budgets & culling, 5-Mission Story Campaign, 4 Replayable Side Events, 18 EP Upgrades,
## and Atomic JSON Save/Load roundtrip.


func suite_name() -> String:
	return "world_missions_progression"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	await _test_district_manager_and_atmosphere()
	await _test_infected_hive_landmark()
	await _test_military_base_dual_paths()
	await _test_ecosystem_budgets_and_skirmishes()
	await _test_five_mission_story_campaign()
	await _test_four_side_events_medals()
	await _test_upgrade_manager_tree_and_modifiers()
	await _test_save_manager_atomic_roundtrip()

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _test_district_manager_and_atmosphere() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs != null:
		gs.reset_to_defaults()

	var dm := DistrictManager.new()
	add_child(dm)

	assert_true(
		dm.districts.size() == 3
		and dm.get_district_by_id(&"green_midtown") != null
		and dm.get_district_by_id(&"yellow_quarantine") != null
		and dm.get_district_by_id(&"red_infected_core") != null,
		"M4/5A: DistrictManager loads all 3 Manhattan DistrictConfig resources"
	)

	var entered_zones: Array[StringName] = []
	var on_zone: Callable = func(zone_id: StringName, _zt: StringName, _name: String) -> void:
		entered_zones.append(zone_id)
	if GameEventBus.instance != null:
		GameEventBus.instance.zone_entered.connect(on_zone)

	dm.update_player_position(Vector3(0.0, 0.0, 110.0), 1.0)
	var green_blend: float = dm.infection_blend
	var green_id: StringName = dm.current_zone_id

	dm.update_player_position(Vector3(0.0, 0.0, 10.0), 1.0)
	var yellow_blend: float = dm.infection_blend
	var yellow_id: StringName = dm.current_zone_id

	dm.update_player_position(Vector3(0.0, 0.0, -110.0), 1.0)
	var red_blend: float = dm.infection_blend
	var red_id: StringName = dm.current_zone_id

	assert_true(
		green_id == &"green_midtown"
		and yellow_id == &"yellow_quarantine"
		and red_id == &"red_infected_core"
		and green_blend < yellow_blend
		and yellow_blend < red_blend,
		"M4/5A: DistrictManager resolves Green/Yellow/Red boundaries and smooth infection_blend gradient",
		"ids=%s/%s/%s blends=%.2f/%.2f/%.2f" % [String(green_id), String(yellow_id), String(red_id), green_blend, yellow_blend, red_blend]
	)
	assert_true(
		entered_zones == [&"green_midtown", &"yellow_quarantine", &"red_infected_core"],
		"M4/5A: Crossing Manhattan districts emits EventBus.zone_entered in order",
		"entered=%s" % str(entered_zones)
	)

	var red_inf_before: float = dm.get_infection_level(&"red_infected_core")
	if GameEventBus.instance != null:
		GameEventBus.instance.landmark_destroyed.emit(&"hive_test_01", &"hive", Vector3(0.0, 0.0, -110.0))
	var red_inf_after: float = dm.get_infection_level(&"red_infected_core")
	assert_true(
		red_inf_after < red_inf_before - 0.25,
		"M4/5A: Destroying a Red Zone Hive drops dynamic district infection level",
		"before=%.2f after=%.2f" % [red_inf_before, red_inf_after]
	)

	if GameEventBus.instance != null and GameEventBus.instance.zone_entered.is_connected(on_zone):
		GameEventBus.instance.zone_entered.disconnect(on_zone)
	remove_child(dm)
	dm.free()
	await get_tree().process_frame


func _test_infected_hive_landmark() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs != null:
		gs.reset_to_defaults()

	var packed: PackedScene = ResourceLoader.load("res://scenes/world/infected_hive.tscn") as PackedScene
	assert_true(packed != null, "M4/5A: Load scenes/world/infected_hive.tscn")
	if packed == null:
		return

	var hive: InfectedHive = packed.instantiate() as InfectedHive
	hive.auto_spawn_enabled = false
	hive.landmark_id = &"hive_suite_01"
	add_child(hive)
	hive.global_position = Vector3(0.0, 0.0, -110.0)

	var col: CollisionShape3D = hive.get_node_or_null("CollisionShape3D") as CollisionShape3D
	var vis: Node = hive.get_node_or_null("VisualRoot")
	assert_true(
		hive.collision_layer == 1
		and col != null
		and col.shape is BoxShape3D
		and vis != null
		and not subtree_has_collider(vis)
		and hive.is_in_group(&"damageable")
		and hive.is_in_group(&"hive"),
		"M4/5A: InfectedHive uses Layer 1 BoxShape3D shell, damageable/hive groups, and collider-free VisualRoot"
	)

	var destroyed_events: Array[StringName] = []
	var on_destroyed: Callable = func(lid: StringName, ltype: StringName, _pos: Vector3) -> void:
		if ltype == &"hive":
			destroyed_events.append(lid)
	if GameEventBus.instance != null:
		GameEventBus.instance.landmark_destroyed.connect(on_destroyed)

	hive.apply_damage(DamageInfo.create(200.0, self, &"player"))
	var damaged_ratio: float = hive.get_health_ratio()
	hive.apply_damage(DamageInfo.create(500.0, self, &"player"))

	assert_true(
		damaged_ratio > 0.5 and damaged_ratio < 0.8
		and hive.is_dead()
		and (&"hive_suite_01" in destroyed_events)
		and gs != null and gs.ep >= hive.ep_reward
		and (&"hive_suite_01" in gs.destroyed_landmarks),
		"M4/5A: InfectedHive takes DamageInfo, emits landmark_destroyed, awards EP, and updates GameState",
		"ratio=%.2f dead=%s events=%s ep=%d" % [damaged_ratio, str(hive.is_dead()), str(destroyed_events), gs.ep if gs != null else -1]
	)

	if GameEventBus.instance != null and GameEventBus.instance.landmark_destroyed.is_connected(on_destroyed):
		GameEventBus.instance.landmark_destroyed.disconnect(on_destroyed)
	remove_child(hive)
	hive.free()
	await get_tree().process_frame


func _test_military_base_dual_paths() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs != null:
		gs.reset_to_defaults()

	var packed: PackedScene = ResourceLoader.load("res://scenes/world/military_base.tscn") as PackedScene
	assert_true(packed != null, "M4/5A: Load scenes/world/military_base.tscn")
	if packed == null:
		return

	# Path A: Covert Disguise Infiltration + Commander Consume
	var base_a: MilitaryBase = packed.instantiate() as MilitaryBase
	base_a.landmark_id = &"base_infil_01"
	base_a.commander_web_node_id = &"web_cmd_test"
	add_child(base_a)

	var vis_a: Node = base_a.get_node_or_null("VisualRoot")
	var col_a: CollisionShape3D = base_a.get_node_or_null("CollisionShape3D") as CollisionShape3D
	assert_true(
		base_a.collision_layer == 1
		and col_a != null
		and col_a.shape is BoxShape3D
		and vis_a != null
		and not subtree_has_collider(vis_a)
		and base_a.is_in_group(&"military_base"),
		"M4/5A: MilitaryBase uses Layer 1 BoxShape3D shell and collider-free VisualRoot"
	)

	var blocked_undisguised: bool = not base_a.attempt_covert_infiltration()
	if gs != null:
		gs.set_disguise(&"blackwatch_trooper")
		gs.set_alert_level(0)
	var entered_disguised: bool = base_a.attempt_covert_infiltration()
	if GameEventBus.instance != null:
		GameEventBus.instance.entity_consumed.emit(self, &"blackwatch_commander", &"blackwatch_commander", 50.0, true, &"web_cmd_test")

	assert_true(
		blocked_undisguised
		and entered_disguised
		and base_a.commander_consumed
		and base_a.is_dead()
		and gs != null and (&"web_cmd_test" in gs.unlocked_web_nodes),
		"M4/5A: MilitaryBase enforces Blackwatch disguise for covert infiltration and unlocks Web node on Commander consume"
	)
	remove_child(base_a)
	base_a.free()

	# Path B: Direct Assault Destruction
	var base_b: MilitaryBase = packed.instantiate() as MilitaryBase
	base_b.landmark_id = &"base_assault_02"
	add_child(base_b)
	base_b.apply_damage(DamageInfo.create(650.0, self, &"player"))
	assert_true(
		base_b.is_dead() and gs != null and (&"base_assault_02" in gs.destroyed_landmarks),
		"M4/5A: MilitaryBase supports direct assault destruction via DamageInfo"
	)
	remove_child(base_b)
	base_b.free()
	await get_tree().process_frame


func _make_proxy_packed_scene() -> PackedScene:
	var root := Node3D.new()
	var packed := PackedScene.new()
	packed.pack(root)
	root.free()
	return packed


func _test_ecosystem_budgets_and_skirmishes() -> void:
	var proxy_scene: PackedScene = _make_proxy_packed_scene()

	# 1. PopulationSpawner cap (<= 28) & distance culling
	var pop := PopulationSpawner.new()
	pop.auto_tick = false
	pop.allow_proxy_fallback = true
	pop.scene_overrides = {
		&"civilian": proxy_scene,
		&"blackwatch": proxy_scene,
		&"infected": proxy_scene,
	}
	pop.max_active_npcs = 99 # Must clamp to HARD_NPC_CAP (28)
	pop.despawn_radius = 60.0
	add_child(pop)

	for i: int in range(40):
		pop.spawn_npc_for_faction(&"infected" if i % 2 == 0 else &"blackwatch", Vector3(14.0, 0.05, float(i) * 0.5))
	var peak_count: int = pop.get_active_npc_count()
	# Move player far away -> out-of-range NPCs must cull cleanly.
	pop.tick_population(Vector3(0.0, 0.0, 180.0), 0.1)
	await get_tree().process_frame
	var post_cull_count: int = pop.get_active_npc_count()
	assert_true(
		peak_count == PopulationSpawner.HARD_NPC_CAP and post_cull_count == 0,
		"M4/5B: PopulationSpawner enforces <=28 M1 Pro NPC cap and distance-culls out-of-range actors",
		"peak=%d post_cull=%d" % [peak_count, post_cull_count]
	)
	pop.clear_all()
	remove_child(pop)
	pop.free()

	# 2. TrafficDirector cap (<= 8) & lane advancement
	var traffic := TrafficDirector.new()
	traffic.auto_tick = false
	traffic.allow_proxy_fallback = true
	traffic.scene_override = proxy_scene
	traffic.max_traffic_cars = 20 # Must clamp to HARD_TRAFFIC_CAP (8)
	add_child(traffic)

	var first_car: Node3D = null
	for i: int in range(12):
		var c: Node3D = traffic.spawn_car_in_lane(i % 6, 0.1 + floorf(float(i) / 6.0) * 0.45)
		if first_car == null and c != null:
			first_car = c
	var traffic_count: int = traffic.get_active_vehicle_count()
	var start_pos: Vector3 = first_car.global_position if first_car != null else Vector3.ZERO
	traffic.tick_traffic(Vector3.ZERO, 0.5)
	var moved_dist: float = first_car.global_position.distance_to(start_pos) if first_car != null else 0.0
	if first_car != null and GameEventBus.instance != null:
		GameEventBus.instance.vehicle_hijacked.emit(self, first_car, &"nyc_taxi")
	var after_hijack_count: int = traffic.get_active_vehicle_count()
	assert_true(
		traffic_count > 0 and traffic_count <= TrafficDirector.HARD_TRAFFIC_CAP
		and moved_dist > 0.5
		and after_hijack_count == traffic_count - 1,
		"M4/5B: TrafficDirector caps traffic <=8, advances lane cars, and detaches hijacked vehicles",
		"count=%d moved=%.2f after_hijack=%d" % [traffic_count, moved_dist, after_hijack_count]
	)
	traffic.clear_all()
	remove_child(traffic)
	traffic.free()

	# 3. SkirmishDirector border skirmish + Strike Team military vehicle cap (<= 3)
	var skirmish := SkirmishDirector.new()
	skirmish.allow_proxy_fallback = true
	skirmish.scene_overrides = {
		&"blackwatch_apc": proxy_scene,
		&"blackwatch_tank": proxy_scene,
		&"blackwatch_heli": proxy_scene,
		&"blackwatch_trooper": proxy_scene,
		&"blackwatch_heavy": proxy_scene,
		&"blackwatch_commander": proxy_scene,
		&"walker_civilian": proxy_scene,
		&"hunter_brawler": proxy_scene,
	}
	skirmish.max_military_vehicles = 10 # Must clamp to HARD_MILITARY_VEHICLE_CAP (3)
	add_child(skirmish)

	var skirmish_events: Array[Vector3] = []
	var on_skirmish: Callable = func(pos: Vector3, fa: StringName, fb: StringName) -> void:
		if fa == &"blackwatch" and fb == &"infected":
			skirmish_events.append(pos)
	if GameEventBus.instance != null:
		GameEventBus.instance.faction_skirmish_started.connect(on_skirmish)

	var sk_res: Dictionary = skirmish.trigger_border_skirmish(Vector3(0.0, 0.0, -54.0))
	if GameEventBus.instance != null:
		GameEventBus.instance.strike_team_dispatched.emit(4, Vector3(0.0, 0.0, 0.0))
		GameEventBus.instance.strike_team_dispatched.emit(5, Vector3(0.0, 0.0, -20.0))

	var mil_count: int = skirmish.get_active_military_vehicle_count()
	assert_true(
		bool(sk_res.get("started", false))
		and skirmish_events.size() == 1
		and mil_count > 0
		and mil_count <= SkirmishDirector.HARD_MILITARY_VEHICLE_CAP,
		"M4/5B: SkirmishDirector stages Blackwatch vs Infected battles and caps Strike Team vehicles <=3",
		"skirmish_events=%d mil_vehicles=%d" % [skirmish_events.size(), mil_count]
	)

	if GameEventBus.instance != null and GameEventBus.instance.faction_skirmish_started.is_connected(on_skirmish):
		GameEventBus.instance.faction_skirmish_started.disconnect(on_skirmish)
	skirmish.clear_all()
	remove_child(skirmish)
	skirmish.free()
	await get_tree().process_frame


func _test_five_mission_story_campaign() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	var bus: GameEventBus = GameEventBus.instance
	if gs == null or bus == null:
		assert_true(false, "M5/6A: GameState and EventBus required for MissionManager test")
		return
	gs.reset_to_defaults()

	var mm := MissionManager.new()
	mm.auto_start_first_mission = false
	mm.auto_chain_next_mission = true
	add_child(mm)

	assert_true(
		mm.get_story_missions().size() == 5,
		"M5/6A: MissionManager loads all 5 ordered story MissionDefinitions",
		"count=%d" % mm.get_story_missions().size()
	)

	var completed_ids: Array[StringName] = []
	var objective_updates: Array[String] = []
	var on_complete: Callable = func(mid: StringName, _ep: int) -> void:
		completed_ids.append(mid)
	var on_obj: Callable = func(_mid: StringName, txt: String, _prog: float, _pos: Vector3) -> void:
		objective_updates.append(txt)
	bus.mission_completed.connect(on_complete)
	bus.mission_objective_updated.connect(on_obj)

	var started_m1: bool = mm.start_next_story_mission()
	assert_true(
		started_m1 and mm.active_mission != null and mm.active_mission.mission_id == &"m01_outbreak_awakening",
		"M5/6A: Story campaign starts on M01 Outbreak Awakening"
	)

	# --- Complete M01: rooftop -> morph claws -> 3 infected kills -> consume ---
	bus.player_telemetry_updated.emit({"position": Vector3(24.0, 22.0, -2.0)})
	bus.power_changed.emit(&"offensive", &"claws")
	for _i: int in range(3):
		bus.entity_killed.emit(null, self, &"walker_civilian", 100, Vector3.ZERO)
	bus.entity_consumed.emit(self, &"walker_civilian", &"civilian", 35.0, false, &"")

	# --- M02 auto-chained: disguise -> smash viral detector -> consume commander ---
	var chained_m2: bool = mm.active_mission != null and mm.active_mission.mission_id == &"m02_blackwatch_infiltration"
	gs.set_disguise(&"blackwatch_trooper")
	bus.landmark_destroyed.emit(&"vd_01", &"viral_detector", Vector3(32.0, 0.0, -28.0))
	bus.entity_consumed.emit(self, &"blackwatch_commander", &"blackwatch_commander", 50.0, true, &"web_03")

	# --- M03 auto-chained: enter red zone -> 2 hunters -> destroy hive ---
	var chained_m3: bool = mm.active_mission != null and mm.active_mission.mission_id == &"m03_hive_assault"
	bus.zone_entered.emit(&"red_infected_core", &"red_infected", "Red Infected Core")
	bus.entity_killed.emit(null, self, &"hunter_brawler", 500, Vector3.ZERO)
	bus.entity_killed.emit(null, self, &"hunter_brawler", 500, Vector3.ZERO)
	bus.landmark_destroyed.emit(&"hive_01", &"hive", Vector3(0.0, 0.0, -110.0))

	# --- M04 auto-chained: alert 4 -> hijack tank -> 2 vehicles destroyed -> evade alert 0 ---
	var chained_m4: bool = mm.active_mission != null and mm.active_mission.mission_id == &"m04_strike_team_hunt"
	bus.alert_level_changed.emit(4, 15.0, Vector3.ZERO)
	var dummy_tank := Node3D.new()
	dummy_tank.name = "BlackwatchTank"
	bus.vehicle_hijacked.emit(self, dummy_tank, &"blackwatch_tank")
	bus.vehicle_destroyed.emit(dummy_tank, Vector3.ZERO)
	bus.vehicle_destroyed.emit(dummy_tank, Vector3.ZERO)
	bus.alert_level_changed.emit(0, 0.0, Vector3.ZERO)
	dummy_tank.free()

	# --- M05 auto-chained: 3 hunters -> down gunship -> consume final commander ---
	var chained_m5: bool = mm.active_mission != null and mm.active_mission.mission_id == &"m05_apex_showdown"
	for _i: int in range(3):
		bus.entity_killed.emit(null, self, &"hunter_brawler", 600, Vector3.ZERO)
	var dummy_heli := Node3D.new()
	dummy_heli.name = "BlackwatchHeliGunship"
	bus.vehicle_destroyed.emit(dummy_heli, Vector3(0.0, 28.0, -96.0))
	dummy_heli.free()
	bus.entity_consumed.emit(self, &"blackwatch_commander", &"blackwatch_commander", 60.0, false, &"web_12")

	assert_true(
		chained_m2 and chained_m3 and chained_m4 and chained_m5
		and completed_ids == [
			&"m01_outbreak_awakening",
			&"m02_blackwatch_infiltration",
			&"m03_hive_assault",
			&"m04_strike_team_hunt",
			&"m05_apex_showdown",
		]
		and mm.is_campaign_complete()
		and gs.is_power_unlocked(&"blade")
		and gs.is_power_unlocked(&"hammerfist")
		and gs.is_power_unlocked(&"whipfist")
		and gs.is_power_unlocked(&"armor")
		and gs.ep == 35500
		and objective_updates.size() >= 15,
		"M5/6A: Full 5-mission story campaign progresses end-to-end, unlocks powers, and awards 35,500 EP",
		"completed=%s ep=%d complete=%s obj_updates=%d" % [str(completed_ids), gs.ep, str(mm.is_campaign_complete()), objective_updates.size()]
	)

	bus.mission_completed.disconnect(on_complete)
	bus.mission_objective_updated.disconnect(on_obj)
	remove_child(mm)
	mm.free()
	await get_tree().process_frame


func _test_four_side_events_medals() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	var bus: GameEventBus = GameEventBus.instance
	if gs == null or bus == null:
		return
	gs.reset_to_defaults()

	var sem := SideEventManager.new()
	add_child(sem)
	assert_true(
		sem.get_events().size() == 4,
		"M5/6A: SideEventManager loads all 4 replayable Side Events"
	)

	# 1. Glide Target -> Gold medal (1.8m <= 2.5m -> 2.5x * 2000 = 5000 EP)
	sem.start_event(&"ev_glide_target")
	var m_glide: StringName = sem.record_landing_distance(1.8)

	# 2. Claws Kill Frenzy -> Silver medal (12 kills >= 10, < 18)
	gs.set_active_power(&"offensive", &"claws")
	sem.start_event(&"ev_kill_claws")
	for _i: int in range(12):
		bus.entity_killed.emit(null, self, &"walker_civilian", 50, Vector3.ZERO)
	var m_claws: StringName = sem.finish_active_event()

	# 3. Rooftop Race -> Gold medal (hit all 4 checkpoints in 15s <= 32s)
	sem.start_event(&"ev_rooftop_race")
	sem.elapsed_time = 15.0
	var race_pts: Array[Vector3] = [
		Vector3(24.0, 24.0, 26.0),
		Vector3(26.0, 46.0, -2.0),
		Vector3(-24.0, 48.0, -28.0),
		Vector3(24.0, 56.0, -78.0),
	]
	for pt: Vector3 in race_pts:
		sem.record_checkpoint_position(pt)
	var m_race: StringName = sem.last_medal

	# 4. Tank Rampage -> Bronze medal (2 destroyed vehicles = 6 score >= 6)
	sem.start_event(&"ev_tank_rampage")
	bus.vehicle_destroyed.emit(null, Vector3.ZERO)
	bus.vehicle_destroyed.emit(null, Vector3.ZERO)
	var m_tank: StringName = sem.finish_active_event()

	assert_true(
		m_glide == &"gold"
		and m_claws == &"silver"
		and m_race == &"gold"
		and m_tank == &"bronze"
		and sem.get_best_medal(&"ev_glide_target") == &"gold"
		and gs.ep == (5000 + 3750 + 5500 + 3000),
		"M5/6A: All 4 Side Events grade Bronze/Silver/Gold medals accurately and pay scaled EP rewards",
		"medals=%s/%s/%s/%s ep=%d" % [String(m_glide), String(m_claws), String(m_race), String(m_tank), gs.ep]
	)

	remove_child(sem)
	sem.free()
	await get_tree().process_frame


func _test_upgrade_manager_tree_and_modifiers() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	var bus: GameEventBus = GameEventBus.instance
	if gs == null or bus == null:
		return
	gs.reset_to_defaults()

	var um := UpgradeManager.new()
	add_child(um)

	assert_true(
		um.get_all_upgrades().size() >= 16,
		"M5/6A: UpgradeManager loads >=16 UpgradeDefinition resources across categories",
		"count=%d" % um.get_all_upgrades().size()
	)

	# Reject insufficient EP
	var no_ep_fail: bool = not um.purchase_upgrade(&"upg_pow_claws_rend")
	# Give EP, reject unmet prerequisite (blade requires claws_rend)
	gs.add_ep(10000)
	var prereq_fail: bool = not um.purchase_upgrade(&"upg_pow_blade")

	var purchased_signals: Array[StringName] = []
	var on_upg: Callable = func(uid: StringName) -> void:
		purchased_signals.append(uid)
	bus.upgrade_purchased.connect(on_upg)

	var bought_claws: bool = um.purchase_upgrade(&"upg_pow_claws_rend") # 600
	var bought_blade: bool = um.purchase_upgrade(&"upg_pow_blade") # 2000 (unlocks blade)
	var bought_hp1: bool = um.purchase_upgrade(&"upg_srv_health_boost_1") # 1000 (+50 HP)
	var bought_sprint: bool = um.purchase_upgrade(&"upg_mov_sprint_boost") # 800 (1.18x)
	var dup_blocked: bool = not um.purchase_upgrade(&"upg_pow_blade")

	assert_true(
		no_ep_fail
		and prereq_fail
		and bought_claws
		and bought_blade
		and bought_hp1
		and bought_sprint
		and dup_blocked
		and gs.ep == (10000 - 600 - 2000 - 1000 - 800)
		and gs.is_power_unlocked(&"blade")
		and is_equal_approx(gs.player_max_hp, 150.0)
		and is_equal_approx(um.get_modifier("sprint_speed_mult", 1.0), 1.18)
		and purchased_signals.size() == 4,
		"M5/6A: UpgradeManager enforces EP/prerequisites, unlocks powers, updates max_hp & live multipliers",
		"ep=%d max_hp=%.1f sprint_m=%.2f sigs=%d" % [gs.ep, gs.player_max_hp, um.get_modifier("sprint_speed_mult", 1.0), purchased_signals.size()]
	)

	bus.upgrade_purchased.disconnect(on_upg)
	remove_child(um)
	um.free()
	await get_tree().process_frame


func _test_save_manager_atomic_roundtrip() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		return
	gs.reset_to_defaults()

	var sm := SaveManager.new()
	sm.save_dir = "user://test_saves_m5_isolated"
	add_child(sm)

	var um := UpgradeManager.new()
	add_child(um)

	# Populate rich progression state
	gs.add_ep(9500)
	um.purchase_upgrade(&"upg_pow_claws_rend")
	um.purchase_upgrade(&"upg_pow_blade")
	um.purchase_upgrade(&"upg_srv_health_boost_1")
	gs.set_active_power(&"offensive", &"blade")
	gs.set_disguise(&"blackwatch_commander")
	gs.unlock_web_node(&"web_01", "Patient Zero")
	gs.complete_mission(&"m01_outbreak_awakening", 0)
	gs.mark_landmark_destroyed(&"hive_red_01", &"hive", Vector3(0.0, 0.0, -110.0), &"red_infected_core")
	gs.completed_side_events[&"ev_glide_target"] = &"gold"

	var expected_ep: int = gs.ep
	var saved_ok: bool = sm.save_game("test_slot_1", {
		"player_position": Vector3(12.5, 46.2, -18.0),
		"player_yaw": 1.25,
	})
	var tmp_leftover: bool = FileAccess.file_exists(sm.get_slot_path("test_slot_1") + ".tmp")
	var listed: Array[Dictionary] = sm.list_saves()

	# Wipe state completely and verify clean load roundtrip + live UpgradeManager recompute
	gs.reset_to_defaults()
	um.recompute_modifiers_from_game_state()
	var wiped_hp: float = gs.player_max_hp

	var loaded: Dictionary = sm.load_game("test_slot_1")
	var ws: Dictionary = loaded.get("world_state", {}) as Dictionary
	var loaded_pos: Vector3 = ws.get("player_position", Vector3.ZERO) as Vector3

	assert_true(
		saved_ok
		and not tmp_leftover
		and sm.has_save("test_slot_1")
		and listed.size() >= 1
		and is_equal_approx(wiped_hp, 100.0)
		and gs.ep == expected_ep
		and gs.active_offensive_power == &"blade"
		and gs.active_disguise_id == &"blackwatch_commander"
		and (&"web_01" in gs.unlocked_web_nodes)
		and (&"m01_outbreak_awakening" in gs.completed_missions)
		and (&"hive_red_01" in gs.destroyed_landmarks)
		and gs.completed_side_events.get(&"ev_glide_target", &"none") == &"gold"
		and is_equal_approx(gs.player_max_hp, 150.0)
		and loaded_pos.is_equal_approx(Vector3(12.5, 46.2, -18.0)),
		"M5/6A: SaveManager atomic JSON save/load roundtrips complete GameState, upgrades, and Vector3 world state",
		"saved=%s ep=%d/%d hp=%.1f pos=%s" % [str(saved_ok), gs.ep, expected_ep, gs.player_max_hp, str(loaded_pos)]
	)

	# Corrupt JSON handling safety
	var bad_path: String = sm.get_slot_path("corrupt_slot")
	var f: FileAccess = FileAccess.open(bad_path, FileAccess.WRITE)
	if f != null:
		f.store_string("{invalid json!!!")
		f.close()
	var bad_loaded: Dictionary = sm.load_game("corrupt_slot")
	assert_true(bad_loaded.is_empty(), "M5/6A: SaveManager rejects corrupt JSON gracefully without crashing")

	# Clean up isolated test saves directory
	sm.delete_save("test_slot_1")
	sm.delete_save("corrupt_slot")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(sm.save_dir))

	remove_child(um)
	um.free()
	remove_child(sm)
	sm.free()
	await get_tree().process_frame
