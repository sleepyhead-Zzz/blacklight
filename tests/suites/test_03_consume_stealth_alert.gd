extends TestSuiteBase

## Track 3A+3B Headless Test Suite:
## Verifies ConsumeState, DisguiseStealthComponent, AlertDirector (Levels 0-5, LoS, Evasion,
## Strike Teams, unseen disguise clear), ViralDetector scene/scanner/destruction, and
## MemoryWebManager + all 12 interconnected Prototype conspiracy WebNodeDefinition resources.


class MockConsumableTarget extends Node3D:
	var consumable_flag: bool = true
	var dead_flag: bool = false
	var grappled: bool = false
	var grapple_cancelled: bool = false
	var consumed: bool = false
	var consume_payload: Dictionary = {}

	func _ready() -> void:
		add_to_group("consumable")

	func can_be_consumed() -> bool:
		return consumable_flag and not dead_flag

	func is_dead() -> bool:
		return dead_flag

	func get_faction() -> StringName:
		return consume_payload.get("faction", &"aegis") as StringName

	func get_consume_data() -> Dictionary:
		return consume_payload

	func begin_consume_grapple(_consumer: Node3D) -> void:
		grappled = true
		grapple_cancelled = false

	func cancel_consume_grapple() -> void:
		grappled = false
		grapple_cancelled = true

	func finish_consumed() -> void:
		consumed = true
		dead_flag = true


class MockAegisWitness extends Node3D:
	var dead_flag: bool = false
	var patsy_marked: bool = false
	var patsy_duration_received: float = 0.0
	var search_investigated: bool = false
	var search_pos_received: Vector3 = Vector3.ZERO
	var search_duration_received: float = 0.0

	func _ready() -> void:
		add_to_group("aegis")

	func is_dead() -> bool:
		return dead_flag

	func get_faction() -> StringName:
		return &"aegis"

	func mark_as_patsy(duration: float) -> void:
		patsy_marked = true
		patsy_duration_received = duration

	func is_patsy() -> bool:
		return patsy_marked

	func set_search_investigation(pos: Vector3, duration: float) -> void:
		search_investigated = true
		search_pos_received = pos
		search_duration_received = duration


func suite_name() -> String:
	return "consume_stealth_alert"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	await _test_memory_web_12_node_graph()
	await _test_stealth_consume_disguise_and_web_unlock()
	await _test_behind_arc_stealth_consume_and_abort_recovery()
	await _test_disguise_suspicion_cover_blow_and_toggle()
	await _test_patsy_framing_preconditions_cooldown_and_suspicion()
	await _test_alert_escalation_strike_teams_and_evasion()
	await _test_ambient_alert_floor_and_unified_10hz_los()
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

	var web_mgr := MemoryWebManager.new()
	web_mgr.name = "MemoryWebManager"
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


func _test_memory_web_12_node_graph() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	var web_mgr := MemoryWebManager.new()
	add_child(web_mgr)

	var all_nodes: Array[WebNodeDefinition] = web_mgr.get_all_nodes()
	assert_true(
		all_nodes.size() == 12,
		"Track 3: MemoryWebManager loads all 12 Prototype conspiracy WebNodeDefinition resources",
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

	# Verify graph connectivity from mem_01_morgue_orderly across all 12 nodes via BFS.
	var visited: Dictionary = {}
	var queue: Array[StringName] = [&"mem_01_morgue_orderly"]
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
		"Track 3: All 12 Memory Web nodes form a valid fully-connected conspiracy graph",
		"fields=%s links=%s reachable=%d edges=%d" % [str(fields_valid), str(links_valid), visited.size(), edges.size()]
	)

	var unlocked_events: Array[StringName] = []
	var on_web: Callable = func(nid: StringName, _title: String) -> void:
		unlocked_events.append(nid)
	if GameEventBus.instance != null:
		GameEventBus.instance.web_node_unlocked.connect(on_web)

	var gs: BlacklightGameState = BlacklightGameState.instance
	var ep_before: int = gs.ep if gs != null else 0
	var first_ok: bool = web_mgr.unlock_node(&"mem_01_morgue_orderly")
	var dup_blocked: bool = not web_mgr.unlock_node(&"mem_01_morgue_orderly")
	var ep_after: int = gs.ep if gs != null else 0
	var has_lore_flag: bool = gs != null and (&"lore_morgue_awakening" in gs.lore_flags)

	if GameEventBus.instance != null and GameEventBus.instance.web_node_unlocked.is_connected(on_web):
		GameEventBus.instance.web_node_unlocked.disconnect(on_web)

	assert_true(
		first_ok and dup_blocked and unlocked_events == [&"mem_01_morgue_orderly"] and ep_after == ep_before + 1000 and has_lore_flag,
		"Track 3: MemoryWebManager unlocks node once, emits web_node_unlocked, awards EP bonus, and sets lore flag",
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
	var web_mgr: MemoryWebManager = ctx["web"] as MemoryWebManager

	stealth.set_witness_override(0)
	alert_dir.set_los_override(0)

	var target := MockConsumableTarget.new()
	target.position = Vector3(0.0, 0.0, -1.6)
	target.consume_payload = {
		"display_name": "Capt. Darius Holt",
		"faction": &"aegis",
		"archetype_id": &"aegis_commander",
		"disguise_id": &"aegis_commander",
		"model_path": "res://assets/remodeled/characters/aegis/aegis_commander.glb",
		"heal_amount": 40.0,
		"critical_mass_gain": 0.30,
		"ep_reward": 500,
		"web_node_id": &"mem_04_aegis_checkpoint_capt",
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
	var ep_total_ok: bool = gs != null and gs.ep == 1900 # 500 consume + 1400 mem_04 EP bonus
	var disguise_ok: bool = (
		stealth.is_disguised
		and stealth.active_disguise_id == &"aegis_commander"
		and stealth.get_apparent_faction() == &"aegis"
		and not stealth.disguise_compromised
	)
	var web_unlocked: bool = web_mgr.is_node_unlocked(&"mem_04_aegis_checkpoint_capt")
	var alert_quiet: bool = alert_dir.alert_level == 0
	var returned_locomotion: bool = p.state_machine.get_current_state_name() != &"ConsumeState"

	assert_true(
		target.grappled and target.consumed and consumed_events.size() == 1 and bool(consumed_events[0]["stealth"]),
		"Track 3: ConsumeState grapples, absorbs consumable target, and emits EventBus.entity_consumed(was_stealth=true)",
		"grappled=%s consumed=%s events=%s" % [str(target.grappled), str(target.consumed), str(consumed_events)]
	)
	assert_true(
		hp_healed and ep_total_ok and disguise_ok and web_unlocked and alert_quiet and returned_locomotion,
		"Track 3: Stealth Consume heals HP/Critical Mass, awards EP + Web bonus, adopts Aegis Commander disguise, unlocks Web node, and keeps Alert 0",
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

	# Place a live Aegis soldier witness directly in front facing the player.
	var soldier := MockAegisWitness.new()
	soldier.position = Vector3(0.0, 0.0, -8.0)
	soldier.rotation.y = PI # Facing +Z toward player at origin
	arena.add_child(soldier)

	stealth.acquire_and_apply_disguise(&"aegis_trooper", &"aegis", "", true)
	assert_true(
		stealth.is_disguised and stealth.get_apparent_faction() == &"aegis" and stealth.is_player_witnessed(),
		"Track 3: Disguised Aegis trooper has apparent faction 'aegis' and detects real Aegis witness in LoS"
	)

	# Let player settle on floor first so IdleState does not re-emit Fall->Idle during WallSprint check.
	await step_physics(8)

	# 1. Suspicious parkour (WallSprintState) witnessed by Aegis ramps suspicion cleanly.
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
		toggled_ok and stealth.is_disguised and not stealth.disguise_compromised and (&"aegis_trooper" in disguise_events),
		"Track 3: Unseen disguise_toggle restores stored Aegis disguise cleanly and emits disguise_changed",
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
		"Track 3: Breaking Aegis LoS enters Evasion and clears Alert back to 0 on completion",
		"saw_evading=%s final_level=%d" % [str(saw_evading), alert_dir.alert_level]
	)

	# Re-escalate to Level 5, break LoS into Evading, verify search investigation dispatch and
	# realistic 45% evasion acceleration (NEVER 1-frame Alert-5 reset to 0!).
	var arena: Node3D = ctx["arena"] as Node3D
	var search_unit := MockAegisWitness.new()
	search_unit.position = Vector3(6.0, 0.0, -6.0)
	arena.add_child(search_unit)

	alert_dir.base_evasion_duration = 10.0
	alert_dir.evasion_duration_per_level = 2.0
	stealth.acquire_and_apply_disguise(&"aegis_trooper", &"aegis", "", true)
	alert_dir.set_los_override(1)
	alert_dir.add_heat(240.0, Vector3(5.0, 0.0, -3.0), 5)
	var escalated_l5: bool = alert_dir.alert_level == 5
	await step_physics(2)

	alert_dir.set_los_override(0)
	stealth.set_witness_override(0)
	# Step past los_break_grace_sec so AlertDirector enters Evading cleanly.
	await step_physics(8)
	var entered_evading: bool = alert_dir.is_evading and alert_dir.alert_level == 5
	var search_dispatched: bool = (
		search_unit.search_investigated
		and is_equal_approx(search_unit.search_duration_received, 8.0)
	)

	# Swapping to the SAME compromised disguise must NOT grant evasion bonus.
	var same_swap_rejected: bool = not alert_dir.notify_unseen_disguise_swap(&"aegis_trooper")

	# Swapping to a DIFFERENT disguise unseen accelerates remaining evasion bar by 45% once,
	# NEVER 1-frame clearing Alert 5 to 0.
	var prog_before: float = alert_dir.evasion_progress
	var expected_prog: float = clampf(prog_before + (1.0 - prog_before) * 0.45, 0.0, 0.99)
	stealth.acquire_and_apply_disguise(&"civilian", &"civilian", "", true)
	var swap_boosted: bool = alert_dir.notify_unseen_disguise_swap(&"civilian")
	var prog_after: float = alert_dir.evasion_progress
	var still_l5_not_zeroed: bool = alert_dir.alert_level == 5 and alert_dir.is_evading and prog_after < 1.0
	var boost_exact: bool = absf(prog_after - expected_prog) <= 0.015
	# Second swap in the same evasion cycle is rejected (once per evasion cycle).
	var second_swap_rejected: bool = not alert_dir.notify_unseen_disguise_swap(&"aegis_commander")

	if GameEventBus.instance != null and GameEventBus.instance.strike_team_dispatched.is_connected(on_strike):
		GameEventBus.instance.strike_team_dispatched.disconnect(on_strike)

	assert_true(
		escalated_l5 and entered_evading and search_dispatched and same_swap_rejected
		and swap_boosted and still_l5_not_zeroed and boost_exact and second_swap_rejected,
		"Wave 4: Alert 5 LoS break dispatches 8s search investigation; unseen different disguise accelerates evasion by 45% once without 1-frame reset to 0",
		"l5=%s evad=%s search=%s(%.1f) same_rej=%s boost=%s(%.3f->%.3f exp=%.3f) not0=%s dup_rej=%s" % [
			str(escalated_l5), str(entered_evading), str(search_dispatched), search_unit.search_duration_received,
			str(same_swap_rejected), str(swap_boosted), prog_before, prog_after, expected_prog,
			str(still_l5_not_zeroed), str(second_swap_rejected),
		]
	)

	await _cleanup_arena(ctx)


func _test_behind_arc_stealth_consume_and_abort_recovery() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()
		BlacklightGameState.instance.set_health(50.0, 100.0, 0.0)

	var ctx: Dictionary = _build_test_arena()
	var arena: Node3D = ctx["arena"] as Node3D
	var p: Player = ctx["player"] as Player
	var stealth: DisguiseStealthComponent = ctx["stealth"] as DisguiseStealthComponent
	var consume: ConsumeState = ctx["consume"] as ConsumeState
	var alert_dir: AlertDirector = ctx["alert"] as AlertDirector

	stealth.set_witness_override(0)
	alert_dir.set_los_override(0)
	await step_physics(4)

	# 1. Victim facing -Z; player at origin (+Z relative to victim) is inside rear 140-deg arc.
	var rear_victim := MockConsumableTarget.new()
	rear_victim.position = Vector3(0.0, 0.0, -1.6)
	rear_victim.rotation.y = 0.0
	rear_victim.consume_payload = {
		"display_name": "Patrol Trooper",
		"faction": &"aegis",
		"archetype_id": &"aegis_trooper",
		"disguise_id": &"aegis_trooper",
		"heal_amount": 25.0,
		"critical_mass_gain": 0.20,
		"ep_reward": 100,
	}
	arena.add_child(rear_victim)

	var behind_ready_ok: bool = p.is_stealth_consume_ready(rear_victim) and consume.is_stealth_consume_ready(rear_victim)

	# Rotating victim PI faces +Z (directly toward player) -> outside rear 140-deg arc!
	rear_victim.rotation.y = PI
	var front_not_ready_ok: bool = (not p.is_stealth_consume_ready(rear_victim)) and (not consume.is_stealth_consume_ready(rear_victim))

	# Restore behind orientation and complete stealth consume -> +25% CM bonus (0.20 * 1.25 = 0.25), Alert 0, Vortex VFX spawned.
	rear_victim.rotation.y = 0.0
	p.health_component.critical_mass = 0.0
	p.state_machine.transition_to(&"ConsumeState", {"target": rear_victim})
	await step_physics(15)

	var stealth_cm_ok: bool = is_equal_approx(p.health_component.critical_mass, 0.25)
	var vortex_ok: bool = consume.last_vortex_vfx != null and is_instance_valid(consume.last_vortex_vfx)
	var silent_zero_heat: bool = alert_dir.alert_level == 0 and rear_victim.consumed

	assert_true(
		behind_ready_ok and front_not_ready_ok and stealth_cm_ok and vortex_ok and silent_zero_heat,
		"Wave 4: Behind-victim 140-deg stealth consume grants +25% Critical Mass, spawns dissolve vortex VFX, and keeps zero alert",
		"behind=%s front_rej=%s cm=%.3f vortex=%s silent=%s" % [
			str(behind_ready_ok), str(front_not_ready_ok), p.health_component.critical_mass,
			str(vortex_ok), str(silent_zero_heat),
		]
	)

	# 2. Abort recovery: interrupting ConsumeState mid-grapple MUST invoke cancel_consume_grapple().
	var abort_victim := MockConsumableTarget.new()
	abort_victim.position = Vector3(0.0, 0.0, -1.6)
	abort_victim.consume_payload = {
		"faction": &"aegis",
		"archetype_id": &"aegis_trooper",
		"disguise_id": &"aegis_trooper",
	}
	arena.add_child(abort_victim)
	consume.stealth_consume_duration = 0.60
	consume.consume_duration = 0.60
	p.state_machine.transition_to(&"ConsumeState", {"target": abort_victim})
	await step_physics(2)
	var was_grappled: bool = abort_victim.grappled and not abort_victim.consumed
	p.state_machine.transition_to(&"IdleState")
	await step_physics(2)

	assert_true(
		was_grappled and abort_victim.grapple_cancelled and not abort_victim.grappled and not abort_victim.consumed,
		"Wave 4: Aborting ConsumeState mid-grapple calls cancel_consume_grapple() cleanly on victim",
		"was_grappled=%s cancelled=%s still_grappled=%s consumed=%s" % [
			str(was_grappled), str(abort_victim.grapple_cancelled), str(abort_victim.grappled), str(abort_victim.consumed),
		]
	)

	await _cleanup_arena(ctx)


func _test_patsy_framing_preconditions_cooldown_and_suspicion() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	var ctx: Dictionary = _build_test_arena()
	var arena: Node3D = ctx["arena"] as Node3D
	var p: Player = ctx["player"] as Player
	var stealth: DisguiseStealthComponent = ctx["stealth"] as DisguiseStealthComponent
	var alert_dir: AlertDirector = ctx["alert"] as AlertDirector

	var trooper := MockAegisWitness.new()
	trooper.position = Vector3(0.0, 0.0, -10.0)
	arena.add_child(trooper)

	var patsy_events: Array[Dictionary] = []
	var on_patsy: Callable = func(framer: Node, target: Node3D, duration: float) -> void:
		patsy_events.append({"framer": framer, "target": target, "duration": duration})
	if GameEventBus.instance != null:
		GameEventBus.instance.patsy_triggered.connect(on_patsy)

	# 1. Preconditions: undisguised and civilian disguise cannot frame; trooper without upgrade cannot frame.
	var blocked_undisguised: bool = not stealth.try_trigger_patsy()
	stealth.acquire_and_apply_disguise(&"civilian", &"civilian", "", true)
	var blocked_civilian: bool = not stealth.try_trigger_patsy()
	stealth.acquire_and_apply_disguise(&"aegis_trooper", &"aegis", "", true)
	var blocked_trooper_no_upg: bool = not stealth.try_trigger_patsy()

	# 2. Commander disguise baseline blocked at Alert >= 3 or out of 22m range.
	stealth.acquire_and_apply_disguise(&"aegis_commander", &"aegis", "", true)
	alert_dir.add_heat(90.0, Vector3.ZERO, 3)
	var blocked_alert3: bool = not stealth.try_trigger_patsy()
	alert_dir.reset_alert()
	trooper.position = Vector3(0.0, 0.0, -30.0) # > 22m
	var blocked_range: bool = not stealth.try_trigger_patsy()

	# 3. Valid commander patsy at Alert <= 2 within 22m: frames target for 12s, halves suspicion, starts 18s cooldown, emits EventBus.patsy_triggered.
	trooper.position = Vector3(0.0, 0.0, -12.0)
	stealth.suspicion_ratio = 0.80
	var triggered_ok: bool = stealth.try_trigger_patsy()
	var blocked_cooldown: bool = not stealth.try_trigger_patsy()
	var suspicion_halved: bool = is_equal_approx(stealth.suspicion_ratio, 0.40)
	var cooldown_set: bool = is_equal_approx(stealth.patsy_cooldown_remaining, 18.0)
	var target_framed: bool = trooper.patsy_marked and is_equal_approx(trooper.patsy_duration_received, 12.0)
	var event_ok: bool = patsy_events.size() == 1 and patsy_events[0]["target"] == trooper and is_equal_approx(float(patsy_events[0]["duration"]), 12.0)

	# 4. Military trooper disguise works once upg_stl_patsy_evasion is unlocked.
	var trooper2 := MockAegisWitness.new()
	trooper2.position = Vector3(2.0, 0.0, -9.0)
	arena.add_child(trooper2)
	stealth.patsy_cooldown_remaining = 0.0
	stealth.acquire_and_apply_disguise(&"aegis_trooper", &"aegis", "", true)
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.unlock_upgrade(&"upg_stl_patsy_evasion")
	var trooper_with_upg_ok: bool = stealth.try_trigger_patsy() and trooper2.patsy_marked

	if GameEventBus.instance != null and GameEventBus.instance.patsy_triggered.is_connected(on_patsy):
		GameEventBus.instance.patsy_triggered.disconnect(on_patsy)

	assert_true(
		blocked_undisguised and blocked_civilian and blocked_trooper_no_upg and blocked_alert3 and blocked_range
		and triggered_ok and blocked_cooldown and suspicion_halved and cooldown_set and target_framed
		and event_ok and trooper_with_upg_ok,
		"Wave 4: Patsy framing enforces disguise/alert/range/cooldown preconditions, frames trooper 12s, halves suspicion, and emits patsy_triggered",
		"pre=[%s,%s,%s,%s,%s] trig=%s cd_blk=%s susp=%.2f cd=%.1f framed=%s ev=%d upg=%s" % [
			str(blocked_undisguised), str(blocked_civilian), str(blocked_trooper_no_upg),
			str(blocked_alert3), str(blocked_range), str(triggered_ok), str(blocked_cooldown),
			stealth.suspicion_ratio, stealth.patsy_cooldown_remaining, str(target_framed),
			patsy_events.size(), str(trooper_with_upg_ok),
		]
	)

	await _cleanup_arena(ctx)


func _test_ambient_alert_floor_and_unified_10hz_los() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	var ctx: Dictionary = _build_test_arena()
	var arena: Node3D = ctx["arena"] as Node3D
	var stealth: DisguiseStealthComponent = ctx["stealth"] as DisguiseStealthComponent
	var alert_dir: AlertDirector = ctx["alert"] as AlertDirector

	# 1. DistrictConfig.ambient_alert_floor enforcement: entering red_infected_core enforces floor = 1.
	alert_dir.set_los_override(0)
	stealth.set_witness_override(0)
	if GameEventBus.instance != null:
		GameEventBus.instance.zone_entered.emit(&"red_infected_core", &"red_infected", "Red Infected Core")
	var floor_applied: bool = alert_dir.ambient_alert_floor == 1 and alert_dir.alert_level == 1

	# Escalate to Alert 3 then complete evasion -> drops to floor (1), NEVER 0!
	alert_dir.add_heat(90.0, Vector3.ZERO, 3)
	alert_dir.complete_evasion()
	await step_physics(25)
	var held_at_floor: bool = alert_dir.alert_level == 1

	# Leaving to green_midtown (floor 0) allows alert to decay cleanly back to 0.
	if GameEventBus.instance != null:
		GameEventBus.instance.zone_entered.emit(&"green_midtown", &"green_civilian", "Green Midtown")
	for _i: int in range(60):
		await get_tree().physics_frame
		if alert_dir.alert_level == 0:
			break
	var decayed_in_green: bool = alert_dir.ambient_alert_floor == 0 and alert_dir.alert_level == 0

	assert_true(
		floor_applied and held_at_floor and decayed_in_green,
		"Wave 4: AlertDirector enforces DistrictConfig.ambient_alert_floor (red_infected_core=1) across evasion & decay, decaying to 0 in green_midtown",
		"applied=%s held=%s decayed=%s level=%d floor=%d" % [
			str(floor_applied), str(held_at_floor), str(decayed_in_green),
			alert_dir.alert_level, alert_dir.ambient_alert_floor,
		]
	)

	# 2. Unified 10Hz witness LoS shared between DisguiseStealthComponent & AlertDirector.
	var witness := MockAegisWitness.new()
	witness.position = Vector3(0.0, 0.0, -10.0)
	witness.rotation.y = PI # Facing +Z toward player
	arena.add_child(witness)

	stealth.set_witness_override(-1)
	alert_dir.set_los_override(-1)
	var scans_start: int = stealth.get_los_scan_count()
	await step_physics(60) # 1.0s at 60Hz -> ~10 scans at 10Hz (NOT 60!)
	var scans_delta: int = stealth.get_los_scan_count() - scans_start
	var ws: Dictionary = stealth.get_witness_state(false)
	var ten_hz_ok: bool = scans_delta >= 8 and scans_delta <= 14
	var front_cone_seen: bool = bool(ws.get("witnessed", false)) and alert_dir.player_in_los

	# Turn witness away (> 4.5m) -> unseen; move within 4.5m peripheral -> seen!
	witness.rotation.y = 0.0 # Facing -Z away from player
	await step_physics(8)
	var behind_unseen: bool = not bool(stealth.get_witness_state(false).get("witnessed", true)) and not alert_dir.player_in_los
	witness.position = Vector3(0.0, 0.0, -3.5) # Within 4.5m 360-deg peripheral
	await step_physics(8)
	var peripheral_seen: bool = bool(stealth.get_witness_state(false).get("witnessed", false)) and alert_dir.player_in_los

	# Layer-1 wall between witness and player blocks LoS cleanly.
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var wall_col := CollisionShape3D.new()
	var wall_box := BoxShape3D.new()
	wall_box.size = Vector3(6.0, 4.0, 0.6)
	wall_col.shape = wall_box
	wall.add_child(wall_col)
	wall.position = Vector3(0.0, 1.5, -1.8)
	arena.add_child(wall)
	await step_physics(8)
	var wall_blocked: bool = not bool(stealth.get_witness_state(false).get("witnessed", true)) and not alert_dir.player_in_los

	assert_true(
		ten_hz_ok and front_cone_seen and behind_unseen and peripheral_seen and wall_blocked,
		"Wave 4: Unified 10Hz witness LoS drives DisguiseStealthComponent & AlertDirector (135-deg/32m cone, 4.5m peripheral, Layer-1 occlusion)",
		"scans_1s=%d front=%s behind_unseen=%s periph=%s wall_blk=%s" % [
			scans_delta, str(front_cone_seen), str(behind_unseen), str(peripheral_seen), str(wall_blocked),
		]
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
	var scan_visuals_on: bool = (
		detector.scan_laser_plane != null
		and detector.scan_laser_plane.visible
		and detector.alarm_beacon != null
		and detector.alarm_beacon.visible
	)
	var groups_layers_ok: bool = (
		detector.collision_layer == 4
		and detector.is_in_group("damageable")
		and detector.is_in_group("viral_detector")
		and detector.scan_area != null
		and detector.scan_area.collision_mask == 2
	)
	assert_true(
		visual_clean and scan_visuals_on and groups_layers_ok,
		"Track 3: viral_detector.tscn has zero colliders in VisualRoot, visible ScanLaserPlane + AlarmBeacon, Layer 3 damageable body, and Layer 2 ScanArea",
		"visual_clean=%s visuals_on=%s layer=%d groups=%s" % [
			str(visual_clean), str(scan_visuals_on), detector.collision_layer, str(detector.is_in_group("damageable"))
		]
	)

	# Disguised player walks into ViralDetector -> pierces disguise and spikes Alert >= 2.
	stealth.set_witness_override(0)
	alert_dir.set_los_override(0)
	stealth.acquire_and_apply_disguise(&"aegis_trooper", &"aegis", "", true)
	detector.set_scanned_player_manual(p)
	await step_physics(16)

	var pierced_ok: bool = stealth.disguise_compromised and alert_dir.alert_level >= 2 and detector.scan_progress >= 0.99
	assert_true(
		pierced_ok,
		"Track 3: ViralDetector pierces Aegis disguise inside scan radius, blows cover, and triggers Alert >= 2",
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

	var scan_visuals_off: bool = (
		detector.scan_laser_plane != null
		and not detector.scan_laser_plane.visible
		and detector.alarm_beacon != null
		and not detector.alarm_beacon.visible
	)
	assert_true(
		detector.is_dead()
		and is_equal_approx(detector.get_health_ratio(), 0.0)
		and not detector.scan_area.monitoring
		and scan_visuals_off
		and destroyed_events == [&"viral_detector_test_01"]
		and ep_after == ep_before + detector.ep_reward,
		"Track 3: Destroying ViralDetector disables scanner + ScanLaserPlane/AlarmBeacon visuals, awards EP, and emits landmark_destroyed",
		"dead=%s monitoring=%s visuals_off=%s events=%s ep=%d->%d" % [
			str(detector.is_dead()),
			str(detector.scan_area.monitoring),
			str(scan_visuals_off),
			str(destroyed_events),
			ep_before,
			ep_after,
		]
	)

	await _cleanup_arena(ctx)
