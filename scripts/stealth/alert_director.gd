class_name AlertDirector
extends Node

## Prototype Blackwatch Alert Escalation, Line-of-Sight Tracking, Evasion, and Strike Team Director.
## Alert Levels:
##   0 = Clear
##   1 = Suspicious (local investigation)
##   2 = Alert (Blackwatch foot patrols hostile)
##   3 = Hunted (APCs + reinforcements)
##   4 = Strike Team (Helicopters + Commanders)
##   5 = Full Lockdown (Tanks + Apache Gunships)

static var instance: AlertDirector

signal evasion_progress_changed(progress: float, is_evading: bool)

@export_group("Escalation Thresholds (Heat)")
@export var heat_level_1: float = 15.0
@export var heat_level_2: float = 35.0
@export var heat_level_3: float = 75.0
@export var heat_level_4: float = 130.0
@export var heat_level_5: float = 200.0
@export var max_heat: float = 260.0

@export_group("Heat Awards")
@export var heat_cover_blown: float = 40.0
@export var heat_overt_consume: float = 45.0
@export var heat_viral_detector: float = 55.0
@export var heat_blackwatch_kill: float = 24.0
@export var heat_civilian_kill_witnessed: float = 14.0
@export var heat_vehicle_hijack: float = 50.0
@export var heat_vehicle_destroyed: float = 45.0
@export var heat_devastator: float = 65.0
@export var heat_military_base_destroyed: float = 90.0

@export_group("LoS, Evasion & Strike Team Timers")
@export var los_sight_range: float = 42.0
@export var los_world_mask: int = 1
@export var los_break_grace_sec: float = 1.4
@export var base_evasion_duration: float = 6.0
@export var evasion_duration_per_level: float = 2.0
@export var disguised_evasion_speed_mult: float = 1.65
@export var unseen_disguise_clear_bonus: float = 1.0 ## 1.0 = instant clean evade on unseen fresh disguise swap
@export var strike_team_interval_l3: float = 22.0
@export var strike_team_interval_l4: float = 16.0
@export var strike_team_interval_l5: float = 11.0
@export var suspicion_passive_decay_per_sec: float = 6.0

var alert_level: int = 0
var heat_score: float = 0.0
var player_in_los: bool = false
var time_since_last_seen: float = 0.0
var last_known_position: Vector3 = Vector3.ZERO
var is_evading: bool = false
var evasion_progress: float = 0.0
var strike_team_eta: float = 0.0
var strike_team_dispatch_count: int = 0

var _forced_los_override: int = -1 # -1=auto, 0=unseen, 1=seen
var _tracked_player: Node3D = null


func _enter_tree() -> void:
	instance = self
	add_to_group("alert_director")


func _ready() -> void:
	_connect_events()
	_sync_to_game_state(false)


func _exit_tree() -> void:
	_disconnect_events()
	if instance == self:
		instance = null


func _connect_events() -> void:
	if GameEventBus.instance == null:
		return
	var bus: GameEventBus = GameEventBus.instance
	if not bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.connect(_on_entity_consumed)
	if not bus.entity_killed.is_connected(_on_entity_killed):
		bus.entity_killed.connect(_on_entity_killed)
	if not bus.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		bus.vehicle_hijacked.connect(_on_vehicle_hijacked)
	if not bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.connect(_on_vehicle_destroyed)
	if not bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.connect(_on_devastator_triggered)
	if not bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.connect(_on_landmark_destroyed)
	if not bus.player_died.is_connected(_on_player_died):
		bus.player_died.connect(_on_player_died)


func _disconnect_events() -> void:
	if GameEventBus.instance == null:
		return
	var bus: GameEventBus = GameEventBus.instance
	if bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.disconnect(_on_entity_consumed)
	if bus.entity_killed.is_connected(_on_entity_killed):
		bus.entity_killed.disconnect(_on_entity_killed)
	if bus.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		bus.vehicle_hijacked.disconnect(_on_vehicle_hijacked)
	if bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.disconnect(_on_vehicle_destroyed)
	if bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.disconnect(_on_devastator_triggered)
	if bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.disconnect(_on_landmark_destroyed)
	if bus.player_died.is_connected(_on_player_died):
		bus.player_died.disconnect(_on_player_died)


func set_tracked_player(p: Node3D) -> void:
	_tracked_player = p


func set_los_override(mode: int) -> void:
	## Deterministic override for headless tests: -1=auto, 0=out of LoS, 1=in LoS.
	_forced_los_override = mode
	if mode == 0:
		player_in_los = false
	elif mode == 1:
		player_in_los = true


func reset_alert() -> void:
	alert_level = 0
	heat_score = 0.0
	player_in_los = false
	time_since_last_seen = 0.0
	is_evading = false
	evasion_progress = 0.0
	strike_team_eta = 0.0
	_sync_to_game_state(true)
	if GameEventBus.instance != null:
		GameEventBus.instance.stealth_state_changed.emit(&"clear", 0.0)
	evasion_progress_changed.emit(0.0, false)


func _physics_process(delta: float) -> void:
	var player_node: Node3D = _resolve_player()
	player_in_los = check_player_witnessed(player_node)

	if alert_level <= 0:
		if heat_score > 0.0 and not player_in_los:
			heat_score = maxf(heat_score - suspicion_passive_decay_per_sec * delta, 0.0)
		return

	if player_in_los:
		time_since_last_seen = 0.0
		if player_node != null:
			last_known_position = player_node.global_position
		if is_evading:
			is_evading = false
			evasion_progress = 0.0
			evasion_progress_changed.emit(0.0, false)
			if BlacklightGameState.instance != null:
				BlacklightGameState.instance.set_stealth_state(&"compromised", 1.0)
		_tick_strike_team(delta)
	else:
		time_since_last_seen += delta
		if alert_level == 1:
			# Level 1 (Suspicious) cools down naturally when unseen.
			heat_score = maxf(heat_score - suspicion_passive_decay_per_sec * 1.5 * delta, 0.0)
			if heat_score < heat_level_1:
				reset_alert()
				return
		elif time_since_last_seen >= los_break_grace_sec:
			if not is_evading:
				is_evading = true
				if BlacklightGameState.instance != null:
					BlacklightGameState.instance.set_stealth_state(&"evading", 0.5)
			var duration: float = maxf(base_evasion_duration + float(alert_level - 2) * evasion_duration_per_level, 0.05)
			var speed_mult: float = 1.0
			if BlacklightGameState.instance != null and BlacklightGameState.instance.is_disguised:
				speed_mult = disguised_evasion_speed_mult
			evasion_progress = clampf(evasion_progress + (delta * speed_mult) / duration, 0.0, 1.0)
			evasion_progress_changed.emit(evasion_progress, true)
			if evasion_progress >= 1.0:
				complete_evasion()
				return


func _tick_strike_team(delta: float) -> void:
	if alert_level < 3:
		strike_team_eta = 0.0
		return
	if strike_team_eta <= 0.0:
		strike_team_eta = _get_strike_team_interval(alert_level)
	strike_team_eta = maxf(strike_team_eta - delta, 0.0)
	if strike_team_eta <= 0.0:
		dispatch_strike_team()
		strike_team_eta = _get_strike_team_interval(alert_level)


func dispatch_strike_team() -> void:
	if alert_level < 3:
		return
	strike_team_dispatch_count += 1
	if GameEventBus.instance != null:
		GameEventBus.instance.strike_team_dispatched.emit(alert_level, last_known_position)
		GameEventBus.instance.sfx_requested.emit(&"strike_team_klaxon", last_known_position, 1.0)


func complete_evasion() -> void:
	var prev_level: int = alert_level
	reset_alert()
	if prev_level >= 2 and is_inside_tree():
		for n: Node in get_tree().get_nodes_in_group("disguise_stealth_component"):
			if n.has_method("clear_compromise"):
				n.call("clear_compromise")


func notify_unseen_disguise_swap(_disguise_id: StringName) -> bool:
	## Prototype signature escape: swapping into a fresh/stored disguise while out of enemy LoS
	## rapidly advances or completes Evasion and drops Alert to 0!
	if alert_level <= 0:
		return false
	var player_node: Node3D = _resolve_player()
	if check_player_witnessed(player_node):
		return false
	evasion_progress = clampf(evasion_progress + unseen_disguise_clear_bonus, 0.0, 1.0)
	if evasion_progress >= 1.0:
		complete_evasion()
		return true
	is_evading = true
	evasion_progress_changed.emit(evasion_progress, true)
	return false


func report_cover_blown(world_pos: Vector3, _reason: StringName = &"compromised") -> void:
	last_known_position = world_pos
	time_since_last_seen = 0.0
	is_evading = false
	evasion_progress = 0.0
	add_heat(heat_cover_blown, world_pos, 2)


func report_viral_detector_trigger(detector_pos: Vector3, player_pos: Vector3) -> void:
	last_known_position = player_pos
	time_since_last_seen = 0.0
	is_evading = false
	evasion_progress = 0.0
	add_heat(heat_viral_detector, player_pos, 2)
	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"strike_team_klaxon", detector_pos, 1.0)


func report_player_spotted(player_pos: Vector3, heat_delta: float = 15.0) -> void:
	player_in_los = true
	time_since_last_seen = 0.0
	last_known_position = player_pos
	is_evading = false
	evasion_progress = 0.0
	add_heat(heat_delta, player_pos, 1)


func add_heat(amount: float, world_pos: Vector3 = Vector3.ZERO, min_level: int = 0) -> void:
	if amount > 0.0:
		heat_score = clampf(heat_score + amount, 0.0, max_heat)
	if world_pos != Vector3.ZERO:
		last_known_position = world_pos

	var computed_level: int = _compute_level_from_heat(heat_score)
	var target_level: int = maxi(computed_level, clampi(min_level, 0, 5))
	if target_level > alert_level:
		var prev_level: int = alert_level
		alert_level = target_level
		heat_score = maxf(heat_score, _min_heat_for_level(alert_level))
		time_since_last_seen = 0.0
		is_evading = false
		evasion_progress = 0.0
		if alert_level >= 3 and prev_level < 3:
			strike_team_eta = _get_strike_team_interval(alert_level)
			dispatch_strike_team()
		elif alert_level >= 4 and prev_level < alert_level:
			strike_team_eta = _get_strike_team_interval(alert_level)
			dispatch_strike_team()
		_sync_to_game_state(true)
		if GameEventBus.instance != null and alert_level >= 2:
			GameEventBus.instance.sfx_requested.emit(&"alert_siren", last_known_position, clampf(float(alert_level) / 5.0, 0.4, 1.0))
	elif target_level == alert_level and alert_level >= 1:
		_sync_to_game_state(false)


func get_alert_label() -> String:
	match alert_level:
		0:
			return "CLEAR"
		1:
			return "SUSPICIOUS"
		2:
			return "ALERT"
		3:
			return "HUNTED"
		4:
			return "STRIKE TEAM"
		_:
			return "LOCKDOWN"


func check_player_witnessed(player_node: Node3D = null, ignore_node: Node = null) -> bool:
	if _forced_los_override == 0:
		return false
	if _forced_los_override == 1:
		return true
	var p: Node3D = player_node if player_node != null else _resolve_player()
	if p == null or not is_inside_tree():
		return false

	var max_dist_sq: float = los_sight_range * los_sight_range
	var p_eye: Vector3 = p.global_position + Vector3(0.0, 1.4, 0.0)
	var space_state: PhysicsDirectSpaceState3D = null
	var world: World3D = p.get_world_3d()
	if world != null:
		space_state = world.direct_space_state

	var seen: Dictionary = {}
	for grp: String in ["blackwatch", "faction_blackwatch", "ai_actor"]:
		for n: Node in get_tree().get_nodes_in_group(grp):
			if n == ignore_node or n == p or not (n is Node3D):
				continue
			var nid: int = n.get_instance_id()
			if seen.has(nid):
				continue
			seen[nid] = true
			if grp == "ai_actor":
				if not n.has_method("get_faction"):
					continue
				if StringName(str(n.call("get_faction"))) != &"blackwatch":
					continue
			if n.has_method("is_dead") and bool(n.call("is_dead")):
				continue
			var n3d: Node3D = n as Node3D
			var n_eye: Vector3 = n3d.global_position + Vector3(0.0, 1.5, 0.0)
			if n_eye.distance_squared_to(p_eye) > max_dist_sq:
				continue
			if space_state != null:
				var exclude_rids: Array[RID] = []
				if p is CollisionObject3D:
					exclude_rids.append((p as CollisionObject3D).get_rid())
				if n is CollisionObject3D:
					exclude_rids.append((n as CollisionObject3D).get_rid())
				var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(n_eye, p_eye, los_world_mask, exclude_rids)
				var hit: Dictionary = space_state.intersect_ray(q)
				if not hit.is_empty():
					continue
			return true
	return false


func _compute_level_from_heat(heat: float) -> int:
	if heat >= heat_level_5:
		return 5
	if heat >= heat_level_4:
		return 4
	if heat >= heat_level_3:
		return 3
	if heat >= heat_level_2:
		return 2
	if heat >= heat_level_1:
		return 1
	return 0


func _min_heat_for_level(level: int) -> float:
	match level:
		1:
			return heat_level_1
		2:
			return heat_level_2
		3:
			return heat_level_3
		4:
			return heat_level_4
		5:
			return heat_level_5
		_:
			return 0.0


func _get_strike_team_interval(level: int) -> float:
	if level >= 5:
		return strike_team_interval_l5
	if level == 4:
		return strike_team_interval_l4
	return strike_team_interval_l3


func _sync_to_game_state(force_emit: bool) -> void:
	if BlacklightGameState.instance != null:
		if force_emit or BlacklightGameState.instance.alert_level != alert_level:
			BlacklightGameState.instance.set_alert_level(alert_level, strike_team_eta, last_known_position)
		else:
			BlacklightGameState.instance.strike_team_eta = strike_team_eta
			BlacklightGameState.instance.last_known_pos = last_known_position
	elif force_emit and GameEventBus.instance != null:
		GameEventBus.instance.alert_level_changed.emit(alert_level, strike_team_eta, last_known_position)


func _resolve_player() -> Node3D:
	if _tracked_player != null and is_instance_valid(_tracked_player):
		return _tracked_player
	if not is_inside_tree():
		return null
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	for p: Node in players:
		if p is Node3D:
			_tracked_player = p as Node3D
			return _tracked_player
	var root: Node = get_tree().current_scene
	if root != null:
		var found: Node = root.get_node_or_null("Player")
		if found is Node3D:
			_tracked_player = found as Node3D
			return _tracked_player
	return null


func _on_entity_consumed(
	consumer: Node,
	_victim_archetype: StringName,
	disguise_id: StringName,
	_heal_amount: float,
	was_stealth: bool,
	_web_node_id: StringName
) -> void:
	var pos: Vector3 = (consumer as Node3D).global_position if consumer is Node3D else last_known_position
	if not was_stealth:
		add_heat(heat_overt_consume, pos, 2)
	elif disguise_id != &"" and alert_level >= 1:
		notify_unseen_disguise_swap(disguise_id)


func _on_entity_killed(
	entity: Node,
	killer: Node,
	archetype_id: StringName,
	_ep_reward: int,
	world_pos: Vector3
) -> void:
	var player_node: Node3D = _resolve_player()
	if player_node != null and killer != null and killer != player_node:
		return
	var arch_str: String = String(archetype_id).to_lower()
	var is_bw: bool = arch_str.contains("blackwatch") or (entity != null and entity.is_in_group("blackwatch"))
	if is_bw:
		add_heat(heat_blackwatch_kill, world_pos, 2)
	elif arch_str.contains("civilian") and check_player_witnessed(player_node):
		add_heat(heat_civilian_kill_witnessed, world_pos, 1)


func _on_vehicle_hijacked(_driver: Node, vehicle: Node3D, _vehicle_type: StringName) -> void:
	var pos: Vector3 = vehicle.global_position if vehicle != null else last_known_position
	add_heat(heat_vehicle_hijack, pos, 3)


func _on_vehicle_destroyed(_vehicle: Node3D, world_pos: Vector3) -> void:
	add_heat(heat_vehicle_destroyed, world_pos, 3)


func _on_devastator_triggered(_devastator_id: StringName, world_pos: Vector3, _radius: float) -> void:
	add_heat(heat_devastator, world_pos, 3)


func _on_landmark_destroyed(_landmark_id: StringName, landmark_type: StringName, world_pos: Vector3) -> void:
	if landmark_type == &"military_base":
		add_heat(heat_military_base_destroyed, world_pos, 4)
	elif landmark_type == &"viral_detector" and check_player_witnessed():
		add_heat(heat_cover_blown, world_pos, 2)


func _on_player_died() -> void:
	reset_alert()
