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
	await _test_procedural_audio_clean_teardown()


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

	gs.set_disguise(&"blackwatch_trooper")
	gs.set_alert_level(99, 12.5, Vector3(10.0, 0.0, -20.0))
	var web_first: bool = gs.unlock_web_node(&"web_01", "Gentek Patient Zero")
	var web_dup_ignored: bool = not gs.unlock_web_node(&"web_01", "Duplicate")
	var prev_red_inf: float = float(gs.district_infection.get(&"harlem_red", 0.9))
	var hive_marked: bool = gs.mark_landmark_destroyed(&"hive_harlem_01", &"hive", Vector3.ZERO, &"harlem_red")
	var after_red_inf: float = float(gs.district_infection.get(&"harlem_red", 0.9))
	gs.complete_mission(&"m01_awakening", 500)

	assert_true(
		gs.is_disguised and gs.active_disguise_id == &"blackwatch_trooper" and gs.alert_level == 5,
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
		and gs.active_disguise_id == &"blackwatch_trooper"
		and (&"web_01" in gs.unlocked_web_nodes)
		and (&"m01_awakening" in gs.completed_missions)
		and (&"hive_harlem_01" in gs.destroyed_landmarks)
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
	rig_root.free()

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
