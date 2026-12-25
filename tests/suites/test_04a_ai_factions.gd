extends TestSuiteBase

## Track 4A Headless Test Suite: AI Factions, Remodeled 53-Bone Rigs, Hostility Matrix,
## Cross-Faction Ballistic/Melee Warfare, Hunter Roar/Pounce, Armor Mitigation & Consume Flow.

const ENTITY_SCENES: Dictionary = {
	"civilian": "res://scenes/entities/civilian.tscn",
	"blackwatch_trooper": "res://scenes/entities/blackwatch_trooper.tscn",
	"blackwatch_heavy": "res://scenes/entities/blackwatch_heavy.tscn",
	"blackwatch_commander": "res://scenes/entities/blackwatch_commander.tscn",
	"walker_civilian": "res://scenes/entities/walker_civilian.tscn",
	"walker_hazmat": "res://scenes/entities/walker_hazmat.tscn",
	"hunter_brawler": "res://scenes/entities/hunter_brawler.tscn",
}


func suite_name() -> String:
	return "ai_factions"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	await _test_all_entity_scenes_layers_rigs_and_isolation()
	_test_faction_hostility_matrix_and_disguise()
	await _test_blackwatch_vs_infected_crossfire_and_civilian_flee()
	await _test_hunter_roar_pounce_and_melee_damage()
	await _test_armor_consume_vulnerability_and_death_contracts()

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _make_arena() -> Node3D:
	var arena := Node3D.new()
	arena.name = "AiTestArena"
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
	arena.add_child(floor_body)
	add_child(arena)
	return arena


func _spawn_entity(arena: Node3D, key: String, pos: Vector3, yaw: float = 0.0) -> AiActor:
	var path: String = str(ENTITY_SCENES[key])
	var res: Resource = ResourceLoader.load(path)
	var packed: PackedScene = res as PackedScene
	if packed == null:
		return null
	var actor: AiActor = packed.instantiate() as AiActor
	if actor == null:
		return null
	actor.position = pos
	arena.add_child(actor)
	if actor.body_pivot != null:
		actor.body_pivot.rotation.y = yaw
	return actor


func _test_all_entity_scenes_layers_rigs_and_isolation() -> void:
	var arena: Node3D = _make_arena()
	var player_state_events: Array[String] = []
	var on_pstate: Callable = func(prev: StringName, curr: StringName) -> void:
		player_state_events.append("%s->%s" % [String(prev), String(curr)])
	if GameEventBus.instance != null:
		GameEventBus.instance.player_state_changed.connect(on_pstate)

	var all_loaded: bool = true
	var all_layers_ok: bool = true
	var all_visuals_clean: bool = true
	var all_rigs_ok: bool = true
	var all_rifles_ok: bool = true
	var detail_err: String = ""

	var idx: int = 0
	for key: String in ENTITY_SCENES.keys():
		var actor: AiActor = _spawn_entity(arena, key, Vector3(float(idx) * 4.0, 0.05, 0.0))
		idx += 1
		if actor == null:
			all_loaded = false
			detail_err += "null:%s " % key
			continue

		var layer_ok: bool = (
			actor.collision_layer == 4
			and actor.collision_mask == 1
			and actor.melee_hitbox != null
			and actor.melee_hitbox.collision_layer == 16
			and actor.melee_hitbox.collision_mask == 6
			and not actor.melee_hitbox.monitoring
			and actor.state_machine != null
			and not actor.state_machine.broadcast_player_state
			and actor.is_in_group("damageable")
			and actor.is_in_group("ai_actor")
			and actor.is_in_group("consumable")
		)
		if not layer_ok:
			all_layers_ok = false
			detail_err += "layers:%s " % key

		if actor.model_slot == null or subtree_has_collider(actor.model_slot):
			all_visuals_clean = false
			detail_err += "vis_col:%s " % key

		var skel: Skeleton3D = find_first_by_type(actor.model_slot, Skeleton3D) as Skeleton3D
		var ap: AnimationPlayer = find_first_by_type(actor.model_slot, AnimationPlayer) as AnimationPlayer
		var has_proto_clips: bool = (
			ap != null
			and ap.has_animation(&"Idle")
			and ap.has_animation(&"Hunter_Roar")
			and ap.has_animation(&"Hunter_Pounce")
			and ap.has_animation(&"Walker_Shamble")
		)
		if skel == null or skel.get_bone_count() < 50 or not has_proto_clips:
			all_rigs_ok = false
			detail_err += "rig:%s(bones=%d,ap=%s) " % [key, skel.get_bone_count() if skel != null else 0, str(has_proto_clips)]

		if key.begins_with("blackwatch"):
			var rifle_attach: BoneAttachment3D = find_first_by_type(actor.model_slot, BoneAttachment3D) as BoneAttachment3D
			var rifle_node: Node = rifle_attach.get_node_or_null("RifleScaleComp/BlackwatchRifle") if rifle_attach != null else null
			if rifle_attach == null or rifle_attach.bone_name != "DEF-hand.R" or rifle_node == null or subtree_has_collider(rifle_attach):
				all_rifles_ok = false
				detail_err += "rifle:%s " % key

		# Trigger a state transition to verify zero EventBus.player_state_changed emissions.
		actor.state_machine.transition_to(&"AiChaseState")

	await step_physics(4)

	if GameEventBus.instance != null and GameEventBus.instance.player_state_changed.is_connected(on_pstate):
		GameEventBus.instance.player_state_changed.disconnect(on_pstate)

	assert_true(all_loaded, "Track 4A: All 7 AI entity .tscn scenes load and instantiate cleanly", detail_err)
	assert_true(all_layers_ok, "Track 4A: All 7 AI actors enforce Layer 3 Enemy, Layer 5 MeleeHitbox, groups, and broadcast_player_state=false", detail_err)
	assert_true(all_visuals_clean, "Track 4A: All 7 AI ModelSlot visual subtrees contain zero colliders", detail_err)
	assert_true(all_rigs_ok, "Track 4A: All 7 AI characters mount 53-bone DEF-* Skeleton3D with UAL + prototype_actions.glb clips", detail_err)
	assert_true(all_rifles_ok, "Track 4A: Blackwatch units attach blackwatch_rifle.glb onto DEF-hand.R with zero colliders", detail_err)
	assert_true(
		player_state_events.is_empty(),
		"Track 4A: AI StateMachine transitions NEVER emit EventBus.player_state_changed",
		"events=%s" % str(player_state_events)
	)

	arena.queue_free()
	await get_tree().process_frame


func _test_faction_hostility_matrix_and_disguise() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	assert_true(gs != null, "Track 4A: GameState available for faction disguise checks")
	if gs == null:
		return

	var bw_vs_inf: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_BLACKWATCH, FactionComponent.FACTION_INFECTED)
	var inf_vs_bw: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_INFECTED, FactionComponent.FACTION_BLACKWATCH)
	var inf_vs_civ: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_INFECTED, FactionComponent.FACTION_CIVILIAN)
	var inf_vs_player: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_INFECTED, FactionComponent.FACTION_PLAYER)
	var civ_vs_inf: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_CIVILIAN, FactionComponent.FACTION_INFECTED)
	assert_true(
		bw_vs_inf and inf_vs_bw and inf_vs_civ and inf_vs_player and not civ_vs_inf,
		"Track 4A: Faction matrix enforces Blackwatch<->Infected mutual hostility, Infected->Civ/Player, non-hostile Civilians"
	)

	# Disguised as Blackwatch at alert 0 -> NOT hostile!
	gs.reset_to_defaults()
	gs.set_disguise(&"blackwatch_trooper")
	gs.set_stealth_state(&"clear", 0.0)
	gs.set_alert_level(0)
	var bw_disguise_safe: bool = not FactionComponent.are_factions_hostile(FactionComponent.FACTION_BLACKWATCH, FactionComponent.FACTION_PLAYER)

	# Blow cover (compromised) -> Blackwatch turns HOSTILE!
	gs.set_stealth_state(&"compromised", 1.0)
	var bw_compromised_hostile: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_BLACKWATCH, FactionComponent.FACTION_PLAYER)

	# Undisguised Alex at alert 0 -> Blackwatch turns HOSTILE!
	gs.reset_to_defaults()
	var bw_undisguised_hostile: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_BLACKWATCH, FactionComponent.FACTION_PLAYER)

	# Civilian disguise calm at alert 0 -> safe; active claws or alert >= 2 -> hostile!
	gs.reset_to_defaults()
	gs.set_disguise(&"civilian")
	gs.set_alert_level(0)
	var civ_calm_safe: bool = not FactionComponent.are_factions_hostile(FactionComponent.FACTION_BLACKWATCH, FactionComponent.FACTION_PLAYER)
	gs.set_active_power(&"offensive", &"claws")
	var civ_claws_hostile: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_BLACKWATCH, FactionComponent.FACTION_PLAYER)

	gs.reset_to_defaults()
	assert_true(
		bw_disguise_safe and bw_compromised_hostile and bw_undisguised_hostile and civ_calm_safe and civ_claws_hostile,
		"Track 4A: Blackwatch honors Blackwatch/Civilian Disguise at low alert and turns hostile when undisguised/compromised/morphed",
		"bw_safe=%s comp=%s und=%s civ_safe=%s civ_claws=%s" % [
			str(bw_disguise_safe),
			str(bw_compromised_hostile),
			str(bw_undisguised_hostile),
			str(civ_calm_safe),
			str(civ_claws_hostile),
		]
	)


func _test_blackwatch_vs_infected_crossfire_and_civilian_flee() -> void:
	var arena: Node3D = _make_arena()
	var skirmish_events: Array[Dictionary] = []
	var on_skirmish: Callable = func(pos: Vector3, a: StringName, b: StringName) -> void:
		skirmish_events.append({"pos": pos, "a": a, "b": b})
	if GameEventBus.instance != null:
		GameEventBus.instance.faction_skirmish_started.connect(on_skirmish)

	# Trooper at z=+6 facing -Z; Walker at z=-4 facing +Z (10m apart, head-on Blackwatch vs Infected firefight).
	var trooper: AiActor = _spawn_entity(arena, "blackwatch_trooper", Vector3(0.0, 0.05, 6.0), 0.0)
	var walker: AiActor = _spawn_entity(arena, "walker_civilian", Vector3(0.0, 0.05, -4.0), PI)
	# Bystander Civilian at x=12, z=-4 (further from Walker than Trooper, inside Civilian panic radius) panics and flees!
	var civ: AiActor = _spawn_entity(arena, "civilian", Vector3(12.0, 0.05, -4.0), 0.0)

	var walker_start_hp: float = walker.current_hp
	var civ_start_pos: Vector3 = civ.global_position
	var civ_start_dist: float = civ_start_pos.distance_to(walker.global_position)

	await step_physics(2)
	trooper.perception.force_scan()
	walker.perception.force_scan()
	civ.perception.force_scan()

	var saw_ranged_state: bool = false
	var saw_layer5_proj: bool = false
	var saw_civ_flee: bool = false
	for _i: int in range(60):
		await get_tree().physics_frame
		if trooper.state_machine.get_current_state_name() == &"AiRangedState":
			saw_ranged_state = true
		if civ.state_machine.get_current_state_name() == &"AiFleeState":
			saw_civ_flee = true
		for child: Node in arena.get_children():
			if child is AiProjectile:
				var p: AiProjectile = child as AiProjectile
				if p.collision_layer == 16 and p.collision_mask == 7:
					saw_layer5_proj = true

	var walker_took_fire: bool = walker.current_hp < walker_start_hp or walker.is_dead()
	var civ_end_dist: float = civ.global_position.distance_to(walker.global_position)
	var civ_displacement: float = civ.global_position.distance_to(civ_start_pos)

	if GameEventBus.instance != null and GameEventBus.instance.faction_skirmish_started.is_connected(on_skirmish):
		GameEventBus.instance.faction_skirmish_started.disconnect(on_skirmish)

	assert_true(
		saw_ranged_state and saw_layer5_proj and walker_took_fire and skirmish_events.size() >= 1,
		"Track 4A: Blackwatch Trooper spots Infected Walker, fires Layer 5 AiProjectile (mask 1|2|4), deals damage, and signals skirmish",
		"ranged=%s proj=%s hp=%.1f/%.1f skirmish=%d" % [
			str(saw_ranged_state),
			str(saw_layer5_proj),
			walker.current_hp,
			walker_start_hp,
			skirmish_events.size(),
		]
	)
	assert_true(
		saw_civ_flee and civ_end_dist > civ_start_dist + 2.5 and civ_displacement > 2.5,
		"Track 4A: Civilian panics into AiFleeState near Infected/combat and sprints away from threat",
		"flee=%s dist=%.2f->%.2f disp=%.2f" % [str(saw_civ_flee), civ_start_dist, civ_end_dist, civ_displacement]
	)

	arena.queue_free()
	await get_tree().process_frame


func _test_hunter_roar_pounce_and_melee_damage() -> void:
	var arena: Node3D = _make_arena()
	# Hunter at z=+9 facing -Z; Heavy Trooper at z=0 (9m away -> inside Hunter leap_range=14m).
	var hunter: AiActor = _spawn_entity(arena, "hunter_brawler", Vector3(0.0, 0.05, 9.0), 0.0)
	var target: AiActor = _spawn_entity(arena, "blackwatch_heavy", Vector3(0.0, 0.05, 0.0), PI)
	# Keep target stationary so Hunter leap connects deterministically.
	target.state_machine.transition_to(&"AiConsumeVulnerableState", {"grappled": true})
	var start_hp: float = target.current_hp

	await step_physics(2)
	hunter.perception.force_scan()

	var saw_roar: bool = false
	var saw_melee: bool = false
	for _i: int in range(95):
		await get_tree().physics_frame
		if hunter.has_roared:
			saw_roar = true
		if hunter.state_machine.get_current_state_name() == &"AiMeleeState":
			saw_melee = true
		if target.current_hp < start_hp:
			break

	var dealt_damage: bool = target.current_hp < start_hp or target.is_dead()
	assert_true(
		saw_roar and saw_melee and dealt_damage,
		"Track 4A: Hunter performs Hunter_Roar + leaping Hunter_Pounce melee and deals Layer 5 damage",
		"roar=%s melee=%s hp=%.1f/%.1f" % [str(saw_roar), str(saw_melee), target.current_hp, start_hp]
	)

	arena.queue_free()
	await get_tree().process_frame


func _test_armor_consume_vulnerability_and_death_contracts() -> void:
	var arena: Node3D = _make_arena()

	# 1. Armor mitigation vs armor_pierce on Blackwatch Heavy.
	var heavy_a: AiActor = _spawn_entity(arena, "blackwatch_heavy", Vector3(-6.0, 0.05, 0.0))
	var heavy_b: AiActor = _spawn_entity(arena, "blackwatch_heavy", Vector3(6.0, 0.05, 0.0))
	heavy_a.apply_damage(DamageInfo.create(50.0, null, FactionComponent.FACTION_PLAYER, Vector3.ZERO, Vector3.ZERO, &"blunt", 0.0))
	heavy_b.apply_damage(DamageInfo.create(50.0, null, FactionComponent.FACTION_PLAYER, Vector3.ZERO, Vector3.ZERO, &"slash", 1.0))
	var dmg_no_pierce: float = heavy_a.stats.max_hp - heavy_a.current_hp
	var dmg_full_pierce: float = heavy_b.stats.max_hp - heavy_b.current_hp
	assert_true(
		dmg_full_pierce > dmg_no_pierce + 10.0,
		"Track 4A: Armored Blackwatch Heavy mitigates non-piercing damage and takes full damage from armor_pierce=1.0",
		"no_pierce=%.1f full_pierce=%.1f" % [dmg_no_pierce, dmg_full_pierce]
	)

	# 2. Hunter starts NOT consumable at 100% HP, enters AiConsumeVulnerableState <= 30% HP and becomes consumable!
	var hunter: AiActor = _spawn_entity(arena, "hunter_brawler", Vector3(0.0, 0.05, 6.0))
	var full_hp_consumable: bool = hunter.can_be_consumed()
	hunter.apply_damage(DamageInfo.create(320.0, null, FactionComponent.FACTION_PLAYER, Vector3.ZERO, Vector3.ZERO, &"slash", 1.0))
	var low_hp_state: StringName = hunter.state_machine.get_current_state_name()
	var low_hp_consumable: bool = hunter.can_be_consumed()
	assert_true(
		not full_hp_consumable and low_hp_state == &"AiConsumeVulnerableState" and low_hp_consumable,
		"Track 4A: Hunter is non-consumable at full HP, enters AiConsumeVulnerableState <= 30% HP, and becomes consumable",
		"full=%s state=%s low=%s ratio=%.2f" % [str(full_hp_consumable), String(low_hp_state), str(low_hp_consumable), hunter.get_health_ratio()]
	)

	# 3. Blackwatch Commander HVT duck-typed Consume flow + Web node ID.
	var cmd: AiActor = _spawn_entity(arena, "blackwatch_commander", Vector3(0.0, 0.05, -6.0))
	cmd.web_node_id = &"web_commander_alpha"
	var cmd_can_consume: bool = cmd.can_be_consumed()
	var cdata: Dictionary = cmd.get_consume_data()
	var has_all_keys: bool = (
		cdata.has("display_name")
		and cdata.has("faction")
		and cdata.has("disguise_id")
		and cdata.has("model_path")
		and cdata.has("heal_amount")
		and cdata.has("ep_reward")
		and cdata.has("web_node_id")
		and cdata.has("is_commander")
		and bool(cdata["is_commander"])
		and cdata["web_node_id"] == &"web_commander_alpha"
		and cdata["disguise_id"] == &"blackwatch_commander"
		and not String(cdata["model_path"]).is_empty()
	)
	var consumer_proxy := Node3D.new()
	consumer_proxy.position = cmd.position + Vector3(0.0, 0.0, -1.0)
	arena.add_child(consumer_proxy)
	cmd.begin_consume_grapple(consumer_proxy)
	var grappled_locked: bool = not cmd.can_be_consumed() and cmd.state_machine.get_current_state_name() == &"AiConsumeVulnerableState"
	cmd.finish_consumed()
	var consumed_dead: bool = cmd.is_dead() and not cmd.is_in_group("consumable")
	assert_true(
		cmd_can_consume and has_all_keys and grappled_locked and consumed_dead,
		"Track 4A: Blackwatch Commander exposes full Consume/Web HVT data and executes grapple -> finish_consumed cleanly",
		"can=%s keys=%s grap=%s dead=%s" % [str(cmd_can_consume), str(has_all_keys), str(grappled_locked), str(consumed_dead)]
	)

	# 4. Killing Walker Hazmat emits EventBus.entity_killed with exact EP reward.
	var kill_events: Array[Dictionary] = []
	var on_killed: Callable = func(ent: Node, _killer: Node, arch: StringName, ep: int, _pos: Vector3) -> void:
		kill_events.append({"ent": ent, "arch": arch, "ep": ep})
	if GameEventBus.instance != null:
		GameEventBus.instance.entity_killed.connect(on_killed)

	var hazmat: AiActor = _spawn_entity(arena, "walker_hazmat", Vector3(10.0, 0.05, 0.0))
	hazmat.apply_damage(DamageInfo.create(500.0, null, FactionComponent.FACTION_PLAYER, Vector3.ZERO, Vector3.ZERO, &"slash", 1.0))

	if GameEventBus.instance != null and GameEventBus.instance.entity_killed.is_connected(on_killed):
		GameEventBus.instance.entity_killed.disconnect(on_killed)

	var kill_ok: bool = (
		hazmat.is_dead()
		and kill_events.size() == 1
		and kill_events[0]["arch"] == &"walker_hazmat"
		and int(kill_events[0]["ep"]) == 180
	)
	assert_true(
		kill_ok,
		"Track 4A: Lethal damage marks AiActor dead and emits EventBus.entity_killed with exact archetype and EP reward",
		"dead=%s events=%s" % [str(hazmat.is_dead()), str(kill_events)]
	)

	arena.queue_free()
	await get_tree().process_frame
