class_name SideEventManager
extends Node

## Manages the 4 replayable Side Events (Glide Target, Claws Kill Frenzy,
## Rooftop Race, Tank Rampage) with Bronze/Silver/Gold medal grading, EP payouts,
## strict player/vehicle killer filtering, and real 3D event props & encounter spawns.

static var instance: SideEventManager

const SIDE_EVENT_PATHS: PackedStringArray = [
	"res://resources/missions/events/ev_glide_target.tres",
	"res://resources/missions/events/ev_kill_claws.tres",
	"res://resources/missions/events/ev_rooftop_race.tres",
	"res://resources/missions/events/ev_tank_rampage.tres",
]

const WALKER_SCENE_PATH: String = "res://scenes/entities/walker_civilian.tscn"
const TANK_SCENE_PATH: String = "res://scenes/vehicles/aegis_tank.tscn"

const MEDAL_RANK: Dictionary = {
	&"none": 0,
	&"bronze": 1,
	&"silver": 2,
	&"gold": 3,
}

const MEDAL_EP_MULT: Dictionary = {
	&"none": 0.0,
	&"bronze": 1.0,
	&"silver": 1.5,
	&"gold": 2.5,
}

const MAX_EVENT_SPAWNED_WALKERS: int = 6
const CLAWS_WAVE_INTERVAL_SEC: float = 8.0

@export var spawn_event_props_enabled: bool = true

var events: Array[MissionDefinition] = []
var active_event: MissionDefinition = null
var elapsed_time: float = 0.0
var remaining_time: float = 0.0
var current_score: float = 0.0
var checkpoint_index: int = 0
var last_medal: StringName = &"none"
var last_ep_awarded: int = 0

var _events_by_id: Dictionary = {}
var _checkpoints: Array[Vector3] = []
var _is_in_vehicle: bool = false
var _piloted_vehicle: Node3D = null
var _event_props_root: Node3D = null
var _checkpoint_rings: Array[Node3D] = []
var _event_spawned_actors: Array[Node] = []
var _wave_timer: float = 0.0
var _anim_time: float = 0.0


func _enter_tree() -> void:
	instance = self
	add_to_group(&"side_event_manager")


func _exit_tree() -> void:
	if instance == self:
		instance = null
	_disconnect_events()
	_cleanup_event_props(true)


func _ready() -> void:
	_load_events()
	_ensure_props_root()
	_connect_events()


func _ensure_props_root() -> void:
	if _event_props_root != null and is_instance_valid(_event_props_root):
		return
	_event_props_root = get_node_or_null("ActiveEventProps") as Node3D
	if _event_props_root == null:
		_event_props_root = Node3D.new()
		_event_props_root.name = "ActiveEventProps"
		add_child(_event_props_root)


func _load_events() -> void:
	events.clear()
	_events_by_id.clear()
	for path: String in SIDE_EVENT_PATHS:
		if not ResourceLoader.exists(path):
			continue
		var res: Resource = ResourceLoader.load(path)
		var def: MissionDefinition = res as MissionDefinition
		if def != null and def.mission_id != &"":
			events.append(def)
			_events_by_id[def.mission_id] = def


func _connect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if not bus.entity_killed.is_connected(_on_entity_killed):
		bus.entity_killed.connect(_on_entity_killed)
	if not bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.connect(_on_vehicle_destroyed)
	if not bus.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		bus.vehicle_hijacked.connect(_on_vehicle_hijacked)
	if not bus.vehicle_exited.is_connected(_on_vehicle_exited):
		bus.vehicle_exited.connect(_on_vehicle_exited)
	if not bus.player_heavy_landed.is_connected(_on_player_heavy_landed):
		bus.player_heavy_landed.connect(_on_player_heavy_landed)
	if not bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		bus.player_telemetry_updated.connect(_on_player_telemetry_updated)


func _disconnect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if bus.entity_killed.is_connected(_on_entity_killed):
		bus.entity_killed.disconnect(_on_entity_killed)
	if bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.disconnect(_on_vehicle_destroyed)
	if bus.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		bus.vehicle_hijacked.disconnect(_on_vehicle_hijacked)
	if bus.vehicle_exited.is_connected(_on_vehicle_exited):
		bus.vehicle_exited.disconnect(_on_vehicle_exited)
	if bus.player_heavy_landed.is_connected(_on_player_heavy_landed):
		bus.player_heavy_landed.disconnect(_on_player_heavy_landed)
	if bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		bus.player_telemetry_updated.disconnect(_on_player_telemetry_updated)


func _process(delta: float) -> void:
	if active_event == null:
		return
	var dt: float = minf(maxf(delta, 0.0), 0.05)
	_anim_time += dt
	elapsed_time += delta

	# Animate active rooftop race checkpoint rings
	for i: int in range(_checkpoint_rings.size()):
		var ring: Node3D = _checkpoint_rings[i]
		if ring != null and is_instance_valid(ring) and ring.visible:
			if i == checkpoint_index:
				var pulse: float = 1.0 + sin(_anim_time * 4.0) * 0.07
				ring.scale = Vector3(pulse, pulse, pulse)

	# Replenish infected waves during ev_kill_claws
	if active_event.mission_id == &"ev_kill_claws" and spawn_event_props_enabled and not _is_capture_frozen():
		_wave_timer += dt
		if _wave_timer >= CLAWS_WAVE_INTERVAL_SEC:
			_wave_timer = 0.0
			_spawn_claws_infected_wave(active_event.start_marker_pos, 3)

	if active_event.time_limit_sec > 0.0:
		remaining_time = maxf(active_event.time_limit_sec - elapsed_time, 0.0)
		if remaining_time <= 0.0:
			finish_active_event()


func get_events() -> Array[MissionDefinition]:
	return events


func get_event_by_id(event_id: StringName) -> MissionDefinition:
	if _events_by_id.has(event_id):
		return _events_by_id[event_id] as MissionDefinition
	return null


func is_player_in_vehicle() -> bool:
	return _is_in_vehicle


func get_event_props_root() -> Node3D:
	return _event_props_root if (_event_props_root != null and is_instance_valid(_event_props_root)) else null


func start_event(event_id: StringName) -> bool:
	var def: MissionDefinition = get_event_by_id(event_id)
	if def == null:
		return false
	_cleanup_event_props(false)
	active_event = def
	elapsed_time = 0.0
	remaining_time = def.time_limit_sec
	current_score = 0.0
	checkpoint_index = 0
	last_medal = &"none"
	last_ep_awarded = 0
	_wave_timer = 0.0
	_checkpoints.clear()

	if not def.objectives.is_empty():
		var obj: Dictionary = def.objectives[0]
		var cps_v: Variant = obj.get("checkpoints", [])
		if cps_v is Array:
			for cp: Variant in (cps_v as Array):
				if cp is Vector3:
					_checkpoints.append(cp as Vector3)

	if spawn_event_props_enabled:
		_spawn_props_for_event(def)

	if GameEventBus.instance != null:
		GameEventBus.instance.side_event_started.emit(def.mission_id, def.event_type, def.time_limit_sec)
	return true


func cancel_event() -> void:
	active_event = null
	elapsed_time = 0.0
	remaining_time = 0.0
	current_score = 0.0
	checkpoint_index = 0
	_checkpoints.clear()
	_cleanup_event_props(false)


func record_score(delta_points: float) -> void:
	if active_event == null:
		return
	current_score += maxf(delta_points, 0.0)


func record_landing_distance(distance_m: float) -> StringName:
	if active_event == null or active_event.event_type != &"glide":
		return &"none"
	current_score = maxf(distance_m, 0.0)
	return finish_active_event()


func record_checkpoint_position(world_pos: Vector3) -> bool:
	if active_event == null or active_event.event_type != &"race":
		return false
	if checkpoint_index >= _checkpoints.size():
		return false
	var obj: Dictionary = active_event.objectives[0] if not active_event.objectives.is_empty() else {}
	var radius: float = float(obj.get("checkpoint_radius", 10.0))
	if world_pos.distance_to(_checkpoints[checkpoint_index]) <= radius:
		checkpoint_index += 1
		_refresh_checkpoint_ring_states()
		if checkpoint_index >= _checkpoints.size():
			current_score = elapsed_time
			finish_active_event()
		return true
	return false


func finish_active_event() -> StringName:
	if active_event == null:
		return &"none"
	var finished: MissionDefinition = active_event
	var medal: StringName = _evaluate_medal(finished)
	var mult: float = float(MEDAL_EP_MULT.get(medal, 0.0))
	var payout: int = int(round(float(finished.ep_reward) * mult))

	last_medal = medal
	last_ep_awarded = payout
	active_event = null
	_cleanup_event_props(false)

	if BlacklightGameState.instance != null:
		var gs: BlacklightGameState = BlacklightGameState.instance
		var prev_medal: StringName = StringName(str(gs.completed_side_events.get(finished.mission_id, &"none")))
		if int(MEDAL_RANK.get(medal, 0)) > int(MEDAL_RANK.get(prev_medal, 0)):
			gs.completed_side_events[finished.mission_id] = medal
		if payout > 0:
			gs.add_ep(payout)

	if GameEventBus.instance != null:
		GameEventBus.instance.side_event_completed.emit(finished.mission_id, medal, payout)
		if medal != &"none":
			GameEventBus.instance.sfx_requested.emit(&"mission_complete", Vector3.ZERO, 0.9)

	return medal


func _evaluate_medal(def: MissionDefinition) -> StringName:
	if def.objectives.is_empty():
		return &"none"
	var obj: Dictionary = def.objectives[0]
	var mode: String = str(obj.get("mode", "score_higher_better"))
	var bronze: float = float(obj.get("bronze_threshold", 1.0))
	var silver: float = float(obj.get("silver_threshold", 2.0))
	var gold: float = float(obj.get("gold_threshold", 3.0))

	if mode == "distance_lower_better":
		if current_score <= gold:
			return &"gold"
		if current_score <= silver:
			return &"silver"
		if current_score <= bronze:
			return &"bronze"
		return &"none"

	if mode == "time_lower_better":
		if checkpoint_index < _checkpoints.size():
			return &"none"
		var finish_time: float = current_score if current_score > 0.0 else elapsed_time
		if finish_time <= gold:
			return &"gold"
		if finish_time <= silver:
			return &"silver"
		if finish_time <= bronze:
			return &"bronze"
		return &"none"

	# Default: score_higher_better
	if current_score >= gold:
		return &"gold"
	if current_score >= silver:
		return &"silver"
	if current_score >= bronze:
		return &"bronze"
	return &"none"


func get_best_medal(event_id: StringName) -> StringName:
	if BlacklightGameState.instance != null and BlacklightGameState.instance.completed_side_events.has(event_id):
		return StringName(str(BlacklightGameState.instance.completed_side_events[event_id]))
	return &"none"


# --- Real Event Props & Wave Spawning ---

func _spawn_props_for_event(def: MissionDefinition) -> void:
	_ensure_props_root()
	if _event_props_root == null:
		return
	var obj: Dictionary = def.objectives[0] if not def.objectives.is_empty() else {}

	match def.mission_id:
		&"ev_glide_target":
			var target_v: Variant = obj.get("target_pos", Vector3(0.0, 0.0, -40.0))
			var target_pos: Vector3 = target_v as Vector3 if target_v is Vector3 else Vector3(0.0, 0.0, -40.0)
			var gold_r: float = float(obj.get("gold_threshold", 2.5))
			var silver_r: float = float(obj.get("silver_threshold", 7.0))
			var bronze_r: float = float(obj.get("bronze_threshold", 15.0))
			_spawn_glide_bullseye(target_pos, gold_r, silver_r, bronze_r)
		&"ev_rooftop_race":
			_spawn_rooftop_checkpoint_rings()
		&"ev_kill_claws":
			if not _is_capture_frozen():
				_spawn_claws_infected_wave(def.start_marker_pos, 5)
		&"ev_tank_rampage":
			if not _is_capture_frozen():
				_spawn_tank_rampage_setup(def.start_marker_pos)


func _spawn_glide_bullseye(target_pos: Vector3, gold_r: float, silver_r: float, bronze_r: float) -> void:
	var bullseye := Node3D.new()
	bullseye.name = "GlideBullseyeMarker"
	_event_props_root.add_child(bullseye)
	bullseye.global_position = Vector3(target_pos.x, target_pos.y + 0.06, target_pos.z)

	var ring_specs: Array[Dictionary] = [
		{"name": "BronzeRing", "inner": maxf(bronze_r - 0.55, 0.5), "outer": bronze_r, "y": 0.0, "col": Color(0.86, 0.36, 0.16, 0.55)},
		{"name": "SilverRing", "inner": maxf(silver_r - 0.45, 0.4), "outer": silver_r, "y": 0.015, "col": Color(0.86, 0.90, 0.96, 0.65)},
		{"name": "GoldRing", "inner": maxf(gold_r - 0.35, 0.25), "outer": gold_r, "y": 0.03, "col": Color(0.98, 0.78, 0.18, 0.85)},
	]
	for spec: Dictionary in ring_specs:
		var mi := MeshInstance3D.new()
		mi.name = str(spec["name"])
		var torus := TorusMesh.new()
		torus.inner_radius = float(spec["inner"])
		torus.outer_radius = float(spec["outer"])
		torus.rings = 32
		torus.ring_segments = 12
		mi.mesh = torus
		mi.position = Vector3(0.0, float(spec["y"]), 0.0)
		var col: Color = spec["col"] as Color
		var mat := StandardMaterial3D.new()
		mat.albedo_color = col
		mat.emission_enabled = true
		mat.emission = Color(col.r, col.g, col.b, 1.0)
		mat.emission_energy_multiplier = 0.55
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		bullseye.add_child(mi)

	# Center dot
	var center := MeshInstance3D.new()
	center.name = "BullseyeCore"
	var disc := CylinderMesh.new()
	disc.top_radius = 0.75
	disc.bottom_radius = 0.75
	disc.height = 0.04
	center.mesh = disc
	center.position = Vector3(0.0, 0.04, 0.0)
	var core_mat := StandardMaterial3D.new()
	core_mat.albedo_color = Color(0.98, 0.82, 0.22, 0.88)
	core_mat.emission_enabled = true
	core_mat.emission = Color(0.98, 0.78, 0.20, 1.0)
	core_mat.emission_energy_multiplier = 0.65
	core_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	center.material_override = core_mat
	center.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	bullseye.add_child(center)


func _spawn_rooftop_checkpoint_rings() -> void:
	_checkpoint_rings.clear()
	for i: int in range(_checkpoints.size()):
		var pt: Vector3 = _checkpoints[i]
		var holder := Node3D.new()
		holder.name = "RaceCheckpointRing_%d" % i
		_event_props_root.add_child(holder)
		holder.global_position = pt + Vector3(0.0, 2.8, 0.0)

		var ring_mesh := MeshInstance3D.new()
		ring_mesh.name = "RingMesh"
		var torus := TorusMesh.new()
		torus.inner_radius = 2.55
		torus.outer_radius = 3.05
		torus.rings = 28
		torus.ring_segments = 12
		ring_mesh.mesh = torus
		ring_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		ring_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.98, 0.74, 0.18, 0.85)
		mat.emission_enabled = true
		mat.emission = Color(0.98, 0.72, 0.16, 1.0)
		mat.emission_energy_multiplier = 0.75
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ring_mesh.material_override = mat
		holder.add_child(ring_mesh)

		if i + 1 < _checkpoints.size():
			var next_pt: Vector3 = _checkpoints[i + 1] + Vector3(0.0, 2.8, 0.0)
			var look_dir: Vector3 = next_pt - holder.global_position
			look_dir.y = 0.0
			if look_dir.length_squared() > 0.01:
				holder.look_at(holder.global_position + look_dir.normalized(), Vector3.UP)

		_checkpoint_rings.append(holder)
	_refresh_checkpoint_ring_states()


func _refresh_checkpoint_ring_states() -> void:
	for i: int in range(_checkpoint_rings.size()):
		var holder: Node3D = _checkpoint_rings[i]
		if holder == null or not is_instance_valid(holder):
			continue
		if i < checkpoint_index:
			holder.visible = false
		else:
			holder.visible = true
			var mesh_node: MeshInstance3D = holder.get_node_or_null("RingMesh") as MeshInstance3D
			if mesh_node != null and mesh_node.material_override is StandardMaterial3D:
				var mat: StandardMaterial3D = mesh_node.material_override as StandardMaterial3D
				if i == checkpoint_index:
					mat.albedo_color = Color(0.98, 0.78, 0.18, 0.88)
					mat.emission = Color(0.98, 0.72, 0.18, 1.0)
					mat.emission_energy_multiplier = 0.82
				else:
					mat.albedo_color = Color(0.90, 0.74, 0.44, 0.28)
					mat.emission = Color(0.90, 0.70, 0.36, 1.0)
					mat.emission_energy_multiplier = 0.30


func _spawn_claws_infected_wave(origin: Vector3, count: int) -> void:
	_prune_event_spawned_actors()
	if not ResourceLoader.exists(WALKER_SCENE_PATH):
		return
	var packed: PackedScene = ResourceLoader.load(WALKER_SCENE_PATH) as PackedScene
	if packed == null:
		return
	var alive_count: int = _event_spawned_actors.size()
	var to_spawn: int = clampi(count, 0, MAX_EVENT_SPAWNED_WALKERS - alive_count)
	for i: int in range(to_spawn):
		var walker: Node3D = packed.instantiate() as Node3D
		if walker == null:
			continue
		var angle: float = TAU * float(i) / float(maxi(to_spawn, 1))
		var offset := Vector3(cos(angle) * 5.2, 0.0, sin(angle) * 5.2)
		var pos: Vector3 = _resolve_road_safe_pos(origin, offset)
		_event_props_root.add_child(walker)
		walker.global_position = pos
		_event_spawned_actors.append(walker)


func _spawn_tank_rampage_setup(origin: Vector3) -> void:
	if ResourceLoader.exists(TANK_SCENE_PATH):
		var tank_packed: PackedScene = ResourceLoader.load(TANK_SCENE_PATH) as PackedScene
		if tank_packed != null:
			var tank: Node3D = tank_packed.instantiate() as Node3D
			if tank != null:
				tank.name = "EventRampageTank"
				var tank_pos: Vector3 = _resolve_road_safe_pos(origin, Vector3(-4.5, 0.0, 2.0))
				_event_props_root.add_child(tank)
				tank.global_position = tank_pos
				_event_spawned_actors.append(tank)

	# Spawn street infected wave down-avenue as immediate tank targets
	_spawn_claws_infected_wave(origin + Vector3(0.0, 0.0, -24.0), 4)


func _resolve_road_safe_pos(anchor: Vector3, offset: Vector3) -> Vector3:
	var candidate := Vector3(anchor.x + offset.x, 0.05, anchor.z + offset.z)
	var tree: SceneTree = get_tree()
	if tree != null:
		for src: Node in tree.get_nodes_in_group(&"city_map_source"):
			if src != null and is_instance_valid(src):
				if src.has_method(&"is_point_clear_of_buildings") and bool(src.call(&"is_point_clear_of_buildings", candidate, 2.4)):
					return candidate
				if src.has_method(&"get_nearest_nav_point"):
					var nav_v: Variant = src.call(&"get_nearest_nav_point", candidate)
					if nav_v is Vector3:
						var nv: Vector3 = nav_v as Vector3
						return Vector3(clampf(nv.x, -10.5, 10.5), 0.05, clampf(nv.z, -155.0, 135.0))
	return Vector3(clampf(candidate.x, -10.0, 10.0), 0.05, clampf(candidate.z, -155.0, 135.0))


func _prune_event_spawned_actors() -> void:
	var idx: int = _event_spawned_actors.size() - 1
	while idx >= 0:
		var node: Node = _event_spawned_actors[idx]
		if node == null or not is_instance_valid(node) or (node.has_method("is_dead") and bool(node.call("is_dead"))):
			_event_spawned_actors.remove_at(idx)
		idx -= 1


func _cleanup_event_props(force_all: bool) -> void:
	_checkpoint_rings.clear()
	_event_spawned_actors.clear()
	if _event_props_root == null or not is_instance_valid(_event_props_root):
		return
	for child: Node in _event_props_root.get_children():
		if not is_instance_valid(child):
			continue
		if not force_all and child is VehicleBase and (child as VehicleBase).is_player_piloted():
			# Don't yank a live tank out from underneath the player mid-drive; reparent to scene Vehicles or root
			var tree: SceneTree = get_tree()
			var veh_root: Node = tree.current_scene.get_node_or_null("Vehicles") if (tree != null and tree.current_scene != null) else null
			if veh_root != null:
				child.reparent(veh_root, true)
				continue
		child.queue_free()


func _is_capture_frozen() -> bool:
	var tree: SceneTree = get_tree()
	if tree == null or tree.current_scene == null:
		return false
	var harness: Node = tree.current_scene.get_node_or_null("CaptureHarness")
	if harness != null and "is_active" in harness and bool(harness.get("is_active")):
		return true
	return false


# --- Strict Player / Vehicle Killer Filtering ---

func _is_player_node(node: Node) -> bool:
	return (
		node != null
		and is_instance_valid(node)
		and (node is Player or node.is_in_group(&"player") or node.is_in_group("player"))
	)


func _is_player_or_player_vehicle(killer: Node) -> bool:
	if killer == null or not is_instance_valid(killer):
		return false
	if _is_player_node(killer):
		return true
	if _piloted_vehicle != null and is_instance_valid(_piloted_vehicle) and killer == _piloted_vehicle:
		return true
	if killer is VehicleBase:
		var veh: VehicleBase = killer as VehicleBase
		if veh.is_player_piloted():
			var pilot: Node3D = veh.get_pilot()
			if pilot == null or _is_player_node(pilot):
				return true
		return false
	if killer.has_method("is_player_piloted") and bool(killer.call("is_player_piloted")):
		if killer.has_method("get_pilot"):
			var p_v: Variant = killer.call("get_pilot")
			if p_v is Node and is_instance_valid(p_v as Node):
				return _is_player_node(p_v as Node)
		return true
	return false


func _on_entity_killed(entity: Node, killer: Node, _archetype_id: StringName, _ep_reward: int, _world_pos: Vector3) -> void:
	if active_event == null:
		return

	# Strict killer filtering: AI-vs-AI skirmish kills NEVER credit Side Events!
	if not _is_player_or_player_vehicle(killer):
		return

	if active_event.event_type == &"kill":
		var obj: Dictionary = active_event.objectives[0] if not active_event.objectives.is_empty() else {}
		var req_power: String = str(obj.get("required_power", "")).to_lower()
		var active_pow: String = String(BlacklightGameState.instance.active_offensive_power).to_lower() if BlacklightGameState.instance != null else ""
		if req_power.is_empty() or active_pow == req_power:
			record_score(1.0)
	elif active_event.event_type == &"vehicle":
		# Strictly require the player to be piloting a vehicle!
		if not _is_in_vehicle:
			return
		# Vehicles already score +3.0 via _on_vehicle_destroyed; avoid double-counting on vehicle entity_killed.
		if entity != null and is_instance_valid(entity) and (entity is VehicleBase or entity.is_in_group(&"vehicle")):
			return
		record_score(1.0)


func _on_vehicle_destroyed(_vehicle: Node3D, _world_pos: Vector3) -> void:
	if active_event == null or active_event.event_type != &"vehicle":
		return
	# Strictly require player piloting a vehicle to credit Tank Rampage vehicle destructions!
	if not _is_in_vehicle:
		return
	record_score(3.0)


func _on_vehicle_hijacked(driver: Node, vehicle: Node3D, _vehicle_type: StringName) -> void:
	if driver == null or _is_player_node(driver):
		_is_in_vehicle = true
		_piloted_vehicle = vehicle


func _on_vehicle_exited(driver: Node, vehicle: Node3D) -> void:
	if driver == null or _is_player_node(driver) or vehicle == _piloted_vehicle:
		_is_in_vehicle = false
		_piloted_vehicle = null


func _on_player_heavy_landed(world_position: Vector3, _impact_ratio: float) -> void:
	if active_event == null or active_event.event_type != &"glide":
		return
	var obj: Dictionary = active_event.objectives[0] if not active_event.objectives.is_empty() else {}
	var target_v: Variant = obj.get("target_pos", Vector3.ZERO)
	var target_pos: Vector3 = target_v as Vector3 if target_v is Vector3 else Vector3.ZERO
	var flat_dist: float = Vector2(world_position.x - target_pos.x, world_position.z - target_pos.z).length()
	record_landing_distance(flat_dist)


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	if active_event == null or active_event.event_type != &"race":
		return
	var pos_v: Variant = telemetry.get("position", null)
	if pos_v is Vector3:
		record_checkpoint_position(pos_v as Vector3)
