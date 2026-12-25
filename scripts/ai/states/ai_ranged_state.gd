class_name AiRangedState
extends State

## Ballistic combat state for Blackwatch Troopers, Heavies, and Commanders.
## Fires Layer 5 AiProjectile bursts toward hostile targets (Infected or compromised Player)
## with line-of-sight checks and close-range bash fallback.

@export var burst_interval: float = 0.11
@export var close_bash_range: float = 1.9

var _actor: AiActor = null
var _burst_remaining: int = 0
var _burst_shot_timer: float = 0.0
var _aim_lead_timer: float = 0.0


func _ready() -> void:
	_actor = _resolve_actor()


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	_actor = _resolve_actor()
	if _actor == null:
		return
	_actor.deactivate_melee_hitbox()
	_burst_remaining = 0
	_burst_shot_timer = 0.0
	_aim_lead_timer = 0.12
	_actor.play_animation(PackedStringArray(["Pistol_Aim_Neutral", "Pistol_Idle", "Idle"]), 1.0, 0.10)


func physics_update(delta: float) -> void:
	if _actor == null or _actor.is_dead():
		return

	var perception: AiPerception = _actor.perception
	var target: Node3D = perception.current_target if perception != null else null
	if target == null or not is_instance_valid(target):
		_exit_to_idle_or_patrol()
		return
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		perception.current_target = null
		_exit_to_idle_or_patrol()
		return

	var st: EntityStatsConfig = _actor.stats
	var to_target: Vector3 = target.global_position - _actor.global_position
	var flat := Vector3(to_target.x, 0.0, to_target.z)
	var dist: float = flat.length()
	var dir: Vector3 = flat / maxf(dist, 0.001) if dist > 0.001 else _actor.get_body_forward()

	_actor.rotate_body_toward(dir, delta, 12.0)

	# Close-quarters bash if enemy rushes directly into muzzle.
	if dist <= close_bash_range and _actor.melee_cooldown_timer <= 0.0 and state_machine.has_state(&"AiMeleeState"):
		state_machine.transition_to(&"AiMeleeState", {"pounce": false, "target": target})
		return

	# Re-enter Chase if target moves outside range or breaks line of sight.
	var has_los: bool = perception.has_line_of_sight(target)
	if (dist > st.attack_range * 1.15 or not has_los) and _burst_remaining <= 0:
		if state_machine.has_state(&"AiChaseState"):
			state_machine.transition_to(&"AiChaseState")
		return

	# Subtle tactical backpedal when target gets uncomfortably close (< 5m).
	var move_vel: Vector3 = Vector3.ZERO
	if dist < 5.0:
		move_vel = -dir * (st.move_speed * 0.75)
	_actor.apply_horizontal_velocity(move_vel, 22.0, delta)
	_actor.apply_gravity(delta)
	_actor.move_and_slide()

	if _aim_lead_timer > 0.0:
		_aim_lead_timer = maxf(_aim_lead_timer - delta, 0.0)
		return

	if _burst_remaining > 0:
		_burst_shot_timer -= delta
		if _burst_shot_timer <= 0.0:
			_fire_round(target)
			_burst_remaining -= 1
			_burst_shot_timer = burst_interval
			if _burst_remaining <= 0:
				_actor.ranged_cooldown_timer = maxf(st.attack_cooldown, 0.4)
				_actor.play_animation(PackedStringArray(["Pistol_Aim_Neutral", "Pistol_Idle", "Idle"]), 1.0, 0.12)
	elif _actor.ranged_cooldown_timer <= 0.0:
		_start_burst(target)


func _start_burst(target: Node3D) -> void:
	var arch: StringName = _actor.get_archetype_id()
	_burst_remaining = 5 if arch == &"blackwatch_heavy" else 3
	_burst_shot_timer = 0.0
	_actor.play_animation(PackedStringArray(["Pistol_Shoot", "Pistol_Aim_Neutral"]), 1.15, 0.06)
	if GameEventBus.instance != null:
		GameEventBus.instance.attack_performed.emit(_actor, &"ranged", arch)
		GameEventBus.instance.sfx_requested.emit(&"rifle_burst", _actor.get_muzzle_position(), 0.9)
	_fire_round(target)
	_burst_remaining -= 1
	_burst_shot_timer = burst_interval


func _fire_round(target: Node3D) -> void:
	if target == null or not is_instance_valid(target):
		return
	var aim_pos: Vector3 = target.global_position + Vector3(0.0, 1.05, 0.0)
	if target is CharacterBody3D:
		var dist: float = _actor.global_position.distance_to(target.global_position)
		var proj_speed: float = maxf(_actor.stats.projectile_speed, 10.0)
		var lead_t: float = clampf(dist / proj_speed, 0.0, 0.35)
		var target_vel: Vector3 = (target as CharacterBody3D).velocity
		aim_pos += Vector3(target_vel.x, 0.0, target_vel.z) * (lead_t * 0.85)
	var spread: float = 0.008 if _actor.is_commander else (0.018 if _actor.get_archetype_id() == &"blackwatch_heavy" else 0.012)
	_actor.fire_projectile_toward(aim_pos, spread)


func _exit_to_idle_or_patrol() -> void:
	if state_machine.has_state(&"AiIdleState"):
		state_machine.transition_to(&"AiIdleState")
	elif state_machine.has_state(&"AiPatrolState"):
		state_machine.transition_to(&"AiPatrolState")


func _resolve_actor() -> AiActor:
	if _actor != null:
		return _actor
	if owner is AiActor:
		return owner as AiActor
	var sm: Node = get_parent()
	if sm != null and sm.get_parent() is AiActor:
		return sm.get_parent() as AiActor
	return null
