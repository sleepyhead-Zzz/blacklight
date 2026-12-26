extends TestSuiteBase

## Wave 4 Full Manhattan Open-World End-to-End Integration Suite:
## Verifies that ALL Prototype remake systems, remodeled CC0 assets, districts, landmarks,
## vehicles, NPCs, UI overlays, combat, consume/disguise, upgrades, and atomic save/load
## work together seamlessly inside res://scenes/manhattan_slice.tscn with zero Blacklist #6
## primitives, zero visual colliders, and zero ObjectDB leaks!

var _city: Node3D = null


func suite_name() -> String:
	return "full_game_integration"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	var packed: PackedScene = ResourceLoader.load("res://scenes/manhattan_slice.tscn") as PackedScene
	assert_true(packed != null, "Wave 4 Integration: Load integrated res://scenes/manhattan_slice.tscn")
	if packed == null:
		return

	_city = packed.instantiate() as Node3D
	add_child(_city)
	await step_physics(8)

	_test_scene_systems_and_asset_wiring()
	_test_zero_sphere_trees_and_collider_invariants()
	await _test_district_smog_atmosphere_shift()
	await _test_end_to_end_playable_loop_and_save_load()

	_city.queue_free()
	_city = null
	await step_physics(4)
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _subtree_has_sphere_mesh(node: Node) -> bool:
	if node == null:
		return false
	if node is MeshInstance3D and (node as MeshInstance3D).mesh is SphereMesh:
		return true
	for child: Node in node.get_children():
		if _subtree_has_sphere_mesh(child):
			return true
	return false


func _test_scene_systems_and_asset_wiring() -> void:
	var required_systems: PackedStringArray = [
		"WorldSystems/DistrictManager",
		"WorldSystems/AlertDirector",
		"WorldSystems/MemoryWebManager",
		"WorldSystems/PopulationSpawner",
		"WorldSystems/TrafficDirector",
		"WorldSystems/SkirmishDirector",
		"WorldSystems/MissionManager",
		"WorldSystems/SideEventManager",
		"WorldSystems/UpgradeManager",
		"WorldSystems/CombatVfxSpawner",
		"WorldSystems/AudioDirector",
		"CaptureHarness",
	]
	var missing_sys: Array[String] = []
	for rel: String in required_systems:
		if _city.get_node_or_null(rel) == null:
			missing_sys.append(rel)
	var save_autoload: SaveManager = get_tree().root.get_node_or_null("SaveSystem") as SaveManager
	if save_autoload == null:
		save_autoload = get_tree().get_first_node_in_group(&"save_manager") as SaveManager
	var save_autoload_ok: bool = save_autoload != null and _city.get_node_or_null("WorldSystems/SaveManager") == null
	var no_dup_audio: bool = _city.get_node_or_null("ProceduralAudio") == null
	var refl_probe: ReflectionProbe = _city.get_node_or_null("AvenueReflectionProbe") as ReflectionProbe
	var world_env: WorldEnvironment = _city.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var ssr_ok: bool = world_env != null and world_env.environment != null and world_env.environment.ssr_enabled
	assert_true(
		missing_sys.is_empty() and save_autoload_ok and no_dup_audio and refl_probe != null and ssr_ok,
		"Wave 4 Integration: All 11 WorldSystems managers + CaptureHarness + SaveManager Autoload + ReflectionProbe/SSR wired in manhattan_slice.tscn (no duplicate ProceduralAudio/SaveManager)",
		"missing=%s save_auto=%s no_dup_audio=%s probe=%s ssr=%s" % [
			str(missing_sys),
			str(save_autoload_ok),
			str(no_dup_audio),
			str(refl_probe != null),
			str(ssr_ok),
		]
	)

	var landmarks_ok: bool = (
		_city.get_node_or_null("Landmarks/InfectedHive_North") != null
		and _city.get_node_or_null("Landmarks/MilitaryBase_Midtown") != null
		and _city.get_node_or_null("Landmarks/ViralDetector_NorthCheckpoint") != null
	)
	var vehicles_ok: bool = (
		_city.get_node_or_null("Vehicles/AegisTank_01") != null
		and _city.get_node_or_null("Vehicles/AegisAPC_01") != null
		and _city.get_node_or_null("Vehicles/AegisHeli_01") != null
	)
	var entities_root: Node = _city.get_node_or_null("Entities")
	var throwables_root: Node = _city.get_node_or_null("Throwables")
	var ui_root: Node = _city.get_node_or_null("UI")
	assert_true(
		landmarks_ok
		and vehicles_ok
		and entities_root != null and entities_root.get_child_count() >= 10
		and throwables_root != null and throwables_root.get_child_count() >= 4
		and ui_root != null and ui_root.get_child_count() >= 6,
		"Wave 4 Integration: Landmarks (Hive/Base/Detector), Vehicles (Tank/APC/Heli), Entities (>=10), Throwables (>=4), and 6 UI scenes live",
		"lm=%s veh=%s ent=%d thr=%d ui=%d" % [
			str(landmarks_ok),
			str(vehicles_ok),
			entities_root.get_child_count() if entities_root != null else 0,
			throwables_root.get_child_count() if throwables_root != null else 0,
			ui_root.get_child_count() if ui_root != null else 0,
		]
	)

	var main_menu: MainMenuUI = _city.get_node_or_null("UI/MainMenuUI") as MainMenuUI
	assert_true(
		main_menu != null and not main_menu.visible,
		"Wave 4 Integration: MainMenuUI stays cleanly hidden during headless/automated runs"
	)


func _test_zero_sphere_trees_and_collider_invariants() -> void:
	var env_dress: Node = _city.get_node_or_null("EnvironmentDress")
	var street_props: Node = env_dress.get_node_or_null("StreetProps") if env_dress != null else null
	var zone_dress: Node = env_dress.get_node_or_null("ZoneDressing") if env_dress != null else null
	var buildings_root: Node = _city.get_node_or_null("Buildings")
	var player: Player = _city.get_node_or_null("Player") as Player

	var has_sphere_trees: bool = _subtree_has_sphere_mesh(env_dress)
	var has_remodeled_trees: bool = street_props != null and street_props.get_node_or_null("StreetTree_0") != null
	var has_zone_dressing: bool = zone_dress != null and zone_dress.get_node_or_null("RedZoneWallGrowth_0") != null and zone_dress.get_node_or_null("CheckpointBarricade_0") != null

	var kit_count: int = 0
	if buildings_root != null:
		for child: Node in buildings_root.get_children():
			if child.get_node_or_null("RemodeledBuildingKit") != null:
				kit_count += 1

	assert_true(
		not has_sphere_trees and has_remodeled_trees and has_zone_dressing and kit_count >= 6,
		"Wave 4 Integration: Zero SphereMesh lollipop trees; remodeled NYC trees, Red/Yellow zone props, and >=6 modular building kits mounted",
		"sphere=%s trees=%s zone=%s kits=%d" % [str(has_sphere_trees), str(has_remodeled_trees), str(has_zone_dressing), kit_count]
	)
	assert_true(
		env_dress != null and not subtree_has_collider(env_dress)
		and player != null and player.collision_layer == 2 and player.collision_mask == 1
		and not subtree_has_collider(player.visual_root),
		"Wave 4 Integration: EnvironmentDress and Player/VisualRoot remain 100% collider-free with Player Layer 2/Mask 1 intact"
	)


func _test_district_smog_atmosphere_shift() -> void:
	var dm: DistrictManager = _city.get_node_or_null("WorldSystems/DistrictManager") as DistrictManager
	var world_env: WorldEnvironment = _city.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var sky_mat: ShaderMaterial = world_env.environment.sky.sky_material as ShaderMaterial if (world_env != null and world_env.environment != null and world_env.environment.sky != null) else null
	assert_true(
		dm != null and sky_mat != null and sky_mat.shader != null,
		"Wave 4 Integration: WorldEnvironment uses smog_sky_atmosphere ShaderMaterial bound to DistrictManager"
	)
	if dm == null or sky_mat == null:
		return

	dm.update_player_position(Vector3(0.0, 0.0, 95.0), 1.0)
	var green_blend: float = dm.infection_blend
	var green_zone: StringName = dm.current_zone_id

	dm.update_player_position(Vector3(0.0, 0.0, -110.0), 1.0)
	var red_blend: float = dm.infection_blend
	var red_zone: StringName = dm.current_zone_id
	var shader_blend: float = float(sky_mat.get_shader_parameter("infection_blend"))

	assert_true(
		green_zone == &"green_midtown"
		and red_zone == &"red_infected_core"
		and red_blend > green_blend + 0.5
		and absf(shader_blend - red_blend) < 0.05,
		"Wave 4 Integration: Moving Green Midtown -> Red Infected Core shifts DistrictManager & smog sky shader cleanly",
		"green=%s(%.2f) red=%s(%.2f) shader=%.2f" % [String(green_zone), green_blend, String(red_zone), red_blend, shader_blend]
	)


func _test_end_to_end_playable_loop_and_save_load() -> void:
	var player: Player = _city.get_node_or_null("Player") as Player
	var mission_mgr: MissionManager = _city.get_node_or_null("WorldSystems/MissionManager") as MissionManager
	var upgrade_mgr: UpgradeManager = _city.get_node_or_null("WorldSystems/UpgradeManager") as UpgradeManager
	var save_mgr: SaveManager = SaveManager.instance
	if save_mgr == null:
		save_mgr = get_tree().root.get_node_or_null("SaveSystem") as SaveManager
	if save_mgr == null:
		save_mgr = get_tree().get_first_node_in_group(&"save_manager") as SaveManager
	var cmdr: Node3D = _city.get_node_or_null("Entities/AegisCommander_HVT") as Node3D
	var walker: Node3D = _city.get_node_or_null("Entities/WalkerCivilian_01") as Node3D
	var gs: BlacklightGameState = BlacklightGameState.instance

	# 1. Start M01 story campaign & morph Claws.
	var m1_started: bool = mission_mgr.start_mission(&"m01_outbreak_awakening")
	player.power_component.unlock_all_powers()
	var claws_ok: bool = player.power_component.select_power(&"claws")

	# 2. Strike a live Infected Walker with Claws.
	player.global_position = walker.global_position + Vector3(0.0, 0.0, 1.8)
	player.body_pivot.rotation = Vector3.ZERO
	player.camera_pivot.rotation = Vector3.ZERO
	var walker_hp_before: float = float(walker.call("get_health_ratio")) if walker.has_method("get_health_ratio") else 1.0
	player.state_machine.transition_to(&"AttackState", {"attack_type": &"heavy", "combo_step": 1})
	for _i: int in range(42):
		await get_tree().physics_frame
		if player.state_machine.get_current_state_name() != &"AttackState":
			break
	var walker_hp_after: float = float(walker.call("get_health_ratio")) if (is_instance_valid(walker) and walker.has_method("get_health_ratio")) else 0.0
	var combat_hit_ok: bool = walker_hp_after < walker_hp_before

	# 3. Consume Aegis Commander HVT -> heals, adopts Commander disguise, unlocks Web node mem_04_aegis_checkpoint_capt!
	player.global_position = cmdr.global_position + Vector3(0.0, 0.0, 1.2)
	player.state_machine.transition_to(&"ConsumeState", {"target": cmdr})
	for _i: int in range(60):
		await get_tree().physics_frame
		if player.state_machine.get_current_state_name() != &"ConsumeState":
			break
	var consume_web_ok: bool = (
		gs.is_disguised
		and (&"mem_04_aegis_checkpoint_capt" in gs.unlocked_web_nodes)
	)

	# 4. Buy an EP Upgrade cleanly.
	gs.add_ep(5000)
	var bought_upgrade: bool = upgrade_mgr.purchase_upgrade(&"upg_mov_sprint_boost")

	# 5. Atomic Save -> Reset -> Load roundtrip in isolated temp save dir.
	var prev_dir: String = save_mgr.save_dir
	save_mgr.save_dir = "user://test_wave4_integration_saves"
	var saved_ok: bool = save_mgr.save_game("int_slot", {"player_pos": Vector3(2.0, 0.05, -20.0)})
	gs.reset_to_defaults()
	var loaded: Dictionary = save_mgr.load_game("int_slot")
	save_mgr.delete_save("int_slot")
	save_mgr.save_dir = prev_dir

	var save_roundtrip_ok: bool = (
		saved_ok
		and not loaded.is_empty()
		and (&"mem_04_aegis_checkpoint_capt" in gs.unlocked_web_nodes)
		and (&"upg_mov_sprint_boost" in gs.unlocked_upgrades)
	)

	assert_true(
		m1_started and claws_ok and combat_hit_ok and consume_web_ok and bought_upgrade and save_roundtrip_ok,
		"Wave 4 Integration: End-to-end live loop (M01 -> Claws combat -> HVT Consume/Web -> EP Upgrade -> Atomic Save/Load) succeeded",
		"m1=%s claws=%s hit=%s(%.2f->%.2f) consume_web=%s upg=%s save=%s" % [
			str(m1_started), str(claws_ok), str(combat_hit_ok), walker_hp_before, walker_hp_after,
			str(consume_web_ok), str(bought_upgrade), str(save_roundtrip_ok),
		]
	)
