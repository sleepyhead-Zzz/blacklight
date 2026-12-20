extends Node3D

## Post-apocalyptic Manhattan dusk gym controller:
## delegates environment dressing to CityVisualBuilder and handles --capture / --capture-scenario / --hide-hud.

@export var capture_wait_frames: int = 24
@export var capture_output_dir: String = "res://.tmp"
@export var capture_image_name: String = "frame_check.png"
@export var capture_state_name: String = "frame_state.json"
@export var wall_sprint_capture_target_y: float = 10.0
@export var wall_sprint_capture_max_frames: int = 240
@export var glide_capture_hold_frames: int = 25
@export var heavy_land_post_impact_frames: int = 10

@onready var floor_mesh: MeshInstance3D = $Floor/FloorMesh
@onready var buildings_root: Node3D = $Buildings
@onready var player: Player = $Player
@onready var env_dress: CityVisualBuilder = $EnvironmentDress
@onready var debug_hud: CanvasLayer = $DebugHUD
@onready var comfort_reticle: CanvasLayer = $ComfortReticle

var _capture_enabled: bool = false
var _hide_hud: bool = false
var _capture_scenario: String = ""
var _active_image_name: String = "frame_check.png"
var _active_state_name: String = "frame_state.json"
var _frames_elapsed: int = 0
var _scenario_phase_frames: int = 0
var _heavy_land_triggered: bool = false
var _capture_started: bool = false
var _showcase_cam: Camera3D


func _ready() -> void:
	if env_dress != null:
		env_dress.build_all(floor_mesh, buildings_root, player)
	_parse_capture_args()
	if _hide_hud:
		if debug_hud != null:
			debug_hud.visible = false
		if comfort_reticle != null:
			comfort_reticle.visible = false
	if _capture_scenario == "wall_sprint":
		_setup_wall_sprint_scenario()
	elif _capture_scenario == "glide":
		_setup_glide_scenario()
	elif _capture_scenario == "heavy_land":
		_setup_heavy_land_scenario()
	elif _capture_scenario == "showcase_street":
		_setup_showcase_street_scenario()
	elif _capture_scenario == "showcase_closeup":
		_setup_showcase_closeup_scenario()


func _exit_tree() -> void:
	if GameEventBus.instance != null and GameEventBus.instance.player_heavy_landed.is_connected(_on_capture_heavy_landed):
		GameEventBus.instance.player_heavy_landed.disconnect(_on_capture_heavy_landed)


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventKey:
		var key_ev := event as InputEventKey
		if key_ev.pressed and not key_ev.echo and key_ev.keycode == KEY_F6:
			get_tree().change_scene_to_file("res://scenes/manhattan_slice.tscn")


func _parse_capture_args() -> void:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg in all_args:
		if arg == "--hide-hud":
			_hide_hud = true
	var suffix := "_clean" if _hide_hud else ""
	for arg in all_args:
		if arg.begins_with("--capture-scenario="):
			_capture_scenario = arg.substr("--capture-scenario=".length())
			_capture_enabled = true
			_active_image_name = "frame_%s%s.png" % [_capture_scenario, suffix]
			_active_state_name = "frame_%s%s.json" % [_capture_scenario, suffix]
		elif arg == "--capture":
			if _capture_scenario.is_empty():
				_capture_scenario = "default"
			_capture_enabled = true
			_active_image_name = capture_image_name if suffix.is_empty() else "frame_default%s.png" % suffix
			_active_state_name = capture_state_name if suffix.is_empty() else "frame_default%s.json" % suffix


func _setup_wall_sprint_scenario() -> void:
	if player == null:
		return
	# Place player 4m in front of Building_07_60m (+Z face at z=27.0) facing -Z.
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(38.0, 0.05, 31.0)
	player.body_pivot.rotation = Vector3.ZERO
	player.camera_pivot.rotation.y = 0.0


func _setup_glide_scenario() -> void:
	if player == null:
		return
	player.velocity = Vector3(0.0, -5.0, -10.0)
	player.global_position = Vector3(0.0, 35.0, 20.0)
	player.body_pivot.rotation = Vector3.ZERO
	player.camera_pivot.rotation.y = 0.0
	player.coyote_timer = 0.0
	player.state_machine.transition_to(&"FallState")


func _setup_heavy_land_scenario() -> void:
	if player == null:
		return
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(0.0, 35.0, 6.0)
	player.body_pivot.rotation = Vector3.ZERO
	player.camera_pivot.rotation.y = 0.0
	player.coyote_timer = 0.0
	player.state_machine.transition_to(&"FallState")
	if GameEventBus.instance != null and not GameEventBus.instance.player_heavy_landed.is_connected(_on_capture_heavy_landed):
		GameEventBus.instance.player_heavy_landed.connect(_on_capture_heavy_landed)


func _setup_showcase_street_scenario() -> void:
	if player == null:
		return
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(0.0, 0.05, -0.5)
	player.body_pivot.rotation = Vector3.ZERO
	if player.visual_root.has_method("set_showcase_pose"):
		player.visual_root.call("set_showcase_pose", "hero_flare")

	_showcase_cam = Camera3D.new()
	_showcase_cam.fov = 58.0
	_showcase_cam.near = 0.1
	_showcase_cam.far = 520.0
	add_child(_showcase_cam)
	_showcase_cam.global_position = Vector3(-3.8, 1.55, 6.2)
	_showcase_cam.look_at(Vector3(0.4, 3.8, -14.0), Vector3.UP)
	_showcase_cam.make_current()


func _setup_showcase_closeup_scenario() -> void:
	if player == null:
		return
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(0.0, 0.05, 0.0)
	player.body_pivot.rotation = Vector3.ZERO
	if player.visual_root.has_method("set_showcase_pose"):
		player.visual_root.call("set_showcase_pose", "hero_flare")

	_showcase_cam = Camera3D.new()
	_showcase_cam.fov = 42.0
	_showcase_cam.near = 0.1
	_showcase_cam.far = 400.0
	add_child(_showcase_cam)
	# Dramatic 3/4 rear-side hero framing showcasing hood, crimson collar, suit veins, and erupting tendrils.
	_showcase_cam.global_position = Vector3(1.55, 1.55, 2.35)
	_showcase_cam.look_at(Vector3(0.0, 1.28, -0.15), Vector3.UP)
	_showcase_cam.make_current()


func _on_capture_heavy_landed(_world_position: Vector3, _impact_ratio: float) -> void:
	_heavy_land_triggered = true
	_scenario_phase_frames = 0


func _process(_delta: float) -> void:
	if not _capture_enabled or _capture_started:
		return
	if _capture_scenario == "default" or _capture_scenario == "showcase_street" or _capture_scenario == "showcase_closeup":
		_frames_elapsed += 1
		var wait_target := 36 if _capture_scenario.begins_with("showcase_") else capture_wait_frames
		if _frames_elapsed >= wait_target:
			_capture_started = true
			_perform_capture_and_quit()


func _physics_process(_delta: float) -> void:
	if not _capture_enabled or _capture_started:
		return
	if _capture_scenario == "wall_sprint":
		_step_wall_sprint_capture()
	elif _capture_scenario == "glide":
		_step_glide_capture()
	elif _capture_scenario == "heavy_land":
		_step_heavy_land_capture()


func _step_wall_sprint_capture() -> void:
	_frames_elapsed += 1
	Input.action_press(&"move_forward")
	Input.action_press(&"sprint")

	if (
		player != null
		and player.state_machine.get_current_state_name() == &"WallSprintState"
		and player.global_position.y >= wall_sprint_capture_target_y
	):
		_capture_started = true
		_perform_capture_and_quit()
		return

	if _frames_elapsed >= wall_sprint_capture_max_frames:
		_capture_started = true
		_release_capture_inputs()
		push_error("GymController: wall_sprint capture timed out before reaching WallSprintState target height.")
		get_tree().quit(1)


func _step_glide_capture() -> void:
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

	if player != null and player.state_machine.get_current_state_name() == &"GlideState":
		_scenario_phase_frames += 1
		if _scenario_phase_frames >= glide_capture_hold_frames:
			_capture_started = true
			_perform_capture_and_quit()
			return

	if _frames_elapsed >= wall_sprint_capture_max_frames:
		_capture_started = true
		_release_capture_inputs()
		push_error("GymController: glide capture timed out before settling in GlideState.")
		get_tree().quit(1)


func _step_heavy_land_capture() -> void:
	_frames_elapsed += 1
	if _heavy_land_triggered:
		_scenario_phase_frames += 1
		if _scenario_phase_frames >= heavy_land_post_impact_frames:
			_capture_started = true
			_perform_capture_and_quit()
			return

	if _frames_elapsed >= wall_sprint_capture_max_frames:
		_capture_started = true
		_release_capture_inputs()
		push_error("GymController: heavy_land capture timed out before player_heavy_landed fired.")
		get_tree().quit(1)


func _release_capture_inputs() -> void:
	for action in [&"move_forward", &"sprint", &"jump"]:
		if Input.is_action_pressed(action):
			Input.action_release(action)


func _perform_capture_and_quit() -> void:
	await RenderingServer.frame_post_draw
	_release_capture_inputs()

	var abs_dir := ProjectSettings.globalize_path(capture_output_dir)
	var mk_err := DirAccess.make_dir_recursive_absolute(abs_dir)
	if mk_err != OK:
		push_error("GymController: failed to create capture dir '%s' (err=%d)" % [abs_dir, mk_err])
		get_tree().quit(1)
		return

	var viewport_tex := get_viewport().get_texture()
	if viewport_tex == null:
		push_error("GymController: viewport texture unavailable (avoid --capture under --headless)")
		get_tree().quit(1)
		return
	var image := viewport_tex.get_image()
	if image == null or image.is_empty():
		push_error("GymController: captured viewport image is empty")
		get_tree().quit(1)
		return
	var img_path := abs_dir.path_join(_active_image_name)
	var save_err := image.save_png(img_path)
	if save_err != OK:
		push_error("GymController: failed to save screenshot '%s' (err=%d)" % [img_path, save_err])
		get_tree().quit(1)
		return

	var telemetry := player.get_telemetry() if player != null else {}
	var pos: Vector3 = telemetry.get("position", Vector3.ZERO)
	var normal: Vector3 = telemetry.get("wall_normal", Vector3.ZERO)
	var payload := {
		"scenario": _capture_scenario,
		"hide_hud": _hide_hud,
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
	}

	var json_path := abs_dir.path_join(_active_state_name)
	var file := FileAccess.open(json_path, FileAccess.WRITE)
	if file == null:
		push_error("GymController: failed to open state file '%s'" % json_path)
		get_tree().quit(1)
		return
	file.store_string(JSON.stringify(payload, "\t") + "\n")
	file.close()

	get_tree().quit(0)
