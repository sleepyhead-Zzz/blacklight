class_name AiChaseState
extends State

## Pursuit state for Blackwatch & Infected actors.
## - Hunters open with a brief Hunter_Roar beat on first aggro and launch leaping Hunter_Pounce strikes.
## - Ranged Blackwatch soldiers close into firing range + LoS, then transition to AiRangedState.
## - Melee units close to attack_range, then transition to AiMeleeState.

@export var hunter_roar_duration: float = 0.42
@export var wall_slide_turn_angle: float = 0.85

var _actor: AiActor = null
var _roar_timer: float = 0.0


func _ready() -> void:
	_actor = _resolve_actor()


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	_actor = _resolve_actor()
	if _actor == null:
		return
	_actor.deactivate_melee_hitbox()
	_roar_timer = 0.0

	var arch: StringName = _actor.get_archetype_id()
	if arch == &"hunter_brawler" and not _actor.has_roared:
		_actor.has_roared = true
		_roar_timer = hunter_roar_duration
		_actor.play_animation(PackedStringArray(["Hunter_Roar", "Idle"]), 1.15, 0.08)
		if GameEventBus.instance != null:
			GameEventBus.instance.sfx_requested.emit(&"hunter_roar", _actor.global_position, 1.0)
	else:
		_play_chase_clip()


func physics_update(delta: float) -> void:
	if _actor == null or _actor.is_dead():
		return

	var perception: AiPerception = _actor.perception
	var target: Node3D = perception.current_target if perception != null else null
	if target == null or not is_instance_valid(target):
		_return_to_patrol()
		return
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		perception.current_target = null
		_return_to_patrol()
		return

	var to_target: Vector3 = target.global_position - _actor.global_position
	var flat_to_target := Vector3(to_target.x, 0.0, to_target.z)
	var dist: float = flat_to_target.length()
	var dir: Vector3 = flat_to_target / maxf(dist, 0.001) if dist > 0.001 else _actor.get_body_forward()

	if _roar_timer > 0.0:
		_roar_timer = maxf(_roar_timer - delta, 0.0)
		_actor.apply_horizontal_velocity(Vector3.ZERO, 24.0, delta)
		_actor.rotate_body_toward(dir, delta, 12.0)
		_actor.apply_gravity(delta)
		_actor.move_and_slide()
		if _roar_timer <= 0.0:
			_play_chase_clip()
		return

	var st: EntityStatsConfig = _actor.stats
	var has_los: bool = perception.has_line_of_sight(target)

	# 1. Hunter Leap Pounce when in leap band and cooldown ready.
	if (
		st.leap_range > 0.0
		and _actor.pounce_cooldown_timer <= 0.0
		and dist >= st.attack_range * 1.1
		and dist <= st.leap_range
		and has_los
		and state_machine.has_state(&"AiMeleeState")
	):
		state_machine.transition_to(&"AiMeleeState", {"pounce": true, "target": target})
		return

	# 2. Ranged engagement for Blackwatch soldiers.
	if st.is_ranged and dist <= st.attack_range * 0.92 and has_los and state_machine.has_state(&"AiRangedState"):
		state_machine.transition_to(&"AiRangedState")
		return

	# 3. Melee strike when within reach.
	if not st.is_ranged and dist <= st.attack_range and _actor.melee_cooldown_timer <= 0.0 and state_machine.has_state(&"AiMeleeState"):
		state_machine.transition_to(&"AiMeleeState", {"pounce": false, "target": target})
		return

	# 4. Pursue target at run_speed.
	var chase_dir: Vector3 = dir
	_actor.apply_horizontal_velocity(chase_dir * st.run_speed, 26.0, delta)
	_actor.rotate_body_toward(chase_dir, delta)
	_actor.apply_gravity(delta)
	_actor.move_and_slide()

	if _actor.is_on_wall():
		var wn: Vector3 = _actor.get_wall_normal()
		wn.y = 0.0
		if wn.length_squared() > 0.001:
			var slide_dir: Vector3 = chase_dir.slide(wn.normalized())
			if slide_dir.length_squared() > 0.01:
				_actor.velocity.x = slide_dir.normalized().x * st.run_speed
				_actor.velocity.z = slide_dir.normalized().z * st.run_speed


func _return_to_patrol() -> void:
	if state_machine.has_state(&"AiPatrolState"):
		state_machine.transition_to(&"AiPatrolState")
	elif state_machine.has_state(&"AiIdleState"):
		state_machine.transition_to(&"AiIdleState")


func _play_chase_clip() -> void:
	var arch: StringName = _actor.get_archetype_id()
	if arch == &"walker_civilian" or arch == &"walker_hazmat":
		_actor.play_animation(PackedStringArray(["Walker_Shamble", "Jog_Fwd", "Run"]), 1.55, 0.12)
	else:
		_actor.play_animation(PackedStringArray(["Sprint", "Run", "Jog_Fwd", "Walk"]), 1.15, 0.12)


func _resolve_actor() -> AiActor:
	if _actor != null:
		return _actor
	if owner is AiActor:
		return owner as AiActor
	var sm: Node = get_parent()
	if sm != null and sm.get_parent() is AiActor:
		return sm.get_parent() as AiActor
	return null
