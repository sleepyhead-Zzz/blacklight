class_name AiFleeState
extends State

## Panic sprint state used by Civilians fleeing Infected, Hunters, explosions, or gunfire.

@export var min_flee_duration: float = 2.0
@export var safe_distance: float = 28.0

var _actor: AiActor = null
var _flee_dir: Vector3 = Vector3.FORWARD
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

	var run_speed: float = _actor.stats.run_speed if _actor.stats != null else 7.2
	_actor.apply_horizontal_velocity(_flee_dir * run_speed, 38.0, delta)
	_actor.rotate_body_toward(_flee_dir, delta, 14.0)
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


func _resolve_actor() -> AiActor:
	if _actor != null:
		return _actor
	if owner is AiActor:
		return owner as AiActor
	var sm: Node = get_parent()
	if sm != null and sm.get_parent() is AiActor:
		return sm.get_parent() as AiActor
	return null
