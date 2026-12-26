class_name AiFleeState
extends State

## Panic sprint state used by Civilians fleeing Infected, Hunters, explosions, or gunfire.
## Steers around building corners via NavigationAgent3D with crowd herding & separation steering.

@export var min_flee_duration: float = 2.0
@export var safe_distance: float = 28.0
@export var crowd_separation_radius: float = 2.4
@export var crowd_herding_radius: float = 7.5

var _actor: AiActor = null
var _flee_dir: Vector3 = Vector3.FORWARD
var _flee_goal: Vector3 = Vector3.ZERO
var _elapsed: float = 0.0


func _ready() -> void:
	_actor = _resolve_actor()


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	_actor = _resolve_actor()
	if _actor == null:
		return
	_actor.deactivate_melee_hitbox()
	_elapsed = 0.0
	_update_flee_direction()
	_actor.play_animation(PackedStringArray(["Sprint", "Run", "Jog_Fwd", "Walk"]), 1.25, 0.10)


func physics_update(delta: float) -> void:
	if _actor == null or _actor.is_dead():
		return

	_elapsed += delta
	var perception: AiPerception = _actor.perception
	var threat_pos: Vector3 = _actor.global_position - _flee_dir * 10.0
	var still_threatened: bool = false
	if perception != null and perception.has_threat:
		still_threatened = true
		threat_pos = perception.threat_position
		_update_flee_direction()

	var nav_dir: Vector3 = _actor.get_nav_direction_to(_flee_goal)
	if nav_dir.length_squared() < 0.001:
		nav_dir = _flee_dir

	var crowd_steer: Vector3 = _compute_crowd_steering()
	var combined: Vector3 = nav_dir + crowd_steer
	combined.y = 0.0
	var move_dir: Vector3 = combined.normalized() if combined.length_squared() > 0.001 else nav_dir

	var run_speed: float = _actor.stats.run_speed if _actor.stats != null else 7.2
	_actor.apply_horizontal_velocity(move_dir * run_speed, 38.0, delta)
	_actor.rotate_body_toward(move_dir, delta, 14.0)
	_actor.apply_gravity(delta)
	_actor.move_and_slide()

	if _actor.is_on_wall():
		var wn: Vector3 = _actor.get_wall_normal()
		wn.y = 0.0
		if wn.length_squared() > 0.001:
			var tangent: Vector3 = wn.normalized().cross(Vector3.UP).normalized()
			if tangent.dot(_flee_dir) < 0.0:
				tangent = -tangent
			_flee_dir = (tangent * 0.8 + wn.normalized() * 0.2).normalized()
			_flee_goal = _actor.get_city_nearest_nav_point(_actor.global_position + _flee_dir * 16.0)

	var dist_from_threat: float = _actor.global_position.distance_to(threat_pos)
	if not still_threatened and _elapsed >= min_flee_duration and dist_from_threat >= safe_distance:
		if state_machine.has_state(&"AiPatrolState"):
			state_machine.transition_to(&"AiPatrolState")
		elif state_machine.has_state(&"AiIdleState"):
			state_machine.transition_to(&"AiIdleState")


func _update_flee_direction() -> void:
	var perception: AiPerception = _actor.perception
	if perception == null:
		return
	var away: Vector3 = _actor.global_position - perception.threat_position
	away.y = 0.0
	if away.length_squared() > 0.001:
		_flee_dir = away.normalized()
	elif _flee_dir.length_squared() < 0.001:
		_flee_dir = Vector3.FORWARD
	_flee_goal = _actor.get_city_nearest_nav_point(_actor.global_position + _flee_dir * 18.0)


func _compute_crowd_steering() -> Vector3:
	if _actor == null or not _actor.is_inside_tree():
		return Vector3.ZERO
	var sep_accum: Vector3 = Vector3.ZERO
	var align_accum: Vector3 = Vector3.ZERO
	var align_count: int = 0
	var my_pos: Vector3 = _actor.global_position
	var civs: Array[Node] = _actor.get_tree().get_nodes_in_group("faction_civilian")
	for n: Node in civs:
		if n == _actor or not (n is AiActor) or not is_instance_valid(n):
			continue
		var other: AiActor = n as AiActor
		if other.is_dead():
			continue
		var delta_v: Vector3 = my_pos - other.global_position
		delta_v.y = 0.0
		var dist: float = delta_v.length()
		if dist < 0.001 or dist > crowd_herding_radius:
			continue
		if dist < crowd_separation_radius:
			var weight: float = (1.0 - dist / crowd_separation_radius) * 1.15
			sep_accum += (delta_v / dist) * weight
		elif other.state_machine != null and other.state_machine.get_current_state_name() == &"AiFleeState":
			align_accum += other.get_body_forward()
			align_count += 1
	var steer: Vector3 = sep_accum
	if align_count > 0:
		var avg_align: Vector3 = align_accum / float(align_count)
		avg_align.y = 0.0
		if avg_align.length_squared() > 0.001:
			steer += avg_align.normalized() * 0.28
	return steer


func _resolve_actor() -> AiActor:
	if _actor != null:
		return _actor
	if owner is AiActor:
		return owner as AiActor
	var sm: Node = get_parent()
	if sm != null and sm.get_parent() is AiActor:
		return sm.get_parent() as AiActor
	return null
