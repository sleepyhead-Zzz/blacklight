class_name ThrowableObject
extends RigidBody3D

## Layer 6 (Throwable) physical prop or vehicle hull that Alex can grab, carry, smash, and hurl.
## Implements both "throwable" and "damageable" duck-typed contracts cleanly.

@export var display_name: String = "Crate"
@export var visual_model_path: String = ""
@export var visual_target_height: float = -1.0
@export var max_hp: float = 80.0
@export var base_throw_damage: float = 48.0
@export var throw_impact_min_speed: float = 7.0
@export var is_heavy_object: bool = false
@export var hold_local_offset: Vector3 = Vector3(0.0, 0.35, 0.0)

var current_hp: float = 80.0
var _is_grabbed: bool = false
var _is_thrown: bool = false
var _holder: Node3D = null
var _thrower: Node = null
var _bonus_throw_damage: float = 0.0
var _throw_elapsed: float = 0.0
var _throw_hit_ids: Dictionary = {}
var _saved_collision_layer: int = 32
var _saved_collision_mask: int = 37
var _is_destroyed: bool = false
var _proximity_shape: SphereShape3D = null
var _proximity_query: PhysicsShapeQueryParameters3D = null
var _proximity_shape_alloc_count: int = 0


func _ready() -> void:
	current_hp = max_hp
	collision_layer = 32 # Layer 6: Throwable
	collision_mask = 1 | 4 | 32 # World | Enemy | Throwable
	contact_monitor = true
	max_contacts_reported = 6
	add_to_group(&"throwable")
	add_to_group(&"damageable")
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	_ensure_proximity_query()
	_mount_visual_if_needed()


func _exit_tree() -> void:
	if body_entered.is_connected(_on_body_entered):
		body_entered.disconnect(_on_body_entered)
	_proximity_query = null
	_proximity_shape = null


func _ensure_proximity_query() -> void:
	if _proximity_shape == null:
		_proximity_shape = SphereShape3D.new()
		_proximity_shape_alloc_count += 1
	_proximity_shape.radius = 2.2 if is_heavy_object else 1.05
	if _proximity_query == null:
		_proximity_query = PhysicsShapeQueryParameters3D.new()
		_proximity_query.shape = _proximity_shape
		_proximity_query.collision_mask = 4 # Layer 3: Enemy
	if is_inside_tree():
		_proximity_query.exclude = [get_rid()]


func get_cached_proximity_shape() -> SphereShape3D:
	return _proximity_shape


func get_proximity_shape_alloc_count() -> int:
	return _proximity_shape_alloc_count


func _mount_visual_if_needed() -> void:
	var slot: Node3D = get_node_or_null("VisualSlot") as Node3D
	if slot == null or visual_model_path.is_empty():
		return
	if slot.get_child_count() > 0:
		return
	if not ResourceLoader.exists(visual_model_path):
		return
	var inst: Node3D = DropinAssetLoader.load_normalized_scene(visual_model_path, visual_target_height)
	if inst != null:
		inst.name = "RemodeledVisual"
		slot.add_child(inst)


func can_be_grabbed() -> bool:
	return not _is_grabbed and not _is_destroyed


func is_grabbed() -> bool:
	return _is_grabbed


func grab(holder: Node3D) -> void:
	if holder == null or _is_destroyed:
		return
	_is_grabbed = true
	_is_thrown = false
	_holder = holder
	_thrower = null
	_throw_hit_ids.clear()
	_saved_collision_layer = collision_layer
	_saved_collision_mask = collision_mask
	freeze = true
	linear_velocity = Vector3.ZERO
	angular_velocity = Vector3.ZERO
	collision_layer = 0
	collision_mask = 0
	global_position = holder.global_position + holder.global_transform.basis * hold_local_offset


func release() -> void:
	if not _is_grabbed:
		return
	_is_grabbed = false
	_holder = null
	collision_layer = _saved_collision_layer
	collision_mask = _saved_collision_mask
	freeze = false


func throw_with_velocity(vel: Vector3, thrower: Node = null, bonus_damage: float = 0.0) -> void:
	if _is_destroyed:
		return
	if _is_grabbed:
		release()
	_is_thrown = true
	_thrower = thrower
	_bonus_throw_damage = maxf(bonus_damage, 0.0)
	_throw_elapsed = 0.0
	_throw_hit_ids.clear()
	freeze = false
	linear_velocity = vel
	angular_velocity = Vector3(vel.z * 0.18, vel.x * 0.12, -vel.x * 0.16)
	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"throw_whoosh", global_position, 0.85)


func _physics_process(delta: float) -> void:
	if _is_grabbed and _holder != null and is_instance_valid(_holder):
		global_position = _holder.global_position + _holder.global_transform.basis * hold_local_offset
		global_rotation.y = _holder.global_rotation.y
		return

	if _is_thrown:
		_throw_elapsed += delta
		var spd: float = linear_velocity.length()
		if spd >= throw_impact_min_speed:
			_check_thrown_proximity_impact(spd)
		if _throw_elapsed > 4.5 or (_throw_elapsed > 0.35 and spd < 2.2):
			_is_thrown = false
			_throw_hit_ids.clear()


func _check_thrown_proximity_impact(speed: float) -> void:
	var world: World3D = get_world_3d()
	if world == null or world.direct_space_state == null:
		return
	_ensure_proximity_query()
	_proximity_query.transform = global_transform
	var hits: Array[Dictionary] = world.direct_space_state.intersect_shape(_proximity_query, 8)
	for hit: Dictionary in hits:
		var collider_v: Variant = hit.get("collider", null)
		if collider_v is Node:
			_deliver_thrown_impact(collider_v as Node, speed)


func _on_body_entered(body: Node) -> void:
	if not _is_thrown or body == null or body == _thrower:
		return
	var spd: float = linear_velocity.length()
	if spd < throw_impact_min_speed:
		return
	_deliver_thrown_impact(body, spd)


func _deliver_thrown_impact(target: Node, speed: float) -> void:
	if target == null or target == self or target == _thrower:
		return
	var tid: int = target.get_instance_id()
	if _throw_hit_ids.has(tid):
		return
	if not target.is_in_group(&"damageable") or not target.has_method("apply_damage"):
		return
	_throw_hit_ids[tid] = true
	var speed_scale: float = clampf(speed / 18.0, 0.75, 2.2)
	var dmg_amount: float = (base_throw_damage + _bonus_throw_damage) * speed_scale
	var knock_dir: Vector3 = linear_velocity.normalized() if speed > 0.1 else Vector3.FORWARD
	var info: DamageInfo = DamageInfo.create(
		dmg_amount,
		_thrower if _thrower != null else self,
		&"player" if _thrower != null else &"neutral",
		global_position,
		knock_dir * clampf(speed * 0.65, 8.0, 24.0) + Vector3.UP * 4.5,
		&"blunt",
		0.75 if is_heavy_object else 0.4,
		0.055
	)
	target.call("apply_damage", info)
	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(
			&"car_crash_impact" if is_heavy_object else &"hammer_slam",
			global_position,
			clampf(speed / 22.0, 0.5, 1.0)
		)
		GameEventBus.instance.camera_shake_requested.emit(0.45 if is_heavy_object else 0.22)


func apply_damage(info: DamageInfo) -> void:
	if info == null or _is_destroyed:
		return
	current_hp = maxf(current_hp - info.amount, 0.0)
	if not _is_grabbed and info.knockback_impulse.length_squared() > 0.001:
		apply_central_impulse(info.knockback_impulse * mass * 0.45)
	if GameEventBus.instance != null:
		GameEventBus.instance.damage_dealt.emit(self, info.to_dict())
	if current_hp <= 0.0:
		_is_destroyed = true
		if GameEventBus.instance != null and is_heavy_object:
			GameEventBus.instance.vehicle_destroyed.emit(self, global_position)


func get_health_ratio() -> float:
	return clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)


func is_dead() -> bool:
	return _is_destroyed


func get_faction() -> StringName:
	return &"neutral"
