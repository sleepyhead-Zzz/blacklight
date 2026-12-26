class_name InfectedHive
extends StaticBody3D

## Destructible Red-Zone Infected Hive Core Spire landmark with 3 distinct damage stages:
##   - INTACT  (> 50% HP): full intact organic spire silhouette
##   - DAMAGED (<= 50% HP): visible fissures/darkening + rising smoke/sparks emitter
##   - RUINED  (0% HP): explosion burst + collapsed charred rubble pile (zero visual colliders)
## Physical shell uses a clean BoxShape3D on Layer 1 (World) plus a Layer 3 Enemy WeakpointArea
## for PlayerHitbox melee/devastator/ordnance detection. Visual subtree contains ZERO colliders.

enum DamageStage {
	INTACT,
	DAMAGED,
	RUINED,
}

signal hive_damaged(current_hp: float, max_hp: float)
signal hive_destroyed(landmark_id: StringName, world_pos: Vector3)
signal damage_stage_changed(stage: DamageStage)

const HIVE_SHADER_PATH: String = "res://shaders/hive_biomass.gdshader"
const TISSUE_ALB_PATH: String = "res://assets/textures/pbr/biomass_tissue_albedo.png"
const TISSUE_NRM_PATH: String = "res://assets/textures/pbr/biomass_tissue_normal.png"
const TISSUE_RGH_PATH: String = "res://assets/textures/pbr/biomass_tissue_roughness.png"
const BURNING_SMOKE_SCENE_PATH: String = "res://scenes/vfx/burning_wreck_smoke.tscn"
const CRATER_ALBEDO_PATH: String = "res://assets/textures/custom/crater_decal_albedo.png"
const CRATER_NORMAL_PATH: String = "res://assets/textures/custom/crater_decal_normal.png"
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
var damage_stage: DamageStage = DamageStage.INTACT
var ai_enabled: bool = true

var _visual_root: Node3D = null
var _weakpoint_area: Area3D = null
var _hive_shader_mat: ShaderMaterial = null
var _damaged_visuals: Node3D = null
var _ruined_rubble: Node3D = null
var _smoke_emitter: Node3D = null
var _spawn_timer: float = 0.0
var _spawned_units: Array[Node] = []
var _spawn_counter: int = 0


func _ready() -> void:
	collision_layer = 1
	collision_mask = 0
	current_hp = max_hp
	damage_stage = DamageStage.INTACT

	add_to_group(&"damageable")
	add_to_group(&"hive")
	add_to_group(&"landmark")
	add_to_group(&"minimap_landmark")

	_ensure_structure()
	_build_visuals()

	if BlacklightGameState.instance != null and (landmark_id in BlacklightGameState.instance.destroyed_landmarks):
		restore_destroyed_state()


func _exit_tree() -> void:
	if _visual_root != null and is_instance_valid(_visual_root):
		_clear_material_overrides(_visual_root)
	if _hive_shader_mat != null:
		_hive_shader_mat.shader = null
		_hive_shader_mat = null


func _clear_material_overrides(root: Node) -> void:
	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		if mi.material_override is ShaderMaterial:
			mi.material_override = null
	for child: Node in root.get_children():
		_clear_material_overrides(child)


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


func _ensure_smoke_emitter() -> Node3D:
	if _smoke_emitter != null and is_instance_valid(_smoke_emitter):
		return _smoke_emitter
	if _visual_root == null:
		return null
	if ResourceLoader.exists(BURNING_SMOKE_SCENE_PATH):
		var packed: PackedScene = ResourceLoader.load(BURNING_SMOKE_SCENE_PATH) as PackedScene
		if packed != null:
			var inst: Node = packed.instantiate()
			if inst is Node3D:
				_smoke_emitter = inst as Node3D
				_smoke_emitter.name = "DamageSmokeEmitter"
				_smoke_emitter.position = Vector3(0.0, 1.4, 0.0)
				_visual_root.add_child(_smoke_emitter)
				return _smoke_emitter
			elif inst != null:
				inst.free()
	return null


func _configure_smoke_emitter(show_smoke: bool, show_flames: bool, scale_factor: float, glow_energy: float) -> void:
	var emitter: Node3D = _ensure_smoke_emitter()
	if emitter == null:
		return
	emitter.visible = show_smoke or show_flames
	emitter.scale = Vector3.ONE * scale_factor
	var smoke: GPUParticles3D = emitter.get_node_or_null("SmokeColumn") as GPUParticles3D
	if smoke != null:
		smoke.emitting = show_smoke
	var embers: GPUParticles3D = emitter.get_node_or_null("RisingEmbers") as GPUParticles3D
	if embers != null:
		embers.emitting = show_smoke or show_flames
	var flames: GPUParticles3D = emitter.get_node_or_null("BaseFlames") as GPUParticles3D
	if flames != null:
		flames.emitting = show_flames
	var glow: OmniLight3D = emitter.get_node_or_null("FireGlow") as OmniLight3D
	if glow != null:
		glow.visible = glow_energy > 0.01
		glow.light_energy = glow_energy


func _ensure_damaged_visuals() -> Node3D:
	if _damaged_visuals != null and is_instance_valid(_damaged_visuals):
		return _damaged_visuals
	if _visual_root == null:
		return null
	_damaged_visuals = Node3D.new()
	_damaged_visuals.name = "DamagedVisuals"

	# Darkened necrotic fissure plates & scorch fractures hugging the spire (strictly zero colliders).
	var crack_mat := StandardMaterial3D.new()
	crack_mat.albedo_color = Color(0.045, 0.016, 0.018, 1.0)
	crack_mat.roughness = 0.86
	crack_mat.metallic = 0.05
	crack_mat.emission_enabled = true
	crack_mat.emission = Color(0.28, 0.032, 0.025, 1.0)
	crack_mat.emission_energy_multiplier = 0.24

	var fissure_specs: Array[Dictionary] = [
		{"size": Vector3(0.45, 3.2, 0.35), "pos": Vector3(1.65, 2.8, 0.9), "rot": Vector3(8.0, 28.0, -14.0)},
		{"size": Vector3(0.42, 2.8, 0.32), "pos": Vector3(-1.55, 3.6, -0.7), "rot": Vector3(-10.0, -34.0, 12.0)},
		{"size": Vector3(0.55, 2.4, 0.38), "pos": Vector3(0.4, 1.9, 1.75), "rot": Vector3(12.0, 6.0, 18.0)},
		{"size": Vector3(0.50, 2.5, 0.35), "pos": Vector3(-0.6, 2.4, -1.7), "rot": Vector3(-12.0, 15.0, -16.0)},
	]
	for i: int in range(fissure_specs.size()):
		var mi := MeshInstance3D.new()
		mi.name = "FissureCrack_%d" % i
		var bm := BoxMesh.new()
		bm.size = fissure_specs[i]["size"] as Vector3
		mi.mesh = bm
		mi.material_override = crack_mat
		mi.position = fissure_specs[i]["pos"] as Vector3
		mi.rotation_degrees = fissure_specs[i]["rot"] as Vector3
		_damaged_visuals.add_child(mi)

	_visual_root.add_child(_damaged_visuals)
	return _damaged_visuals


func _ensure_ruined_rubble_visuals() -> Node3D:
	if _ruined_rubble != null and is_instance_valid(_ruined_rubble):
		return _ruined_rubble
	if _visual_root == null:
		return null
	_ruined_rubble = Node3D.new()
	_ruined_rubble.name = "RuinedRubbleVisuals"

	# Charred necrotic crust & scorched asphalt rubble slabs (strictly zero colliders, zero SphereMesh).
	var char_mat := StandardMaterial3D.new()
	char_mat.albedo_color = Color(0.065, 0.032, 0.030, 1.0)
	char_mat.roughness = 0.90
	char_mat.metallic = 0.04

	var ember_core_mat := StandardMaterial3D.new()
	ember_core_mat.albedo_color = Color(0.08, 0.025, 0.020, 1.0)
	ember_core_mat.roughness = 0.82
	ember_core_mat.emission_enabled = true
	ember_core_mat.emission = Color(0.32, 0.055, 0.022, 1.0)
	ember_core_mat.emission_energy_multiplier = 0.28

	var slab_specs: Array[Dictionary] = [
		{"size": Vector3(2.8, 1.15, 2.4), "pos": Vector3(0.0, 0.48, 0.0), "rot": Vector3(6.0, 18.0, -8.0), "core": true},
		{"size": Vector3(1.9, 0.95, 1.4), "pos": Vector3(1.55, 0.42, 0.85), "rot": Vector3(-16.0, 42.0, 22.0), "core": false},
		{"size": Vector3(1.7, 0.85, 1.5), "pos": Vector3(-1.45, 0.36, 0.95), "rot": Vector3(14.0, -35.0, -26.0), "core": false},
		{"size": Vector3(2.1, 0.90, 1.2), "pos": Vector3(-0.85, 0.40, -1.45), "rot": Vector3(-22.0, 14.0, 12.0), "core": false},
		{"size": Vector3(1.5, 0.72, 1.3), "pos": Vector3(1.35, 0.32, -1.20), "rot": Vector3(18.0, -52.0, 15.0), "core": false},
		{"size": Vector3(1.1, 1.65, 0.75), "pos": Vector3(0.55, 0.75, -0.35), "rot": Vector3(38.0, 24.0, -44.0), "core": true},
		{"size": Vector3(0.95, 1.45, 0.70), "pos": Vector3(-0.65, 0.66, 0.42), "rot": Vector3(-34.0, -28.0, 42.0), "core": false},
	]
	for i: int in range(slab_specs.size()):
		var chunk := MeshInstance3D.new()
		chunk.name = "CharredRubbleChunk_%d" % i
		var bm := BoxMesh.new()
		bm.size = slab_specs[i]["size"] as Vector3
		chunk.mesh = bm
		chunk.material_override = ember_core_mat if bool(slab_specs[i]["core"]) else char_mat
		chunk.position = slab_specs[i]["pos"] as Vector3
		chunk.rotation_degrees = slab_specs[i]["rot"] as Vector3
		_ruined_rubble.add_child(chunk)

	# Scorched ground crater decal restricted exclusively to FloorMesh (cull_mask = 2).
	if ResourceLoader.exists(CRATER_ALBEDO_PATH):
		var crater := Decal.new()
		crater.name = "RuinedScorchDecal"
		crater.size = Vector3(8.2, 2.0, 8.2)
		crater.cull_mask = 2
		crater.texture_albedo = ResourceLoader.load(CRATER_ALBEDO_PATH) as Texture2D
		if ResourceLoader.exists(CRATER_NORMAL_PATH):
			crater.texture_normal = ResourceLoader.load(CRATER_NORMAL_PATH) as Texture2D
		crater.modulate = Color(0.24, 0.16, 0.14, 0.92)
		_ruined_rubble.add_child(crater)

	_visual_root.add_child(_ruined_rubble)
	return _ruined_rubble


func _set_damage_stage(new_stage: DamageStage) -> void:
	if damage_stage == new_stage:
		return
	damage_stage = new_stage
	_apply_damage_stage_visuals()
	damage_stage_changed.emit(damage_stage)


func _apply_damage_stage_visuals() -> void:
	if _visual_root == null:
		return
	var spire: Node3D = _visual_root.get_node_or_null("HiveCoreSpire") as Node3D

	match damage_stage:
		DamageStage.INTACT:
			if spire != null:
				spire.visible = true
			if _damaged_visuals != null:
				_damaged_visuals.visible = false
			if _ruined_rubble != null:
				_ruined_rubble.visible = false
			if _smoke_emitter != null:
				_configure_smoke_emitter(false, false, 0.7, 0.0)
		DamageStage.DAMAGED:
			if spire != null:
				spire.visible = true
			var dmg_vis: Node3D = _ensure_damaged_visuals()
			if dmg_vis != null:
				dmg_vis.visible = true
			if _ruined_rubble != null:
				_ruined_rubble.visible = false
			_configure_smoke_emitter(true, false, 0.72, 0.45)
			if _smoke_emitter != null:
				_smoke_emitter.position = Vector3(0.0, 2.2, 0.0)
		DamageStage.RUINED:
			if spire != null:
				spire.visible = false
			if _damaged_visuals != null:
				_damaged_visuals.visible = false
			for i: int in range(2):
				var growth: Node3D = _visual_root.get_node_or_null("HiveWallGrowth_%d" % i) as Node3D
				if growth != null:
					growth.position.y = -0.35
					growth.rotation_degrees.z = 26.0 if i == 0 else -26.0
			var rubble: Node3D = _ensure_ruined_rubble_visuals()
			if rubble != null:
				rubble.visible = true
			_configure_smoke_emitter(true, true, 1.15, 1.35)
			if _smoke_emitter != null:
				_smoke_emitter.position = Vector3(0.0, 0.75, 0.0)


func _is_capture_freeze_active() -> bool:
	if not ai_enabled:
		return true
	var scene_root: Node = owner if owner != null else null
	if scene_root == null and get_parent() != null and get_parent().get_parent() != null:
		scene_root = get_parent().get_parent()
	if scene_root != null:
		var harness: Node = scene_root.get_node_or_null("CaptureHarness")
		if harness != null and "is_active" in harness and bool(harness.get("is_active")):
			return true
		if DisplayServer.get_name() == "headless":
			var pop: Node = scene_root.get_node_or_null("WorldSystems/PopulationSpawner")
			if pop != null and "auto_tick" in pop and not bool(pop.get("auto_tick")):
				return true
	var tree: SceneTree = get_tree()
	if tree != null and tree.current_scene != null:
		var root_harness: Node = tree.current_scene.get_node_or_null("CaptureHarness")
		if root_harness != null and "is_active" in root_harness and bool(root_harness.get("is_active")):
			return true
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg: String in all_args:
		if arg == "--capture" or arg.begins_with("--capture-scenario=") or arg.begins_with("--capture-batch="):
			return true
	return false


func _process(delta: float) -> void:
	if is_destroyed or not auto_spawn_enabled or _is_capture_freeze_active():
		return
	_prune_spawned_units()
	if not is_player_within_activation_radius():
		return
	_spawn_timer += delta
	if _spawn_timer < spawn_interval_sec:
		return
	_spawn_timer = 0.0
	if _spawned_units.size() >= max_garrison:
		return
	spawn_defender_unit()


func is_player_within_activation_radius() -> bool:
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
	if tree.current_scene != null:
		var scene_player: Node3D = tree.current_scene.get_node_or_null("Player") as Node3D
		if scene_player != null and scene_player.global_position.distance_to(global_position) <= activation_radius:
			return true
	return false


func _is_player_within_activation_radius() -> bool:
	return is_player_within_activation_radius()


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
		var u_v: Variant = _spawned_units[idx]
		if u_v == null or not is_instance_valid(u_v) or not (u_v is Node):
			_spawned_units.remove_at(idx)
		else:
			var u: Node = u_v as Node
			if u.is_queued_for_deletion() or (u.has_method("is_dead") and bool(u.call("is_dead"))):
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
	elif get_health_ratio() <= 0.50:
		_set_damage_stage(DamageStage.DAMAGED)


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


func restore_destroyed_state() -> void:
	is_destroyed = true
	current_hp = 0.0
	auto_spawn_enabled = false
	_spawn_timer = 0.0
	if _hive_shader_mat != null:
		_hive_shader_mat.set_shader_parameter("damage_ratio", 1.0)
	_set_destroyed_visual_state()


func _set_destroyed_visual_state() -> void:
	is_destroyed = true
	current_hp = 0.0
	_set_damage_stage(DamageStage.RUINED)
	if _weakpoint_area != null:
		_weakpoint_area.collision_layer = 0
		_weakpoint_area.set_deferred(&"monitoring", false)
		_weakpoint_area.set_deferred(&"monitorable", false)
	var col: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D
	if col != null:
		col.set_deferred(&"disabled", true)


func get_health_ratio() -> float:
	return clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)


func get_damage_stage() -> DamageStage:
	return damage_stage


func get_damage_stage_name() -> StringName:
	match damage_stage:
		DamageStage.DAMAGED:
			return &"DAMAGED"
		DamageStage.RUINED:
			return &"RUINED"
		_:
			return &"INTACT"


func is_dead() -> bool:
	return is_destroyed


func get_faction() -> StringName:
	return &"infected"


func get_active_garrison_count() -> int:
	_prune_spawned_units()
	return _spawned_units.size()
