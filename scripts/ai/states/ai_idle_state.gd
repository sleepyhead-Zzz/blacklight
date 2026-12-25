class_name AiIdleState
extends State

## Grounded idle state for AI actors. Transitions to patrol after a short dwell,
## or immediately reacts to perceived hostiles (Chase) or civilian threats (Flee).

@export var min_dwell_time: float = 1.4
@export var max_dwell_time: float = 3.2

var _actor: AiActor = null
var _dwell_timer: float = 2.0


func _ready() -> void:
	_actor = _resolve_actor()


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_actor = _resolve_actor()
	if _actor == null:
		return
	_actor.deactivate_melee_hitbox()
	if data.has("dwell"):
		_dwell_timer = maxf(float(data["dwell"]), 0.2)
	else:
		_dwell_timer = randf_range(min_dwell_time, max_dwell_time)
	_play_idle_clip()


func physics_update(delta: float) -> void:
	if _actor == null or _actor.is_dead():
		return

	_actor.apply_horizontal_velocity(Vector3.ZERO, 24.0, delta)
	_actor.apply_gravity(delta)
	_actor.move_and_slide()

	var perception: AiPerception = _actor.perception
	if perception != null:
		if _actor.get_faction() == FactionComponent.FACTION_CIVILIAN:
			if perception.has_threat and state_machine.has_state(&"AiFleeState"):
				state_machine.transition_to(&"AiFleeState")
				return
		elif perception.current_target != null and is_instance_valid(perception.current_target):
			if state_machine.has_state(&"AiChaseState"):
				state_machine.transition_to(&"AiChaseState")
				return

	_dwell_timer -= delta
	if _dwell_timer <= 0.0 and state_machine.has_state(&"AiPatrolState"):
		state_machine.transition_to(&"AiPatrolState")


func _play_idle_clip() -> void:
	var arch: StringName = _actor.get_archetype_id()
	if arch == &"walker_civilian" or arch == &"walker_hazmat":
		_actor.play_animation(PackedStringArray(["Walker_Shamble", "Idle"]), 0.55, 0.16)
	elif _actor.get_faction() == FactionComponent.FACTION_BLACKWATCH:
		_actor.play_animation(PackedStringArray(["Pistol_Idle", "Idle"]), 1.0, 0.16)
	else:
		_actor.play_animation(PackedStringArray(["Idle"]), 1.0, 0.16)


func _resolve_actor() -> AiActor:
	if _actor != null:
		return _actor
	if owner is AiActor:
		return owner as AiActor
	var sm: Node = get_parent()
	if sm != null and sm.get_parent() is AiActor:
		return sm.get_parent() as AiActor
	return null
