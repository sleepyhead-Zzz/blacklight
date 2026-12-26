class_name CivilianTrafficCar
extends VehicleBase

## NYC civilian street traffic vehicle (nyc_taxi, nyc_sedan, nyc_suv, nyc_van, nypd_cruiser).
## Cruises along road lane splines/waypoints with Wheel_* rotation and forward obstacle yielding.
## Joins "throwable" & "damageable" on Layer 6 so Subject Zero can smash, grab, carry, and hurl it,
## AND supports apply_explosion_impulse() so tank shells, missiles, and blasts launch & tumble it!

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

@export_group("Explosion Launch Physics")
@export var explosion_mass: float = 1.0
@export var explosion_min_up_speed: float = 7.0
@export var explosion_max_launch_speed: float = 34.0
@export var explosion_bounce_restitution: float = 0.34
@export var explosion_impact_damage_scale: float = 2.4
@export var explosion_max_bounces: int = 2

var _is_driving: bool = true
var _is_yielding: bool = false
var _current_speed: float = 0.0
var _wheel_spin_rad: float = 0.0
var _waypoint_index: int = 0
var _grab_holder: Node3D = null
var _grab_owner: Node = null
var _grab_local_offset: Vector3 = Vector3(0.0, 2.35, -1.25)
var _is_thrown: bool = false
var _thrown_by: Node = null
var _saved_layer: int = 32
var _saved_mask: int = 1

var _is_blast_launched: bool = false
var _blast_angular_vel: Vector3 = Vector3.ZERO
var _blast_bounce_count: int = 0
var _blast_air_time: float = 0.0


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


func set_lane_waypoints(waypoints: Array[Vector3], p_cruise_speed: float = 12.0) -> void:
	var copied: Array[Vector3] = []
	for pt: Vector3 in waypoints:
		copied.append(pt)
	lane_waypoints = copied
	cruise_speed = maxf(p_cruise_speed, 0.5)
	_waypoint_index = 0
	if lane_waypoints.size() >= 2:
		if is_inside_tree():
			var lane_vec: Vector3 = lane_waypoints[1] - lane_waypoints[0]
			lane_vec.y = 0.0
			var from_start: Vector3 = global_position - lane_waypoints[0]
			from_start.y = 0.0
			if lane_vec.length_squared() > 0.01 and from_start.dot(lane_vec) >= -0.5:
				_waypoint_index = 1
		else:
			_waypoint_index = 1
	traffic_enabled = true
	if not _is_dead and _grab_holder == null and not _is_thrown and not _is_blast_launched:
		_is_driving = true


func set_lane_config(start_pt: Vector3, end_pt: Vector3, p_cruise_speed: float = 12.0) -> void:
	var lane_pts: Array[Vector3] = [start_pt, end_pt]
	set_lane_waypoints(lane_pts, p_cruise_speed)


func _physics_process(delta: float) -> void:
	_tick_vehicle_lifecycle(delta)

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

	if _is_blast_launched:
		_step_blast_launch(delta)
		return

	if _is_dead or not _is_driving or not traffic_enabled:
		_step_stopped_settle(delta)
		return

	_step_traffic_cruise(delta)


func apply_explosion_impulse(impulse: Vector3, blast_damage: float = 0.0) -> void:
	if _grab_holder != null:
		release_grab()
	_is_driving = false
	_is_yielding = false
	_is_thrown = false
	_current_speed = 0.0

	var launch_vel: Vector3 = impulse / maxf(explosion_mass, 0.1)
	if launch_vel.length_squared() > 0.04:
		launch_vel.y = maxf(launch_vel.y, explosion_min_up_speed)
	else:
		launch_vel = Vector3(0.0, explosion_min_up_speed, 0.0)

	if _is_blast_launched:
		velocity = (velocity + launch_vel * 0.65).limit_length(explosion_max_launch_speed)
	else:
		velocity = launch_vel.limit_length(explosion_max_launch_speed)

	_is_blast_launched = true
	_blast_bounce_count = 0
	_blast_air_time = 0.0

	# Compute energetic tumble spin proportional to launch impulse.
	var pitch_spin: float = clampf(-velocity.z * 0.24, -4.8, 4.8)
	var roll_spin: float = clampf(velocity.x * 0.24, -4.8, 4.8)
	if absf(pitch_spin) < 1.4 and absf(roll_spin) < 1.4:
		pitch_spin = 2.6
		roll_spin = 1.9
	var yaw_spin: float = clampf((velocity.x - velocity.z) * 0.14, -2.8, 2.8)
	_blast_angular_vel = Vector3(pitch_spin, yaw_spin, roll_spin)

	if blast_damage > 0.0 and not _is_dead:
		apply_damage(DamageInfo.create(blast_damage, null, &"neutral", global_position, Vector3.ZERO, &"explosive", 0.5))


func _step_blast_launch(delta: float) -> void:
	_blast_air_time += delta
	velocity.y = maxf(velocity.y - gravity * delta, -48.0)

	if _model_root != null and is_instance_valid(_model_root):
		_model_root.rotation += _blast_angular_vel * delta

	var pre_vel: Vector3 = velocity
	move_and_slide()

	var hit_surface: bool = _blast_air_time >= 0.06 and (is_on_floor() or is_on_wall() or get_slide_collision_count() > 0)
	if hit_surface:
		var normal: Vector3 = Vector3.UP
		if get_slide_collision_count() > 0:
			normal = get_slide_collision(0).get_normal()
		var impact_speed: float = maxf(absf(pre_vel.dot(normal)), pre_vel.length() * 0.65)
		if impact_speed > 4.2:
			_apply_blast_landing_impact(impact_speed)
		if _blast_bounce_count < explosion_max_bounces and impact_speed > 5.2:
			_blast_bounce_count += 1
			var reflected: Vector3 = pre_vel.bounce(normal)
			velocity = Vector3(
				reflected.x * 0.62,
				maxf(absf(reflected.y) * explosion_bounce_restitution, 2.2),
				reflected.z * 0.62
			)
			_blast_angular_vel *= 0.55
			_blast_air_time = 0.0
		else:
			velocity.x = move_toward(velocity.x, 0.0, braking_deceleration * delta)
			velocity.z = move_toward(velocity.z, 0.0, braking_deceleration * delta)
			_blast_angular_vel = _blast_angular_vel.move_toward(Vector3.ZERO, 8.0 * delta)
			if is_on_floor() and Vector2(velocity.x, velocity.z).length() < 0.45 and _blast_angular_vel.length() < 0.35:
				velocity = Vector3.ZERO
				_blast_angular_vel = Vector3.ZERO
				_is_blast_launched = false


func _apply_blast_landing_impact(impact_speed: float) -> void:
	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"car_crash_impact", global_position, clampf(impact_speed / 18.0, 0.4, 1.0))
	if not _is_dead:
		var self_dmg: float = impact_speed * explosion_impact_damage_scale
		apply_damage(DamageInfo.create(self_dmg, null, &"neutral", global_position, Vector3.ZERO, &"blunt"))

	if impact_speed < 7.5:
		return
	var tree := get_tree()
	if tree == null:
		return
	for candidate: Node in tree.get_nodes_in_group("damageable"):
		if candidate == null or not is_instance_valid(candidate) or candidate == self:
			continue
		if not (candidate is Node3D) or not candidate.has_method("apply_damage"):
			continue
		var c3d: Node3D = candidate as Node3D
		if c3d.global_position.distance_to(global_position) <= 2.6:
			var push_dir: Vector3 = (c3d.global_position - global_position).normalized() if c3d.global_position.distance_squared_to(global_position) > 0.01 else Vector3.UP
			var dmg: DamageInfo = DamageInfo.create(
				impact_speed * 2.5,
				self,
				&"neutral",
				global_position,
				(push_dir + Vector3.UP * 0.4).normalized() * 12.0,
				&"blunt",
				0.35
			)
			candidate.call("apply_damage", dmg)


func _step_traffic_cruise(delta: float) -> void:
	_is_yielding = _has_obstacle_ahead()
	var target_speed: float = 0.0 if _is_yielding else cruise_speed * get_damage_speed_multiplier()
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


func _resolve_thrower_owner(candidate: Node) -> Node:
	var cur: Node = candidate
	while cur != null and is_instance_valid(cur):
		if cur is Player or cur.is_in_group("player"):
			return cur
		cur = cur.get_parent()
	return candidate if (candidate != null and is_instance_valid(candidate)) else null


func _is_thrower_or_player_node(node: Node, thrower: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if node is Player or node.is_in_group("player"):
		return true
	if thrower != null and is_instance_valid(thrower):
		if node == thrower or thrower.is_ancestor_of(node) or node.is_ancestor_of(thrower):
			return true
	return false


func _find_impacted_enemy(from_pos: Vector3, to_pos: Vector3) -> Node3D:
	var tree := get_tree()
	if tree == null:
		return null
	var hit_radius: float = 2.6
	for n: Node in tree.get_nodes_in_group("damageable"):
		if n == null or not is_instance_valid(n) or n == self or _is_thrower_or_player_node(n, _thrown_by):
			continue
		if not (n is Node3D):
			continue
		var c3d: Node3D = n as Node3D
		if c3d.global_position.distance_to(to_pos) <= hit_radius or c3d.global_position.distance_to(from_pos) <= hit_radius:
			return c3d
	return null


func _resolve_throw_impact(impact_pos: Vector3, impact_speed: float, direct_enemy: Node3D) -> void:
	_is_thrown = false
	var thrower: Node = _thrown_by if (_thrown_by != null and is_instance_valid(_thrown_by)) else null
	_thrown_by = null

	var speed_scale: float = clampf(impact_speed / 22.0, 0.5, 1.8)
	var tree := get_tree()
	if tree != null:
		var hit_ids: Dictionary = {}
		if direct_enemy != null and is_instance_valid(direct_enemy) and not _is_thrower_or_player_node(direct_enemy, thrower) and direct_enemy.has_method("apply_damage"):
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
			if candidate == null or not is_instance_valid(candidate) or candidate == self or _is_thrower_or_player_node(candidate, thrower):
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
	if not _is_blast_launched and info.knockback_impulse.length_squared() > 0.01:
		velocity += info.knockback_impulse * 0.35


# --- Frozen Duck-Typed Throwable Interface (Matches Track 2B GrabState) ---

func can_be_grabbed() -> bool:
	return not _is_dead and _grab_holder == null


func grab(holder: Node3D) -> void:
	if not can_be_grabbed() or holder == null:
		return
	_is_driving = false
	_is_thrown = false
	_is_blast_launched = false
	_grab_holder = holder
	_grab_owner = _resolve_thrower_owner(holder)
	_saved_layer = collision_layer
	_saved_mask = collision_mask
	collision_layer = 0
	collision_mask = 0
	velocity = Vector3.ZERO
	if is_inside_tree() and holder.is_inside_tree():
		global_transform = _grab_holder.global_transform * Transform3D(Basis.IDENTITY, _grab_local_offset)
	if GameEventBus.instance != null:
		GameEventBus.instance.object_grabbed.emit(_grab_owner if _grab_owner != null else holder, self)


func release_grab() -> void:
	if _grab_holder == null:
		return
	_grab_holder = null
	_grab_owner = null
	collision_layer = _saved_layer
	collision_mask = _saved_mask


func throw_with_velocity(launch_vel: Vector3, thrower: Node = null) -> void:
	var prev_holder: Node = _grab_holder
	var resolved_thrower: Node = _resolve_thrower_owner(thrower) if thrower != null else null
	if resolved_thrower == null:
		resolved_thrower = _resolve_thrower_owner(prev_holder)
	if resolved_thrower == null and _grab_owner != null and is_instance_valid(_grab_owner):
		resolved_thrower = _grab_owner
	_grab_holder = null
	_grab_owner = null
	collision_layer = _saved_layer
	collision_mask = _saved_mask
	_is_driving = false
	_is_thrown = true
	_is_blast_launched = false
	_thrown_by = resolved_thrower
	velocity = launch_vel
	if GameEventBus.instance != null:
		GameEventBus.instance.object_thrown.emit(resolved_thrower if resolved_thrower != null else prev_holder, self, launch_vel)
		GameEventBus.instance.sfx_requested.emit(&"throw_whoosh", global_position, 0.9)


func is_yielding() -> bool:
	return _is_yielding


func is_grabbed() -> bool:
	return _grab_holder != null


func is_thrown_in_flight() -> bool:
	return _is_thrown


func is_blast_launched() -> bool:
	return _is_blast_launched


func get_blast_bounce_count() -> int:
	return _blast_bounce_count
