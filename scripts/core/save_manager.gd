class_name SaveManager
extends Node

## Atomic JSON Save/Load manager for BlacklightGameState and world snapshot metadata.
## Writes to `<slot>.json.tmp`, validates JSON integrity, and atomically renames to `<slot>.json`.
## Supports injectable `save_dir` for isolated deterministic headless unit tests.

static var instance: SaveManager

const SAVE_SCHEMA_VERSION: int = 1

@export var save_dir: String = "user://saves"


func _enter_tree() -> void:
	instance = self
	add_to_group(&"save_manager")


func _exit_tree() -> void:
	if instance == self:
		instance = null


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

	# Verify tmp file parses cleanly before committing atomic rename.
	var verify_text: String = FileAccess.get_file_as_string(tmp_path)
	var parsed: Dictionary = _parse_json_dict(verify_text)
	if parsed.is_empty():
		DirAccess.remove_absolute(ProjectSettings.globalize_path(tmp_path))
		_emit_save_completed(false, final_path)
		return false

	var tmp_abs: String = ProjectSettings.globalize_path(tmp_path)
	var final_abs: String = ProjectSettings.globalize_path(final_path)
	var rename_err: Error = DirAccess.rename_absolute(tmp_abs, final_abs)
	if rename_err != OK:
		DirAccess.remove_absolute(tmp_abs)
		_emit_save_completed(false, final_path)
		return false

	_emit_save_completed(true, final_path)
	return true


func load_game(slot_name: String = "slot_0") -> Dictionary:
	var final_path: String = get_slot_path(slot_name)
	if not FileAccess.file_exists(final_path):
		_emit_load_completed(false, final_path)
		return {}

	var raw_text: String = FileAccess.get_file_as_string(final_path)
	if raw_text.strip_edges().is_empty():
		_emit_load_completed(false, final_path)
		return {}

	var payload: Dictionary = _parse_json_dict(raw_text)
	if payload.is_empty():
		_emit_load_completed(false, final_path)
		return {}

	var gs_v: Variant = payload.get("game_state", null)
	if not (gs_v is Dictionary):
		_emit_load_completed(false, final_path)
		return {}

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.from_save_dict(gs_v as Dictionary)

	var ws_v: Variant = payload.get("world_state", {})
	if ws_v is Dictionary:
		payload["world_state"] = _deserialize_world_state(ws_v as Dictionary)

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
		if not p_dict.is_empty():
			var gs_dict: Dictionary = p_dict.get("game_state", {}) as Dictionary
			results.append({
				"slot": str(p_dict.get("slot", fname.get_basename())),
				"path": full_path,
				"timestamp_unix": int(p_dict.get("timestamp_unix", 0)),
				"ep": int(gs_dict.get("ep", 0)),
				"zone_id": str(gs_dict.get("current_zone_id", "yellow_quarantine")),
				"completed_missions": (gs_dict.get("completed_missions", []) as Array).size(),
			})
	return results


static func _parse_json_dict(raw_text: String) -> Dictionary:
	if raw_text.strip_edges().is_empty():
		return {}
	var json := JSON.new()
	if json.parse(raw_text) != OK:
		return {}
	if json.data is Dictionary:
		return json.data as Dictionary
	return {}


func delete_save(slot_name: String = "slot_0") -> bool:
	var final_path: String = get_slot_path(slot_name)
	var final_abs: String = ProjectSettings.globalize_path(final_path)
	if not FileAccess.file_exists(final_path):
		return false
	return DirAccess.remove_absolute(final_abs) == OK


func _serialize_world_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k_v: Variant in raw.keys():
		var key: String = str(k_v)
		var val: Variant = raw[k_v]
		if val is Vector3:
			var v3: Vector3 = val as Vector3
			out[key] = {"__type": "Vector3", "x": v3.x, "y": v3.y, "z": v3.z}
		else:
			out[key] = val
	return out


func _deserialize_world_state(raw: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for k_v: Variant in raw.keys():
		var key: String = str(k_v)
		var val: Variant = raw[k_v]
		if val is Dictionary:
			var d: Dictionary = val as Dictionary
			if str(d.get("__type", "")) == "Vector3":
				out[key] = Vector3(float(d.get("x", 0.0)), float(d.get("y", 0.0)), float(d.get("z", 0.0)))
				continue
		out[key] = val
	return out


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
