class_name MilitaryBase
extends StaticBody3D

## Aegis Division fortified compound / quarantine checkpoint landmark with 3 distinct damage stages:
##   - INTACT  (> 50% HP): full intact compound silhouette
##   - DAMAGED (<= 50% HP): visible structural cracks/scorch darkening + rising smoke/sparks emitter
##   - RUINED  (0% HP): explosion burst + collapsed charred rubble pile (zero visual colliders)
## Supports dual resolution:
##   1) Covert Disguise Infiltration (enter while disguised as Aegis at low alert, consume Commander HVT)
##   2) Direct Assault (smash command structure to 0 HP)
## Physical shell uses BoxShape3D on Layer 1; VisualRoot contains ZERO colliders.

enum DamageStage {
	INTACT,
	DAMAGED,
	RUINED,
}

signal base_infiltrated(landmark_id: StringName, commander_web_node: StringName)
signal base_damaged(current_hp: float, max_hp: float)
signal base_destroyed(landmark_id: StringName, world_pos: Vector3)
signal damage_stage_changed(stage: DamageStage)

const TROOPER_SCENE_PATH: String = "res://scenes/entities/aegis_trooper.tscn"
const COMMANDER_SCENE_PATH: String = "res://scenes/entities/aegis_commander.tscn"
const VIRAL_DETECTOR_SCENE_PATH: String = "res://scenes/props/viral_detector.tscn"
const BURNING_SMOKE_SCENE_PATH: String = "res://scenes/vfx/burning_wreck_smoke.tscn"
const CRATER_ALBEDO_PATH: String = "res://assets/textures/custom/crater_decal_albedo.png"
const CRATER_NORMAL_PATH: String = "res://assets/textures/custom/crater_decal_normal.png"
const DETECTOR_ARCH_LOCAL_OFFSET: Vector3 = Vector3(0.0, 0.0, 6.2)

@export var landmark_id: StringName = &"aegis_base_midtown_01"
@export var zone_id: StringName = &"yellow_quarantine"
@export var commander_web_node_id: StringName = &"mem_08_strike_commander"
@export var max_hp: float = 550.0
@export var ep_reward: int = 4500
@export var infiltration_ep_bonus: int = 1500
@export var activation_radius: float = 95.0
@export var max_garrison: int = 5
@export var auto_spawn_garrison: bool = false

var current_hp: float = 550.0
var is_destroyed: bool = false
var is_infiltrated: bool = false
var commander_consumed: bool = false
var damage_stage: DamageStage = DamageStage.INTACT
var ai_enabled: bool = true

var _visual_root: Node3D = null
var _weakpoint_area: Area3D = null
var _infiltration_area: Area3D = null
var _damaged_visuals: Node3D = null
var _ruined_rubble: Node3D = null
var _smoke_emitter: Node3D = null
var _garrison_units: Array[Node] = []
var _commander_unit: Node3D = null
var _viral_detector: Node3D = null
var _garrison_spawned: bool = false


func _ready() -> void:
	collision_layer = 1
	collision_mask = 0
	current_hp = max_hp
	damage_stage = DamageStage.INTACT

	add_to_group(&"damageable")
	add_to_group(&"military_base")
	add_to_group(&"landmark")
	add_to_group(&"minimap_landmark")

	_ensure_structure()
	_build_visuals()
	_connect_events()

	if BlacklightGameState.instance != null and (landmark_id in BlacklightGameState.instance.destroyed_landmarks):
		restore_destroyed_state()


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

	# Only build static decorative arch when no live ViralDetector scene is present at (0, 0, 6.2).
	if _viral_detector == null or not is_instance_valid(_viral_detector):
		var arch: Node3D = DropinAssetLoader.load_prop_instance("viral_detector_arch.glb", 4.75)
		if arch != null:
			arch.name = "ViralDetectorArchVisual"
			arch.position = DETECTOR_ARCH_LOCAL_OFFSET
			_visual_root.add_child(arch)


func _remove_static_detector_arch() -> void:
	if _visual_root == null:
		return
	var static_arch: Node = _visual_root.get_node_or_null("ViralDetectorArchVisual")
	if static_arch != null:
		_visual_root.remove_child(static_arch)
		static_arch.queue_free()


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
				_smoke_emitter.position = Vector3(0.0, 2.2, 0.0)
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

	# Charred blast fissures & structural cracks on the watchtower exterior (strictly zero colliders).
	var scorch_mat := StandardMaterial3D.new()
	scorch_mat.albedo_color = Color(0.075, 0.072, 0.068, 1.0)
	scorch_mat.roughness = 0.90
	scorch_mat.metallic = 0.15

	var steel_mat := StandardMaterial3D.new()
	steel_mat.albedo_color = Color(0.11, 0.115, 0.12, 1.0)
	steel_mat.roughness = 0.72
	steel_mat.metallic = 0.55

	var crack_specs: Array[Dictionary] = [
		{"size": Vector3(1.8, 0.42, 0.18), "pos": Vector3(0.4, 3.6, 1.95), "rot": Vector3(0.0, 4.0, -24.0), "steel": false},
		{"size": Vector3(1.6, 0.36, 0.18), "pos": Vector3(-0.6, 2.3, -1.95), "rot": Vector3(0.0, -6.0, 28.0), "steel": false},
		{"size": Vector3(0.18, 2.4, 0.22), "pos": Vector3(2.05, 1.6, 0.8), "rot": Vector3(12.0, 0.0, -18.0), "steel": true},
		{"size": Vector3(0.18, 2.1, 0.22), "pos": Vector3(-2.05, 1.4, -0.7), "rot": Vector3(-14.0, 0.0, 22.0), "steel": true},
	]
	for i: int in range(crack_specs.size()):
		var mi := MeshInstance3D.new()
		mi.name = "DamageCrack_%d" % i
		var bm := BoxMesh.new()
		bm.size = crack_specs[i]["size"] as Vector3
		mi.mesh = bm
		mi.material_override = steel_mat if bool(crack_specs[i]["steel"]) else scorch_mat
		mi.position = crack_specs[i]["pos"] as Vector3
		mi.rotation_degrees = crack_specs[i]["rot"] as Vector3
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

	# Collapsed charred concrete slabs & bent steel watchtower struts (strictly zero colliders, zero SphereMesh).
	var concrete_mat := StandardMaterial3D.new()
	concrete_mat.albedo_color = Color(0.10, 0.098, 0.095, 1.0)
	concrete_mat.roughness = 0.92
	concrete_mat.metallic = 0.04

	var steel_mat := StandardMaterial3D.new()
	steel_mat.albedo_color = Color(0.09, 0.095, 0.105, 1.0)
	steel_mat.roughness = 0.68
	steel_mat.metallic = 0.62

	var rubble_specs: Array[Dictionary] = [
		{"size": Vector3(3.4, 0.95, 3.0), "pos": Vector3(0.0, 0.42, 0.0), "rot": Vector3(5.0, 12.0, -7.0), "steel": false},
		{"size": Vector3(2.4, 0.72, 1.8), "pos": Vector3(1.85, 0.34, 1.15), "rot": Vector3(-14.0, 32.0, 18.0), "steel": false},
		{"size": Vector3(2.2, 0.68, 1.9), "pos": Vector3(-1.75, 0.32, 0.95), "rot": Vector3(16.0, -28.0, -22.0), "steel": false},
		{"size": Vector3(2.6, 0.80, 1.6), "pos": Vector3(-0.95, 0.38, -1.75), "rot": Vector3(-20.0, 16.0, 12.0), "steel": false},
		{"size": Vector3(1.9, 0.64, 1.5), "pos": Vector3(1.65, 0.28, -1.45), "rot": Vector3(14.0, -45.0, 16.0), "steel": false},
		{"size": Vector3(0.26, 4.4, 0.26), "pos": Vector3(0.75, 1.05, 0.35), "rot": Vector3(62.0, 24.0, -18.0), "steel": true},
		{"size": Vector3(0.24, 3.8, 0.24), "pos": Vector3(-0.95, 0.95, -0.45), "rot": Vector3(-58.0, -34.0, 22.0), "steel": true},
		{"size": Vector3(0.22, 3.4, 0.22), "pos": Vector3(0.15, 0.78, -1.05), "rot": Vector3(74.0, -12.0, 36.0), "steel": true},
	]
	for i: int in range(rubble_specs.size()):
		var piece := MeshInstance3D.new()
		piece.name = "CollapsedRubble_%d" % i
		var bm := BoxMesh.new()
		bm.size = rubble_specs[i]["size"] as Vector3
		piece.mesh = bm
		piece.material_override = steel_mat if bool(rubble_specs[i]["steel"]) else concrete_mat
		piece.position = rubble_specs[i]["pos"] as Vector3
		piece.rotation_degrees = rubble_specs[i]["rot"] as Vector3
		_ruined_rubble.add_child(piece)

	# Scorched blast decal restricted exclusively to FloorMesh (cull_mask = 2).
	if ResourceLoader.exists(CRATER_ALBEDO_PATH):
		var crater := Decal.new()
		crater.name = "RuinedScorchDecal"
		crater.size = Vector3(9.4, 2.0, 9.4)
		crater.cull_mask = 2
		crater.texture_albedo = ResourceLoader.load(CRATER_ALBEDO_PATH) as Texture2D
		if ResourceLoader.exists(CRATER_NORMAL_PATH):
			crater.texture_normal = ResourceLoader.load(CRATER_NORMAL_PATH) as Texture2D
		crater.modulate = Color(0.20, 0.19, 0.18, 0.92)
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
	var tower: Node3D = _visual_root.get_node_or_null("WatchtowerVisual") as Node3D

	match damage_stage:
		DamageStage.INTACT:
			if tower != null:
				tower.visible = true
			if _damaged_visuals != null:
				_damaged_visuals.visible = false
			if _ruined_rubble != null:
				_ruined_rubble.visible = false
			if _smoke_emitter != null:
				_configure_smoke_emitter(false, false, 0.7, 0.0)
		DamageStage.DAMAGED:
			if tower != null:
				tower.visible = true
			var dmg_vis: Node3D = _ensure_damaged_visuals()
			if dmg_vis != null:
				dmg_vis.visible = true
			if _ruined_rubble != null:
				_ruined_rubble.visible = false
			_configure_smoke_emitter(true, false, 0.74, 0.45)
			if _smoke_emitter != null:
				_smoke_emitter.position = Vector3(0.0, 2.4, 0.0)
		DamageStage.RUINED:
			if tower != null:
				tower.visible = false
			if _damaged_visuals != null:
				_damaged_visuals.visible = false
			# Knock perimeter barricades slightly askew during collapse.
			for i: int in range(3):
				var b: Node3D = _visual_root.get_node_or_null("Barricade_%d" % i) as Node3D
				if b != null:
					b.rotation_degrees.x = 24.0 if (i % 2 == 0) else -22.0
			var rubble: Node3D = _ensure_ruined_rubble_visuals()
			if rubble != null:
				rubble.visible = true
			_configure_smoke_emitter(true, true, 1.15, 1.35)
			if _smoke_emitter != null:
				_smoke_emitter.position = Vector3(0.0, 0.80, 0.0)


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


func _process(_delta: float) -> void:
	if is_destroyed or not auto_spawn_garrison or _garrison_spawned or _is_capture_freeze_active():
		return
	if is_player_within_activation_radius():
		spawn_garrison_and_detector()


func spawn_garrison_and_detector() -> void:
	if is_destroyed:
		return
	_garrison_spawned = true
	var host: Node = get_parent() if get_parent() != null else self

	if (_viral_detector == null or not is_instance_valid(_viral_detector)) and ResourceLoader.exists(VIRAL_DETECTOR_SCENE_PATH):
		var det_res: Resource = ResourceLoader.load(VIRAL_DETECTOR_SCENE_PATH)
		var det_packed: PackedScene = det_res as PackedScene
		if det_packed != null:
			var det_inst: Node = det_packed.instantiate()
			if det_inst is Node3D:
				# Remove overlapping static arch BEFORE mounting live viral_detector.tscn at (0, 0, 6.2).
				_remove_static_detector_arch()
				_viral_detector = det_inst as Node3D
				host.add_child(_viral_detector)
				_viral_detector.global_position = global_position + DETECTOR_ARCH_LOCAL_OFFSET
			elif det_inst != null:
				det_inst.free()

	if (_commander_unit == null or not is_instance_valid(_commander_unit)) and ResourceLoader.exists(COMMANDER_SCENE_PATH):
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
	var valid_disguise: bool = gs.is_disguised and (disguise_str.contains("aegis") or disguise_str.contains("commander") or disguise_str.contains("trooper"))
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
			BlacklightGameState.instance.unlock_web_node(commander_web_node_id, "Aegis Base Command Intel")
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
	elif get_health_ratio() <= 0.50:
		_set_damage_stage(DamageStage.DAMAGED)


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


func restore_destroyed_state() -> void:
	is_destroyed = true
	current_hp = 0.0
	auto_spawn_garrison = false
	_garrison_spawned = true
	_set_destroyed_visual_state()


func _set_destroyed_visual_state() -> void:
	is_destroyed = true
	current_hp = 0.0
	_set_damage_stage(DamageStage.RUINED)
	if _weakpoint_area != null:
		_weakpoint_area.collision_layer = 0
		_weakpoint_area.set_deferred(&"monitoring", false)
		_weakpoint_area.set_deferred(&"monitorable", false)
	if _infiltration_area != null:
		_infiltration_area.set_deferred(&"monitoring", false)
		_infiltration_area.set_deferred(&"monitorable", false)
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


func get_active_detector_arch_count() -> int:
	var count: int = 0
	if _visual_root != null and _visual_root.get_node_or_null("ViralDetectorArchVisual") != null:
		count += 1
	if _viral_detector != null and is_instance_valid(_viral_detector) and not _viral_detector.is_queued_for_deletion():
		count += 1
	return count


func get_active_garrison_count() -> int:
	var idx: int = _garrison_units.size() - 1
	while idx >= 0:
		var u_v: Variant = _garrison_units[idx]
		if u_v == null or not is_instance_valid(u_v) or not (u_v is Node):
			_garrison_units.remove_at(idx)
		else:
			var u: Node = u_v as Node
			if u.is_queued_for_deletion() or (u.has_method("is_dead") and bool(u.call("is_dead"))):
				_garrison_units.remove_at(idx)
		idx -= 1
	return _garrison_units.size()


func is_dead() -> bool:
	return is_destroyed


func get_faction() -> StringName:
	return &"aegis"
