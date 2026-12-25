class_name WebOfIntrigueManager
extends Node

## Manages Prototype's Web of Intrigue conspiracy memory graph.
## Loads all WebNodeDefinition resources from res://resources/web_of_intrigue/*.tres,
## tracks unlocked nodes & parent-child conspiracy links, syncs with GameState,
## awards EP + lore flags, and emits EventBus.web_node_unlocked on discovery.

static var instance: WebOfIntrigueManager

const DEFAULT_WEB_DIR: String = "res://resources/web_of_intrigue"

@export var web_resources_dir: String = DEFAULT_WEB_DIR

var _nodes_by_id: Dictionary = {} # StringName -> WebNodeDefinition
var _ordered_ids: Array[StringName] = []
var _local_unlocked_ids: Dictionary = {}


func _enter_tree() -> void:
	instance = self
	add_to_group("web_of_intrigue_manager")


func _ready() -> void:
	load_web_definitions()
	if GameEventBus.instance != null:
		if not GameEventBus.instance.entity_consumed.is_connected(_on_entity_consumed):
			GameEventBus.instance.entity_consumed.connect(_on_entity_consumed)


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.entity_consumed.is_connected(_on_entity_consumed):
			GameEventBus.instance.entity_consumed.disconnect(_on_entity_consumed)
	if instance == self:
		instance = null


func load_web_definitions(dir_path: String = "") -> int:
	_nodes_by_id.clear()
	_ordered_ids.clear()

	var target_dir: String = web_resources_dir if dir_path.is_empty() else dir_path
	if not DirAccess.dir_exists_absolute(target_dir):
		return 0

	var dir: DirAccess = DirAccess.open(target_dir)
	if dir == null:
		return 0

	var file_paths: Array[String] = []
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and entry.ends_with(".tres"):
			file_paths.append("%s/%s" % [target_dir, entry])
		entry = dir.get_next()
	dir.list_dir_end()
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
	## Returns unique undirected conspiracy edges [{from, to, unlocked}] for WebOfIntrigueUI rendering.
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
		return true

	var gs: BlacklightGameState = BlacklightGameState.instance
	var newly_unlocked: bool = gs.unlock_web_node(node_id, def.memory_title)
	if not newly_unlocked:
		return false

	if def.ep_bonus > 0:
		gs.add_ep(def.ep_bonus)
	if def.lore_flag != &"" and not (def.lore_flag in gs.lore_flags):
		gs.lore_flags.append(def.lore_flag)

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"ui_upgrade_unlock", Vector3.ZERO, 0.9)
	return true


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
