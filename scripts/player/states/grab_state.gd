class_name GrabState
extends PlayerState

## Prototype Grab, Human Shield & Charge-to-Throw FSM state:
## - Carries Layer 6 ThrowableObjects (crate/sedan/taxi) or grappled consumable humanoids.
## - Whipfist long-range tendril reel (>2.5m) scales with `whipfist_range_mult` upgrade.
## - Human Shield: redirects frontal 120 deg attacks onto held live humanoid victim; exits grab cleanly on victim death.
## - Charge-to-Throw: holding attack/throw charges 0.0->1.0 over 0.65s (up to 1.55x speed, 1.5x damage),
##   multiplied by `throw_impulse_mult` upgrade & Musclemass bonus.
## - Thrown CharacterBody3D humanoids carry a lightweight physics flight tracker (up to 1.5s) sweeping
##   Layer 1 walls and Layer 3 enemies, delivering impact damage + knockback + ragdoll to both victim and struck enemies.


class ThrownHumanoidTracker extends Node:
	var body: CharacterBody3D = null
	var thrower: Node = null
	var flight_velocity: Vector3 = Vector3.ZERO
	var impact_damage: float = 42.0
	var gravity: float = 24.0
	var max_flight_time: float = 1.5
	var min_impact_speed: float = 6.0

	var _elapsed: float = 0.0
	var _impacted: bool = false
	var _hit_ids: Dictionary = {}
	var _sweep_shape: SphereShape3D = null
	var _sweep_query: PhysicsShapeQueryParameters3D = null


	func _ready() -> void:
		process_physics_priority = 5
		_sweep_shape = SphereShape3D.new()
		_sweep_shape.radius = 1.15
		_sweep_query = PhysicsShapeQueryParameters3D.new()
		_sweep_query.shape = _sweep_shape
		_sweep_query.collision_mask = 4 # Layer 3: Enemy
		_sweep_query.collide_with_bodies = true
		_sweep_query.collide_with_areas = false


	func _exit_tree() -> void:
		_sweep_query = null
		_sweep_shape = null


	func _physics_process(delta: float) -> void:
		if _impacted or body == null or not is_instance_valid(body) or not body.is_inside_tree():
			queue_free()
			return
		if body.has_method("is_dead") and bool(body.call("is_dead")):
			queue_free()
			return

		_elapsed += delta
		flight_velocity.y = maxf(flight_velocity.y - gravity * delta, -44.0)
		var pre_pos: Vector3 = body.global_position
		var pre_speed: float = flight_velocity.length()

		body.velocity = flight_velocity
		body.move_and_slide()
		var post_pos: Vector3 = body.global_position

		var struck_enemies: Array[Node] = _sweep_enemies_along_flight(pre_pos, post_pos)
		if not struck_enemies.is_empty():
			_resolve_enemy_collision(struck_enemies, post_pos, pre_speed)
			return

		var wall_hit: bool = _check_wall_or_hard_ground_impact(pre_pos, post_pos, pre_speed)
		if wall_hit:
			_resolve_wall_impact(post_pos, pre_speed)
			return

		if _elapsed >= max_flight_time or (_elapsed > 0.25 and body.is_on_floor() and body.velocity.length() < 3.0):
			_impacted = true
			queue_free()


	func _build_exclude_rids() -> Array[RID]:
		var exclude: Array[RID] = []
		if body is CollisionObject3D:
			exclude.append(body.get_rid())
		if thrower != null and is_instance_valid(thrower) and thrower is CollisionObject3D:
			exclude.append((thrower as CollisionObject3D).get_rid())
		return exclude


	func _resolve_damageable(raw: Node) -> Node:
		var cur: Node = raw
		while cur != null:
			if cur == body or cur == thrower:
				return null
			if cur.has_method("apply_damage") or cur.has_method("take_damage"):
				if cur.is_in_group(&"damageable") or cur is CharacterBody3D:
					return cur
			cur = cur.get_parent()
		return null


	func _sweep_enemies_along_flight(pre_pos: Vector3, post_pos: Vector3) -> Array[Node]:
		var found: Array[Node] = []
		var world: World3D = body.get_world_3d()
		if world == null or world.direct_space_state == null or _sweep_query == null:
			return found

		var exclude: Array[RID] = _build_exclude_rids()
		var center_offset := Vector3(0.0, 0.75, 0.0)

		# 1. Segment raycast prevents high-speed tunneling between physics ticks.
		var from_pt: Vector3 = pre_pos + center_offset
		var to_pt: Vector3 = post_pos + center_offset
		if from_pt.distance_squared_to(to_pt) > 0.0004:
			var ray_q := PhysicsRayQueryParameters3D.create(from_pt, to_pt, 4, exclude)
			var ray_hit: Dictionary = world.direct_space_state.intersect_ray(ray_q)
			if not ray_hit.is_empty():
				var col_v: Variant = ray_hit.get("collider", null)
				if col_v is Node:
					var target: Node = _resolve_damageable(col_v as Node)
					if target != null and not _hit_ids.has(target.get_instance_id()):
						_hit_ids[target.get_instance_id()] = true
						found.append(target)

		# 2. Cached SphereShape3D overlap check at current torso center.
		_sweep_query.exclude = exclude
		_sweep_query.transform = Transform3D(Basis.IDENTITY, to_pt)
		var hits: Array[Dictionary] = world.direct_space_state.intersect_shape(_sweep_query, 8)
		for hit: Dictionary in hits:
			var col_v: Variant = hit.get("collider", null)
			if col_v is Node:
				var target: Node = _resolve_damageable(col_v as Node)
				if target != null and not _hit_ids.has(target.get_instance_id()):
					_hit_ids[target.get_instance_id()] = true
					found.append(target)

		return found


	func _check_wall_or_hard_ground_impact(pre_pos: Vector3, post_pos: Vector3, pre_speed: float) -> bool:
		if pre_speed < min_impact_speed:
			return false
		var slide_count: int = body.get_slide_collision_count()
		for i: int in range(slide_count):
			var col: KinematicCollision3D = body.get_slide_collision(i)
			if col == null:
				continue
			var normal: Vector3 = col.get_normal()
			if absf(normal.y) < 0.65:
				return true
		if _elapsed > 0.12 and body.is_on_floor():
			return true
		var world: World3D = body.get_world_3d()
		if world != null and world.direct_space_state != null:
			var center_offset := Vector3(0.0, 0.9, 0.0)
			var fwd_dir: Vector3 = flight_velocity.normalized() if pre_speed > 0.1 else Vector3.FORWARD
			var probe_start: Vector3 = pre_pos + center_offset
			var probe_end: Vector3 = post_pos + center_offset + fwd_dir * 0.55
			var ray_q := PhysicsRayQueryParameters3D.create(probe_start, probe_end, 1, _build_exclude_rids())
			var wall_hit: Dictionary = world.direct_space_state.intersect_ray(ray_q)
			if not wall_hit.is_empty():
				var n_v: Variant = wall_hit.get("normal", Vector3.UP)
				if n_v is Vector3 and absf((n_v as Vector3).y) < 0.65:
					return true
		return false


	func _resolve_enemy_collision(enemies: Array[Node], impact_pos: Vector3, impact_speed: float) -> void:
		_impacted = true
		var speed_scale: float = clampf(impact_speed / 20.0, 0.75, 2.0)
		var dmg: float = impact_damage * speed_scale
		var dir: Vector3 = flight_velocity.normalized() if impact_speed > 0.1 else Vector3.FORWARD
		var kb: Vector3 = dir * clampf(impact_speed * 0.65, 10.0, 24.0) + Vector3.UP * 4.2

		for enemy: Node in enemies:
			if enemy != null and is_instance_valid(enemy):
				_apply_impact_damage(enemy, dmg, impact_pos, kb)

		# Thrown humanoid also suffers blunt collision damage + knockback/ragdoll.
		var self_kb: Vector3 = -dir * clampf(impact_speed * 0.35, 5.0, 12.0) + Vector3.UP * 3.5
		_apply_impact_damage(body, dmg * 0.85, impact_pos, self_kb)

		if GameEventBus.instance != null:
			GameEventBus.instance.sfx_requested.emit(&"hammer_slam", impact_pos, clampf(impact_speed / 22.0, 0.55, 1.0))
			GameEventBus.instance.camera_shake_requested.emit(0.24)
		queue_free()


	func _resolve_wall_impact(impact_pos: Vector3, impact_speed: float) -> void:
		_impacted = true
		var speed_scale: float = clampf(impact_speed / 20.0, 0.75, 2.0)
		var dmg: float = impact_damage * speed_scale
		var dir: Vector3 = flight_velocity.normalized() if impact_speed > 0.1 else Vector3.FORWARD
		var bounce_kb: Vector3 = -dir * clampf(impact_speed * 0.35, 6.0, 14.0) + Vector3.UP * 3.8

		_apply_impact_damage(body, dmg, impact_pos, bounce_kb)

		# Splash nearby enemies pinned against the wall impact zone.
		var nearby: Array[Node] = _sweep_enemies_along_flight(impact_pos, impact_pos)
		for enemy: Node in nearby:
			if enemy != null and is_instance_valid(enemy):
				_apply_impact_damage(enemy, dmg * 0.75, impact_pos, dir * 10.0 + Vector3.UP * 3.2)

		if GameEventBus.instance != null:
			GameEventBus.instance.sfx_requested.emit(&"hammer_slam", impact_pos, clampf(impact_speed / 22.0, 0.5, 1.0))
			GameEventBus.instance.camera_shake_requested.emit(0.22)
		queue_free()


	func _apply_impact_damage(target: Node, amount: float, hit_pos: Vector3, kb: Vector3) -> void:
		if target == null or not is_instance_valid(target):
			return
		var valid_thrower: Node = thrower if (thrower != null and is_instance_valid(thrower)) else null
		if target.has_method("apply_damage"):
			var info: DamageInfo = DamageInfo.create(
				amount,
				valid_thrower,
				&"player" if valid_thrower != null else &"neutral",
				hit_pos,
				kb,
				&"blunt",
				0.45,
				0.04
			)
			target.call("apply_damage", info)
		elif target.has_method("take_damage"):
			target.call("take_damage", amount)


@export var base_throw_speed: float = 24.0
@export var heavy_throw_speed: float = 19.0
@export var throw_upward_bias: float = 0.16
@export var carry_speed_multiplier: float = 0.85
@export var heavy_carry_speed_multiplier: float = 0.68
@export var reel_start_distance: float = 2.5
@export var reel_dock_distance: float = 1.25
@export var throw_charge_duration: float = 0.65
@export var throw_charge_max_speed_mult: float = 1.55
@export var throw_charge_max_damage_mult: float = 1.50
@export var thrown_humanoid_base_damage: float = 42.0
@export var thrown_humanoid_max_flight_time: float = 1.5
@export var human_shield_cone_dot: float = 0.5 # 120 deg frontal cone (cos 60 deg = 0.5)

var held_target: Node3D = null
var _was_thrown_or_consumed: bool = false
var _min_hold_elapsed: float = 0.0
var _is_reeling: bool = false
var _is_docked: bool = false
var _auto_consume: bool = false
var _is_charging_throw: bool = false
var _throw_charge_elapsed: float = 0.0
var _throw_charge_ratio: float = 0.0
var _last_throw_damage_mult: float = 1.0
var _reel_saved_physics_state: bool = false
var _reel_saved_freeze: bool = false
var _reel_saved_layer: int = 0
var _reel_saved_mask: int = 0


func is_reeling() -> bool:
	return _is_reeling


func is_charging_throw() -> bool:
	return _is_charging_throw


func get_throw_charge_ratio() -> float:
	return _throw_charge_ratio


func get_last_throw_damage_multiplier() -> float:
	return _last_throw_damage_mult


func get_effective_whipfist_grab_range() -> float:
	var cfg: PlayerMovementConfig = get_config()
	var base_range: float = cfg.whipfist_grab_range if cfg != null else 12.0
	var range_mult: float = maxf(_get_upgrade_modifier("whipfist_range_mult", 1.0), 0.1)
	return base_range * range_mult


func is_holding_live_humanoid() -> bool:
	if _is_reeling or not _is_docked or held_target == null or not is_instance_valid(held_target):
		return false
	if held_target is ThrowableObject or held_target is VehicleBase:
		return false
	if held_target.has_method("is_dead") and bool(held_target.call("is_dead")):
		return false
	return (
		held_target is CharacterBody3D
		or held_target.is_in_group(&"consumable")
		or held_target.is_in_group(&"ai_actor")
	)


func try_absorb_frontal_hit(raw_damage_info: Variant) -> bool:
	if not is_holding_live_humanoid():
		return false

	var damage_info: Dictionary = {}
	if raw_damage_info is Dictionary:
		damage_info = raw_damage_info as Dictionary
	elif raw_damage_info is DamageInfo:
		damage_info = (raw_damage_info as DamageInfo).to_dict()
	else:
		return false

	var attack_origin: Vector3 = Vector3.ZERO
	var has_origin: bool = false
	var src_v: Variant = damage_info.get("source", null)
	if src_v is Node3D and is_instance_valid(src_v):
		attack_origin = (src_v as Node3D).global_position
		has_origin = true
	elif damage_info.has("origin") and damage_info["origin"] is Vector3:
		var orig_v: Vector3 = damage_info["origin"] as Vector3
		if not orig_v.is_zero_approx():
			attack_origin = orig_v
			has_origin = true
	elif damage_info.has("hit_position") and damage_info["hit_position"] is Vector3:
		var hp_v: Vector3 = damage_info["hit_position"] as Vector3
		if not hp_v.is_zero_approx():
			attack_origin = hp_v
			has_origin = true

	if not has_origin:
		return false

	var to_attack: Vector3 = attack_origin - player.global_position
	to_attack.y = 0.0
	if to_attack.length_squared() < 0.0001:
		return false

	var facing_dot: float = player.get_body_forward().dot(to_attack.normalized())
	if facing_dot < human_shield_cone_dot:
		return false

	var victim: Node3D = held_target
	var amount: float = maxf(float(damage_info.get("amount", 0.0)), 0.0)
	var victim_died: bool = false

	if victim.has_method("absorb_human_shield_damage"):
		victim_died = bool(victim.call("absorb_human_shield_damage", amount))
	elif victim.has_method("take_damage"):
		victim.call("take_damage", amount)
		victim_died = victim.has_method("is_dead") and bool(victim.call("is_dead"))
	elif victim.has_method("apply_damage"):
		var redirected_info: DamageInfo = DamageInfo.from_dict(damage_info)
		# Use neutral faction so friendly-fire guards never nullify bullets hitting a held squadmate.
		redirected_info.source_faction = &"neutral"
		if redirected_info.hit_position.is_zero_approx():
			redirected_info.hit_position = victim.global_position + Vector3.UP * 1.0
		var was_consumed_grapple: bool = false
		if victim is AiActor:
			was_consumed_grapple = bool(victim.get("_is_being_consumed"))
			if was_consumed_grapple:
				victim.set("_is_being_consumed", false)
		victim.call("apply_damage", redirected_info)
		victim_died = victim.has_method("is_dead") and bool(victim.call("is_dead"))
		if victim is AiActor and was_consumed_grapple and not victim_died and is_instance_valid(victim):
			victim.set("_is_being_consumed", true)

	if GameEventBus.instance != null and is_instance_valid(victim):
		GameEventBus.instance.sfx_requested.emit(&"hit_impact", victim.global_position + Vector3.UP * 1.0, 0.72)

	if victim_died:
		_release_humanoid_grapple(victim)
		_is_charging_throw = false
		_throw_charge_elapsed = 0.0
		_throw_charge_ratio = 0.0
		_was_thrown_or_consumed = true
		held_target = null
		state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")

	return true


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_was_thrown_or_consumed = false
	_min_hold_elapsed = 0.0
	_is_reeling = false
	_is_docked = false
	_is_charging_throw = false
	_throw_charge_elapsed = 0.0
	_throw_charge_ratio = 0.0
	_auto_consume = bool(data.get("auto_consume", false))
	_reel_saved_physics_state = false
	_reel_saved_freeze = false
	_reel_saved_layer = 0
	_reel_saved_mask = 0

	var raw_target: Variant = data.get("target", null)
	held_target = raw_target as Node3D if raw_target is Node3D else null
	if held_target == null and player.power_component != null and player.power_component.active_offensive_id == &"whipfist":
		held_target = player.find_nearest_grabbable(get_effective_whipfist_grab_range())
	if held_target == null or not is_instance_valid(held_target):
		return

	var dist: float = player.global_position.distance_to(held_target.global_position)
	if dist <= reel_start_distance:
		_dock_target(true)
	else:
		_begin_reel()


func exit() -> void:
	if not _was_thrown_or_consumed and held_target != null and is_instance_valid(held_target):
		if _is_reeling:
			_restore_reel_physics()
		elif held_target.has_method("release"):
			held_target.call("release")
		elif held_target.has_method("release_grab"):
			held_target.call("release_grab")
		else:
			_release_humanoid_grapple(held_target)
	else:
		_restore_reel_physics()
	held_target = null
	_was_thrown_or_consumed = false
	_is_reeling = false
	_is_docked = false
	_is_charging_throw = false
	_throw_charge_elapsed = 0.0
	_throw_charge_ratio = 0.0
	_auto_consume = false


func handle_input(event: InputEvent) -> void:
	if held_target == null or not is_instance_valid(held_target):
		return
	if _is_reeling:
		if event.is_action_pressed(&"grab") and not event.is_echo() and _min_hold_elapsed > 0.12:
			drop_held_object()
		return
	if (event.is_action_pressed(&"attack_light") or event.is_action_pressed(&"attack_heavy")) and not event.is_echo():
		_is_charging_throw = true
		_throw_charge_elapsed = 0.0
		_throw_charge_ratio = 0.0
	elif (event.is_action_released(&"attack_light") or event.is_action_released(&"attack_heavy")) and _is_charging_throw:
		throw_held_object(_throw_charge_ratio)
	elif event.is_action_pressed(&"consume") and not event.is_echo():
		_is_charging_throw = false
		_throw_charge_elapsed = 0.0
		_throw_charge_ratio = 0.0
		_try_consume_held()
	elif event.is_action_pressed(&"grab") and not event.is_echo() and _min_hold_elapsed > 0.12:
		drop_held_object()


func physics_update(delta: float) -> void:
	if held_target == null or not is_instance_valid(held_target) or not held_target.is_inside_tree():
		_restore_reel_physics()
		_is_reeling = false
		_is_docked = false
		_is_charging_throw = false
		_was_thrown_or_consumed = true
		state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")
		return

	if _is_docked and not _is_reeling and held_target.has_method("is_dead") and bool(held_target.call("is_dead")):
		_release_humanoid_grapple(held_target)
		_is_charging_throw = false
		_was_thrown_or_consumed = true
		held_target = null
		state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")
		return

	if _auto_consume and _is_docked and not _is_reeling:
		if _try_consume_held():
			return

	_min_hold_elapsed += delta
	if _is_charging_throw and _is_docked and not _is_reeling:
		var max_dur: float = maxf(throw_charge_duration, 0.01)
		_throw_charge_elapsed = minf(_throw_charge_elapsed + delta, max_dur)
		_throw_charge_ratio = clampf(_throw_charge_elapsed / max_dur, 0.0, 1.0)

	var cfg: PlayerMovementConfig = get_config()
	var is_heavy: bool = (held_target is ThrowableObject) and (held_target as ThrowableObject).is_heavy_object
	var speed_mult: float = heavy_carry_speed_multiplier if is_heavy else carry_speed_multiplier
	if player.power_component != null and player.power_component.active_offensive_id == &"musclemass":
		speed_mult = minf(speed_mult + 0.18, 1.05)

	var base_spd: float = cfg.sprint_speed * 0.72 if player.is_sprint_pressed() else cfg.move_speed
	var move_dir: Vector3 = player.get_camera_relative_direction()
	if not move_dir.is_zero_approx():
		player.apply_horizontal_velocity(move_dir * (base_spd * speed_mult), cfg.ground_acceleration, delta)
		player.rotate_body_toward(move_dir, delta)
	else:
		player.apply_horizontal_velocity(Vector3.ZERO, cfg.ground_deceleration, delta)

	player.apply_gravity(delta, 1.0)
	player.move_and_slide()

	var anchor: Node3D = player.grab_hold_point if player.grab_hold_point != null else player.body_pivot
	if _is_reeling:
		var range_mult: float = maxf(_get_upgrade_modifier("whipfist_range_mult", 1.0), 1.0)
		var reel_speed: float = (cfg.whipfist_reel_speed if cfg != null else 34.0) * range_mult
		held_target.global_position = held_target.global_position.move_toward(anchor.global_position, reel_speed * delta)
		if held_target is CharacterBody3D:
			(held_target as CharacterBody3D).velocity = Vector3.ZERO
		if held_target.global_position.distance_to(anchor.global_position) <= reel_dock_distance:
			_dock_target(false)
		return

	# Keep non-ThrowableObject held humanoids snapped to hold anchor.
	# Vehicles (e.g. CivilianTrafficCar) own their overhead carry offset in _physics_process().
	if not (held_target is ThrowableObject) and not (held_target is VehicleBase):
		held_target.global_position = anchor.global_position


func throw_held_object(charge_override: float = -1.0) -> Vector3:
	if _is_reeling or held_target == null or not is_instance_valid(held_target):
		return Vector3.ZERO

	var charge: float = clampf(charge_override if charge_override >= 0.0 else _throw_charge_ratio, 0.0, 1.0)
	_is_charging_throw = false
	_throw_charge_elapsed = 0.0
	_throw_charge_ratio = 0.0

	var target_obj: Node3D = held_target
	var is_heavy: bool = (target_obj is ThrowableObject) and (target_obj as ThrowableObject).is_heavy_object
	var power_mult: float = player.power_component.get_throw_velocity_multiplier() if player.power_component != null else 1.0
	var upgrade_impulse_mult: float = maxf(_get_upgrade_modifier("throw_impulse_mult", 1.0), 0.1)
	var charge_speed_mult: float = lerpf(1.0, throw_charge_max_speed_mult, charge)
	var charge_dmg_mult: float = lerpf(1.0, throw_charge_max_damage_mult, charge)
	_last_throw_damage_mult = charge_dmg_mult

	var speed: float = (heavy_throw_speed if is_heavy else base_throw_speed) * power_mult * upgrade_impulse_mult * charge_speed_mult
	var aim_dir: Vector3 = _compute_throw_direction()
	var launch_vel: Vector3 = aim_dir * speed

	var threw_ok: bool = false
	if target_obj is ThrowableObject:
		var throwable: ThrowableObject = target_obj as ThrowableObject
		var base_dmg: float = throwable.base_throw_damage
		var power_bonus: float = 35.0 if power_mult > 1.2 else 0.0
		var scaled_total: float = (base_dmg + power_bonus) * charge_dmg_mult
		var bonus_dmg: float = maxf(scaled_total - base_dmg, 0.0)
		throwable.throw_with_velocity(launch_vel, player, bonus_dmg)
		threw_ok = true
	elif target_obj is CivilianTrafficCar:
		(target_obj as CivilianTrafficCar).throw_with_velocity(launch_vel, player)
		threw_ok = true
	elif target_obj.has_method("throw_with_velocity"):
		target_obj.call("throw_with_velocity", launch_vel)
		threw_ok = true
	elif target_obj is RigidBody3D:
		var rb: RigidBody3D = target_obj as RigidBody3D
		rb.freeze = false
		rb.linear_velocity = launch_vel
		threw_ok = true
	elif target_obj is CharacterBody3D:
		_release_humanoid_grapple(target_obj)
		var char_body: CharacterBody3D = target_obj as CharacterBody3D
		var horiz_aim := Vector3(aim_dir.x, 0.0, aim_dir.z)
		var horiz_dir: Vector3 = horiz_aim.normalized() if horiz_aim.length_squared() > 0.001 else player.get_body_forward()
		var humanoid_dir: Vector3 = (horiz_dir + Vector3.UP * (throw_upward_bias * 0.5)).normalized()
		if player.targeting_component != null:
			var locked_t: Node3D = player.targeting_component.get_locked_target()
			if locked_t != null and is_instance_valid(locked_t):
				humanoid_dir = aim_dir
		launch_vel = humanoid_dir * speed
		char_body.global_position = player.global_position + horiz_dir * 1.05 + Vector3.UP * 0.35
		char_body.velocity = launch_vel
		var humanoid_dmg: float = (
			thrown_humanoid_base_damage
			* charge_dmg_mult
			* maxf(power_mult * 0.75, 1.0)
			* clampf(upgrade_impulse_mult, 1.0, 2.0)
		)
		_attach_thrown_humanoid_tracker(char_body, launch_vel, humanoid_dmg)
		threw_ok = true

	if not threw_ok:
		return Vector3.ZERO

	_was_thrown_or_consumed = true
	if GameEventBus.instance != null and (target_obj is ThrowableObject or not target_obj.has_method("throw_with_velocity")):
		GameEventBus.instance.object_thrown.emit(player, target_obj, launch_vel)
		if target_obj is CharacterBody3D:
			GameEventBus.instance.sfx_requested.emit(&"throw_whoosh", target_obj.global_position, 0.85)

	state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")
	return launch_vel


func drop_held_object() -> void:
	_is_charging_throw = false
	_throw_charge_elapsed = 0.0
	_throw_charge_ratio = 0.0
	if _is_reeling:
		_restore_reel_physics()
		_is_reeling = false
	elif held_target != null and is_instance_valid(held_target):
		if held_target.has_method("release"):
			held_target.call("release")
		elif held_target.has_method("release_grab"):
			held_target.call("release_grab")
		else:
			_release_humanoid_grapple(held_target)
	_was_thrown_or_consumed = true
	state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")


func _attach_thrown_humanoid_tracker(target_body: CharacterBody3D, launch_vel: Vector3, impact_dmg: float) -> void:
	if target_body == null or not is_instance_valid(target_body):
		return
	var existing: Node = target_body.get_node_or_null("ThrownHumanoidTracker")
	if existing != null and is_instance_valid(existing):
		existing.queue_free()
	var tracker := ThrownHumanoidTracker.new()
	tracker.name = "ThrownHumanoidTracker"
	tracker.body = target_body
	tracker.thrower = player
	tracker.flight_velocity = launch_vel
	tracker.impact_damage = impact_dmg
	tracker.max_flight_time = thrown_humanoid_max_flight_time
	target_body.add_child(tracker)


func _release_humanoid_grapple(victim: Node3D) -> void:
	if victim == null or not is_instance_valid(victim):
		return
	if victim.has_method("cancel_consume_grapple"):
		victim.call("cancel_consume_grapple")
	if victim is AiActor:
		victim.set("_is_being_consumed", false)
		victim.set("_consume_consumer", null)


func _begin_reel() -> void:
	if held_target == null or not is_instance_valid(held_target):
		return
	_is_reeling = true
	var to_target: Vector3 = held_target.global_position - player.global_position
	to_target.y = 0.0
	if to_target.length_squared() > 0.0001:
		player.rotate_body_toward(to_target.normalized(), 1.0, 60.0)

	_reel_saved_physics_state = true
	if held_target is CollisionObject3D:
		var col_obj: CollisionObject3D = held_target as CollisionObject3D
		_reel_saved_layer = col_obj.collision_layer
		_reel_saved_mask = col_obj.collision_mask
		col_obj.collision_layer = 0
		col_obj.collision_mask = 0
	if held_target is RigidBody3D:
		var rb: RigidBody3D = held_target as RigidBody3D
		_reel_saved_freeze = rb.freeze
		rb.freeze = true
		rb.linear_velocity = Vector3.ZERO
		rb.angular_velocity = Vector3.ZERO
	elif held_target is CharacterBody3D:
		(held_target as CharacterBody3D).velocity = Vector3.ZERO

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"whip_lash", player.global_position, 0.85)


func _dock_target(from_enter: bool = false) -> void:
	if held_target == null or not is_instance_valid(held_target):
		_is_reeling = false
		_is_docked = false
		_restore_reel_physics()
		return

	_is_reeling = false
	_is_docked = true
	_restore_reel_physics()

	if _auto_consume and held_target.is_in_group(&"consumable") and state_machine.has_state(&"ConsumeState"):
		if GameEventBus.instance != null:
			GameEventBus.instance.object_grabbed.emit(player, held_target)
		if not from_enter:
			_try_consume_held()
		return

	var hold_anchor: Node3D = player.grab_hold_point if player.grab_hold_point != null else player.body_pivot
	if held_target.has_method("grab"):
		held_target.call("grab", hold_anchor)
	elif held_target.has_method("begin_consume_grapple"):
		held_target.call("begin_consume_grapple", player)

	if GameEventBus.instance != null:
		GameEventBus.instance.object_grabbed.emit(player, held_target)
		GameEventBus.instance.sfx_requested.emit(&"consume_grab", player.global_position, 0.75)


func _restore_reel_physics() -> void:
	if not _reel_saved_physics_state:
		return
	if held_target != null and is_instance_valid(held_target):
		if held_target is CollisionObject3D:
			var col_obj: CollisionObject3D = held_target as CollisionObject3D
			col_obj.collision_layer = _reel_saved_layer
			col_obj.collision_mask = _reel_saved_mask
		if held_target is RigidBody3D:
			var rb: RigidBody3D = held_target as RigidBody3D
			rb.freeze = _reel_saved_freeze
	_reel_saved_physics_state = false


func _try_consume_held() -> bool:
	if _is_reeling or held_target == null or not is_instance_valid(held_target):
		return false
	if not held_target.is_in_group(&"consumable"):
		return false
	if state_machine.has_state(&"ConsumeState"):
		var victim: Node3D = held_target
		_was_thrown_or_consumed = true
		state_machine.transition_to(&"ConsumeState", {"target": victim})
		return true
	return false


func _compute_throw_direction() -> Vector3:
	if player.targeting_component != null:
		var locked: Node3D = player.targeting_component.get_locked_target()
		if locked != null and is_instance_valid(locked):
			var to_locked: Vector3 = (locked.global_position + Vector3.UP * 1.0) - player.grab_hold_point.global_position
			if to_locked.length_squared() > 0.01:
				return (to_locked.normalized() + Vector3.UP * (throw_upward_bias * 0.5)).normalized()
	var cam_fwd: Vector3 = player.get_camera_forward()
	if player.camera_pivot != null:
		cam_fwd = -player.camera_pivot.global_transform.basis.z
	return (cam_fwd.normalized() + Vector3.UP * throw_upward_bias).normalized()


func _get_upgrade_modifier(key: String, default_val: float = 1.0) -> float:
	var sn_key: StringName = StringName(key)
	if BlacklightGameState.instance != null:
		var mods_v: Variant = BlacklightGameState.instance.get_meta("upgrade_modifiers", {})
		if mods_v is Dictionary:
			var mods: Dictionary = mods_v as Dictionary
			if mods.has(key):
				return float(mods[key])
			if mods.has(sn_key):
				return float(mods[sn_key])
	if UpgradeManager.instance != null:
		var um_mods: Dictionary = UpgradeManager.instance.active_modifiers
		if um_mods.has(key):
			return float(um_mods[key])
		if um_mods.has(sn_key):
			return float(um_mods[sn_key])
	return default_val
