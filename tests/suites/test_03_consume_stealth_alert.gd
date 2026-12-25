extends TestSuiteBase

## Track 3A+3B Headless Test Suite:
## Verifies ConsumeState, DisguiseStealthComponent, AlertDirector (Levels 0-5, LoS, Evasion,
## Strike Teams, unseen disguise clear), ViralDetector scene/scanner/destruction, and
## WebOfIntrigueManager + all 12 interconnected Prototype conspiracy WebNodeDefinition resources.


class MockConsumableTarget extends Node3D:
	var consumable_flag: bool = true
	var dead_flag: bool = false
	var grappled: bool = false
	var consumed: bool = false
	var consume_payload: Dictionary = {}

	func _ready() -> void:
		add_to_group("consumable")

	func can_be_consumed() -> bool:
		return consumable_flag and not dead_flag

	func is_dead() -> bool:
		return dead_flag

	func get_faction() -> StringName:
		return consume_payload.get("faction", &"blackwatch") as StringName

	func get_consume_data() -> Dictionary:
		return consume_payload

	func begin_consume_grapple(_consumer: Node3D) -> void:
		grappled = true

	func finish_consumed() -> void:
		consumed = true
		dead_flag = true


class MockBlackwatchWitness extends Node3D:
	var dead_flag: bool = false

	func _ready() -> void:
		add_to_group("blackwatch")

	func is_dead() -> bool:
		return dead_flag

	func get_faction() -> StringName:
		return &"blackwatch"


func suite_name() -> String:
	return "consume_stealth_alert"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	await _test_web_of_intrigue_12_node_graph()
	await _test_stealth_consume_disguise_and_web_unlock()
	await _test_disguise_suspicion_cover_blow_and_toggle()
	await _test_alert_escalation_strike_teams_and_evasion()
	await _test_viral_detector_scan_pierce_and_destruction()

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _build_test_arena() -> Dictionary:
	var arena := Node3D.new()
	arena.name = "StealthTestArena"
	add_child(arena)

	var floor_body := StaticBody3D.new()
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var floor_col := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(80.0, 1.0, 80.0)
	floor_col.shape = floor_box
	floor_col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(floor_col)
	arena.add_child(floor_body)

	var player_res: Resource = ResourceLoader.load("res://scenes/player.tscn")
	var player_scene: PackedScene = player_res as PackedScene
	var player_inst: Player = player_scene.instantiate() as Player
	player_inst.capture_mouse_on_ready = false
	player_inst.position = Vector3(0.0, 0.05, 0.0)
	arena.add_child(player_inst)

	var stealth_comp: DisguiseStealthComponent = player_inst.get_node_or_null("DisguiseStealthComponent") as DisguiseStealthComponent
	if stealth_comp == null:
		stealth_comp = DisguiseStealthComponent.new()
		stealth_comp.name = "DisguiseStealthComponent"
		player_inst.add_child(stealth_comp)

	var consume_state: ConsumeState = player_inst.state_machine.get_node_or_null("ConsumeState") as ConsumeState
	if consume_state == null:
		consume_state = ConsumeState.new()
		consume_state.name = "ConsumeState"
		consume_state.player = player_inst
		consume_state.state_machine = player_inst.state_machine
		player_inst.state_machine.add_child(consume_state)
		player_inst.state_machine._register_states()
	consume_state.stealth_consume_duration = 0.08
	consume_state.consume_duration = 0.10

	var alert_dir := AlertDirector.new()
	alert_dir.name = "AlertDirector"
	alert_dir.los_break_grace_sec = 0.06
	alert_dir.base_evasion_duration = 0.18
	alert_dir.evasion_duration_per_level = 0.04
	alert_dir.strike_team_interval_l3 = 0.12
	alert_dir.strike_team_interval_l4 = 0.10
	alert_dir.strike_team_interval_l5 = 0.08
	arena.add_child(alert_dir)
	alert_dir.set_tracked_player(player_inst)

	var web_mgr := WebOfIntrigueManager.new()
	web_mgr.name = "WebOfIntrigueManager"
	arena.add_child(web_mgr)

	return {
		"arena": arena,
		"player": player_inst,
		"stealth": stealth_comp,
		"consume": consume_state,
		"alert": alert_dir,
		"web": web_mgr,
	}


func _cleanup_arena(ctx: Dictionary) -> void:
	release_all_inputs()
	var arena_v: Variant = ctx.get("arena", null)
	if arena_v is Node and is_instance_valid(arena_v as Node):
		var arena_node: Node = arena_v as Node
		if arena_node.get_parent() != null:
			arena_node.get_parent().remove_child(arena_node)
		arena_node.free()
	await get_tree().process_frame


func _test_web_of_intrigue_12_node_graph() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	var web_mgr := WebOfIntrigueManager.new()
	add_child(web_mgr)

	var all_nodes: Array[WebNodeDefinition] = web_mgr.get_all_nodes()
	assert_true(
		all_nodes.size() == 12,
		"Track 3: WebOfIntrigueManager loads all 12 Prototype conspiracy WebNodeDefinition resources",
		"got %d" % all_nodes.size()
	)

	var fields_valid: bool = true
	var links_valid: bool = true
	for def: WebNodeDefinition in all_nodes:
		if def.node_id == &"" or def.target_name.is_empty() or def.memory_title.is_empty() or def.memory_transcript.is_empty():
			fields_valid = false
		if def.graph_position.x < 0.0 or def.graph_position.x > 1.0 or def.graph_position.y < 0.0 or def.graph_position.y > 1.0:
			fields_valid = false
		for linked_id: StringName in def.connected_ids:
			if not web_mgr.has_node_def(linked_id):
				links_valid = false

	# Verify graph connectivity from web_01_morgue_orderly across all 12 nodes via BFS.
	var visited: Dictionary = {}
	var queue: Array[StringName] = [&"web_01_morgue_orderly"]
	while not queue.is_empty():
		var curr: StringName = queue.pop_front()
		if visited.has(curr):
			continue
		visited[curr] = true
		for nb: WebNodeDefinition in web_mgr.get_connected_nodes(curr):
			if not visited.has(nb.node_id):
				queue.append(nb.node_id)

	var edges: Array[Dictionary] = web_mgr.get_graph_edges()
	assert_true(
		fields_valid and links_valid and visited.size() == 12 and edges.size() >= 12,
		"Track 3: All 12 Web of Intrigue nodes form a valid fully-connected conspiracy graph",
		"fields=%s links=%s reachable=%d edges=%d" % [str(fields_valid), str(links_valid), visited.size(), edges.size()]
	)

	var unlocked_events: Array[StringName] = []
	var on_web: Callable = func(nid: StringName, _title: String) -> void:
		unlocked_events.append(nid)
	if GameEventBus.instance != null:
		GameEventBus.instance.web_node_unlocked.connect(on_web)

	var gs: BlacklightGameState = BlacklightGameState.instance
	var ep_before: int = gs.ep if gs != null else 0
	var first_ok: bool = web_mgr.unlock_node(&"web_01_morgue_orderly")
	var dup_blocked: bool = not web_mgr.unlock_node(&"web_01_morgue_orderly")
	var ep_after: int = gs.ep if gs != null else 0
	var has_lore_flag: bool = gs != null and (&"lore_morgue_awakening" in gs.lore_flags)

	if GameEventBus.instance != null and GameEventBus.instance.web_node_unlocked.is_connected(on_web):
		GameEventBus.instance.web_node_unlocked.disconnect(on_web)

	assert_true(
		first_ok and dup_blocked and unlocked_events == [&"web_01_morgue_orderly"] and ep_after == ep_before + 1000 and has_lore_flag,
		"Track 3: WebOfIntrigueManager unlocks node once, emits web_node_unlocked, awards EP bonus, and sets lore flag",
		"first=%s dup=%s events=%s ep=%d->%d flag=%s" % [str(first_ok), str(dup_blocked), str(unlocked_events), ep_before, ep_after, str(has_lore_flag)]
	)

	remove_child(web_mgr)
	web_mgr.free()
	await get_tree().process_frame


func _test_stealth_consume_disguise_and_web_unlock() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()
		BlacklightGameState.instance.set_health(40.0, 100.0, 0.1)

	var ctx: Dictionary = _build_test_arena()
	var arena: Node3D = ctx["arena"] as Node3D
	var p: Player = ctx["player"] as Player
	var stealth: DisguiseStealthComponent = ctx["stealth"] as DisguiseStealthComponent
	var alert_dir: AlertDirector = ctx["alert"] as AlertDirector
	var web_mgr: WebOfIntrigueManager = ctx["web"] as WebOfIntrigueManager

	stealth.set_witness_override(0)
	alert_dir.set_los_override(0)

	var target := MockConsumableTarget.new()
	target.position = Vector3(0.0, 0.0, -1.6)
	target.consume_payload = {
		"display_name": "Capt. Darius Holt",
		"faction": &"blackwatch",
		"archetype_id": &"blackwatch_commander",
		"disguise_id": &"blackwatch_commander",
		"model_path": "res://assets/remodeled/characters/blackwatch/blackwatch_commander.glb",
		"heal_amount": 40.0,
		"critical_mass_gain": 0.30,
		"ep_reward": 500,
		"web_node_id": &"web_04_bw_checkpoint_capt",
		"is_commander": true,
	}
	arena.add_child(target)

	var consumed_events: Array[Dictionary] = []
	var on_consumed: Callable = func(
		_consumer: Node,
		arch: StringName,
		disguise: StringName,
		heal: float,
		was_stealth: bool,
		web_id: StringName
	) -> void:
		consumed_events.append({
			"arch": arch,
			"disguise": disguise,
			"heal": heal,
			"stealth": was_stealth,
			"web": web_id,
		})
	if GameEventBus.instance != null:
		GameEventBus.instance.entity_consumed.connect(on_consumed)

	# PlayerHealthComponent._ready() initializes directly from GameState (40.0 HP, 0.10 CM).
	await step_physics(6)
	p.state_machine.transition_to(&"ConsumeState")
	await step_physics(15)

	if GameEventBus.instance != null and GameEventBus.instance.entity_consumed.is_connected(on_consumed):
		GameEventBus.instance.entity_consumed.disconnect(on_consumed)

	var gs: BlacklightGameState = BlacklightGameState.instance
	var hp_healed: bool = gs != null and gs.player_hp >= 79.0 and gs.critical_mass >= 0.39
	var ep_total_ok: bool = gs != null and gs.ep == 1900 # 500 consume + 1400 web_04 EP bonus
	var disguise_ok: bool = (
		stealth.is_disguised
		and stealth.active_disguise_id == &"blackwatch_commander"
		and stealth.get_apparent_faction() == &"blackwatch"
		and not stealth.disguise_compromised
	)
	var web_unlocked: bool = web_mgr.is_node_unlocked(&"web_04_bw_checkpoint_capt")
	var alert_quiet: bool = alert_dir.alert_level == 0
	var returned_locomotion: bool = p.state_machine.get_current_state_name() != &"ConsumeState"

	assert_true(
		target.grappled and target.consumed and consumed_events.size() == 1 and bool(consumed_events[0]["stealth"]),
		"Track 3: ConsumeState grapples, absorbs consumable target, and emits EventBus.entity_consumed(was_stealth=true)",
		"grappled=%s consumed=%s events=%s" % [str(target.grappled), str(target.consumed), str(consumed_events)]
	)
	assert_true(
		hp_healed and ep_total_ok and disguise_ok and web_unlocked and alert_quiet and returned_locomotion,
		"Track 3: Stealth Consume heals HP/Critical Mass, awards EP + Web bonus, adopts Blackwatch Commander disguise, unlocks Web node, and keeps Alert 0",
		"hp=%.1f cm=%.2f ep=%d disg=%s web=%s alert=%d state=%s" % [
			gs.player_hp if gs != null else -1.0,
			gs.critical_mass if gs != null else -1.0,
			gs.ep if gs != null else -1,
			str(stealth.active_disguise_id),
			str(web_unlocked),
			alert_dir.alert_level,
			String(p.state_machine.get_current_state_name()),
		]
	)

	await _cleanup_arena(ctx)


func _test_disguise_suspicion_cover_blow_and_toggle() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	var ctx: Dictionary = _build_test_arena()
	var arena: Node3D = ctx["arena"] as Node3D
	var p: Player = ctx["player"] as Player
	var stealth: DisguiseStealthComponent = ctx["stealth"] as DisguiseStealthComponent
	var alert_dir: AlertDirector = ctx["alert"] as AlertDirector

	# Place a live Blackwatch soldier witness directly in front facing the player.
	var soldier := MockBlackwatchWitness.new()
	soldier.position = Vector3(0.0, 0.0, -8.0)
	soldier.rotation.y = PI # Facing +Z toward player at origin
	arena.add_child(soldier)

	stealth.acquire_and_apply_disguise(&"blackwatch_trooper", &"blackwatch", "", true)
	assert_true(
		stealth.is_disguised and stealth.get_apparent_faction() == &"blackwatch" and stealth.is_player_witnessed(),
		"Track 3: Disguised Blackwatch trooper has apparent faction 'blackwatch' and detects real Blackwatch witness in LoS"
	)

	# Let player settle on floor first so IdleState does not re-emit Fall->Idle during WallSprint check.
	await step_physics(8)

	# 1. Suspicious parkour (WallSprintState) witnessed by Blackwatch ramps suspicion cleanly.
	var stealth_events: Array[StringName] = []
	var on_stealth: Callable = func(st: StringName, _ratio: float) -> void:
		stealth_events.append(st)
	if GameEventBus.instance != null:
		GameEventBus.instance.stealth_state_changed.connect(on_stealth)

	stealth._on_player_state_changed(&"SprintState", &"WallSprintState")
	await step_physics(25)
	var ramped_ok: bool = stealth.suspicion_ratio > 0.25 and stealth.stealth_state in [&"suspicious", &"compromised"]
	assert_true(
		ramped_ok,
		"Track 3: Witnessed WallSprintState ramps suspicion_ratio and enters suspicious/compromised state",
		"ratio=%.2f state=%s" % [stealth.suspicion_ratio, String(stealth.stealth_state)]
	)

	# 2. Morphing a biomass weapon (Claws) while witnessed immediately blows cover & triggers Alert >= 2.
	stealth._on_player_state_changed(&"WallSprintState", &"IdleState")
	stealth.clear_compromise()
	alert_dir.reset_alert()
	if GameEventBus.instance != null:
		GameEventBus.instance.power_changed.emit(&"offensive", &"claws")

	assert_true(
		stealth.disguise_compromised and stealth.get_apparent_faction() == &"player" and alert_dir.alert_level >= 2,
		"Track 3: Morphing Claws while witnessed blows cover and escalates AlertDirector to >= 2",
		"compromised=%s faction=%s alert=%d" % [str(stealth.disguise_compromised), String(stealth.get_apparent_faction()), alert_dir.alert_level]
	)

	# 3. Quick disguise_toggle when out of LoS swaps cleanly back into disguise & clears compromise.
	if GameEventBus.instance != null:
		GameEventBus.instance.power_changed.emit(&"offensive", &"fists")
	stealth.drop_disguise(false)
	soldier.position = Vector3(0.0, 0.0, -90.0) # Far beyond witness range (out of LoS)
	alert_dir.set_los_override(0)

	var disguise_events: Array[StringName] = []
	var on_disguise: Callable = func(did: StringName, _is_d: bool) -> void:
		disguise_events.append(did)
	if GameEventBus.instance != null:
		GameEventBus.instance.disguise_changed.connect(on_disguise)

	var toggled_ok: bool = stealth.toggle_disguise()

	if GameEventBus.instance != null:
		if GameEventBus.instance.stealth_state_changed.is_connected(on_stealth):
			GameEventBus.instance.stealth_state_changed.disconnect(on_stealth)
		if GameEventBus.instance.disguise_changed.is_connected(on_disguise):
			GameEventBus.instance.disguise_changed.disconnect(on_disguise)

	assert_true(
		toggled_ok and stealth.is_disguised and not stealth.disguise_compromised and (&"blackwatch_trooper" in disguise_events),
		"Track 3: Unseen disguise_toggle restores stored Blackwatch disguise cleanly and emits disguise_changed",
		"toggled=%s disguised=%s comp=%s events=%s" % [str(toggled_ok), str(stealth.is_disguised), str(stealth.disguise_compromised), str(disguise_events)]
	)

	await _cleanup_arena(ctx)


func _test_alert_escalation_strike_teams_and_evasion() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	var ctx: Dictionary = _build_test_arena()
	var alert_dir: AlertDirector = ctx["alert"] as AlertDirector
	var stealth: DisguiseStealthComponent = ctx["stealth"] as DisguiseStealthComponent

	var strike_levels: Array[int] = []
	var on_strike: Callable = func(lvl: int, _pos: Vector3) -> void:
		strike_levels.append(lvl)
	if GameEventBus.instance != null:
		GameEventBus.instance.strike_team_dispatched.connect(on_strike)

	alert_dir.set_los_override(1)
	alert_dir.add_heat(40.0, Vector3(1.0, 0.0, 2.0), 2)
	var reached_l2: bool = alert_dir.alert_level == 2 and alert_dir.get_alert_label() == "ALERT"

	alert_dir.add_heat(45.0, Vector3(2.0, 0.0, 3.0), 3)
	var reached_l3: bool = alert_dir.alert_level == 3 and alert_dir.get_alert_label() == "HUNTED"

	alert_dir.add_heat(60.0, Vector3(3.0, 0.0, 4.0), 4)
	var reached_l4: bool = alert_dir.alert_level == 4 and alert_dir.get_alert_label() == "STRIKE TEAM"

	alert_dir.add_heat(80.0, Vector3(4.0, 0.0, 5.0), 5)
	var reached_l5: bool = alert_dir.alert_level == 5 and alert_dir.get_alert_label() == "LOCKDOWN"

	assert_true(
		reached_l2 and reached_l3 and reached_l4 and reached_l5 and strike_levels.size() >= 3,
		"Track 3: AlertDirector escalates smoothly through Levels 2->3->4->5 and dispatches Strike Teams at 3+",
		"l2=%s l3=%s l4=%s l5=%s strikes=%s" % [str(reached_l2), str(reached_l3), str(reached_l4), str(reached_l5), str(strike_levels)]
	)

	# Break LoS -> enter Evasion -> complete Evasion drops Alert cleanly to 0.
	alert_dir.set_los_override(0)
	var saw_evading: bool = false
	for _i: int in range(60):
		await get_tree().physics_frame
		if alert_dir.is_evading:
			saw_evading = true
		if alert_dir.alert_level == 0:
			break

	assert_true(
		saw_evading and alert_dir.alert_level == 0 and not alert_dir.is_evading,
		"Track 3: Breaking Blackwatch LoS enters Evasion and clears Alert back to 0 on completion",
		"saw_evading=%s final_level=%d" % [str(saw_evading), alert_dir.alert_level]
	)

	# Re-escalate to Level 3, break LoS, and verify unseen disguise swap clears Alert cleanly.
	alert_dir.set_los_override(1)
	alert_dir.add_heat(85.0, Vector3.ZERO, 3)
	var escalated_again: bool = alert_dir.alert_level >= 3
	alert_dir.set_los_override(0)
	stealth.set_witness_override(0)
	stealth.acquire_and_apply_disguise(&"civilian", &"civilian", "", true)
	var cleared_by_swap: bool = alert_dir.notify_unseen_disguise_swap(&"civilian")

	if GameEventBus.instance != null and GameEventBus.instance.strike_team_dispatched.is_connected(on_strike):
		GameEventBus.instance.strike_team_dispatched.disconnect(on_strike)

	assert_true(
		escalated_again and cleared_by_swap and alert_dir.alert_level == 0,
		"Track 3: Unseen Disguise swap out of LoS drops active Alert back to 0",
		"esc=%s cleared=%s level=%d" % [str(escalated_again), str(cleared_by_swap), alert_dir.alert_level]
	)

	await _cleanup_arena(ctx)


func _test_viral_detector_scan_pierce_and_destruction() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	var ctx: Dictionary = _build_test_arena()
	var arena: Node3D = ctx["arena"] as Node3D
	var p: Player = ctx["player"] as Player
	var stealth: DisguiseStealthComponent = ctx["stealth"] as DisguiseStealthComponent
	var alert_dir: AlertDirector = ctx["alert"] as AlertDirector

	var det_res: Resource = ResourceLoader.load("res://scenes/props/viral_detector.tscn")
	var det_scene: PackedScene = det_res as PackedScene
	assert_true(det_scene != null, "Track 3: Load res://scenes/props/viral_detector.tscn")
	if det_scene == null:
		await _cleanup_arena(ctx)
		return

	var detector: ViralDetector = det_scene.instantiate() as ViralDetector
	detector.detector_id = &"viral_detector_test_01"
	detector.scan_detect_time = 0.12
	detector.position = Vector3(0.0, 0.0, -2.0)
	arena.add_child(detector)

	var visual_clean: bool = detector.visual_root != null and not subtree_has_collider(detector.visual_root)
	var groups_layers_ok: bool = (
		detector.collision_layer == 4
		and detector.is_in_group("damageable")
		and detector.is_in_group("viral_detector")
		and detector.scan_area != null
		and detector.scan_area.collision_mask == 2
	)
	assert_true(
		visual_clean and groups_layers_ok,
		"Track 3: viral_detector.tscn has zero colliders in VisualRoot, Layer 3 damageable body, and Layer 2 ScanArea",
		"visual_clean=%s layer=%d groups=%s" % [str(visual_clean), detector.collision_layer, str(detector.is_in_group("damageable"))]
	)

	# Disguised player walks into ViralDetector -> pierces disguise and spikes Alert >= 2.
	stealth.set_witness_override(0)
	alert_dir.set_los_override(0)
	stealth.acquire_and_apply_disguise(&"blackwatch_trooper", &"blackwatch", "", true)
	detector.set_scanned_player_manual(p)
	await step_physics(16)

	var pierced_ok: bool = stealth.disguise_compromised and alert_dir.alert_level >= 2 and detector.scan_progress >= 0.99
	assert_true(
		pierced_ok,
		"Track 3: ViralDetector pierces Blackwatch disguise inside scan radius, blows cover, and triggers Alert >= 2",
		"comp=%s alert=%d scan=%.2f" % [str(stealth.disguise_compromised), alert_dir.alert_level, detector.scan_progress]
	)

	# Smash ViralDetector via canonical apply_damage(DamageInfo) -> destroyed, stops scanning, emits landmark_destroyed.
	var destroyed_events: Array[StringName] = []
	var on_landmark: Callable = func(lid: StringName, ltype: StringName, _pos: Vector3) -> void:
		if ltype == &"viral_detector":
			destroyed_events.append(lid)
	if GameEventBus.instance != null:
		GameEventBus.instance.landmark_destroyed.connect(on_landmark)

	var ep_before: int = BlacklightGameState.instance.ep if BlacklightGameState.instance != null else 0
	detector.apply_damage(DamageInfo.create(150.0, p, &"player", detector.global_position, Vector3.ZERO, &"blunt"))
	var ep_after: int = BlacklightGameState.instance.ep if BlacklightGameState.instance != null else 0

	if GameEventBus.instance != null and GameEventBus.instance.landmark_destroyed.is_connected(on_landmark):
		GameEventBus.instance.landmark_destroyed.disconnect(on_landmark)

	assert_true(
		detector.is_dead()
		and is_equal_approx(detector.get_health_ratio(), 0.0)
		and not detector.scan_area.monitoring
		and destroyed_events == [&"viral_detector_test_01"]
		and ep_after == ep_before + detector.ep_reward,
		"Track 3: Destroying ViralDetector disables scanner, awards EP, and emits landmark_destroyed",
		"dead=%s monitoring=%s events=%s ep=%d->%d" % [
			str(detector.is_dead()),
			str(detector.scan_area.monitoring),
			str(destroyed_events),
			ep_before,
			ep_after,
		]
	)

	await _cleanup_arena(ctx)
