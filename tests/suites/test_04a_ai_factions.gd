extends TestSuiteBase

## Track 4A Headless Test Suite: AI Factions, Remodeled 53-Bone Rigs, Hostility Matrix,
## Cross-Faction Ballistic/Melee Warfare, Hunter Roar/Pounce, Armor Mitigation & Consume Flow.

const ENTITY_SCENES: Dictionary = {
	"civilian": "res://scenes/entities/civilian.tscn",
	"aegis_trooper": "res://scenes/entities/aegis_trooper.tscn",
	"aegis_heavy": "res://scenes/entities/aegis_heavy.tscn",
	"aegis_commander": "res://scenes/entities/aegis_commander.tscn",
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
	await _test_aegis_vs_infected_crossfire_and_civilian_flee()
	await _test_hunter_roar_pounce_and_melee_damage()
	await _test_armor_consume_vulnerability_and_death_contracts()
	await _test_ragdoll_helper_rigify_mixamo_sleep_and_mock_safety()
	await _test_ai_actor_heavy_knockback_death_ragdoll_and_non_blocking()
	await _test_manhattan_navmesh_and_corner_navigation()
	await _test_hunter_wall_climb_to_12m_rooftop()
	await _test_cancel_consume_grapple_unfreezes_npc()
	await _test_patsy_flips_military_hostility_and_search_investigation()
	await _test_commander_tactical_aura_boosts_fire_rate()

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

		if key.begins_with("aegis"):
			var rifle_attach: BoneAttachment3D = find_first_by_type(actor.model_slot, BoneAttachment3D) as BoneAttachment3D
			var rifle_node: Node = rifle_attach.get_node_or_null("RifleScaleComp/AegisRifle") if rifle_attach != null else null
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
	assert_true(all_rigs_ok, "Track 4A: All 7 AI characters mount 53-bone DEF-* Skeleton3D with UAL + zero_actions.glb clips", detail_err)
	assert_true(all_rifles_ok, "Track 4A: Aegis units attach aegis_rifle.glb onto DEF-hand.R with zero colliders", detail_err)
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

	var bw_vs_inf: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_AEGIS, FactionComponent.FACTION_INFECTED)
	var inf_vs_bw: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_INFECTED, FactionComponent.FACTION_AEGIS)
	var inf_vs_civ: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_INFECTED, FactionComponent.FACTION_CIVILIAN)
	var inf_vs_player: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_INFECTED, FactionComponent.FACTION_PLAYER)
	var civ_vs_inf: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_CIVILIAN, FactionComponent.FACTION_INFECTED)
	assert_true(
		bw_vs_inf and inf_vs_bw and inf_vs_civ and inf_vs_player and not civ_vs_inf,
		"Track 4A: Faction matrix enforces Aegis<->Infected mutual hostility, Infected->Civ/Player, non-hostile Civilians"
	)

	# Disguised as Aegis at alert 0 -> NOT hostile!
	gs.reset_to_defaults()
	gs.set_disguise(&"aegis_trooper")
	gs.set_stealth_state(&"clear", 0.0)
	gs.set_alert_level(0)
	var bw_disguise_safe: bool = not FactionComponent.are_factions_hostile(FactionComponent.FACTION_AEGIS, FactionComponent.FACTION_PLAYER)

	# Blow cover (compromised) -> Aegis turns HOSTILE!
	gs.set_stealth_state(&"compromised", 1.0)
	var bw_compromised_hostile: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_AEGIS, FactionComponent.FACTION_PLAYER)

	# Undisguised Alex at alert 0 -> Aegis turns HOSTILE!
	gs.reset_to_defaults()
	var bw_undisguised_hostile: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_AEGIS, FactionComponent.FACTION_PLAYER)

	# Civilian disguise calm at alert 0 -> safe; active claws or alert >= 2 -> hostile!
	gs.reset_to_defaults()
	gs.set_disguise(&"civilian")
	gs.set_alert_level(0)
	var civ_calm_safe: bool = not FactionComponent.are_factions_hostile(FactionComponent.FACTION_AEGIS, FactionComponent.FACTION_PLAYER)
	gs.set_active_power(&"offensive", &"claws")
	var civ_claws_hostile: bool = FactionComponent.are_factions_hostile(FactionComponent.FACTION_AEGIS, FactionComponent.FACTION_PLAYER)

	gs.reset_to_defaults()
	assert_true(
		bw_disguise_safe and bw_compromised_hostile and bw_undisguised_hostile and civ_calm_safe and civ_claws_hostile,
		"Track 4A: Aegis honors Aegis/Civilian Disguise at low alert and turns hostile when undisguised/compromised/morphed",
		"bw_safe=%s comp=%s und=%s civ_safe=%s civ_claws=%s" % [
			str(bw_disguise_safe),
			str(bw_compromised_hostile),
			str(bw_undisguised_hostile),
			str(civ_calm_safe),
			str(civ_claws_hostile),
		]
	)


func _test_aegis_vs_infected_crossfire_and_civilian_flee() -> void:
	var arena: Node3D = _make_arena()
	var skirmish_events: Array[Dictionary] = []
	var on_skirmish: Callable = func(pos: Vector3, a: StringName, b: StringName) -> void:
		skirmish_events.append({"pos": pos, "a": a, "b": b})
	if GameEventBus.instance != null:
		GameEventBus.instance.faction_skirmish_started.connect(on_skirmish)

	# Trooper at z=+6 facing -Z; Walker at z=-4 facing +Z (10m apart, head-on Aegis vs Infected firefight).
	var trooper: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(0.0, 0.05, 6.0), 0.0)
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
		"Track 4A: Aegis Trooper spots Infected Walker, fires Layer 5 AiProjectile (mask 1|2|4), deals damage, and signals skirmish",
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
	var target: AiActor = _spawn_entity(arena, "aegis_heavy", Vector3(0.0, 0.05, 0.0), PI)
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

	# 1. Armor mitigation vs armor_pierce on Aegis Heavy.
	var heavy_a: AiActor = _spawn_entity(arena, "aegis_heavy", Vector3(-6.0, 0.05, 0.0))
	var heavy_b: AiActor = _spawn_entity(arena, "aegis_heavy", Vector3(6.0, 0.05, 0.0))
	heavy_a.apply_damage(DamageInfo.create(50.0, null, FactionComponent.FACTION_PLAYER, Vector3.ZERO, Vector3.ZERO, &"blunt", 0.0))
	heavy_b.apply_damage(DamageInfo.create(50.0, null, FactionComponent.FACTION_PLAYER, Vector3.ZERO, Vector3.ZERO, &"slash", 1.0))
	var dmg_no_pierce: float = heavy_a.stats.max_hp - heavy_a.current_hp
	var dmg_full_pierce: float = heavy_b.stats.max_hp - heavy_b.current_hp
	assert_true(
		dmg_full_pierce > dmg_no_pierce + 10.0,
		"Track 4A: Armored Aegis Heavy mitigates non-piercing damage and takes full damage from armor_pierce=1.0",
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

	# 3. Aegis Commander HVT duck-typed Consume flow + Web node ID.
	var cmd: AiActor = _spawn_entity(arena, "aegis_commander", Vector3(0.0, 0.05, -6.0))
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
		and cdata["disguise_id"] == &"aegis_commander"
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
		"Track 4A: Aegis Commander exposes full Consume/Web HVT data and executes grapple -> finish_consumed cleanly",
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


func _test_ragdoll_helper_rigify_mixamo_sleep_and_mock_safety() -> void:
	var arena: Node3D = _make_arena()

	# 1. Real DEF-* NPC skeletons (aegis_trooper + walker_civilian).
	var trooper: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(-3.0, 0.05, 0.0))
	var walker: AiActor = _spawn_entity(arena, "walker_civilian", Vector3(3.0, 0.05, 0.0))
	await step_physics(2)

	var trooper_skel: Skeleton3D = find_first_by_type(trooper.model_slot, Skeleton3D) as Skeleton3D
	var trooper_ap: AnimationPlayer = find_first_by_type(trooper.model_slot, AnimationPlayer) as AnimationPlayer
	var walker_skel: Skeleton3D = find_first_by_type(walker.model_slot, Skeleton3D) as Skeleton3D

	var t_sim: PhysicalBoneSimulator3D = RagdollHelper.trigger_ragdoll(trooper_skel, Vector3(0.0, 4.0, -14.0), 0.25)
	var w_sim: PhysicalBoneSimulator3D = RagdollHelper.trigger_ragdoll(walker_skel, Vector3(2.0, 3.5, -12.0), 0.25)

	var t_bones: Array[PhysicalBone3D] = RagdollHelper.get_physical_bones(t_sim)
	var w_bones: Array[PhysicalBone3D] = RagdollHelper.get_physical_bones(w_sim)
	var t_hips_start: Vector3 = t_bones[0].global_position if not t_bones.is_empty() else Vector3.ZERO

	var layers_and_shapes_ok: bool = true
	for pb: PhysicalBone3D in t_bones:
		var col: CollisionShape3D = find_first_by_type(pb, CollisionShape3D) as CollisionShape3D
		if (
			pb.get_bone_id() < 0
			or pb.collision_layer != RagdollHelper.LAYER_RAGDOLL_DEBRIS
			or pb.collision_mask != RagdollHelper.MASK_WORLD_ONLY
			or col == null
			or not (col.shape is CapsuleShape3D)
		):
			layers_and_shapes_ok = false
			break

	var anim_stopped: bool = trooper_ap == null or not trooper_ap.is_playing()
	var started_ok: bool = (
		t_sim != null
		and w_sim != null
		and t_sim.is_simulating_physics()
		and w_sim.is_simulating_physics()
		and t_bones.size() >= 6 and t_bones.size() <= 8
		and w_bones.size() >= 6 and w_bones.size() <= 8
		and layers_and_shapes_ok
		and anim_stopped
	)

	await step_physics(8)
	var t_hips_mid: Vector3 = t_bones[0].global_position if not t_bones.is_empty() else Vector3.ZERO
	var moved_under_impulse: bool = t_hips_mid.distance_to(t_hips_start) > 0.35

	# Advance past sleep_after_sec = 0.25s (total 26 frames ~= 0.43s) to verify clean auto-sleep/freeze.
	await step_physics(18)
	var all_collisions_cleared: bool = true
	for pb: PhysicalBone3D in t_bones:
		if pb.collision_layer != 0 or pb.collision_mask != 0:
			all_collisions_cleared = false
			break
	var slept_cleanly: bool = (
		t_sim != null
		and not t_sim.is_simulating_physics()
		and not t_sim.active
		and w_sim != null
		and not w_sim.is_simulating_physics()
		and not w_sim.active
		and all_collisions_cleared
	)

	assert_true(
		started_ok and moved_under_impulse and slept_cleanly,
		"Wave 2 Ragdoll: RagdollHelper builds 6-8 PhysicalBone3D capsules on DEF-* trooper/walker, simulates with Layer 1 mask only, tumbles, and sleeps cleanly",
		"started=%s t_bones=%d w_bones=%d layers=%s anim_stop=%s moved=%.2fm slept=%s" % [
			str(started_ok),
			t_bones.size(),
			w_bones.size(),
			str(layers_and_shapes_ok),
			str(anim_stopped),
			t_hips_mid.distance_to(t_hips_start),
			str(slept_cleanly),
		]
	)

	# 2. Mixamo mixamorig_* (Godot-imported from mixamorig:*) skeleton + AnimationTree stop verification.
	var mixamo_rig := Node3D.new()
	mixamo_rig.name = "CharacterRig"
	mixamo_rig.position = Vector3(8.0, 0.05, 0.0)
	arena.add_child(mixamo_rig)

	var mix_skel := Skeleton3D.new()
	mix_skel.name = "MixamoSkeleton"
	mix_skel.scale = Vector3(0.01, 0.01, 0.01)
	mixamo_rig.add_child(mix_skel)
	var mix_bone_defs: Array[Dictionary] = [
		{"name": "mixamorig_Hips", "parent": -1, "pos": Vector3(0.0, 92.0, 0.0)},
		{"name": "mixamorig_Spine2", "parent": 0, "pos": Vector3(0.0, 122.0, 0.0)},
		{"name": "mixamorig_Head", "parent": 1, "pos": Vector3(0.0, 158.0, 0.0)},
		{"name": "mixamorig_LeftArm", "parent": 1, "pos": Vector3(18.0, 142.0, 0.0)},
		{"name": "mixamorig_RightArm", "parent": 1, "pos": Vector3(-18.0, 142.0, 0.0)},
		{"name": "mixamorig_LeftUpLeg", "parent": 0, "pos": Vector3(9.0, 90.0, 0.0)},
		{"name": "mixamorig_RightUpLeg", "parent": 0, "pos": Vector3(-9.0, 90.0, 0.0)},
	]
	for bdef: Dictionary in mix_bone_defs:
		var bidx: int = mix_skel.add_bone(str(bdef["name"]))
		var pidx: int = int(bdef["parent"])
		if pidx >= 0:
			mix_skel.set_bone_parent(bidx, pidx)
		var bpos: Vector3 = bdef["pos"] as Vector3
		var parent_pos: Vector3 = (mix_bone_defs[pidx]["pos"] as Vector3) if pidx >= 0 else Vector3.ZERO
		mix_skel.set_bone_rest(bidx, Transform3D(Basis.IDENTITY, bpos - parent_pos))
	mix_skel.reset_bone_poses()

	var mix_tree := AnimationTree.new()
	mix_tree.name = "AnimationTree"
	mix_tree.active = true
	mixamo_rig.add_child(mix_tree)

	var mix_sim: PhysicalBoneSimulator3D = RagdollHelper.trigger_ragdoll(mix_skel, Vector3(0.0, 3.0, -10.0), 0.25)
	var mix_bones: Array[PhysicalBone3D] = RagdollHelper.get_physical_bones(mix_sim)
	var mix_ok: bool = (
		mix_sim != null
		and mix_sim.is_simulating_physics()
		and mix_bones.size() == 7
		and not mix_tree.active
	)

	# 3. Graceful no-op on null, empty, and non-humanoid mock rigs (zero errors/leaks).
	var null_res: PhysicalBoneSimulator3D = RagdollHelper.trigger_ragdoll(null, Vector3.FORWARD)
	var mock_skel := Skeleton3D.new()
	mock_skel.add_bone("root")
	mock_skel.add_bone("turret_barrel")
	arena.add_child(mock_skel)
	var mock_res: PhysicalBoneSimulator3D = RagdollHelper.trigger_ragdoll(mock_skel, Vector3.FORWARD)
	var noop_ok: bool = null_res == null and mock_res == null and mock_skel.get_child_count() == 0

	assert_true(
		mix_ok and noop_ok,
		"Wave 2 Ragdoll: Supports Mixamo mixamorig:* rigs (stopping AnimationTree) and safely no-ops on null/mock rigs",
		"mix_ok=%s mix_bones=%d tree_active=%s noop_ok=%s" % [str(mix_ok), mix_bones.size(), str(mix_tree.active), str(noop_ok)]
	)

	arena.queue_free()
	await get_tree().process_frame


func _test_ai_actor_heavy_knockback_death_ragdoll_and_non_blocking() -> void:
	var arena: Node3D = _make_arena()

	# 1. Consumed victim must NOT trigger ragdoll.
	var consumed_walker: AiActor = _spawn_entity(arena, "walker_civilian", Vector3(-6.0, 0.05, 0.0))
	await step_physics(2)
	consumed_walker.finish_consumed()
	var consumed_no_ragdoll: bool = not consumed_walker.is_ragdolling()

	# 2. Heavy knockback combat kill triggers ragdoll cleanly on AiActor.
	var trooper: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(0.0, 0.05, 0.0))
	trooper.ragdoll_sleep_delay = 0.25
	trooper.death_cleanup_delay = 0.55
	await step_physics(2)

	trooper.apply_damage(
		DamageInfo.create(
			500.0,
			null,
			FactionComponent.FACTION_PLAYER,
			Vector3(0.0, 1.0, 0.0),
			Vector3(0.0, 4.0, -15.0),
			&"blunt",
			1.0
		)
	)

	var sim: PhysicalBoneSimulator3D = trooper.get_ragdoll_simulator()
	var ragdoll_started: bool = trooper.is_ragdolling() and sim != null and sim.is_simulating_physics()
	var bones: Array[PhysicalBone3D] = RagdollHelper.get_physical_bones(sim)
	var non_blocking_masks: bool = (
		trooper.collision_layer == 0
		and trooper.collision_mask == 0
		and bones.size() >= 6 and bones.size() <= 8
	)
	for pb: PhysicalBone3D in bones:
		if pb.collision_mask != RagdollHelper.MASK_WORLD_ONLY or (pb.collision_layer & 1) != 0:
			non_blocking_masks = false
			break

	# 3. Verify a Layer 2 Player CharacterBody3D (mask=1 World) moves freely through the ragdolling corpse.
	var player_probe := CharacterBody3D.new()
	player_probe.name = "Layer2PlayerProbe"
	player_probe.collision_layer = 2
	player_probe.collision_mask = 1
	player_probe.position = Vector3(0.0, 0.9, 1.2)
	var pcol := CollisionShape3D.new()
	var pcap := CapsuleShape3D.new()
	pcap.radius = 0.35
	pcap.height = 1.7
	pcol.shape = pcap
	player_probe.add_child(pcol)
	arena.add_child(player_probe)

	var blocked_by_ragdoll: bool = false
	for _i: int in range(10):
		player_probe.velocity = Vector3(0.0, 0.0, -10.0)
		player_probe.move_and_slide()
		for ci: int in range(player_probe.get_slide_collision_count()):
			var col_obj: Object = player_probe.get_slide_collision(ci).get_collider()
			if col_obj is PhysicalBone3D or col_obj is AiActor:
				blocked_by_ragdoll = true
		await get_tree().physics_frame

	var player_passed_through: bool = not blocked_by_ragdoll and player_probe.position.z < -0.1

	# 4. Step past death_cleanup_delay (0.55s ~= 33 frames; we already stepped 10, step 30 more) -> queued for free.
	await step_physics(30)
	await get_tree().process_frame
	var cleaned_up: bool = not is_instance_valid(trooper) or trooper.is_queued_for_deletion()

	assert_true(
		consumed_no_ragdoll and ragdoll_started and non_blocking_masks and player_passed_through and cleaned_up,
		"Wave 2 Ragdoll: Lethal knockback triggers AiActor ragdoll without blocking Layer 2 Player, skips ragdoll on consume, and cleans up cleanly",
		"consumed_no_rag=%s started=%s masks=%s pass_through=%s probe_z=%.2f cleaned=%s" % [
			str(consumed_no_ragdoll),
			str(ragdoll_started),
			str(non_blocking_masks),
			str(player_passed_through),
			player_probe.position.z,
			str(cleaned_up),
		]
	)

	arena.queue_free()
	await get_tree().process_frame


func _test_manhattan_navmesh_and_corner_navigation() -> void:
	var arena := Node3D.new()
	arena.name = "ManhattanNavArena"
	add_child(arena)

	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var floor_col := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(400.0, 1.0, 400.0)
	floor_col.shape = floor_box
	floor_col.position = Vector3(0.0, -0.5, 0.0)
	floor_body.add_child(floor_col)
	var floor_mesh := MeshInstance3D.new()
	floor_mesh.name = "FloorMesh"
	var plane := PlaneMesh.new()
	plane.size = Vector2(400.0, 400.0)
	floor_mesh.mesh = plane
	floor_body.add_child(floor_mesh)
	arena.add_child(floor_body)

	var buildings_root := Node3D.new()
	buildings_root.name = "Buildings"
	arena.add_child(buildings_root)

	var builder := ManhattanCityBuilder.new()
	builder.name = "EnvironmentDress"
	arena.add_child(builder)
	builder.build_all(floor_mesh, buildings_root)

	var nav_region: NavigationRegion3D = builder.get_node_or_null("StreetNavRegion") as NavigationRegion3D
	var poly_count: int = nav_region.navigation_mesh.get_polygon_count() if (nav_region != null and nav_region.navigation_mesh != null) else 0
	var no_colliders_under_dress: bool = not subtree_has_collider(builder)

	var ave_clear: bool = builder.is_point_clear_of_buildings(Vector3(0.0, 0.0, 0.0), 3.0)
	var cross_clear: bool = builder.is_point_clear_of_buildings(Vector3(0.0, 0.0, -54.0), 3.0)
	var inside_bldg_blocked: bool = not builder.is_point_clear_of_buildings(Vector3(30.5, 0.0, -2.0), 3.0)
	var wall_margin_blocked: bool = not builder.is_point_clear_of_buildings(Vector3(16.0, 0.0, -2.0), 3.0)

	# Allow NavigationServer3D to sync the newly added StreetNavRegion.
	await step_physics(4)

	var snapped_from_inside: Vector3 = builder.get_nearest_nav_point(Vector3(30.5, 0.0, -2.0))
	var snapped_is_clear: bool = builder.is_point_clear_of_buildings(snapped_from_inside, 0.5)

	# Place an AiActor on the west sidewalk of East hero building (x=[17.5..43.5], z=[-14..10])
	# and steer it via NavigationAgent3D around the SW corner into the east alley at (24, 0, 12.5).
	var actor: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(14.5, 0.05, 3.0), 0.0)
	await step_physics(2)

	var corner_target := Vector3(24.0, 0.05, 12.5)
	var first_nav_dir: Vector3 = actor.get_nav_direction_to(corner_target)
	var rounded_corner: bool = false
	for _i: int in range(150):
		var step_dir: Vector3 = actor.get_nav_direction_to(corner_target)
		actor.apply_horizontal_velocity(step_dir * actor.stats.run_speed, 30.0, 1.0 / 60.0)
		actor.apply_gravity(1.0 / 60.0)
		actor.move_and_slide()
		if actor.global_position.x > 18.0 and actor.global_position.z > 9.5:
			rounded_corner = true
		if actor.global_position.distance_to(corner_target) <= 2.2:
			break
		await get_tree().physics_frame

	var final_dist: float = actor.global_position.distance_to(corner_target)
	assert_true(
		nav_region != null
		and poly_count > 20
		and no_colliders_under_dress
		and ave_clear
		and cross_clear
		and inside_bldg_blocked
		and wall_margin_blocked
		and snapped_is_clear,
		"Wave 4 NavMesh: ManhattanCityBuilder creates collider-free StreetNavRegion with accurate building clearance & nav snapping",
		"region=%s polys=%d no_col=%s ave=%s cross=%s inside=%s margin=%s snap=%s(%s)" % [
			str(nav_region != null),
			poly_count,
			str(no_colliders_under_dress),
			str(ave_clear),
			str(cross_clear),
			str(inside_bldg_blocked),
			str(wall_margin_blocked),
			str(snapped_is_clear),
			str(snapped_from_inside),
		]
	)
	assert_true(
		actor.nav_agent != null and first_nav_dir.z > 0.35 and rounded_corner and final_dist <= 3.5,
		"Wave 4 NavMesh: AiActor steers via NavigationAgent3D cleanly around a Manhattan building corner",
		"agent=%s first_dir=%s rounded=%s final_pos=%s dist=%.2f" % [
			str(actor.nav_agent != null),
			str(first_nav_dir),
			str(rounded_corner),
			str(actor.global_position),
			final_dist,
		]
	)

	arena.queue_free()
	await get_tree().process_frame


func _test_hunter_wall_climb_to_12m_rooftop() -> void:
	var arena: Node3D = _make_arena()

	# 12m tall Layer-1 building block: south facade at z = -4.0, roof deck at y = 12.0.
	var tower := StaticBody3D.new()
	tower.name = "ClimbTestBuilding"
	tower.collision_layer = 1
	tower.collision_mask = 0
	tower.position = Vector3(0.0, 6.0, -11.0)
	var tcol := CollisionShape3D.new()
	var tbox := BoxShape3D.new()
	tbox.size = Vector3(14.0, 12.0, 14.0)
	tcol.shape = tbox
	tower.add_child(tcol)
	arena.add_child(tower)

	var hunter: AiActor = _spawn_entity(arena, "hunter_brawler", Vector3(0.0, 0.05, 1.5), 0.0)
	var rooftop_target: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(0.0, 12.05, -6.5), PI)
	rooftop_target.state_machine.transition_to(&"AiConsumeVulnerableState", {"grappled": true})

	await step_physics(2)
	var has_climb_state: bool = hunter.state_machine.has_state(&"AiWallClimbState")
	hunter.has_roared = true # Skip roar beat so climb test exercises facade ascent directly.
	hunter.perception.notify_attacked_by(rooftop_target)
	hunter.state_machine.transition_to(&"AiChaseState")

	var saw_wall_climb: bool = false
	var max_y: float = 0.0
	for _i: int in range(190):
		await get_tree().physics_frame
		if hunter.state_machine.get_current_state_name() == &"AiWallClimbState":
			saw_wall_climb = true
		max_y = maxf(max_y, hunter.global_position.y)
		if saw_wall_climb and hunter.global_position.y >= 11.6 and hunter.is_on_floor():
			break

	assert_true(
		has_climb_state and saw_wall_climb and max_y >= 11.5 and hunter.global_position.y >= 11.3,
		"Wave 4 Hunter: hunter_brawler registers AiWallClimbState, scales 12m Layer-1 facade, and mantles onto rooftop",
		"has_state=%s climbed=%s max_y=%.2f final_pos=%s state=%s" % [
			str(has_climb_state),
			str(saw_wall_climb),
			max_y,
			str(hunter.global_position),
			String(hunter.state_machine.get_current_state_name()),
		]
	)

	arena.queue_free()
	await get_tree().process_frame


func _test_cancel_consume_grapple_unfreezes_npc() -> void:
	var arena: Node3D = _make_arena()
	var trooper: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(0.0, 0.05, 0.0))
	var proxy := Node3D.new()
	proxy.position = Vector3(0.0, 0.05, -1.0)
	arena.add_child(proxy)
	await step_physics(2)

	trooper.begin_consume_grapple(proxy)
	var locked_during_grapple: bool = (
		trooper.is_being_consumed()
		and not trooper.can_be_consumed()
		and trooper.state_machine.get_current_state_name() == &"AiConsumeVulnerableState"
	)

	trooper.cancel_consume_grapple()
	var unfrozen_flags: bool = (
		not trooper.is_being_consumed()
		and trooper.can_be_consumed()
		and trooper.collision_layer == AiActor.LAYER_ENEMY
		and trooper.collision_mask == AiActor.MASK_WORLD
		and trooper.state_machine.get_current_state_name() != &"AiConsumeVulnerableState"
	)

	var hp_before: float = trooper.current_hp
	trooper.apply_damage(DamageInfo.create(15.0, null, FactionComponent.FACTION_PLAYER, Vector3.ZERO, Vector3.ZERO, &"blunt", 0.0))
	var takes_damage_again: bool = trooper.current_hp < hp_before - 5.0
	await step_physics(30)
	var alive_and_active: bool = not trooper.is_dead() and not trooper.is_being_consumed()

	assert_true(
		locked_during_grapple and unfrozen_flags and takes_damage_again and alive_and_active,
		"Wave 4 Consume Fix: AiActor.cancel_consume_grapple() cleanly unfreezes aborted consume victim and restores collision/AI/damage",
		"locked=%s unfrozen=%s dmg=%s active=%s state=%s" % [
			str(locked_during_grapple),
			str(unfrozen_flags),
			str(takes_damage_again),
			str(alive_and_active),
			String(trooper.state_machine.get_current_state_name()),
		]
	)

	arena.queue_free()
	await get_tree().process_frame


func _test_patsy_flips_military_hostility_and_search_investigation() -> void:
	var arena: Node3D = _make_arena()
	var trooper_a: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(0.0, 0.05, 7.0), 0.0)
	var trooper_b: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(0.0, 0.05, -2.0), PI)
	await step_physics(2)

	var friendly_before: bool = (
		not trooper_a.faction_component.is_hostile(trooper_b)
		and not trooper_b.is_patsy_framed()
	)
	var b_start_hp: float = trooper_b.current_hp

	trooper_b.mark_as_patsy(12.0)
	var hostile_after: bool = (
		trooper_b.is_patsy_framed()
		and trooper_a.faction_component.is_hostile(trooper_b)
		and trooper_a.faction_component.is_hostile_to(trooper_b)
		and trooper_a.perception.current_target == trooper_b
	)

	var saw_ranged_fire: bool = false
	for _i: int in range(65):
		await get_tree().physics_frame
		if trooper_a.state_machine.get_current_state_name() == &"AiRangedState":
			saw_ranged_fire = true
		if trooper_b.current_hp < b_start_hp:
			break

	var b_end_hp: float = trooper_b.current_hp
	var patsy_took_friendly_fire: bool = b_end_hp < b_start_hp or trooper_b.is_dead()

	# Clean up Patsy combatants before testing standalone search investigation so searcher isn't pulled into combat.
	if is_instance_valid(trooper_a):
		trooper_a.queue_free()
	if is_instance_valid(trooper_b):
		trooper_b.queue_free()
	await get_tree().process_frame

	# Also verify set_search_investigation drives a Aegis soldier toward last_known_search_pos.
	var searcher: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(16.0, 0.05, 0.0), 0.0)
	await step_physics(2)
	searcher.set_search_investigation(Vector3(16.0, 0.0, -10.0), 8.0)
	var search_active: bool = (
		searcher.has_active_search_investigation()
		and searcher.state_machine.get_current_state_name() == &"AiPatrolState"
	)
	await step_physics(40)
	var advanced_to_search: bool = searcher.global_position.z < -1.5

	assert_true(
		friendly_before and hostile_after and saw_ranged_fire and patsy_took_friendly_fire,
		"Wave 4 Patsy: mark_as_patsy() flips military hostility so nearby troopers prioritize and shoot the framed soldier",
		"before=%s after=%s ranged=%s hp=%.1f/%.1f" % [
			str(friendly_before),
			str(hostile_after),
			str(saw_ranged_fire),
			b_end_hp,
			b_start_hp,
		]
	)
	assert_true(
		search_active and advanced_to_search,
		"Wave 4 Search: AiActor.set_search_investigation() routes military patrol toward last_known_search_pos",
		"active=%s z=%.2f state=%s" % [str(search_active), searcher.global_position.z, String(searcher.state_machine.get_current_state_name())]
	)

	arena.queue_free()
	await get_tree().process_frame


func _test_commander_tactical_aura_boosts_fire_rate() -> void:
	var arena: Node3D = _make_arena()
	var trooper_solo: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(-30.0, 0.05, 6.0), 0.0)
	var trooper_buffed: AiActor = _spawn_entity(arena, "aegis_trooper", Vector3(0.0, 0.05, 6.0), 0.0)
	var commander: AiActor = _spawn_entity(arena, "aegis_commander", Vector3(4.0, 0.05, 7.0), 0.0)
	await step_physics(2)

	var solo_no_aura: bool = (
		not trooper_solo.has_commander_tactical_aura()
		and is_equal_approx(trooper_solo.get_tactical_cadence_multiplier(), 1.0)
	)
	var buffed_has_aura: bool = (
		trooper_buffed.has_commander_tactical_aura()
		and trooper_buffed.get_tactical_cadence_multiplier() > 1.25
		and trooper_buffed.get_tactical_accuracy_spread_multiplier() < 0.8
	)

	var ranged_solo: AiRangedState = trooper_solo.state_machine.get_node_or_null("AiRangedState") as AiRangedState
	var ranged_buffed: AiRangedState = trooper_buffed.state_machine.get_node_or_null("AiRangedState") as AiRangedState
	var cooldown_faster: bool = (
		ranged_solo != null
		and ranged_buffed != null
		and ranged_buffed.get_effective_attack_cooldown() < ranged_solo.get_effective_attack_cooldown() * 0.8
	)

	# Verify live burst cadence: count attack_performed events over 165 physics frames (~2.75s).
	var target_solo: AiActor = _spawn_entity(arena, "hunter_brawler", Vector3(-30.0, 0.05, -4.0), PI)
	var target_buffed: AiActor = _spawn_entity(arena, "hunter_brawler", Vector3(0.0, 0.05, -4.0), PI)
	target_solo.state_machine.transition_to(&"AiConsumeVulnerableState", {"grappled": true})
	target_buffed.state_machine.transition_to(&"AiConsumeVulnerableState", {"grappled": true})
	# Keep commander out of line of fire so only trooper_solo vs trooper_buffed bursts are compared cleanly.
	commander.state_machine.transition_to(&"AiConsumeVulnerableState", {"grappled": true})
	await step_physics(2)

	var burst_counts: Dictionary = {"solo": 0, "buffed": 0}
	var on_attack: Callable = func(attacker: Node, _atype: StringName, _pid: StringName) -> void:
		if attacker == trooper_solo:
			burst_counts["solo"] = int(burst_counts["solo"]) + 1
		elif attacker == trooper_buffed:
			burst_counts["buffed"] = int(burst_counts["buffed"]) + 1
	if GameEventBus.instance != null:
		GameEventBus.instance.attack_performed.connect(on_attack)

	trooper_solo.perception.force_scan()
	trooper_buffed.perception.force_scan()
	await step_physics(165)

	if GameEventBus.instance != null and GameEventBus.instance.attack_performed.is_connected(on_attack):
		GameEventBus.instance.attack_performed.disconnect(on_attack)

	var solo_bursts: int = int(burst_counts["solo"])
	var buffed_bursts: int = int(burst_counts["buffed"])

	# Out of 20m radius disables aura; killing commander disables aura.
	commander.global_position = Vector3(26.0, 0.05, 7.0)
	var out_of_range_off: bool = not trooper_buffed.has_commander_tactical_aura()
	commander.global_position = Vector3(4.0, 0.05, 7.0)
	var back_in_range_on: bool = trooper_buffed.has_commander_tactical_aura()
	commander.apply_damage(DamageInfo.create(500.0, null, FactionComponent.FACTION_PLAYER, Vector3.ZERO, Vector3.ZERO, &"slash", 1.0))
	var dead_commander_off: bool = commander.is_dead() and not trooper_buffed.has_commander_tactical_aura()

	# Also confirm staggered 8-10Hz perception phase spread.
	var scan_hz_ok: bool = (
		trooper_solo.perception.scan_interval >= 0.095
		and trooper_solo.perception.scan_interval <= 0.13
	)
	var phases_staggered: bool = (
		not is_equal_approx(trooper_solo.perception.get_scan_phase_offset(), trooper_buffed.perception.get_scan_phase_offset())
		or not is_equal_approx(trooper_buffed.perception.get_scan_phase_offset(), commander.perception.get_scan_phase_offset())
	)

	assert_true(
		solo_no_aura
		and buffed_has_aura
		and cooldown_faster
		and buffed_bursts > solo_bursts
		and out_of_range_off
		and back_in_range_on
		and dead_commander_off
		and scan_hz_ok
		and phases_staggered,
		"Wave 4 Commander Aura & Perception: Live Commander 20m aura boosts allied trooper fire rate/accuracy and perception scans stagger at ~9Hz",
		"solo=%s buff=%s cd=%s bursts=%d>%d oor=%s inr=%s dead=%s hz=%s stag=%s" % [
			str(solo_no_aura),
			str(buffed_has_aura),
			str(cooldown_faster),
			buffed_bursts,
			solo_bursts,
			str(out_of_range_off),
			str(back_in_range_on),
			str(dead_commander_off),
			str(scan_hz_ok),
			str(phases_staggered),
		]
	)

	arena.queue_free()
	await get_tree().process_frame
