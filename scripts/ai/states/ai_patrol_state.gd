class_name AiPatrolState
extends State

## Local wandering/patrol state around spawn_origin with NavigationAgent3D pathing,
## 8s AlertDirector search-investigation sweep on last_known_search_pos, and instant combat/flee transitions.

@export var arrival_distance: float = 1.25
@export var max_patrol_leg_time: float = 7.0
@export var search_sweep_radius: float = 5.0

var _actor: AiActor = null
var _waypoint: Vector3 = Vector3.ZERO
var _leg_timer: float = 0.0
var _is_searching: bool = false
var _search_center: Vector3 = Vector3.ZERO
var _search_sweep_step: int = 0


func _ready() -> void:
	_actor = _resolve_actor()


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_actor = _resolve_actor()
	if _actor == null:
		return
	_actor.deactivate_melee_hitbox()
	_leg_timer = 0.0
	_is_searching = false
	_search_sweep_step = 0

	if data.has("search_pos") and data["search_pos"] is Vector3:
		begin_search_sweep(data["search_pos"] as Vector3)
	elif _actor.has_active_search_investigation():
		begin_search_sweep(_actor.last_known_search_pos)
	elif data.has("waypoint") and data["waypoint"] is Vector3:
		_waypoint = data["waypoint"] as Vector3
		_play_patrol_clip()
	else:
		_waypoint = _pick_patrol_point()
		_play_patrol_clip()


func begin_search_sweep(world_pos: Vector3) -> void:
	_is_searching = true
	_search_center = world_pos
	_search_sweep_step = 0
	_leg_timer = 0.0
	_waypoint = _actor.get_city_nearest_nav_point(world_pos) if _actor != null else world_pos
	if _actor != null:
		_actor.play_animation(PackedStringArray(["Jog_Fwd", "Walk", "Run"]), 1.12, 0.14)


func physics_update(delta: float) -> void:
	if _actor == null or _actor.is_dead():
		return

	var perception: AiPerception = _actor.perception
	if perception != null:
		if _actor.get_faction() == FactionComponent.FACTION_CIVILIAN:
			if perception.has_threat and state_machine.has_state(&"AiFleeState"):
				state_machine.transition_to(&"AiFleeState")
				return
		elif perception.current_target != null and is_instance_valid(perception.current_target):
			_actor.clear_search_investigation()
			if state_machine.has_state(&"AiChaseState"):
				state_machine.transition_to(&"AiChaseState")
				return

	# Synchronize search-investigation state with AiActor timer.
	if _actor.has_active_search_investigation():
		if not _is_searching or _search_center.distance_squared_to(_actor.last_known_search_pos) > 1.0:
			begin_search_sweep(_actor.last_known_search_pos)
	elif _is_searching:
		_is_searching = false
		_waypoint = _pick_patrol_point()
		_leg_timer = 0.0
		_play_patrol_clip()

	_leg_timer += delta
	var to_wp: Vector3 = _waypoint - _actor.global_position
	to_wp.y = 0.0
	var dist: float = to_wp.length()

	if _is_searching:
		if dist <= arrival_distance + 0.75 or _leg_timer >= 2.4:
			_search_sweep_step += 1
			var sweep_angle: float = float(_search_sweep_step) * 2.1 + randf_range(-0.35, 0.35)
			var offset := Vector3(cos(sweep_angle) * search_sweep_radius, 0.0, sin(sweep_angle) * search_sweep_radius)
			_waypoint = _actor.get_city_nearest_nav_point(_search_center + offset)
			_leg_timer = 0.0
	elif dist <= arrival_distance or _leg_timer >= max_patrol_leg_time:
		if state_machine.has_state(&"AiIdleState"):
			state_machine.transition_to(&"AiIdleState")
		return

	var move_dir: Vector3 = _actor.get_nav_direction_to(_waypoint)
	if move_dir.length_squared() < 0.001:
		move_dir = to_wp / maxf(dist, 0.001)
	var base_move: float = _actor.stats.move_speed if _actor.stats != null else 2.5
	var base_run: float = _actor.stats.run_speed if _actor.stats != null else 5.5
	var move_speed: float = lerpf(base_move, base_run, 0.45) if _is_searching else base_move
	_actor.apply_horizontal_velocity(move_dir * move_speed, 18.0, delta)
	_actor.rotate_body_toward(move_dir, delta)
	_actor.apply_gravity(delta)
	_actor.move_and_slide()

	if _actor.is_on_wall() and not _is_searching:
		var wall_n: Vector3 = _actor.get_wall_normal()
		wall_n.y = 0.0
		if wall_n.length_squared() > 0.001:
			var deflect: Vector3 = wall_n.normalized().rotated(Vector3.UP, randf_range(-0.6, 0.6))
			_waypoint = _actor.get_city_nearest_nav_point(_actor.global_position + deflect * maxf(_actor.patrol_radius * 0.5, 4.0))
			_leg_timer = 0.0


func _pick_patrol_point() -> Vector3:
	var radius: float = maxf(_actor.patrol_radius, 3.0)
	var angle: float = randf_range(0.0, TAU)
	var r: float = randf_range(radius * 0.35, radius)
	var raw_pt: Vector3 = _actor.spawn_origin + Vector3(cos(angle) * r, 0.0, sin(angle) * r)
	return _actor.get_city_nearest_nav_point(raw_pt)


func _play_patrol_clip() -> void:
	var arch: StringName = _actor.get_archetype_id()
	if arch == &"walker_civilian" or arch == &"walker_hazmat":
		_actor.play_animation(PackedStringArray(["Walker_Shamble", "Walk"]), 1.0, 0.16)
	else:
		_actor.play_animation(PackedStringArray(["Walk", "Jog_Fwd"]), 1.0, 0.16)


func _resolve_actor() -> AiActor:
	if _actor != null:
		return _actor
	if owner is AiActor:
		return owner as AiActor
	var sm: Node = get_parent()
	if sm != null and sm.get_parent() is AiActor:
		return sm.get_parent() as AiActor
	return null
