class_name AiWallClimbState
extends State

## Vertical facade-climbing & rooftop-mantling pursuit state for hunter_brawler.
## Climbs Layer-1 building walls at ~12 m/s until feet clear the roof edge,
## vaults onto the rooftop, and hands back off to AiChaseState.

const PHASE_CLIMBING: int = 0
const PHASE_MANTLING: int = 1

@export var climb_speed: float = 12.0
@export var wall_stick_speed: float = 4.5
@export var lateral_track_speed: float = 3.2
@export var mantle_forward_speed: float = 7.8
@export var mantle_up_boost: float = 3.8
@export var mantle_duration: float = 0.45
@export var max_climb_duration: float = 10.0
@export var wall_probe_distance: float = 2.2

var _actor: AiActor = null
var _target: Node3D = null
var _wall_normal: Vector3 = Vector3.BACK
var _target_height: float = 12.0
var _phase: int = PHASE_CLIMBING
var _elapsed: float = 0.0
var _mantle_timer: float = 0.0


func _ready() -> void:
	_actor = _resolve_actor()


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_actor = _resolve_actor()
	if _actor == null:
		return
	_actor.deactivate_melee_hitbox()
	_phase = PHASE_CLIMBING
	_elapsed = 0.0
	_mantle_timer = 0.0

	var passed_target: Variant = data.get("target", null)
	if passed_target is Node3D and is_instance_valid(passed_target):
		_target = passed_target as Node3D
	elif _actor.perception != null:
		_target = _actor.perception.current_target
	else:
		_target = null

	var passed_normal: Variant = data.get("wall_normal", Vector3.ZERO)
	if passed_normal is Vector3:
		var wn: Vector3 = passed_normal as Vector3
		wn.y = 0.0
		if wn.length_squared() > 0.001:
			_wall_normal = wn.normalized()
		else:
			_wall_normal = _detect_initial_wall_normal()
	else:
		_wall_normal = _detect_initial_wall_normal()

	if data.has("target_height"):
		_target_height = float(data["target_height"])
	elif _target != null and is_instance_valid(_target):
		_target_height = _target.global_position.y
	else:
		_target_height = _actor.global_position.y + 8.0

	_actor.rotate_body_toward(-_wall_normal, 1.0, 24.0)
	if _actor.model_slot != null:
		_actor.model_slot.rotation = Vector3(-0.32, PI, 0.0)
	_actor.play_animation(PackedStringArray(["WallRun", "Sprint", "Run", "Hunter_Pounce"]), 1.35, 0.08)


func exit() -> void:
	if _actor != null and _actor.model_slot != null:
		_actor.model_slot.rotation = Vector3(0.0, PI, 0.0)
	_phase = PHASE_CLIMBING
	_elapsed = 0.0
	_mantle_timer = 0.0
	_target = null


func physics_update(delta: float) -> void:
	if _actor == null or _actor.is_dead():
		return

	_elapsed += delta
	if _actor.perception != null and _actor.perception.current_target != null and is_instance_valid(_actor.perception.current_target):
		_target = _actor.perception.current_target
	if _target != null and is_instance_valid(_target):
		_target_height = _target.global_position.y

	if _phase == PHASE_MANTLING:
		_update_mantle(delta)
		return

	if _elapsed >= max_climb_duration:
		_finish_to_chase_or_patrol()
		return

	var into_wall: Vector3 = -_wall_normal
	var low_hit: Dictionary = _probe_wall(_actor.global_position + Vector3(0.0, 0.28, 0.0), into_wall)
	var high_hit: Dictionary = _probe_wall(_actor.global_position + Vector3(0.0, 2.05, 0.0), into_wall)

	if not low_hit.is_empty():
		var hit_n: Vector3 = low_hit.get("normal", _wall_normal) as Vector3
		if absf(hit_n.y) < 0.35:
			hit_n.y = 0.0
			if hit_n.length_squared() > 0.001:
				_wall_normal = hit_n.normalized()
				into_wall = -_wall_normal

	# Feet reached the roof edge (low probe cleared top of wall) -> mantle cleanly onto rooftop!
	if low_hit.is_empty():
		if _elapsed > 0.12 or not high_hit.is_empty() or _actor.global_position.y >= _target_height - 1.6:
			_begin_mantle()
			return
		# Lost wall immediately after entering without climbing.
		_finish_to_chase_or_patrol()
		return

	# Lateral slide along facade tangent to track moving rooftop prey.
	var lateral_vel: Vector3 = Vector3.ZERO
	if _target != null and is_instance_valid(_target):
		var tangent: Vector3 = _wall_normal.cross(Vector3.UP)
		if tangent.length_squared() > 0.001:
			tangent = tangent.normalized()
			var to_target_flat: Vector3 = _target.global_position - _actor.global_position
			to_target_flat.y = 0.0
			var proj: float = clampf(to_target_flat.dot(tangent), -lateral_track_speed, lateral_track_speed)
			lateral_vel = tangent * proj

	_actor.velocity = into_wall * wall_stick_speed + lateral_vel + Vector3(0.0, climb_speed, 0.0)
	_actor.rotate_body_toward(into_wall, delta, 16.0)
	_actor.move_and_slide()

	if _actor.is_on_ceiling():
		_actor.velocity = _wall_normal * 3.5 + Vector3(0.0, -2.0, 0.0)
		_finish_to_chase_or_patrol()


func _begin_mantle() -> void:
	_phase = PHASE_MANTLING
	_mantle_timer = 0.0
	var into_wall: Vector3 = -_wall_normal
	_actor.velocity = into_wall * mantle_forward_speed + Vector3(0.0, mantle_up_boost, 0.0)
	if _actor.model_slot != null:
		_actor.model_slot.rotation = Vector3(0.0, PI, 0.0)
	_actor.play_animation(PackedStringArray(["Hunter_Pounce", "Sprint", "Run"]), 1.2, 0.06)


func _update_mantle(delta: float) -> void:
	_mantle_timer += delta
	var into_wall: Vector3 = -_wall_normal
	if _mantle_timer < 0.16:
		_actor.velocity.x = into_wall.x * mantle_forward_speed
		_actor.velocity.z = into_wall.z * mantle_forward_speed
		_actor.velocity.y = maxf(_actor.velocity.y, 2.4)
	else:
		_actor.apply_horizontal_velocity(into_wall * (mantle_forward_speed * 0.65), 24.0, delta)
		_actor.apply_gravity(delta)
	_actor.rotate_body_toward(into_wall, delta, 14.0)
	_actor.move_and_slide()

	if (_mantle_timer >= 0.14 and _actor.is_on_floor()) or _mantle_timer >= mantle_duration:
		_finish_to_chase_or_patrol()


func _probe_wall(origin: Vector3, dir: Vector3) -> Dictionary:
	var world: World3D = _actor.get_world_3d()
	if world == null or world.direct_space_state == null:
		return {}
	var flat_dir := Vector3(dir.x, 0.0, dir.z)
	if flat_dir.length_squared() < 0.0001:
		return {}
	flat_dir = flat_dir.normalized()
	var query := PhysicsRayQueryParameters3D.create(origin, origin + flat_dir * wall_probe_distance, 1)
	query.exclude = [_actor.get_rid()]
	return world.direct_space_state.intersect_ray(query)


func _detect_initial_wall_normal() -> Vector3:
	if _actor.is_on_wall():
		var wn: Vector3 = _actor.get_wall_normal()
		wn.y = 0.0
		if wn.length_squared() > 0.001:
			return wn.normalized()
	var probe_dir: Vector3 = _actor.get_body_forward()
	if _target != null and is_instance_valid(_target):
		var flat: Vector3 = _target.global_position - _actor.global_position
		flat.y = 0.0
		if flat.length_squared() > 0.001:
			probe_dir = flat.normalized()
	var hit: Dictionary = _probe_wall(_actor.global_position + Vector3(0.0, 1.1, 0.0), probe_dir)
	if not hit.is_empty():
		var hn: Vector3 = hit.get("normal", -probe_dir) as Vector3
		hn.y = 0.0
		if hn.length_squared() > 0.001:
			return hn.normalized()
	return -probe_dir


func _finish_to_chase_or_patrol() -> void:
	if _actor != null and _actor.perception != null and _actor.perception.current_target != null and is_instance_valid(_actor.perception.current_target):
		if state_machine.has_state(&"AiChaseState"):
			state_machine.transition_to(&"AiChaseState")
			return
	if state_machine.has_state(&"AiPatrolState"):
		state_machine.transition_to(&"AiPatrolState")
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
