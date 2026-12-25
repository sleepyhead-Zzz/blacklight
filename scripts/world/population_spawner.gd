class_name PopulationSpawner
extends Node3D

## Distance-culled Manhattan NPC population director obeying strict Apple M1 Pro budgets (<= 28 NPCs).
## Dynamically resolves Track 4A entity scenes via ResourceLoader.exists() so zero parse-time
## dependency exists on sibling tracks, and weights spawns by active DistrictConfig.

const HARD_NPC_CAP: int = 28

const FACTION_SCENE_CANDIDATES: Dictionary = {
	&"civilian": [
		"res://scenes/entities/civilian.tscn",
	],
	&"blackwatch": [
		"res://scenes/entities/blackwatch_trooper.tscn",
		"res://scenes/entities/blackwatch_heavy.tscn",
		"res://scenes/entities/blackwatch_commander.tscn",
	],
	&"infected": [
		"res://scenes/entities/walker_civilian.tscn",
		"res://scenes/entities/walker_hazmat.tscn",
		"res://scenes/entities/hunter_brawler.tscn",
	],
}

@export var max_active_npcs: int = 24
@export var spawn_interval_sec: float = 1.25
@export var spawn_radius_min: float = 20.0
@export var spawn_radius_max: float = 82.0
@export var despawn_radius: float = 115.0
@export var auto_tick: bool = true
@export var seed: int = 202651

var scene_overrides: Dictionary = {} ## Optional faction -> PackedScene override for isolated tests
var allow_proxy_fallback: bool = false

var _active_entries: Array[Dictionary] = []
var _scene_cache: Dictionary = {}
var _spawn_timer: float = 0.0
var _rng := RandomNumberGenerator.new()
var _last_player_pos: Vector3 = Vector3(0.0, 0.0, 14.0)
var _has_player_pos: bool = false
var _spawn_serial: int = 0


func _ready() -> void:
	_rng.seed = seed
	max_active_npcs = clampi(max_active_npcs, 1, HARD_NPC_CAP)
	add_to_group(&"population_spawner")
	if GameEventBus.instance != null:
		if not GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			GameEventBus.instance.player_telemetry_updated.connect(_on_player_telemetry_updated)


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			GameEventBus.instance.player_telemetry_updated.disconnect(_on_player_telemetry_updated)


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	var pos_v: Variant = telemetry.get("position", null)
	if pos_v is Vector3:
		_last_player_pos = pos_v as Vector3
		_has_player_pos = true


func _process(delta: float) -> void:
	if not auto_tick or not _has_player_pos:
		return
	tick_population(_last_player_pos, delta)


func tick_population(player_pos: Vector3, delta: float) -> void:
	_last_player_pos = player_pos
	_has_player_pos = true
	_prune_and_cull(player_pos)

	var effective_cap: int = _get_effective_cap()
	if _active_entries.size() >= effective_cap:
		return

	_spawn_timer += delta
	if _spawn_timer < spawn_interval_sec:
		return
	_spawn_timer = 0.0

	var weights: Dictionary = _resolve_faction_weights(player_pos)
	var faction: StringName = _pick_weighted_faction(weights)
	var spawn_pos: Vector3 = _pick_sidewalk_spawn_position(player_pos)
	spawn_npc_for_faction(faction, spawn_pos)


func spawn_npc_for_faction(faction: StringName, world_pos: Vector3) -> Node3D:
	var effective_cap: int = _get_effective_cap()
	if _active_entries.size() >= effective_cap:
		return null

	var node: Node3D = _instantiate_faction_actor(faction)
	if node == null:
		return null

	_spawn_serial += 1
	node.name = "Pop_%s_%d" % [String(faction), _spawn_serial]
	add_child(node)
	node.global_position = world_pos
	_active_entries.append({
		"node": node,
		"faction": faction,
	})
	return node


func _instantiate_faction_actor(faction: StringName) -> Node3D:
	if scene_overrides.has(faction):
		var ov_scene: PackedScene = scene_overrides[faction] as PackedScene
		if ov_scene != null:
			var ov_inst: Node = ov_scene.instantiate()
			if ov_inst is Node3D:
				return ov_inst as Node3D
			if ov_inst != null:
				ov_inst.free()

	var candidates: Array = FACTION_SCENE_CANDIDATES.get(faction, []) as Array
	var available: Array[String] = []
	for path_v: Variant in candidates:
		var path_str: String = str(path_v)
		if ResourceLoader.exists(path_str):
			available.append(path_str)

	if not available.is_empty():
		var chosen_path: String = _choose_archetype_path(faction, available)
		var packed: PackedScene = _load_cached_scene(chosen_path)
		if packed != null:
			var inst: Node = packed.instantiate()
			if inst is Node3D:
				return inst as Node3D
			if inst != null:
				inst.free()

	if allow_proxy_fallback:
		var proxy := Node3D.new()
		proxy.set_meta("faction", faction)
		proxy.add_to_group(faction)
		return proxy

	return null


func _choose_archetype_path(faction: StringName, available: Array[String]) -> String:
	if available.size() == 1:
		return available[0]
	var roll: float = _rng.randf()
	if faction == &"infected":
		# Majority walkers (~82%), occasional Hunter (~18%).
		if roll < 0.82:
			return available[0] if roll < 0.55 else available[mini(1, available.size() - 1)]
		return available[available.size() - 1]
	if faction == &"blackwatch":
		# Majority troopers (~72%), heavies (~20%), commanders (~8%).
		if roll < 0.72:
			return available[0]
		if roll < 0.92:
			return available[mini(1, available.size() - 1)]
		return available[available.size() - 1]
	return available[_rng.randi() % available.size()]


func _load_cached_scene(path: String) -> PackedScene:
	if _scene_cache.has(path):
		return _scene_cache[path] as PackedScene
	var res: Resource = ResourceLoader.load(path)
	var packed: PackedScene = res as PackedScene
	if packed != null:
		_scene_cache[path] = packed
	return packed


func _get_effective_cap() -> int:
	var cap: int = mini(max_active_npcs, HARD_NPC_CAP)
	if DistrictManager.instance != null and DistrictManager.instance.current_district != null:
		cap = mini(cap, DistrictManager.instance.current_district.max_active_npcs)
	return clampi(cap, 1, HARD_NPC_CAP)


func _resolve_faction_weights(player_pos: Vector3) -> Dictionary:
	if DistrictManager.instance != null:
		var dist: DistrictConfig = DistrictManager.instance.get_district_at(player_pos)
		if dist != null and not dist.faction_weights.is_empty():
			return dist.faction_weights
	return {
		&"civilian": 0.45,
		&"blackwatch": 0.35,
		&"infected": 0.20,
	}


func _pick_weighted_faction(weights: Dictionary) -> StringName:
	var total: float = 0.0
	for k: Variant in weights.keys():
		total += maxf(float(weights[k]), 0.0)
	if total <= 0.0001:
		return &"civilian"
	var cursor: float = _rng.randf() * total
	var accum: float = 0.0
	for k: Variant in weights.keys():
		accum += maxf(float(weights[k]), 0.0)
		if cursor <= accum:
			return StringName(str(k))
	return &"civilian"


func _pick_sidewalk_spawn_position(player_pos: Vector3) -> Vector3:
	# Manhattan sidewalks sit at x = +/-14.2m (clear of buildings at |x| >= 17.5m and center traffic lanes).
	var side_sign: float = -1.0 if _rng.randf() < 0.5 else 1.0
	var dir_sign: float = -1.0 if _rng.randf() < 0.5 else 1.0
	var dist_z: float = _rng.randf_range(spawn_radius_min, spawn_radius_max)
	var target_z: float = clampf(player_pos.z + dir_sign * dist_z, -165.0, 165.0)
	var target_x: float = side_sign * _rng.randf_range(13.2, 15.6)
	return Vector3(target_x, 0.05, target_z)


func _prune_and_cull(player_pos: Vector3) -> void:
	var idx: int = _active_entries.size() - 1
	while idx >= 0:
		var entry: Dictionary = _active_entries[idx]
		var node: Node3D = entry["node"] as Node3D
		var remove_entry: bool = false
		if node == null or not is_instance_valid(node):
			remove_entry = true
		elif node.has_method("is_dead") and bool(node.call("is_dead")):
			remove_entry = true
		elif node.global_position.distance_to(player_pos) > despawn_radius:
			node.queue_free()
			remove_entry = true
		if remove_entry:
			_active_entries.remove_at(idx)
		idx -= 1


func get_active_npc_count() -> int:
	var alive: int = 0
	for entry: Dictionary in _active_entries:
		var node: Node = entry["node"] as Node
		if node != null and is_instance_valid(node):
			alive += 1
	return alive


func get_counts_by_faction() -> Dictionary:
	var counts: Dictionary = {
		&"civilian": 0,
		&"blackwatch": 0,
		&"infected": 0,
	}
	for entry: Dictionary in _active_entries:
		var node: Node = entry["node"] as Node
		if node == null or not is_instance_valid(node):
			continue
		var fac: StringName = entry["faction"] as StringName
		counts[fac] = int(counts.get(fac, 0)) + 1
	return counts


func clear_all() -> void:
	for entry: Dictionary in _active_entries:
		var node: Node = entry["node"] as Node
		if node != null and is_instance_valid(node):
			node.queue_free()
	_active_entries.clear()
