class_name TargetingComponent
extends Node

## Manages Prototype hard Target Lock-On (Tab / MMB) and soft melee assist targeting
## across Layer 3 damageable/enemy actors within camera FOV and distance limits.

@export var lock_range: float = 34.0
@export var max_break_range: float = 44.0
@export var lock_cone_half_angle_deg: float = 60.0
@export var soft_target_range: float = 12.0

var locked_target: Node3D = null

var _player: Player = null


func _ready() -> void:
	var parent_node: Node = get_parent()
	if parent_node is Player:
		_player = parent_node as Player


func _physics_process(_delta: float) -> void:
	if locked_target == null:
		return
	if not _is_target_valid(locked_target, max_break_range):
		clear_lock()


func toggle_lock_on() -> Node3D:
	if locked_target != null:
		clear_lock()
		return null
	return acquire_lock()


func acquire_lock() -> Node3D:
	var best: Node3D = _find_best_target(lock_range, lock_cone_half_angle_deg)
	if best == null:
		# Fallback to 360-degree nearest enemy within half lock_range if nothing strictly inside cone.
		best = _find_best_target(lock_range * 0.6, 180.0)
	_set_locked_target(best)
	return locked_target


func clear_lock() -> void:
	_set_locked_target(null)


func get_locked_target() -> Node3D:
	if locked_target != null and not _is_target_valid(locked_target, max_break_range):
		clear_lock()
	return locked_target


func get_soft_target(max_dist: float = -1.0) -> Node3D:
	var current: Node3D = get_locked_target()
	if current != null:
		return current
	var r: float = soft_target_range if max_dist <= 0.0 else max_dist
	return _find_best_target(r, 80.0)


func _set_locked_target(target: Node3D) -> void:
	if locked_target == target:
		return
	locked_target = target
	if GameEventBus.instance != null:
		GameEventBus.instance.target_lock_changed.emit(locked_target)


func _is_target_valid(target: Node3D, max_dist: float) -> bool:
	if target == null or not is_instance_valid(target) or not target.is_inside_tree():
		return false
	if target == _player:
		return false
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		return false
	if _player != null:
		if _player.global_position.distance_to(target.global_position) > max_dist:
			return false
	return true


func _find_best_target(max_dist: float, half_cone_deg: float) -> Node3D:
	if _player == null or not is_inside_tree():
		return null
	var origin: Vector3 = _player.global_position + Vector3.UP * 1.1
	var cam_fwd: Vector3 = _player.get_camera_forward()
	var min_dot: float = -1.0 if half_cone_deg >= 179.0 else cos(deg_to_rad(half_cone_deg))

	var candidates: Array[Node] = []
	for grp: StringName in [&"enemy", &"ai_actor", &"damageable"]:
		for node: Node in get_tree().get_nodes_in_group(grp):
			if node is Node3D and not (node in candidates):
				candidates.append(node)

	var best_target: Node3D = null
	var best_score: float = INF
	for c: Node in candidates:
		var n3: Node3D = c as Node3D
		if n3 == null or n3 == _player:
			continue
		# Skip inanimate throwable crates/cars unless specifically targeted elsewhere; prioritize Layer 3 enemies/vehicles/landmarks.
		if n3.is_in_group(&"throwable") and not n3.is_in_group(&"enemy") and not n3.is_in_group(&"ai_actor"):
			continue
		if not _is_target_valid(n3, max_dist):
			continue
		var to_target: Vector3 = (n3.global_position + Vector3.UP * 0.9) - origin
		var dist: float = to_target.length()
		if dist < 0.05 or dist > max_dist:
			continue
		var horiz_dir: Vector3 = Vector3(to_target.x, 0.0, to_target.z)
		var dot_val: float = 1.0
		if horiz_dir.length_squared() > 0.001:
			dot_val = cam_fwd.dot(horiz_dir.normalized())
		if dot_val < min_dot:
			continue
		# Favor center-screen alignment and closer distance.
		var angle_penalty: float = (1.0 - dot_val) * 14.0
		var score: float = dist + angle_penalty
		if score < best_score:
			best_score = score
			best_target = n3

	return best_target
