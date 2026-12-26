extends TestSuiteBase

## Wave 6B Prototype UI/HUD & Menus Headless Contract Suite:
## Verifies all 6 UI scenes (GameplayHUD, PowerWheelUI, UpgradeMenuUI, MemoryWebUI,
## MainMenuUI, PauseMenuUI), MinimapRadar, AlertIndicatorUI, EventBus reactivity,
## time_scale / pause safety, EP purchase validation, Save/Load roundtrip, and zero leaks.

const TEMP_SAVE_PATH: String = "user://test_06b_ui_hud_temp_save.json"


class MockRadarVehicle extends Node3D:
	var vehicle_type: StringName = &"aegis_tank"
	var is_player_piloted: bool = false
	var faction_id: StringName = &"aegis"

	func get_faction() -> StringName:
		return faction_id

	func is_dead() -> bool:
		return false


func suite_name() -> String:
	return "ui_hud"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	await _test_all_scenes_instantiate_cleanly()
	await _test_gameplay_hud_radar_and_alert_updates()
	await _test_power_wheel_selection_and_time_scale_safety()
	await _test_upgrade_menu_tabs_and_purchase_flow()
	await _test_memory_web_graph_and_dossier()
	await _test_main_and_pause_menus_save_load_and_teardown()
	await _test_four_menus_unified_tactical_stylebox_theme()
	await _test_menu_hotkeys_pause_toggle_and_mouse_capture_restore()

	# Final hygiene cleanup so subsequent suites see clean global state.
	Engine.time_scale = 1.0
	if get_tree() != null:
		get_tree().paused = false
	if FileAccess.file_exists(TEMP_SAVE_PATH):
		DirAccess.remove_absolute(ProjectSettings.globalize_path(TEMP_SAVE_PATH))
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _test_all_scenes_instantiate_cleanly() -> void:
	var scene_paths: PackedStringArray = [
		"res://scenes/ui/gameplay_hud.tscn",
		"res://scenes/ui/power_wheel_ui.tscn",
		"res://scenes/ui/upgrade_menu_ui.tscn",
		"res://scenes/ui/memory_web_ui.tscn",
		"res://scenes/ui/main_menu_ui.tscn",
		"res://scenes/ui/pause_menu_ui.tscn",
	]
	var all_ok: bool = true
	var failed_paths: Array[String] = []
	for path: String in scene_paths:
		var res: Resource = ResourceLoader.load(path)
		var packed: PackedScene = res as PackedScene
		if packed == null:
			all_ok = false
			failed_paths.append(path + " (load)")
			continue
		var inst: Node = packed.instantiate()
		if inst == null or not (inst is CanvasLayer) or subtree_has_collider(inst):
			all_ok = false
			failed_paths.append(path + " (inst)")
			if inst != null:
				inst.free()
			continue
		add_child(inst)
		await get_tree().process_frame
		remove_child(inst)
		inst.free()
	await get_tree().process_frame
	assert_true(
		all_ok,
		"Wave 6B: All 6 UI scenes load, instantiate as collider-free CanvasLayers, and tear down cleanly",
		"failed=%s" % str(failed_paths)
	)


func _test_gameplay_hud_radar_and_alert_updates() -> void:
	var packed: PackedScene = ResourceLoader.load("res://scenes/ui/gameplay_hud.tscn") as PackedScene
	assert_true(packed != null, "Wave 6B: Load gameplay_hud.tscn")
	if packed == null:
		return

	var hud: GameplayHUD = packed.instantiate() as GameplayHUD
	hud.respect_hide_hud_cli = false
	add_child(hud)
	await get_tree().process_frame

	var bus: GameEventBus = GameEventBus.instance
	assert_true(
		hud.minimap_radar != null and hud.alert_indicator != null,
		"Wave 6B: GameplayHUD mounts MinimapRadar and AlertIndicatorUI"
	)

	# 1. Prototype 1 numberless unified Health + Blue Critical Mass overcharge (zero 100/100 or permanent district label).
	var legacy_hp_lbl: Node = hud.find_child("HealthValueLabel", true, false)
	var legacy_dist_lbl: Node = hud.find_child("DistrictLabel", true, false)
	var unarmed_alpha: float = hud.get_power_hud_alpha()
	bus.player_health_changed.emit(42.0, 100.0, 1.0)
	var vitals: Dictionary = hud.get_vitals_summary()
	assert_true(
		legacy_hp_lbl == null and legacy_dist_lbl == null and unarmed_alpha < 0.4
		and is_equal_approx(float(vitals.get("hp", 0.0)), 42.0)
		and bool(vitals.get("devastator_ready", false)),
		"Wave 6B: GameplayHUD uses Prototype 1 numberless unified HP/Critical Mass bar & dims unarmed power emblem",
		"legacy_hp=%s legacy_dist=%s alpha=%.2f vitals=%s" % [str(legacy_hp_lbl), str(legacy_dist_lbl), unarmed_alpha, str(vitals)]
	)

	# 2. Disguise + Shutter Eye + Bottom-Right Power Emblem + Transient EP popup.
	bus.disguise_changed.emit(&"aegis_trooper", true)
	var shutter_disg: StringName = hud.minimap_radar.get_shutter_state()
	bus.stealth_state_changed.emit(&"suspicious", 0.65)
	var shutter_susp: StringName = hud.minimap_radar.get_shutter_state()
	bus.power_changed.emit(&"offensive", &"claws")
	bus.power_changed.emit(&"defensive", &"armor")
	bus.ep_changed.emit(2450, 500)
	var disg_lbl: Label = hud.find_child("DisguiseTagLabel", true, false) as Label
	var pwr_lbl: Label = hud.find_child("PowerFlashLabel", true, false) as Label
	var ep_lbl: Label = hud.find_child("EpPopupLabel", true, false) as Label
	var armed_alpha: float = hud.get_power_hud_alpha()
	assert_true(
		shutter_disg == &"disguised" and shutter_susp == &"suspicious"
		and disg_lbl != null and disg_lbl.visible and disg_lbl.text.contains("AEGIS TROOPER")
		and pwr_lbl != null and pwr_lbl.text.contains("CLAWS") and pwr_lbl.text.contains("ARMOR")
		and armed_alpha >= 0.90
		and ep_lbl != null and hud.is_ep_popup_visible() and ep_lbl.text.contains("+500 EP") and ep_lbl.text.contains("2450"),
		"Wave 6B: GameplayHUD updates Minimap Shutter Eye, Disguise tag, auto-brightening Power Emblem, and transient +EP popup",
		"shutter=%s->%s disg='%s' pwr='%s' alpha=%.2f ep='%s'" % [
			str(shutter_disg), str(shutter_susp),
			disg_lbl.text if disg_lbl != null else "",
			pwr_lbl.text if pwr_lbl != null else "",
			armed_alpha,
			ep_lbl.text if ep_lbl != null else "",
		]
	)

	# 3. AlertIndicatorUI stays hidden on alert 0-1 (shutter handles suspicion), escalates 2->5 + Evasion.
	var hidden_on_susp: bool = not hud.alert_indicator.is_threat_active()
	var saw_strike: bool = false
	var saw_lockdown: bool = false
	for lvl: int in range(6):
		bus.alert_level_changed.emit(lvl, 12.0 if lvl >= 4 else 0.0, Vector3(10.0, 0.0, -25.0))
		if lvl == 1 and hud.alert_indicator.is_threat_active():
			hidden_on_susp = false
		if lvl == 4 and hud.alert_indicator.get_status_text().contains("STRIKE TEAM"):
			saw_strike = true
		if lvl == 5 and hud.alert_indicator.get_status_text().contains("LOCKDOWN"):
			saw_lockdown = true
	var shutter_comp: StringName = hud.minimap_radar.get_shutter_state()
	bus.stealth_state_changed.emit(&"evading", 0.55)
	var shutter_evade: StringName = hud.minimap_radar.get_shutter_state()
	var evading_ok: bool = (
		hud.alert_indicator.get_status_text().contains("EVADING")
		and hud.minimap_radar.alert_level == 5
		and shutter_comp == &"compromised"
		and shutter_evade == &"evading"
	)
	assert_true(
		hidden_on_susp and saw_strike and saw_lockdown and evading_ok,
		"Wave 6B: AlertIndicatorUI defers level 0-1 to Minimap Shutter, escalates Alert 2->5, and syncs EVADING state",
		"hidden_susp=%s strike=%s lockdown=%s shutter=%s->%s status='%s'" % [
			str(hidden_on_susp), str(saw_strike), str(saw_lockdown),
			str(shutter_comp), str(shutter_evade), hud.alert_indicator.get_status_text()
		]
	)

	# 4. Mission objective + District whisper + Real Manhattan buildings & vehicle blips on MinimapRadar.
	bus.zone_entered.emit(&"red_infected_core", &"red_infected", "Red Infected Core")
	bus.mission_started.emit(&"m03_hive_assault", "M03: Hive Assault")
	bus.mission_objective_updated.emit(&"m03_hive_assault", "Destroy the Infected Hive core", 0.45, Vector3(0.0, 0.0, -80.0))
	hud.minimap_radar.set_map_geometry_override([
		{"rect": Rect2(17.5, -14.0, 26.0, 24.0), "height": 46.0, "zone_z": -2.0},
		{"rect": Rect2(-39.5, -13.0, 22.0, 22.0), "height": 24.0, "zone_z": -2.0},
	])
	hud.minimap_radar.set_player_pose(Vector3(0.0, 0.0, 0.0), 0.35)
	hud.minimap_radar.set_custom_blips([
		{"pos": Vector3(12.0, 0.0, -20.0), "kind": &"aegis"},
		{"pos": Vector3(-14.0, 0.0, -18.0), "kind": &"infected"},
		{"pos": Vector3(5.0, 0.0, -35.0), "kind": &"hive", "clamp": true},
	])
	var dist_banner: Control = hud.find_child("DistrictBannerPanel", true, false) as Control
	var m_panel: Control = hud.find_child("MissionPanel", true, false) as Control
	var mission_ok: bool = (
		m_panel != null and m_panel.visible
		and dist_banner != null and dist_banner.visible
		and hud.get_current_district_name().contains("RED INFECTED CORE")
		and hud.minimap_radar.zone_type == &"red_infected"
		and hud.minimap_radar.get_building_count() == 2
		and hud.minimap_radar.has_mission_marker
		and hud.minimap_radar.get_rendered_blip_count() >= 4
	)
	assert_true(
		mission_ok,
		"Wave 6B: GameplayHUD tracks Mission objective/marker, transient District whisper, and real MinimapRadar building/blips"
	)

	var dummy_veh := Node3D.new()
	add_child(dummy_veh)
	bus.vehicle_hijacked.emit(self, dummy_veh, &"aegis_tank")
	var veh_panel: Control = hud.find_child("VehiclePanel", true, false) as Control
	var veh_shown: bool = veh_panel != null and veh_panel.visible
	bus.vehicle_exited.emit(self, dummy_veh)
	var veh_hidden: bool = veh_panel != null and not veh_panel.visible
	remove_child(dummy_veh)
	dummy_veh.free()

	bus.side_event_started.emit(&"ev_glide_target", &"glide", 45.0)
	var se_shown: bool = hud.side_event_active
	bus.side_event_completed.emit(&"ev_glide_target", &"gold", 1500)
	bus.web_node_unlocked.emit(&"mem_02_terminal_intercept", "MIDTOWN TERMINAL BREACH")
	bus.entity_consumed.emit(self, &"aegis_commander", &"aegis_commander", 40.0, true, &"mem_02_terminal_intercept")
	assert_true(
		veh_shown and veh_hidden and se_shown and not hud.side_event_active and hud.last_toast_text.contains("STEALTH CONSUME"),
		"Wave 6B: GameplayHUD toggles Vehicle overlay, Side Event timer, and Web/Consume toast banners"
	)

	remove_child(hud)
	hud.free()
	await get_tree().process_frame

	# 5. Real vehicle scan filtering (military Tank tracked, civilian_car excluded), heading-up math,
	#    and initial alert/evading sync when GameplayHUD mounts against pre-existing GameState alert.
	var mock_tank := MockRadarVehicle.new()
	mock_tank.vehicle_type = &"aegis_tank"
	mock_tank.faction_id = &"aegis"
	mock_tank.position = Vector3(0.0, 0.0, -25.0)
	mock_tank.add_to_group(&"vehicle")
	add_child(mock_tank)

	var mock_civ_car := MockRadarVehicle.new()
	mock_civ_car.vehicle_type = &"civilian_car"
	mock_civ_car.faction_id = &"civilian"
	mock_civ_car.position = Vector3(4.0, 0.0, -18.0)
	mock_civ_car.add_to_group(&"vehicle")
	mock_civ_car.add_to_group(&"traffic_car")
	add_child(mock_civ_car)

	var gs: BlacklightGameState = BlacklightGameState.instance
	gs.set_alert_level(4, 10.0, Vector3.ZERO)
	gs.set_stealth_state(&"evading", 0.4)

	var hud_reload: GameplayHUD = packed.instantiate() as GameplayHUD
	hud_reload.respect_hide_hud_cli = false
	add_child(hud_reload)
	await get_tree().process_frame

	var veh_count: int = hud_reload.minimap_radar.get_vehicle_blip_count()
	var initial_sync_ok: bool = (
		hud_reload.minimap_radar.alert_level == 4
		and hud_reload.minimap_radar.get_shutter_state() == &"evading"
	)
	# Player facing North (0), Tank facing West (+PI/2) -> radar heading vector must point West (-1, 0).
	var west_vec: Vector2 = MinimapRadar.compute_relative_vehicle_heading(0.0, PI * 0.5)
	var heading_ok: bool = west_vec.distance_to(Vector2(-1.0, 0.0)) < 0.001

	remove_child(hud_reload)
	hud_reload.free()
	remove_child(mock_tank)
	mock_tank.free()
	remove_child(mock_civ_car)
	mock_civ_car.free()
	gs.reset_to_defaults()
	await get_tree().process_frame

	assert_true(
		veh_count == 1 and initial_sync_ok and heading_ok,
		"Wave 6B: MinimapRadar filters civilian cars, tracks military vehicles with exact heading-up rotation, and syncs initial alert state",
		"veh_count=%d sync=%s west=%s" % [veh_count, str(initial_sync_ok), str(west_vec)]
	)


func _test_power_wheel_selection_and_time_scale_safety() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	gs.reset_to_defaults() # fists & claws unlocked; blade locked

	var packed: PackedScene = ResourceLoader.load("res://scenes/ui/power_wheel_ui.tscn") as PackedScene
	assert_true(packed != null, "Wave 6B: Load power_wheel_ui.tscn")
	if packed == null:
		return

	var wheel: PowerWheelUI = packed.instantiate() as PowerWheelUI
	add_child(wheel)
	await get_tree().process_frame

	var wheel_events: Array[bool] = []
	var power_events: Array[StringName] = []
	var on_wheel: Callable = func(opened: bool) -> void: wheel_events.append(opened)
	var on_power: Callable = func(_slot: StringName, pid: StringName) -> void: power_events.append(pid)
	GameEventBus.instance.power_wheel_toggled.connect(on_wheel)
	GameEventBus.instance.power_changed.connect(on_power)

	wheel.open_wheel()
	var slow_ok: bool = wheel.is_open and is_equal_approx(Engine.time_scale, wheel.slow_mo_time_scale)

	# Hover segment 2 (Blade - locked): selection must be rejected.
	wheel.set_hover_vector(Vector2(1.0, 0.0))
	var hovered_blade_idx: int = wheel.hovered_index
	var locked_rejected: bool = not wheel.confirm_hovered_selection()

	# Hover segment 1 (Claws - unlocked): selection must succeed & update GameState + EventBus.
	wheel.set_hover_vector(Vector2(0.707, -0.707))
	var hovered_claws_idx: int = wheel.hovered_index
	var claws_selected: bool = wheel.confirm_hovered_selection()

	wheel.close_wheel()
	var restored_ok: bool = not wheel.is_open and is_equal_approx(Engine.time_scale, 1.0)

	# Verify freeing while open still restores Engine.time_scale safely.
	wheel.open_wheel()
	var slow_again: bool = is_equal_approx(Engine.time_scale, wheel.slow_mo_time_scale)
	remove_child(wheel)
	wheel.free()
	var restored_on_free: bool = is_equal_approx(Engine.time_scale, 1.0)

	GameEventBus.instance.power_wheel_toggled.disconnect(on_wheel)
	GameEventBus.instance.power_changed.disconnect(on_power)

	assert_true(
		slow_ok and hovered_blade_idx == 2 and locked_rejected and hovered_claws_idx == 1 and claws_selected
		and gs.active_offensive_power == &"claws" and (&"claws" in power_events)
		and restored_ok and slow_again and restored_on_free and wheel_events == [true, false, true],
		"Wave 6B: PowerWheelUI slow-mo, locked/unlocked gating, radial hover selection, and time_scale restoration pass",
		"slow=%s blade_idx=%d locked_rej=%s claws_idx=%d claws_sel=%s restored=%s/%s" % [
			str(slow_ok), hovered_blade_idx, str(locked_rejected), hovered_claws_idx, str(claws_selected), str(restored_ok), str(restored_on_free)
		]
	)


func _test_upgrade_menu_tabs_and_purchase_flow() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	gs.reset_to_defaults()

	var packed: PackedScene = ResourceLoader.load("res://scenes/ui/upgrade_menu_ui.tscn") as PackedScene
	assert_true(packed != null, "Wave 6B: Load upgrade_menu_ui.tscn")
	if packed == null:
		return

	var menu: UpgradeMenuUI = packed.instantiate() as UpgradeMenuUI
	add_child(menu)
	await get_tree().process_frame

	menu.open_menu(false)
	var total_upgrades: int = menu.get_upgrade_count()
	var menu_ids: Array[StringName] = menu.get_all_upgrade_ids()
	var tab_sum: int = 0
	var target_free: UpgradeDefinition = null
	var target_prereq: UpgradeDefinition = null
	for tab_name: String in UpgradeMenuUI.TAB_CATEGORIES:
		menu.select_tab(tab_name)
		var tab_items: Array[UpgradeDefinition] = menu.get_upgrades_for_tab(tab_name)
		tab_sum += tab_items.size()
		for u: UpgradeDefinition in tab_items:
			if target_free == null and u.prerequisite_ids.is_empty() and u.ep_cost > 0:
				target_free = u
			if target_prereq == null and not u.prerequisite_ids.is_empty():
				target_prereq = u

	# Verify 100% single-source parity with the 18 .tres UpgradeDefinitions (zero divergent hardcoded IDs).
	var expected_ids: Array[StringName] = []
	for path: String in UpgradeManager.FALLBACK_UPGRADE_PATHS:
		var def: UpgradeDefinition = ResourceLoader.load(path) as UpgradeDefinition
		if def != null and def.upgrade_id != &"":
			expected_ids.append(def.upgrade_id)
	var single_source_ok: bool = (total_upgrades == 18 and tab_sum == 18 and expected_ids.size() == 18)
	for eid: StringName in expected_ids:
		if not (eid in menu_ids):
			single_source_ok = false
	var no_stale_ids: bool = (not (&"sprint_boost_1" in menu_ids)) and (not (&"devastator_groundspike" in menu_ids))
	var menu_script: GDScript = menu.get_script() as GDScript
	var no_hardcoded_fn: bool = menu_script != null and not menu_script.source_code.contains("_populate_default_catalog")

	var bought_without_ep: bool = menu.try_purchase_upgrade(target_free.upgrade_id) if target_free != null else true
	var prereq_blocked: bool = true
	if target_prereq != null:
		gs.add_ep(99999)
		prereq_blocked = not menu.try_purchase_upgrade(target_prereq.upgrade_id)
		gs.reset_to_defaults()

	var bought_with_ep: bool = false
	var dup_blocked: bool = false
	var ep_deducted: bool = false
	var power_unlocked_ok: bool = true
	if target_free != null:
		var start_ep: int = target_free.ep_cost + 500
		gs.add_ep(start_ep)
		bought_with_ep = menu.try_purchase_upgrade(target_free.upgrade_id)
		ep_deducted = (gs.ep == 500)
		dup_blocked = not menu.try_purchase_upgrade(target_free.upgrade_id)
		if target_free.unlocks_power_id != &"":
			power_unlocked_ok = gs.is_power_unlocked(target_free.unlocks_power_id)

	menu.close_menu()
	remove_child(menu)
	menu.free()
	await get_tree().process_frame

	assert_true(
		single_source_ok and no_stale_ids and no_hardcoded_fn
		and not bought_without_ep and prereq_blocked and bought_with_ep and ep_deducted and dup_blocked and power_unlocked_ok,
		"Wave 6B: UpgradeMenuUI loads all 18 single-source .tres upgrades (zero hardcoded catalog), enforces EP/prereqs, and blocks duplicates",
		"count=%d tab_sum=%d single_src=%s no_stale=%s no_fn=%s no_ep=%s prereq_blk=%s bought=%s ep_ok=%s dup_blk=%s" % [
			total_upgrades, tab_sum, str(single_source_ok), str(no_stale_ids), str(no_hardcoded_fn),
			str(bought_without_ep), str(prereq_blocked), str(bought_with_ep), str(ep_deducted), str(dup_blocked)
		]
	)


func _test_memory_web_graph_and_dossier() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	gs.reset_to_defaults()

	var packed: PackedScene = ResourceLoader.load("res://scenes/ui/memory_web_ui.tscn") as PackedScene
	assert_true(packed != null, "Wave 6B: Load memory_web_ui.tscn")
	if packed == null:
		return

	var web_ui: MemoryWebUI = packed.instantiate() as MemoryWebUI
	add_child(web_ui)
	await get_tree().process_frame

	web_ui.open_menu(false)
	var node_count: int = web_ui.get_node_count()
	var web_ids: Array[StringName] = web_ui.get_all_node_ids()
	var expected_web_ids: Array[StringName] = []
	for path: String in MemoryWebManager.FALLBACK_WEB_PATHS:
		var wdef: WebNodeDefinition = ResourceLoader.load(path) as WebNodeDefinition
		if wdef != null and wdef.node_id != &"":
			expected_web_ids.append(wdef.node_id)
	var web_single_source_ok: bool = (node_count == 12 and expected_web_ids.size() == 12)
	for wid: StringName in expected_web_ids:
		if not (wid in web_ids):
			web_single_source_ok = false
	var no_stale_web_ids: bool = true
	for wid: StringName in web_ids:
		if not String(wid).begins_with("mem_"):
			no_stale_web_ids = false
	var web_script: GDScript = web_ui.get_script() as GDScript
	var no_hardcoded_web_fn: bool = web_script != null and not web_script.source_code.contains("_populate_default_web_graph")

	var first_id: StringName = web_ui.selected_node_id
	var locked_status: String = web_ui.get_dossier_status_text()
	var unlocked_before: int = web_ui.get_unlocked_count()

	gs.unlock_web_node(first_id, "RECOVERED MEMORY")
	var unlocked_after: int = web_ui.get_unlocked_count()
	var unlocked_status: String = web_ui.get_dossier_status_text()
	var transcript_now: String = web_ui.get_dossier_transcript_text()

	web_ui.close_menu()
	remove_child(web_ui)
	web_ui.free()
	await get_tree().process_frame

	assert_true(
		web_single_source_ok and no_stale_web_ids and no_hardcoded_web_fn
		and unlocked_before == 0 and locked_status.contains("CLASSIFIED")
		and unlocked_after == 1 and unlocked_status.contains("RECOVERED") and not transcript_now.is_empty(),
		"Wave 6B: MemoryWebUI loads all 12 single-source .tres nodes (zero hardcoded fallback), conceals locked dossiers, and reveals memory on unlock",
		"nodes=%d single_src=%s no_stale=%s no_fn=%s before=%d after=%d locked='%s' unlocked='%s'" % [
			node_count, str(web_single_source_ok), str(no_stale_web_ids), str(no_hardcoded_web_fn),
			unlocked_before, unlocked_after, locked_status, unlocked_status
		]
	)


func _test_main_and_pause_menus_save_load_and_teardown() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	gs.reset_to_defaults()

	# 1. PauseMenuUI pause/resume, Comfort Mode, Save/Load roundtrip, and safe teardown.
	var pause_packed: PackedScene = ResourceLoader.load("res://scenes/ui/pause_menu_ui.tscn") as PackedScene
	var main_packed: PackedScene = ResourceLoader.load("res://scenes/ui/main_menu_ui.tscn") as PackedScene
	assert_true(pause_packed != null and main_packed != null, "Wave 6B: Load pause_menu_ui.tscn and main_menu_ui.tscn")
	if pause_packed == null or main_packed == null:
		return

	var pause_ui: PauseMenuUI = pause_packed.instantiate() as PauseMenuUI
	pause_ui.save_path_override = TEMP_SAVE_PATH
	add_child(pause_ui)
	await get_tree().process_frame

	var pause_signals: Array[bool] = []
	var comfort_signals: Array[bool] = []
	var on_pause: Callable = func(v: bool) -> void: pause_signals.append(v)
	var on_comfort: Callable = func(v: bool) -> void: comfort_signals.append(v)
	GameEventBus.instance.game_paused_changed.connect(on_pause)
	GameEventBus.instance.comfort_mode_toggled.connect(on_comfort)

	pause_ui.open_pause()
	var paused_ok: bool = pause_ui.visible and get_tree().paused
	pause_ui.toggle_comfort_mode()

	gs.add_ep(3750)
	var saved_ok: bool = pause_ui.trigger_save()
	gs.reset_to_defaults()
	var ep_cleared: bool = (gs.ep == 0)
	var loaded_ok: bool = pause_ui.trigger_load()
	var ep_restored: bool = (gs.ep == 3750)

	pause_ui.close_pause()
	var unpaused_ok: bool = not pause_ui.visible and not get_tree().paused

	# Verify freeing while paused restores get_tree().paused = false.
	pause_ui.open_pause()
	remove_child(pause_ui)
	pause_ui.free()
	var unpaused_on_free: bool = not get_tree().paused

	GameEventBus.instance.game_paused_changed.disconnect(on_pause)
	GameEventBus.instance.comfort_mode_toggled.disconnect(on_comfort)

	assert_true(
		paused_ok and unpaused_ok and unpaused_on_free and saved_ok and ep_cleared and loaded_ok and ep_restored
		and pause_signals == [true, false, true] and comfort_signals == [true],
		"Wave 6B: PauseMenuUI manages pause state safely, toggles Comfort Mode, and roundtrips Save/Load",
		"paused=%s unpaused=%s free=%s save=%s load=%s ep=%d" % [
			str(paused_ok), str(unpaused_ok), str(unpaused_on_free), str(saved_ok), str(loaded_ok), gs.ep
		]
	)

	# 2. MainMenuUI visibility, Continue detection, Controls toggle, and Free Roam flow.
	var main_ui: MainMenuUI = main_packed.instantiate() as MainMenuUI
	main_ui.save_path_override = TEMP_SAVE_PATH
	add_child(main_ui)
	await get_tree().process_frame

	main_ui.open_menu()
	var has_save_detected: bool = main_ui.has_existing_save()
	var ctrl_before: bool = main_ui.is_controls_visible()
	main_ui.toggle_controls()
	var ctrl_after: bool = main_ui.is_controls_visible()
	var free_roam_events: Array[bool] = []
	main_ui.free_roam_requested.connect(func() -> void: free_roam_events.append(true))
	var roam_btn: Button = main_ui.find_child("FreeRoamButton", true, false) as Button
	if roam_btn != null:
		roam_btn.pressed.emit()
	var free_roam_emitted: bool = not free_roam_events.is_empty()
	var hidden_after_start: bool = not main_ui.visible

	remove_child(main_ui)
	main_ui.free()
	await get_tree().process_frame

	assert_true(
		has_save_detected and not ctrl_before and ctrl_after and free_roam_emitted and hidden_after_start,
		"Wave 6B: MainMenuUI detects existing save, toggles Controls overlay, and transitions cleanly into Free Roam",
		"save=%s ctrl=%s->%s roam=%s hidden=%s" % [str(has_save_detected), str(ctrl_before), str(ctrl_after), str(free_roam_emitted), str(hidden_after_start)]
	)


func _collect_controls_of_type(node: Node, target_type: String, out: Array[Node]) -> void:
	if node.get_class() == target_type:
		out.append(node)
	for child: Node in node.get_children():
		_collect_controls_of_type(child, target_type, out)


func _test_four_menus_unified_tactical_stylebox_theme() -> void:
	var menu_scenes: Array[Dictionary] = [
		{"name": "UpgradeMenuUI", "path": "res://scenes/ui/upgrade_menu_ui.tscn"},
		{"name": "MemoryWebUI", "path": "res://scenes/ui/memory_web_ui.tscn"},
		{"name": "PauseMenuUI", "path": "res://scenes/ui/pause_menu_ui.tscn"},
		{"name": "MainMenuUI", "path": "res://scenes/ui/main_menu_ui.tscn"},
	]
	var failures: Array[String] = []
	var total_panels_checked: int = 0
	var total_buttons_checked: int = 0

	for spec: Dictionary in menu_scenes:
		var m_name: String = str(spec["name"])
		var packed: PackedScene = ResourceLoader.load(str(spec["path"])) as PackedScene
		if packed == null:
			failures.append("%s: load failed" % m_name)
			continue
		var inst: CanvasLayer = packed.instantiate() as CanvasLayer
		add_child(inst)
		await get_tree().process_frame

		var panels: Array[Node] = []
		var buttons: Array[Node] = []
		_collect_controls_of_type(inst, "PanelContainer", panels)
		_collect_controls_of_type(inst, "Button", buttons)

		if panels.is_empty():
			failures.append("%s: no PanelContainer" % m_name)
		if buttons.is_empty():
			failures.append("%s: no Button" % m_name)

		for p_node: Node in panels:
			var pc: PanelContainer = p_node as PanelContainer
			total_panels_checked += 1
			if not pc.has_theme_stylebox_override(&"panel"):
				failures.append("%s.%s: missing panel StyleBoxFlat override" % [m_name, pc.name])
				continue
			var sb: StyleBox = pc.get_theme_stylebox(&"panel")
			if not (sb is StyleBoxFlat):
				failures.append("%s.%s: panel stylebox is not StyleBoxFlat" % [m_name, pc.name])
			else:
				var flat: StyleBoxFlat = sb as StyleBoxFlat
				if flat.bg_color.r > 0.16 or flat.bg_color.g > 0.16 or flat.bg_color.b > 0.18:
					failures.append("%s.%s: panel bg not dark charcoal (%s)" % [m_name, pc.name, str(flat.bg_color)])
				if flat.corner_detail != 1:
					failures.append("%s.%s: missing sharp corner bevel (corner_detail=%d)" % [m_name, pc.name, flat.corner_detail])

		for b_node: Node in buttons:
			var btn: Button = b_node as Button
			total_buttons_checked += 1
			for st_name: StringName in [&"normal", &"hover", &"pressed", &"focus", &"disabled"]:
				if not btn.has_theme_stylebox_override(st_name):
					failures.append("%s.%s: missing %s StyleBoxFlat override" % [m_name, btn.name, String(st_name)])
					continue
				var b_sb: StyleBox = btn.get_theme_stylebox(st_name)
				if not (b_sb is StyleBoxFlat):
					failures.append("%s.%s: %s stylebox not StyleBoxFlat" % [m_name, btn.name, String(st_name)])
			var hover_flat: StyleBoxFlat = btn.get_theme_stylebox(&"hover") as StyleBoxFlat
			if hover_flat != null and hover_flat.border_color.r < 0.65:
				failures.append("%s.%s: hover border not crimson (%s)" % [m_name, btn.name, str(hover_flat.border_color)])

		remove_child(inst)
		inst.free()
	await get_tree().process_frame

	assert_true(
		failures.is_empty() and total_panels_checked >= 7 and total_buttons_checked >= 20,
		"Wave 6B: All 4 full-screen menus apply unified dark-charcoal & crimson StyleBoxFlat tactical themes (zero stock defaults)",
		"panels=%d buttons=%d failures=%s" % [total_panels_checked, total_buttons_checked, str(failures)]
	)


func _test_menu_hotkeys_pause_toggle_and_mouse_capture_restore() -> void:
	# 1. Verify InputMap bindings: upgrade_menu -> KEY_U (85), memory_web -> KEY_M (77).
	var upg_events: Array[InputEvent] = InputMap.action_get_events(&"upgrade_menu") if InputMap.has_action(&"upgrade_menu") else []
	var web_events: Array[InputEvent] = InputMap.action_get_events(&"memory_web") if InputMap.has_action(&"memory_web") else []
	var upg_is_u: bool = false
	var upg_has_m: bool = false
	for ev: InputEvent in upg_events:
		if ev is InputEventKey:
			var kev: InputEventKey = ev as InputEventKey
			var code: Key = kev.physical_keycode if kev.physical_keycode != KEY_NONE else kev.keycode
			if code == KEY_U:
				upg_is_u = true
			if code == KEY_M:
				upg_has_m = true
	var web_is_m: bool = false
	for ev: InputEvent in web_events:
		if ev is InputEventKey:
			var kev: InputEventKey = ev as InputEventKey
			var code: Key = kev.physical_keycode if kev.physical_keycode != KEY_NONE else kev.keycode
			if code == KEY_M:
				web_is_m = true

	assert_true(
		upg_is_u and not upg_has_m and web_is_m,
		"Critic #4: InputMap binds upgrade_menu strictly to KEY_U and memory_web to KEY_M",
		"upg_is_u=%s upg_has_m=%s web_is_m=%s" % [str(upg_is_u), str(upg_has_m), str(web_is_m)]
	)

	# 2. Live manhattan_slice.tscn hotkey dispatch: M opens MemoryWebUI (not UpgradeMenuUI),
	#    U toggles UpgradeMenuUI closed while paused, and closing either restores MOUSE_MODE_CAPTURED.
	var slice_packed: PackedScene = ResourceLoader.load("res://scenes/manhattan_slice.tscn") as PackedScene
	assert_true(slice_packed != null, "Critic #4: Load manhattan_slice.tscn for menu hotkey test")
	if slice_packed == null:
		return

	var slice_inst: Node3D = slice_packed.instantiate() as Node3D
	add_child(slice_inst)
	await step_physics(2)

	var upg_ui: UpgradeMenuUI = slice_inst.get_node_or_null("UI/UpgradeMenuUI") as UpgradeMenuUI
	var web_ui: MemoryWebUI = slice_inst.get_node_or_null("UI/MemoryWebUI") as MemoryWebUI
	var main_ui: MainMenuUI = slice_inst.get_node_or_null("UI/MainMenuUI") as MainMenuUI
	if main_ui != null:
		main_ui.close_menu()

	var sim_mouse: Array[Input.MouseMode] = [Input.MOUSE_MODE_CAPTURED]
	var get_mouse_cb: Callable = func() -> Input.MouseMode: return sim_mouse[0]
	var set_mouse_cb: Callable = func(m: Input.MouseMode) -> void: sim_mouse[0] = m
	if upg_ui != null:
		upg_ui._mouse_mode_getter = get_mouse_cb
		upg_ui._mouse_mode_setter = set_mouse_cb
	if web_ui != null:
		web_ui._mouse_mode_getter = get_mouse_cb
		web_ui._mouse_mode_setter = set_mouse_cb

	var push_key: Callable = func(k: Key) -> void:
		var ev := InputEventKey.new()
		ev.pressed = true
		ev.echo = false
		ev.keycode = k
		ev.physical_keycode = k
		get_viewport().push_input(ev)

	# Press M -> opens MemoryWebUI (NOT UpgradeMenuUI), pauses tree, frees mouse.
	push_key.call(KEY_M)
	await get_tree().process_frame
	var m_opened_web_only: bool = (
		web_ui != null and web_ui.visible
		and upg_ui != null and not upg_ui.visible
		and get_tree().paused
		and sim_mouse[0] == Input.MOUSE_MODE_VISIBLE
	)

	# Press M again while paused -> closes MemoryWebUI, unpauses tree, restores MOUSE_MODE_CAPTURED.
	push_key.call(KEY_M)
	await get_tree().process_frame
	var m_closed_restored: bool = (
		web_ui != null and not web_ui.visible
		and not get_tree().paused
		and sim_mouse[0] == Input.MOUSE_MODE_CAPTURED
	)

	# Press U -> opens UpgradeMenuUI, pauses tree, frees mouse.
	push_key.call(KEY_U)
	await get_tree().process_frame
	var u_opened_upg_only: bool = (
		upg_ui != null and upg_ui.visible
		and web_ui != null and not web_ui.visible
		and get_tree().paused
		and sim_mouse[0] == Input.MOUSE_MODE_VISIBLE
	)

	# Press U again while paused -> closes UpgradeMenuUI, unpauses tree, restores MOUSE_MODE_CAPTURED.
	push_key.call(KEY_U)
	await get_tree().process_frame
	var u_closed_restored: bool = (
		upg_ui != null and not upg_ui.visible
		and not get_tree().paused
		and sim_mouse[0] == Input.MOUSE_MODE_CAPTURED
	)

	# Mutual exclusivity: U opens UpgradeMenuUI -> pressing M while paused closes UpgradeMenuUI & opens MemoryWebUI -> M closes & restores capture.
	push_key.call(KEY_U)
	await get_tree().process_frame
	push_key.call(KEY_M)
	await get_tree().process_frame
	var switched_exclusively: bool = (
		upg_ui != null and not upg_ui.visible
		and web_ui != null and web_ui.visible
		and get_tree().paused
		and sim_mouse[0] == Input.MOUSE_MODE_VISIBLE
	)
	push_key.call(KEY_M)
	await get_tree().process_frame
	var switch_closed_restored: bool = (
		upg_ui != null and not upg_ui.visible
		and web_ui != null and not web_ui.visible
		and not get_tree().paused
		and sim_mouse[0] == Input.MOUSE_MODE_CAPTURED
	)

	get_tree().paused = false
	remove_child(slice_inst)
	slice_inst.free()
	await step_physics(2)

	assert_true(
		m_opened_web_only and m_closed_restored
		and u_opened_upg_only and u_closed_restored
		and switched_exclusively and switch_closed_restored,
		"Critic #4: M opens MemoryWebUI (not UpgradeMenuUI), U/M toggle cleanly while paused, menus stay mutually exclusive, and closing restores MOUSE_MODE_CAPTURED",
		"m_open=%s m_close=%s u_open=%s u_close=%s excl=%s excl_close=%s" % [
			str(m_opened_web_only), str(m_closed_restored), str(u_opened_upg_only),
			str(u_closed_restored), str(switched_exclusively), str(switch_closed_restored),
		]
	)
