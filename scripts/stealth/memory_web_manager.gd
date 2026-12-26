class_name MemoryWebManager
extends Node

## Manages the 12-node Memory Web conspiracy graph AND live world HVT Spawner.
## - Loads all 12 WebNodeDefinition resources export-safely from res://resources/memory_web/*.tres.
## - Tracks unlocked nodes & parent-child conspiracy links, syncs with GameState,
##   awards EP + lore flags, and emits EventBus.web_node_unlocked on discovery.
## - Maintains 2-3 active uncollected HVT NPCs across Green/Yellow/Red districts, cycling through
##   ALL 12 valid .tres node IDs with a zero-collider rotating crimson/gold DNA helix marker.

static var instance: MemoryWebManager

const DEFAULT_WEB_DIR: String = "res://resources/memory_web"
const FALLBACK_WEB_PATHS: PackedStringArray = [
	"res://resources/memory_web/mem_01_morgue_orderly.tres",
	"res://resources/memory_web/mem_02_terminal_intercept.tres",
	"res://resources/memory_web/mem_03_helix_virologist.tres",
	"res://resources/memory_web/mem_04_aegis_checkpoint_capt.tres",
	"res://resources/memory_web/mem_05_elena_contact.tres",
	"res://resources/memory_web/mem_06_ashvale_archivist.tres",
	"res://resources/memory_web/mem_07_voss_aide.tres",
	"res://resources/memory_web/mem_08_strike_commander.tres",
	"res://resources/memory_web/mem_09_alpha_handler.tres",
	"res://resources/memory_web/mem_10_hunter_researcher.tres",
	"res://resources/memory_web/mem_11_aerosol_officer.tres",
	"res://resources/memory_web/mem_12_apex_truth.tres",
]

const HVT_COMMANDER_SCENE_PATH: String = "res://scenes/entities/aegis_commander.tscn"
const HVT_CIVILIAN_SCENE_PATH: String = "res://scenes/entities/civilian.tscn"

const DISTRICT_PATROL_ANCHORS: Dictionary = {
	&"green_midtown": [
		Vector3(-13.2, 0.05, 62.0),
		Vector3(13.2, 0.05, 78.0),
		Vector3(-13.2, 0.05, 96.0),
		Vector3(13.2, 0.05, 42.0),
	],
	&"yellow_quarantine": [
		Vector3(-13.2, 0.05, -8.0),
		Vector3(13.2, 0.05, -18.0),
		Vector3(-13.2, 0.05, -44.0),
		Vector3(13.2, 0.05, -52.0),
	],
	&"red_infected_core": [
		Vector3(-13.2, 0.05, -72.0),
		Vector3(13.2, 0.05, -84.0),
		Vector3(-13.2, 0.05, -104.0),
		Vector3(13.2, 0.05, -124.0),
	],
	&"aegis_base": [
		Vector3(12.5, 0.05, -36.0),
		Vector3(12.5, 0.05, -48.0),
	],
}

@export var web_resources_dir: String = DEFAULT_WEB_DIR
@export var hvt_spawner_enabled: bool = true
@export var min_active_hvts: int = 2
@export var max_active_hvts: int = 3
@export var hvt_respawn_interval: float = 6.0

var _nodes_by_id: Dictionary = {} # StringName -> WebNodeDefinition
var _ordered_ids: Array[StringName] = []
var _local_unlocked_ids: Dictionary = {}

# HVT Spawner state
var _hvt_root: Node3D = null
var _active_hvts: Dictionary = {} # StringName (node_id) -> Node3D (actor)
var _dna_markers: Array[Node3D] = []
var _hvt_cycle_cursor: int = 0
var _hvt_spawn_timer: float = 0.45
var _hvt_anim_time: float = 0.0
var _anchor_counters: Dictionary = {}


func _enter_tree() -> void:
	instance = self
	add_to_group("memory_web_manager")


func _ready() -> void:
	load_web_definitions()
	_ensure_hvt_root()
	if GameEventBus.instance != null:
		if not GameEventBus.instance.entity_consumed.is_connected(_on_entity_consumed):
			GameEventBus.instance.entity_consumed.connect(_on_entity_consumed)


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.entity_consumed.is_connected(_on_entity_consumed):
			GameEventBus.instance.entity_consumed.disconnect(_on_entity_consumed)
	_active_hvts.clear()
	_dna_markers.clear()
	if instance == self:
		instance = null


func _ensure_hvt_root() -> void:
	if _hvt_root != null and is_instance_valid(_hvt_root):
		return
	_hvt_root = get_node_or_null("ActiveHVTs") as Node3D
	if _hvt_root == null:
		_hvt_root = Node3D.new()
		_hvt_root.name = "ActiveHVTs"
		add_child(_hvt_root)


func _process(delta: float) -> void:
	var dt: float = minf(maxf(delta, 0.0), 0.05)
	_hvt_anim_time += dt

	var capture_frozen: bool = _is_capture_frozen()
	_animate_dna_markers(dt, capture_frozen)

	if not hvt_spawner_enabled or capture_frozen or DisplayServer.get_name() == "headless":
		return

	_hvt_spawn_timer -= dt
	if _hvt_spawn_timer <= 0.0:
		_hvt_spawn_timer = maxf(hvt_respawn_interval, 1.0)
		maintain_active_hvts()


func load_web_definitions(dir_path: String = "") -> int:
	_nodes_by_id.clear()
	_ordered_ids.clear()

	var target_dir: String = web_resources_dir if dir_path.is_empty() else dir_path

	var file_paths: Array[String] = []
	var seen: Dictionary = {}
	var listed: PackedStringArray = ResourceLoader.list_directory(target_dir)
	for entry: String in listed:
		if entry.is_empty() or entry.ends_with("/") or entry.begins_with("."):
			continue
		var clean_name: String = entry.trim_suffix(".remap")
		if not clean_name.ends_with(".tres"):
			continue
		var full_path: String = "%s/%s" % [target_dir, clean_name]
		if not seen.has(full_path) and ResourceLoader.exists(full_path):
			seen[full_path] = true
			file_paths.append(full_path)

	if file_paths.is_empty() and target_dir == DEFAULT_WEB_DIR:
		for fallback_path: String in FALLBACK_WEB_PATHS:
			if not seen.has(fallback_path) and ResourceLoader.exists(fallback_path):
				seen[fallback_path] = true
				file_paths.append(fallback_path)

	file_paths.sort()

	for path: String in file_paths:
		var res: Resource = ResourceLoader.load(path)
		var web_def: WebNodeDefinition = res as WebNodeDefinition
		if web_def != null and web_def.node_id != &"":
			_nodes_by_id[web_def.node_id] = web_def
			_ordered_ids.append(web_def.node_id)

	return _ordered_ids.size()


func get_all_nodes() -> Array[WebNodeDefinition]:
	var out: Array[WebNodeDefinition] = []
	for nid: StringName in _ordered_ids:
		var def: WebNodeDefinition = _nodes_by_id[nid] as WebNodeDefinition
		if def != null:
			out.append(def)
	return out


func get_node_def(node_id: StringName) -> WebNodeDefinition:
	if not _nodes_by_id.has(node_id):
		return null
	return _nodes_by_id[node_id] as WebNodeDefinition


func has_node_def(node_id: StringName) -> bool:
	return _nodes_by_id.has(node_id)


func is_node_unlocked(node_id: StringName) -> bool:
	if BlacklightGameState.instance != null:
		return node_id in BlacklightGameState.instance.unlocked_web_nodes
	return _local_unlocked_ids.has(node_id)


func get_unlocked_nodes() -> Array[WebNodeDefinition]:
	var out: Array[WebNodeDefinition] = []
	for nid: StringName in _ordered_ids:
		if is_node_unlocked(nid):
			var def: WebNodeDefinition = _nodes_by_id[nid] as WebNodeDefinition
			if def != null:
				out.append(def)
	return out


func get_unlocked_count() -> int:
	var count: int = 0
	for nid: StringName in _ordered_ids:
		if is_node_unlocked(nid):
			count += 1
	return count


func get_total_count() -> int:
	return _ordered_ids.size()


func get_completion_ratio() -> float:
	if _ordered_ids.is_empty():
		return 0.0
	return float(get_unlocked_count()) / float(_ordered_ids.size())


func get_connected_nodes(node_id: StringName) -> Array[WebNodeDefinition]:
	var out: Array[WebNodeDefinition] = []
	var def: WebNodeDefinition = get_node_def(node_id)
	if def == null:
		return out
	for linked_id: StringName in def.connected_ids:
		var linked_def: WebNodeDefinition = get_node_def(linked_id)
		if linked_def != null:
			out.append(linked_def)
	return out


func get_graph_edges() -> Array[Dictionary]:
	## Returns unique undirected conspiracy edges [{from, to, unlocked}] for MemoryWebUI rendering.
	var edges: Array[Dictionary] = []
	var seen_pairs: Dictionary = {}
	for nid: StringName in _ordered_ids:
		var def: WebNodeDefinition = _nodes_by_id[nid] as WebNodeDefinition
		if def == null:
			continue
		for target_id: StringName in def.connected_ids:
			if not _nodes_by_id.has(target_id):
				continue
			var a: String = String(nid)
			var b: String = String(target_id)
			var key: String = "%s|%s" % [a, b] if a < b else "%s|%s" % [b, a]
			if seen_pairs.has(key):
				continue
			seen_pairs[key] = true
			edges.append({
				"from": nid,
				"to": target_id,
				"unlocked": is_node_unlocked(nid) and is_node_unlocked(target_id),
				"partial": is_node_unlocked(nid) or is_node_unlocked(target_id),
			})
	return edges


func unlock_node(node_id: StringName) -> bool:
	if node_id == &"" or not _nodes_by_id.has(node_id):
		return false
	var def: WebNodeDefinition = _nodes_by_id[node_id] as WebNodeDefinition
	if def == null:
		return false

	if BlacklightGameState.instance == null:
		if _local_unlocked_ids.has(node_id):
			return false
		_local_unlocked_ids[node_id] = true
		if GameEventBus.instance != null:
			GameEventBus.instance.web_node_unlocked.emit(node_id, def.memory_title)
		_active_hvts.erase(node_id)
		return true

	var gs: BlacklightGameState = BlacklightGameState.instance
	var newly_unlocked: bool = gs.unlock_web_node(node_id, def.memory_title)
	if not newly_unlocked:
		return false

	if def.ep_bonus > 0:
		gs.add_ep(def.ep_bonus)
	if def.lore_flag != &"" and not (def.lore_flag in gs.lore_flags):
		gs.lore_flags.append(def.lore_flag)
	_active_hvts.erase(node_id)
	return true


# --- 12/12 Live HVT Spawner & Zero-Collider DNA Helix Marker ---

func get_uncollected_node_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for nid: StringName in _ordered_ids:
		if not is_node_unlocked(nid):
			out.append(nid)
	return out


func get_active_hvt_nodes() -> Dictionary:
	_prune_active_hvts()
	return _active_hvts.duplicate()


func get_active_hvt_count() -> int:
	_prune_active_hvts()
	return _active_hvts.size()


func clear_spawned_hvts() -> void:
	if _hvt_root != null and is_instance_valid(_hvt_root):
		for child: Node in _hvt_root.get_children():
			if is_instance_valid(child):
				child.queue_free()
	_active_hvts.clear()
	_dna_markers.clear()


func maintain_active_hvts() -> Array[Node3D]:
	## Ensures 2-3 active uncollected HVT NPCs exist across Green/Yellow/Red districts,
	## cycling through all 12 valid .tres WebNodeDefinition IDs.
	_ensure_hvt_root()
	_prune_active_hvts()
	_register_existing_scene_hvts()

	var newly_spawned: Array[Node3D] = []
	var target_count: int = clampi(max_active_hvts, maxi(min_active_hvts, 1), 3)

	while _active_hvts.size() < target_count:
		var next_id: StringName = _pick_next_hvt_node_id()
		if next_id == &"":
			break
		var actor: Node3D = spawn_hvt_for_node(next_id)
		if actor == null:
			break
		newly_spawned.append(actor)

	return newly_spawned


func spawn_hvt_for_node(node_id: StringName, override_pos: Vector3 = Vector3(INF, INF, INF)) -> Node3D:
	if not has_node_def(node_id) or is_node_unlocked(node_id):
		return null
	_prune_active_hvts()
	if _active_hvts.has(node_id):
		return _active_hvts[node_id] as Node3D

	var def: WebNodeDefinition = get_node_def(node_id)
	if def == null:
		return null

	var scene_path: String = _choose_hvt_scene_path(def)
	if not ResourceLoader.exists(scene_path):
		return null
	var packed: PackedScene = ResourceLoader.load(scene_path) as PackedScene
	if packed == null:
		return null
	var actor: Node3D = packed.instantiate() as Node3D
	if actor == null:
		return null

	_ensure_hvt_root()
	actor.name = "HVT_%s" % String(node_id)
	if "web_node_id" in actor:
		actor.set("web_node_id", node_id)

	var spawn_pos: Vector3 = override_pos if override_pos.is_finite() else _pick_district_spawn_pos(def.zone_id)
	_hvt_root.add_child(actor)
	actor.global_position = spawn_pos

	actor.add_to_group(&"web_hvt")
	actor.add_to_group(&"web_target")
	attach_hvt_dna_marker(actor)

	_active_hvts[node_id] = actor
	return actor


func attach_hvt_dna_marker(actor: Node3D) -> Node3D:
	## Attaches a zero-collider overhead rotating crimson/gold DNA double-helix marker to an HVT.
	if actor == null or not is_instance_valid(actor):
		return null
	var existing: Node3D = actor.get_node_or_null("HvtDnaMarker") as Node3D
	if existing != null:
		if not (existing in _dna_markers):
			_dna_markers.append(existing)
		return existing

	var marker := Node3D.new()
	marker.name = "HvtDnaMarker"
	marker.position = Vector3(0.0, 2.55, 0.0)
	actor.add_child(marker)

	var crimson_mat := StandardMaterial3D.new()
	crimson_mat.albedo_color = Color(0.92, 0.14, 0.16, 0.92)
	crimson_mat.emission_enabled = true
	crimson_mat.emission = Color(0.95, 0.16, 0.18, 1.0)
	crimson_mat.emission_energy_multiplier = 0.65
	crimson_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	crimson_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	var gold_mat := StandardMaterial3D.new()
	gold_mat.albedo_color = Color(0.96, 0.72, 0.18, 0.92)
	gold_mat.emission_enabled = true
	gold_mat.emission = Color(0.98, 0.74, 0.22, 1.0)
	gold_mat.emission_energy_multiplier = 0.58
	gold_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	gold_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	var rung_mat := StandardMaterial3D.new()
	rung_mat.albedo_color = Color(0.95, 0.84, 0.56, 0.75)
	rung_mat.emission_enabled = true
	rung_mat.emission = Color(0.95, 0.78, 0.42, 1.0)
	rung_mat.emission_energy_multiplier = 0.42
	rung_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rung_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	var node_box := BoxMesh.new()
	node_box.size = Vector3(0.085, 0.085, 0.085)

	var rung_cyl := CylinderMesh.new()
	rung_cyl.top_radius = 0.018
	rung_cyl.bottom_radius = 0.018
	rung_cyl.height = 0.34
	rung_cyl.radial_segments = 6

	var steps: int = 6
	var helix_height: float = 0.78
	var helix_radius: float = 0.17
	for i: int in range(steps):
		var t: float = float(i) / float(steps - 1)
		var y: float = (t - 0.5) * helix_height
		var angle: float = t * TAU * 1.15
		var pos_a := Vector3(cos(angle) * helix_radius, y, sin(angle) * helix_radius)
		var pos_b := Vector3(-pos_a.x, y, -pos_a.z)

		var strand_a := MeshInstance3D.new()
		strand_a.name = "StrandA_%d" % i
		strand_a.mesh = node_box
		strand_a.position = pos_a
		strand_a.rotation_degrees = Vector3(0.0, rad_to_deg(-angle), 45.0)
		strand_a.material_override = crimson_mat
		strand_a.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		marker.add_child(strand_a)

		var strand_b := MeshInstance3D.new()
		strand_b.name = "StrandB_%d" % i
		strand_b.mesh = node_box
		strand_b.position = pos_b
		strand_b.rotation_degrees = Vector3(0.0, rad_to_deg(-angle), 45.0)
		strand_b.material_override = gold_mat
		strand_b.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		marker.add_child(strand_b)

		var rung := MeshInstance3D.new()
		rung.name = "BaseRung_%d" % i
		rung.mesh = rung_cyl
		rung.position = Vector3(0.0, y, 0.0)
		rung.rotation = Vector3(0.0, -angle, PI * 0.5)
		rung.material_override = rung_mat
		rung.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		marker.add_child(rung)

	marker.visible = not _is_capture_frozen()
	_dna_markers.append(marker)
	return marker


func _pick_next_hvt_node_id() -> StringName:
	if _ordered_ids.is_empty():
		return &""

	# Collect active zones to prefer spreading HVTs across Green / Yellow / Red districts.
	var active_zones: Dictionary = {}
	for active_id_v: Variant in _active_hvts.keys():
		var active_id: StringName = StringName(str(active_id_v))
		var adef: WebNodeDefinition = get_node_def(active_id)
		if adef != null:
			active_zones[adef.zone_id] = true

	var total: int = _ordered_ids.size()
	var fallback_id: StringName = &""
	for step: int in range(total):
		var idx: int = (_hvt_cycle_cursor + step) % total
		var nid: StringName = _ordered_ids[idx]
		if is_node_unlocked(nid) or _active_hvts.has(nid):
			continue
		if fallback_id == &"":
			fallback_id = nid
		var def: WebNodeDefinition = get_node_def(nid)
		if def != null and not active_zones.has(def.zone_id):
			_hvt_cycle_cursor = (idx + 1) % total
			return nid

	if fallback_id != &"":
		var fb_idx: int = _ordered_ids.find(fallback_id)
		if fb_idx != -1:
			_hvt_cycle_cursor = (fb_idx + 1) % total
	return fallback_id


func _choose_hvt_scene_path(def: WebNodeDefinition) -> String:
	var title_low: String = def.target_name.to_lower()
	if title_low.begins_with("dr."):
		return HVT_CIVILIAN_SCENE_PATH
	return HVT_COMMANDER_SCENE_PATH


func _pick_district_spawn_pos(zone_id: StringName) -> Vector3:
	var anchors_v: Variant = DISTRICT_PATROL_ANCHORS.get(zone_id, DISTRICT_PATROL_ANCHORS[&"yellow_quarantine"])
	var anchors: Array = anchors_v as Array if anchors_v is Array else []
	if anchors.is_empty():
		return Vector3(-13.0, 0.05, -10.0)
	var counter: int = int(_anchor_counters.get(zone_id, 0))
	_anchor_counters[zone_id] = counter + 1
	var raw_v: Variant = anchors[counter % anchors.size()]
	var base_pos: Vector3 = raw_v as Vector3 if raw_v is Vector3 else Vector3(-13.0, 0.05, -10.0)
	return _resolve_road_safe_hvt_pos(base_pos)


func _resolve_road_safe_hvt_pos(candidate: Vector3) -> Vector3:
	var tree: SceneTree = get_tree()
	if tree != null:
		for src: Node in tree.get_nodes_in_group(&"city_map_source"):
			if src != null and is_instance_valid(src):
				if src.has_method(&"is_point_clear_of_buildings") and bool(src.call(&"is_point_clear_of_buildings", candidate, 1.5)):
					return candidate
				if src.has_method(&"get_nearest_nav_point"):
					var nav_v: Variant = src.call(&"get_nearest_nav_point", candidate)
					if nav_v is Vector3:
						var nv: Vector3 = nav_v as Vector3
						return Vector3(clampf(nv.x, -13.5, 13.5), 0.05, clampf(nv.z, -150.0, 125.0))
	return candidate


func _register_existing_scene_hvts() -> void:
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for node: Node in tree.get_nodes_in_group(&"ai_actor"):
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		if node.has_method("is_dead") and bool(node.call("is_dead")):
			continue
		if not ("web_node_id" in node):
			continue
		var nid: StringName = StringName(str(node.get("web_node_id")))
		if nid == &"" or not has_node_def(nid) or is_node_unlocked(nid):
			continue
		if not _active_hvts.has(nid):
			var n3d: Node3D = node as Node3D
			n3d.add_to_group(&"web_hvt")
			n3d.add_to_group(&"web_target")
			attach_hvt_dna_marker(n3d)
			_active_hvts[nid] = n3d


func _prune_active_hvts() -> void:
	var stale_keys: Array[StringName] = []
	for k_v: Variant in _active_hvts.keys():
		var nid: StringName = StringName(str(k_v))
		var actor: Node = _active_hvts[k_v] as Node
		var dead_or_gone: bool = (
			actor == null
			or not is_instance_valid(actor)
			or not actor.is_inside_tree()
			or (actor.has_method("is_dead") and bool(actor.call("is_dead")))
			or is_node_unlocked(nid)
		)
		if dead_or_gone:
			stale_keys.append(nid)
	for sk: StringName in stale_keys:
		_active_hvts.erase(sk)

	var midx: int = _dna_markers.size() - 1
	while midx >= 0:
		var m: Node3D = _dna_markers[midx]
		if m == null or not is_instance_valid(m) or not m.is_inside_tree():
			_dna_markers.remove_at(midx)
		midx -= 1


func _animate_dna_markers(dt: float, capture_frozen: bool) -> void:
	var idx: int = _dna_markers.size() - 1
	while idx >= 0:
		var m: Node3D = _dna_markers[idx]
		if m == null or not is_instance_valid(m) or not m.is_inside_tree():
			_dna_markers.remove_at(idx)
			idx -= 1
			continue
		m.visible = not capture_frozen
		if m.visible:
			m.rotation.y += dt * 1.9
			m.position.y = 2.55 + sin(_hvt_anim_time * 2.8 + float(idx)) * 0.08
		idx -= 1


func _is_capture_frozen() -> bool:
	var tree: SceneTree = get_tree()
	if tree == null or tree.current_scene == null:
		return false
	var harness: Node = tree.current_scene.get_node_or_null("CaptureHarness")
	if harness != null and "is_active" in harness and bool(harness.get("is_active")):
		return true
	return false


func _on_entity_consumed(
	_consumer: Node,
	_victim_archetype: StringName,
	_disguise_id: StringName,
	_heal_amount: float,
	_was_stealth: bool,
	web_node_id: StringName
) -> void:
	if web_node_id != &"":
		unlock_node(web_node_id)
		_hvt_spawn_timer = minf(_hvt_spawn_timer, 1.2)
