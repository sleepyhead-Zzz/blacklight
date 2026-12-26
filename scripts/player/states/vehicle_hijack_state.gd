class_name VehicleHijackState
extends PlayerState

## Player FSM state for Prototype vehicle hijacking & piloting (Tank, APC, Attack Helicopter).
## - Seamless Disguise Boarding: uncompromised military disguise (alert <= 1) on Tank/APC boards
##   directly into PILOTING with 0 alert/heat gain.
## - 18m Whipfist Air-Hijack: equipped Whipfist extends helicopter search up to 18.0m * whipfist_range_mult
##   and reels the player rapidly along a biomass tendril arc to HijackSocket.
## - Phase 1 (APPROACHING): Leaps or Whipfist-reels smoothly onto the target vehicle's HijackSocket.
## - Phase 2 (ON_HATCH): Perched on hatch — enter PILOT mode or rip & detonate the vehicle!
## - Phase 3 (PILOTING): Transfers WASD / jump / vehicle_descend / camera-aim / LMB / RMB to vehicle.

enum HijackPhase {
	APPROACHING,
	ON_HATCH,
	PILOTING,
}

@export var hijack_search_radius: float = 9.5
@export var whipfist_heli_hijack_radius: float = 18.0
@export var whipfist_reel_speed: float = 34.0
@export var whipfist_reel_min_duration: float = 0.20
@export var whipfist_reel_max_duration: float = 0.52
@export var whipfist_reel_arc_height: float = 2.2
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
var _is_disguise_board: bool = false
var _is_whipfist_reel: bool = false
var _active_approach_duration: float = 0.22
var _active_approach_arc: float = 1.6
var _whip_tendril_mesh: MeshInstance3D = null
var _whip_tendril_mat: StandardMaterial3D = null


func _exit_tree() -> void:
	_cleanup_whip_tendril()


func _unhandled_input(event: InputEvent) -> void:
	if state_machine == null or player == null or state_machine.current_state == self:
		return
	if event.is_echo() or not event.is_action_pressed(&"hijack"):
		return
	var cur_state: StringName = state_machine.get_current_state_name()
	if not (cur_state in Player.INTERRUPTIBLE_LOCOMOTION_STATES):
		return
	if not is_whipfist_equipped():
		return
	var candidate: Node3D = find_nearest_hijackable_vehicle()
	if candidate != null and _is_helicopter_node(candidate):
		state_machine.transition_to(&"VehicleHijackState", {"vehicle": candidate})
		if get_viewport() != null:
			get_viewport().set_input_as_handled()


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_phase_timer = 0.0
	_pending_destroy = false
	_pending_board = false
	_pending_eject = false
	_is_disguise_board = false
	_is_whipfist_reel = false
	_active_approach_duration = leap_duration
	_active_approach_arc = leap_arc_height
	_cleanup_whip_tendril()

	_immediate_pilot = bool(data.get("immediate_pilot", false))
	_auto_board_enabled = bool(data.get("auto_board", true))
	var force_overt: bool = bool(data.get("force_overt", false))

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

	# Seamless Disguise Boarding: uncompromised military disguise on ground military vehicle (Tank/APC).
	if not force_overt and can_disguise_board(candidate):
		_is_disguise_board = true
		_enter_piloting_phase()
		return

	# 18m Whipfist Air-Hijack: rapid biomass tendril reel to airborne helicopter HijackSocket.
	if _is_helicopter_node(candidate) and is_whipfist_equipped():
		var dist: float = player.global_position.distance_to(_get_socket_pos(candidate))
		_is_whipfist_reel = true
		_active_approach_duration = clampf(
			dist / maxf(whipfist_reel_speed, 5.0),
			whipfist_reel_min_duration,
			whipfist_reel_max_duration
		)
		_active_approach_arc = whipfist_reel_arc_height
		_spawn_whip_tendril()
		if GameEventBus.instance != null:
			GameEventBus.instance.sfx_requested.emit(&"whip_lash", player.global_position, 0.95)

	if _immediate_pilot:
		_enter_piloting_phase()


func exit() -> void:
	_cleanup_whip_tendril()
	if active_vehicle != null and is_instance_valid(active_vehicle):
		if phase == HijackPhase.PILOTING and active_vehicle.has_method("exit_pilot_mode"):
			active_vehicle.call("exit_pilot_mode")
		elif active_vehicle.has_method("cancel_hijack"):
			active_vehicle.call("cancel_hijack", player)

	_restore_player_body()
	active_vehicle = null
	phase = HijackPhase.APPROACHING
	_phase_timer = 0.0
	_is_disguise_board = false
	_is_whipfist_reel = false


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
	_cleanup_whip_tendril()
	if active_vehicle == null or not is_instance_valid(active_vehicle):
		return
	var vehicle_ref: Node3D = active_vehicle
	var launch_back: Vector3 = -player.get_camera_forward()
	if launch_back.length_squared() < 0.01:
		launch_back = Vector3.BACK

	# Clear active_vehicle BEFORE transition so exit() does not cancel/exit an already destroyed vehicle.
	active_vehicle = null
	_is_disguise_board = false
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
	_cleanup_whip_tendril()
	if active_vehicle == null or not is_instance_valid(active_vehicle):
		_return_to_locomotion()
		return

	var vehicle_ref: Node3D = active_vehicle
	var eject_pos: Vector3 = player.global_position + Vector3(2.8, 1.5, 0.0)
	var was_airborne_vehicle: bool = _is_helicopter_node(vehicle_ref)
	if phase == HijackPhase.PILOTING and vehicle_ref.has_method("exit_pilot_mode"):
		var pos_v: Variant = vehicle_ref.call("exit_pilot_mode")
		if pos_v is Vector3:
			eject_pos = pos_v as Vector3
	elif vehicle_ref.has_method("cancel_hijack"):
		vehicle_ref.call("cancel_hijack", player)

	active_vehicle = null
	_is_disguise_board = false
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


func is_whipfist_equipped() -> bool:
	if player != null and player.power_component != null:
		return player.power_component.active_offensive_id == &"whipfist"
	if BlacklightGameState.instance != null:
		return BlacklightGameState.instance.active_offensive_power == &"whipfist"
	return false


func get_effective_whipfist_hijack_range() -> float:
	var range_mult: float = maxf(BiomassPowerComponent.read_upgrade_modifier("whipfist_range_mult", 1.0), 0.5)
	return whipfist_heli_hijack_radius * range_mult


func can_disguise_board(vehicle: Node3D) -> bool:
	if vehicle == null or not is_instance_valid(vehicle) or player == null:
		return false
	if not _is_ground_military_vehicle(vehicle):
		return false

	var cur_alert: int = 0
	if AlertDirector.instance != null:
		cur_alert = maxi(cur_alert, AlertDirector.instance.alert_level)
	if BlacklightGameState.instance != null:
		cur_alert = maxi(cur_alert, BlacklightGameState.instance.alert_level)
	if cur_alert > 1:
		return false

	var is_disg: bool = false
	var disg_id: StringName = &"zero"
	var compromised: bool = false

	if player.disguise_component != null:
		is_disg = player.disguise_component.is_disguised
		disg_id = player.disguise_component.active_disguise_id
		compromised = player.disguise_component.disguise_compromised

	if BlacklightGameState.instance != null:
		if not is_disg and BlacklightGameState.instance.is_disguised:
			is_disg = true
			disg_id = BlacklightGameState.instance.active_disguise_id
		if BlacklightGameState.instance.stealth_state == &"compromised":
			compromised = true

	if not is_disg or compromised:
		return false
	return _is_military_disguise_id(disg_id)


func is_disguise_boarded() -> bool:
	return _is_disguise_board and phase == HijackPhase.PILOTING and active_vehicle != null and is_instance_valid(active_vehicle)


func is_whipfist_reeling() -> bool:
	return _is_whipfist_reel and phase == HijackPhase.APPROACHING


func was_whipfist_hijack() -> bool:
	return _is_whipfist_reel


func find_nearest_hijackable_vehicle() -> Node3D:
	var tree := get_tree()
	if tree == null or player == null:
		return null
	var whip_equipped: bool = is_whipfist_equipped()
	var whip_range: float = get_effective_whipfist_hijack_range() if whip_equipped else hijack_search_radius

	var best: Node3D = null
	var best_dist_sq: float = INF
	for n: Node in tree.get_nodes_in_group("hijackable"):
		if not (n is Node3D):
			continue
		var v: Node3D = n as Node3D
		if not _can_hijack_node(v):
			continue
		var allowed_radius: float = whip_range if (whip_equipped and _is_helicopter_node(v)) else hijack_search_radius
		var d_sq: float = player.global_position.distance_squared_to(v.global_position)
		if d_sq <= allowed_radius * allowed_radius and d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best = v
	return best


func _step_approaching() -> void:
	var socket_pos: Vector3 = _get_socket_pos(active_vehicle)
	var t: float = clampf(_phase_timer / maxf(_active_approach_duration, 0.01), 0.0, 1.0)
	var interp_t: float = (t * t * (3.0 - 2.0 * t)) if _is_whipfist_reel else t
	var pos: Vector3 = _leap_start_pos.lerp(socket_pos, interp_t)
	pos.y += sin(t * PI) * _active_approach_arc
	player.global_position = pos
	player.velocity = Vector3.ZERO

	if _is_whipfist_reel:
		_update_whip_tendril(pos + Vector3(0.0, 1.15, 0.0), socket_pos)

	if t >= 1.0:
		_cleanup_whip_tendril()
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
	_cleanup_whip_tendril()
	if active_vehicle == null or not is_instance_valid(active_vehicle):
		_return_to_locomotion()
		return

	if active_vehicle.has_method("enter_pilot_mode"):
		var ok: bool = false
		if active_vehicle is VehicleBase:
			ok = (active_vehicle as VehicleBase).enter_pilot_mode(player, _is_disguise_board)
		else:
			ok = bool(active_vehicle.call("enter_pilot_mode", player))
		if not ok:
			_return_to_locomotion()
			return

	phase = HijackPhase.PILOTING
	_phase_timer = 0.0
	if player.visual_root != null:
		player.visual_root.visible = false

	if active_vehicle.has_method("get_pilot_camera_anchor"):
		var anchor_v: Variant = active_vehicle.call("get_pilot_camera_anchor")
		if anchor_v is Vector3:
			player.global_position = anchor_v as Vector3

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
	if Input.is_action_pressed(&"vehicle_descend") or Input.is_action_pressed(&"defense_toggle"):
		vert_cmd -= 1.0

	var fire_primary: bool = Input.is_action_pressed(&"attack_light")
	var fire_secondary: bool = Input.is_action_pressed(&"attack_heavy")
	if _is_disguise_board and (fire_primary or fire_secondary):
		_is_disguise_board = false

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


func _spawn_whip_tendril() -> void:
	_cleanup_whip_tendril()
	if player == null or not is_inside_tree():
		return
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.035
	cyl.bottom_radius = 0.055
	cyl.height = 1.0
	cyl.radial_segments = 8

	# ART_BIBLE compliant wet obsidian-blood organic biomass whip (zero neon emission).
	_whip_tendril_mat = StandardMaterial3D.new()
	_whip_tendril_mat.albedo_color = Color(0.11, 0.035, 0.04, 1.0)
	_whip_tendril_mat.roughness = 0.24
	_whip_tendril_mat.metallic = 0.15
	_whip_tendril_mat.emission_enabled = false

	_whip_tendril_mesh = MeshInstance3D.new()
	_whip_tendril_mesh.name = "WhipHijackTendril"
	_whip_tendril_mesh.mesh = cyl
	_whip_tendril_mesh.material_override = _whip_tendril_mat
	_whip_tendril_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var host: Node = get_tree().current_scene if get_tree().current_scene != null else player.get_parent()
	if host != null:
		host.add_child(_whip_tendril_mesh)


func _update_whip_tendril(from_pos: Vector3, to_pos: Vector3) -> void:
	if _whip_tendril_mesh == null or not is_instance_valid(_whip_tendril_mesh):
		return
	var delta_v: Vector3 = to_pos - from_pos
	var dist: float = delta_v.length()
	if dist < 0.08:
		_whip_tendril_mesh.visible = false
		return
	_whip_tendril_mesh.visible = true
	var mid: Vector3 = (from_pos + to_pos) * 0.5
	var up_axis: Vector3 = delta_v / dist
	var ref: Vector3 = Vector3.FORWARD if absf(up_axis.dot(Vector3.FORWARD)) < 0.95 else Vector3.RIGHT
	var x_axis: Vector3 = ref.cross(up_axis).normalized()
	var z_axis: Vector3 = x_axis.cross(up_axis).normalized()
	var basis_scaled := Basis(x_axis, up_axis * dist, z_axis)
	_whip_tendril_mesh.global_transform = Transform3D(basis_scaled, mid)


func _cleanup_whip_tendril() -> void:
	if _whip_tendril_mesh != null and is_instance_valid(_whip_tendril_mesh):
		_whip_tendril_mesh.queue_free()
	_whip_tendril_mesh = null
	_whip_tendril_mat = null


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
	_cleanup_whip_tendril()
	var safe_pos: Vector3 = player.global_position + Vector3(0.0, 2.0, 0.0)
	active_vehicle = null
	_is_disguise_board = false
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
	_cleanup_whip_tendril()
	_restore_player_body()
	if player.is_on_floor():
		state_machine.transition_to(&"IdleState")
	else:
		state_machine.transition_to(&"FallState")


func _can_hijack_node(node: Node3D) -> bool:
	return node.has_method("can_be_hijacked") and bool(node.call("can_be_hijacked"))


func _is_vehicle_dead(node: Node3D) -> bool:
	return node.has_method("is_dead") and bool(node.call("is_dead"))


func _is_helicopter_node(node: Node3D) -> bool:
	if node is AttackHelicopter:
		return true
	if node is VehicleBase:
		return (node as VehicleBase).vehicle_type == &"helicopter"
	return false


func _is_ground_military_vehicle(node: Node3D) -> bool:
	if node is VehicleBase:
		var vt: StringName = (node as VehicleBase).vehicle_type
		return vt == &"tank" or vt == &"apc"
	return false


func _is_military_disguise_id(disguise_id: StringName) -> bool:
	var s: String = String(disguise_id).to_lower()
	return (
		s.begins_with("aegis")
		or s.begins_with("aegis")
		or s.contains("trooper")
		or s.contains("commander")
		or s.contains("heavy")
		or s.contains("marine")
		or s.contains("military")
		or s.contains("soldier")
	)


func _get_socket_pos(node: Node3D) -> Vector3:
	if node.has_method("get_hijack_socket_position"):
		var pos_v: Variant = node.call("get_hijack_socket_position")
		if pos_v is Vector3:
			return pos_v as Vector3
	return node.global_position + Vector3(0.0, 2.35, 0.0)
