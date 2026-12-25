class_name MilitaryBase
extends StaticBody3D

## Blackwatch fortified compound / quarantine checkpoint landmark.
## Supports dual resolution:
##   1) Covert Disguise Infiltration (enter while disguised as Blackwatch at low alert, consume Commander HVT)
##   2) Direct Assault (smash command structure to 0 HP)
## Physical shell uses BoxShape3D on Layer 1; VisualRoot contains ZERO colliders.

signal base_infiltrated(landmark_id: StringName, commander_web_node: StringName)
signal base_damaged(current_hp: float, max_hp: float)
signal base_destroyed(landmark_id: StringName, world_pos: Vector3)

const TROOPER_SCENE_PATH: String = "res://scenes/entities/blackwatch_trooper.tscn"
const COMMANDER_SCENE_PATH: String = "res://scenes/entities/blackwatch_commander.tscn"
const VIRAL_DETECTOR_SCENE_PATH: String = "res://scenes/props/viral_detector.tscn"

@export var landmark_id: StringName = &"blackwatch_base_midtown_01"
@export var zone_id: StringName = &"yellow_quarantine"
@export var commander_web_node_id: StringName = &"web_03_base_commander"
@export var max_hp: float = 550.0
@export var ep_reward: int = 4500
@export var infiltration_ep_bonus: int = 1500
@export var max_garrison: int = 5
@export var auto_spawn_garrison: bool = false

var current_hp: float = 550.0
var is_destroyed: bool = false
var is_infiltrated: bool = false
var commander_consumed: bool = false

var _visual_root: Node3D = null
var _weakpoint_area: Area3D = null
var _infiltration_area: Area3D = null
var _garrison_units: Array[Node] = []
var _commander_unit: Node3D = null
var _viral_detector: Node3D = null


func _ready() -> void:
	collision_layer = 1
	collision_mask = 0
	current_hp = max_hp

	add_to_group(&"damageable")
	add_to_group(&"military_base")
	add_to_group(&"landmark")
	add_to_group(&"minimap_landmark")

	_ensure_structure()
	_build_visuals()
	_connect_events()

	if BlacklightGameState.instance != null and (landmark_id in BlacklightGameState.instance.destroyed_landmarks):
		_set_destroyed_visual_state()
	elif auto_spawn_garrison:
		spawn_garrison_and_detector()


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.entity_consumed.is_connected(_on_entity_consumed):
			GameEventBus.instance.entity_consumed.disconnect(_on_entity_consumed)


func _connect_events() -> void:
	if GameEventBus.instance != null:
		if not GameEventBus.instance.entity_consumed.is_connected(_on_entity_consumed):
			GameEventBus.instance.entity_consumed.connect(_on_entity_consumed)


func _ensure_structure() -> void:
	if get_node_or_null("CollisionShape3D") == null:
		var col := CollisionShape3D.new()
		col.name = "CollisionShape3D"
		var box := BoxShape3D.new()
		box.size = Vector3(6.8, 6.6, 6.8)
		col.shape = box
		col.position = Vector3(0.0, 3.3, 0.0)
		add_child(col)

	_visual_root = get_node_or_null("VisualRoot") as Node3D
	if _visual_root == null:
		_visual_root = Node3D.new()
		_visual_root.name = "VisualRoot"
		add_child(_visual_root)

	_weakpoint_area = get_node_or_null("WeakpointArea") as Area3D
	if _weakpoint_area == null:
		_weakpoint_area = Area3D.new()
		_weakpoint_area.name = "WeakpointArea"
		_weakpoint_area.collision_layer = 4 # Layer 3 Enemy for PlayerHitbox hit detection
		_weakpoint_area.collision_mask = 0
		var wp_col := CollisionShape3D.new()
		wp_col.name = "WeakpointShape"
		var wp_box := BoxShape3D.new()
		wp_box.size = Vector3(7.4, 7.0, 7.4)
		wp_col.shape = wp_box
		wp_col.position = Vector3(0.0, 3.5, 0.0)
		_weakpoint_area.add_child(wp_col)
		add_child(_weakpoint_area)
	_weakpoint_area.set_meta("damage_owner", self)
	_weakpoint_area.add_to_group(&"damageable")
	_weakpoint_area.add_to_group(&"military_base")

	_infiltration_area = get_node_or_null("InfiltrationArea") as Area3D
	if _infiltration_area == null:
		_infiltration_area = Area3D.new()
		_infiltration_area.name = "InfiltrationArea"
		_infiltration_area.collision_layer = 0
		_infiltration_area.collision_mask = 2 # Layer 2 Player
		var inf_col := CollisionShape3D.new()
		inf_col.name = "InfiltrationShape"
		var inf_box := BoxShape3D.new()
		inf_box.size = Vector3(18.0, 6.0, 18.0)
		inf_col.shape = inf_box
		inf_col.position = Vector3(0.0, 3.0, 0.0)
		_infiltration_area.add_child(inf_col)
		add_child(_infiltration_area)
	if not _infiltration_area.body_entered.is_connected(_on_infiltration_body_entered):
		_infiltration_area.body_entered.connect(_on_infiltration_body_entered)


func _build_visuals() -> void:
	if _visual_root == null or _visual_root.get_child_count() > 0:
		return

	var tower: Node3D = DropinAssetLoader.load_prop_instance("checkpoint_watchtower.glb", 6.65)
	if tower != null:
		tower.name = "WatchtowerVisual"
		_visual_root.add_child(tower)

	var barricade_specs: Array[Dictionary] = [
		{"pos": Vector3(-5.2, 0.0, 5.4), "yaw": 0.0},
		{"pos": Vector3(5.2, 0.0, 5.4), "yaw": 0.0},
		{"pos": Vector3(-5.8, 0.0, -4.6), "yaw": 90.0},
	]
	for i: int in range(barricade_specs.size()):
		var b: Node3D = DropinAssetLoader.load_prop_instance("checkpoint_barricade.glb", 1.58)
		if b != null:
			b.name = "Barricade_%d" % i
			b.position = barricade_specs[i]["pos"] as Vector3
			b.rotation_degrees.y = float(barricade_specs[i]["yaw"])
			_visual_root.add_child(b)

	var sandbag_specs: Array[Dictionary] = [
		{"pos": Vector3(-4.0, 0.0, 4.2), "yaw": 15.0},
		{"pos": Vector3(4.0, 0.0, 4.2), "yaw": -15.0},
	]
	for i: int in range(sandbag_specs.size()):
		var sb: Node3D = DropinAssetLoader.load_prop_instance("checkpoint_sandbags.glb", 1.08)
		if sb != null:
			sb.name = "Sandbags_%d" % i
			sb.position = sandbag_specs[i]["pos"] as Vector3
			sb.rotation_degrees.y = float(sandbag_specs[i]["yaw"])
			_visual_root.add_child(sb)

	var arch: Node3D = DropinAssetLoader.load_prop_instance("viral_detector_arch.glb", 4.75)
	if arch != null:
		arch.name = "ViralDetectorArchVisual"
		arch.position = Vector3(0.0, 0.0, 6.2)
		_visual_root.add_child(arch)


func spawn_garrison_and_detector() -> void:
	if is_destroyed:
		return
	var host: Node = get_parent() if get_parent() != null else self

	if _viral_detector == null and ResourceLoader.exists(VIRAL_DETECTOR_SCENE_PATH):
		var det_res: Resource = ResourceLoader.load(VIRAL_DETECTOR_SCENE_PATH)
		var det_packed: PackedScene = det_res as PackedScene
		if det_packed != null:
			var det_inst: Node = det_packed.instantiate()
			if det_inst is Node3D:
				_viral_detector = det_inst as Node3D
				host.add_child(_viral_detector)
				_viral_detector.global_position = global_position + Vector3(0.0, 0.0, 6.2)
			elif det_inst != null:
				det_inst.free()

	if _commander_unit == null and ResourceLoader.exists(COMMANDER_SCENE_PATH):
		var cmd_res: Resource = ResourceLoader.load(COMMANDER_SCENE_PATH)
		var cmd_packed: PackedScene = cmd_res as PackedScene
		if cmd_packed != null:
			var cmd_inst: Node = cmd_packed.instantiate()
			if cmd_inst is Node3D:
				_commander_unit = cmd_inst as Node3D
				if "web_node_id" in _commander_unit:
					_commander_unit.set("web_node_id", commander_web_node_id)
				host.add_child(_commander_unit)
				_commander_unit.global_position = global_position + Vector3(0.0, 0.05, 3.6)
				_garrison_units.append(_commander_unit)
			elif cmd_inst != null:
				cmd_inst.free()

	if ResourceLoader.exists(TROOPER_SCENE_PATH):
		var tr_res: Resource = ResourceLoader.load(TROOPER_SCENE_PATH)
		var tr_packed: PackedScene = tr_res as PackedScene
		if tr_packed != null:
			var spots: Array[Vector3] = [
				Vector3(-4.5, 0.05, 6.6),
				Vector3(4.5, 0.05, 6.6),
				Vector3(-5.0, 0.05, -2.5),
				Vector3(5.0, 0.05, -2.5),
			]
			for spot: Vector3 in spots:
				if _garrison_units.size() >= max_garrison:
					break
				var tr_inst: Node = tr_packed.instantiate()
				if tr_inst is Node3D:
					var tr_node: Node3D = tr_inst as Node3D
					host.add_child(tr_node)
					tr_node.global_position = global_position + spot
					_garrison_units.append(tr_node)
				elif tr_inst != null:
					tr_inst.free()


func _on_infiltration_body_entered(body: Node) -> void:
	if body == null or is_destroyed:
		return
	if body is Player or body.is_in_group(&"player"):
		attempt_covert_infiltration()


func attempt_covert_infiltration() -> bool:
	if is_destroyed or is_infiltrated:
		return is_infiltrated
	if BlacklightGameState.instance == null:
		return false
	var gs: BlacklightGameState = BlacklightGameState.instance
	var disguise_str: String = String(gs.active_disguise_id).to_lower()
	var valid_disguise: bool = gs.is_disguised and (disguise_str.contains("blackwatch") or disguise_str.contains("commander") or disguise_str.contains("trooper"))
	if valid_disguise and gs.alert_level <= 1:
		is_infiltrated = true
		base_infiltrated.emit(landmark_id, commander_web_node_id)
		gs.add_ep(infiltration_ep_bonus)
		return true
	return false


func _on_entity_consumed(
	_consumer: Node,
	victim_archetype: StringName,
	disguise_id: StringName,
	_heal_amount: float,
	_was_stealth: bool,
	web_node_id: StringName
) -> void:
	if is_destroyed or commander_consumed:
		return
	var is_commander: bool = (
		String(victim_archetype).to_lower().contains("commander")
		or String(disguise_id).to_lower().contains("commander")
		or (commander_web_node_id != &"" and web_node_id == commander_web_node_id)
	)
	if is_commander and is_infiltrated:
		commander_consumed = true
		if BlacklightGameState.instance != null and commander_web_node_id != &"":
			BlacklightGameState.instance.unlock_web_node(commander_web_node_id, "Blackwatch Base Command Intel")
		_complete_base_neutralized(true)


func apply_damage(info: DamageInfo) -> void:
	if is_destroyed or info == null or info.amount <= 0.0:
		return
	current_hp = maxf(current_hp - info.amount, 0.0)
	base_damaged.emit(current_hp, max_hp)
	if GameEventBus.instance != null:
		GameEventBus.instance.damage_dealt.emit(self, info.to_dict())
	if current_hp <= 0.0:
		_complete_base_neutralized(false)


func _complete_base_neutralized(was_infiltration: bool) -> void:
	if is_destroyed:
		return
	is_destroyed = true
	if not was_infiltration:
		current_hp = 0.0
		_set_destroyed_visual_state()
	base_destroyed.emit(landmark_id, global_position)

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.add_ep(ep_reward)
		BlacklightGameState.instance.mark_landmark_destroyed(landmark_id, &"military_base", global_position, zone_id)
	elif GameEventBus.instance != null:
		GameEventBus.instance.landmark_destroyed.emit(landmark_id, &"military_base", global_position)

	if GameEventBus.instance != null and not was_infiltration:
		GameEventBus.instance.camera_shake_requested.emit(0.85)
		GameEventBus.instance.sfx_requested.emit(&"explosion_heavy", global_position, 1.0)


func _set_destroyed_visual_state() -> void:
	is_destroyed = true
	if _visual_root != null:
		var tower: Node3D = _visual_root.get_node_or_null("WatchtowerVisual") as Node3D
		if tower != null:
			tower.scale = Vector3(1.05, 0.22, 1.05)
	if _weakpoint_area != null:
		_weakpoint_area.collision_layer = 0
		_weakpoint_area.monitoring = false
		_weakpoint_area.monitorable = false


func get_health_ratio() -> float:
	return clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)


func is_dead() -> bool:
	return is_destroyed


func get_faction() -> StringName:
	return &"blackwatch"
