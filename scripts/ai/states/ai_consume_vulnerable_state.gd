class_name AiConsumeVulnerableState
extends State

## Kneeling/dazed execute window entered by Heavy Aegis Troopers and Hunters below 30% HP
## (or any humanoid locked by begin_consume_grapple()). Exposes target for Alex's Consume finisher!

@export var vulnerable_duration: float = 5.0

var _actor: AiActor = null
var _timer: float = 5.0
var _is_grappled: bool = false


func _ready() -> void:
	_actor = _resolve_actor()


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_actor = _resolve_actor()
	if _actor == null:
		return
	_actor.deactivate_melee_hitbox()
	_actor.set_consume_vulnerable(true)
	_is_grappled = bool(data.get("grappled", false))
	_timer = maxf(float(data.get("duration", vulnerable_duration)), 1.0)
	_actor.play_animation(PackedStringArray(["Fixing_Kneeling", "Crouch_Idle", "Hit_Chest", "Idle"]), 0.85, 0.10)


func exit() -> void:
	_is_grappled = false
	if _actor != null and _actor.get_health_ratio() > _actor.stats.stun_hp_ratio:
		_actor.set_consume_vulnerable(false)


func physics_update(delta: float) -> void:
	if _actor == null or _actor.is_dead():
		return

	_actor.apply_horizontal_velocity(Vector3.ZERO, 24.0, delta)
	_actor.apply_gravity(delta)
	_actor.move_and_slide()

	if _is_grappled:
		return

	_timer -= delta
	if _timer <= 0.0:
		if _actor.perception != null and _actor.perception.current_target != null and state_machine.has_state(&"AiChaseState"):
			state_machine.transition_to(&"AiChaseState")
		elif state_machine.has_state(&"AiIdleState"):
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
