class_name AiStaggerState
extends State

## Brief hit-stun / knockback recovery state after receiving heavy damage.
## Heavy/Hunter targets remain consumable while staggered.

@export var default_duration: float = 0.50

var _actor: AiActor = null
var _timer: float = 0.50


func _ready() -> void:
	_actor = _resolve_actor()


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_actor = _resolve_actor()
	if _actor == null:
		return
	_actor.deactivate_melee_hitbox()
	_timer = maxf(float(data.get("duration", default_duration)), 0.15)
	_actor.play_animation(PackedStringArray(["Hit_Chest", "Hit_Head", "Idle"]), 1.0, 0.06)


func physics_update(delta: float) -> void:
	if _actor == null or _actor.is_dead():
		return

	_actor.apply_horizontal_velocity(Vector3.ZERO, 16.0, delta)
	_actor.apply_gravity(delta)
	_actor.move_and_slide()

	_timer -= delta
	if _timer <= 0.0:
		var requires_weakening: bool = _actor.stats.is_armored or _actor.get_archetype_id() == &"hunter_brawler"
		if requires_weakening and _actor.get_health_ratio() <= _actor.stats.stun_hp_ratio and state_machine.has_state(&"AiConsumeVulnerableState"):
			state_machine.transition_to(&"AiConsumeVulnerableState")
			return
		if _actor.get_faction() == FactionComponent.FACTION_CIVILIAN and state_machine.has_state(&"AiFleeState"):
			state_machine.transition_to(&"AiFleeState")
			return
		if _actor.perception != null and _actor.perception.current_target != null and state_machine.has_state(&"AiChaseState"):
			state_machine.transition_to(&"AiChaseState")
			return
		if state_machine.has_state(&"AiIdleState"):
			state_machine.transition_to(&"AiIdleState")


func _resolve_actor() -> AiActor:
	if _actor != null:
		return _actor
	if owner is AiActor:
		return owner as AiActor
	var sm: Node = get_parent()
	if sm != null and sm.get_parent() is AiActor:
		return sm.get_parent() as AiActor
	return null
