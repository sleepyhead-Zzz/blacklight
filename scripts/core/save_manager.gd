class_name SaveManager
extends Node

## Autoload-safe atomic JSON Save/Load manager for BlacklightGameState and world snapshot metadata.
## - Strictly validates schema_version on load (rejects missing/unsupported/corrupt versions cleanly)
## - Writes to `<slot>.json.tmp`, validates JSON integrity, and safely replaces `<slot>.json` on POSIX & Windows
## - Supports recursive Vector3/Vector2/Dictionary/Array serialization
## - Emits & invokes world-restoration hooks so loaded state restores player position, landmarks, and active mission
## - Supports injectable `save_dir` for isolated deterministic headless unit tests

signal world_state_restore_requested(world_state: Dictionary, game_state_snapshot: Dictionary)

static var instance: SaveManager

const SAVE_SCHEMA_VERSION: int = 1
const MIN_SUPPORTED_SCHEMA_VERSION: int = 1
const MAX_SUPPORTED_SCHEMA_VERSION: int = 1

@export var save_dir: String = "user://saves"

var last_loaded_world_state: Dictionary = {}
var last_load_error: String = ""

var _previous_instance: SaveManager = null
var _world_restorers: Array[Callable] = []


func _enter_tree() -> void:
	if instance != null and instance != self and is_instance_valid(instance):
		_previous_instance = instance
	instance = self
	add_to_group(&"save_manager")


func _exit_tree() -> void:
	if instance == self:
		if _previous_instance != null and is_instance_valid(_previous_instance):
			instance = _previous_instance
		else:
			instance = null
	_previous_instance = null
	_world_restorers.clear()


func register_world_restorer(cb: Callable) -> void:
	if not cb.is_valid():
		return
	if not (cb in _world_restorers):
		_world_restorers.append(cb)


func unregister_world_restorer(cb: Callable) -> void:
	_world_restorers.erase(cb)


func get_slot_path(slot_name: String = "slot_0") -> String:
	var clean_slot: String = _sanitize_slot_name(slot_name)
	return save_dir.path_join(clean_slot + ".json")


func has_save(slot_name: String = "slot_0") -> bool:
	var path: String = get_slot_path(slot_name)
	return FileAccess.file_exists(path)


func save_game(slot_name: String = "slot_0", extra_world_state: Dictionary = {}) -> bool:
	var final_path: String = get_slot_path(slot_name)
	var tmp_path: String = final_path + ".tmp"

	var abs_dir: String = ProjectSettings.globalize_path(save_dir)
	var mk_err: Error = DirAccess.make_dir_recursive_absolute(abs_dir)
	if mk_err != OK:
		_emit_save_completed(false, final_path)
		return false

	var game_state_dict: Dictionary = {}
	if BlacklightGameState.instance != null:
		game_state_dict = BlacklightGameState.instance.to_save_dict()

	var payload: Dictionary = {
		"schema_version": SAVE_SCHEMA_VERSION,
		"slot": _sanitize_slot_name(slot_name),
		"timestamp_unix": int(Time.get_unix_time_from_system()),
		"game_state": game_state_dict,
		"world_state": _serialize_world_state(extra_world_state),
	}

	var json_text: String = JSON.stringify(payload, "\t") + "\n"
	var file: FileAccess = FileAccess.open(tmp_path, FileAccess.WRITE)
	if file == null:
		_emit_save_completed(false, final_path)
		return false
	file.store_string(json_text)
	file.flush()
	file.close()

	# Verify tmp file parses cleanly and passes schema check before replacing destination.
	var verify_text: String = FileAccess.get_file_as_string(tmp_path)
	var parsed: Dictionary = _parse_json_dict(verify_text)
	var tmp_abs: String = ProjectSettings.globalize_path(tmp_path)
	if parsed.is_empty() or not _is_supported_schema_version(parsed.get("schema_version", null)):
		DirAccess.remove_absolute(tmp_abs)
		_emit_save_completed(false, final_path)
		return false

	var final_abs: String = ProjectSettings.globalize_path(final_path)
	var replace_err: Error = _atomic_replace_file(tmp_abs, final_abs)
	if replace_err != OK:
		if FileAccess.file_exists(tmp_path):
			DirAccess.remove_absolute(tmp_abs)
		_emit_save_completed(false, final_path)
		return false

	_emit_save_completed(true, final_path)
	return true


func load_game(slot_name: String = "slot_0") -> Dictionary:
	last_load_error = ""
	var final_path: String = get_slot_path(slot_name)
	if not FileAccess.file_exists(final_path):
		last_load_error = "Save file not found."
		_emit_load_completed(false, final_path)
		return {}

	var raw_text: String = FileAccess.get_file_as_string(final_path)
	if raw_text.strip_edges().is_empty():
		last_load_error = "Save file is empty."
		_emit_load_completed(false, final_path)
		return {}

	var payload: Dictionary = _parse_json_dict(raw_text)
	if payload.is_empty():
		last_load_error = "Save file contains corrupt JSON."
		_emit_load_completed(false, final_path)
		return {}

	if not payload.has("schema_version") or not _is_supported_schema_version(payload.get("schema_version", null)):
		last_load_error = "Unsupported or invalid save schema_version: %s" % str(payload.get("schema_version", null))
		_emit_load_completed(false, final_path)
		return {}

	var gs_v: Variant = payload.get("game_state", null)
	if not (gs_v is Dictionary):
		last_load_error = "Save payload missing valid game_state dictionary."
		_emit_load_completed(false, final_path)
		return {}
	var gs_dict: Dictionary = gs_v as Dictionary

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.from_save_dict(gs_dict)

	var ws_deserialized: Dictionary = {}
	var ws_v: Variant = payload.get("world_state", {})
	if ws_v is Dictionary:
		ws_deserialized = _deserialize_world_state(ws_v as Dictionary)
	payload["world_state"] = ws_deserialized
	last_loaded_world_state = ws_deserialized.duplicate(true)

	_invoke_world_restoration_hook(ws_deserialized, gs_dict)
	_emit_load_completed(true, final_path)
	return payload


func list_saves() -> Array[Dictionary]:
	var results: Array[Dictionary] = []
	var abs_dir: String = ProjectSettings.globalize_path(save_dir)
	if not DirAccess.dir_exists_absolute(abs_dir):
		return results
	var dir: DirAccess = DirAccess.open(abs_dir)
	if dir == null:
		return results

	var filenames: Array[String] = []
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and entry.ends_with(".json") and not entry.ends_with(".tmp"):
			filenames.append(entry)
		entry = dir.get_next()
	dir.list_dir_end()
	filenames.sort()

	for fname: String in filenames:
		var full_path: String = save_dir.path_join(fname)
		var raw_text: String = FileAccess.get_file_as_string(full_path)
		var p_dict: Dictionary = _parse_json_dict(raw_text)
		if p_dict.is_empty() or not _is_supported_schema_version(p_dict.get("schema_version", null)):
			continue
		var gs_v: Variant = p_dict.get("game_state", {})
		var gs_dict: Dictionary = gs_v as Dictionary if gs_v is Dictionary else {}
		var completed_v: Variant = gs_dict.get("completed_missions", [])
		var completed_count: int = (completed_v as Array).size() if completed_v is Array else 0
		results.append({
			"slot": str(p_dict.get("slot", fname.get_basename())),
			"path": full_path,
			"schema_version": int(float(p_dict.get("schema_version", SAVE_SCHEMA_VERSION))),
			"timestamp_unix": int(p_dict.get("timestamp_unix", 0)),
			"ep": int(gs_dict.get("ep", 0)),
			"zone_id": str(gs_dict.get("current_zone_id", "yellow_quarantine")),
			"completed_missions": completed_count,
		})
	return results


func delete_save(slot_name: String = "slot_0") -> bool:
	var final_path: String = get_slot_path(slot_name)
	var final_abs: String = ProjectSettings.globalize_path(final_path)
	if not FileAccess.file_exists(final_path):
		return false
	return DirAccess.remove_absolute(final_abs) == OK


static func _is_supported_schema_version(ver_v: Variant) -> bool:
	if typeof(ver_v) != TYPE_INT and typeof(ver_v) != TYPE_FLOAT:
		return false
	var fval: float = float(ver_v)
	if is_nan(fval) or is_inf(fval) or fval != floor(fval):
		return false
	var ver_int: int = int(fval)
	return ver_int >= MIN_SUPPORTED_SCHEMA_VERSION and ver_int <= MAX_SUPPORTED_SCHEMA_VERSION


static func _atomic_replace_file(tmp_abs: String, final_abs: String) -> Error:
	# Fast path: atomic POSIX rename (also succeeds on Windows when destination does not yet exist).
	var rename_err: Error = DirAccess.rename_absolute(tmp_abs, final_abs)
	if rename_err == OK:
		return OK

	# Cross-platform Windows fallback when destination already exists: swap via .bak with rollback.
	var bak_abs: String = final_abs + ".bak"
	if FileAccess.file_exists(bak_abs):
		DirAccess.remove_absolute(bak_abs)

	var moved_existing: bool = false
	if FileAccess.file_exists(final_abs):
		var bak_err: Error = DirAccess.rename_absolute(final_abs, bak_abs)
		if bak_err != OK:
			return bak_err
		moved_existing = true

	var second_err: Error = DirAccess.rename_absolute(tmp_abs, final_abs)
	if second_err == OK:
		if moved_existing and FileAccess.file_exists(bak_abs):
			DirAccess.remove_absolute(bak_abs)
		return OK

	# Roll back previous save if replacement failed.
	if moved_existing and FileAccess.file_exists(bak_abs):
		DirAccess.rename_absolute(bak_abs, final_abs)
	return second_err


func _invoke_world_restoration_hook(world_state: Dictionary, gs_dict: Dictionary) -> void:
	# 1. Restore live scene player position, landmarks, and active mission when in a loaded world.
	var tree: SceneTree = get_tree()
	if tree != null:
		_restore_player_transform(tree, world_state)
		_restore_destroyed_landmarks(tree)
		_restore_active_mission()

	# 2. Notify custom registered restorer callbacks & listeners.
	for cb: Callable in _world_restorers:
		if cb.is_valid():
			cb.call(world_state, gs_dict)
	world_state_restore_requested.emit(world_state, gs_dict)


func _restore_player_transform(tree: SceneTree, world_state: Dictionary) -> void:
	var pos_v: Variant = world_state.get("player_position", world_state.get("player_pos", null))
	if not (pos_v is Vector3):
		return
	var player_node: Node3D = null
	var players: Array[Node] = tree.get_nodes_in_group("player")
	for p: Node in players:
		if p is Node3D and is_instance_valid(p) and not p.is_queued_for_deletion():
			player_node = p as Node3D
			break
	if player_node == null and tree.current_scene != null:
		var candidate: Node = tree.current_scene.get_node_or_null("Player")
		if candidate is Node3D:
			player_node = candidate as Node3D
	if player_node == null or not player_node.is_inside_tree():
		return
	player_node.global_position = pos_v as Vector3
	if player_node is CharacterBody3D:
		(player_node as CharacterBody3D).velocity = Vector3.ZERO
	if world_state.has("player_yaw") and (world_state["player_yaw"] is float or world_state["player_yaw"] is int):
		var rot: Vector3 = player_node.rotation
		rot.y = float(world_state["player_yaw"])
		player_node.rotation = rot


func _restore_destroyed_landmarks(tree: SceneTree) -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null or gs.destroyed_landmarks.is_empty():
		return
	var checked: Dictionary = {}
	for group_name: String in ["landmark", "hive", "military_base"]:
		for node: Node in tree.get_nodes_in_group(group_name):
			if node == null or not is_instance_valid(node):
				continue
			var nid: int = node.get_instance_id()
			if checked.has(nid):
				continue
			checked[nid] = true
			var lid_v: Variant = node.get("landmark_id")
			if lid_v == null:
				continue
			var lid := StringName(str(lid_v))
			if lid != &"" and lid in gs.destroyed_landmarks:
				if node.has_method("restore_destroyed_state"):
					node.call("restore_destroyed_state")
				elif node.has_method("set_destroyed_from_save"):
					node.call("set_destroyed_from_save")


func _restore_active_mission() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null or gs.active_mission_id == &"":
		return
	if gs.active_mission_id in gs.completed_missions:
		return
	var mm: MissionManager = MissionManager.instance
	if mm == null or not is_instance_valid(mm):
		return
	if mm.active_mission == null or mm.active_mission.mission_id != gs.active_mission_id:
		mm.start_mission(gs.active_mission_id)


static func _parse_json_dict(raw_text: String) -> Dictionary:
	if raw_text.strip_edges().is_empty():
		return {}
	var json := JSON.new()
	if json.parse(raw_text) != OK:
		return {}
	if json.data is Dictionary:
		return json.data as Dictionary
	return {}


func _serialize_world_state(raw: Dictionary) -> Dictionary:
	var res: Variant = _serialize_variant(raw)
	return res as Dictionary if res is Dictionary else {}


func _deserialize_world_state(raw: Dictionary) -> Dictionary:
	var res: Variant = _deserialize_variant(raw)
	return res as Dictionary if res is Dictionary else {}


static func _serialize_variant(val: Variant) -> Variant:
	if val is Vector3:
		var v3: Vector3 = val as Vector3
		return {"__type": "Vector3", "x": v3.x, "y": v3.y, "z": v3.z}
	if val is Vector2:
		var v2: Vector2 = val as Vector2
		return {"__type": "Vector2", "x": v2.x, "y": v2.y}
	if val is StringName:
		return str(val)
	if val is Dictionary:
		var d_in: Dictionary = val as Dictionary
		var d_out: Dictionary = {}
		for k_v: Variant in d_in.keys():
			d_out[str(k_v)] = _serialize_variant(d_in[k_v])
		return d_out
	if val is Array:
		var a_in: Array = val as Array
		var a_out: Array = []
		for item: Variant in a_in:
			a_out.append(_serialize_variant(item))
		return a_out
	return val


static func _deserialize_variant(val: Variant) -> Variant:
	if val is Dictionary:
		var d_in: Dictionary = val as Dictionary
		var type_tag: String = str(d_in.get("__type", ""))
		if type_tag == "Vector3":
			return Vector3(float(d_in.get("x", 0.0)), float(d_in.get("y", 0.0)), float(d_in.get("z", 0.0)))
		if type_tag == "Vector2":
			return Vector2(float(d_in.get("x", 0.0)), float(d_in.get("y", 0.0)))
		var d_out: Dictionary = {}
		for k_v: Variant in d_in.keys():
			d_out[str(k_v)] = _deserialize_variant(d_in[k_v])
		return d_out
	if val is Array:
		var a_in: Array = val as Array
		var a_out: Array = []
		for item: Variant in a_in:
			a_out.append(_deserialize_variant(item))
		return a_out
	return val


func _sanitize_slot_name(slot_name: String) -> String:
	var cleaned: String = slot_name.strip_edges()
	if cleaned.is_empty():
		return "slot_0"
	cleaned = cleaned.replace("/", "_").replace("\\", "_").replace("..", "_")
	return cleaned


func _emit_save_completed(success: bool, slot_path: String) -> void:
	if GameEventBus.instance != null:
		GameEventBus.instance.save_completed.emit(success, slot_path)


func _emit_load_completed(success: bool, slot_path: String) -> void:
	if GameEventBus.instance != null:
		GameEventBus.instance.load_completed.emit(success, slot_path)
