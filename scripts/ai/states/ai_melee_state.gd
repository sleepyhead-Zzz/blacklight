class_name AiMeleeState
extends State

## Close-quarters attack state for Walkers, Hunters (standard claw swipe + leaping Hunter_Pounce),
## and Aegis rifle-butt bash. Activates Layer 5 MeleeHitbox strictly during active swing frames.

@export var normal_duration: float = 0.62
@export var pounce_duration: float = 0.78
@export var active_window_start: float = 0.24
@export var active_window_end: float = 0.66
@export var pounce_forward_speed: float = 14.5
@export var pounce_up_speed: float = 5.4
@export var pounce_cooldown: float = 3.2

var _actor: AiActor = null
var _elapsed: float = 0.0
var _duration: float = 0.62
var _is_pounce: bool = false
var _hitbox_activated: bool = false
var _attack_dir: Vector3 = Vector3.FORWARD


func _ready() -> void:
	_actor = _resolve_actor()


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_actor = _resolve_actor()
	if _actor == null:
		return
	_elapsed = 0.0
	_hitbox_activated = false
	_is_pounce = bool(data.get("pounce", false))
	_duration = pounce_duration if _is_pounce else normal_duration

	var target: Node3D = data.get("target", null) as Node3D
	if target == null and _actor.perception != null:
		target = _actor.perception.current_target
	var target_dist: float = 6.0
	if target != null and is_instance_valid(target):
		var delta_v: Vector3 = target.global_position - _actor.global_position
		delta_v.y = 0.0
		target_dist = delta_v.length()
		_attack_dir = delta_v.normalized() if target_dist > 0.001 else _actor.get_body_forward()
	else:
		_attack_dir = _actor.get_body_forward()

	_actor.rotate_body_toward(_attack_dir, 1.0, 20.0)

	if _is_pounce:
		_actor.pounce_cooldown_timer = pounce_cooldown
		var adaptive_speed: float = clampf(target_dist / 0.46, 11.5, maxf(pounce_forward_speed, 18.0))
		_actor.velocity = _attack_dir * adaptive_speed + Vector3(0.0, pounce_up_speed, 0.0)
		_actor.play_animation(PackedStringArray(["Hunter_Pounce", "Sword_Attack", "Punch_Cross"]), 1.0, 0.08)
	else:
		var lunge_speed: float = 4.2 if _actor.get_archetype_id() == &"hunter_brawler" else 2.6
		_actor.velocity.x = _attack_dir.x * lunge_speed
		_actor.velocity.z = _attack_dir.z * lunge_speed
		if _actor.get_archetype_id() == &"hunter_brawler":
			_actor.play_animation(PackedStringArray(["Hunter_Pounce", "Punch_Cross", "Punch_Jab"]), 1.15, 0.08)
		else:
			_actor.play_animation(PackedStringArray(["Punch_Jab", "Punch_Cross", "Walker_Shamble"]), 1.2, 0.08)

	if GameEventBus.instance != null:
		GameEventBus.instance.attack_performed.emit(
			_actor,
			&"pounce" if _is_pounce else &"melee",
			_actor.get_archetype_id()
		)
		if _actor.get_archetype_id() == &"walker_civilian" or _actor.get_archetype_id() == &"walker_hazmat":
			GameEventBus.instance.sfx_requested.emit(&"walker_groan", _actor.global_position, 0.8)


func exit() -> void:
	if _actor != null:
		_actor.deactivate_melee_hitbox()
		var cd: float = _actor.stats.attack_cooldown if _actor.stats != null else 1.1
		_actor.melee_cooldown_timer = maxf(cd * 0.55, 0.35)
	_hitbox_activated = false
	_is_pounce = false


func physics_update(delta: float) -> void:
	if _actor == null or _actor.is_dead():
		return

	_elapsed += delta
	var progress: float = clampf(_elapsed / maxf(_duration, 0.05), 0.0, 1.0)

	if not _is_pounce:
		_actor.apply_horizontal_velocity(Vector3.ZERO, 14.0, delta)
		if progress < active_window_start and _actor.perception != null:
			var tgt: Node3D = _actor.perception.current_target
			if tgt != null and is_instance_valid(tgt):
				var to_tgt: Vector3 = tgt.global_position - _actor.global_position
				to_tgt.y = 0.0
				if to_tgt.length_squared() > 0.001:
					_actor.rotate_body_toward(to_tgt.normalized(), delta, 12.0)
	else:
		# Carry momentum while airborne, brake cleanly upon touching ground.
		if _actor.is_on_floor() and _elapsed > 0.18:
			_actor.apply_horizontal_velocity(Vector3.ZERO, 24.0, delta)

	_actor.apply_gravity(delta)
	_actor.move_and_slide()

	if progress >= active_window_start and progress <= active_window_end:
		if not _hitbox_activated:
			_hitbox_activated = true
			var base_dmg: float = _actor.stats.attack_damage if _actor.stats != null else 12.0
			var final_dmg: float = base_dmg * 1.45 if _is_pounce else base_dmg
			var kb: float = 13.5 if _is_pounce else (8.5 if _actor.get_archetype_id() == &"hunter_brawler" else 4.5)
			var dmg_type: StringName = &"slash" if _actor.get_faction() == FactionComponent.FACTION_INFECTED else &"blunt"
			var ap: float = 0.35 if _is_pounce else 0.15
			_actor.activate_melee_hitbox(final_dmg, kb, dmg_type, ap)
		else:
			_actor.poll_melee_hitbox()
	elif _hitbox_activated:
		_actor.deactivate_melee_hitbox()
		_hitbox_activated = false

	if _elapsed >= _duration:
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
