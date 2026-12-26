extends Node3D

## Full Prototype (2009) Open-World Manhattan Controller:
## - Builds remodeled Manhattan architecture & zone dressing via ManhattanCityBuilder
## - Connects WorldEnvironment & FloorMesh into DistrictManager (overcast <-> Red Zone smog sky)
## - Wires MainMenu, PauseMenu, UpgradeMenu (U), MemoryWeb (M), Quick Save/Load (F5/F9)
## - Delegates all CLI capture (--capture, --capture-scenario=, --capture-batch=, --hide-hud, --benchmark-fps)
##   cleanly to CaptureHarness while keeping deterministic behavior during automated runs.

@onready var world_environment: WorldEnvironment = $WorldEnvironment
@onready var floor_mesh: MeshInstance3D = $Floor/FloorMesh
@onready var buildings_root: Node3D = $Buildings
@onready var player: Player = $Player
@onready var env_dress: ManhattanCityBuilder = $EnvironmentDress
@onready var debug_hud: CanvasLayer = $DebugHUD
@onready var comfort_reticle: CanvasLayer = $ComfortReticle
@onready var capture_harness: CaptureHarness = $CaptureHarness

@onready var district_manager: DistrictManager = $WorldSystems/DistrictManager
@onready var alert_director: AlertDirector = $WorldSystems/AlertDirector
@onready var web_manager: MemoryWebManager = $WorldSystems/MemoryWebManager
@onready var population_spawner: PopulationSpawner = $WorldSystems/PopulationSpawner
@onready var traffic_director: TrafficDirector = $WorldSystems/TrafficDirector
@onready var skirmish_director: SkirmishDirector = $WorldSystems/SkirmishDirector
@onready var mission_manager: MissionManager = $WorldSystems/MissionManager
@onready var side_event_manager: SideEventManager = $WorldSystems/SideEventManager
@onready var upgrade_manager: UpgradeManager = $WorldSystems/UpgradeManager
@onready var combat_vfx_spawner: CombatVfxSpawner = $WorldSystems/CombatVfxSpawner
@onready var audio_director: AudioDirector = $WorldSystems/AudioDirector

var save_manager: SaveManager = null

@onready var gameplay_hud: GameplayHUD = $UI/GameplayHUD
@onready var power_wheel_ui: PowerWheelUI = $UI/PowerWheelUI
@onready var upgrade_menu_ui: UpgradeMenuUI = $UI/UpgradeMenuUI
@onready var memory_web_ui: MemoryWebUI = $UI/MemoryWebUI
@onready var pause_menu_ui: PauseMenuUI = $UI/PauseMenuUI
@onready var main_menu_ui: MainMenuUI = $UI/MainMenuUI


func _ready() -> void:
	save_manager = _resolve_save_manager()
	if env_dress != null:
		env_dress.build_all(floor_mesh, buildings_root, player)

	# Explicitly bind WorldEnvironment (smog_sky_atmosphere) & FloorMesh to DistrictManager.
	if district_manager != null:
		district_manager.bind_world_environment(world_environment, true)
		district_manager._floor_mesh = floor_mesh
		if player != null:
			district_manager.update_player_position(player.global_position, 1.0)

	# Keep DebugHUD cleanly off by default in full Manhattan play (F3 still toggles it on anytime).
	if debug_hud != null:
		debug_hud.visible = false

	_wire_ui_menus()

	if capture_harness != null:
		capture_harness.configure(
			self,
			player,
			env_dress,
			district_manager,
			mission_manager,
			debug_hud,
			comfort_reticle,
			gameplay_hud,
			power_wheel_ui,
			main_menu_ui
		)

	var is_automated_capture_or_headless: bool = (
		DisplayServer.get_name() == "headless"
		or (capture_harness != null and capture_harness.is_active)
	)
	if is_automated_capture_or_headless:
		# Keep curated scene deterministic during automated captures and headless tests.
		if population_spawner != null:
			population_spawner.auto_tick = false
		if traffic_director != null:
			traffic_director.auto_tick = false
		if skirmish_director != null:
			skirmish_director.auto_trigger_border_skirmishes = false
		if main_menu_ui != null:
			main_menu_ui.close_menu()


func _wire_ui_menus() -> void:
	if main_menu_ui != null:
		if not main_menu_ui.new_game_requested.is_connected(_on_new_game_requested):
			main_menu_ui.new_game_requested.connect(_on_new_game_requested)
		if not main_menu_ui.continue_requested.is_connected(_on_continue_requested):
			main_menu_ui.continue_requested.connect(_on_continue_requested)
		if not main_menu_ui.free_roam_requested.is_connected(_on_free_roam_requested):
			main_menu_ui.free_roam_requested.connect(_on_free_roam_requested)
		if not main_menu_ui.quit_requested.is_connected(_on_quit_requested):
			main_menu_ui.quit_requested.connect(_on_quit_requested)

	if pause_menu_ui != null:
		if not pause_menu_ui.open_upgrades_requested.is_connected(_on_open_upgrades):
			pause_menu_ui.open_upgrades_requested.connect(_on_open_upgrades)
		if not pause_menu_ui.open_web_requested.is_connected(_on_open_web):
			pause_menu_ui.open_web_requested.connect(_on_open_web)
		if not pause_menu_ui.restart_mission_requested.is_connected(_on_restart_mission):
			pause_menu_ui.restart_mission_requested.connect(_on_restart_mission)
		if not pause_menu_ui.quit_to_title_requested.is_connected(_on_quit_to_title):
			pause_menu_ui.quit_to_title_requested.connect(_on_quit_to_title)

	if upgrade_menu_ui != null and not upgrade_menu_ui.switch_to_web_requested.is_connected(_on_open_web):
		upgrade_menu_ui.switch_to_web_requested.connect(_on_open_web)
	if memory_web_ui != null and not memory_web_ui.switch_to_upgrades_requested.is_connected(_on_open_upgrades):
		memory_web_ui.switch_to_upgrades_requested.connect(_on_open_upgrades)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_ev: InputEventKey = event as InputEventKey
	if not key_ev.pressed or key_ev.echo:
		return

	match key_ev.keycode:
		KEY_F5:
			var sm: SaveManager = _resolve_save_manager()
			if sm != null and player != null:
				sm.save_game("slot_0", {
					"player_position": player.global_position,
					"player_pos": player.global_position,
					"player_yaw": player.rotation.y,
				})
		KEY_F9:
			var sm: SaveManager = _resolve_save_manager()
			if sm != null:
				var loaded: Dictionary = sm.load_game("slot_0")
				_restore_player_from_save(loaded)


func _resolve_save_manager() -> SaveManager:
	if save_manager != null and is_instance_valid(save_manager):
		return save_manager
	if SaveManager.instance != null and is_instance_valid(SaveManager.instance):
		save_manager = SaveManager.instance
		return save_manager
	var tree: SceneTree = get_tree()
	if tree != null:
		var autoload_node: SaveManager = tree.root.get_node_or_null("SaveSystem") as SaveManager
		if autoload_node != null:
			save_manager = autoload_node
			return save_manager
		var grouped: Array[Node] = tree.get_nodes_in_group(&"save_manager")
		if not grouped.is_empty() and grouped[0] is SaveManager:
			save_manager = grouped[0] as SaveManager
			return save_manager
	var legacy_node: SaveManager = get_node_or_null("WorldSystems/SaveManager") as SaveManager
	if legacy_node != null:
		save_manager = legacy_node
	return save_manager


func _on_new_game_requested() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()
	if upgrade_manager != null:
		upgrade_manager.recompute_modifiers_from_game_state()
	if player != null and player.health_component != null:
		player.health_component.reset_vitals()
	if mission_manager != null:
		mission_manager.start_mission(&"m01_outbreak_awakening")
	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _on_continue_requested() -> void:
	# MainMenuUI._on_continue_pressed() is the single authoritative caller of SaveManager.load_game("slot_0"),
	# which already restores player transform, destroyed landmarks, active mission, and emits load_completed.
	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _on_free_roam_requested() -> void:
	if player != null and player.power_component != null:
		player.power_component.unlock_all_powers()
	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _on_quit_requested() -> void:
	get_tree().quit(0)


func _on_open_upgrades() -> void:
	if pause_menu_ui != null and pause_menu_ui.is_paused_open:
		pause_menu_ui.close_pause()
	if memory_web_ui != null and memory_web_ui.visible:
		memory_web_ui.close_menu()
	if upgrade_menu_ui != null:
		upgrade_menu_ui.open_menu()


func _on_open_web() -> void:
	if pause_menu_ui != null and pause_menu_ui.is_paused_open:
		pause_menu_ui.close_pause()
	if upgrade_menu_ui != null and upgrade_menu_ui.visible:
		upgrade_menu_ui.close_menu()
	if memory_web_ui != null:
		memory_web_ui.open_menu()


func _on_restart_mission() -> void:
	if mission_manager == null:
		return
	var target_id: StringName = mission_manager.active_mission.mission_id if mission_manager.active_mission != null else &"m01_outbreak_awakening"
	mission_manager.start_mission(target_id)


func _on_quit_to_title() -> void:
	if pause_menu_ui != null and pause_menu_ui.is_paused_open:
		pause_menu_ui.close_pause()
	if main_menu_ui != null:
		main_menu_ui.open_menu()


func _restore_player_from_save(loaded: Dictionary) -> void:
	if player == null or loaded.is_empty():
		return
	var ws_v: Variant = loaded.get("world_state", {})
	if ws_v is Dictionary:
		var ws: Dictionary = ws_v as Dictionary
		var pos_v: Variant = ws.get("player_position", ws.get("player_pos", null))
		if pos_v is Vector3:
			player.global_position = pos_v as Vector3
			player.velocity = Vector3.ZERO
