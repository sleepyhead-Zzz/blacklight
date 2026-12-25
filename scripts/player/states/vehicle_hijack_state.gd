class_name VehicleHijackState
extends PlayerState

## Player FSM state for Prototype vehicle hijacking & piloting (Tank, APC, Attack Helicopter).
## Phase 1 (APPROACHING): Leaps Alex smoothly onto the target vehicle's HijackSocket.
## Phase 2 (ON_HATCH): Perched on hatch — player can enter PILOT mode (hijack / auto-board)
##                     OR rip the hatch & detonate the vehicle (attack/devastator), launching Alex clear!
## Phase 3 (PILOTING): Transfers WASD/vertical/mouse-aim/LMB/RMB weapons to the hijacked vehicle,
##                     hides Alex inside the armored cockpit, and cleanly ejects back to IdleState/FallState!

enum HijackPhase {
	APPROACHING,
	ON_HATCH,
	PILOTING,
}

@export var hijack_search_radius: float = 9.5
@export var leap_duration: float = 0.22
@export var leap_arc_height: float = 1.6
@export var hatch_decision_window: float = 0.45
@export var eject_debounce_time: float = 0.28
@export var destroy_launch_up_speed: float = 14.5
@export var destroy_launch_back_speed: float = 10.5
@export var air_eject_up_speed: float = 4.5

var phase: HijackPhase = HijackPhase.APPROACHING
var active_vehicle: Node3D = null

var _phase_timer: float = 0.0
var _leap_start_pos: Vector3 = Vector3.ZERO
var _saved_collision_layer: int = 2
var _saved_collision_mask: int = 1
var _immediate_pilot: bool = false
var _auto_board_enabled: bool = true
var _pending_destroy: bool = false
var _pending_board: bool = false
var _pending_eject: bool = false


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_phase_timer = 0.0
	_pending_destroy = false
	_pending_board = false
	_pending_eject = false
	_immediate_pilot = bool(data.get("immediate_pilot", false))
	_auto_board_enabled = bool(data.get("auto_board", true))

	var candidate: Node3D = null
	var passed_v: Variant = data.get("vehicle", null)
	if passed_v is Node3D:
		candidate = passed_v as Node3D
	if candidate == null:
		candidate = find_nearest_hijackable_vehicle()

	if candidate == null or not is_instance_valid(candidate) or not _can_hijack_node(candidate):
		active_vehicle = null
		_return_to_locomotion()
		return

	if candidate.has_method("begin_hijack"):
		var accepted: bool = bool(candidate.call("begin_hijack", player))
		if not accepted:
			active_vehicle = null
			_return_to_locomotion()
			return

	active_vehicle = candidate
	_saved_collision_layer = player.collision_layer
	_saved_collision_mask = player.collision_mask
	player.collision_layer = 0
	player.collision_mask = 0
	player.velocity = Vector3.ZERO
	_leap_start_pos = player.global_position
	phase = HijackPhase.APPROACHING

	if _immediate_pilot:
		_enter_piloting_phase()


func exit() -> void:
	if active_vehicle != null and is_instance_valid(active_vehicle):
		if phase == HijackPhase.PILOTING and active_vehicle.has_method("exit_pilot_mode"):
			active_vehicle.call("exit_pilot_mode")
		elif active_vehicle.has_method("cancel_hijack"):
			active_vehicle.call("cancel_hijack", player)

	_restore_player_body()
	active_vehicle = null
	phase = HijackPhase.APPROACHING
	_phase_timer = 0.0


func handle_input(event: InputEvent) -> void:
	if active_vehicle == null or not is_instance_valid(active_vehicle):
		return

	if phase == HijackPhase.ON_HATCH:
		if event.is_action_pressed(&"attack_light") or event.is_action_pressed(&"attack_heavy") or event.is_action_pressed(&"devastator"):
			_pending_destroy = true
		elif event.is_action_pressed(&"hijack") or event.is_action_pressed(&"grab"):
			_pending_board = true
	elif phase == HijackPhase.PILOTING:
		if _phase_timer >= eject_debounce_time and event.is_action_pressed(&"hijack"):
			_pending_eject = true


func physics_update(delta: float) -> void:
	if active_vehicle == null or not is_instance_valid(active_vehicle) or _is_vehicle_dead(active_vehicle):
		_emergency_eject()
		return

	_phase_timer += delta

	match phase:
		HijackPhase.APPROACHING:
			_step_approaching()
		HijackPhase.ON_HATCH:
			_step_on_hatch()
		HijackPhase.PILOTING:
			_step_piloting()


func trigger_hijack_destroy() -> void:
	if active_vehicle == null or not is_instance_valid(active_vehicle):
		return
	var vehicle_ref: Node3D = active_vehicle
	var launch_back: Vector3 = -player.get_camera_forward()
	if launch_back.length_squared() < 0.01:
		launch_back = Vector3.BACK

	# Clear active_vehicle BEFORE transition so exit() does not cancel/exit an already destroyed vehicle.
	active_vehicle = null
	if vehicle_ref.has_method("destroy_from_hijack"):
		vehicle_ref.call("destroy_from_hijack")

	_restore_player_body()
	player.velocity = launch_back.normalized() * destroy_launch_back_speed + Vector3.UP * destroy_launch_up_speed
	player.coyote_timer = 0.0
	state_machine.transition_to(&"FallState")


func trigger_board_now() -> void:
	if phase != HijackPhase.PILOTING and active_vehicle != null and is_instance_valid(active_vehicle):
		_enter_piloting_phase()


func trigger_eject() -> void:
	if active_vehicle == null or not is_instance_valid(active_vehicle):
		_return_to_locomotion()
		return

	var vehicle_ref: Node3D = active_vehicle
	var eject_pos: Vector3 = player.global_position + Vector3(2.8, 1.5, 0.0)
	var was_airborne_vehicle: bool = vehicle_ref is AttackHelicopter
	if phase == HijackPhase.PILOTING and vehicle_ref.has_method("exit_pilot_mode"):
		var pos_v: Variant = vehicle_ref.call("exit_pilot_mode")
		if pos_v is Vector3:
			eject_pos = pos_v as Vector3
	elif vehicle_ref.has_method("cancel_hijack"):
		vehicle_ref.call("cancel_hijack", player)

	active_vehicle = null
	_restore_player_body()
	player.global_position = eject_pos
	player.velocity = Vector3(0.0, air_eject_up_speed, 0.0) if (was_airborne_vehicle or eject_pos.y > 1.8) else Vector3.ZERO
	player.coyote_timer = 0.0
	player.refresh_air_dashes()

	if eject_pos.y <= 0.65 and not was_airborne_vehicle:
		state_machine.transition_to(&"IdleState")
	else:
		state_machine.transition_to(&"FallState")


func can_enter_hijack() -> bool:
	return find_nearest_hijackable_vehicle() != null


func find_nearest_hijackable_vehicle() -> Node3D:
	var tree := get_tree()
	if tree == null or player == null:
		return null
	var best: Node3D = null
	var best_dist_sq: float = hijack_search_radius * hijack_search_radius
	for n: Node in tree.get_nodes_in_group("hijackable"):
		if not (n is Node3D):
			continue
		var v: Node3D = n as Node3D
		if not _can_hijack_node(v):
			continue
		var d_sq: float = player.global_position.distance_squared_to(v.global_position)
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best = v
	return best


func _step_approaching() -> void:
	var socket_pos: Vector3 = _get_socket_pos(active_vehicle)
	var t: float = clampf(_phase_timer / maxf(leap_duration, 0.01), 0.0, 1.0)
	var pos: Vector3 = _leap_start_pos.lerp(socket_pos, t)
	pos.y += sin(t * PI) * leap_arc_height
	player.global_position = pos
	player.velocity = Vector3.ZERO

	if t >= 1.0:
		phase = HijackPhase.ON_HATCH
		_phase_timer = 0.0


func _step_on_hatch() -> void:
	player.global_position = _get_socket_pos(active_vehicle)
	player.velocity = Vector3.ZERO

	if _pending_destroy:
		_pending_destroy = false
		trigger_hijack_destroy()
		return

	if _pending_board or (_auto_board_enabled and _phase_timer >= hatch_decision_window):
		_pending_board = false
		_enter_piloting_phase()


func _enter_piloting_phase() -> void:
	if active_vehicle == null or not is_instance_valid(active_vehicle):
		_return_to_locomotion()
		return

	if active_vehicle.has_method("enter_pilot_mode"):
		var ok: bool = bool(active_vehicle.call("enter_pilot_mode", player))
		if not ok:
			_return_to_locomotion()
			return

	phase = HijackPhase.PILOTING
	_phase_timer = 0.0
	if player.visual_root != null:
		player.visual_root.visible = false

	var cam_off: Vector3 = Vector3(0.0, 2.2, 4.5)
	if active_vehicle is VehicleBase:
		cam_off = (active_vehicle as VehicleBase).camera_follow_offset
	player.set_camera_offset(Vector3(0.0, cam_off.y, 0.0))
	player.set_target_fov(get_config().base_fov + 3.0)


func _step_piloting() -> void:
	if _pending_eject:
		_pending_eject = false
		trigger_eject()
		return

	var move_vec: Vector2 = Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_backward")
	var vert_cmd: float = 0.0
	if Input.is_action_pressed(&"jump"):
		vert_cmd += 1.0
	if Input.is_action_pressed(&"defense_toggle") or Input.is_key_pressed(KEY_CTRL):
		vert_cmd -= 1.0

	var fire_primary: bool = Input.is_action_pressed(&"attack_light")
	var fire_secondary: bool = Input.is_action_pressed(&"attack_heavy")
	var aim_point: Vector3 = _compute_camera_aim_point()

	if active_vehicle.has_method("set_pilot_inputs"):
		active_vehicle.call("set_pilot_inputs", move_vec, vert_cmd, aim_point, fire_primary, fire_secondary, true)

	if active_vehicle.has_method("get_pilot_camera_anchor"):
		var anchor_v: Variant = active_vehicle.call("get_pilot_camera_anchor")
		if anchor_v is Vector3:
			player.global_position = anchor_v as Vector3
		else:
			player.global_position = active_vehicle.global_position
	else:
		player.global_position = active_vehicle.global_position
	player.velocity = Vector3.ZERO


func _compute_camera_aim_point() -> Vector3:
	var cam: Camera3D = player.camera
	if cam == null:
		return active_vehicle.global_position - active_vehicle.global_transform.basis.z * 60.0
	var origin: Vector3 = cam.global_position
	var fwd: Vector3 = -cam.global_transform.basis.z
	var fallback: Vector3 = origin + fwd * 90.0
	var world := player.get_world_3d()
	if world == null or world.direct_space_state == null:
		return fallback
	var exclude: Array[RID] = [player.get_rid()]
	if active_vehicle is CollisionObject3D:
		exclude.append((active_vehicle as CollisionObject3D).get_rid())
	var query := PhysicsRayQueryParameters3D.create(origin, origin + fwd * 140.0, 1 | 4 | 32, exclude)
	var hit: Dictionary = world.direct_space_state.intersect_ray(query)
	if not hit.is_empty():
		return hit["position"] as Vector3
	return fallback


func _emergency_eject() -> void:
	var safe_pos: Vector3 = player.global_position + Vector3(0.0, 2.0, 0.0)
	active_vehicle = null
	_restore_player_body()
	player.global_position = safe_pos
	player.velocity = Vector3(0.0, destroy_launch_up_speed * 0.7, 0.0)
	state_machine.transition_to(&"FallState")


func _restore_player_body() -> void:
	if player == null:
		return
	player.collision_layer = _saved_collision_layer
	player.collision_mask = _saved_collision_mask
	if player.visual_root != null:
		player.visual_root.visible = true
	player.reset_camera_offset()
	player.set_target_fov(get_config().base_fov)


func _return_to_locomotion() -> void:
	_restore_player_body()
	if player.is_on_floor():
		state_machine.transition_to(&"IdleState")
	else:
		state_machine.transition_to(&"FallState")


func _can_hijack_node(node: Node3D) -> bool:
	return node.has_method("can_be_hijacked") and bool(node.call("can_be_hijacked"))


func _is_vehicle_dead(node: Node3D) -> bool:
	return node.has_method("is_dead") and bool(node.call("is_dead"))


func _get_socket_pos(node: Node3D) -> Vector3:
	if node.has_method("get_hijack_socket_position"):
		var pos_v: Variant = node.call("get_hijack_socket_position")
		if pos_v is Vector3:
			return pos_v as Vector3
	return node.global_position + Vector3(0.0, 2.35, 0.0)
