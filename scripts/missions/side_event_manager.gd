class_name SideEventManager
extends Node

## Manages the 4 replayable Prototype Side Events (Glide Target, Claws Kill Frenzy,
## Rooftop Race, Tank Rampage) with Bronze/Silver/Gold medal grading and EP payouts.

static var instance: SideEventManager

const SIDE_EVENT_PATHS: PackedStringArray = [
	"res://resources/missions/events/ev_glide_target.tres",
	"res://resources/missions/events/ev_kill_claws.tres",
	"res://resources/missions/events/ev_rooftop_race.tres",
	"res://resources/missions/events/ev_tank_rampage.tres",
]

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


func _enter_tree() -> void:
	instance = self
	add_to_group(&"side_event_manager")


func _exit_tree() -> void:
	if instance == self:
		instance = null
	_disconnect_events()


func _ready() -> void:
	_load_events()
	_connect_events()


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
	elapsed_time += delta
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


func start_event(event_id: StringName) -> bool:
	var def: MissionDefinition = get_event_by_id(event_id)
	if def == null:
		return false
	active_event = def
	elapsed_time = 0.0
	remaining_time = def.time_limit_sec
	current_score = 0.0
	checkpoint_index = 0
	last_medal = &"none"
	last_ep_awarded = 0
	_checkpoints.clear()

	if not def.objectives.is_empty():
		var obj: Dictionary = def.objectives[0]
		var cps_v: Variant = obj.get("checkpoints", [])
		if cps_v is Array:
			for cp: Variant in (cps_v as Array):
				if cp is Vector3:
					_checkpoints.append(cp as Vector3)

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


func _on_entity_killed(_entity: Node, _killer: Node, _archetype_id: StringName, _ep_reward: int, _world_pos: Vector3) -> void:
	if active_event == null:
		return
	if active_event.event_type == &"kill":
		var obj: Dictionary = active_event.objectives[0] if not active_event.objectives.is_empty() else {}
		var req_power: String = str(obj.get("required_power", "")).to_lower()
		var active_pow: String = String(BlacklightGameState.instance.active_offensive_power).to_lower() if BlacklightGameState.instance != null else ""
		if req_power.is_empty() or active_pow == req_power:
			record_score(1.0)
	elif active_event.event_type == &"vehicle":
		record_score(1.0)


func _on_vehicle_destroyed(_vehicle: Node3D, _world_pos: Vector3) -> void:
	if active_event != null and active_event.event_type == &"vehicle":
		record_score(3.0)


func _on_vehicle_hijacked(_driver: Node, _vehicle: Node3D, _vehicle_type: StringName) -> void:
	_is_in_vehicle = true


func _on_vehicle_exited(_driver: Node, _vehicle: Node3D) -> void:
	_is_in_vehicle = false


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
