extends TestSuiteBase

## Track 5A + 5B + 6A Headless Test Suite:
## Covers Manhattan Districts, InfectedHive & MilitaryBase landmarks, Population/Traffic/Skirmish
## budgets & culling, 5-Mission Story Campaign, 4 Replayable Side Events, 18 EP Upgrades,
## and Atomic JSON Save/Load roundtrip.


class MockHumanShieldPlayer extends Node3D:
	var absorb_next_hit: bool = true
	var absorbed_hits: int = 0
	var last_absorbed_amount: float = 0.0

	func try_absorb_human_shield_hit(damage_info: Variant) -> bool:
		if not absorb_next_hit:
			return false
		absorbed_hits += 1
		if damage_info is DamageInfo:
			last_absorbed_amount = (damage_info as DamageInfo).amount
		elif damage_info is Dictionary:
			last_absorbed_amount = float((damage_info as Dictionary).get("amount", 0.0))
		return true


class MockActiveBlockPowerComponent extends BiomassPowerComponent:
	var blocking_active: bool = false

	func is_shield_blocking() -> bool:
		return blocking_active


class MockEfficacyConsumable extends Node3D:
	var heal_val: float = 30.0
	var cm_val: float = 0.20
	var dead_flag: bool = false

	func _ready() -> void:
		add_to_group("consumable")

	func can_be_consumed() -> bool:
		return not dead_flag

	func is_dead() -> bool:
		return dead_flag

	func get_faction() -> StringName:
		return &"civilian"

	func get_consume_data() -> Dictionary:
		return {
			"display_name": "Test Target",
			"faction": &"civilian",
			"archetype_id": &"civilian",
			"disguise_id": &"civilian",
			"model_path": "",
			"heal_amount": heal_val,
			"critical_mass_gain": cm_val,
			"ep_reward": 50,
			"web_node_id": &"",
			"is_commander": false,
		}

	func begin_consume_grapple(_consumer: Node3D) -> void:
		pass

	func finish_consumed() -> void:
		dead_flag = true


class MockBuildingFootprintCity extends Node3D:
	var blocked_rects: Array[Rect2] = []

	func _enter_tree() -> void:
		add_to_group(&"city_map_source")

	func is_point_clear_of_buildings(pos: Vector3, margin: float = 4.0) -> bool:
		var pt := Vector2(pos.x, pos.z)
		for rect: Rect2 in blocked_rects:
			if rect.grow(margin).has_point(pt):
				return false
		return true


func suite_name() -> String:
	return "world_missions_progression"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()
		if BlacklightGameState.instance.has_meta("upgrade_modifiers"):
			BlacklightGameState.instance.remove_meta("upgrade_modifiers")
		if BlacklightGameState.instance.has_meta("unlocked_devastators"):
			BlacklightGameState.instance.remove_meta("unlocked_devastators")

	await _test_district_manager_and_atmosphere()
	await _test_infected_hive_landmark()
	await _test_military_base_dual_paths()
	await _test_ecosystem_budgets_and_skirmishes()
	await _test_wave4_traffic_skirmish_and_landmarks()
	await _test_five_mission_story_campaign()
	await _test_four_side_events_medals()
	await _test_wave5_missions_events_hvt()
	await _test_upgrade_manager_tree_and_modifiers()
	await _test_all_18_upgrades_live_efficacy()
	await _test_save_manager_atomic_roundtrip()
	await _test_live_scene_save_load_and_new_game_reset()

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()
		if BlacklightGameState.instance.has_meta("upgrade_modifiers"):
			BlacklightGameState.instance.remove_meta("upgrade_modifiers")
		if BlacklightGameState.instance.has_meta("unlocked_devastators"):
			BlacklightGameState.instance.remove_meta("unlocked_devastators")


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
		gs.set_disguise(&"aegis_trooper")
		gs.set_alert_level(0)
	var entered_disguised: bool = base_a.attempt_covert_infiltration()
	if GameEventBus.instance != null:
		GameEventBus.instance.entity_consumed.emit(self, &"aegis_commander", &"aegis_commander", 50.0, true, &"web_cmd_test")

	assert_true(
		blocked_undisguised
		and entered_disguised
		and base_a.commander_consumed
		and base_a.is_dead()
		and gs != null and (&"web_cmd_test" in gs.unlocked_web_nodes),
		"M4/5A: MilitaryBase enforces Aegis disguise for covert infiltration and unlocks Web node on Commander consume"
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
		&"aegis": proxy_scene,
		&"infected": proxy_scene,
	}
	pop.max_active_npcs = 99 # Must clamp to HARD_NPC_CAP (28)
	pop.despawn_radius = 60.0
	add_child(pop)

	for i: int in range(40):
		pop.spawn_npc_for_faction(&"infected" if i % 2 == 0 else &"aegis", Vector3(14.0, 0.05, float(i) * 0.5))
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

	# 2. TrafficDirector cap (<= 8), zero teleport in tick_traffic(), and hijack detachment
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
	var teleport_dist: float = first_car.global_position.distance_to(start_pos) if first_car != null else -1.0
	if first_car != null and GameEventBus.instance != null:
		GameEventBus.instance.vehicle_hijacked.emit(self, first_car, &"nyc_taxi")
	var after_hijack_count: int = traffic.get_active_vehicle_count()
	assert_true(
		traffic_count > 0 and traffic_count <= TrafficDirector.HARD_TRAFFIC_CAP
		and is_equal_approx(teleport_dist, 0.0)
		and after_hijack_count == traffic_count - 1,
		"M4/5B: TrafficDirector caps traffic <=8, never teleports global_position in tick_traffic(), and detaches hijacked vehicles",
		"count=%d teleport_dist=%.3f after_hijack=%d" % [traffic_count, teleport_dist, after_hijack_count]
	)
	traffic.clear_all()
	remove_child(traffic)
	traffic.free()

	# 3. SkirmishDirector border skirmish + Strike Team military vehicle cap (<= 3)
	var skirmish := SkirmishDirector.new()
	skirmish.allow_proxy_fallback = true
	skirmish.scene_overrides = {
		&"aegis_apc": proxy_scene,
		&"aegis_tank": proxy_scene,
		&"aegis_heli": proxy_scene,
		&"aegis_trooper": proxy_scene,
		&"aegis_heavy": proxy_scene,
		&"aegis_commander": proxy_scene,
		&"walker_civilian": proxy_scene,
		&"hunter_brawler": proxy_scene,
	}
	skirmish.max_military_vehicles = 10 # Must clamp to HARD_MILITARY_VEHICLE_CAP (3)
	add_child(skirmish)

	var skirmish_events: Array[Vector3] = []
	var on_skirmish: Callable = func(pos: Vector3, fa: StringName, fb: StringName) -> void:
		if fa == &"aegis" and fb == &"infected":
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
		"M4/5B: SkirmishDirector stages Aegis vs Infected battles and caps Strike Team vehicles <=3",
		"skirmish_events=%d mil_vehicles=%d" % [skirmish_events.size(), mil_count]
	)

	if GameEventBus.instance != null and GameEventBus.instance.faction_skirmish_started.is_connected(on_skirmish):
		GameEventBus.instance.faction_skirmish_started.disconnect(on_skirmish)
	skirmish.clear_all()
	remove_child(skirmish)
	skirmish.free()
	await get_tree().process_frame


func _test_wave4_traffic_skirmish_and_landmarks() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs != null:
		gs.reset_to_defaults()

	# --- 1. TrafficDirector single-ownership movement with real CivilianTrafficCar ---
	var traffic_arena := Node3D.new()
	traffic_arena.name = "Wave4TrafficArena"
	add_child(traffic_arena)

	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var floor_col := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(240.0, 1.0, 360.0)
	floor_col.shape = floor_box
	floor_col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(floor_col)
	traffic_arena.add_child(floor_body)

	var traffic := TrafficDirector.new()
	traffic.auto_tick = true
	traffic.max_traffic_cars = 4
	traffic_arena.add_child(traffic)
	await step_physics(2)

	var spawned_car: Node3D = traffic.spawn_car_in_lane(0, 0.2)
	var is_real_car: bool = spawned_car is CivilianTrafficCar
	var self_driving_flag: bool = traffic.is_car_self_driving(spawned_car)
	var waypoints_assigned: bool = is_real_car and (spawned_car as CivilianTrafficCar).lane_waypoints.size() == 2

	# Directly invoking _process() / tick_traffic() must NEVER teleport car.global_position.
	var pre_tick_pos: Vector3 = spawned_car.global_position if spawned_car != null else Vector3.ZERO
	traffic.tick_traffic(pre_tick_pos, 0.5)
	traffic._process(0.5)
	var process_teleport_delta: float = spawned_car.global_position.distance_to(pre_tick_pos) if spawned_car != null else 999.0

	# Physics ticks drive CivilianTrafficCar smoothly via move_and_slide().
	await step_physics(28)
	var physics_moved_dist: float = spawned_car.global_position.distance_to(pre_tick_pos) if spawned_car != null else 0.0

	assert_true(
		is_real_car
		and self_driving_flag
		and waypoints_assigned
		and is_equal_approx(process_teleport_delta, 0.0)
		and physics_moved_dist > 1.5,
		"W4: TrafficDirector spawns self_driving CivilianTrafficCar, never teleports in _process(), and lets physics move_and_slide() own motion",
		"real=%s self_drv=%s wps=%s teleport=%.4f phys_dist=%.2f" % [
			str(is_real_car), str(self_driving_flag), str(waypoints_assigned), process_teleport_delta, physics_moved_dist
		]
	)
	traffic.clear_all()
	remove_child(traffic_arena)
	traffic_arena.free()
	await get_tree().process_frame

	# --- 2. SkirmishDirector pruning (3+ sequential cycles) & zero Layer-1 building overlap ---
	var sk_arena := Node3D.new()
	sk_arena.name = "Wave4SkirmishArena"
	add_child(sk_arena)

	var sk_floor := StaticBody3D.new()
	sk_floor.name = "Floor"
	sk_floor.collision_layer = 1
	sk_floor.collision_mask = 0
	var sk_fcol := CollisionShape3D.new()
	var sk_fbox := BoxShape3D.new()
	sk_fbox.size = Vector3(260.0, 1.0, 320.0)
	sk_fcol.shape = sk_fbox
	sk_fcol.position = Vector3(0.0, -0.5, 0.0)
	sk_floor.add_child(sk_fcol)
	sk_arena.add_child(sk_floor)

	# Build East & West Manhattan skyscraper walls (|x| in [16, 48]) plus a blocker right on naive offset (-6, 34).
	var bldg_defs: Array[Dictionary] = [
		{"name": "EastSkyscraperBlock", "pos": Vector3(32.0, 22.0, 0.0), "size": Vector3(32.0, 44.0, 220.0)},
		{"name": "WestSkyscraperBlock", "pos": Vector3(-32.0, 22.0, 0.0), "size": Vector3(32.0, 44.0, 220.0)},
		{"name": "OffsetBlockerBldg", "pos": Vector3(-6.0, 14.0, 28.0), "size": Vector3(10.0, 28.0, 12.0)},
	]
	var mock_city := MockBuildingFootprintCity.new()
	for bd: Dictionary in bldg_defs:
		var b_body := StaticBody3D.new()
		b_body.name = str(bd["name"])
		b_body.collision_layer = 1
		b_body.collision_mask = 0
		var b_col := CollisionShape3D.new()
		var b_box := BoxShape3D.new()
		var sz: Vector3 = bd["size"] as Vector3
		var bp: Vector3 = bd["pos"] as Vector3
		b_box.size = sz
		b_col.shape = b_box
		b_col.position = bp
		b_body.add_child(b_col)
		sk_arena.add_child(b_body)
		mock_city.blocked_rects.append(Rect2(bp.x - sz.x * 0.5, bp.z - sz.z * 0.5, sz.x, sz.z))
	sk_arena.add_child(mock_city)

	var proxy_scene: PackedScene = _make_proxy_packed_scene()
	var skirmish := SkirmishDirector.new()
	skirmish.allow_proxy_fallback = true
	skirmish.max_active_skirmishes = 2
	skirmish.scene_overrides = {
		&"aegis_apc": proxy_scene,
		&"aegis_tank": proxy_scene,
		&"aegis_heli": proxy_scene,
		&"aegis_trooper": proxy_scene,
		&"aegis_heavy": proxy_scene,
		&"aegis_commander": proxy_scene,
		&"walker_civilian": proxy_scene,
		&"hunter_brawler": proxy_scene,
	}
	sk_arena.add_child(skirmish)
	await step_physics(3)

	# Run 4 sequential skirmish cycles (> max_active_skirmishes=2) proving dead skirmishes prune cleanly.
	var cycles_started: int = 0
	var pruned_every_cycle: bool = true
	for _cycle: int in range(4):
		var res: Dictionary = skirmish.trigger_border_skirmish(Vector3(0.0, 0.0, -54.0))
		if bool(res.get("started", false)):
			cycles_started += 1
		var spawned_units: Array = res.get("units", []) as Array
		for u_v: Variant in spawned_units:
			if u_v is Node and is_instance_valid(u_v as Node):
				(u_v as Node).queue_free()
		await get_tree().process_frame
		if skirmish.get_active_skirmish_count() != 0:
			pruned_every_cycle = false

	assert_true(
		cycles_started == 4 and pruned_every_cycle,
		"W4: SkirmishDirector prunes completed skirmishes in _prune_dead_refs() and sustains 4+ sequential skirmish cycles",
		"cycles=%d pruned_ok=%s active=%d" % [cycles_started, str(pruned_every_cycle), skirmish.get_active_skirmish_count()]
	)

	# Dispatch Strike Team around a player perched on a skyscraper rooftop (x=24, y=22, z=-6).
	var strike_res: Dictionary = skirmish.dispatch_strike_team(5, Vector3(24.0, 22.0, -6.0))
	var spawned_vehicles: Array = strike_res.get("spawned_vehicles", []) as Array
	var spawned_troops: Array = strike_res.get("spawned_troops", []) as Array
	var all_clear_of_buildings: bool = not spawned_vehicles.is_empty() and not spawned_troops.is_empty()
	var overlap_details: Array[String] = []
	for v_v: Variant in spawned_vehicles:
		var vn: Node3D = v_v as Node3D
		if vn == null:
			continue
		var clear_v: bool = skirmish.is_spawn_position_clear(vn.global_position, 4.0, 3.2)
		var city_clear_v: bool = mock_city.is_point_clear_of_buildings(vn.global_position, 4.0)
		if not clear_v or not city_clear_v:
			all_clear_of_buildings = false
			overlap_details.append("veh@%s(phys=%s,city=%s)" % [str(vn.global_position), str(clear_v), str(city_clear_v)])
	for t_v: Variant in spawned_troops:
		var tn: Node3D = t_v as Node3D
		if tn == null:
			continue
		var clear_t: bool = skirmish.is_spawn_position_clear(tn.global_position, 1.5, 2.0)
		var street_y_ok: bool = tn.global_position.y <= 1.0
		if not clear_t or not street_y_ok:
			all_clear_of_buildings = false
			overlap_details.append("troop@%s(phys=%s,y_ok=%s)" % [str(tn.global_position), str(clear_t), str(street_y_ok)])

	assert_true(
		all_clear_of_buildings,
		"W4: Strike Team vehicles & troops clamp onto clear road lanes with zero Layer-1 building overlap",
		"veh=%d troops=%d issues=%s" % [spawned_vehicles.size(), spawned_troops.size(), str(overlap_details)]
	)

	skirmish.clear_all()
	remove_child(sk_arena)
	sk_arena.free()
	await get_tree().process_frame

	# --- 3. 3-Stage Landmarks (INTACT -> DAMAGED -> RUINED), Infection Drop -0.40, Single Detector Arch & Valid Web ID ---
	if gs != null:
		gs.reset_to_defaults()

	var dm := DistrictManager.new()
	add_child(dm)
	var web_mgr := MemoryWebManager.new()
	add_child(web_mgr)

	var hive_packed: PackedScene = ResourceLoader.load("res://scenes/world/infected_hive.tscn") as PackedScene
	var hive: InfectedHive = hive_packed.instantiate() as InfectedHive
	hive.landmark_id = &"hive_w4_3stage_01"
	hive.auto_spawn_enabled = false
	add_child(hive)
	hive.global_position = Vector3(0.0, 0.0, -110.0)

	var red_inf_before: float = dm.get_infection_level(&"red_infected_core")
	var hive_stage_0: StringName = hive.get_damage_stage_name()
	var hive_spire: Node3D = hive.get_node_or_null("VisualRoot/HiveCoreSpire") as Node3D
	var hive_intact_vis: bool = hive_spire == null or hive_spire.visible

	# Drop to 40% HP -> DAMAGED stage
	hive.apply_damage(DamageInfo.create(360.0, self, &"player"))
	var hive_stage_1: StringName = hive.get_damage_stage_name()
	var hive_dmg_vis: Node3D = hive.get_node_or_null("VisualRoot/DamagedVisuals") as Node3D
	var hive_smoke: Node3D = hive.get_node_or_null("VisualRoot/DamageSmokeEmitter") as Node3D
	var hive_smoke_col: GPUParticles3D = hive_smoke.get_node_or_null("SmokeColumn") as GPUParticles3D if hive_smoke != null else null
	var hive_dmg_ok: bool = (
		hive_stage_1 == &"DAMAGED"
		and hive_dmg_vis != null and hive_dmg_vis.visible
		and hive_smoke_col != null and hive_smoke_col.emitting
	)

	# Drop to 0% HP -> RUINED stage + -0.40 infection drop
	hive.apply_damage(DamageInfo.create(300.0, self, &"player"))
	var hive_stage_2: StringName = hive.get_damage_stage_name()
	var hive_rubble: Node3D = hive.get_node_or_null("VisualRoot/RuinedRubbleVisuals") as Node3D
	var hive_spire_hidden: bool = hive_spire == null or (not hive_spire.visible and not is_equal_approx(hive_spire.scale.y, 0.14))
	var hive_rubble_no_col: bool = hive_rubble != null and hive_rubble.visible and not subtree_has_collider(hive.get_node("VisualRoot"))
	var red_inf_after: float = dm.get_infection_level(&"red_infected_core")
	var inf_drop_ok: bool = absf((red_inf_before - red_inf_after) - 0.40) < 0.02

	assert_true(
		hive_stage_0 == &"INTACT"
		and hive_intact_vis
		and hive_dmg_ok
		and hive_stage_2 == &"RUINED"
		and hive_spire_hidden
		and hive_rubble_no_col
		and inf_drop_ok,
		"W4: InfectedHive transitions INTACT -> DAMAGED -> RUINED with collider-free rubble pile and -0.40 infection drop",
		"stages=%s/%s/%s dmg_ok=%s hidden=%s rubble=%s inf=%.2f->%.2f" % [
			String(hive_stage_0), String(hive_stage_1), String(hive_stage_2),
			str(hive_dmg_ok), str(hive_spire_hidden), str(hive_rubble_no_col), red_inf_before, red_inf_after
		]
	)
	remove_child(hive)
	hive.free()

	# MilitaryBase: valid default commander_web_node_id, <= 1 detector arch at (0,0,6.2), and 3-stage progression
	var base_host := Node3D.new()
	base_host.name = "Wave4BaseHost"
	add_child(base_host)
	var base_packed: PackedScene = ResourceLoader.load("res://scenes/world/military_base.tscn") as PackedScene
	var base: MilitaryBase = base_packed.instantiate() as MilitaryBase
	base.landmark_id = &"base_w4_3stage_01"
	base_host.add_child(base)

	var default_web_id_valid: bool = (
		base.commander_web_node_id == &"mem_08_strike_commander"
		and web_mgr.has_node_def(base.commander_web_node_id)
	)
	var arch_count_before_spawn: int = base.get_active_detector_arch_count()
	base.spawn_garrison_and_detector()
	var arch_count_after_spawn: int = base.get_active_detector_arch_count()
	base.spawn_garrison_and_detector()
	var arch_count_after_resync: int = base.get_active_detector_arch_count()
	var static_arch_removed: bool = base.get_node_or_null("VisualRoot/ViralDetectorArchVisual") == null

	var base_stage_0: StringName = base.get_damage_stage_name()
	var base_tower: Node3D = base.get_node_or_null("VisualRoot/WatchtowerVisual") as Node3D
	base.apply_damage(DamageInfo.create(330.0, self, &"player"))
	var base_stage_1: StringName = base.get_damage_stage_name()
	var base_dmg_vis: Node3D = base.get_node_or_null("VisualRoot/DamagedVisuals") as Node3D
	var base_smoke: Node3D = base.get_node_or_null("VisualRoot/DamageSmokeEmitter") as Node3D
	var base_smoke_col: GPUParticles3D = base_smoke.get_node_or_null("SmokeColumn") as GPUParticles3D if base_smoke != null else null
	var base_dmg_ok: bool = (
		base_stage_1 == &"DAMAGED"
		and base_dmg_vis != null and base_dmg_vis.visible
		and base_smoke_col != null and base_smoke_col.emitting
	)

	base.apply_damage(DamageInfo.create(300.0, self, &"player"))
	var base_stage_2: StringName = base.get_damage_stage_name()
	var base_rubble: Node3D = base.get_node_or_null("VisualRoot/RuinedRubbleVisuals") as Node3D
	var base_tower_hidden: bool = base_tower == null or (not base_tower.visible and not is_equal_approx(base_tower.scale.y, 0.22))
	var base_rubble_no_col: bool = base_rubble != null and base_rubble.visible and not subtree_has_collider(base.get_node("VisualRoot"))

	assert_true(
		default_web_id_valid
		and arch_count_before_spawn == 1
		and arch_count_after_spawn == 1
		and arch_count_after_resync == 1
		and static_arch_removed
		and base_stage_0 == &"INTACT"
		and base_dmg_ok
		and base_stage_2 == &"RUINED"
		and base_tower_hidden
		and base_rubble_no_col,
		"W4: MilitaryBase uses valid mem_08_strike_commander, keeps <=1 detector arch at (0,0,6.2), and transitions INTACT -> DAMAGED -> RUINED",
		"web=%s(%s) arch=%d/%d/%d static_rm=%s stages=%s/%s/%s dmg_ok=%s hidden=%s rubble=%s" % [
			String(base.commander_web_node_id), str(default_web_id_valid),
			arch_count_before_spawn, arch_count_after_spawn, arch_count_after_resync, str(static_arch_removed),
			String(base_stage_0), String(base_stage_1), String(base_stage_2),
			str(base_dmg_ok), str(base_tower_hidden), str(base_rubble_no_col)
		]
	)

	# Proximity-gated garrison activation + capture freeze safety check
	var prox_host := Node3D.new()
	add_child(prox_host)
	var prox_base: MilitaryBase = base_packed.instantiate() as MilitaryBase
	prox_base.landmark_id = &"base_w4_prox_01"
	prox_base.auto_spawn_garrison = true
	prox_base.activation_radius = 95.0
	prox_host.add_child(prox_base)
	prox_base.global_position = Vector3(0.0, 0.0, -50.0)

	var dummy_player := Node3D.new()
	dummy_player.name = "Player"
	dummy_player.add_to_group(&"player")
	prox_host.add_child(dummy_player)
	dummy_player.global_position = Vector3(0.0, 0.0, 120.0) # 170m away (> 95m)
	await get_tree().process_frame
	var idle_far: bool = prox_base.get_active_garrison_count() == 0

	# Move within 95m while capture-frozen (ai_enabled = false) -> must stay frozen!
	prox_base.ai_enabled = false
	dummy_player.global_position = Vector3(0.0, 0.0, -30.0) # 20m away (<= 95m)
	await get_tree().process_frame
	var frozen_blocked: bool = prox_base.get_active_garrison_count() == 0

	# Unfreeze -> spawns garrison cleanly!
	prox_base.ai_enabled = true
	await get_tree().process_frame
	var activated_near: bool = prox_base.get_active_garrison_count() >= 1 and prox_base.get_active_detector_arch_count() == 1

	assert_true(
		idle_far and frozen_blocked and activated_near,
		"W4: MilitaryBase gates garrison activation by 95m proximity and respects capture freeze cleanly",
		"idle_far=%s frozen=%s near=%s(garrison=%d,arch=%d)" % [
			str(idle_far), str(frozen_blocked), str(activated_near),
			prox_base.get_active_garrison_count(), prox_base.get_active_detector_arch_count()
		]
	)

	remove_child(prox_host)
	prox_host.free()
	remove_child(base_host)
	base_host.free()
	remove_child(web_mgr)
	web_mgr.free()
	remove_child(dm)
	dm.free()
	if gs != null:
		gs.reset_to_defaults()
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
	mm.stage_encounters_enabled = false
	add_child(mm)

	var mock_player := Node3D.new()
	mock_player.name = "MockCampaignPlayer"
	mock_player.add_to_group(&"player")
	add_child(mock_player)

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
		bus.entity_killed.emit(null, mock_player, &"walker_civilian", 100, Vector3.ZERO)
	bus.entity_consumed.emit(mock_player, &"walker_civilian", &"civilian", 35.0, false, &"")

	# --- M02 auto-chained: disguise -> smash viral detector -> consume commander ---
	var chained_m2: bool = mm.active_mission != null and mm.active_mission.mission_id == &"m02_aegis_infiltration"
	gs.set_disguise(&"aegis_trooper")
	bus.landmark_destroyed.emit(&"vd_01", &"viral_detector", Vector3(32.0, 0.0, -28.0))
	bus.entity_consumed.emit(mock_player, &"aegis_commander", &"aegis_commander", 50.0, true, &"mem_03")

	# --- M03 auto-chained: enter red zone -> 2 hunters -> destroy hive ---
	var chained_m3: bool = mm.active_mission != null and mm.active_mission.mission_id == &"m03_hive_assault"
	bus.zone_entered.emit(&"red_infected_core", &"red_infected", "Red Infected Core")
	bus.entity_killed.emit(null, mock_player, &"hunter_brawler", 500, Vector3.ZERO)
	bus.entity_killed.emit(null, mock_player, &"hunter_brawler", 500, Vector3.ZERO)
	bus.landmark_destroyed.emit(&"hive_01", &"hive", Vector3(0.0, 0.0, -110.0))

	# --- M04 auto-chained: alert 4 -> hijack tank -> 2 vehicles destroyed -> evade alert 0 ---
	var chained_m4: bool = mm.active_mission != null and mm.active_mission.mission_id == &"m04_strike_team_hunt"
	bus.alert_level_changed.emit(4, 15.0, Vector3.ZERO)
	var dummy_tank := Node3D.new()
	dummy_tank.name = "AegisTank"
	bus.vehicle_hijacked.emit(mock_player, dummy_tank, &"aegis_tank")
	bus.vehicle_destroyed.emit(dummy_tank, Vector3.ZERO)
	bus.vehicle_destroyed.emit(dummy_tank, Vector3.ZERO)
	bus.alert_level_changed.emit(0, 0.0, Vector3.ZERO)
	dummy_tank.free()

	# --- M05 auto-chained: 3 hunters -> down gunship -> consume final commander ---
	var chained_m5: bool = mm.active_mission != null and mm.active_mission.mission_id == &"m05_apex_showdown"
	for _i: int in range(3):
		bus.entity_killed.emit(null, mock_player, &"hunter_brawler", 600, Vector3.ZERO)
	var dummy_heli := Node3D.new()
	dummy_heli.name = "AegisHeliGunship"
	bus.vehicle_destroyed.emit(dummy_heli, Vector3(0.0, 28.0, -96.0))
	dummy_heli.free()
	bus.entity_consumed.emit(mock_player, &"aegis_commander", &"aegis_commander", 60.0, false, &"mem_12")

	assert_true(
		chained_m2 and chained_m3 and chained_m4 and chained_m5
		and completed_ids == [
			&"m01_outbreak_awakening",
			&"m02_aegis_infiltration",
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
	remove_child(mock_player)
	mock_player.free()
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
	sem.spawn_event_props_enabled = false
	add_child(sem)

	var mock_player := Node3D.new()
	mock_player.name = "MockEventPlayer"
	mock_player.add_to_group(&"player")
	add_child(mock_player)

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
		bus.entity_killed.emit(null, mock_player, &"walker_civilian", 50, Vector3.ZERO)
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

	# 4. Tank Rampage -> Bronze medal (2 destroyed vehicles while piloting = 6 score >= 6)
	var dummy_tank := Node3D.new()
	dummy_tank.name = "MockRampageTank"
	add_child(dummy_tank)
	sem.start_event(&"ev_tank_rampage")
	bus.vehicle_hijacked.emit(mock_player, dummy_tank, &"aegis_tank")
	bus.vehicle_destroyed.emit(null, Vector3.ZERO)
	bus.vehicle_destroyed.emit(null, Vector3.ZERO)
	bus.vehicle_exited.emit(mock_player, dummy_tank)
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

	remove_child(dummy_tank)
	dummy_tank.free()
	remove_child(mock_player)
	mock_player.free()
	remove_child(sem)
	sem.free()
	await get_tree().process_frame


func _test_wave5_missions_events_hvt() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	var bus: GameEventBus = GameEventBus.instance
	if gs == null or bus == null:
		assert_true(false, "W5: GameState and EventBus required for Wave 5 test")
		return
	gs.reset_to_defaults()

	# --- 1. Strict Killer Filtering (MissionManager + SideEventManager) & ObjectiveBeacon3D ---
	var mock_player := Node3D.new()
	mock_player.name = "W5MockPlayer"
	mock_player.add_to_group(&"player")
	add_child(mock_player)

	var mock_ai_killer := Node3D.new()
	mock_ai_killer.name = "W5MockAiTrooper"
	mock_ai_killer.add_to_group(&"ai_actor")
	mock_ai_killer.add_to_group(&"faction_aegis")
	add_child(mock_ai_killer)

	var tank_packed: PackedScene = ResourceLoader.load("res://scenes/vehicles/aegis_tank.tscn") as PackedScene
	var ai_tank: VehicleBase = tank_packed.instantiate() as VehicleBase
	ai_tank.ai_enabled = false
	add_child(ai_tank)

	var player_tank: VehicleBase = tank_packed.instantiate() as VehicleBase
	player_tank.ai_enabled = false
	add_child(player_tank)

	var mm := MissionManager.new()
	mm.auto_start_first_mission = false
	mm.auto_chain_next_mission = false
	mm.stage_encounters_enabled = false
	add_child(mm)

	mm.start_mission(&"m01_outbreak_awakening")
	var beacon: Node3D = mm.get_objective_beacon()
	var beacon_ok: bool = (
		beacon != null
		and beacon.visible
		and not subtree_has_collider(beacon)
	)
	# Advance M01 to step 2 (kill_infected_pack, required_count=3)
	bus.player_telemetry_updated.emit({"position": Vector3(24.0, 22.0, -2.0)})
	bus.power_changed.emit(&"offensive", &"claws")

	# AI-vs-AI skirmish kills & null killer MUST NOT advance objective!
	bus.entity_killed.emit(null, null, &"walker_civilian", 100, Vector3.ZERO)
	bus.entity_killed.emit(null, mock_ai_killer, &"walker_civilian", 100, Vector3.ZERO)
	bus.entity_killed.emit(null, ai_tank, &"walker_civilian", 100, Vector3.ZERO)
	var mission_ignored_ai_kills: bool = mm.current_objective_count == 0

	# Player on-foot kill credits +1
	bus.entity_killed.emit(null, mock_player, &"walker_civilian", 100, Vector3.ZERO)
	var mission_credited_player: bool = mm.current_objective_count == 1

	# Player-piloted vehicle kill credits +1
	player_tank.enter_pilot_mode(mock_player)
	bus.entity_killed.emit(null, player_tank, &"walker_civilian", 100, Vector3.ZERO)
	var mission_credited_player_veh: bool = mm.current_objective_count == 2
	player_tank.exit_pilot_mode()

	assert_true(
		beacon_ok and mission_ignored_ai_kills and mission_credited_player and mission_credited_player_veh,
		"W5: MissionManager ignores AI-vs-AI skirmish kills, credits player & player-piloted vehicle kills, and mounts collider-free ObjectiveBeacon3D",
		"beacon=%s ai_ign=%s p_cred=%s veh_cred=%s count=%d" % [
			str(beacon_ok), str(mission_ignored_ai_kills), str(mission_credited_player), str(mission_credited_player_veh), mm.current_objective_count
		]
	)

	# --- 2. SideEventManager Killer Filtering + ev_tank_rampage Vehicle Gate ---
	var sem := SideEventManager.new()
	sem.spawn_event_props_enabled = false
	add_child(sem)

	gs.set_active_power(&"offensive", &"claws")
	sem.start_event(&"ev_kill_claws")
	bus.entity_killed.emit(null, null, &"walker_civilian", 50, Vector3.ZERO)
	bus.entity_killed.emit(null, mock_ai_killer, &"walker_civilian", 50, Vector3.ZERO)
	bus.entity_killed.emit(null, ai_tank, &"walker_civilian", 50, Vector3.ZERO)
	var claws_ignored_ai: bool = is_equal_approx(sem.current_score, 0.0)
	bus.entity_killed.emit(null, mock_player, &"walker_civilian", 50, Vector3.ZERO)
	var claws_credited_player: bool = is_equal_approx(sem.current_score, 1.0)
	sem.cancel_event()

	# ev_tank_rampage: MUST ignore on-foot kills and credit ONLY player-in-vehicle kills
	sem.start_event(&"ev_tank_rampage")
	bus.entity_killed.emit(null, mock_player, &"walker_civilian", 50, Vector3.ZERO)
	bus.vehicle_destroyed.emit(ai_tank, Vector3.ZERO)
	var tank_ignored_on_foot: bool = (not sem.is_player_in_vehicle()) and is_equal_approx(sem.current_score, 0.0)

	player_tank.enter_pilot_mode(mock_player)
	bus.entity_killed.emit(null, mock_ai_killer, &"walker_civilian", 50, Vector3.ZERO)
	var tank_still_ignored_ai: bool = is_equal_approx(sem.current_score, 0.0)
	bus.entity_killed.emit(null, player_tank, &"walker_civilian", 50, Vector3.ZERO)
	bus.vehicle_destroyed.emit(ai_tank, Vector3.ZERO)
	var tank_credited_in_vehicle: bool = sem.is_player_in_vehicle() and is_equal_approx(sem.current_score, 4.0)
	player_tank.exit_pilot_mode()
	bus.entity_killed.emit(null, mock_player, &"walker_civilian", 50, Vector3.ZERO)
	var tank_blocked_after_exit: bool = (not sem.is_player_in_vehicle()) and is_equal_approx(sem.current_score, 4.0)
	sem.cancel_event()

	assert_true(
		claws_ignored_ai and claws_credited_player
		and tank_ignored_on_foot and tank_still_ignored_ai and tank_credited_in_vehicle and tank_blocked_after_exit,
		"W5: SideEventManager filters AI-vs-AI kills and strictly enforces _is_in_vehicle for ev_tank_rampage",
		"claws_ai=%s claws_p=%s onfoot=%s in_veh_ai=%s in_veh_ok=%s post_exit=%s score=%.1f" % [
			str(claws_ignored_ai), str(claws_credited_player), str(tank_ignored_on_foot),
			str(tank_still_ignored_ai), str(tank_credited_in_vehicle), str(tank_blocked_after_exit), sem.current_score
		]
	)

	remove_child(sem)
	sem.free()
	remove_child(mm)
	mm.free()
	remove_child(player_tank)
	player_tank.free()
	remove_child(ai_tank)
	ai_tank.free()
	remove_child(mock_ai_killer)
	mock_ai_killer.free()
	await get_tree().process_frame

	# --- 3. M05 Apex Strain 3-Phase Boss (Phase 1 -> Phase 2 <=60% -> Phase 3 <=25% -> Defeat completes M05) ---
	gs.reset_to_defaults()
	var boss_mm := MissionManager.new()
	boss_mm.auto_start_first_mission = false
	boss_mm.auto_chain_next_mission = false
	boss_mm.stage_encounters_enabled = true
	add_child(boss_mm)

	var m5_started: bool = boss_mm.start_mission(&"m05_apex_showdown")
	var boss: AiActor = boss_mm.get_active_boss()
	var ctrl: MissionManager.ApexStrainBossController = boss_mm.get_active_boss_controller()
	var phase1_ok: bool = (
		m5_started
		and boss != null
		and ctrl != null
		and is_equal_approx(boss.stats.max_hp, 1200.0)
		and is_equal_approx(boss.current_hp, 1200.0)
		and is_equal_approx(boss.scale.x, 1.32)
		and boss_mm.get_boss_phase() == 1
	)

	# Drop to 58.3% HP (<=60%) -> Phase 2: roar + shockwave + 2 reinforcements
	if boss != null:
		boss.apply_damage(DamageInfo.create(500.0, mock_player, &"player"))
	var phase2_ok: bool = (
		boss_mm.get_boss_phase() == 2
		and ctrl != null
		and ctrl.shockwave_count >= 1
		and ctrl.summoned_reinforcements.size() == 2
	)

	# Drop to 23.3% HP (<=25%) -> Phase 3: enraged groundspike burst + heightened cadence + consume-vulnerable
	if boss != null:
		boss.apply_damage(DamageInfo.create(420.0, mock_player, &"player"))
	var phase3_ok: bool = (
		boss_mm.get_boss_phase() == 3
		and ctrl != null
		and ctrl.groundspike_count >= 1
		and boss != null and boss.is_consume_vulnerable()
		and ctrl.phase_history == [1, 2, 3]
	)

	# Defeat boss with player kill -> completes M05!
	if boss != null:
		boss.apply_damage(DamageInfo.create(400.0, mock_player, &"player"))
	var m5_completed_on_boss_kill: bool = (
		boss_mm.active_mission == null
		and (&"m05_apex_showdown" in gs.completed_missions)
	)

	assert_true(
		phase1_ok and phase2_ok and phase3_ok and m5_completed_on_boss_kill,
		"W5: M05 ApexStrainBoss (1.32x, 1200 HP) transitions cleanly Phase 1 -> 2 (<=60%, +2 adds) -> 3 (<=25%, groundspikes) and completes M05 on defeat",
		"p1=%s p2=%s p3=%s done=%s" % [str(phase1_ok), str(phase2_ok), str(phase3_ok), str(m5_completed_on_boss_kill)]
	)

	remove_child(boss_mm)
	boss_mm.free()
	remove_child(mock_player)
	mock_player.free()
	await get_tree().process_frame

	# --- 4. All 4 SideEventBeacon nodes in manhattan_slice.tscn trigger SideEventManager.start_event() & props ---
	gs.reset_to_defaults()
	var slice_packed: PackedScene = ResourceLoader.load("res://scenes/manhattan_slice.tscn") as PackedScene
	var slice_inst: Node3D = slice_packed.instantiate() as Node3D if slice_packed != null else null
	assert_true(slice_inst != null, "W5: Load manhattan_slice.tscn for SideEventBeacon verification")
	if slice_inst != null:
		add_child(slice_inst)
		await step_physics(3)

		var slice_sem: SideEventManager = slice_inst.get_node_or_null("WorldSystems/SideEventManager") as SideEventManager
		var beacons_root: Node = slice_inst.get_node_or_null("SideEventBeacons")
		var found_ids: Array[StringName] = []
		var all_visuals_collider_free: bool = true
		var all_triggered_ok: bool = slice_sem != null
		var props_verified: Dictionary = {}

		if beacons_root != null:
			for child: Node in beacons_root.get_children():
				if child is SideEventBeacon:
					var b: SideEventBeacon = child as SideEventBeacon
					found_ids.append(b.event_id)
					var vis_node: Node = b.get_node_or_null("VisualRoot")
					if vis_node == null or subtree_has_collider(vis_node):
						all_visuals_collider_free = false
					var started: bool = b.interact()
					var active_ok: bool = started and slice_sem != null and slice_sem.active_event != null and slice_sem.active_event.mission_id == b.event_id
					if not active_ok:
						all_triggered_ok = false
					var props_root: Node3D = slice_sem.get_event_props_root() if slice_sem != null else null
					var has_props: bool = props_root != null and props_root.get_child_count() > 0
					if b.event_id == &"ev_glide_target":
						props_verified[b.event_id] = has_props and props_root.get_node_or_null("GlideBullseyeMarker") != null
					elif b.event_id == &"ev_rooftop_race":
						props_verified[b.event_id] = has_props and props_root.get_node_or_null("RaceCheckpointRing_0") != null and props_root.get_node_or_null("RaceCheckpointRing_3") != null
					elif b.event_id == &"ev_kill_claws":
						props_verified[b.event_id] = has_props and props_root.get_child_count() >= 3
					elif b.event_id == &"ev_tank_rampage":
						props_verified[b.event_id] = has_props and props_root.get_node_or_null("EventRampageTank") != null
					if slice_sem != null:
						slice_sem.cancel_event()
					await get_tree().process_frame

		var all_four_present: bool = (
			found_ids.size() == 4
			and (&"ev_glide_target" in found_ids)
			and (&"ev_rooftop_race" in found_ids)
			and (&"ev_kill_claws" in found_ids)
			and (&"ev_tank_rampage" in found_ids)
		)
		var all_props_ok: bool = (
			bool(props_verified.get(&"ev_glide_target", false))
			and bool(props_verified.get(&"ev_rooftop_race", false))
			and bool(props_verified.get(&"ev_kill_claws", false))
			and bool(props_verified.get(&"ev_tank_rampage", false))
		)
		assert_true(
			all_four_present and all_visuals_collider_free and all_triggered_ok and all_props_ok,
			"W5: All 4 SideEventBeacons exist in manhattan_slice.tscn (collider-free VisualRoot), trigger SideEventManager.start_event(), and spawn real event props",
			"ids=%s vis_clean=%s trig=%s props=%s" % [str(found_ids), str(all_visuals_collider_free), str(all_triggered_ok), str(props_verified)]
		)

		remove_child(slice_inst)
		slice_inst.free()
		await step_physics(2)

	# --- 5. MemoryWebManager 12/12 HVT Spawner + Zero-Collider DNA Marker + Commander Default ID Fix ---
	gs.reset_to_defaults()
	var wm := MemoryWebManager.new()
	add_child(wm)

	var cmdr_packed: PackedScene = ResourceLoader.load("res://scenes/entities/aegis_commander.tscn") as PackedScene
	var cmdr_inst: AiActor = cmdr_packed.instantiate() as AiActor if cmdr_packed != null else null
	var cmdr_default_valid: bool = (
		cmdr_inst != null
		and cmdr_inst.web_node_id == &"mem_01_morgue_orderly"
		and wm.has_node_def(cmdr_inst.web_node_id)
	)
	if cmdr_inst != null:
		cmdr_inst.free()

	var spawned_ids_seen: Dictionary = {}
	var all_markers_clean: bool = true
	var initial_batch_ok: bool = false

	for round_idx: int in range(8):
		wm.maintain_active_hvts()
		var active_map: Dictionary = wm.get_active_hvt_nodes()
		if round_idx == 0:
			initial_batch_ok = active_map.size() >= 2 and active_map.size() <= 3
		if active_map.is_empty():
			break
		for nid_v: Variant in active_map.keys():
			var nid: StringName = StringName(str(nid_v))
			var actor: Node3D = active_map[nid_v] as Node3D
			if actor == null or not is_instance_valid(actor):
				all_markers_clean = false
				continue
			var marker: Node3D = actor.get_node_or_null("HvtDnaMarker") as Node3D
			if (
				not actor.is_in_group(&"web_hvt")
				or marker == null
				or marker.get_child_count() == 0
				or subtree_has_collider(marker)
				or not wm.has_node_def(nid)
			):
				all_markers_clean = false
			spawned_ids_seen[nid] = true
			wm.unlock_node(nid)
			actor.queue_free()
		await get_tree().process_frame

	wm.maintain_active_hvts()
	var none_left_after_12: bool = wm.get_active_hvt_count() == 0 and wm.get_unlocked_count() == 12

	assert_true(
		cmdr_default_valid and initial_batch_ok and all_markers_clean and spawned_ids_seen.size() == 12 and none_left_after_12,
		"W5: MemoryWebManager HVT spawner covers all 12/12 valid .tres IDs, attaches zero-collider DNA markers, and aegis_commander.tscn uses valid mem_01_morgue_orderly",
		"cmdr_def=%s batch=%s markers=%s seen=%d/12 done=%s" % [
			str(cmdr_default_valid), str(initial_batch_ok), str(all_markers_clean), spawned_ids_seen.size(), str(none_left_after_12)
		]
	)

	wm.clear_spawned_hvts()
	remove_child(wm)
	wm.free()
	gs.reset_to_defaults()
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


func _test_all_18_upgrades_live_efficacy() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		assert_true(false, "W3: GameState required for All-18-Upgrades Live Efficacy test")
		return
	gs.reset_to_defaults()
	if gs.has_meta("upgrade_modifiers"):
		gs.remove_meta("upgrade_modifiers")
	if gs.has_meta("unlocked_devastators"):
		gs.remove_meta("unlocked_devastators")

	# Build isolated live arena with real Player (duplicated config!), AlertDirector, and UpgradeManager.
	var arena := Node3D.new()
	arena.name = "UpgradeEfficacyArena"
	add_child(arena)

	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var floor_col := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(60.0, 1.0, 60.0)
	floor_col.shape = floor_box
	floor_col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(floor_col)
	arena.add_child(floor_body)

	var player_packed: PackedScene = ResourceLoader.load("res://scenes/player.tscn") as PackedScene
	var p: Player = player_packed.instantiate() as Player
	p.capture_mouse_on_ready = false
	p.config = p.config.duplicate() as PlayerMovementConfig
	p.position = Vector3(0.0, 0.05, 0.0)
	arena.add_child(p)

	var alert_dir := AlertDirector.new()
	alert_dir.name = "AlertDirector"
	alert_dir.los_break_grace_sec = 0.0
	alert_dir.base_evasion_duration = 2.0
	alert_dir.evasion_duration_per_level = 0.0
	arena.add_child(alert_dir)
	alert_dir.set_tracked_player(p)
	alert_dir.set_los_override(0)

	var um := UpgradeManager.new()
	um.name = "UpgradeManager"
	arena.add_child(um)

	await step_physics(4)

	# --- 1. Capture baseline (unupgraded) live consumer measurements ---
	var base_sprint: float = p.config.sprint_speed
	var base_climb: float = p.config.wall_climb_speed
	var base_jump: float = p.config.max_charge_jump_height
	var base_glide_h: float = p.config.glide_horizontal_speed
	var base_glide_max: float = p.config.glide_max_speed
	var base_dashes: int = p.config.air_dash_max_charges

	# Baseline Critical Mass gain
	p.health_component.reset_vitals()
	p.health_component.add_critical_mass(0.20)
	var base_cm_gain: float = p.health_component.critical_mass

	# Baseline Armor DR (65% -> 35 dmg on 100 hit) & Passive Shield DR (45% -> 55 dmg on 100 hit)
	p.power_component.unlock_power(&"armor")
	p.power_component.unlock_power(&"shield")
	p.power_component.equip_power(&"defensive", &"armor")
	p.health_component.reset_vitals()
	p.health_component.invulnerable_timer = 0.0
	var base_armor_dmg: float = p.health_component.apply_damage(
		DamageInfo.create(100.0, null, &"aegis", Vector3.ZERO, Vector3.ZERO, &"bullet", 0.0, 0.0),
		0.0,
		false
	)
	p.power_component.equip_power(&"defensive", &"shield")
	p.health_component.reset_vitals()
	p.health_component.invulnerable_timer = 0.0
	var base_shield_dmg: float = p.health_component.apply_damage(
		DamageInfo.create(100.0, null, &"aegis", Vector3.ZERO, Vector3.ZERO, &"bullet", 0.0, 0.0),
		0.0,
		false
	)
	p.power_component.equip_power(&"defensive", &"none")

	# Baseline Consume duration & heal (disable passive regen so HP delta measures pure consume heal)
	var saved_regen_rate: float = p.health_component.regen_rate_per_sec
	p.health_component.regen_rate_per_sec = 0.0
	var consume_st: ConsumeState = p.state_machine.get_node("ConsumeState") as ConsumeState
	consume_st.stealth_consume_duration = 0.27
	consume_st.consume_duration = 0.36
	var stealth_comp: DisguiseStealthComponent = p.disguise_component
	stealth_comp.set_witness_override(0)

	var target_base := MockEfficacyConsumable.new()
	target_base.position = Vector3(0.0, 0.05, -1.2)
	target_base.heal_val = 30.0
	arena.add_child(target_base)
	p.health_component.reset_vitals()
	p.health_component.current_hp = 40.0
	p.state_machine.transition_to(&"ConsumeState", {"target": target_base})
	var base_consume_dur: float = consume_st.get_active_duration()
	await step_physics(24)
	var base_consume_heal_gained: float = p.health_component.current_hp - 40.0
	target_base.queue_free()

	# Baseline Suspicion buildup rate
	stealth_comp.clear_compromise()
	stealth_comp.add_suspicion(0.40, &"suspicious_behavior")
	var base_suspicion_delta: float = stealth_comp.suspicion_ratio

	# Baseline Alert Evasion progress over 12 physics frames
	alert_dir.reset_alert()
	gs.set_disguise(&"zero")
	alert_dir.set_los_override(1)
	alert_dir.add_heat(45.0, Vector3.ZERO, 2)
	alert_dir.set_los_override(0)
	await step_physics(12)
	var base_evasion_prog: float = alert_dir.evasion_progress

	# --- 2. Purchase ALL 18 .tres upgrades (topological pass respecting prerequisites) ---
	var all_defs: Array[UpgradeDefinition] = um.get_all_upgrades()
	gs.add_ep(100000)
	for _round: int in range(6):
		var bought_any: bool = false
		for def: UpgradeDefinition in all_defs:
			if not um.is_owned(def.upgrade_id) and um.purchase_upgrade(def.upgrade_id):
				bought_any = true
		if not bought_any:
			break

	assert_true(
		all_defs.size() == 18 and gs.unlocked_upgrades.size() == 18,
		"W3: All 18 .tres UpgradeDefinitions loaded and purchased cleanly respecting prerequisites",
		"defs=%d owned=%d" % [all_defs.size(), gs.unlocked_upgrades.size()]
	)

	# --- 3. Verify EVERY SINGLE modifier key across all 18 .tres upgrades ---
	var expected_mods: Dictionary = {
		&"sprint_speed_mult": 1.18,
		&"jump_height_mult": 1.25,
		&"glide_speed_mult": 1.20,
		&"air_dash_bonus_charges": 1.0,
		&"max_hp_bonus": 100.0,
		&"max_critical_mass_bonus": 0.5,
		&"melee_damage_mult": 1.20 * 1.25,
		&"attack_speed_mult": 1.12,
		&"claws_damage_mult": 1.25,
		&"blade_damage_mult": 1.15,
		&"hammerfist_damage_mult": 1.15,
		&"whipfist_range_mult": 1.15,
		&"throw_impulse_mult": 1.45,
		&"shield_reduction_bonus": 0.15,
		&"armor_reduction_bonus": 0.20,
		&"critical_mass_gain_mult": 1.35,
		&"consume_speed_mult": 1.35,
		&"consume_heal_mult": 1.25,
		&"suspicion_rate_mult": 0.70,
		&"evasion_speed_mult": 1.30,
		&"devastator_damage_mult": 1.25 * 1.35,
		&"devastator_radius_mult": 1.20 * 1.30,
		&"devastator_unlocked": 1.0,
	}

	var meta_mods: Dictionary = gs.get_meta("upgrade_modifiers", {}) as Dictionary
	var all_keys_match: bool = true
	var mismatch_details: Array[String] = []
	for key_sn: StringName in expected_mods.keys():
		var exp_val: float = float(expected_mods[key_sn])
		var inst_val: float = um.get_modifier(key_sn, -999.0)
		var static_val: float = UpgradeManager.get_modifier_value(key_sn, -999.0)
		var meta_val: float = float(meta_mods.get(String(key_sn), -999.0))
		if (
			not is_equal_approx(inst_val, exp_val)
			or not is_equal_approx(static_val, exp_val)
			or not is_equal_approx(meta_val, exp_val)
		):
			all_keys_match = false
			mismatch_details.append("%s(exp=%.4f,inst=%.4f,stat=%.4f,meta=%.4f)" % [String(key_sn), exp_val, inst_val, static_val, meta_val])

	var all_3_devs_unlocked: bool = (
		UpgradeManager.is_devastator_unlocked(&"groundspike_graveyard")
		and UpgradeManager.is_devastator_unlocked(&"tendril_barrage")
		and UpgradeManager.is_devastator_unlocked(&"critical_pain")
		and UpgradeManager.get_unlocked_devastators().size() == 3
	)
	assert_true(
		all_keys_match and all_3_devs_unlocked,
		"W3: All 23 modifier keys across 18 upgrades aggregate accurately in instance/static/GameState meta and unlock all 3 devastators",
		"mismatches=%s devs=%s" % [str(mismatch_details), str(UpgradeManager.get_unlocked_devastators())]
	)

	# --- 4. Verify live consumer behavior changes after all 18 upgrades ---
	var movement_ok: bool = (
		is_equal_approx(p.config.sprint_speed, base_sprint * 1.18)
		and is_equal_approx(p.config.wall_climb_speed, base_climb * 1.18)
		and is_equal_approx(p.config.max_charge_jump_height, base_jump * 1.25)
		and is_equal_approx(p.config.glide_horizontal_speed, base_glide_h * 1.20)
		and is_equal_approx(p.config.glide_max_speed, base_glide_max * 1.20)
		and p.config.air_dash_max_charges == base_dashes + 1
	)
	assert_true(
		movement_ok,
		"W3: Movement upgrades (sprint/jump/glide/air_dash) scale live PlayerMovementConfig accurately"
	)

	# Upgraded Max HP (200), Max CM (1.5), and Critical Mass gain (+35%)
	var caps_ok: bool = (
		is_equal_approx(p.health_component.max_hp, 200.0)
		and is_equal_approx(p.health_component.max_critical_mass, 1.5)
	)
	p.health_component.reset_vitals()
	p.health_component.add_critical_mass(0.20)
	var upg_cm_gain: float = p.health_component.critical_mass
	assert_true(
		caps_ok and is_equal_approx(base_cm_gain, 0.20) and is_equal_approx(upg_cm_gain, 0.27),
		"W3: Survivability upgrades raise max_hp=200, max_cm=1.5, and scale critical_mass_gain_mult (1.35x)",
		"max_hp=%.1f max_cm=%.2f cm=%.3f->%.3f" % [p.health_component.max_hp, p.health_component.max_critical_mass, base_cm_gain, upg_cm_gain]
	)

	# Upgraded Armor DR (65%+20%=85% -> 15 dmg) & Passive Shield DR (45%+15%=60% -> 40 dmg)
	p.power_component.equip_power(&"defensive", &"armor")
	p.health_component.reset_vitals()
	p.health_component.invulnerable_timer = 0.0
	var upg_armor_dmg: float = p.health_component.apply_damage(
		DamageInfo.create(100.0, null, &"aegis", Vector3.ZERO, Vector3.ZERO, &"bullet", 0.0, 0.0),
		0.0,
		false
	)
	p.power_component.equip_power(&"defensive", &"shield")
	p.health_component.reset_vitals()
	p.health_component.invulnerable_timer = 0.0
	var upg_shield_dmg: float = p.health_component.apply_damage(
		DamageInfo.create(100.0, null, &"aegis", Vector3.ZERO, Vector3.ZERO, &"bullet", 0.0, 0.0),
		0.0,
		false
	)
	p.power_component.equip_power(&"defensive", &"none")
	assert_true(
		is_equal_approx(base_armor_dmg, 35.0)
		and is_equal_approx(upg_armor_dmg, 15.0)
		and is_equal_approx(base_shield_dmg, 55.0)
		and is_equal_approx(upg_shield_dmg, 40.0),
		"W3: Armor (+0.20 DR) and Shield (+0.15 DR) upgrade bonuses apply live in PlayerHealthComponent",
		"armor=%.1f->%.1f shield=%.1f->%.1f" % [base_armor_dmg, upg_armor_dmg, base_shield_dmg, upg_shield_dmg]
	)

	# Active Shield blocking (90% + 0.15 clamped to 0.95 -> 5 dmg) + Human Shield absorption (0 dmg)
	var mock_host := MockHumanShieldPlayer.new()
	var mock_power := MockActiveBlockPowerComponent.new()
	mock_power.name = "BiomassPowerComponent"
	mock_host.add_child(mock_power)
	var mock_hc := PlayerHealthComponent.new()
	mock_hc.name = "PlayerHealthComponent"
	mock_host.add_child(mock_hc)
	arena.add_child(mock_host)

	mock_power.unlock_power(&"shield")
	mock_power.equip_power(&"defensive", &"shield")
	mock_power.blocking_active = true
	mock_host.absorb_next_hit = true
	mock_hc.reset_vitals()
	mock_hc.invulnerable_timer = 0.0
	var hs_dmg: float = mock_hc.apply_damage(
		DamageInfo.create(80.0, null, &"aegis", Vector3(0.0, 1.0, -2.0), Vector3.ZERO, &"bullet", 0.0, 0.0),
		0.0,
		false
	)
	mock_host.absorb_next_hit = false
	mock_hc.invulnerable_timer = 0.0
	var active_block_dmg: float = mock_hc.apply_damage(
		DamageInfo.create(100.0, null, &"aegis", Vector3(0.0, 1.0, -2.0), Vector3.ZERO, &"bullet", 0.0, 0.0),
		0.0,
		false
	)
	assert_true(
		is_equal_approx(hs_dmg, 0.0)
		and mock_host.absorbed_hits == 1
		and is_equal_approx(mock_host.last_absorbed_amount, 80.0)
		and is_equal_approx(active_block_dmg, 5.0),
		"W3: PlayerHealthComponent honors Human Shield 0-damage absorption and active Shield 90%+bonus (clamped 95%) frontal DR",
		"hs_dmg=%.1f absorbed=%d active_block_dmg=%.1f" % [hs_dmg, mock_host.absorbed_hits, active_block_dmg]
	)

	# Upgraded Consume speed (1/1.35x duration) & Consume heal (1.25x HP)
	var target_upg := MockEfficacyConsumable.new()
	target_upg.position = Vector3(0.0, 0.05, -1.2)
	target_upg.heal_val = 30.0
	arena.add_child(target_upg)
	p.health_component.reset_vitals()
	p.health_component.current_hp = 40.0
	p.state_machine.transition_to(&"ConsumeState", {"target": target_upg})
	var upg_consume_dur: float = consume_st.get_active_duration()
	await step_physics(24)
	var upg_consume_heal_gained: float = p.health_component.current_hp - 40.0
	p.health_component.regen_rate_per_sec = saved_regen_rate
	target_upg.queue_free()
	assert_true(
		is_equal_approx(upg_consume_dur, base_consume_dur / 1.35)
		and is_equal_approx(base_consume_heal_gained, 30.0)
		and is_equal_approx(upg_consume_heal_gained, 37.5),
		"W3: ConsumeState applies consume_speed_mult (1/1.35x duration) and consume_heal_mult (1.25x heal) live",
		"dur=%.3f->%.3f heal=%.1f->%.1f" % [base_consume_dur, upg_consume_dur, base_consume_heal_gained, upg_consume_heal_gained]
	)

	# Upgraded Suspicion buildup rate (0.70x)
	stealth_comp.clear_compromise()
	stealth_comp.add_suspicion(0.40, &"suspicious_behavior")
	var upg_suspicion_delta: float = stealth_comp.suspicion_ratio
	assert_true(
		is_equal_approx(base_suspicion_delta, 0.40)
		and is_equal_approx(upg_suspicion_delta, 0.28),
		"W3: DisguiseStealthComponent scales suspicion buildup by suspicion_rate_mult (0.70x)",
		"susp=%.3f->%.3f" % [base_suspicion_delta, upg_suspicion_delta]
	)

	# Upgraded Alert Evasion speed (1.30x)
	alert_dir.reset_alert()
	gs.set_disguise(&"zero")
	alert_dir.set_los_override(1)
	alert_dir.add_heat(45.0, Vector3.ZERO, 2)
	alert_dir.set_los_override(0)
	await step_physics(12)
	var upg_evasion_prog: float = alert_dir.evasion_progress
	assert_true(
		base_evasion_prog > 0.01
		and is_equal_approx(upg_evasion_prog, base_evasion_prog * 1.30),
		"W3: AlertDirector scales evasion progress rate by evasion_speed_mult (1.30x)",
		"evasion=%.4f->%.4f" % [base_evasion_prog, upg_evasion_prog]
	)

	# --- 5. AiActor Hitstop Pause & Human Shield Damage Absorption ---
	var trooper_packed: PackedScene = ResourceLoader.load("res://scenes/entities/aegis_trooper.tscn") as PackedScene
	var trooper: AiActor = trooper_packed.instantiate() as AiActor
	trooper.position = Vector3(8.0, 0.05, 0.0)
	arena.add_child(trooper)
	await step_physics(3)

	trooper.melee_cooldown_timer = 1.0
	trooper.set_hitstop_paused(true)
	var paused_flag_ok: bool = trooper.is_hitstop_paused()
	var anim_paused_ok: bool = (
		trooper._anim_player == null
		or (is_equal_approx(trooper._anim_player.speed_scale, 0.0) and not trooper._anim_player.is_playing())
	)
	var pos_before_hitstop: Vector3 = trooper.global_position
	trooper.velocity = Vector3(5.0, 0.0, 0.0)
	await step_physics(4)
	var frozen_tick_ok: bool = (
		is_equal_approx(trooper.melee_cooldown_timer, 1.0)
		and trooper.global_position.is_equal_approx(pos_before_hitstop)
	)
	trooper.set_hitstop_paused(false)
	var resumed_ok: bool = (
		not trooper.is_hitstop_paused()
		and (trooper._anim_player == null or trooper._anim_player.speed_scale > 0.0)
	)
	await step_physics(3)
	var tick_resumed_ok: bool = trooper.melee_cooldown_timer < 1.0

	# Human Shield damage works even while grappled (_is_being_consumed == true)
	trooper.begin_consume_grapple(p)
	var start_trooper_hp: float = trooper.current_hp
	var survived_partial: bool = not trooper.absorb_human_shield_damage(20.0)
	var partial_hp_ok: bool = is_equal_approx(trooper.current_hp, start_trooper_hp - 20.0)
	var died_lethal: bool = trooper.absorb_human_shield_damage(start_trooper_hp + 50.0)
	assert_true(
		paused_flag_ok and anim_paused_ok and frozen_tick_ok and resumed_ok and tick_resumed_ok
		and survived_partial and partial_hp_ok and died_lethal and trooper.is_dead(),
		"W3: AiActor.set_hitstop_paused freezes/resumes AI & AnimationPlayer, and absorb_human_shield_damage damages/kills grabbed NPC",
		"paused=%s anim=%s frozen=%s resumed=%s tick=%s surv=%s hp_ok=%s died=%s" % [
			str(paused_flag_ok), str(anim_paused_ok), str(frozen_tick_ok), str(resumed_ok),
			str(tick_resumed_ok), str(survived_partial), str(partial_hp_ok), str(died_lethal)
		]
	)

	# --- 6. Static GameState-meta fallback works even without UpgradeManager instance ---
	arena.remove_child(um)
	um.free()
	gs.set_meta("upgrade_modifiers", {"melee_damage_mult": 2.25, "devastator_radius_mult": 1.75})
	var isolated_melee: float = UpgradeManager.get_modifier_value(&"melee_damage_mult", 1.0)
	var isolated_dev: float = UpgradeManager.get_modifier_value(&"devastator_radius_mult", 1.0)
	assert_true(
		is_equal_approx(isolated_melee, 2.25) and is_equal_approx(isolated_dev, 1.75),
		"W3: UpgradeManager.get_modifier_value falls back to GameState meta in isolated unit tests",
		"melee=%.2f dev=%.2f" % [isolated_melee, isolated_dev]
	)

	remove_child(arena)
	arena.free()
	gs.reset_to_defaults()
	if gs.has_meta("upgrade_modifiers"):
		gs.remove_meta("upgrade_modifiers")
	if gs.has_meta("unlocked_devastators"):
		gs.remove_meta("unlocked_devastators")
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
	gs.set_disguise(&"aegis_commander")
	gs.unlock_web_node(&"mem_01", "Patient Zero")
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
		and gs.active_disguise_id == &"aegis_commander"
		and (&"mem_01" in gs.unlocked_web_nodes)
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


func _test_live_scene_save_load_and_new_game_reset() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	var bus: GameEventBus = GameEventBus.instance
	var sm: SaveManager = SaveManager.instance
	if gs == null or bus == null or sm == null:
		assert_true(false, "Critic #5: GameState, EventBus, and SaveManager autoloads required")
		return

	gs.reset_to_defaults()
	if gs.has_meta("upgrade_modifiers"):
		gs.remove_meta("upgrade_modifiers")
	if gs.has_meta("unlocked_devastators"):
		gs.remove_meta("unlocked_devastators")

	var slice_packed: PackedScene = ResourceLoader.load("res://scenes/manhattan_slice.tscn") as PackedScene
	assert_true(slice_packed != null, "Critic #5: Load manhattan_slice.tscn for live save/load regression")
	if slice_packed == null:
		return

	var slice_inst: Node3D = slice_packed.instantiate() as Node3D
	add_child(slice_inst)
	await step_physics(3)

	var hive: InfectedHive = slice_inst.get_node_or_null("Landmarks/InfectedHive_North") as InfectedHive
	var base: MilitaryBase = slice_inst.get_node_or_null("Landmarks/MilitaryBase_Midtown") as MilitaryBase
	var player: Player = slice_inst.get_node_or_null("Player") as Player
	var pause_ui: PauseMenuUI = slice_inst.get_node_or_null("UI/PauseMenuUI") as PauseMenuUI
	var main_ui: MainMenuUI = slice_inst.get_node_or_null("UI/MainMenuUI") as MainMenuUI
	var um: UpgradeManager = slice_inst.get_node_or_null("WorldSystems/UpgradeManager") as UpgradeManager
	var refs_ok: bool = (
		hive != null and base != null and player != null
		and player.config != null and player.health_component != null
		and pause_ui != null and main_ui != null and um != null
	)
	assert_true(refs_ok, "Critic #5: manhattan_slice.tscn exposes live landmarks, player, menus, and UpgradeManager")
	if not refs_ok:
		remove_child(slice_inst)
		slice_inst.free()
		return

	# Snapshot pristine baseline movement config before any upgrades are purchased.
	var base_sprint: float = player.config.sprint_speed
	var base_climb: float = player.config.wall_climb_speed
	var base_jump: float = player.config.max_charge_jump_height
	var base_glide_h: float = player.config.glide_horizontal_speed
	var base_glide_max: float = player.config.glide_max_speed
	var base_dashes: int = player.config.air_dash_max_charges

	var prev_save_dir: String = sm.save_dir
	sm.save_dir = "user://test_saves_live_scene_critic5"

	# Populate live world + GameState to save via PauseMenuUI.trigger_save() (verifies player_position saved too).
	var saved_pos := Vector3(14.5, 0.05, -26.0)
	player.global_position = saved_pos
	gs.add_ep(1234)
	gs.destroyed_landmarks = [hive.landmark_id, base.landmark_id]
	gs.max_critical_mass = 1.5
	gs.set_health(42.0, 100.0, 1.35)

	var saved_ok: bool = pause_ui.trigger_save()

	# Perturb live scene back to full health / spawn pos while landmarks are still intact.
	var intact_before_load: bool = not hive.is_destroyed and not base.is_destroyed
	player.global_position = Vector3(0.0, 0.05, 14.0)
	player.health_component.max_hp = 100.0
	player.health_component.current_hp = 100.0
	player.health_component.max_critical_mass = 1.0
	player.health_component.critical_mass = 0.0
	player.health_component.is_dead_flag = false
	gs.reset_to_defaults()

	# Track load_completed (must fire ONCE on Continue) and landmark_destroyed (must NOT re-emit on restore).
	var load_events: Array[bool] = []
	var landmark_events: Array[StringName] = []
	var on_load: Callable = func(ok: bool, _p: String) -> void:
		load_events.append(ok)
	var on_landmark: Callable = func(lid: StringName, _lt: StringName, _pos: Vector3) -> void:
		landmark_events.append(lid)
	bus.load_completed.connect(on_load)
	bus.landmark_destroyed.connect(on_landmark)

	main_ui.refresh_save_state()
	var continue_btn: Button = main_ui.find_child("ContinueButton", true, false) as Button
	if continue_btn != null:
		continue_btn.pressed.emit()

	bus.load_completed.disconnect(on_load)
	bus.landmark_destroyed.disconnect(on_landmark)

	var hive_restored: bool = (
		hive.is_destroyed
		and hive.get_damage_stage_name() == &"RUINED"
		and is_equal_approx(hive.current_hp, 0.0)
	)
	var base_restored: bool = (
		base.is_destroyed
		and base.get_damage_stage_name() == &"RUINED"
		and is_equal_approx(base.current_hp, 0.0)
	)
	var vitals_restored: bool = (
		is_equal_approx(player.health_component.current_hp, 42.0)
		and is_equal_approx(player.health_component.max_critical_mass, 1.5)
		and is_equal_approx(player.health_component.critical_mass, 1.35)
		and not player.health_component.is_dead()
	)
	var pos_restored: bool = player.global_position.distance_to(saved_pos) < 0.05
	var single_load_no_spurious_ep: bool = (
		load_events.size() == 1
		and load_events[0]
		and landmark_events.is_empty()
		and gs.ep == 1234
	)
	assert_true(
		saved_ok and intact_before_load and hive_restored and base_restored
		and vitals_restored and pos_restored and single_load_no_spurious_ep,
		"Critic #5: Live Save/Load restores ruined InfectedHive & MilitaryBase, exact HP (42) & Critical Mass (1.35/1.5), Pause-saved player_pos, and runs single load_game()",
		"save=%s intact=%s hive=%s base=%s hp=%.2f cm=%.2f/%.2f pos=%s loads=%d lm_ev=%d ep=%d" % [
			str(saved_ok), str(intact_before_load), str(hive_restored), str(base_restored),
			player.health_component.current_hp, player.health_component.critical_mass,
			player.health_component.max_critical_mass, str(player.global_position),
			load_events.size(), landmark_events.size(), gs.ep,
		]
	)

	# Purchase movement + survivability upgrades to mutate live PlayerMovementConfig, then verify New Game resets them.
	gs.add_ep(50000)
	um.purchase_upgrade(&"upg_mov_sprint_boost")
	um.purchase_upgrade(&"upg_mov_super_jump")
	um.purchase_upgrade(&"upg_mov_glide_mastery")
	um.purchase_upgrade(&"upg_mov_air_dash_3")
	um.purchase_upgrade(&"upg_srv_health_boost_1")
	um.purchase_upgrade(&"upg_srv_critical_mass_1")
	var mutated_before_new_game: bool = (
		player.config.sprint_speed > base_sprint + 0.1
		and player.config.max_charge_jump_height > base_jump + 0.1
		and player.config.air_dash_max_charges == base_dashes + 1
	)

	var new_game_btn: Button = main_ui.find_child("NewGameButton", true, false) as Button
	if new_game_btn != null:
		new_game_btn.pressed.emit()

	var movement_reset_ok: bool = (
		is_equal_approx(player.config.sprint_speed, base_sprint)
		and is_equal_approx(player.config.wall_climb_speed, base_climb)
		and is_equal_approx(player.config.max_charge_jump_height, base_jump)
		and is_equal_approx(player.config.glide_horizontal_speed, base_glide_h)
		and is_equal_approx(player.config.glide_max_speed, base_glide_max)
		and player.config.air_dash_max_charges == base_dashes
	)
	var vitals_reset_ok: bool = (
		is_equal_approx(player.health_component.max_hp, 100.0)
		and is_equal_approx(player.health_component.current_hp, 100.0)
		and is_equal_approx(player.health_component.max_critical_mass, 1.0)
		and is_equal_approx(player.health_component.critical_mass, 0.0)
		and not player.health_component.is_dead()
	)
	assert_true(
		mutated_before_new_game and movement_reset_ok and vitals_reset_ok,
		"Critic #5: New Game resets mutated sprint/jump/glide/air-dash PlayerMovementConfig and PlayerHealthComponent back to defaults",
		"mutated=%s mov_reset=%s vitals_reset=%s sprint=%.2f/%.2f jump=%.2f/%.2f dashes=%d/%d" % [
			str(mutated_before_new_game), str(movement_reset_ok), str(vitals_reset_ok),
			player.config.sprint_speed, base_sprint, player.config.max_charge_jump_height, base_jump,
			player.config.air_dash_max_charges, base_dashes,
		]
	)

	# Clean up temp save dir and restore global SaveManager dir.
	sm.delete_save("slot_0")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(sm.save_dir))
	sm.save_dir = prev_save_dir

	remove_child(slice_inst)
	slice_inst.free()
	gs.reset_to_defaults()
	await step_physics(2)
