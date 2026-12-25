class_name CaptureHarness
extends Node

## Declarative single-shot & batch multi-scenario capture + FPS benchmark harness for ManhattanSlice.
## Two-pass CLI parsing:
##   Pass 1: --hide-hud
##   Pass 2: --capture, --capture-scenario=<name>, --capture-batch=<csv|all>, --benchmark-fps
## Supports all 11 Prototype showcase & QA presets (1280x720 full window) plus extended JSON telemetry.

const ALL_SCENARIOS: PackedStringArray = [
	"default",
	"rooftop",
	"wall_sprint",
	"glide",
	"heavy_land",
	"power_claws",
	"power_blade",
	"power_whipfist",
	"vision_infected",
	"vision_thermal",
	"street_infected",
	"military_base",
	"vehicle_heli",
	"hud_wheel",
	"hero_closeup",
]

@export var capture_output_dir: String = "res://.tmp"
@export var capture_wait_frames: int = 20
@export var wall_sprint_capture_target_y: float = 10.0
@export var wall_sprint_capture_max_frames: int = 240
@export var glide_capture_hold_frames: int = 25
@export var heavy_land_post_impact_frames: int = 10
@export var benchmark_warmup_frames: int = 90
@export var benchmark_sample_frames: int = 120

var is_active: bool = false
var is_benchmark: bool = false
var hide_hud: bool = false

var _root_scene: Node3D = null
var _player: Player = null
var _env_dress: ManhattanCityBuilder = null
var _district_mgr: DistrictManager = null
var _mission_mgr: MissionManager = null
var _debug_hud: CanvasLayer = null
var _comfort_reticle: CanvasLayer = null
var _gameplay_hud: GameplayHUD = null
var _power_wheel: PowerWheelUI = null
var _main_menu: MainMenuUI = null

var _queue: PackedStringArray = PackedStringArray()
var _queue_idx: int = 0
var _is_default_flag_only: bool = false
var _current_scenario: String = ""
var _frames_elapsed: int = 0
var _phase_frames: int = 0
var _heavy_land_triggered: bool = false
var _capturing_now: bool = false
var _bench_samples: PackedFloat32Array = PackedFloat32Array()
var _bench_done: bool = false
var _override_cam: Camera3D = null
var _temp_actors: Array[Node] = []


func configure(
	root_scene: Node3D,
	player_node: Player,
	env_dress_node: ManhattanCityBuilder,
	district_mgr: DistrictManager,
	mission_mgr: MissionManager,
	debug_hud: CanvasLayer,
	comfort_reticle: CanvasLayer,
	gameplay_hud: GameplayHUD,
	power_wheel: PowerWheelUI,
	main_menu: MainMenuUI
) -> void:
	_root_scene = root_scene
	_player = player_node
	_env_dress = env_dress_node
	_district_mgr = district_mgr
	_mission_mgr = mission_mgr
	_debug_hud = debug_hud
	_comfort_reticle = comfort_reticle
	_gameplay_hud = gameplay_hud
	_power_wheel = power_wheel
	_main_menu = main_menu
	_parse_cli_args()
	if is_active:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		_freeze_scene_combat_for_capture()
		_apply_hud_visibility(false)
		if _main_menu != null:
			_main_menu.close_menu()
		_begin_current_scenario()
	elif is_benchmark:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		if _main_menu != null:
			_main_menu.close_menu()


func _exit_tree() -> void:
	_cleanup_scenario_state()


func _parse_cli_args() -> void:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	# Pass 1: detect --hide-hud before resolving filenames & queues.
	for arg: String in all_args:
		if arg == "--hide-hud":
			hide_hud = true
	# Pass 2: resolve capture / scenario / batch / benchmark modes.
	for arg: String in all_args:
		if arg.begins_with("--capture-batch="):
			var raw: String = arg.substr("--capture-batch=".length()).strip_edges()
			is_active = true
			_queue.clear()
			if raw == "all" or raw.is_empty():
				_queue = ALL_SCENARIOS.duplicate()
			else:
				for token: String in raw.split(","):
					var trimmed: String = token.strip_edges()
					if not trimmed.is_empty():
						_queue.append(trimmed)
		elif arg.begins_with("--capture-scenario="):
			var sc: String = arg.substr("--capture-scenario=".length()).strip_edges()
			if not sc.is_empty():
				is_active = true
				_queue = PackedStringArray([sc])
		elif arg == "--capture":
			is_active = true
			if _queue.is_empty():
				_queue = PackedStringArray(["default"])
				_is_default_flag_only = true
		elif arg == "--benchmark-fps":
			is_benchmark = true


func _apply_hud_visibility(force_show_gameplay_hud: bool) -> void:
	if _debug_hud != null:
		_debug_hud.visible = false
	if _comfort_reticle != null:
		_comfort_reticle.visible = (not hide_hud) or force_show_gameplay_hud
	if _gameplay_hud != null:
		_gameplay_hud.visible = force_show_gameplay_hud or (not hide_hud)


func _freeze_scene_combat_for_capture() -> void:
	# Keep live vehicles, AI actors, spawners, landmarks, and alert escalation deterministic during screenshot staging
	# (never affects normal gameplay, unit tests, or --benchmark-fps!).
	if _root_scene == null:
		return
	for sys_name: String in ["WorldSystems/AlertDirector", "WorldSystems/SkirmishDirector", "WorldSystems/PopulationSpawner"]:
		var sys_node: Node = _root_scene.get_node_or_null(sys_name)
		if sys_node != null:
			if "auto_tick" in sys_node:
				sys_node.set("auto_tick", false)
			sys_node.set_process(false)
			sys_node.set_physics_process(false)
			_freeze_combat_subtree(sys_node)
	for container_name: String in ["Vehicles", "Entities", "Landmarks"]:
		var root_node: Node = _root_scene.get_node_or_null(container_name)
		if root_node != null:
			_freeze_combat_subtree(root_node)
	_clear_active_projectiles(_root_scene)


func _freeze_combat_subtree(node: Node) -> void:
	if "ai_enabled" in node:
		node.set("ai_enabled", false)
	if (
		node is VehicleBase
		or node.is_in_group(&"vehicle")
		or node.is_in_group(&"ai_actor")
		or node.is_in_group(&"viral_detector")
		or node.name.begins_with("ViralDetector")
	):
		node.set_physics_process(false)
		node.set_process(false)
	for child: Node in node.get_children():
		_freeze_combat_subtree(child)


func _clear_active_projectiles(node: Node) -> void:
	if node == null or not is_instance_valid(node):
		return
	for child: Node in node.get_children():
		if not is_instance_valid(child):
			continue
		if (
			child is AiProjectile
			or child is VehicleBase.OrdnanceProjectile
			or child.name.begins_with("AiProjectile")
			or (child is Area3D and "source_node" in child)
		):
			child.queue_free()
		else:
			_clear_active_projectiles(child)


func _set_scene_heli_visible(vis: bool) -> void:
	if _root_scene == null:
		return
	var scene_heli: Node3D = _root_scene.get_node_or_null("Vehicles/BlackwatchHeli_01") as Node3D
	if scene_heli != null:
		scene_heli.visible = vis


func _cleanup_scenario_state() -> void:
	_release_inputs()
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_set_scene_heli_visible(true)
	if GameEventBus.instance != null and GameEventBus.instance.player_heavy_landed.is_connected(_on_heavy_landed):
		GameEventBus.instance.player_heavy_landed.disconnect(_on_heavy_landed)
	if _power_wheel != null and _power_wheel.is_open:
		_power_wheel.close_wheel()
	Engine.time_scale = 1.0
	if _override_cam != null and is_instance_valid(_override_cam):
		_override_cam.queue_free()
		_override_cam = null
	if _player != null and _player.visual_root != null and _player.visual_root.has_method("clear_action_animation"):
		_player.visual_root.call("clear_action_animation")
	if _player != null and _player.power_component != null:
		_player.power_component.equip_power(&"vision", &"normal")
	elif BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_active_power(&"vision", &"normal")
	elif GameEventBus.instance != null:
		GameEventBus.instance.vision_mode_changed.emit(&"normal")
	if _player != null and _player.camera != null:
		_player.camera.make_current()
	if _root_scene != null:
		var combat_vfx: Node = _root_scene.get_node_or_null("WorldSystems/CombatVfxSpawner")
		if combat_vfx != null and combat_vfx.has_method("clear_active_vfx"):
			combat_vfx.call("clear_active_vfx")
		var vfx_spawner: Node = _root_scene.get_node_or_null("VfxSpawner")
		if vfx_spawner != null:
			for vc: Node in vfx_spawner.get_children():
				vc.queue_free()
		_clear_active_projectiles(_root_scene)
	for node: Node in _temp_actors:
		if node != null and is_instance_valid(node):
			node.queue_free()
	_temp_actors.clear()


func _set_override_camera(cam_pos: Vector3, look_target: Vector3, fov_deg: float = 60.0) -> Camera3D:
	if _override_cam != null and is_instance_valid(_override_cam):
		_override_cam.queue_free()
	_override_cam = Camera3D.new()
	_override_cam.name = "CaptureOverrideCamera"
	_override_cam.fov = fov_deg
	_override_cam.near = 0.1
	_override_cam.far = 560.0
	_root_scene.add_child(_override_cam)
	_override_cam.global_position = cam_pos
	_override_cam.look_at(look_target, Vector3.UP)
	_override_cam.make_current()
	return _override_cam


func _reset_player_base(pos: Vector3, yaw_rad: float = 0.0, pitch_deg: float = -7.5) -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if _player == null:
		return
	_player.velocity = Vector3.ZERO
	_player.global_position = pos
	_player.body_pivot.rotation = Vector3(0.0, yaw_rad, 0.0)
	_player.set("_camera_pitch", deg_to_rad(pitch_deg))
	_player.camera_pivot.rotation = Vector3(deg_to_rad(pitch_deg), yaw_rad, 0.0)
	if _player.config != null and _player.camera != null:
		_player.set("_current_spring_length", _player.config.camera_spring_length)
		_player.camera.position = Vector3(0.0, 0.0, _player.config.camera_spring_length)
	_player.reset_visual_pose()
	if _player.visual_root != null and _player.visual_root.has_method("clear_action_animation"):
		_player.visual_root.call("clear_action_animation")
	_player.reset_camera_offset()
	_player.reset_camera_shake()
	_player.coyote_timer = 0.0
	_player.consume_glide_toggle()
	if _player.health_component != null:
		_player.health_component.reset_vitals()
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_alert_level(0, 0.0, Vector3.ZERO)
		BlacklightGameState.instance.set_disguise(&"alex")
	if _player.power_component != null:
		_player.power_component.equip_power(&"defensive", &"none")
		_player.power_component.select_power(&"fists")
		_player.power_component.equip_power(&"vision", &"normal")
	elif BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_active_power(&"vision", &"normal")
	if _player.state_machine != null:
		_player.state_machine.transition_to(&"IdleState")


func _begin_current_scenario() -> void:
	_cleanup_scenario_state()
	_freeze_scene_combat_for_capture()
	if _queue_idx >= _queue.size():
		get_tree().quit(0)
		return
	_current_scenario = _queue[_queue_idx]
	_frames_elapsed = 0
	_phase_frames = 0
	_heavy_land_triggered = false
	_capturing_now = false

	_apply_hud_visibility(_current_scenario == "hud_wheel")

	match _current_scenario:
		"default":
			_setup_default()
		"rooftop":
			_setup_rooftop()
		"wall_sprint":
			_setup_wall_sprint()
		"glide":
			_setup_glide()
		"heavy_land":
			_setup_heavy_land()
		"power_claws":
			_setup_power_claws()
		"power_blade":
			_setup_power_blade()
		"power_whipfist":
			_setup_power_whipfist()
		"vision_infected":
			_setup_vision_infected()
		"vision_thermal":
			_setup_vision_thermal()
		"street_infected":
			_setup_street_infected()
		"military_base":
			_setup_military_base()
		"vehicle_heli":
			_setup_vehicle_heli()
		"hud_wheel":
			_setup_hud_wheel()
		"hero_closeup":
			_setup_hero_closeup()
		_:
			_setup_default()


func _setup_default() -> void:
	_reset_player_base(Vector3(0.0, 0.05, 14.0), 0.0, -7.5)
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 0.05, 14.0), 1.0)


func _setup_hero_closeup() -> void:
	var spot := Vector3(7.8, 0.05, -4.0)
	_reset_player_base(spot, deg_to_rad(-18.0), -4.0)
	if _district_mgr != null:
		_district_mgr.update_player_position(spot, 1.0)
	_set_override_camera(Vector3(6.2, 1.46, -6.35), Vector3(8.4, 1.16, -3.5), 44.0)


func _setup_rooftop() -> void:
	var spot: Vector3 = _env_dress.get_rooftop_capture_spot() if _env_dress != null else Vector3(26.0, 46.05, -2.0)
	# Step near the northwest corner of the 46m hero roof for dramatic Manhattan skyline overhang.
	spot = Vector3(spot.x - 1.6, spot.y, spot.z - 1.8)
	var look_target: Vector3 = _env_dress.get_rooftop_look_target() if _env_dress != null else Vector3(-10.0, 26.0, -90.0)
	var dir: Vector3 = (look_target - (spot + Vector3(0.0, 1.6, 0.0))).normalized()
	var yaw: float = atan2(-dir.x, -dir.z)
	var pitch_deg: float = rad_to_deg(clampf(asin(clampf(dir.y, -0.85, 0.85)), -0.6, 0.4))
	_reset_player_base(spot, yaw, pitch_deg)
	_set_scene_heli_visible(false)
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 46.0, -48.0), 1.0)
	# Frame hero silhouette at roof edge overlooking skyline + single patrolling AH-64 Apache gunship.
	var heli_scene: PackedScene = ResourceLoader.load("res://scenes/vehicles/blackwatch_heli.tscn") as PackedScene
	if heli_scene != null:
		var heli: Node3D = heli_scene.instantiate() as Node3D
		if heli != null:
			heli.name = "CaptureRooftopHeli"
			if "ai_enabled" in heli:
				heli.set("ai_enabled", false)
			_root_scene.add_child(heli)
			heli.set_physics_process(false)
			heli.global_position = Vector3(-4.0, 44.5, -48.0)
			heli.rotation_degrees = Vector3(8.0, 145.0, -14.0)
			_temp_actors.append(heli)


func _setup_wall_sprint() -> void:
	var spawn: Vector3 = _env_dress.get_wall_sprint_spawn() if _env_dress != null else Vector3(13.5, 0.05, -2.0)
	var normal: Vector3 = _env_dress.get_wall_sprint_normal() if _env_dress != null else Vector3(-1.0, 0.0, 0.0)
	var into_wall: Vector3 = (-normal).normalized()
	var yaw: float = atan2(-into_wall.x, -into_wall.z)
	_reset_player_base(spawn, yaw, -6.0)
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(12.0, 10.0, -2.0), 1.0)


func _setup_glide() -> void:
	_reset_player_base(Vector3(0.0, 38.0, 26.0), 0.0, -10.0)
	_player.velocity = Vector3(0.0, -4.0, -12.0)
	_player.state_machine.transition_to(&"FallState")
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 38.0, 26.0), 1.0)


func _setup_heavy_land() -> void:
	_reset_player_base(Vector3(0.0, 36.0, 8.0), 0.0, -14.0)
	_player.state_machine.transition_to(&"FallState")
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 0.0, -20.0), 1.0)
	if GameEventBus.instance != null and not GameEventBus.instance.player_heavy_landed.is_connected(_on_heavy_landed):
		GameEventBus.instance.player_heavy_landed.connect(_on_heavy_landed)


func _setup_power_claws() -> void:
	# Hero w/ morphed obsidian Claws squaring off against 2.65m Hunter Brawler + overhead Apache in ochre smog.
	var spot: Vector3 = Vector3(0.0, 0.05, -82.0)
	_reset_player_base(spot, 0.0, -6.0)
	_set_scene_heli_visible(false)
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 0.0, -110.0), 1.0)
	if _player.power_component != null:
		_player.power_component.unlock_all_powers()
		_player.power_component.select_power(&"claws")
	if _player.visual_root != null and _player.visual_root.has_method("play_action_animation"):
		_player.visual_root.call("play_action_animation", "Claw_Combo_1", 0.35)

	var hunter_scene: PackedScene = ResourceLoader.load("res://scenes/entities/hunter_brawler.tscn") as PackedScene
	if hunter_scene != null:
		var hunter: Node3D = hunter_scene.instantiate() as Node3D
		if hunter != null:
			hunter.name = "CaptureHunter"
			_root_scene.add_child(hunter)
			hunter.set_physics_process(false)
			hunter.global_position = Vector3(0.5, 0.05, -86.2)
			hunter.rotation_degrees.y = 180.0
			_temp_actors.append(hunter)

	var heli_scene: PackedScene = ResourceLoader.load("res://scenes/vehicles/blackwatch_heli.tscn") as PackedScene
	if heli_scene != null:
		var heli: Node3D = heli_scene.instantiate() as Node3D
		if heli != null:
			heli.name = "CaptureActionHeli"
			if "ai_enabled" in heli:
				heli.set("ai_enabled", false)
			_root_scene.add_child(heli)
			heli.set_physics_process(false)
			heli.global_position = Vector3(-9.5, 16.5, -104.0)
			heli.rotation_degrees = Vector3(10.0, 158.0, -15.0)
			_temp_actors.append(heli)

	_set_override_camera(Vector3(3.6, 1.65, -78.8), Vector3(0.1, 1.45, -85.8), 54.0)


func _setup_power_blade() -> void:
	var spot: Vector3 = Vector3(0.0, 0.05, -18.0)
	_reset_player_base(spot, 0.0, -6.0)
	if _district_mgr != null:
		_district_mgr.update_player_position(spot, 1.0)
	if _player.power_component != null:
		_player.power_component.unlock_all_powers()
		_player.power_component.select_power(&"blade")
		_player.power_component.select_power(&"armor")
	if _player.visual_root != null and _player.visual_root.has_method("play_action_animation"):
		_player.visual_root.call("play_action_animation", "Blade_Combo_2", 0.25)
	# Heroic front-3/4 angle showcasing the morphed obsidian Blade arm + chitin Armor plates!
	_set_override_camera(Vector3(2.35, 1.55, -20.85), Vector3(-0.05, 1.05, -18.0), 48.0)


func _setup_power_whipfist() -> void:
	var spot: Vector3 = Vector3(0.0, 0.05, -18.0)
	_reset_player_base(spot, 0.0, -6.0)
	if _district_mgr != null:
		_district_mgr.update_player_position(spot, 1.0)
	if _player.power_component != null:
		_player.power_component.unlock_all_powers()
		_player.power_component.select_power(&"whipfist")
	if _player.visual_root != null:
		if _player.visual_root.has_method("trigger_whipfist_showcase"):
			_player.visual_root.call("trigger_whipfist_showcase")
		elif _player.visual_root.has_method("play_action_animation"):
			_player.visual_root.call("play_action_animation", "Whip_Lash", 0.15)
	_set_override_camera(Vector3(3.6, 1.70, -22.2), Vector3(0.0, 1.20, -20.2), 56.0)


func _setup_vision_infected() -> void:
	_reset_player_base(Vector3(4.5, 0.05, -88.0), deg_to_rad(14.0), -6.0)
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 0.0, -120.0), 1.0)
	if _player.power_component != null:
		_player.power_component.equip_power(&"vision", &"infected")
	elif BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_active_power(&"vision", &"infected")
	_set_override_camera(Vector3(7.5, 4.2, -78.0), Vector3(-5.0, 4.0, -108.0), 62.0)


func _setup_vision_thermal() -> void:
	_reset_player_base(Vector3(-2.5, 0.05, -26.0), deg_to_rad(-18.0), -6.0)
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 0.0, -35.0), 1.0)
	if _player.power_component != null:
		_player.power_component.equip_power(&"vision", &"thermal")
	elif BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_active_power(&"vision", &"thermal")
	_set_override_camera(Vector3(-9.5, 5.2, -16.5), Vector3(4.0, 2.4, -41.0), 60.0)


func _setup_street_infected() -> void:
	_reset_player_base(Vector3(4.5, 0.05, -88.0), deg_to_rad(14.0), -6.0)
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 0.0, -120.0), 1.0)
	_set_override_camera(Vector3(7.5, 4.2, -78.0), Vector3(-5.0, 4.0, -108.0), 62.0)


func _setup_military_base() -> void:
	_reset_player_base(Vector3(-2.5, 0.05, -26.0), deg_to_rad(-18.0), -6.0)
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 0.0, -35.0), 1.0)
	_set_override_camera(Vector3(-9.5, 5.2, -16.5), Vector3(4.0, 2.4, -41.0), 60.0)


func _setup_vehicle_heli() -> void:
	_reset_player_base(Vector3(0.0, 0.05, 14.0), 0.0, -7.5)
	_set_scene_heli_visible(false)
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 30.0, -58.0), 1.0)
	var heli_scene: PackedScene = ResourceLoader.load("res://scenes/vehicles/blackwatch_heli.tscn") as PackedScene
	var target_pos := Vector3(0.0, 34.0, -52.0)
	if heli_scene != null:
		var heli: Node3D = heli_scene.instantiate() as Node3D
		if heli != null:
			heli.name = "CaptureHeroHeli"
			if "ai_enabled" in heli:
				heli.set("ai_enabled", false)
			_root_scene.add_child(heli)
			heli.set_physics_process(false)
			heli.global_position = target_pos
			heli.rotation_degrees = Vector3(7.0, 142.0, -16.0)
			_temp_actors.append(heli)
	_set_override_camera(target_pos + Vector3(11.5, 2.8, 12.5), target_pos + Vector3(0.0, 0.4, 0.0), 50.0)


func _setup_hud_wheel() -> void:
	_reset_player_base(Vector3(0.0, 0.05, 10.0), 0.0, -7.5)
	if _district_mgr != null:
		_district_mgr.update_player_position(Vector3(0.0, 0.05, 10.0), 1.0)
	if _player.power_component != null:
		_player.power_component.unlock_all_powers()
		_player.power_component.select_power(&"claws")
	if _player.health_component != null:
		_player.health_component.add_critical_mass(1.0)
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.add_ep(4250)
		BlacklightGameState.instance.set_alert_level(2, 18.0, Vector3(0.0, 0.0, 10.0))
	if _mission_mgr != null and _mission_mgr.active_mission == null:
		_mission_mgr.start_mission(&"m01_outbreak_awakening")
	if _power_wheel != null:
		_power_wheel.open_wheel()
		# Restore Engine.time_scale to 1.0 while keeping wheel open so frame counter ticks normally!
		Engine.time_scale = 1.0


func _on_heavy_landed(world_pos: Vector3, _ratio: float) -> void:
	_heavy_land_triggered = true
	_phase_frames = 0
	if _player != null and _player.visual_root != null:
		if _player.visual_root.has_method("play_action_animation"):
			_player.visual_root.call("play_action_animation", "HeavyLand_3Pt", 0.35)
		_player.visual_root.set("_land_squash", 0.85)
	# Foreground-right crouched Alex silhouette unoccluded in front of left-background -2.4m obsidian spikes (heavy_land_spikes.jpg).
	_set_override_camera(world_pos + Vector3(-2.4, 1.25, 3.0), world_pos + Vector3(0.6, 1.15, -1.6), 56.0)


func _process(delta: float) -> void:
	if (is_active or is_benchmark) and Input.get_mouse_mode() != Input.MOUSE_MODE_VISIBLE:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if is_benchmark and not _bench_done:
		_step_benchmark(delta)
		return
	if not is_active or _capturing_now:
		return
	if _current_scenario in ["default", "rooftop", "power_claws", "power_blade", "power_whipfist", "vision_infected", "vision_thermal", "street_infected", "military_base", "vehicle_heli", "hud_wheel", "hero_closeup"]:
		_frames_elapsed += 1
		if _frames_elapsed >= capture_wait_frames:
			_capturing_now = true
			_capture_and_advance()
	elif _current_scenario == "heavy_land" and _heavy_land_triggered:
		_phase_frames += 1
		if _phase_frames >= heavy_land_post_impact_frames:
			_capturing_now = true
			_capture_and_advance()


func _physics_process(_delta: float) -> void:
	if not is_active or _capturing_now:
		return
	if _current_scenario == "wall_sprint":
		_step_wall_sprint()
	elif _current_scenario == "glide":
		_step_glide()
	elif _current_scenario == "heavy_land":
		_step_heavy_land()


func _step_wall_sprint() -> void:
	_frames_elapsed += 1
	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")

	if (
		_player != null
		and _player.state_machine.get_current_state_name() == &"WallSprintState"
		and _player.global_position.y >= wall_sprint_capture_target_y
	):
		# Angled 3/4 street-depth perspective from avenue roadway, clear of x=12.75m street lamps!
		var p: Vector3 = _player.global_position
		_set_override_camera(p + Vector3(-8.4, -0.6, 5.4), p + Vector3(-0.6, -0.4, -14.0), 62.0)
		_capturing_now = true
		_capture_and_advance()
		return

	if _frames_elapsed >= wall_sprint_capture_max_frames:
		_capturing_now = true
		_release_inputs()
		push_error("CaptureHarness: wall_sprint capture timed out.")
		get_tree().quit(1)


func _step_glide() -> void:
	_frames_elapsed += 1
	Input.action_press(&"move_forward")
	if _frames_elapsed == 1:
		var ev_down := InputEventAction.new()
		ev_down.action = &"jump"
		ev_down.pressed = true
		Input.parse_input_event(ev_down)
	elif _frames_elapsed == 2:
		var ev_up := InputEventAction.new()
		ev_up.action = &"jump"
		ev_up.pressed = false
		Input.parse_input_event(ev_up)

	if _player != null and _player.state_machine.get_current_state_name() == &"GlideState":
		_phase_frames += 1
		if _phase_frames >= glide_capture_hold_frames:
			var gp: Vector3 = _player.global_position
			_set_override_camera(gp + Vector3(2.8, 1.35, 3.8), gp + Vector3(-0.2, 0.65, -2.5), 60.0)
			_capturing_now = true
			_capture_and_advance()
			return

	if _frames_elapsed >= wall_sprint_capture_max_frames:
		_capturing_now = true
		_release_inputs()
		push_error("CaptureHarness: glide capture timed out.")
		get_tree().quit(1)


func _step_heavy_land() -> void:
	_frames_elapsed += 1
	if _heavy_land_triggered:
		return
	if _frames_elapsed >= wall_sprint_capture_max_frames:
		_capturing_now = true
		_release_inputs()
		push_error("CaptureHarness: heavy_land capture timed out.")
		get_tree().quit(1)


func _release_inputs() -> void:
	for action: StringName in [&"move_forward", &"sprint", &"jump"]:
		if Input.is_action_pressed(action):
			Input.action_release(action)


func _resolve_output_names() -> Dictionary:
	var suffix: String = "_clean" if (hide_hud and _current_scenario != "hud_wheel") else ""
	if _current_scenario == "default" and _is_default_flag_only and suffix.is_empty():
		return {"img": "frame_check.png", "json": "frame_state.json"}
	return {
		"img": "frame_%s%s.png" % [_current_scenario, suffix],
		"json": "frame_%s%s.json" % [_current_scenario, suffix],
	}


func _capture_and_advance() -> void:
	await RenderingServer.frame_post_draw
	await RenderingServer.frame_post_draw
	_release_inputs()

	var abs_dir: String = ProjectSettings.globalize_path(capture_output_dir)
	var mk_err: Error = DirAccess.make_dir_recursive_absolute(abs_dir)
	if mk_err != OK:
		push_error("CaptureHarness: failed to create capture dir '%s'" % abs_dir)
		get_tree().quit(1)
		return

	var viewport_tex: ViewportTexture = get_viewport().get_texture()
	if viewport_tex == null:
		push_error("CaptureHarness: viewport texture unavailable under --headless")
		get_tree().quit(1)
		return
	var image: Image = viewport_tex.get_image()
	if image == null or image.is_empty():
		push_error("CaptureHarness: captured viewport image is empty")
		get_tree().quit(1)
		return

	var names: Dictionary = _resolve_output_names()
	var img_path: String = abs_dir.path_join(str(names["img"]))
	var save_err: Error = image.save_png(img_path)
	if save_err != OK:
		push_error("CaptureHarness: failed to save screenshot '%s'" % img_path)
		get_tree().quit(1)
		return

	var payload: Dictionary = _build_telemetry_payload()
	var json_path: String = abs_dir.path_join(str(names["json"]))
	var file: FileAccess = FileAccess.open(json_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(payload, "\t") + "\n")
		file.close()

	print("CAPTURE_OK: scenario=%s img=%s" % [_current_scenario, img_path])
	_queue_idx += 1
	if _queue_idx < _queue.size():
		_begin_current_scenario()
	else:
		_cleanup_scenario_state()
		get_tree().quit(0)


func _build_telemetry_payload() -> Dictionary:
	var telemetry: Dictionary = _player.get_telemetry() if _player != null else {}
	var pos: Vector3 = telemetry.get("position", Vector3.ZERO) as Vector3
	var normal: Vector3 = telemetry.get("wall_normal", Vector3.ZERO) as Vector3
	var ai_counts: Dictionary = _count_ai_by_faction()
	var gs: BlacklightGameState = BlacklightGameState.instance
	var draw_calls: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
	var primitives: int = RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
	return {
		"scene": "manhattan_slice",
		"scenario": _current_scenario,
		"hide_hud": hide_hud,
		"fps": Engine.get_frames_per_second(),
		"frames_waited": _frames_elapsed,
		"state": telemetry.get("state", "Unknown"),
		"position": [pos.x, pos.y, pos.z],
		"horizontal_speed": telemetry.get("horizontal_speed", 0.0),
		"vertical_speed": telemetry.get("vertical_speed", 0.0),
		"is_on_floor": telemetry.get("is_on_floor", false),
		"is_sprinting": telemetry.get("is_sprinting", false),
		"fov": telemetry.get("fov", 78.0),
		"jump_charge_ratio": telemetry.get("jump_charge_ratio", 0.0),
		"wall_reattach_cooldown": telemetry.get("wall_reattach_cooldown", 0.0),
		"wall_chest_hit": telemetry.get("wall_chest_hit", false),
		"wall_foot_hit": telemetry.get("wall_foot_hit", false),
		"wall_normal": [normal.x, normal.y, normal.z],
		"air_dashes_remaining": telemetry.get("air_dashes_remaining", 0),
		"last_impact_speed": telemetry.get("last_impact_speed", 0.0),
		"comfort_mode": telemetry.get("comfort_mode", false),
		"camera_roll": telemetry.get("camera_roll", 0.0),
		"active_power": telemetry.get("active_power", "fists"),
		"active_defense": telemetry.get("active_defense", "none"),
		"vision_mode": String(gs.active_vision_mode) if gs != null else "normal",
		"disguise_id": String(gs.active_disguise_id) if gs != null else "alex",
		"alert_level": gs.alert_level if gs != null else 0,
		"zone_id": String(_district_mgr.current_zone_id) if _district_mgr != null else "yellow_quarantine",
		"active_mission": String(_mission_mgr.active_mission.mission_id) if (_mission_mgr != null and _mission_mgr.active_mission != null) else "",
		"ai_counts_by_faction": ai_counts,
		"draw_calls": draw_calls,
		"primitives": primitives,
		"idle_hero_emission": 0.0,
	}


func _count_ai_by_faction() -> Dictionary:
	var counts: Dictionary = {"civilian": 0, "blackwatch": 0, "infected": 0}
	var tree: SceneTree = get_tree()
	if tree == null:
		return counts
	for node: Node in tree.get_nodes_in_group(&"ai_actor"):
		if node != null and is_instance_valid(node) and node.has_method("get_faction"):
			var fac: String = String(node.call("get_faction"))
			counts[fac] = int(counts.get(fac, 0)) + 1
	return counts


func _step_benchmark(delta: float) -> void:
	_frames_elapsed += 1
	if _frames_elapsed <= benchmark_warmup_frames:
		return
	_bench_samples.append(maxf(delta, 0.0001))
	if _bench_samples.size() < benchmark_sample_frames:
		return
	_bench_done = true
	var fps_vals: Array[float] = []
	var sum_fps: float = 0.0
	for d: float in _bench_samples:
		var f: float = 1.0 / d
		fps_vals.append(f)
		sum_fps += f
	fps_vals.sort()
	var n: int = fps_vals.size()
	var avg_fps: float = sum_fps / float(maxi(n, 1))
	var min_fps: float = fps_vals[0]
	var max_fps: float = fps_vals[n - 1]
	var p1_idx: int = clampi(int(floor(float(n) * 0.01)), 0, n - 1)
	var p1_fps: float = fps_vals[p1_idx]
	var vp_size: Vector2 = get_viewport().get_visible_rect().size
	var res_str: String = "%dx%d" % [int(vp_size.x), int(vp_size.y)]

	var abs_dir: String = ProjectSettings.globalize_path(capture_output_dir)
	DirAccess.make_dir_recursive_absolute(abs_dir)
	var json_path: String = abs_dir.path_join("fps_benchmark.json")
	var payload: Dictionary = {
		"avg_fps": snappedf(avg_fps, 0.01),
		"min_fps": snappedf(min_fps, 0.01),
		"p1_fps": snappedf(p1_fps, 0.01),
		"max_fps": snappedf(max_fps, 0.01),
		"samples": n,
		"resolution": res_str,
		"draw_calls": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME),
		"primitives": RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME),
	}
	var file: FileAccess = FileAccess.open(json_path, FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(payload, "\t") + "\n")
		file.close()
	print("FPS_BENCHMARK: avg=%.1f min=%.1f p1=%.1f max=%.1f samples=%d res=%s" % [avg_fps, min_fps, p1_fps, max_fps, n, res_str])
	get_tree().quit(0)
