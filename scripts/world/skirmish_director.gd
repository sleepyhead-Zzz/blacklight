class_name SkirmishDirector
extends Node3D

## Stages dynamic Blackwatch vs Infected Manhattan border skirmishes AND dispatches
## Blackwatch Strike Team waves (APCs, Tanks, Attack Helicopters) on EventBus.strike_team_dispatched.
## Strictly enforces Apple M1 Pro military vehicle budget (<= 3 active military vehicles).

const HARD_MILITARY_VEHICLE_CAP: int = 3

const APC_SCENE_PATH: String = "res://scenes/vehicles/blackwatch_apc.tscn"
const TANK_SCENE_PATH: String = "res://scenes/vehicles/blackwatch_tank.tscn"
const HELI_SCENE_PATH: String = "res://scenes/vehicles/blackwatch_heli.tscn"
const TROOPER_SCENE_PATH: String = "res://scenes/entities/blackwatch_trooper.tscn"
const HEAVY_SCENE_PATH: String = "res://scenes/entities/blackwatch_heavy.tscn"
const COMMANDER_SCENE_PATH: String = "res://scenes/entities/blackwatch_commander.tscn"
const WALKER_SCENE_PATH: String = "res://scenes/entities/walker_civilian.tscn"
const HUNTER_SCENE_PATH: String = "res://scenes/entities/hunter_brawler.tscn"

@export var max_military_vehicles: int = 3
@export var max_active_skirmishes: int = 2
@export var border_skirmish_z: float = -54.0
@export var skirmish_cooldown_sec: float = 35.0
@export var auto_trigger_border_skirmishes: bool = false

var allow_proxy_fallback: bool = false
var scene_overrides: Dictionary = {}

var _military_vehicles: Array[Node3D] = []
var _skirmish_units: Array[Node3D] = []
var _active_skirmishes: Array[Dictionary] = []
var _cooldown_timer: float = 0.0
var _spawn_serial: int = 0


func _ready() -> void:
	max_military_vehicles = clampi(max_military_vehicles, 1, HARD_MILITARY_VEHICLE_CAP)
	add_to_group(&"skirmish_director")
	_connect_events()


func _exit_tree() -> void:
	_disconnect_events()


func _connect_events() -> void:
	if GameEventBus.instance == null:
		return
	if not GameEventBus.instance.strike_team_dispatched.is_connected(_on_strike_team_dispatched):
		GameEventBus.instance.strike_team_dispatched.connect(_on_strike_team_dispatched)
	if not GameEventBus.instance.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		GameEventBus.instance.vehicle_destroyed.connect(_on_vehicle_destroyed)
	if not GameEventBus.instance.zone_entered.is_connected(_on_zone_entered):
		GameEventBus.instance.zone_entered.connect(_on_zone_entered)


func _disconnect_events() -> void:
	if GameEventBus.instance == null:
		return
	if GameEventBus.instance.strike_team_dispatched.is_connected(_on_strike_team_dispatched):
		GameEventBus.instance.strike_team_dispatched.disconnect(_on_strike_team_dispatched)
	if GameEventBus.instance.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		GameEventBus.instance.vehicle_destroyed.disconnect(_on_vehicle_destroyed)
	if GameEventBus.instance.zone_entered.is_connected(_on_zone_entered):
		GameEventBus.instance.zone_entered.disconnect(_on_zone_entered)


func _process(delta: float) -> void:
	_cooldown_timer = maxf(_cooldown_timer - delta, 0.0)
	_prune_dead_refs()


func _on_zone_entered(zone_id: StringName, _zone_type: StringName, _display_name: String) -> void:
	if not auto_trigger_border_skirmishes or _cooldown_timer > 0.0:
		return
	if zone_id == &"red_infected_core" or zone_id == &"yellow_quarantine":
		if _active_skirmishes.size() < max_active_skirmishes:
			trigger_border_skirmish(Vector3(0.0, 0.0, border_skirmish_z))


func _on_strike_team_dispatched(alert_level: int, target_pos: Vector3) -> void:
	dispatch_strike_team(alert_level, target_pos)


func _on_vehicle_destroyed(vehicle: Node3D, _world_pos: Vector3) -> void:
	var idx: int = _military_vehicles.find(vehicle)
	if idx != -1:
		_military_vehicles.remove_at(idx)


func trigger_border_skirmish(origin: Vector3) -> Dictionary:
	_prune_dead_refs()
	if _active_skirmishes.size() >= max_active_skirmishes:
		return {"started": false, "blackwatch_spawned": 0, "infected_spawned": 0}

	_cooldown_timer = skirmish_cooldown_sec
	var bw_spawned: int = 0
	var inf_spawned: int = 0

	var bw_offsets: Array[Vector3] = [
		Vector3(-6.0, 0.05, 8.0),
		Vector3(0.0, 0.05, 9.5),
		Vector3(6.0, 0.05, 8.0),
	]
	for i: int in range(bw_offsets.size()):
		var key: StringName = &"blackwatch_heavy" if i == 1 else &"blackwatch_trooper"
		var scene_path: String = HEAVY_SCENE_PATH if i == 1 else TROOPER_SCENE_PATH
		var u: Node3D = _spawn_actor(key, scene_path, origin + bw_offsets[i])
		if u != null:
			_skirmish_units.append(u)
			bw_spawned += 1

	var inf_offsets: Array[Vector3] = [
		Vector3(-5.5, 0.05, -9.0),
		Vector3(0.0, 0.05, -11.0),
		Vector3(5.5, 0.05, -9.0),
		Vector3(2.5, 0.05, -13.0),
	]
	for i: int in range(inf_offsets.size()):
		var key: StringName = &"hunter_brawler" if i == 1 else &"walker_civilian"
		var scene_path: String = HUNTER_SCENE_PATH if i == 1 else WALKER_SCENE_PATH
		var u: Node3D = _spawn_actor(key, scene_path, origin + inf_offsets[i])
		if u != null:
			_skirmish_units.append(u)
			inf_spawned += 1

	var record: Dictionary = {
		"origin": origin,
		"blackwatch_spawned": bw_spawned,
		"infected_spawned": inf_spawned,
	}
	_active_skirmishes.append(record)

	if GameEventBus.instance != null:
		GameEventBus.instance.faction_skirmish_started.emit(origin, &"blackwatch", &"infected")

	return {"started": true, "blackwatch_spawned": bw_spawned, "infected_spawned": inf_spawned}


func dispatch_strike_team(alert_level: int, target_pos: Vector3) -> Dictionary:
	_prune_dead_refs()
	var clamped_alert: int = clampi(alert_level, 1, 5)
	var cap: int = mini(max_military_vehicles, HARD_MILITARY_VEHICLE_CAP)

	var desired_vehicles: Array[Dictionary] = []
	if clamped_alert == 2:
		desired_vehicles = [
			{"key": &"blackwatch_apc", "path": APC_SCENE_PATH, "offset": Vector3(-8.0, 0.05, 36.0)},
		]
	elif clamped_alert == 3:
		desired_vehicles = [
			{"key": &"blackwatch_apc", "path": APC_SCENE_PATH, "offset": Vector3(-8.0, 0.05, 34.0)},
			{"key": &"blackwatch_apc", "path": APC_SCENE_PATH, "offset": Vector3(8.0, 0.05, -34.0)},
		]
	elif clamped_alert == 4:
		desired_vehicles = [
			{"key": &"blackwatch_heli", "path": HELI_SCENE_PATH, "offset": Vector3(14.0, 32.0, -28.0)},
			{"key": &"blackwatch_apc", "path": APC_SCENE_PATH, "offset": Vector3(-8.0, 0.05, 34.0)},
		]
	elif clamped_alert >= 5:
		desired_vehicles = [
			{"key": &"blackwatch_tank", "path": TANK_SCENE_PATH, "offset": Vector3(-6.0, 0.05, 38.0)},
			{"key": &"blackwatch_heli", "path": HELI_SCENE_PATH, "offset": Vector3(16.0, 36.0, -32.0)},
			{"key": &"blackwatch_apc", "path": APC_SCENE_PATH, "offset": Vector3(8.0, 0.05, -38.0)},
		]

	var vehicles_spawned: int = 0
	for spec: Dictionary in desired_vehicles:
		if _military_vehicles.size() >= cap:
			break
		var v_key: StringName = spec["key"] as StringName
		var v_path: String = str(spec["path"])
		var v_pos: Vector3 = target_pos + (spec["offset"] as Vector3)
		var v_node: Node3D = _spawn_actor(v_key, v_path, v_pos)
		if v_node != null:
			_military_vehicles.append(v_node)
			vehicles_spawned += 1

	var troops_spawned: int = 0
	var squad_count: int = mini(clamped_alert, 3)
	for i: int in range(squad_count):
		var key: StringName = &"blackwatch_commander" if (clamped_alert >= 4 and i == 0) else &"blackwatch_trooper"
		var path: String = COMMANDER_SCENE_PATH if key == &"blackwatch_commander" else TROOPER_SCENE_PATH
		var offset := Vector3(float(i - 1) * 4.5, 0.05, 24.0)
		var t_node: Node3D = _spawn_actor(key, path, target_pos + offset)
		if t_node != null:
			_skirmish_units.append(t_node)
			troops_spawned += 1

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"strike_team_klaxon", target_pos, 1.0)

	return {
		"alert_level": clamped_alert,
		"vehicles_spawned": vehicles_spawned,
		"troops_spawned": troops_spawned,
		"total_military_vehicles": _military_vehicles.size(),
	}


func _spawn_actor(key: StringName, scene_path: String, world_pos: Vector3) -> Node3D:
	var node: Node3D = null
	if scene_overrides.has(key):
		var ov_scene: PackedScene = scene_overrides[key] as PackedScene
		if ov_scene != null:
			var ov_inst: Node = ov_scene.instantiate()
			if ov_inst is Node3D:
				node = ov_inst as Node3D
			elif ov_inst != null:
				ov_inst.free()
	elif ResourceLoader.exists(scene_path):
		var res: Resource = ResourceLoader.load(scene_path)
		var packed: PackedScene = res as PackedScene
		if packed != null:
			var inst: Node = packed.instantiate()
			if inst is Node3D:
				node = inst as Node3D
			elif inst != null:
				inst.free()

	if node == null and allow_proxy_fallback:
		node = Node3D.new()
		node.set_meta("archetype", key)

	if node != null:
		_spawn_serial += 1
		node.name = "Skirmish_%s_%d" % [String(key), _spawn_serial]
		add_child(node)
		node.global_position = world_pos
	return node


func _prune_dead_refs() -> void:
	var i: int = _military_vehicles.size() - 1
	while i >= 0:
		var v: Node3D = _military_vehicles[i]
		if v == null or not is_instance_valid(v) or (v.has_method("is_dead") and bool(v.call("is_dead"))):
			_military_vehicles.remove_at(i)
		i -= 1

	var j: int = _skirmish_units.size() - 1
	while j >= 0:
		var u: Node3D = _skirmish_units[j]
		if u == null or not is_instance_valid(u) or (u.has_method("is_dead") and bool(u.call("is_dead"))):
			_skirmish_units.remove_at(j)
		j -= 1


func get_active_military_vehicle_count() -> int:
	_prune_dead_refs()
	return _military_vehicles.size()


func get_active_skirmish_count() -> int:
	return _active_skirmishes.size()


func clear_all() -> void:
	for v: Node3D in _military_vehicles:
		if v != null and is_instance_valid(v):
			v.queue_free()
	_military_vehicles.clear()
	for u: Node3D in _skirmish_units:
		if u != null and is_instance_valid(u):
			u.queue_free()
	_skirmish_units.clear()
	_active_skirmishes.clear()
