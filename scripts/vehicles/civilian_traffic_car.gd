class_name CivilianTrafficCar
extends VehicleBase

## NYC civilian street traffic vehicle (nyc_taxi, nyc_sedan, nyc_suv, nyc_van, nypd_cruiser).
## Cruises along road lane splines/waypoints with Wheel_* rotation and forward obstacle yielding.
## Joins "throwable" & "damageable" on Layer 6 so Alex Mercer can smash, grab, carry, and hurl it!

const VALID_VARIANTS: PackedStringArray = [
	"nyc_taxi",
	"nyc_sedan",
	"nyc_suv",
	"nyc_van",
	"nypd_cruiser",
]

@export_group("Traffic & Variant")
@export var variant_name: String = "nyc_taxi"
@export var traffic_enabled: bool = true
@export var cruise_speed: float = 12.0
@export var acceleration: float = 14.0
@export var braking_deceleration: float = 26.0
@export var turn_speed: float = 3.2
@export var wheel_radius: float = 0.34
@export var yield_distance: float = 7.5
@export var lane_waypoints: Array[Vector3] = []
@export var lane_wrap_min_z: float = -150.0
@export var lane_wrap_max_z: float = 135.0
@export var gravity: float = 24.0

@export_group("Throwable Impact")
@export var throw_impact_damage: float = 95.0
@export var throw_impact_radius: float = 4.2
@export var throw_impact_knockback: float = 18.0
@export var throw_self_damage: float = 55.0

var _is_driving: bool = true
var _is_yielding: bool = false
var _current_speed: float = 0.0
var _wheel_spin_rad: float = 0.0
var _waypoint_index: int = 0
var _grab_holder: Node3D = null
var _grab_local_offset: Vector3 = Vector3(0.0, 2.35, -1.25)
var _is_thrown: bool = false
var _thrown_by: Node = null
var _saved_layer: int = 32
var _saved_mask: int = 1


func _ready() -> void:
	is_hijackable = false
	faction = &"civilian"
	collision_layer = 32 # Layer 6: Throwable
	collision_mask = 1   # Layer 1: World
	_saved_layer = collision_layer
	_saved_mask = collision_mask
	super._ready()
	add_to_group("throwable")
	add_to_group("traffic_car")
	_is_driving = traffic_enabled
	if variant_name != "nyc_taxi" and variant_name in VALID_VARIANTS:
		set_variant(variant_name)


func set_variant(new_variant: String) -> bool:
	if not (new_variant in VALID_VARIANTS):
		return false
	variant_name = new_variant
	var rel: String = "vehicles/%s.glb" % new_variant
	var loaded: Node3D = DropinAssetLoader.load_remodeled_scene(rel, -1.0)
	if loaded == null:
		return false
	if _model_root == null:
		_model_root = Node3D.new()
		_model_root.name = "ModelRoot"
		add_child(_model_root)
	for child: Node in _model_root.get_children():
		_model_root.remove_child(child)
		child.queue_free()
	_model_root.add_child(loaded)
	_cache_articulated_nodes()
	return true


func _physics_process(delta: float) -> void:
	if _grab_holder != null:
		if not is_instance_valid(_grab_holder):
			release_grab()
			return
		global_transform = _grab_holder.global_transform * Transform3D(Basis.IDENTITY, _grab_local_offset)
		velocity = Vector3.ZERO
		return

	if _is_thrown:
		_step_thrown_flight(delta)
		return

	if _is_dead or not _is_driving or not traffic_enabled:
		_step_stopped_settle(delta)
		return

	_step_traffic_cruise(delta)


func _step_traffic_cruise(delta: float) -> void:
	_is_yielding = _has_obstacle_ahead()
	var target_speed: float = 0.0 if _is_yielding else cruise_speed
	var rate: float = braking_deceleration if _is_yielding else acceleration
	_current_speed = move_toward(_current_speed, target_speed, rate * delta)

	var forward_dir: Vector3 = -global_transform.basis.z
	forward_dir.y = 0.0
	forward_dir = forward_dir.normalized() if forward_dir.length_squared() > 0.0001 else Vector3.FORWARD

	if not lane_waypoints.is_empty():
		var target_wp: Vector3 = lane_waypoints[_waypoint_index % lane_waypoints.size()]
		var to_wp: Vector3 = target_wp - global_position
		to_wp.y = 0.0
		if to_wp.length() < 3.0:
			_waypoint_index = (_waypoint_index + 1) % lane_waypoints.size()
			target_wp = lane_waypoints[_waypoint_index]
			to_wp = target_wp - global_position
			to_wp.y = 0.0
		if to_wp.length_squared() > 0.04:
			var desired_dir: Vector3 = to_wp.normalized()
			var desired_yaw: float = atan2(-desired_dir.x, -desired_dir.z)
			rotation.y = lerp_angle(rotation.y, desired_yaw, clampf(turn_speed * delta, 0.0, 1.0))
			forward_dir = -global_transform.basis.z
			forward_dir.y = 0.0
			forward_dir = forward_dir.normalized()
	else:
		# Straight avenue cruise with seamless wraparound inside Manhattan corridor.
		if forward_dir.z < -0.5 and global_position.z < lane_wrap_min_z:
			global_position.z = lane_wrap_max_z
		elif forward_dir.z > 0.5 and global_position.z > lane_wrap_max_z:
			global_position.z = lane_wrap_min_z

	velocity.x = forward_dir.x * _current_speed
	velocity.z = forward_dir.z * _current_speed
	if not is_on_floor():
		velocity.y = maxf(velocity.y - gravity * delta, -35.0)
	elif velocity.y < 0.0:
		velocity.y = 0.0

	move_and_slide()
	_spin_wheels(delta)


func _step_stopped_settle(delta: float) -> void:
	_current_speed = move_toward(_current_speed, 0.0, braking_deceleration * delta)
	velocity.x = move_toward(velocity.x, 0.0, braking_deceleration * delta)
	velocity.z = move_toward(velocity.z, 0.0, braking_deceleration * delta)
	if not is_on_floor():
		velocity.y = maxf(velocity.y - gravity * delta, -40.0)
	elif velocity.y < 0.0:
		velocity.y = 0.0
	move_and_slide()
	if absf(_current_speed) > 0.05:
		_spin_wheels(delta)


func _step_thrown_flight(delta: float) -> void:
	velocity.y = maxf(velocity.y - gravity * delta, -48.0)
	var pre_speed: float = velocity.length()
	var prev_pos: Vector3 = global_position
	move_and_slide()

	# Check Layer 3 Enemy impact along flight path or collision with World.
	var hit_enemy: Node3D = _find_impacted_enemy(prev_pos, global_position)
	var hit_world: bool = get_slide_collision_count() > 0 or is_on_floor() or is_on_wall()
	if hit_enemy != null or (hit_world and pre_speed > 6.0):
		_resolve_throw_impact(global_position, pre_speed, hit_enemy)


func _find_impacted_enemy(from_pos: Vector3, to_pos: Vector3) -> Node3D:
	var tree := get_tree()
	if tree == null:
		return null
	var hit_radius: float = 2.6
	for n: Node in tree.get_nodes_in_group("damageable"):
		if n == null or not is_instance_valid(n) or n == self or n == _thrown_by:
			continue
		if not (n is Node3D):
			continue
		var c3d: Node3D = n as Node3D
		if c3d.global_position.distance_to(to_pos) <= hit_radius or c3d.global_position.distance_to(from_pos) <= hit_radius:
			return c3d
	return null


func _resolve_throw_impact(impact_pos: Vector3, impact_speed: float, direct_enemy: Node3D) -> void:
	_is_thrown = false
	var thrower: Node = _thrown_by
	_thrown_by = null

	var speed_scale: float = clampf(impact_speed / 22.0, 0.5, 1.8)
	var tree := get_tree()
	if tree != null:
		var hit_ids: Dictionary = {}
		if direct_enemy != null and direct_enemy.has_method("apply_damage"):
			var direct_dmg: DamageInfo = DamageInfo.create(
				throw_impact_damage * speed_scale,
				thrower if thrower != null else self,
				&"player",
				impact_pos,
				(velocity.normalized() + Vector3.UP * 0.4).normalized() * throw_impact_knockback,
				&"blunt",
				0.55,
				0.05
			)
			direct_enemy.call("apply_damage", direct_dmg)
			hit_ids[direct_enemy.get_instance_id()] = true

		for candidate: Node in tree.get_nodes_in_group("damageable"):
			if candidate == null or not is_instance_valid(candidate) or candidate == self or candidate == thrower:
				continue
			if hit_ids.has(candidate.get_instance_id()):
				continue
			if not (candidate is Node3D) or not candidate.has_method("apply_damage"):
				continue
			var c3d: Node3D = candidate as Node3D
			var dist: float = c3d.global_position.distance_to(impact_pos)
			if dist <= throw_impact_radius:
				var falloff: float = clampf(1.0 - dist / maxf(throw_impact_radius, 0.1), 0.3, 1.0)
				var dir: Vector3 = (c3d.global_position - impact_pos).normalized() if dist > 0.05 else Vector3.UP
				var dmg: DamageInfo = DamageInfo.create(
					throw_impact_damage * speed_scale * falloff,
					thrower if thrower != null else self,
					&"player",
					impact_pos,
					(dir + Vector3.UP * 0.45).normalized() * throw_impact_knockback * falloff,
					&"blunt",
					0.50,
					0.04
				)
				candidate.call("apply_damage", dmg)

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"car_crash_impact", impact_pos, 0.95)
		GameEventBus.instance.camera_shake_requested.emit(0.35)

	velocity *= 0.2
	apply_damage(DamageInfo.create(throw_self_damage * speed_scale, thrower, &"player", impact_pos, Vector3.ZERO, &"blunt"))


func _has_obstacle_ahead() -> bool:
	var world := get_world_3d()
	if world == null or world.direct_space_state == null:
		return false
	var fwd: Vector3 = -global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD
	var start: Vector3 = global_position + Vector3(0.0, 0.85, 0.0) + fwd * 2.55
	var end: Vector3 = start + fwd * yield_distance
	# Detect World(1), Player(2), Enemy/Military Vehicles(4), and other Throwable cars(32).
	var query := PhysicsRayQueryParameters3D.create(start, end, 1 | 2 | 4 | 32, [get_rid()])
	var hit: Dictionary = world.direct_space_state.intersect_ray(query)
	return not hit.is_empty()


func _spin_wheels(delta: float) -> void:
	if _wheels.is_empty():
		return
	var r: float = maxf(wheel_radius, 0.12)
	_wheel_spin_rad = wrapf(_wheel_spin_rad - (_current_speed * delta) / r, -TAU, TAU)
	for wheel: Node3D in _wheels:
		if is_instance_valid(wheel):
			wheel.rotation.x = _wheel_spin_rad


func _on_damaged(info: DamageInfo, _final_damage: float) -> void:
	_is_driving = false
	if info.knockback_impulse.length_squared() > 0.01:
		velocity += info.knockback_impulse * 0.35


# --- Frozen Duck-Typed Throwable Interface (Matches Track 2B GrabState) ---

func can_be_grabbed() -> bool:
	return not _is_dead and _grab_holder == null


func grab(holder: Node3D) -> void:
	if not can_be_grabbed() or holder == null:
		return
	_is_driving = false
	_is_thrown = false
	_grab_holder = holder
	_saved_layer = collision_layer
	_saved_mask = collision_mask
	collision_layer = 0
	collision_mask = 0
	velocity = Vector3.ZERO
	if GameEventBus.instance != null:
		GameEventBus.instance.object_grabbed.emit(holder, self)


func release_grab() -> void:
	if _grab_holder == null:
		return
	_grab_holder = null
	collision_layer = _saved_layer
	collision_mask = _saved_mask


func throw_with_velocity(launch_vel: Vector3) -> void:
	var prev_holder: Node = _grab_holder
	_grab_holder = null
	collision_layer = _saved_layer
	collision_mask = _saved_mask
	_is_driving = false
	_is_thrown = true
	_thrown_by = prev_holder
	velocity = launch_vel
	if GameEventBus.instance != null:
		GameEventBus.instance.object_thrown.emit(prev_holder, self, launch_vel)
		GameEventBus.instance.sfx_requested.emit(&"throw_whoosh", global_position, 0.9)


func is_yielding() -> bool:
	return _is_yielding


func is_grabbed() -> bool:
	return _grab_holder != null


func is_thrown_in_flight() -> bool:
	return _is_thrown
