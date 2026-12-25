class_name GrabState
extends PlayerState

## Prototype Grab & Throw FSM state:
## Carries a Layer 6 ThrowableObject (crate/sedan/taxi) or grappled consumable humanoid,
## supports Whipfist long-range tendril reel (>2.5m) with physics-safe docking (<=1.25m),
## allows locomotion while holding, throws with Musclemass multiplier on attack press,
## or transitions directly to ConsumeState if holding a consumable target.

@export var base_throw_speed: float = 24.0
@export var heavy_throw_speed: float = 19.0
@export var throw_upward_bias: float = 0.16
@export var carry_speed_multiplier: float = 0.85
@export var heavy_carry_speed_multiplier: float = 0.68
@export var reel_start_distance: float = 2.5
@export var reel_dock_distance: float = 1.25

var held_target: Node3D = null
var _was_thrown_or_consumed: bool = false
var _min_hold_elapsed: float = 0.0
var _is_reeling: bool = false
var _is_docked: bool = false
var _auto_consume: bool = false
var _reel_saved_physics_state: bool = false
var _reel_saved_freeze: bool = false
var _reel_saved_layer: int = 0
var _reel_saved_mask: int = 0


func is_reeling() -> bool:
	return _is_reeling


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_was_thrown_or_consumed = false
	_min_hold_elapsed = 0.0
	_is_reeling = false
	_is_docked = false
	_auto_consume = bool(data.get("auto_consume", false))
	_reel_saved_physics_state = false
	_reel_saved_freeze = false
	_reel_saved_layer = 0
	_reel_saved_mask = 0

	var raw_target: Variant = data.get("target", null)
	held_target = raw_target as Node3D if raw_target is Node3D else null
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
		_restore_reel_physics()
	held_target = null
	_was_thrown_or_consumed = false
	_is_reeling = false
	_is_docked = false
	_auto_consume = false


func handle_input(event: InputEvent) -> void:
	if held_target == null or not is_instance_valid(held_target):
		return
	if _is_reeling:
		if event.is_action_pressed(&"grab") and not event.is_echo() and _min_hold_elapsed > 0.12:
			drop_held_object()
		return
	if event.is_action_pressed(&"attack_light") or event.is_action_pressed(&"attack_heavy"):
		if not event.is_echo():
			throw_held_object()
	elif event.is_action_pressed(&"consume") and not event.is_echo():
		_try_consume_held()
	elif event.is_action_pressed(&"grab") and not event.is_echo() and _min_hold_elapsed > 0.12:
		drop_held_object()


func physics_update(delta: float) -> void:
	if held_target == null or not is_instance_valid(held_target) or not held_target.is_inside_tree():
		_restore_reel_physics()
		_is_reeling = false
		_is_docked = false
		_was_thrown_or_consumed = true
		state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")
		return

	if _auto_consume and _is_docked and not _is_reeling:
		if _try_consume_held():
			return

	_min_hold_elapsed += delta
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
		var reel_speed: float = cfg.whipfist_reel_speed if cfg != null else 34.0
		held_target.global_position = held_target.global_position.move_toward(anchor.global_position, reel_speed * delta)
		if held_target is CharacterBody3D:
			(held_target as CharacterBody3D).velocity = Vector3.ZERO
		if held_target.global_position.distance_to(anchor.global_position) <= reel_dock_distance:
			_dock_target(false)
		return

	# Keep non-ThrowableObject held humanoids snapped to hold anchor.
	if not (held_target is ThrowableObject):
		held_target.global_position = anchor.global_position


func throw_held_object() -> Vector3:
	if _is_reeling or held_target == null or not is_instance_valid(held_target):
		return Vector3.ZERO

	var target_obj: Node3D = held_target
	var is_heavy: bool = (target_obj is ThrowableObject) and (target_obj as ThrowableObject).is_heavy_object
	var power_mult: float = player.power_component.get_throw_velocity_multiplier() if player.power_component != null else 1.0
	var bonus_dmg: float = 35.0 if power_mult > 1.2 else 0.0
	var speed: float = (heavy_throw_speed if is_heavy else base_throw_speed) * power_mult
	var aim_dir: Vector3 = _compute_throw_direction()
	var launch_vel: Vector3 = aim_dir * speed

	var threw_ok: bool = false
	if target_obj is ThrowableObject:
		(target_obj as ThrowableObject).throw_with_velocity(launch_vel, player, bonus_dmg)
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
		(target_obj as CharacterBody3D).velocity = launch_vel
		threw_ok = true

	if not threw_ok:
		return Vector3.ZERO

	_was_thrown_or_consumed = true
	if GameEventBus.instance != null and (target_obj is ThrowableObject or not target_obj.has_method("throw_with_velocity")):
		GameEventBus.instance.object_thrown.emit(player, target_obj, launch_vel)

	state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")
	return launch_vel


func drop_held_object() -> void:
	if _is_reeling:
		_restore_reel_physics()
		_is_reeling = false
	elif held_target != null and is_instance_valid(held_target):
		if held_target.has_method("release"):
			held_target.call("release")
		elif held_target.has_method("release_grab"):
			held_target.call("release_grab")
	_was_thrown_or_consumed = true
	state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")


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
