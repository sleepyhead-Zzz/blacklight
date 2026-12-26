class_name AiChaseState
extends State

## Pursuit state for Aegis Division & Infected actors.
## - Steers cleanly around building corners via AiActor.get_nav_direction_to().
## - Hunters open with a brief Hunter_Roar beat on first aggro, launch leaping Hunter_Pounce strikes,
##   and approach vertical Layer-1 facades to enter AiWallClimbState when targets are >= 3.5m higher.
## - Ranged Aegis soldiers close into firing range + LoS, then transition to AiRangedState.
## - Military units losing LoS transition into an 8s search sweep on last_known_search_pos.

@export var hunter_roar_duration: float = 0.42
@export var wall_slide_turn_angle: float = 0.85
@export var wall_climb_height_threshold: float = 3.5
@export var wall_climb_trigger_distance: float = 2.2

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
		_trigger_lost_target_search(perception)
		_return_to_patrol()
		return
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		perception.current_target = null
		_return_to_patrol()
		return

	var to_target: Vector3 = target.global_position - _actor.global_position
	var height_diff: float = to_target.y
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
	var is_hunter: bool = (_actor.get_archetype_id() == &"hunter_brawler")

	# 0. Wall-Climbing Hunter pursuit when target is >= 3.5m higher (e.g. rooftop/wall).
	var wall_approach_dir: Vector3 = Vector3.ZERO
	if is_hunter and height_diff >= wall_climb_height_threshold and state_machine.has_state(&"AiWallClimbState"):
		var wall_hit: Dictionary = _probe_vertical_wall_toward(dir, 36.0)
		if not wall_hit.is_empty():
			var hit_pos: Vector3 = wall_hit.get("position", _actor.global_position) as Vector3
			var hit_n: Vector3 = wall_hit.get("normal", -dir) as Vector3
			var flat_hit_dist: float = Vector2(hit_pos.x - _actor.global_position.x, hit_pos.z - _actor.global_position.z).length()
			if flat_hit_dist <= wall_climb_trigger_distance or _actor.is_on_wall():
				state_machine.transition_to(&"AiWallClimbState", {
					"target": target,
					"wall_normal": hit_n,
					"wall_point": hit_pos,
					"target_height": target.global_position.y,
				})
				return
			# Rush straight toward the climbable wall face instead of detouring around the block.
			var to_wall := Vector3(hit_pos.x - _actor.global_position.x, 0.0, hit_pos.z - _actor.global_position.z)
			if to_wall.length_squared() > 0.001:
				wall_approach_dir = to_wall.normalized()
		elif _actor.is_on_wall():
			var wn_touch: Vector3 = _actor.get_wall_normal()
			if absf(wn_touch.y) < 0.35:
				state_machine.transition_to(&"AiWallClimbState", {
					"target": target,
					"wall_normal": wn_touch,
					"target_height": target.global_position.y,
				})
				return

	# 1. Hunter Leap Pounce when in leap band (and target is not perched high above on a rooftop) and cooldown ready.
	if (
		st.leap_range > 0.0
		and height_diff < wall_climb_height_threshold
		and _actor.pounce_cooldown_timer <= 0.0
		and dist >= st.attack_range * 1.1
		and dist <= st.leap_range
		and has_los
		and state_machine.has_state(&"AiMeleeState")
	):
		state_machine.transition_to(&"AiMeleeState", {"pounce": true, "target": target})
		return

	# 2. Ranged engagement for Aegis soldiers.
	if st.is_ranged and dist <= st.attack_range * 0.92 and has_los and state_machine.has_state(&"AiRangedState"):
		state_machine.transition_to(&"AiRangedState")
		return

	# 3. Melee strike when within reach (and close vertically).
	if not st.is_ranged and dist <= st.attack_range and absf(height_diff) < 2.6 and _actor.melee_cooldown_timer <= 0.0 and state_machine.has_state(&"AiMeleeState"):
		state_machine.transition_to(&"AiMeleeState", {"pounce": false, "target": target})
		return

	# 4. Pursue target at run_speed via NavigationAgent3D (or direct wall approach for climbing Hunter).
	var chase_dir: Vector3 = wall_approach_dir
	if chase_dir.length_squared() < 0.001:
		chase_dir = _actor.get_nav_direction_to(target.global_position)
	if chase_dir.length_squared() < 0.001:
		chase_dir = dir

	_actor.apply_horizontal_velocity(chase_dir * st.run_speed, 26.0, delta)
	_actor.rotate_body_toward(chase_dir, delta)
	_actor.apply_gravity(delta)
	_actor.move_and_slide()

	if _actor.is_on_wall():
		var wn: Vector3 = _actor.get_wall_normal()
		wn.y = 0.0
		if wn.length_squared() > 0.001:
			if is_hunter and height_diff >= wall_climb_height_threshold and state_machine.has_state(&"AiWallClimbState"):
				state_machine.transition_to(&"AiWallClimbState", {
					"target": target,
					"wall_normal": wn.normalized(),
					"target_height": target.global_position.y,
				})
				return
			var slide_dir: Vector3 = chase_dir.slide(wn.normalized())
			if slide_dir.length_squared() > 0.01:
				_actor.velocity.x = slide_dir.normalized().x * st.run_speed
				_actor.velocity.z = slide_dir.normalized().z * st.run_speed


func _probe_vertical_wall_toward(flat_dir: Vector3, max_dist: float) -> Dictionary:
	var world: World3D = _actor.get_world_3d()
	if world == null or world.direct_space_state == null or flat_dir.length_squared() < 0.001:
		return {}
	var origin: Vector3 = _actor.global_position + Vector3(0.0, 1.2, 0.0)
	var query := PhysicsRayQueryParameters3D.create(origin, origin + flat_dir.normalized() * max_dist, 1)
	query.exclude = [_actor.get_rid()]
	var hit: Dictionary = world.direct_space_state.intersect_ray(query)
	if hit.is_empty():
		return {}
	var hit_n: Vector3 = hit.get("normal", Vector3.ZERO) as Vector3
	if absf(hit_n.y) >= 0.35:
		return {}
	return hit


func _trigger_lost_target_search(perception: AiPerception) -> void:
	if _actor == null or perception == null:
		return
	if _actor.get_faction() != FactionComponent.FACTION_AEGIS:
		return
	if _actor.has_active_search_investigation():
		return
	if perception.last_seen_target_pos != Vector3.ZERO:
		_actor.set_search_investigation(perception.last_seen_target_pos, 8.0)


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
