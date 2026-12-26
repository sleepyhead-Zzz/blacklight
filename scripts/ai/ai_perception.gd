class_name AiPerception
extends Node3D

## Sight-cone, World-LoS raycast, and combat-hearing sensor for AiActor.
## Drives target acquisition for Aegis/Infected and panic threats for Civilians.
## Scans are staggered across frames at ~9Hz via deterministic phase hashing to avoid O(N^2) spikes.

@export var scan_interval: float = 0.11
@export var memory_duration: float = 5.0
@export var threat_memory_duration: float = 4.5
@export var eye_height: float = 1.55
@export var skirmish_broadcast_cooldown: float = 12.0
@export var patsy_alert_radius: float = 30.0

var current_target: Node3D = null
var last_seen_target_pos: Vector3 = Vector3.ZERO
var time_since_target_seen: float = 999.0

var has_threat: bool = false
var threat_position: Vector3 = Vector3.ZERO
var _threat_timer: float = 0.0

var _actor: Node3D = null
var _faction_comp: FactionComponent = null
var _scan_accum: float = 0.0
var _scan_phase_offset: float = 0.0
var _forced_attacker: Node3D = null
var _forced_attacker_timer: float = 0.0
var _skirmish_cd: float = 0.0


func _ready() -> void:
	_actor = get_parent() as Node3D
	if _actor != null:
		_faction_comp = _actor.get_node_or_null("FactionComponent") as FactionComponent
	_init_staggered_phase()
	_connect_world_events()


func _init_staggered_phase() -> void:
	var interval: float = maxf(scan_interval, 0.05)
	var h: int = absi(int(get_instance_id()))
	if _actor != null:
		h = absi((h * 1103515245 + int(_actor.get_instance_id()) * 12345) & 0x7FFFFFFF)
	_scan_phase_offset = (float(h % 997) / 997.0) * interval
	_scan_accum = _scan_phase_offset


func get_scan_phase_offset() -> float:
	return _scan_phase_offset


func _exit_tree() -> void:
	_disconnect_world_events()


func _connect_world_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if not bus.attack_performed.is_connected(_on_attack_performed):
		bus.attack_performed.connect(_on_attack_performed)
	if not bus.player_heavy_landed.is_connected(_on_loud_world_event):
		bus.player_heavy_landed.connect(_on_loud_world_event)
	if not bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.connect(_on_vehicle_destroyed)
	if not bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.connect(_on_devastator_triggered)


func _disconnect_world_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if bus.attack_performed.is_connected(_on_attack_performed):
		bus.attack_performed.disconnect(_on_attack_performed)
	if bus.player_heavy_landed.is_connected(_on_loud_world_event):
		bus.player_heavy_landed.disconnect(_on_loud_world_event)
	if bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.disconnect(_on_vehicle_destroyed)
	if bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.disconnect(_on_devastator_triggered)


func _physics_process(delta: float) -> void:
	if _actor == null or not is_instance_valid(_actor):
		return
	if _actor.has_method("is_dead") and bool(_actor.call("is_dead")):
		clear_perception()
		return

	_skirmish_cd = maxf(_skirmish_cd - delta, 0.0)
	if _forced_attacker_timer > 0.0:
		_forced_attacker_timer = maxf(_forced_attacker_timer - delta, 0.0)
		if _forced_attacker_timer <= 0.0:
			_forced_attacker = null

	if _threat_timer > 0.0:
		_threat_timer = maxf(_threat_timer - delta, 0.0)
		if _threat_timer <= 0.0:
			has_threat = false

	time_since_target_seen += delta
	_scan_accum += delta
	var interval: float = maxf(scan_interval, 0.05)
	if _scan_accum >= interval:
		_scan_accum = fposmod(_scan_accum, interval)
		force_scan()


func clear_perception() -> void:
	current_target = null
	_forced_attacker = null
	_forced_attacker_timer = 0.0
	has_threat = false
	_threat_timer = 0.0


func notify_attacked_by(attacker: Node) -> void:
	if attacker == null or not is_instance_valid(attacker) or attacker == _actor:
		return
	var attacker_3d: Node3D = attacker as Node3D
	if attacker_3d == null:
		return
	var my_faction: StringName = _get_my_faction()
	if my_faction == FactionComponent.FACTION_CIVILIAN:
		report_threat(attacker_3d.global_position)
		return
	if FactionComponent.get_entity_faction(attacker_3d) == my_faction:
		return
	_forced_attacker = attacker_3d
	_forced_attacker_timer = memory_duration
	current_target = attacker_3d
	last_seen_target_pos = attacker_3d.global_position
	time_since_target_seen = 0.0


func report_threat(world_pos: Vector3) -> void:
	threat_position = world_pos
	has_threat = true
	_threat_timer = threat_memory_duration


func force_scan() -> void:
	if _actor == null or not is_instance_valid(_actor) or not is_inside_tree():
		return

	var my_faction: StringName = _get_my_faction()
	var sight_range: float = _get_sight_range()
	var sight_half_cos: float = cos(deg_to_rad(_get_sight_angle_deg() * 0.5))
	var hearing_range: float = _get_hearing_range()

	var candidates: Array[Node3D] = _gather_candidates()

	if my_faction == FactionComponent.FACTION_CIVILIAN:
		_scan_civilian_threats(candidates, sight_range, hearing_range)
		current_target = null
		return

	var best_target: Node3D = null
	var best_score: float = INF
	var actor_pos: Vector3 = _actor.global_position
	var forward: Vector3 = _get_actor_forward()

	for cand: Node3D in candidates:
		if not is_instance_valid(cand) or cand == _actor:
			continue
		if cand.has_method("is_dead") and bool(cand.call("is_dead")):
			continue
		var is_forced: bool = (cand == _forced_attacker and _forced_attacker_timer > 0.0)
		var is_patsy_target: bool = (
			my_faction == FactionComponent.FACTION_AEGIS
			and FactionComponent.is_node_patsy_framed(cand)
		)
		if not is_forced and not is_patsy_target and not FactionComponent.is_faction_hostile_to_node(my_faction, cand):
			continue
		var to_cand: Vector3 = cand.global_position - actor_pos
		var dist: float = to_cand.length()
		var max_sense_range: float = maxf(sight_range, patsy_alert_radius) if is_patsy_target else sight_range
		if dist > max_sense_range and not is_forced:
			continue
		if dist > max_sense_range * 1.45:
			continue

		var can_sense: bool = is_forced
		if not can_sense:
			if is_patsy_target and dist <= patsy_alert_radius:
				# Radio callout ("He's the shapeshifter!") alerts all nearby military units 360 deg.
				can_sense = true
			else:
				var flat_dir: Vector3 = Vector3(to_cand.x, 0.0, to_cand.z)
				var in_close_awareness: bool = dist <= minf(hearing_range * 0.5, 6.5)
				var in_cone: bool = true
				if flat_dir.length_squared() > 0.001 and not in_close_awareness:
					in_cone = forward.dot(flat_dir.normalized()) >= sight_half_cos
				if in_cone and has_line_of_sight(cand):
					can_sense = true
		elif dist <= sight_range and not has_line_of_sight(cand) and time_since_target_seen > memory_duration:
			can_sense = false

		if can_sense:
			var score: float = dist
			if is_patsy_target:
				# Nearby military units immediately prioritize a framed Patsy over everything else!
				score *= 0.25
			elif cand == _forced_attacker:
				score *= 0.65
			if score < best_score:
				best_score = score
				best_target = cand

	if best_target != null:
		var was_idle_target: bool = (current_target == null)
		current_target = best_target
		last_seen_target_pos = best_target.global_position
		time_since_target_seen = 0.0
		if was_idle_target:
			_maybe_emit_skirmish(my_faction, best_target)
	else:
		# Keep tracking last valid target until memory expires unless target died or ceased being hostile.
		if current_target != null:
			var target_valid: bool = (
				is_instance_valid(current_target)
				and (not current_target.has_method("is_dead") or not bool(current_target.call("is_dead")))
				and (
					current_target == _forced_attacker
					or FactionComponent.is_faction_hostile_to_node(my_faction, current_target)
				)
			)
			if not target_valid or time_since_target_seen > memory_duration:
				current_target = null


func has_line_of_sight(target: Node3D) -> bool:
	if _actor == null or target == null or not is_instance_valid(target):
		return false
	var world: World3D = _actor.get_world_3d()
	if world == null or world.direct_space_state == null:
		return true
	var from_pos: Vector3 = _actor.global_position + Vector3(0.0, eye_height, 0.0)
	var to_pos: Vector3 = target.global_position + Vector3(0.0, 1.15, 0.0)
	if from_pos.distance_squared_to(to_pos) < 0.04:
		return true
	var query := PhysicsRayQueryParameters3D.create(from_pos, to_pos, 1)
	if _actor is CollisionObject3D:
		query.exclude = [(_actor as CollisionObject3D).get_rid()]
	var hit: Dictionary = world.direct_space_state.intersect_ray(query)
	return hit.is_empty()


func _scan_civilian_threats(candidates: Array[Node3D], sight_range: float, hearing_range: float) -> void:
	var actor_pos: Vector3 = _actor.global_position
	var panic_radius: float = maxf(sight_range * 0.75, hearing_range)
	var closest_dist: float = INF
	var found_pos: Vector3 = Vector3.ZERO
	var found_any: bool = false

	for cand: Node3D in candidates:
		if not is_instance_valid(cand) or cand == _actor:
			continue
		if not FactionComponent.should_civilian_flee_from(cand):
			continue
		var dist: float = actor_pos.distance_to(cand.global_position)
		if dist <= panic_radius and dist < closest_dist:
			closest_dist = dist
			found_pos = cand.global_position
			found_any = true

	if found_any:
		report_threat(found_pos)


func _gather_candidates() -> Array[Node3D]:
	var result: Array[Node3D] = []
	var seen: Dictionary = {}
	var tree: SceneTree = get_tree()
	if tree == null:
		return result

	for group_name: String in ["ai_actor", "player", "faction_aegis", "faction_infected", "faction_civilian"]:
		var members: Array[Node] = tree.get_nodes_in_group(group_name)
		for m: Node in members:
			if m is Node3D and m != _actor and not seen.has(m):
				seen[m] = true
				result.append(m as Node3D)

	# Also discover any Player instance even if Player hasn't joined group "player".
	var root_vp: Window = tree.root
	if root_vp != null:
		for child: Node in root_vp.get_children():
			var p_node: Node = child.get_node_or_null("Player")
			if p_node is Node3D and p_node != _actor and not seen.has(p_node):
				seen[p_node] = true
				result.append(p_node as Node3D)

	return result


func _maybe_emit_skirmish(my_faction: StringName, target: Node3D) -> void:
	if _skirmish_cd > 0.0 or GameEventBus.instance == null:
		return
	var other_faction: StringName = FactionComponent.get_entity_faction(target)
	var is_faction_war: bool = (
		(my_faction == FactionComponent.FACTION_AEGIS and other_faction == FactionComponent.FACTION_INFECTED)
		or (my_faction == FactionComponent.FACTION_INFECTED and other_faction == FactionComponent.FACTION_AEGIS)
	)
	if is_faction_war:
		_skirmish_cd = skirmish_broadcast_cooldown
		GameEventBus.instance.faction_skirmish_started.emit(_actor.global_position, my_faction, other_faction)


func _on_attack_performed(attacker: Node, _attack_type: StringName, _power_id: StringName) -> void:
	if _actor == null or not is_instance_valid(_actor) or attacker == _actor:
		return
	var attacker_3d: Node3D = attacker as Node3D
	if attacker_3d == null:
		return
	var dist: float = _actor.global_position.distance_to(attacker_3d.global_position)
	if dist > _get_hearing_range():
		return
	var my_faction: StringName = _get_my_faction()
	if my_faction == FactionComponent.FACTION_CIVILIAN:
		report_threat(attacker_3d.global_position)
	elif FactionComponent.is_faction_hostile_to_node(my_faction, attacker_3d):
		if current_target == null:
			current_target = attacker_3d
			last_seen_target_pos = attacker_3d.global_position
			time_since_target_seen = 0.0


func _on_loud_world_event(world_position: Vector3, _impact_ratio: float) -> void:
	_handle_loud_noise(world_position)


func _on_vehicle_destroyed(_vehicle: Node3D, world_pos: Vector3) -> void:
	_handle_loud_noise(world_pos)


func _on_devastator_triggered(_devastator_id: StringName, world_pos: Vector3, _radius: float) -> void:
	_handle_loud_noise(world_pos)


func _handle_loud_noise(world_pos: Vector3) -> void:
	if _actor == null or not is_instance_valid(_actor):
		return
	var dist: float = _actor.global_position.distance_to(world_pos)
	if dist <= _get_hearing_range() * 1.4:
		if _get_my_faction() == FactionComponent.FACTION_CIVILIAN:
			report_threat(world_pos)


func _get_my_faction() -> StringName:
	if _faction_comp != null:
		return _faction_comp.faction
	return FactionComponent.get_entity_faction(_actor)


func _get_actor_forward() -> Vector3:
	if _actor != null and _actor.has_method("get_body_forward"):
		var raw_fwd: Variant = _actor.call("get_body_forward")
		if raw_fwd is Vector3:
			return raw_fwd as Vector3
	var fwd: Vector3 = -_actor.global_transform.basis.z
	fwd.y = 0.0
	return fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD


func _get_sight_range() -> float:
	if _actor != null and _actor.has_method("get_stats"):
		var st_v: Variant = _actor.call("get_stats")
		if st_v is EntityStatsConfig:
			return (st_v as EntityStatsConfig).sight_range
	return 28.0


func _get_sight_angle_deg() -> float:
	if _actor != null and _actor.has_method("get_stats"):
		var st_v: Variant = _actor.call("get_stats")
		if st_v is EntityStatsConfig:
			return (st_v as EntityStatsConfig).sight_angle_deg
	return 110.0


func _get_hearing_range() -> float:
	if _actor != null and _actor.has_method("get_stats"):
		var st_v: Variant = _actor.call("get_stats")
		if st_v is EntityStatsConfig:
			return (st_v as EntityStatsConfig).hearing_range
	return 18.0
