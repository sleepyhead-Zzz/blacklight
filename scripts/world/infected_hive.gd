class_name InfectedHive
extends StaticBody3D

## Destructible Red-Zone Infected Hive Core Spire landmark.
## Physical shell uses a clean BoxShape3D on Layer 1 (World) plus a Layer 3 Enemy WeakpointArea
## for PlayerHitbox melee/devastator/ordnance detection. Visual subtree contains ZERO colliders.

signal hive_damaged(current_hp: float, max_hp: float)
signal hive_destroyed(landmark_id: StringName, world_pos: Vector3)

const HIVE_SHADER_PATH: String = "res://shaders/hive_biomass.gdshader"
const TISSUE_ALB_PATH: String = "res://assets/textures/pbr/biomass_tissue_albedo.png"
const TISSUE_NRM_PATH: String = "res://assets/textures/pbr/biomass_tissue_normal.png"
const TISSUE_RGH_PATH: String = "res://assets/textures/pbr/biomass_tissue_roughness.png"
const WALKER_SCENE_PATH: String = "res://scenes/entities/walker_civilian.tscn"
const WALKER_HAZMAT_SCENE_PATH: String = "res://scenes/entities/walker_hazmat.tscn"
const HUNTER_SCENE_PATH: String = "res://scenes/entities/hunter_brawler.tscn"

@export var landmark_id: StringName = &"hive_red_core_01"
@export var zone_id: StringName = &"red_infected_core"
@export var max_hp: float = 600.0
@export var ep_reward: int = 5000
@export var spawn_interval_sec: float = 12.0
@export var activation_radius: float = 95.0
@export var max_garrison: int = 6
@export var auto_spawn_enabled: bool = true

var current_hp: float = 600.0
var is_destroyed: bool = false

var _visual_root: Node3D = null
var _weakpoint_area: Area3D = null
var _hive_shader_mat: ShaderMaterial = null
var _spawn_timer: float = 0.0
var _spawned_units: Array[Node] = []
var _spawn_counter: int = 0


func _ready() -> void:
	collision_layer = 1
	collision_mask = 0
	current_hp = max_hp

	add_to_group(&"damageable")
	add_to_group(&"hive")
	add_to_group(&"landmark")
	add_to_group(&"minimap_landmark")

	_ensure_structure()
	_build_visuals()

	if BlacklightGameState.instance != null and (landmark_id in BlacklightGameState.instance.destroyed_landmarks):
		_set_destroyed_visual_state()


func _ensure_structure() -> void:
	if get_node_or_null("CollisionShape3D") == null:
		var col := CollisionShape3D.new()
		col.name = "CollisionShape3D"
		var box := BoxShape3D.new()
		box.size = Vector3(5.6, 10.2, 5.6)
		col.shape = box
		col.position = Vector3(0.0, 5.1, 0.0)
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
		_weakpoint_area.collision_layer = 4 # Layer 3 Enemy for PlayerHitbox detection
		_weakpoint_area.collision_mask = 0
		var wp_col := CollisionShape3D.new()
		wp_col.name = "WeakpointShape"
		var wp_box := BoxShape3D.new()
		wp_box.size = Vector3(6.4, 10.6, 6.4)
		wp_col.shape = wp_box
		wp_col.position = Vector3(0.0, 5.3, 0.0)
		_weakpoint_area.add_child(wp_col)
		add_child(_weakpoint_area)
	_weakpoint_area.set_meta("damage_owner", self)
	_weakpoint_area.add_to_group(&"damageable")
	_weakpoint_area.add_to_group(&"hive")


func _build_visuals() -> void:
	if _visual_root == null or _visual_root.get_child_count() > 0:
		return

	_hive_shader_mat = _create_hive_shader_material()

	var spire: Node3D = DropinAssetLoader.load_prop_instance("hive_core_spire.glb", 10.2)
	if spire != null:
		spire.name = "HiveCoreSpire"
		_visual_root.add_child(spire)
		if _hive_shader_mat != null:
			_apply_shader_to_meshes(spire, _hive_shader_mat)

	var patch: Node3D = DropinAssetLoader.load_prop_instance("biomass_ground_patch.glb", 0.55)
	if patch != null:
		patch.name = "BiomassGroundPatch"
		patch.position = Vector3(0.0, 0.02, 0.0)
		_visual_root.add_child(patch)

	var offsets: Array[Dictionary] = [
		{"pos": Vector3(2.8, 0.0, 0.0), "yaw": 90.0},
		{"pos": Vector3(-2.8, 0.0, 0.0), "yaw": -90.0},
	]
	for i: int in range(offsets.size()):
		var growth: Node3D = DropinAssetLoader.load_prop_instance("hive_wall_growth.glb", 4.2)
		if growth != null:
			growth.name = "HiveWallGrowth_%d" % i
			growth.position = offsets[i]["pos"] as Vector3
			growth.rotation_degrees.y = float(offsets[i]["yaw"])
			_visual_root.add_child(growth)


func _create_hive_shader_material() -> ShaderMaterial:
	if not ResourceLoader.exists(HIVE_SHADER_PATH):
		return null
	var sh_res: Resource = ResourceLoader.load(HIVE_SHADER_PATH)
	var sh: Shader = sh_res as Shader
	if sh == null:
		return null
	var mat := ShaderMaterial.new()
	mat.shader = sh
	if ResourceLoader.exists(TISSUE_ALB_PATH):
		mat.set_shader_parameter("tissue_albedo", ResourceLoader.load(TISSUE_ALB_PATH))
	if ResourceLoader.exists(TISSUE_NRM_PATH):
		mat.set_shader_parameter("tissue_normal", ResourceLoader.load(TISSUE_NRM_PATH))
	if ResourceLoader.exists(TISSUE_RGH_PATH):
		mat.set_shader_parameter("tissue_roughness", ResourceLoader.load(TISSUE_RGH_PATH))
	mat.set_shader_parameter("damage_ratio", 0.0)
	return mat


func _apply_shader_to_meshes(root: Node, mat: Material) -> void:
	if root is MeshInstance3D:
		(root as MeshInstance3D).material_override = mat
	for child: Node in root.get_children():
		_apply_shader_to_meshes(child, mat)


func _process(delta: float) -> void:
	if is_destroyed or not auto_spawn_enabled:
		return
	_prune_spawned_units()
	_spawn_timer += delta
	if _spawn_timer < spawn_interval_sec:
		return
	_spawn_timer = 0.0
	if _spawned_units.size() >= max_garrison:
		return
	if _is_player_within_activation_radius():
		spawn_defender_unit()


func _is_player_within_activation_radius() -> bool:
	var tree: SceneTree = get_tree()
	if tree == null:
		return false
	for p: Node in tree.get_nodes_in_group(&"player"):
		if p is Node3D and (p as Node3D).global_position.distance_to(global_position) <= activation_radius:
			return true
	var parent_node: Node = get_parent()
	if parent_node != null:
		var player_node: Node3D = parent_node.get_node_or_null("Player") as Node3D
		if player_node != null and player_node.global_position.distance_to(global_position) <= activation_radius:
			return true
	return false


func spawn_defender_unit() -> Node3D:
	if is_destroyed or _spawned_units.size() >= max_garrison:
		return null
	_spawn_counter += 1
	var candidate_paths: PackedStringArray
	if _spawn_counter % 3 == 0:
		candidate_paths = PackedStringArray([HUNTER_SCENE_PATH, WALKER_HAZMAT_SCENE_PATH, WALKER_SCENE_PATH])
	else:
		candidate_paths = PackedStringArray([WALKER_SCENE_PATH, WALKER_HAZMAT_SCENE_PATH, HUNTER_SCENE_PATH])

	for scene_path: String in candidate_paths:
		if ResourceLoader.exists(scene_path):
			var res: Resource = ResourceLoader.load(scene_path)
			var packed: PackedScene = res as PackedScene
			if packed != null:
				var inst: Node = packed.instantiate()
				if inst is Node3D:
					var unit: Node3D = inst as Node3D
					var angle: float = float(_spawn_counter) * 1.45
					var spawn_pos: Vector3 = global_position + Vector3(cos(angle) * 6.5, 0.05, sin(angle) * 6.5)
					var host: Node = get_parent() if get_parent() != null else self
					host.add_child(unit)
					unit.global_position = spawn_pos
					_spawned_units.append(unit)
					return unit
				elif inst != null:
					inst.free()
	return null


func _prune_spawned_units() -> void:
	var idx: int = _spawned_units.size() - 1
	while idx >= 0:
		var u: Node = _spawned_units[idx]
		if u == null or not is_instance_valid(u) or (u.has_method("is_dead") and bool(u.call("is_dead"))):
			_spawned_units.remove_at(idx)
		idx -= 1


func apply_damage(info: DamageInfo) -> void:
	if is_destroyed or info == null or info.amount <= 0.0:
		return
	current_hp = maxf(current_hp - info.amount, 0.0)
	var dmg_ratio: float = 1.0 - get_health_ratio()
	if _hive_shader_mat != null:
		_hive_shader_mat.set_shader_parameter("damage_ratio", dmg_ratio)
	hive_damaged.emit(current_hp, max_hp)
	if GameEventBus.instance != null:
		GameEventBus.instance.damage_dealt.emit(self, info.to_dict())
	if current_hp <= 0.0:
		_destroy_hive()


func _destroy_hive() -> void:
	if is_destroyed:
		return
	is_destroyed = true
	current_hp = 0.0
	_set_destroyed_visual_state()
	hive_destroyed.emit(landmark_id, global_position)

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.add_ep(ep_reward)
		BlacklightGameState.instance.mark_landmark_destroyed(landmark_id, &"hive", global_position, zone_id)
	elif GameEventBus.instance != null:
		GameEventBus.instance.landmark_destroyed.emit(landmark_id, &"hive", global_position)

	if GameEventBus.instance != null:
		GameEventBus.instance.camera_shake_requested.emit(0.9)
		GameEventBus.instance.sfx_requested.emit(&"explosion_heavy", global_position, 1.0)


func _set_destroyed_visual_state() -> void:
	is_destroyed = true
	if _visual_root != null:
		var spire: Node3D = _visual_root.get_node_or_null("HiveCoreSpire") as Node3D
		if spire != null:
			spire.scale = Vector3(1.1, 0.14, 1.1)
	if _weakpoint_area != null:
		_weakpoint_area.collision_layer = 0
		_weakpoint_area.monitoring = false
		_weakpoint_area.monitorable = false
	var col: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D
	if col != null:
		col.disabled = true


func get_health_ratio() -> float:
	return clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)


func is_dead() -> bool:
	return is_destroyed


func get_faction() -> StringName:
	return &"infected"


func get_active_garrison_count() -> int:
	_prune_spawned_units()
	return _spawned_units.size()
