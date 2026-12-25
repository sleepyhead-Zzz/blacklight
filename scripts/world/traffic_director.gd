class_name TrafficDirector
extends Node3D

## Ambient Manhattan civilian traffic lane manager (capped strictly <= 8 active vehicles for M1 Pro).
## Drives vehicles along the 24m 4-lane N-S avenue (x = +/-3m, +/-9m) and E-W cross-streets (z = +/-54m),
## yields to vehicles ahead, and detaches cars cleanly when hijacked or destroyed.

const HARD_TRAFFIC_CAP: int = 8
const TRAFFIC_CAR_SCENE_PATH: String = "res://scenes/vehicles/nyc_traffic_car.tscn"
const REMODELED_CIV_VEHICLES: PackedStringArray = [
	"nyc_taxi.glb",
	"nyc_sedan.glb",
	"nyc_suv.glb",
	"nyc_van.glb",
	"nypd_cruiser.glb",
]

@export var max_traffic_cars: int = 8
@export var cruise_speed: float = 11.5
@export var min_following_distance: float = 12.0
@export var spawn_interval_sec: float = 1.5
@export var despawn_radius: float = 175.0
@export var auto_tick: bool = true
@export var seed: int = 202652

var scene_override: PackedScene = null
var allow_proxy_fallback: bool = false

var _lanes: Array[Dictionary] = []
var _active_cars: Array[Dictionary] = []
var _cached_scene: PackedScene = null
var _spawn_timer: float = 0.0
var _rng := RandomNumberGenerator.new()
var _last_player_pos: Vector3 = Vector3(0.0, 0.0, 14.0)
var _has_player_pos: bool = false
var _car_serial: int = 0


func _ready() -> void:
	_rng.seed = seed
	max_traffic_cars = clampi(max_traffic_cars, 1, HARD_TRAFFIC_CAP)
	add_to_group(&"traffic_director")
	_build_manhattan_lanes()
	_connect_events()


func _exit_tree() -> void:
	_disconnect_events()


func _connect_events() -> void:
	if GameEventBus.instance == null:
		return
	if not GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		GameEventBus.instance.player_telemetry_updated.connect(_on_player_telemetry_updated)
	if not GameEventBus.instance.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		GameEventBus.instance.vehicle_hijacked.connect(_on_vehicle_hijacked)
	if not GameEventBus.instance.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		GameEventBus.instance.vehicle_destroyed.connect(_on_vehicle_destroyed)


func _disconnect_events() -> void:
	if GameEventBus.instance == null:
		return
	if GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		GameEventBus.instance.player_telemetry_updated.disconnect(_on_player_telemetry_updated)
	if GameEventBus.instance.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		GameEventBus.instance.vehicle_hijacked.disconnect(_on_vehicle_hijacked)
	if GameEventBus.instance.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		GameEventBus.instance.vehicle_destroyed.disconnect(_on_vehicle_destroyed)


func _build_manhattan_lanes() -> void:
	# 4 N-S avenue lanes (x = +/-3m inner, +/-9m outer) + 2 E-W cross-street lanes (z = +/-54m).
	_lanes = [
		{"name": "Avenue_North_Inner", "start": Vector3(3.0, 0.0, 150.0), "end": Vector3(3.0, 0.0, -150.0)},
		{"name": "Avenue_South_Inner", "start": Vector3(-3.0, 0.0, -150.0), "end": Vector3(-3.0, 0.0, 150.0)},
		{"name": "Avenue_North_Outer", "start": Vector3(9.0, 0.0, 150.0), "end": Vector3(9.0, 0.0, -150.0)},
		{"name": "Avenue_South_Outer", "start": Vector3(-9.0, 0.0, -150.0), "end": Vector3(-9.0, 0.0, 150.0)},
		{"name": "CrossNorth_Westbound", "start": Vector3(135.0, 0.0, -57.5), "end": Vector3(-135.0, 0.0, -57.5)},
		{"name": "CrossSouth_Eastbound", "start": Vector3(-135.0, 0.0, 57.5), "end": Vector3(135.0, 0.0, 57.5)},
	]


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	var pos_v: Variant = telemetry.get("position", null)
	if pos_v is Vector3:
		_last_player_pos = pos_v as Vector3
		_has_player_pos = true


func _on_vehicle_hijacked(_driver: Node, vehicle: Node3D, _vehicle_type: StringName) -> void:
	_unregister_vehicle(vehicle)


func _on_vehicle_destroyed(vehicle: Node3D, _world_pos: Vector3) -> void:
	_unregister_vehicle(vehicle)


func _unregister_vehicle(vehicle: Node3D) -> void:
	var idx: int = _active_cars.size() - 1
	while idx >= 0:
		if _active_cars[idx]["node"] == vehicle:
			_active_cars.remove_at(idx)
		idx -= 1


func _process(delta: float) -> void:
	if not auto_tick or not _has_player_pos:
		return
	tick_traffic(_last_player_pos, delta)


func tick_traffic(player_pos: Vector3, delta: float) -> void:
	_last_player_pos = player_pos
	_has_player_pos = true
	_prune_invalid_cars(player_pos)
	_advance_cars(delta)

	var cap: int = mini(max_traffic_cars, HARD_TRAFFIC_CAP)
	if _active_cars.size() >= cap:
		return

	_spawn_timer += delta
	if _spawn_timer < spawn_interval_sec:
		return
	_spawn_timer = 0.0

	var lane_idx: int = _rng.randi() % maxi(_lanes.size(), 1)
	spawn_car_in_lane(lane_idx, _rng.randf_range(0.05, 0.25))


func spawn_car_in_lane(lane_idx: int, start_t: float = 0.0) -> Node3D:
	var cap: int = mini(max_traffic_cars, HARD_TRAFFIC_CAP)
	if _active_cars.size() >= cap or _lanes.is_empty():
		return null

	var clamped_idx: int = clampi(lane_idx, 0, _lanes.size() - 1)
	var lane: Dictionary = _lanes[clamped_idx]
	var start_pt: Vector3 = lane["start"] as Vector3
	var end_pt: Vector3 = lane["end"] as Vector3
	var t_clamped: float = clampf(start_t, 0.0, 0.95)
	var spawn_pos: Vector3 = start_pt.lerp(end_pt, t_clamped)

	# Avoid spawning directly on top of another active car in the same lane.
	for other: Dictionary in _active_cars:
		var other_node: Node3D = other["node"] as Node3D
		if other_node != null and is_instance_valid(other_node):
			if other_node.global_position.distance_to(spawn_pos) < min_following_distance:
				return null

	var car: Node3D = _instantiate_traffic_car()
	if car == null:
		return null

	_car_serial += 1
	car.name = "TrafficCar_%d" % _car_serial
	var dir: Vector3 = (end_pt - start_pt).normalized()
	var yaw: float = atan2(-dir.x, -dir.z)

	add_child(car)
	car.global_position = spawn_pos
	car.rotation.y = yaw

	# Pass lane waypoints if Track 4B CivilianTrafficCar exposes a setter.
	var waypoints := PackedVector3Array([start_pt, end_pt])
	if car.has_method("set_lane_waypoints"):
		car.call("set_lane_waypoints", waypoints)

	_active_cars.append({
		"node": car,
		"lane_idx": clamped_idx,
		"progress": t_clamped,
		"speed": cruise_speed * _rng.randf_range(0.85, 1.15),
		"self_driving": car.has_method("set_lane_waypoints"),
	})
	return car


func _instantiate_traffic_car() -> Node3D:
	if scene_override != null:
		var ov_inst: Node = scene_override.instantiate()
		if ov_inst is Node3D:
			return ov_inst as Node3D
		if ov_inst != null:
			ov_inst.free()

	if _cached_scene == null and ResourceLoader.exists(TRAFFIC_CAR_SCENE_PATH):
		var res: Resource = ResourceLoader.load(TRAFFIC_CAR_SCENE_PATH)
		_cached_scene = res as PackedScene

	if _cached_scene != null:
		var inst: Node = _cached_scene.instantiate()
		if inst is Node3D:
			if inst.has_method("set_variant"):
				var variant_name: String = REMODELED_CIV_VEHICLES[_rng.randi() % REMODELED_CIV_VEHICLES.size()].get_basename()
				inst.call("set_variant", variant_name)
			return inst as Node3D
		if inst != null:
			inst.free()

	var vehicle_file: String = REMODELED_CIV_VEHICLES[_rng.randi() % REMODELED_CIV_VEHICLES.size()]
	var visual_car: Node3D = DropinAssetLoader.load_vehicle_instance(vehicle_file)
	if visual_car != null:
		return visual_car

	if allow_proxy_fallback:
		return Node3D.new()
	return null


func _advance_cars(delta: float) -> void:
	for entry: Dictionary in _active_cars:
		if bool(entry["self_driving"]):
			continue
		var car: Node3D = entry["node"] as Node3D
		if car == null or not is_instance_valid(car):
			continue
		var lane_idx: int = int(entry["lane_idx"])
		var lane: Dictionary = _lanes[lane_idx]
		var start_pt: Vector3 = lane["start"] as Vector3
		var end_pt: Vector3 = lane["end"] as Vector3
		var lane_len: float = maxf(start_pt.distance_to(end_pt), 1.0)
		var dir: Vector3 = (end_pt - start_pt) / lane_len

		var blocked: bool = _is_blocked_ahead(car, lane_idx, dir)
		if blocked:
			continue

		var speed: float = float(entry["speed"])
		var next_t: float = float(entry["progress"]) + (speed * delta) / lane_len
		if next_t >= 1.0:
			next_t = 0.0
		entry["progress"] = next_t
		car.global_position = start_pt.lerp(end_pt, next_t)


func _is_blocked_ahead(car: Node3D, lane_idx: int, dir: Vector3) -> bool:
	var pos: Vector3 = car.global_position
	for other: Dictionary in _active_cars:
		if int(other["lane_idx"]) != lane_idx:
			continue
		var other_node: Node3D = other["node"] as Node3D
		if other_node == null or other_node == car or not is_instance_valid(other_node):
			continue
		var diff: Vector3 = other_node.global_position - pos
		var forward_dist: float = diff.dot(dir)
		if forward_dist > 0.0 and forward_dist < min_following_distance:
			return true
	return false


func _prune_invalid_cars(player_pos: Vector3) -> void:
	var idx: int = _active_cars.size() - 1
	while idx >= 0:
		var car: Node3D = _active_cars[idx]["node"] as Node3D
		var should_remove: bool = false
		if car == null or not is_instance_valid(car):
			should_remove = true
		elif car.has_method("is_dead") and bool(car.call("is_dead")):
			should_remove = true
		elif car.global_position.distance_to(player_pos) > despawn_radius:
			car.queue_free()
			should_remove = true
		if should_remove:
			_active_cars.remove_at(idx)
		idx -= 1


func get_lane_waypoints(lane_idx: int) -> PackedVector3Array:
	if _lanes.is_empty():
		return PackedVector3Array()
	var lane: Dictionary = _lanes[clampi(lane_idx, 0, _lanes.size() - 1)]
	return PackedVector3Array([lane["start"] as Vector3, lane["end"] as Vector3])


func get_active_vehicle_count() -> int:
	var count: int = 0
	for entry: Dictionary in _active_cars:
		var car: Node = entry["node"] as Node
		if car != null and is_instance_valid(car):
			count += 1
	return count


func clear_all() -> void:
	for entry: Dictionary in _active_cars:
		var car: Node = entry["node"] as Node
		if car != null and is_instance_valid(car):
			car.queue_free()
	_active_cars.clear()
