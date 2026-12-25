class_name GrabState
extends PlayerState

## Prototype Grab & Throw FSM state:
## Carries a Layer 6 ThrowableObject (crate/sedan/taxi) or grappled consumable humanoid,
## allows locomotion while holding, throws with Musclemass multiplier on attack press,
## or transitions directly to ConsumeState if holding a consumable target.

@export var base_throw_speed: float = 24.0
@export var heavy_throw_speed: float = 19.0
@export var throw_upward_bias: float = 0.16
@export var carry_speed_multiplier: float = 0.85
@export var heavy_carry_speed_multiplier: float = 0.68

var held_target: Node3D = null
var _was_thrown_or_consumed: bool = false
var _min_hold_elapsed: float = 0.0


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_was_thrown_or_consumed = false
	_min_hold_elapsed = 0.0
	var raw_target: Variant = data.get("target", null)
	held_target = raw_target as Node3D if raw_target is Node3D else null
	if held_target == null or not is_instance_valid(held_target):
		return

	var hold_anchor: Node3D = player.grab_hold_point if player.grab_hold_point != null else player.body_pivot
	if held_target.has_method("grab"):
		held_target.call("grab", hold_anchor)
	elif held_target.has_method("begin_consume_grapple"):
		held_target.call("begin_consume_grapple", player)

	if GameEventBus.instance != null:
		GameEventBus.instance.object_grabbed.emit(player, held_target)
		GameEventBus.instance.sfx_requested.emit(&"consume_grab", player.global_position, 0.75)


func exit() -> void:
	if not _was_thrown_or_consumed and held_target != null and is_instance_valid(held_target):
		if held_target.has_method("release"):
			held_target.call("release")
		elif held_target.has_method("release_grab"):
			held_target.call("release_grab")
	held_target = null
	_was_thrown_or_consumed = false


func handle_input(event: InputEvent) -> void:
	if held_target == null or not is_instance_valid(held_target):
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
		_was_thrown_or_consumed = true
		state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")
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

	# Keep non-ThrowableObject held humanoids snapped to hold anchor.
	if not (held_target is ThrowableObject):
		var anchor: Node3D = player.grab_hold_point if player.grab_hold_point != null else player.body_pivot
		held_target.global_position = anchor.global_position


func throw_held_object() -> Vector3:
	if held_target == null or not is_instance_valid(held_target):
		return Vector3.ZERO

	var target_obj: Node3D = held_target
	var is_heavy: bool = (target_obj is ThrowableObject) and (target_obj as ThrowableObject).is_heavy_object
	var power_mult: float = player.power_component.get_throw_velocity_multiplier() if player.power_component != null else 1.0
	var bonus_dmg: float = 35.0 if power_mult > 1.2 else 0.0
	var speed: float = (heavy_throw_speed if is_heavy else base_throw_speed) * power_mult
	var aim_dir: Vector3 = _compute_throw_direction()
	var launch_vel: Vector3 = aim_dir * speed

	_was_thrown_or_consumed = true
	if target_obj.has_method("throw_with_velocity"):
		target_obj.call("throw_with_velocity", launch_vel, player, bonus_dmg)
	elif target_obj is RigidBody3D:
		var rb: RigidBody3D = target_obj as RigidBody3D
		rb.freeze = false
		rb.linear_velocity = launch_vel
	elif target_obj is CharacterBody3D:
		(target_obj as CharacterBody3D).velocity = launch_vel

	if GameEventBus.instance != null:
		GameEventBus.instance.object_thrown.emit(player, target_obj, launch_vel)

	state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")
	return launch_vel


func drop_held_object() -> void:
	if held_target != null and is_instance_valid(held_target):
		if held_target.has_method("release"):
			held_target.call("release")
		elif held_target.has_method("release_grab"):
			held_target.call("release_grab")
	_was_thrown_or_consumed = true
	state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")


func _try_consume_held() -> void:
	if held_target == null or not is_instance_valid(held_target):
		return
	if not held_target.is_in_group(&"consumable"):
		return
	if state_machine.has_state(&"ConsumeState"):
		var victim: Node3D = held_target
		_was_thrown_or_consumed = true
		state_machine.transition_to(&"ConsumeState", {"target": victim})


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
