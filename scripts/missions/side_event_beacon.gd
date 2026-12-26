class_name SideEventBeacon
extends Node3D

## World-triggerable 3D tactical beacon for Prototype Side Events.
## - Collider-free floating tactical ring & subtle translucent marker pillar under VisualRoot.
## - Non-solid proximity check (+ optional Area3D sensor on layer 0) notifies GameplayHUD
##   with `[E] START <EVENT>` and triggers SideEventManager.start_event(event_id) via interact().
## - Automatically hides visuals during capture freeze / --hide-hud or while an event is active.

@export var event_id: StringName = &"ev_glide_target"
@export var event_title: String = "ROOFTOP GLIDE BULLSEYE"
@export var accent_color: Color = Color(0.92, 0.58, 0.14, 1.0)
@export var trigger_radius: float = 4.2
@export var beacon_height: float = 7.2

var _visual_root: Node3D = null
var _core_mesh: MeshInstance3D = null
var _ring_mesh: MeshInstance3D = null
var _pillar_mesh: MeshInstance3D = null
var _sensor_area: Area3D = null
var _player_in_range: bool = false
var _showing_prompt: bool = false
var _anim_time: float = 0.0
var _hide_in_capture: bool = false


func _enter_tree() -> void:
	add_to_group(&"side_event_beacon")
	add_to_group(&"interactable")


func _ready() -> void:
	_detect_capture_or_hide_hud()
	_build_visuals()
	_build_sensor()
	_update_visual_visibility()


func _exit_tree() -> void:
	_clear_hud_prompt()


func _detect_capture_or_hide_hud() -> void:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg: String in all_args:
		if (
			arg == "--hide-hud"
			or arg == "--capture"
			or arg.begins_with("--capture-scenario=")
			or arg.begins_with("--capture-batch=")
		):
			_hide_in_capture = true
			return


func _is_capture_frozen() -> bool:
	if _hide_in_capture:
		return true
	var tree: SceneTree = get_tree()
	if tree == null or tree.current_scene == null:
		return false
	var harness: Node = tree.current_scene.get_node_or_null("CaptureHarness")
	if harness != null and "is_active" in harness and bool(harness.get("is_active")):
		return true
	return false


func _build_visuals() -> void:
	_visual_root = get_node_or_null("VisualRoot") as Node3D
	if _visual_root == null:
		_visual_root = Node3D.new()
		_visual_root.name = "VisualRoot"
		add_child(_visual_root)

	if _visual_root.get_child_count() > 0:
		return

	# 1. Ground tactical ring (strictly zero colliders, subtle daylight readability)
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = Color(accent_color.r, accent_color.g, accent_color.b, 0.72)
	ring_mat.emission_enabled = true
	ring_mat.emission = accent_color
	ring_mat.emission_energy_multiplier = 0.55
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mat.roughness = 0.35
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	_ring_mesh = MeshInstance3D.new()
	_ring_mesh.name = "GroundRing"
	var torus := TorusMesh.new()
	torus.inner_radius = 1.20
	torus.outer_radius = 1.44
	torus.rings = 24
	torus.ring_segments = 12
	_ring_mesh.mesh = torus
	_ring_mesh.position = Vector3(0.0, 0.08, 0.0)
	_ring_mesh.material_override = ring_mat
	_ring_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual_root.add_child(_ring_mesh)

	# 2. Floating rotating tactical diamond core
	var core_mat := StandardMaterial3D.new()
	core_mat.albedo_color = Color(accent_color.r, accent_color.g, accent_color.b, 0.90)
	core_mat.emission_enabled = true
	core_mat.emission = accent_color
	core_mat.emission_energy_multiplier = 0.72
	core_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	core_mat.roughness = 0.25
	core_mat.metallic = 0.35

	_core_mesh = MeshInstance3D.new()
	_core_mesh.name = "FloatingCore"
	var core_box := BoxMesh.new()
	core_box.size = Vector3(0.46, 0.46, 0.46)
	_core_mesh.mesh = core_box
	_core_mesh.position = Vector3(0.0, 1.85, 0.0)
	_core_mesh.rotation_degrees = Vector3(45.0, 0.0, 45.0)
	_core_mesh.material_override = core_mat
	_core_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual_root.add_child(_core_mesh)

	# 3. Translucent vertical tactical pillar (subtle, zero glare)
	var pillar_mat := StandardMaterial3D.new()
	pillar_mat.albedo_color = Color(accent_color.r, accent_color.g, accent_color.b, 0.14)
	pillar_mat.emission_enabled = true
	pillar_mat.emission = accent_color
	pillar_mat.emission_energy_multiplier = 0.32
	pillar_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	pillar_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	pillar_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	_pillar_mesh = MeshInstance3D.new()
	_pillar_mesh.name = "MarkerPillar"
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.16
	cyl.bottom_radius = 0.44
	cyl.height = maxf(beacon_height, 2.0)
	cyl.radial_segments = 16
	_pillar_mesh.mesh = cyl
	_pillar_mesh.position = Vector3(0.0, cyl.height * 0.5, 0.0)
	_pillar_mesh.material_override = pillar_mat
	_pillar_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_visual_root.add_child(_pillar_mesh)


func _build_sensor() -> void:
	_sensor_area = get_node_or_null("ProximitySensor") as Area3D
	if _sensor_area != null:
		return
	_sensor_area = Area3D.new()
	_sensor_area.name = "ProximitySensor"
	_sensor_area.collision_layer = 0
	_sensor_area.collision_mask = 2 # Player layer only; non-solid sensor
	_sensor_area.monitoring = true
	_sensor_area.monitorable = false
	var shape_node := CollisionShape3D.new()
	var sphere := SphereShape3D.new()
	sphere.radius = maxf(trigger_radius, 1.5)
	shape_node.shape = sphere
	shape_node.position = Vector3(0.0, 1.2, 0.0)
	_sensor_area.add_child(shape_node)
	add_child(_sensor_area)


func _process(delta: float) -> void:
	var dt: float = minf(maxf(delta, 0.0), 0.05)
	_anim_time += dt

	_update_visual_visibility()
	if _visual_root != null and _visual_root.visible:
		if _core_mesh != null:
			_core_mesh.rotation.y += dt * 1.65
			_core_mesh.position.y = 1.85 + sin(_anim_time * 2.4) * 0.16
		if _ring_mesh != null:
			var pulse: float = 1.0 + sin(_anim_time * 2.8) * 0.06
			_ring_mesh.scale = Vector3(pulse, 1.0, pulse)

	_poll_player_proximity()


func _update_visual_visibility() -> void:
	if _visual_root == null:
		return
	var event_active: bool = _is_any_event_active()
	_visual_root.visible = (not _is_capture_frozen()) and (not event_active)


func _poll_player_proximity() -> void:
	if _is_capture_frozen() or _is_any_event_active():
		_player_in_range = false
		_clear_hud_prompt()
		return

	var player_node: Node3D = _find_player_node()
	if player_node == null:
		_player_in_range = false
		_clear_hud_prompt()
		return

	var dist: float = player_node.global_position.distance_to(global_position)
	var now_in_range: bool = dist <= trigger_radius
	if now_in_range != _player_in_range:
		_player_in_range = now_in_range
		if _player_in_range:
			_push_hud_prompt()
		else:
			_clear_hud_prompt()
	elif _player_in_range and not _showing_prompt:
		_push_hud_prompt()


func _unhandled_input(event: InputEvent) -> void:
	if not _player_in_range or _is_capture_frozen() or _is_any_event_active():
		return
	if event.is_echo():
		return
	var triggered: bool = false
	if event.is_action_pressed(&"grab") or event.is_action_pressed(&"hijack"):
		triggered = true
	elif event is InputEventKey:
		var kev: InputEventKey = event as InputEventKey
		if kev.pressed and (kev.keycode == KEY_E or kev.physical_keycode == KEY_E):
			triggered = true
	if triggered:
		if interact(_find_player_node()):
			var vp: Viewport = get_viewport()
			if vp != null:
				vp.set_input_as_handled()


func interact(_interactor: Node = null) -> bool:
	var mgr: SideEventManager = _resolve_side_event_manager()
	if mgr == null:
		return false
	if mgr.active_event != null:
		return false
	_clear_hud_prompt()
	var started: bool = mgr.start_event(event_id)
	if started:
		_update_visual_visibility()
	return started


func get_prompt_text() -> String:
	return "[E] START %s" % _resolve_display_title()


func is_player_in_range() -> bool:
	return _player_in_range


func _resolve_display_title() -> String:
	if not event_title.is_empty():
		return event_title.to_upper()
	var mgr: SideEventManager = _resolve_side_event_manager()
	if mgr != null:
		var def: MissionDefinition = mgr.get_event_by_id(event_id)
		if def != null and not def.title.is_empty():
			return def.title.to_upper()
	return String(event_id).replace("_", " ").to_upper()


func _push_hud_prompt() -> void:
	_showing_prompt = true
	var hud: GameplayHUD = _resolve_gameplay_hud()
	if hud != null:
		hud.set_contextual_prompt(get_prompt_text())


func _clear_hud_prompt() -> void:
	if not _showing_prompt:
		return
	_showing_prompt = false
	var hud: GameplayHUD = _resolve_gameplay_hud()
	if hud != null:
		hud.set_contextual_prompt("")


func _is_any_event_active() -> bool:
	var mgr: SideEventManager = _resolve_side_event_manager()
	return mgr != null and mgr.active_event != null


func _resolve_side_event_manager() -> SideEventManager:
	if SideEventManager.instance != null and is_instance_valid(SideEventManager.instance):
		return SideEventManager.instance
	var tree: SceneTree = get_tree()
	if tree != null:
		var node: Node = tree.get_first_node_in_group(&"side_event_manager")
		if node is SideEventManager:
			return node as SideEventManager
	return null


func _resolve_gameplay_hud() -> GameplayHUD:
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	var grouped: Node = tree.get_first_node_in_group(&"gameplay_hud")
	if grouped is GameplayHUD and is_instance_valid(grouped):
		return grouped as GameplayHUD
	if tree.current_scene != null:
		var direct: Node = tree.current_scene.get_node_or_null("UI/GameplayHUD")
		if direct is GameplayHUD and is_instance_valid(direct):
			return direct as GameplayHUD
	return null


func _find_player_node() -> Node3D:
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	var p: Node = tree.get_first_node_in_group(&"player")
	if p is Node3D and is_instance_valid(p):
		return p as Node3D
	return null
