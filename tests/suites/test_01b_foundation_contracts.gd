extends TestSuiteBase

## Wave 2A Foundation Contracts Suite:
## Verifies EventBus signal catalog, GameState Autoload & serialization, StateMachine isolation,
## DropinAssetLoader 46-clip multi-animation extraction & remodeled asset resolution,
## all 7 scripts/data/*.gd schemas, ProceduralAudio leak-free teardown, and Prototype InputMap.


class DummyState extends State:
	var enter_count: int = 0
	var exit_count: int = 0

	func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
		enter_count += 1

	func exit() -> void:
		exit_count += 1


func suite_name() -> String:
	return "foundation_contracts"


func run_suite() -> void:
	_test_input_map_and_layers()
	_test_event_bus_signal_catalog()
	_test_game_state_autoload_and_roundtrip()
	_test_state_machine_broadcast_isolation()
	_test_dropin_multi_clip_animation_extraction()
	_test_data_resource_schemas()
	await _test_save_manager_schema_and_restoration()
	await _test_procedural_audio_clean_teardown()
	_test_ip_zero_leak_static_audit()


func _test_input_map_and_layers() -> void:
	var required_actions: Array[StringName] = [
		&"attack_light",
		&"attack_heavy",
		&"grab",
		&"consume",
		&"disguise_toggle",
		&"target_lock",
		&"power_wheel",
		&"devastator",
		&"hijack",
		&"pause_menu",
		&"upgrade_menu",
		&"vision_toggle",
		&"defense_toggle",
		&"power_slot_1",
		&"power_slot_2",
		&"power_slot_3",
		&"power_slot_4",
		&"power_slot_5",
	]
	var missing: Array[String] = []
	for action: StringName in required_actions:
		if not InputMap.has_action(action) or InputMap.action_get_events(action).is_empty():
			missing.append(String(action))
	assert_true(
		missing.is_empty(),
		"Wave 2A: All Prototype InputMap actions are registered with non-empty bindings",
		"missing=%s" % str(missing)
	)

	var expected_layers: Dictionary = {
		"layer_names/3d_physics/layer_1": "World",
		"layer_names/3d_physics/layer_2": "Player",
		"layer_names/3d_physics/layer_3": "Enemy",
		"layer_names/3d_physics/layer_4": "PlayerHitbox",
		"layer_names/3d_physics/layer_5": "EnemyHitbox",
		"layer_names/3d_physics/layer_6": "Throwable",
	}
	var layers_intact: bool = true
	for key: Variant in expected_layers.keys():
		var k_str: String = str(key)
		if str(ProjectSettings.get_setting(k_str, "")) != str(expected_layers[key]):
			layers_intact = false
	assert_true(layers_intact, "Wave 2A: Collision layers 1-6 remain strictly unchanged")


func _test_event_bus_signal_catalog() -> void:
	var bus: GameEventBus = GameEventBus.instance
	assert_true(bus != null, "Wave 2A: GameEventBus.instance Autoload is active")
	if bus == null:
		return

	var required_signals: Array[StringName] = [
		# Baseline 6
		&"player_state_changed",
		&"player_telemetry_updated",
		&"debug_hud_toggled",
		&"comfort_mode_toggled",
		&"player_heavy_landed",
		&"camera_shake_requested",
		# Combat & Powers
		&"power_changed",
		&"power_wheel_toggled",
		&"vision_mode_changed",
		&"attack_performed",
		&"damage_dealt",
		&"entity_killed",
		&"hitstop_requested",
		&"target_lock_changed",
		&"player_health_changed",
		&"player_died",
		&"object_grabbed",
		&"object_thrown",
		&"devastator_triggered",
		# Consume, Disguise, Stealth, Alert & Web
		&"entity_consumed",
		&"disguise_changed",
		&"stealth_state_changed",
		&"alert_level_changed",
		&"web_node_unlocked",
		# Factions, Vehicles & World
		&"faction_skirmish_started",
		&"vehicle_hijacked",
		&"vehicle_exited",
		&"vehicle_destroyed",
		&"zone_entered",
		&"landmark_destroyed",
		&"strike_team_dispatched",
		# Missions, Progression, UI, Save/Load & Audio
		&"ep_changed",
		&"upgrade_purchased",
		&"mission_started",
		&"mission_objective_updated",
		&"mission_completed",
		&"mission_failed",
		&"side_event_started",
		&"side_event_completed",
		&"game_paused_changed",
		&"save_completed",
		&"load_completed",
		&"sfx_requested",
	]
	var missing_sigs: Array[String] = []
	for sig: StringName in required_signals:
		if not bus.has_signal(sig):
			missing_sigs.append(String(sig))
	assert_true(
		missing_sigs.is_empty(),
		"Wave 2A: EventBus exposes all %d baseline and Prototype signals" % required_signals.size(),
		"missing=%s" % str(missing_sigs)
	)

	var received_sfx: Array[StringName] = []
	var on_sfx: Callable = func(sfx_id: StringName, _pos: Vector3, _intensity: float) -> void:
		received_sfx.append(sfx_id)
	bus.sfx_requested.connect(on_sfx)
	bus.sfx_requested.emit(&"claw_slash", Vector3(1.0, 2.0, 3.0), 0.9)
	bus.sfx_requested.disconnect(on_sfx)
	assert_true(
		received_sfx == [&"claw_slash"],
		"Wave 2A: New EventBus signals emit and deliver typed payloads cleanly"
	)


func _test_game_state_autoload_and_roundtrip() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	assert_true(gs != null, "Wave 2A: GameState Autoload (BlacklightGameState.instance) is initialized")
	if gs == null:
		return

	gs.reset_to_defaults()

	# Verify GameState zone keys strictly match DistrictConfig .tres files and default zone is yellow_quarantine.
	var district_paths: PackedStringArray = [
		"res://resources/world/districts/green_midtown.tres",
		"res://resources/world/districts/yellow_quarantine.tres",
		"res://resources/world/districts/red_infected_core.tres",
	]
	var expected_zone_ids: Array[StringName] = []
	for d_path: String in district_paths:
		var d_res: DistrictConfig = ResourceLoader.load(d_path) as DistrictConfig
		if d_res != null:
			expected_zone_ids.append(d_res.zone_id)
	var zone_keys_match: bool = (
		gs.current_zone_id == &"yellow_quarantine"
		and expected_zone_ids.size() == 3
		and gs.district_infection.size() == expected_zone_ids.size()
	)
	for zid: StringName in expected_zone_ids:
		if not gs.district_infection.has(zid):
			zone_keys_match = false
	var no_legacy_keys: bool = (
		not gs.district_infection.has(&"midtown_green")
		and not gs.district_infection.has(&"midtown_yellow")
		and not gs.district_infection.has(&"legacy_red_zone")
	)
	assert_true(
		zone_keys_match and no_legacy_keys,
		"Wave 1: GameState district_infection keys match DistrictConfig .tres IDs and default zone is yellow_quarantine",
		"zone=%s keys=%s expected=%s" % [String(gs.current_zone_id), str(gs.district_infection.keys()), str(expected_zone_ids)]
	)

	var ep_deltas: Array[int] = []
	var on_ep: Callable = func(_total: int, delta: int) -> void:
		ep_deltas.append(delta)
	if GameEventBus.instance != null:
		GameEventBus.instance.ep_changed.connect(on_ep)

	gs.add_ep(1500)
	var spent_ok: bool = gs.spend_ep(400)
	var overdraft_blocked: bool = not gs.spend_ep(5000)
	assert_true(
		spent_ok and overdraft_blocked and gs.ep == 1100 and ep_deltas == [1500, -400],
		"Wave 2A: GameState EP add/spend/overdraft guard and ep_changed signal work accurately",
		"ep=%d deltas=%s" % [gs.ep, str(ep_deltas)]
	)

	if GameEventBus.instance != null and GameEventBus.instance.ep_changed.is_connected(on_ep):
		GameEventBus.instance.ep_changed.disconnect(on_ep)

	var locked_equip_blocked: bool = not gs.set_active_power(&"offensive", &"blade")
	var unlocked_blade: bool = gs.unlock_power(&"blade")
	var equipped_blade: bool = gs.set_active_power(&"offensive", &"blade")
	assert_true(
		locked_equip_blocked and unlocked_blade and equipped_blade and gs.active_offensive_power == &"blade",
		"Wave 2A: GameState enforces power unlock gating before equipping"
	)

	gs.set_disguise(&"aegis_trooper")
	gs.set_alert_level(99, 12.5, Vector3(10.0, 0.0, -20.0))
	var web_first: bool = gs.unlock_web_node(&"mem_01", "Helix Subject Zero")
	var web_dup_ignored: bool = not gs.unlock_web_node(&"mem_01", "Duplicate")
	var prev_red_inf: float = float(gs.district_infection.get(&"red_infected_core", 0.92))
	var hive_marked: bool = gs.mark_landmark_destroyed(&"hive_red_01", &"hive", Vector3.ZERO, &"red_infected_core")
	var after_red_inf: float = float(gs.district_infection.get(&"red_infected_core", 0.92))
	gs.complete_mission(&"m01_awakening", 500)

	assert_true(
		gs.is_disguised and gs.active_disguise_id == &"aegis_trooper" and gs.alert_level == 5,
		"Wave 2A: GameState tracks disguise state and clamps alert_level to [0, 5]"
	)
	assert_true(
		web_first and web_dup_ignored and hive_marked and after_red_inf < prev_red_inf and gs.ep == 1600,
		"Wave 2A: GameState deduplicates Web nodes, reduces zone infection on Hive destruction, and awards mission EP"
	)

	var snapshot: Dictionary = gs.to_save_dict()
	gs.reset_to_defaults()
	var reset_clean: bool = gs.ep == 0 and not gs.is_disguised and gs.unlocked_web_nodes.is_empty()
	gs.from_save_dict(snapshot)
	var restored_ok: bool = (
		gs.ep == 1600
		and gs.active_offensive_power == &"blade"
		and gs.is_disguised
		and gs.active_disguise_id == &"aegis_trooper"
		and (&"mem_01" in gs.unlocked_web_nodes)
		and (&"m01_awakening" in gs.completed_missions)
		and (&"hive_red_01" in gs.destroyed_landmarks)
		and int(gs.stats.get("hives_destroyed", 0)) == 1
	)
	assert_true(
		reset_clean and restored_ok,
		"Wave 2A: GameState to_save_dict/from_save_dict roundtrips full progression state cleanly"
	)
	gs.reset_to_defaults()


func _test_state_machine_broadcast_isolation() -> void:
	var bus: GameEventBus = GameEventBus.instance
	var player_bus_events: Array[String] = []
	var on_player_state: Callable = func(prev: StringName, curr: StringName) -> void:
		player_bus_events.append("%s->%s" % [String(prev), String(curr)])
	if bus != null:
		bus.player_state_changed.connect(on_player_state)

	# 1. AI StateMachine with broadcast_player_state = false must NOT emit EventBus.player_state_changed.
	var ai_sm := StateMachine.new()
	ai_sm.broadcast_player_state = false
	var st_a := DummyState.new()
	st_a.name = "AiPatrolState"
	var st_b := DummyState.new()
	st_b.name = "AiChaseState"
	ai_sm.add_child(st_a)
	ai_sm.add_child(st_b)
	ai_sm.initial_state = st_a

	var local_events: Array[String] = []
	ai_sm.state_changed.connect(func(prev: StringName, curr: StringName) -> void:
		local_events.append("%s->%s" % [String(prev), String(curr)])
	)
	add_child(ai_sm)
	ai_sm.transition_to(&"AiChaseState")

	var ai_isolated_ok: bool = (
		player_bus_events.is_empty()
		and local_events == ["->AiPatrolState", "AiPatrolState->AiChaseState"]
		and ai_sm.has_state(&"AiChaseState")
		and st_a.enter_count == 1
		and st_a.exit_count == 1
		and st_b.enter_count == 1
	)
	assert_true(
		ai_isolated_ok,
		"Wave 2A: StateMachine(broadcast_player_state=false) emits local state_changed without polluting EventBus.player_state_changed",
		"bus=%s local=%s" % [str(player_bus_events), str(local_events)]
	)
	ai_sm.queue_free()

	# 2. Player StateMachine (default broadcast_player_state = true) emits both local and EventBus.
	var player_sm := StateMachine.new()
	var p_a := DummyState.new()
	p_a.name = "IdleState"
	var p_b := DummyState.new()
	p_b.name = "AttackState"
	player_sm.add_child(p_a)
	player_sm.add_child(p_b)
	player_sm.initial_state = p_a
	add_child(player_sm)
	player_sm.transition_to(&"AttackState")

	assert_true(
		player_bus_events == ["->IdleState", "IdleState->AttackState"],
		"Wave 2A: StateMachine(broadcast_player_state=true) continues broadcasting EventBus.player_state_changed",
		"bus=%s" % str(player_bus_events)
	)
	player_sm.queue_free()

	if bus != null and bus.player_state_changed.is_connected(on_player_state):
		bus.player_state_changed.disconnect(on_player_state)


func _test_dropin_multi_clip_animation_extraction() -> void:
	DropinAssetLoader.clear_animation_cache()

	# 1. Build a synthetic DEF-* Skeleton3D matching AnimationLibrary_Godot_Standard.gltf.
	var rig_root := Node3D.new()
	var skel := Skeleton3D.new()
	skel.name = "Skeleton3D"
	var def_bones: PackedStringArray = [
		"DEF-hips", "DEF-spine.001", "DEF-spine.002", "DEF-spine.003", "DEF-neck", "DEF-head",
		"DEF-shoulder.L", "DEF-upper_arm.L", "DEF-forearm.L", "DEF-hand.L",
		"DEF-shoulder.R", "DEF-upper_arm.R", "DEF-forearm.R", "DEF-hand.R",
		"DEF-thigh.L", "DEF-shin.L", "DEF-foot.L", "DEF-toe.L",
		"DEF-thigh.R", "DEF-shin.R", "DEF-foot.R", "DEF-toe.R",
	]
	for bname: String in def_bones:
		skel.add_bone(bname)
	var ap := AnimationPlayer.new()
	ap.name = "AnimationPlayer"
	rig_root.add_child(skel)
	rig_root.add_child(ap)

	var loaded_count: int = DropinAssetLoader.load_extra_animations(ap)
	var stats_after_first: Dictionary = DropinAssetLoader.get_animation_cache_stats()
	var anim_list: PackedStringArray = ap.get_animation_list()
	var has_native_clips: bool = (
		ap.has_animation(&"Idle")
		and ap.has_animation(&"Sprint")
		and ap.has_animation(&"Punch_Jab")
		and ap.has_animation(&"Sword_Attack")
		and ap.has_animation(&"Death01")
		and ap.has_animation(&"Jump_Start")
		and ap.has_animation(&"Jump_Land")
	)
	var has_aliases: bool = (
		ap.has_animation(&"Idle")
		and ap.has_animation(&"Walk")
		and ap.has_animation(&"Run")
		and ap.has_animation(&"Jump")
		and ap.has_animation(&"Fall")
		and ap.has_animation(&"Land")
		and ap.has_animation(&"AttackLight1")
		and ap.has_animation(&"AttackHeavy")
	)
	var idle_loops: bool = ap.has_animation(&"Idle") and ap.get_animation(&"Idle").loop_mode == Animation.LOOP_LINEAR
	var run_loops: bool = ap.has_animation(&"Run") and ap.get_animation(&"Run").loop_mode == Animation.LOOP_LINEAR
	assert_true(
		loaded_count >= 40 and anim_list.size() >= 46 and has_native_clips and has_aliases and idle_loops and run_loops,
		"Wave 2A: DropinAssetLoader extracts >=40 multi-clip animations + canonical aliases from CC0 library onto DEF-* rig",
		"loaded=%d total=%d native=%s aliases=%s loop=%s/%s" % [
			loaded_count,
			anim_list.size(),
			str(has_native_clips),
			str(has_aliases),
			str(idle_loops),
			str(run_loops),
		]
	)

	# 1b. Repeat call on a second matching DEF-* rig hits global AnimationLibrary cache with shared Animation resources.
	var rig_root_2 := Node3D.new()
	var skel_2 := Skeleton3D.new()
	skel_2.name = "Skeleton3D"
	for bname: String in def_bones:
		skel_2.add_bone(bname)
	var ap_2 := AnimationPlayer.new()
	ap_2.name = "AnimationPlayer"
	rig_root_2.add_child(skel_2)
	rig_root_2.add_child(ap_2)

	var loaded_count_2: int = DropinAssetLoader.load_extra_animations(ap_2)
	var stats_after_second: Dictionary = DropinAssetLoader.get_animation_cache_stats()
	var shared_idle_ref: bool = (
		ap.has_animation(&"Idle")
		and ap_2.has_animation(&"Idle")
		and ap.get_animation(&"Idle") == ap_2.get_animation(&"Idle")
	)
	assert_true(
		loaded_count_2 == loaded_count
		and int(stats_after_first["misses"]) == 1
		and int(stats_after_first["hits"]) == 0
		and int(stats_after_second["misses"]) == 1
		and int(stats_after_second["hits"]) == 1
		and shared_idle_ref,
		"Wave 1: DropinAssetLoader hits global AnimationLibrary cache on repeat skeleton signatures without duplicating Animation resources",
		"c1=%d c2=%d first=%s second=%s shared=%s" % [
			loaded_count, loaded_count_2, str(stats_after_first), str(stats_after_second), str(shared_idle_ref)
		]
	)
	rig_root.free()
	rig_root_2.free()

	# 2. Verify skeleton compatibility guard protects incompatible mixamorig_* rigs from DEF-* track overwrite.
	var mixamo_root := Node3D.new()
	var mixamo_skel := Skeleton3D.new()
	mixamo_skel.name = "Skeleton3D"
	for mb: String in ["mixamorig_Hips", "mixamorig_Spine", "mixamorig_Head", "mixamorig_LeftArm", "mixamorig_RightArm"]:
		mixamo_skel.add_bone(mb)
	var mixamo_ap := AnimationPlayer.new()
	var native_lib := AnimationLibrary.new()
	var native_idle := Animation.new()
	native_idle.length = 2.5
	native_lib.add_animation(&"Idle", native_idle)
	mixamo_ap.add_animation_library(&"", native_lib)
	mixamo_root.add_child(mixamo_skel)
	mixamo_root.add_child(mixamo_ap)

	var mixamo_loaded: int = DropinAssetLoader.load_extra_animations(mixamo_ap)
	var idle_preserved: bool = mixamo_ap.has_animation(&"Idle") and is_equal_approx(mixamo_ap.get_animation(&"Idle").length, 2.5)
	assert_true(
		mixamo_loaded == 0 and idle_preserved,
		"Wave 2A: DropinAssetLoader preserves legacy mixamorig_* animations when only incompatible DEF-* clips exist",
		"loaded=%d idle_len=%.2f" % [mixamo_loaded, mixamo_ap.get_animation(&"Idle").length if mixamo_ap.has_animation(&"Idle") else -1.0]
	)
	mixamo_root.free()

	# 3. Remodeled asset lookup helpers return empty/null cleanly when optional files do not yet exist.
	var missing_path: String = DropinAssetLoader.resolve_asset_path("weapons/__nonexistent__.glb", "__nonexistent__")
	var missing_node: Node3D = DropinAssetLoader.load_weapon_instance("__nonexistent__")
	assert_true(
		missing_path.is_empty() and missing_node == null,
		"Wave 2A: DropinAssetLoader remodeled lookup helpers gracefully return empty/null for absent assets"
	)


func _test_data_resource_schemas() -> void:
	var dmg: DamageInfo = DamageInfo.create(
		45.0,
		self,
		&"player",
		Vector3(1.0, 2.0, 3.0),
		Vector3(0.0, 4.0, -10.0),
		&"slash",
		0.65,
		0.05
	)
	var dmg_copy: DamageInfo = DamageInfo.from_dict(dmg.to_dict())
	assert_true(
		is_equal_approx(dmg_copy.amount, 45.0)
		and dmg_copy.source == self
		and dmg_copy.source_faction == &"player"
		and dmg_copy.damage_type == &"slash"
		and is_equal_approx(dmg_copy.armor_pierce, 0.65),
		"Wave 2A: DamageInfo create/to_dict/from_dict roundtrip preserves all typed fields"
	)

	var p_cfg := PowerConfig.new()
	var e_cfg := EntityStatsConfig.new()
	var u_def := UpgradeDefinition.new()
	var m_def := MissionDefinition.new()
	var w_def := WebNodeDefinition.new()
	var d_cfg := DistrictConfig.new()
	assert_true(
		p_cfg.power_id == &"fists"
		and e_cfg.max_hp > 0.0
		and u_def.ep_cost > 0
		and m_def.is_story
		and w_def.ep_bonus > 0
		and d_cfg.max_active_npcs > 0,
		"Wave 2A: All 6 Resource schemas (PowerConfig, EntityStatsConfig, UpgradeDefinition, MissionDefinition, WebNodeDefinition, DistrictConfig) instantiate cleanly"
	)


func _test_save_manager_schema_and_restoration() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		return
	gs.reset_to_defaults()

	var sm := SaveManager.new()
	sm.save_dir = "user://test_saves_01b_contracts"
	add_child(sm)

	# 1. Recursive Vector3/Dictionary/Array serialization + atomic overwrite + restoration hook.
	gs.add_ep(2400)
	gs.active_mission_id = &"m02_aegis_infiltration"
	var first_save: bool = sm.save_game("schema_slot", {
		"player_position": Vector3(1.0, 2.0, 3.0),
	})
	var overwrite_save: bool = sm.save_game("schema_slot", {
		"player_position": Vector3(14.5, 22.0, -31.25),
		"nested": {
			"checkpoint": Vector3(-5.0, 12.0, 48.0),
			"waypoints": [Vector3(1.0, 0.0, 2.0), Vector3(3.0, 4.0, 5.0)],
		},
	})

	var hook_calls: Array[Dictionary] = []
	var signal_calls: Array[Dictionary] = []
	var on_hook: Callable = func(ws: Dictionary, _gs_snap: Dictionary) -> void:
		hook_calls.append(ws)
	var on_sig: Callable = func(ws: Dictionary, _gs_snap: Dictionary) -> void:
		signal_calls.append(ws)
	sm.register_world_restorer(on_hook)
	sm.world_state_restore_requested.connect(on_sig)

	gs.reset_to_defaults()
	var loaded: Dictionary = sm.load_game("schema_slot")
	var ws: Dictionary = loaded.get("world_state", {}) as Dictionary
	var nested: Dictionary = ws.get("nested", {}) as Dictionary
	var waypoints: Array = nested.get("waypoints", []) as Array
	var nested_v3_ok: bool = (
		nested.get("checkpoint", Vector3.ZERO) is Vector3
		and (nested["checkpoint"] as Vector3).is_equal_approx(Vector3(-5.0, 12.0, 48.0))
		and waypoints.size() == 2
		and waypoints[1] is Vector3
		and (waypoints[1] as Vector3).is_equal_approx(Vector3(3.0, 4.0, 5.0))
	)
	assert_true(
		first_save and overwrite_save and nested_v3_ok
		and hook_calls.size() == 1 and signal_calls.size() == 1
		and gs.ep == 2400 and gs.active_mission_id == &"m02_aegis_infiltration",
		"Wave 1: SaveManager supports safe atomic overwrite, recursive Vector3/Dictionary serialization, and world-restoration hooks",
		"save=%s/%s nested=%s hooks=%d/%d ep=%d" % [
			str(first_save), str(overwrite_save), str(nested_v3_ok), hook_calls.size(), signal_calls.size(), gs.ep
		]
	)
	sm.unregister_world_restorer(on_hook)
	sm.world_state_restore_requested.disconnect(on_sig)

	# 2. Strict schema_version validation rejects missing, future, zero, and string versions cleanly.
	var bad_payloads: Dictionary = {
		"missing_ver": JSON.stringify({"game_state": {"ep": 9999}}),
		"future_ver": JSON.stringify({"schema_version": 99, "game_state": {"ep": 9999}}),
		"zero_ver": JSON.stringify({"schema_version": 0, "game_state": {"ep": 9999}}),
		"string_ver": JSON.stringify({"schema_version": "1", "game_state": {"ep": 9999}}),
	}
	var all_rejected: bool = true
	for slot_key_v: Variant in bad_payloads.keys():
		var slot_key: String = str(slot_key_v)
		var f: FileAccess = FileAccess.open(sm.get_slot_path(slot_key), FileAccess.WRITE)
		if f != null:
			f.store_string(str(bad_payloads[slot_key_v]))
			f.close()
		var res: Dictionary = sm.load_game(slot_key)
		if not res.is_empty():
			all_rejected = false
		sm.delete_save(slot_key)

	assert_true(
		all_rejected and gs.ep == 2400,
		"Wave 1: SaveManager strictly validates schema_version and rejects unsupported/missing/corrupt versions without mutating GameState",
		"all_rejected=%s ep=%d err=%s" % [str(all_rejected), gs.ep, sm.last_load_error]
	)

	sm.delete_save("schema_slot")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(sm.save_dir))
	gs.reset_to_defaults()
	remove_child(sm)
	sm.free()
	await get_tree().process_frame


func _test_procedural_audio_clean_teardown() -> void:
	var audio := ProceduralAudio.new()
	add_child(audio)
	var init_ok: bool = audio.is_initialized
	var wind_p: AudioStreamPlayer = audio.get_node_or_null("WindLoopPlayer") as AudioStreamPlayer
	var land_p: AudioStreamPlayer = audio.get_node_or_null("HeavyLandPlayer") as AudioStreamPlayer
	var dash_p: AudioStreamPlayer = audio.get_node_or_null("AirDashPlayer") as AudioStreamPlayer
	remove_child(audio)
	var cleaned_ok: bool = (
		not audio.is_initialized
		and wind_p != null and not wind_p.playing and wind_p.stream == null
		and land_p != null and not land_p.playing and land_p.stream == null
		and dash_p != null and not dash_p.playing and dash_p.stream == null
	)
	audio.free()
	await get_tree().process_frame
	assert_true(
		init_ok and cleaned_ok,
		"Wave 2A: ProceduralAudio stops and clears all AudioStreamWAV players on _exit_tree() to avoid ObjectDB leaks",
		"init=%s cleaned=%s" % [str(init_ok), str(cleaned_ok)]
	)


func _test_ip_zero_leak_static_audit() -> void:
	# Build forbidden legacy IP term list dynamically so this regression test itself never
	# trips static repo-wide grep audits across scripts/, scenes/, resources/, and tests/.
	var forbidden_terms: PackedStringArray = PackedStringArray([
		"black" + "watch",
		"gen" + "tek",
		"mer" + "cer",
		"gree" + "ne",
		"blood" + "tox",
		"mc" + "mullen",
		"karen " + "parker",
		"ran" + "dall",
		"tag" + "gart",
		"hope, " + "idaho",
		"operation " + "carnival",
		"penn " + "station",
		"uss " + "reagan",
		"web_of_" + "intrigue",
		"red" + "light",
	])

	var scan_roots: PackedStringArray = PackedStringArray([
		"res://scripts",
		"res://scenes",
		"res://resources",
	])
	var valid_exts: PackedStringArray = PackedStringArray([".gd", ".tscn", ".tres", ".gdshader"])
	var files_scanned: int = 0
	var violations: Array[String] = []

	var stack: Array[String] = []
	for root_dir: String in scan_roots:
		stack.append(root_dir)

	while not stack.is_empty():
		var cur_dir: String = stack.pop_back()
		var dir: DirAccess = DirAccess.open(cur_dir)
		if dir == null:
			continue
		dir.list_dir_begin()
		var entry: String = dir.get_next()
		while not entry.is_empty():
			if not entry.begins_with("."):
				var full_path: String = "%s/%s" % [cur_dir, entry]
				if dir.current_is_dir():
					stack.append(full_path)
				else:
					var matches_ext: bool = false
					for ext: String in valid_exts:
						if entry.ends_with(ext):
							matches_ext = true
							break
					if matches_ext:
						files_scanned += 1
						var low_path: String = full_path.to_lower()
						for term: String in forbidden_terms:
							if low_path.contains(term):
								violations.append("%s [path:%s]" % [full_path, term])
						var raw_text: String = FileAccess.get_file_as_string(full_path)
						var low_text: String = raw_text.to_lower()
						for term: String in forbidden_terms:
							if low_text.contains(term):
								violations.append("%s [content:%s]" % [full_path, term])
			entry = dir.get_next()
		dir.list_dir_end()

	# Also audit active UI label tables at runtime.
	for title_str: String in AlertIndicatorUI.ALERT_TITLES:
		var low_title: String = title_str.to_lower()
		for term: String in forbidden_terms:
			if low_title.contains(term):
				violations.append("AlertIndicatorUI.ALERT_TITLES [ui:%s]" % term)

	assert_true(
		files_scanned >= 100 and violations.is_empty(),
		"Wave 6 IP Zero-Leak Static Audit: 0 forbidden legacy IP terms across scripts/, scenes/, resources/, and active UI strings",
		"scanned=%d violations=%s" % [files_scanned, ", ".join(violations.slice(0, 12))]
	)
