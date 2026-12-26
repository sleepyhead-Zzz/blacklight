class_name SkirmishDirector
extends Node3D

## Stages dynamic Aegis Division vs Infected New Manhattan border skirmishes AND dispatches
## Aegis Strike Team waves (IFVs, MBTs, Gunships) on EventBus.strike_team_dispatched.
## Strictly enforces Apple M1 Pro military vehicle budget (<= 3 active military vehicles),
## prunes completed skirmishes so border battles cycle indefinitely, and validates all spawn
## points against both ManhattanCityBuilder footprints and Layer-1 World physics colliders.

const HARD_MILITARY_VEHICLE_CAP: int = 3
const AVENUE_LANE_XS: PackedFloat32Array = [0.0, -6.0, 6.0, -9.0, 9.0, -3.0, 3.0]
const CROSS_STREET_ZS: PackedFloat32Array = [-54.0, 54.0]

const APC_SCENE_PATH: String = "res://scenes/vehicles/aegis_apc.tscn"
const TANK_SCENE_PATH: String = "res://scenes/vehicles/aegis_tank.tscn"
const HELI_SCENE_PATH: String = "res://scenes/vehicles/aegis_heli.tscn"
const TROOPER_SCENE_PATH: String = "res://scenes/entities/aegis_trooper.tscn"
const HEAVY_SCENE_PATH: String = "res://scenes/entities/aegis_heavy.tscn"
const COMMANDER_SCENE_PATH: String = "res://scenes/entities/aegis_commander.tscn"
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
var _cached_city_builder: Node = null
var _clearance_box: BoxShape3D = null
var _shape_query: PhysicsShapeQueryParameters3D = null
var _point_query: PhysicsPointQueryParameters3D = null


func _ready() -> void:
	max_military_vehicles = clampi(max_military_vehicles, 1, HARD_MILITARY_VEHICLE_CAP)
	add_to_group(&"skirmish_director")
	_ensure_physics_queries()
	_connect_events()


func _exit_tree() -> void:
	_disconnect_events()
	_cached_city_builder = null
	_shape_query = null
	_point_query = null
	_clearance_box = null


func _ensure_physics_queries() -> void:
	if _clearance_box == null:
		_clearance_box = BoxShape3D.new()
		_clearance_box.size = Vector3(8.0, 3.2, 8.0)
	if _shape_query == null:
		_shape_query = PhysicsShapeQueryParameters3D.new()
		_shape_query.shape = _clearance_box
		_shape_query.collision_mask = 1 # Layer 1: World
		_shape_query.collide_with_bodies = true
		_shape_query.collide_with_areas = false
	if _point_query == null:
		_point_query = PhysicsPointQueryParameters3D.new()
		_point_query.collision_mask = 1 # Layer 1: World
		_point_query.collide_with_bodies = true
		_point_query.collide_with_areas = false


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
	_prune_dead_refs()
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
		return {"started": false, "aegis_spawned": 0, "infected_spawned": 0}

	_cooldown_timer = skirmish_cooldown_sec
	var aegis_spawned: int = 0
	var inf_spawned: int = 0
	var aegis_units: Array[Node3D] = []
	var inf_units: Array[Node3D] = []
	var all_units: Array[Node3D] = []

	var aegis_offsets: Array[Vector3] = [
		Vector3(-6.0, 0.05, 8.0),
		Vector3(0.0, 0.05, 9.5),
		Vector3(6.0, 0.05, 8.0),
	]
	for i: int in range(aegis_offsets.size()):
		var key: StringName = &"aegis_heavy" if i == 1 else &"aegis_trooper"
		var scene_path: String = HEAVY_SCENE_PATH if i == 1 else TROOPER_SCENE_PATH
		var safe_pos: Vector3 = resolve_safe_spawn_position(origin, aegis_offsets[i], false, 1.6, 0.0)
		var u: Node3D = _spawn_actor(key, scene_path, safe_pos)
		if u != null:
			_skirmish_units.append(u)
			aegis_units.append(u)
			all_units.append(u)
			aegis_spawned += 1

	var inf_offsets: Array[Vector3] = [
		Vector3(-5.5, 0.05, -9.0),
		Vector3(0.0, 0.05, -11.0),
		Vector3(5.5, 0.05, -9.0),
		Vector3(2.5, 0.05, -13.0),
	]
	for i: int in range(inf_offsets.size()):
		var key: StringName = &"hunter_brawler" if i == 1 else &"walker_civilian"
		var scene_path: String = HUNTER_SCENE_PATH if i == 1 else WALKER_SCENE_PATH
		var safe_pos: Vector3 = resolve_safe_spawn_position(origin, inf_offsets[i], false, 1.6, 0.0)
		var u: Node3D = _spawn_actor(key, scene_path, safe_pos)
		if u != null:
			_skirmish_units.append(u)
			inf_units.append(u)
			all_units.append(u)
			inf_spawned += 1

	if not all_units.is_empty():
		var record: Dictionary = {
			"origin": origin,
			"aegis_spawned": aegis_spawned,
			"infected_spawned": inf_spawned,
			"aegis_units": aegis_units,
			"infected_units": inf_units,
			"units": all_units,
		}
		_active_skirmishes.append(record)

	if GameEventBus.instance != null:
		GameEventBus.instance.faction_skirmish_started.emit(origin, &"aegis", &"infected")

	return {
		"started": true,
		"aegis_spawned": aegis_spawned,
		"infected_spawned": inf_spawned,
		"units": all_units.duplicate(),
	}


func dispatch_strike_team(alert_level: int, target_pos: Vector3) -> Dictionary:
	_prune_dead_refs()
	var clamped_alert: int = clampi(alert_level, 1, 5)
	var cap: int = mini(max_military_vehicles, HARD_MILITARY_VEHICLE_CAP)

	var desired_vehicles: Array[Dictionary] = []
	if clamped_alert == 2:
		desired_vehicles = [
			{"key": &"aegis_apc", "path": APC_SCENE_PATH, "offset": Vector3(-6.0, 0.05, 36.0)},
		]
	elif clamped_alert == 3:
		desired_vehicles = [
			{"key": &"aegis_apc", "path": APC_SCENE_PATH, "offset": Vector3(-6.0, 0.05, 34.0)},
			{"key": &"aegis_apc", "path": APC_SCENE_PATH, "offset": Vector3(6.0, 0.05, -34.0)},
		]
	elif clamped_alert == 4:
		desired_vehicles = [
			{"key": &"aegis_heli", "path": HELI_SCENE_PATH, "offset": Vector3(0.0, 32.0, -28.0)},
			{"key": &"aegis_apc", "path": APC_SCENE_PATH, "offset": Vector3(-6.0, 0.05, 34.0)},
		]
	elif clamped_alert >= 5:
		desired_vehicles = [
			{"key": &"aegis_tank", "path": TANK_SCENE_PATH, "offset": Vector3(-6.0, 0.05, 38.0)},
			{"key": &"aegis_heli", "path": HELI_SCENE_PATH, "offset": Vector3(0.0, 36.0, -32.0)},
			{"key": &"aegis_apc", "path": APC_SCENE_PATH, "offset": Vector3(6.0, 0.05, -38.0)},
		]

	var vehicles_spawned: int = 0
	var spawned_vehicle_nodes: Array[Node3D] = []
	for spec: Dictionary in desired_vehicles:
		if _military_vehicles.size() >= cap:
			break
		var v_key: StringName = spec["key"] as StringName
		var v_path: String = str(spec["path"])
		var v_offset: Vector3 = spec["offset"] as Vector3
		var is_heli: bool = (v_key == &"aegis_heli")
		var v_pos: Vector3 = resolve_safe_spawn_position(
			target_pos,
			v_offset,
			is_heli,
			4.0,
			10.0 if is_heli else 7.5
		)
		var v_node: Node3D = _spawn_actor(v_key, v_path, v_pos)
		if v_node != null:
			_military_vehicles.append(v_node)
			spawned_vehicle_nodes.append(v_node)
			vehicles_spawned += 1

	var troops_spawned: int = 0
	var spawned_troop_nodes: Array[Node3D] = []
	var squad_count: int = mini(clamped_alert, 3)
	for i: int in range(squad_count):
		var key: StringName = &"aegis_commander" if (clamped_alert >= 4 and i == 0) else &"aegis_trooper"
		var path: String = COMMANDER_SCENE_PATH if key == &"aegis_commander" else TROOPER_SCENE_PATH
		var offset := Vector3(float(i - 1) * 4.5, 0.05, 24.0)
		var t_pos: Vector3 = resolve_safe_spawn_position(target_pos, offset, false, 2.0, 0.0)
		var t_node: Node3D = _spawn_actor(key, path, t_pos)
		if t_node != null:
			_skirmish_units.append(t_node)
			spawned_troop_nodes.append(t_node)
			troops_spawned += 1

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"strike_team_klaxon", target_pos, 1.0)

	return {
		"alert_level": clamped_alert,
		"vehicles_spawned": vehicles_spawned,
		"troops_spawned": troops_spawned,
		"total_military_vehicles": _military_vehicles.size(),
		"spawned_vehicles": spawned_vehicle_nodes,
		"spawned_troops": spawned_troop_nodes,
	}


func _find_city_builder() -> Node:
	if _cached_city_builder != null and is_instance_valid(_cached_city_builder):
		return _cached_city_builder
	var tree: SceneTree = get_tree()
	if tree != null:
		var sources: Array[Node] = tree.get_nodes_in_group(&"city_map_source")
		for src: Node in sources:
			if src != null and is_instance_valid(src):
				_cached_city_builder = src
				return _cached_city_builder
		if tree.current_scene != null:
			var env_node: Node = tree.current_scene.get_node_or_null("EnvironmentDress")
			if env_node != null:
				_cached_city_builder = env_node
				return _cached_city_builder
	var p: Node = get_parent()
	if p != null and p.get_parent() != null:
		var sibling_env: Node = p.get_parent().get_node_or_null("EnvironmentDress")
		if sibling_env != null:
			_cached_city_builder = sibling_env
	return _cached_city_builder


func _is_ground_floor_collider(collider: Object) -> bool:
	if collider == null or not (collider is Node):
		return false
	var n: Node = collider as Node
	return n.name == "Floor" or n.is_in_group(&"ground_floor")


func is_spawn_position_clear(world_pos: Vector3, clearance_radius: float = 4.0, check_height: float = 3.2) -> bool:
	# 1. Shared contract with ManhattanCityBuilder (when present and exposing footprint check).
	var city_builder: Node = _find_city_builder()
	if city_builder != null and city_builder.has_method("is_point_clear_of_buildings"):
		if not bool(city_builder.call("is_point_clear_of_buildings", world_pos, maxf(clearance_radius, 4.0))):
			return false

	# 2. Direct Layer-1 World physics point + BoxShape3D overlap check (works standalone & merged).
	var world: World3D = get_world_3d()
	if world == null or world.direct_space_state == null:
		return true

	_ensure_physics_queries()
	var space: PhysicsDirectSpaceState3D = world.direct_space_state
	var half_extent: float = maxf(clearance_radius, 0.8)
	var box_h: float = maxf(check_height, 1.5)

	# Point probe elevated cleanly above the y=0 floor plane to catch deep containment inside solid boxes.
	_point_query.position = Vector3(world_pos.x, world_pos.y + minf(box_h * 0.5, 1.5), world_pos.z)
	var pt_hits: Array[Dictionary] = space.intersect_point(_point_query, 8)
	for hit: Dictionary in pt_hits:
		var col_obj: Object = hit.get("collider", null)
		if col_obj != null and not _is_ground_floor_collider(col_obj):
			return false

	# Box volume overlap probe lifted +0.35m above world_pos.y so it clears Floor(y<=0) but hits every Layer-1 building.
	_clearance_box.size = Vector3(half_extent * 2.0, box_h, half_extent * 2.0)
	_shape_query.shape = _clearance_box
	_shape_query.transform = Transform3D(
		Basis.IDENTITY,
		Vector3(world_pos.x, world_pos.y + 0.35 + box_h * 0.5, world_pos.z)
	)
	var shape_hits: Array[Dictionary] = space.intersect_shape(_shape_query, 8)
	for hit: Dictionary in shape_hits:
		var col_obj: Object = hit.get("collider", null)
		if col_obj != null and not _is_ground_floor_collider(col_obj):
			return false

	return true


func _has_vehicle_separation(candidate: Vector3, min_sep: float) -> bool:
	if min_sep <= 0.0:
		return true
	var min_sep_sq: float = min_sep * min_sep
	for v_v: Variant in _military_vehicles:
		if _is_unit_alive(v_v) and v_v is Node3D:
			if (v_v as Node3D).global_position.distance_squared_to(candidate) < min_sep_sq:
				return false
	return true


func resolve_safe_spawn_position(
	target_pos: Vector3,
	preferred_offset: Vector3,
	is_airborne: bool = false,
	clearance_radius: float = 4.0,
	min_vehicle_separation: float = 0.0
) -> Vector3:
	var spawn_y: float = maxf(target_pos.y + preferred_offset.y, 32.0) if is_airborne else 0.05
	var check_height: float = 4.0 if is_airborne else (3.2 if clearance_radius >= 3.0 else 2.0)
	var base_z: float = clampf(target_pos.z, -132.0, 132.0)

	var candidates: Array[Vector3] = []

	# 1. Preferred offset at road (or airborne) elevation.
	var pref_x: float = target_pos.x + preferred_offset.x
	var pref_z: float = clampf(target_pos.z + preferred_offset.z, -142.0, 142.0)
	candidates.append(Vector3(pref_x, spawn_y, pref_z))

	# 2. Same Z snapped safely onto central Manhattan avenue lanes.
	var clamped_x: float = clampf(pref_x, -9.0, 9.0)
	candidates.append(Vector3(clamped_x, spawn_y, pref_z))
	for lane_x: float in AVENUE_LANE_XS:
		candidates.append(Vector3(lane_x, spawn_y, pref_z))

	# 3. Avenue road sweep around target_pos.z (forward/rear/flank road offsets).
	var z_offsets: PackedFloat32Array = PackedFloat32Array([
		-preferred_offset.z,
		28.0,
		-28.0,
		18.0,
		-18.0,
		40.0,
		-40.0,
		0.0,
	])
	for dz: float in z_offsets:
		var cand_z: float = clampf(base_z + dz, -142.0, 142.0)
		for lane_x: float in AVENUE_LANE_XS:
			candidates.append(Vector3(lane_x, spawn_y, cand_z))

	# 4. E-W cross-street road lanes (z = +/-54m).
	var cross_x_base: float = clampf(target_pos.x, -108.0, 108.0)
	var cross_dx_list: PackedFloat32Array = PackedFloat32Array([0.0, -10.0, 10.0, -22.0, 22.0])
	for cz: float in CROSS_STREET_ZS:
		for dx: float in cross_dx_list:
			candidates.append(Vector3(clampf(cross_x_base + dx, -120.0, 120.0), spawn_y, cz))

	# 5. Expanding spiral ring fallback around target (for synthetic/custom arenas).
	var ring_center_x: float = clampf(target_pos.x, -10.0, 10.0)
	var radii: PackedFloat32Array = PackedFloat32Array([8.0, 16.0, 26.0, 38.0, 50.0])
	for r: float in radii:
		for step_i: int in range(8):
			var angle: float = float(step_i) * (TAU / 8.0)
			candidates.append(Vector3(
				ring_center_x + cos(angle) * r,
				spawn_y,
				base_z + sin(angle) * r
			))

	# Pass 1: Clear of buildings AND separated from existing military vehicles.
	for cand: Vector3 in candidates:
		if _has_vehicle_separation(cand, min_vehicle_separation) and is_spawn_position_clear(cand, clearance_radius, check_height):
			return cand

	# Pass 2: Clear of buildings even if separation is tight.
	for cand: Vector3 in candidates:
		if is_spawn_position_clear(cand, clearance_radius, check_height):
			return cand

	return Vector3(0.0, spawn_y, base_z)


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


func _is_unit_alive(unit: Variant) -> bool:
	if unit == null or not is_instance_valid(unit):
		return false
	if not (unit is Node):
		return false
	var node: Node = unit as Node
	if node.is_queued_for_deletion():
		return false
	if node.has_method("is_dead") and bool(node.call("is_dead")):
		return false
	return true


func _prune_dead_refs() -> void:
	var i: int = _military_vehicles.size() - 1
	while i >= 0:
		var v: Variant = _military_vehicles[i]
		if not _is_unit_alive(v):
			_military_vehicles.remove_at(i)
		i -= 1

	var j: int = _skirmish_units.size() - 1
	while j >= 0:
		var u: Variant = _skirmish_units[j]
		if not _is_unit_alive(u):
			_skirmish_units.remove_at(j)
		j -= 1

	var k: int = _active_skirmishes.size() - 1
	while k >= 0:
		var record: Dictionary = _active_skirmishes[k]
		var aegis_units_v: Variant = record.get("aegis_units", [])
		var inf_units_v: Variant = record.get("infected_units", [])
		var all_units_v: Variant = record.get("units", [])

		var alive_aegis: Array = []
		if aegis_units_v is Array:
			for u_v: Variant in (aegis_units_v as Array):
				if _is_unit_alive(u_v):
					alive_aegis.append(u_v)

		var alive_inf: Array = []
		if inf_units_v is Array:
			for u_v: Variant in (inf_units_v as Array):
				if _is_unit_alive(u_v):
					alive_inf.append(u_v)

		var alive_all: Array = []
		if all_units_v is Array:
			for u_v: Variant in (all_units_v as Array):
				if _is_unit_alive(u_v):
					alive_all.append(u_v)

		record["aegis_units"] = alive_aegis
		record["infected_units"] = alive_inf
		record["units"] = alive_all

		var aegis_spawned: int = int(record.get("aegis_spawned", 0))
		var inf_spawned: int = int(record.get("infected_spawned", 0))
		var one_side_wiped: bool = (aegis_spawned > 0 and inf_spawned > 0 and (alive_aegis.is_empty() or alive_inf.is_empty()))
		if alive_all.is_empty() or one_side_wiped:
			_active_skirmishes.remove_at(k)
		k -= 1


func get_active_military_vehicle_count() -> int:
	_prune_dead_refs()
	return _military_vehicles.size()


func get_active_skirmish_count() -> int:
	_prune_dead_refs()
	return _active_skirmishes.size()


func clear_all() -> void:
	for v_v: Variant in _military_vehicles:
		if v_v != null and is_instance_valid(v_v) and v_v is Node:
			(v_v as Node).queue_free()
	_military_vehicles.clear()
	for u_v: Variant in _skirmish_units:
		if u_v != null and is_instance_valid(u_v) and u_v is Node:
			(u_v as Node).queue_free()
	_skirmish_units.clear()
	_active_skirmishes.clear()
