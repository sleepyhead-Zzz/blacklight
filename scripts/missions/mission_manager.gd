class_name MissionManager
extends Node

## Manages the 5-mission Prototype story campaign (M01 Outbreak Awakening -> M05 Apex Showdown).
## Listens to EventBus gameplay signals, advances step-by-step objectives, unlocks powers,
## awards EP via GameState, and emits mission lifecycle events for HUD and AudioDirector.

signal campaign_completed()

static var instance: MissionManager

const STORY_MISSION_PATHS: PackedStringArray = [
	"res://resources/missions/m01_outbreak_awakening.tres",
	"res://resources/missions/m02_blackwatch_infiltration.tres",
	"res://resources/missions/m03_hive_assault.tres",
	"res://resources/missions/m04_strike_team_hunt.tres",
	"res://resources/missions/m05_apex_showdown.tres",
]

@export var auto_start_first_mission: bool = false
@export var auto_chain_next_mission: bool = true

var story_missions: Array[MissionDefinition] = []
var active_mission: MissionDefinition = null
var current_objective_index: int = 0
var current_objective_count: int = 0
var is_campaign_finished: bool = false

var _missions_by_id: Dictionary = {}
var _elapsed_time: float = 0.0
var _saw_alert_during_mission: bool = false


func _enter_tree() -> void:
	instance = self
	add_to_group(&"mission_manager")


func _exit_tree() -> void:
	if instance == self:
		instance = null
	_disconnect_events()


func _ready() -> void:
	_load_story_missions()
	_connect_events()
	_sync_from_game_state()
	if auto_start_first_mission and active_mission == null and not is_campaign_finished:
		start_next_story_mission()


func _load_story_missions() -> void:
	story_missions.clear()
	_missions_by_id.clear()
	for path: String in STORY_MISSION_PATHS:
		if not ResourceLoader.exists(path):
			continue
		var res: Resource = ResourceLoader.load(path)
		var def: MissionDefinition = res as MissionDefinition
		if def != null and def.mission_id != &"":
			story_missions.append(def)
			_missions_by_id[def.mission_id] = def
	story_missions.sort_custom(func(a: MissionDefinition, b: MissionDefinition) -> bool:
		return a.order_index < b.order_index
	)


func _sync_from_game_state() -> void:
	if BlacklightGameState.instance == null:
		return
	var gs: BlacklightGameState = BlacklightGameState.instance
	is_campaign_finished = _check_all_story_completed()
	if gs.active_mission_id != &"" and _missions_by_id.has(gs.active_mission_id):
		if not (gs.active_mission_id in gs.completed_missions):
			start_mission(gs.active_mission_id)


func _connect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if not bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		bus.player_telemetry_updated.connect(_on_player_telemetry_updated)
	if not bus.power_changed.is_connected(_on_power_changed):
		bus.power_changed.connect(_on_power_changed)
	if not bus.entity_killed.is_connected(_on_entity_killed):
		bus.entity_killed.connect(_on_entity_killed)
	if not bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.connect(_on_entity_consumed)
	if not bus.disguise_changed.is_connected(_on_disguise_changed):
		bus.disguise_changed.connect(_on_disguise_changed)
	if not bus.zone_entered.is_connected(_on_zone_entered):
		bus.zone_entered.connect(_on_zone_entered)
	if not bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.connect(_on_landmark_destroyed)
	if not bus.alert_level_changed.is_connected(_on_alert_level_changed):
		bus.alert_level_changed.connect(_on_alert_level_changed)
	if not bus.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		bus.vehicle_hijacked.connect(_on_vehicle_hijacked)
	if not bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.connect(_on_vehicle_destroyed)
	if not bus.player_died.is_connected(_on_player_died):
		bus.player_died.connect(_on_player_died)


func _disconnect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		bus.player_telemetry_updated.disconnect(_on_player_telemetry_updated)
	if bus.power_changed.is_connected(_on_power_changed):
		bus.power_changed.disconnect(_on_power_changed)
	if bus.entity_killed.is_connected(_on_entity_killed):
		bus.entity_killed.disconnect(_on_entity_killed)
	if bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.disconnect(_on_entity_consumed)
	if bus.disguise_changed.is_connected(_on_disguise_changed):
		bus.disguise_changed.disconnect(_on_disguise_changed)
	if bus.zone_entered.is_connected(_on_zone_entered):
		bus.zone_entered.disconnect(_on_zone_entered)
	if bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.disconnect(_on_landmark_destroyed)
	if bus.alert_level_changed.is_connected(_on_alert_level_changed):
		bus.alert_level_changed.disconnect(_on_alert_level_changed)
	if bus.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		bus.vehicle_hijacked.disconnect(_on_vehicle_hijacked)
	if bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.disconnect(_on_vehicle_destroyed)
	if bus.player_died.is_connected(_on_player_died):
		bus.player_died.disconnect(_on_player_died)


func _process(delta: float) -> void:
	if active_mission == null:
		return
	if active_mission.time_limit_sec > 0.0:
		_elapsed_time += delta
		if _elapsed_time >= active_mission.time_limit_sec:
			fail_active_mission("Time limit expired.")


func get_story_missions() -> Array[MissionDefinition]:
	return story_missions


func get_mission_by_id(mission_id: StringName) -> MissionDefinition:
	if _missions_by_id.has(mission_id):
		return _missions_by_id[mission_id] as MissionDefinition
	return null


func start_next_story_mission() -> bool:
	for def: MissionDefinition in story_missions:
		if BlacklightGameState.instance == null or not (def.mission_id in BlacklightGameState.instance.completed_missions):
			return start_mission(def.mission_id)
	is_campaign_finished = true
	return false


func start_mission(mission_id: StringName) -> bool:
	var def: MissionDefinition = get_mission_by_id(mission_id)
	if def == null:
		return false
	active_mission = def
	current_objective_index = 0
	current_objective_count = 0
	_elapsed_time = 0.0
	_saw_alert_during_mission = false

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.active_mission_id = def.mission_id

	if GameEventBus.instance != null:
		GameEventBus.instance.mission_started.emit(def.mission_id, def.title)

	_emit_current_objective_update()
	return true


func restart_active_mission() -> bool:
	if active_mission == null:
		return false
	return start_mission(active_mission.mission_id)


func fail_active_mission(reason: String) -> void:
	if active_mission == null:
		return
	var failed_id: StringName = active_mission.mission_id
	active_mission = null
	current_objective_index = 0
	current_objective_count = 0
	if BlacklightGameState.instance != null and BlacklightGameState.instance.active_mission_id == failed_id:
		BlacklightGameState.instance.active_mission_id = &""
	if GameEventBus.instance != null:
		GameEventBus.instance.mission_failed.emit(failed_id, reason)


func get_active_mission() -> MissionDefinition:
	return active_mission


func get_current_objective() -> Dictionary:
	if active_mission == null:
		return {}
	if current_objective_index < 0 or current_objective_index >= active_mission.objectives.size():
		return {}
	return active_mission.objectives[current_objective_index]


func is_campaign_complete() -> bool:
	return is_campaign_finished or _check_all_story_completed()


func _check_all_story_completed() -> bool:
	if story_missions.is_empty() or BlacklightGameState.instance == null:
		return false
	for def: MissionDefinition in story_missions:
		if not (def.mission_id in BlacklightGameState.instance.completed_missions):
			return false
	return true


func _advance_objective(delta_count: int = 1) -> void:
	if active_mission == null:
		return
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var required: int = maxi(int(obj.get("required_count", 1)), 1)
	current_objective_count = mini(current_objective_count + maxi(delta_count, 1), required)
	_emit_current_objective_update()

	if current_objective_count >= required:
		current_objective_index += 1
		current_objective_count = 0
		if current_objective_index >= active_mission.objectives.size():
			_complete_active_mission()
		else:
			_emit_current_objective_update()


func _emit_current_objective_update() -> void:
	if active_mission == null or GameEventBus.instance == null:
		return
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var required: int = maxi(int(obj.get("required_count", 1)), 1)
	var label: String = str(obj.get("label", active_mission.title))
	if required > 1:
		label = "%s (%d/%d)" % [label, current_objective_count, required]
	var progress: float = clampf(float(current_objective_count) / float(required), 0.0, 1.0)
	var marker_v: Variant = obj.get("target_pos", active_mission.start_marker_pos)
	var marker_pos: Vector3 = marker_v as Vector3 if marker_v is Vector3 else active_mission.start_marker_pos
	GameEventBus.instance.mission_objective_updated.emit(active_mission.mission_id, label, progress, marker_pos)


func _complete_active_mission() -> void:
	if active_mission == null:
		return
	var finished: MissionDefinition = active_mission
	active_mission = null
	current_objective_index = 0
	current_objective_count = 0

	if BlacklightGameState.instance != null:
		if finished.unlocks_power_id != &"":
			BlacklightGameState.instance.unlock_power(finished.unlocks_power_id)
		BlacklightGameState.instance.complete_mission(finished.mission_id, finished.ep_reward)
	elif GameEventBus.instance != null:
		GameEventBus.instance.mission_completed.emit(finished.mission_id, finished.ep_reward)

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"mission_complete", Vector3.ZERO, 1.0)

	if finished.next_mission_id == &"" or _check_all_story_completed():
		is_campaign_finished = true
		campaign_completed.emit()
	elif auto_chain_next_mission and _missions_by_id.has(finished.next_mission_id):
		start_mission(finished.next_mission_id)


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var obj_type: String = str(obj.get("type", ""))
	if obj_type != "reach_zone" and obj_type != "infiltrate_or_destroy":
		return
	var pos_v: Variant = telemetry.get("position", null)
	if not (pos_v is Vector3):
		return
	var player_pos: Vector3 = pos_v as Vector3
	var target_v: Variant = obj.get("target_pos", Vector3.ZERO)
	if not (target_v is Vector3):
		return
	var target_pos: Vector3 = target_v as Vector3
	var radius: float = float(obj.get("radius", 16.0))
	if obj_type == "reach_zone":
		if player_pos.distance_to(target_pos) <= radius:
			_advance_objective(1)
	elif obj_type == "infiltrate_or_destroy":
		var disguised_ok: bool = (
			BlacklightGameState.instance != null
			and BlacklightGameState.instance.is_disguised
			and String(BlacklightGameState.instance.active_disguise_id).to_lower().contains("blackwatch")
			and BlacklightGameState.instance.alert_level <= 1
		)
		if disguised_ok and player_pos.distance_to(target_pos) <= radius:
			_advance_objective(1)


func _on_power_changed(_slot: StringName, power_id: StringName) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "equip_power":
		return
	var wanted: String = str(obj.get("power_id", "")).to_lower()
	if wanted.is_empty() or String(power_id).to_lower() == wanted:
		_advance_objective(1)


func _on_entity_killed(
	entity: Node,
	_killer: Node,
	archetype_id: StringName,
	_ep_reward: int,
	_world_pos: Vector3
) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "kill_count":
		return
	var arch_low: String = String(archetype_id).to_lower()
	var wanted_arch: String = str(obj.get("target_archetype", "")).to_lower()
	if not wanted_arch.is_empty():
		if arch_low == wanted_arch or arch_low.contains(wanted_arch):
			_advance_objective(1)
		return
	var wanted_fac: String = str(obj.get("target_faction", "")).to_lower()
	if wanted_fac.is_empty():
		_advance_objective(1)
		return
	if _matches_faction(entity, arch_low, wanted_fac):
		_advance_objective(1)


func _matches_faction(entity: Node, arch_low: String, wanted_fac: String) -> bool:
	if entity != null and is_instance_valid(entity):
		if entity.has_method("get_faction"):
			var fac_str: String = String(entity.call("get_faction")).to_lower()
			if fac_str == wanted_fac:
				return true
		if entity.is_in_group(StringName(wanted_fac)):
			return true
	if wanted_fac == "infected":
		return arch_low.contains("walker") or arch_low.contains("hunter") or arch_low.contains("infected")
	if wanted_fac == "blackwatch":
		return arch_low.contains("blackwatch") or arch_low.contains("trooper") or arch_low.contains("commander") or arch_low.contains("heavy")
	return arch_low.contains(wanted_fac)


func _on_entity_consumed(
	_consumer: Node,
	victim_archetype: StringName,
	disguise_id: StringName,
	_heal_amount: float,
	_was_stealth: bool,
	_web_node_id: StringName
) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var obj_type: String = str(obj.get("type", ""))
	if obj_type == "consume_target":
		var wanted: String = str(obj.get("target_archetype", "")).to_lower()
		var v_low: String = String(victim_archetype).to_lower()
		var d_low: String = String(disguise_id).to_lower()
		if wanted.is_empty() or v_low == wanted or v_low.contains(wanted) or d_low.contains(wanted):
			_advance_objective(1)
	elif obj_type == "acquire_disguise":
		var prefix: String = str(obj.get("disguise_prefix", "")).to_lower()
		if prefix.is_empty() or String(disguise_id).to_lower().contains(prefix):
			_advance_objective(1)


func _on_disguise_changed(disguise_id: StringName, is_disguised: bool) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "acquire_disguise":
		return
	if not is_disguised:
		return
	var prefix: String = str(obj.get("disguise_prefix", "")).to_lower()
	if prefix.is_empty() or String(disguise_id).to_lower().contains(prefix):
		_advance_objective(1)


func _on_zone_entered(zone_id: StringName, _zone_type: StringName, _display_name: String) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "enter_district":
		return
	var wanted_zone: String = str(obj.get("target_zone", "")).to_lower()
	if wanted_zone.is_empty() or String(zone_id).to_lower() == wanted_zone:
		_advance_objective(1)


func _on_landmark_destroyed(_landmark_id: StringName, landmark_type: StringName, _world_pos: Vector3) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var obj_type: String = str(obj.get("type", ""))
	if obj_type != "destroy_landmark" and obj_type != "infiltrate_or_destroy":
		return
	var wanted: String = str(obj.get("landmark_type", "")).to_lower()
	var got_low: String = String(landmark_type).to_lower()
	if wanted.is_empty() or got_low == wanted or (obj_type == "infiltrate_or_destroy" and got_low == "military_base"):
		_advance_objective(1)


func _on_alert_level_changed(level: int, _strike_team_eta: float, _last_known_pos: Vector3) -> void:
	if level > 0:
		_saw_alert_during_mission = true
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var obj_type: String = str(obj.get("type", ""))
	if obj_type == "reach_alert":
		var min_lvl: int = int(obj.get("min_alert_level", 3))
		if level >= min_lvl:
			_advance_objective(1)
	elif obj_type == "evade_alert":
		if level == 0:
			_advance_objective(1)


func _on_vehicle_hijacked(_driver: Node, _vehicle: Node3D, vehicle_type: StringName) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "hijack_vehicle":
		return
	var allowed_v: Variant = obj.get("vehicle_types", [])
	var got_low: String = String(vehicle_type).to_lower()
	if allowed_v is Array and not (allowed_v as Array).is_empty():
		var allowed: Array = allowed_v as Array
		for entry: Variant in allowed:
			var s: String = str(entry).to_lower()
			if got_low == s or got_low.contains(s):
				_advance_objective(1)
				return
		return
	_advance_objective(1)


func _on_vehicle_destroyed(vehicle: Node3D, _world_pos: Vector3) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "destroy_vehicle":
		return
	var wanted_type: String = str(obj.get("vehicle_type", "")).to_lower()
	if wanted_type.is_empty():
		_advance_objective(1)
		return
	if _vehicle_matches_type(vehicle, wanted_type):
		_advance_objective(1)


func _vehicle_matches_type(vehicle: Node3D, wanted_type: String) -> bool:
	if vehicle == null or not is_instance_valid(vehicle):
		return false
	var v_name: String = String(vehicle.name).to_lower()
	if v_name.contains(wanted_type) or (wanted_type == "helicopter" and v_name.contains("heli")):
		return true
	if vehicle.is_in_group(StringName(wanted_type)):
		return true
	if vehicle.has_meta("vehicle_type"):
		var meta_t: String = str(vehicle.get_meta("vehicle_type")).to_lower()
		if meta_t.contains(wanted_type) or (wanted_type == "helicopter" and meta_t.contains("heli")):
			return true
	if "vehicle_type" in vehicle:
		var prop_t: String = str(vehicle.get("vehicle_type")).to_lower()
		if prop_t.contains(wanted_type) or (wanted_type == "helicopter" and prop_t.contains("heli")):
			return true
	return false


func _on_player_died() -> void:
	if active_mission != null:
		fail_active_mission("Alex Mercer incapacitated.")
