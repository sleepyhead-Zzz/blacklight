class_name Player
extends CharacterBody3D

## Thin CharacterBody3D facade owning rig nodes, camera orbit, FOV smoothing, timers, wall sensors,
## decoupled combat/power/health/targeting components, and strict FSM delegation.
## Collision contract (IMMUTABLE): Layer 2 (Player), Mask 1 (World).

@export var config: PlayerMovementConfig = preload("res://resources/default_player_movement.tres")
@export var capture_mouse_on_ready: bool = true

@onready var body_pivot: Node3D = $BodyPivot
@onready var visual_root: Node3D = $BodyPivot/VisualRoot
@onready var visual_rig: Node3D = $BodyPivot/VisualRoot
@onready var grab_hold_point: Marker3D = $BodyPivot/GrabHoldPoint
@onready var combat_component: PlayerCombatComponent = $BodyPivot/PlayerCombatComponent
@onready var camera_pivot: Node3D = $CameraPivot
@onready var spring_arm: SpringArm3D = $CameraPivot/SpringArm3D
@onready var camera: Camera3D = $CameraPivot/Camera3D
@onready var wall_ray_chest: RayCast3D = $BodyPivot/WallRayChest
@onready var wall_ray_foot: RayCast3D = $BodyPivot/WallRayFoot
@onready var hurtbox_area: Area3D = $PlayerHurtbox
@onready var grab_sensor: Area3D = $GrabTargetSensor
@onready var health_component: PlayerHealthComponent = $PlayerHealthComponent
@onready var power_component: BiomassPowerComponent = $BiomassPowerComponent
@onready var targeting_component: TargetingComponent = $TargetingComponent
@onready var hitstop_controller: HitstopController = $HitstopController
@onready var state_machine: StateMachine = $StateMachine

const INTERRUPTIBLE_LOCOMOTION_STATES: Array[StringName] = [
	&"IdleState",
	&"MoveState",
	&"SprintState",
	&"JumpState",
	&"FallState",
	&"GlideState",
]

var coyote_timer: float = 0.0
var jump_buffer_timer: float = 0.0
var wall_reattach_timer: float = 0.0
var jump_charge_ratio: float = 0.0
var air_horizontal_speed_cap: float = 7.5
var air_dashes_remaining: int = 1
var air_dash_cooldown_timer: float = 0.0
var last_impact_speed: float = 0.0
var comfort_mode_enabled: bool = false

var _camera_pitch: float = 0.0
var _target_fov: float = 78.0
var _target_fov_lerp_speed: float = 4.0
var _target_camera_offset: Vector3 = Vector3.ZERO
var _current_camera_offset: Vector3 = Vector3.ZERO
var _camera_follow_lag: Vector3 = Vector3.ZERO
var _prev_player_pos: Vector3 = Vector3.ZERO
var _current_spring_length: float = 5.0
var _physics_ticks: int = 0
var _camera_trauma: float = 0.0
var _shake_time: float = 0.0
var _is_automated_capture: bool = false
var _glide_toggle_queued: bool = false


func _ready() -> void:
	add_to_group(&"player")
	add_to_group(&"damageable")
	if config == null:
		config = PlayerMovementConfig.new()
	_apply_config_to_nodes()
	_attach_optional_sibling_systems()
	if power_component != null and visual_root != null and visual_root.has_method("sync_power_visuals"):
		visual_root.call("sync_power_visuals", power_component.active_offensive_id, power_component.active_defensive_id)

	_is_automated_capture = _detect_automated_capture()
	if capture_mouse_on_ready and not _is_automated_capture and DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	if GameEventBus.instance != null and not GameEventBus.instance.camera_shake_requested.is_connected(_on_camera_shake_requested):
		GameEventBus.instance.camera_shake_requested.connect(_on_camera_shake_requested)
	_emit_telemetry()


func _exit_tree() -> void:
	if GameEventBus.instance != null and GameEventBus.instance.camera_shake_requested.is_connected(_on_camera_shake_requested):
		GameEventBus.instance.camera_shake_requested.disconnect(_on_camera_shake_requested)


func _attach_optional_sibling_systems() -> void:
	# Dynamically attach optional sibling Wave 3A/4B components & states if present on disk,
	# preserving zero file-ownership collisions across parallel tracks.
	var disguise_path: String = "res://scripts/player/components/disguise_stealth_component.gd"
	if get_node_or_null("DisguiseStealthComponent") == null and ResourceLoader.exists(disguise_path):
		var d_script: GDScript = ResourceLoader.load(disguise_path) as GDScript
		if d_script != null and d_script.can_instantiate():
			var d_node: Node = d_script.new() as Node
			if d_node != null:
				d_node.name = "DisguiseStealthComponent"
				add_child(d_node)

	var added_state: bool = false
	var optional_states: Dictionary = {
		"ConsumeState": "res://scripts/player/states/consume_state.gd",
		"VehicleHijackState": "res://scripts/player/states/vehicle_hijack_state.gd",
	}
	for state_name_v: Variant in optional_states.keys():
		var state_name: String = str(state_name_v)
		var script_path: String = str(optional_states[state_name])
		if state_machine != null and state_machine.get_node_or_null(state_name) == null and ResourceLoader.exists(script_path):
			var st_script: GDScript = ResourceLoader.load(script_path) as GDScript
			if st_script != null and st_script.can_instantiate():
				var st_inst: Variant = st_script.new()
				if st_inst is State:
					var st_node: State = st_inst as State
					st_node.name = state_name
					if st_node is PlayerState:
						(st_node as PlayerState).player = self
					state_machine.add_child(st_node)
					added_state = true
	if added_state and state_machine != null:
		state_machine._register_states()


func _detect_automated_capture() -> bool:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg: String in all_args:
		if arg == "--capture" or arg.begins_with("--capture-scenario="):
			return true
	return false


func _apply_config_to_nodes() -> void:
	camera_pivot.position = Vector3(0.0, config.camera_pivot_height, 0.0)
	_camera_pitch = clampf(
		deg_to_rad(config.camera_initial_pitch_deg),
		deg_to_rad(config.camera_min_pitch_deg),
		deg_to_rad(config.camera_max_pitch_deg)
	)
	camera_pivot.rotation.x = _camera_pitch
	camera_pivot.rotation.z = 0.0
	spring_arm.spring_length = config.camera_spring_length
	_current_spring_length = config.camera_spring_length
	camera.position = Vector3(0.0, 0.0, _current_spring_length)
	camera.rotation = Vector3.ZERO
	camera.fov = config.base_fov
	_target_fov = config.base_fov
	_target_fov_lerp_speed = config.fov_lerp_speed
	_prev_player_pos = global_position
	_camera_follow_lag = Vector3.ZERO
	comfort_mode_enabled = config.comfort_mode_default
	air_horizontal_speed_cap = config.move_speed
	air_dashes_remaining = config.air_dash_max_charges

	wall_ray_chest.position.y = config.wall_ray_chest_height
	wall_ray_chest.target_position = Vector3(0.0, 0.0, -config.wall_ray_length)
	wall_ray_foot.position.y = config.wall_ray_foot_height
	wall_ray_foot.target_position = Vector3(0.0, 0.0, -config.wall_ray_length)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"toggle_mouse_capture"):
		_toggle_mouse_capture()
		return

	if event.is_action_pressed(&"toggle_comfort_mode"):
		toggle_comfort_mode()
		return

	if event is InputEventMouseMotion and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		var motion := event as InputEventMouseMotion
		_apply_camera_look(motion.relative)

	if event.is_action_pressed(&"jump") and not event.is_echo():
		jump_buffer_timer = config.jump_buffer_time
		_glide_toggle_queued = not _glide_toggle_queued

	if _handle_power_and_target_inputs(event):
		return

	if _handle_action_state_inputs(event):
		return

	state_machine.handle_input(event)


func _handle_power_and_target_inputs(event: InputEvent) -> bool:
	if event.is_echo():
		return false
	if power_component != null:
		if event.is_action_pressed(&"power_slot_1"):
			power_component.toggle_offensive_slot(0)
			return true
		if event.is_action_pressed(&"power_slot_2"):
			power_component.toggle_offensive_slot(1)
			return true
		if event.is_action_pressed(&"power_slot_3"):
			power_component.toggle_offensive_slot(2)
			return true
		if event.is_action_pressed(&"power_slot_4"):
			power_component.toggle_offensive_slot(3)
			return true
		if event.is_action_pressed(&"power_slot_5"):
			power_component.toggle_offensive_slot(4)
			return true
		if event.is_action_pressed(&"defense_toggle"):
			power_component.toggle_defense_power()
			return true
		if event.is_action_pressed(&"vision_toggle"):
			power_component.cycle_vision_mode()
			return true
	if targeting_component != null and event.is_action_pressed(&"target_lock"):
		targeting_component.toggle_lock_on()
		return true
	return false


func _handle_action_state_inputs(event: InputEvent) -> bool:
	if event.is_echo() or state_machine == null:
		return false
	var cur_state: StringName = state_machine.get_current_state_name()
	if not (cur_state in INTERRUPTIBLE_LOCOMOTION_STATES):
		return false

	if event.is_action_pressed(&"devastator"):
		if not is_on_floor() and has_glide_clearance() and state_machine.has_state(&"GroundPoundState"):
			state_machine.transition_to(&"GroundPoundState")
			return true
		if is_on_floor() and health_component != null and health_component.can_use_devastator() and state_machine.has_state(&"DevastatorState"):
			state_machine.transition_to(&"DevastatorState", {"devastator_id": &"groundspike_graveyard"})
			return true
		return false

	if event.is_action_pressed(&"attack_light"):
		if state_machine.has_state(&"AttackState"):
			state_machine.transition_to(&"AttackState", {"attack_type": &"light", "combo_step": 1})
			return true

	if event.is_action_pressed(&"attack_heavy"):
		if not is_on_floor() and has_glide_clearance() and state_machine.has_state(&"GroundPoundState"):
			state_machine.transition_to(&"GroundPoundState")
			return true
		if state_machine.has_state(&"AttackState"):
			state_machine.transition_to(&"AttackState", {"attack_type": &"heavy", "combo_step": 1})
			return true

	if event.is_action_pressed(&"consume"):
		var victim: Node3D = find_nearest_consumable()
		if victim != null:
			var dist: float = global_position.distance_to(victim.global_position)
			if dist > 3.4 and state_machine.has_state(&"GrabState"):
				state_machine.transition_to(&"GrabState", {"target": victim, "auto_consume": true})
				return true
			if state_machine.has_state(&"ConsumeState"):
				state_machine.transition_to(&"ConsumeState", {"target": victim})
				return true
			if state_machine.has_state(&"GrabState"):
				state_machine.transition_to(&"GrabState", {"target": victim})
				return true

	if event.is_action_pressed(&"hijack"):
		var veh: Node3D = find_nearest_hijackable()
		if veh != null and state_machine.has_state(&"VehicleHijackState"):
			state_machine.transition_to(&"VehicleHijackState", {"vehicle": veh})
			return true

	if event.is_action_pressed(&"grab"):
		var grabbable: Node3D = find_nearest_grabbable()
		if grabbable != null and state_machine.has_state(&"GrabState"):
			state_machine.transition_to(&"GrabState", {"target": grabbable})
			return true

	return false


func _process(delta: float) -> void:
	state_machine.update(delta)


func _physics_process(delta: float) -> void:
	if is_on_floor():
		coyote_timer = config.coyote_time
	else:
		coyote_timer = maxf(coyote_timer - delta, 0.0)

	wall_reattach_timer = maxf(wall_reattach_timer - delta, 0.0)
	air_dash_cooldown_timer = maxf(air_dash_cooldown_timer - delta, 0.0)
	if Input.is_action_just_pressed(&"jump"):
		jump_buffer_timer = config.jump_buffer_time

	state_machine.physics_update(delta)

	_glide_toggle_queued = false
	jump_buffer_timer = maxf(jump_buffer_timer - delta, 0.0)
	_physics_ticks += 1

	var effective_target_fov := config.base_fov if comfort_mode_enabled else _target_fov
	var fov_weight := 1.0 - exp(-_target_fov_lerp_speed * delta)
	camera.fov = lerpf(camera.fov, effective_target_fov, fov_weight)

	var frame_disp := global_position - _prev_player_pos
	_prev_player_pos = global_position
	if frame_disp.length_squared() <= 16.0:
		_camera_follow_lag -= frame_disp
		var max_lag := maxf(config.camera_follow_max_lag, 0.0)
		if max_lag <= 0.0001:
			_camera_follow_lag = Vector3.ZERO
		elif _camera_follow_lag.length() > max_lag:
			_camera_follow_lag = _camera_follow_lag.normalized() * max_lag
	else:
		_camera_follow_lag = Vector3.ZERO
	var follow_weight := 1.0 - exp(-config.camera_follow_damping * delta)
	_camera_follow_lag = _camera_follow_lag.lerp(Vector3.ZERO, follow_weight)

	var cam_offset_weight := 1.0 - exp(-config.wall_camera_offset_lerp_speed * delta)
	_current_camera_offset = _current_camera_offset.lerp(_target_camera_offset, cam_offset_weight)
	camera_pivot.position = Vector3(0.0, config.camera_pivot_height, 0.0) + _current_camera_offset + _camera_follow_lag

	_update_spring_arm_damping(delta)
	_update_lock_on_camera_assist(delta)
	_update_camera_shake(delta)
	# Strictly lock camera roll to zero in all states (banking/tilt lives exclusively on VisualRoot).
	camera_pivot.rotation.z = 0.0
	camera.rotation.z = 0.0
	_emit_telemetry()


func apply_damage(info: DamageInfo) -> void:
	if info == null or health_component == null:
		return
	var dmg_red: float = power_component.get_damage_reduction() if power_component != null else 0.0
	var is_blocked: bool = false
	var has_direction: bool = (info.source is Node3D and is_instance_valid(info.source)) or not info.hit_position.is_zero_approx()
	if has_direction and power_component != null and power_component.active_defensive_id == &"shield":
		var attacker_pos: Vector3 = (info.source as Node3D).global_position if (info.source is Node3D and is_instance_valid(info.source)) else info.hit_position
		var to_attacker: Vector3 = attacker_pos - global_position
		to_attacker.y = 0.0
		if to_attacker.length_squared() < 0.001 or get_body_forward().dot(to_attacker.normalized()) >= -0.15:
			dmg_red = config.shield_frontal_damage_reduction if config != null else 0.72
			is_blocked = true
	health_component.apply_damage(info, dmg_red, is_blocked)


func get_health_ratio() -> float:
	return health_component.get_health_ratio() if health_component != null else 1.0


func is_dead() -> bool:
	return health_component.is_dead() if health_component != null else false


func get_faction() -> StringName:
	return &"player"


func set_disguise_visual(model_path: String) -> bool:
	if visual_root != null and visual_root.has_method("swap_disguise_model"):
		return bool(visual_root.call("swap_disguise_model", model_path))
	return false


func find_nearest_grabbable(max_radius: float = -1.0) -> Node3D:
	var resolved_radius: float = max_radius
	if resolved_radius <= 0.0:
		if power_component != null and power_component.active_offensive_id == &"whipfist" and config != null:
			resolved_radius = config.whipfist_grab_range
		else:
			resolved_radius = 3.8
	var best_throwable: Node3D = _find_nearest_in_group(&"throwable", resolved_radius, "can_be_grabbed")
	if best_throwable != null:
		return best_throwable
	return find_nearest_consumable(resolved_radius)


func find_nearest_consumable(max_radius: float = -1.0) -> Node3D:
	var resolved_radius: float = max_radius
	if resolved_radius <= 0.0:
		if power_component != null and power_component.active_offensive_id == &"whipfist" and config != null:
			resolved_radius = config.whipfist_grab_range
		else:
			resolved_radius = 3.4
	return _find_nearest_in_group(&"consumable", resolved_radius, "can_be_consumed")


func find_nearest_hijackable(max_radius: float = 6.5) -> Node3D:
	return _find_nearest_in_group(&"hijackable", max_radius, "can_be_hijacked")


func _find_nearest_in_group(group_name: StringName, max_radius: float, gate_method: String) -> Node3D:
	if not is_inside_tree():
		return null
	var best: Node3D = null
	var best_dist_sq: float = max_radius * max_radius
	for node: Node in get_tree().get_nodes_in_group(group_name):
		if not (node is Node3D) or node == self:
			continue
		var n3: Node3D = node as Node3D
		if not is_instance_valid(n3) or not n3.is_inside_tree():
			continue
		if not gate_method.is_empty() and n3.has_method(gate_method) and not bool(n3.call(gate_method)):
			continue
		var d2: float = global_position.distance_squared_to(n3.global_position)
		if d2 <= best_dist_sq:
			best_dist_sq = d2
			best = n3
	return best


func _toggle_mouse_capture() -> void:
	if DisplayServer.get_name() == "headless":
		return
	if Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	else:
		Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func _apply_camera_look(relative: Vector2) -> void:
	camera_pivot.rotation.y -= relative.x * config.mouse_sensitivity
	_camera_pitch = clampf(
		_camera_pitch - relative.y * config.mouse_sensitivity,
		deg_to_rad(config.camera_min_pitch_deg),
		deg_to_rad(config.camera_max_pitch_deg)
	)
	camera_pivot.rotation.x = _camera_pitch
	camera_pivot.rotation.z = 0.0


func toggle_comfort_mode() -> void:
	set_comfort_mode(not comfort_mode_enabled)


func set_comfort_mode(enabled: bool) -> void:
	if comfort_mode_enabled == enabled:
		return
	comfort_mode_enabled = enabled
	if comfort_mode_enabled:
		if camera != null:
			camera.fov = config.base_fov
		_camera_trauma *= clampf(config.comfort_mode_shake_multiplier, 0.0, 1.0)
	if GameEventBus.instance != null:
		GameEventBus.instance.comfort_mode_toggled.emit(comfort_mode_enabled)
	_emit_telemetry()


func _update_spring_arm_damping(delta: float) -> void:
	if spring_arm == null or camera == null:
		return
	var desired_length := config.camera_spring_length
	if _physics_ticks > 1:
		var hit_len := spring_arm.get_hit_length()
		desired_length = clampf(hit_len, 0.35, config.camera_spring_length)
	var rate := config.camera_spring_in_damping if desired_length < _current_spring_length else config.camera_spring_out_damping
	var weight := 1.0 - exp(-rate * delta)
	_current_spring_length = lerpf(_current_spring_length, desired_length, weight)
	camera.position = Vector3(0.0, 0.0, _current_spring_length)


func _update_lock_on_camera_assist(delta: float) -> void:
	if comfort_mode_enabled or targeting_component == null or camera_pivot == null or config == null:
		return
	var locked: Node3D = targeting_component.get_locked_target()
	if locked == null or not is_instance_valid(locked):
		return
	var to_target: Vector3 = locked.global_position - global_position
	to_target.y = 0.0
	if to_target.length_squared() < 0.04:
		return
	var desired_dir: Vector3 = to_target.normalized()
	var target_yaw: float = atan2(-desired_dir.x, -desired_dir.z)
	var blend: float = 1.0 - exp(-config.lock_on_camera_assist_speed * delta)
	camera_pivot.rotation.y = lerp_angle(camera_pivot.rotation.y, target_yaw, blend)
	camera_pivot.rotation.z = 0.0


func set_target_fov(target_fov: float, lerp_speed: float = -1.0) -> void:
	_target_fov = target_fov
	_target_fov_lerp_speed = config.fov_lerp_speed if lerp_speed <= 0.0 else lerp_speed


func set_camera_offset(world_offset: Vector3) -> void:
	_target_camera_offset = world_offset


func reset_camera_offset() -> void:
	_target_camera_offset = Vector3.ZERO
	_current_camera_offset = Vector3.ZERO
	_camera_follow_lag = Vector3.ZERO
	_prev_player_pos = global_position
	_current_spring_length = config.camera_spring_length
	if camera_pivot != null:
		camera_pivot.position = Vector3(0.0, config.camera_pivot_height, 0.0)
		camera_pivot.rotation.z = 0.0
	if camera != null:
		camera.position = Vector3(0.0, 0.0, _current_spring_length)
		camera.rotation.z = 0.0


func reset_visual_pose() -> void:
	if visual_root != null:
		visual_root.transform = Transform3D(Basis.IDENTITY, Vector3(0.0, 0.9, 0.0))


func _on_camera_shake_requested(trauma: float) -> void:
	var scaled_trauma := maxf(trauma, 0.0)
	if comfort_mode_enabled:
		scaled_trauma *= clampf(config.comfort_mode_shake_multiplier, 0.0, 1.0)
	_camera_trauma = clampf(_camera_trauma + scaled_trauma, 0.0, 1.0)


func reset_camera_shake() -> void:
	_camera_trauma = 0.0
	_shake_time = 0.0
	if camera != null:
		camera.h_offset = 0.0
		camera.v_offset = 0.0
		camera.rotation.z = 0.0


func _update_camera_shake(delta: float) -> void:
	if camera == null:
		return
	if _camera_trauma <= 0.001:
		if _camera_trauma > 0.0:
			reset_camera_shake()
		camera.rotation.z = 0.0
		return
	_shake_time += delta * config.camera_shake_frequency
	var shake := _camera_trauma * _camera_trauma
	camera.h_offset = sin(_shake_time * 1.0) * config.camera_shake_max_offset * shake
	camera.v_offset = cos(_shake_time * 1.37) * config.camera_shake_max_offset * shake
	camera.rotation.z = 0.0
	_camera_trauma *= exp(-config.camera_shake_decay_rate * delta)
	if _camera_trauma <= 0.001:
		reset_camera_shake()


func get_camera_relative_direction() -> Vector3:
	var input_vec := Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_backward")
	if input_vec.is_zero_approx():
		return Vector3.ZERO
	var yaw_basis := Basis(Vector3.UP, camera_pivot.global_rotation.y)
	var world_dir := yaw_basis * Vector3(input_vec.x, 0.0, input_vec.y)
	world_dir.y = 0.0
	return world_dir.normalized()


func get_body_forward() -> Vector3:
	var fwd := -body_pivot.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return Vector3.FORWARD
	return fwd.normalized()


func get_camera_forward() -> Vector3:
	var fwd := -camera_pivot.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return get_body_forward()
	return fwd.normalized()


func is_jump_requested() -> bool:
	return jump_buffer_timer > 0.0 or Input.is_action_just_pressed(&"jump")


func is_jump_held() -> bool:
	return Input.is_action_pressed(&"jump")


func is_glide_toggle_requested() -> bool:
	return _glide_toggle_queued


func consume_glide_toggle() -> void:
	_glide_toggle_queued = false
	jump_buffer_timer = 0.0


func is_sprint_pressed() -> bool:
	return Input.is_action_pressed(&"sprint")


func is_air_dash_requested() -> bool:
	return Input.is_action_just_pressed(&"sprint")


func can_air_dash() -> bool:
	return air_dashes_remaining > 0 and air_dash_cooldown_timer <= 0.0


func consume_air_dash() -> void:
	air_dashes_remaining = maxi(air_dashes_remaining - 1, 0)
	air_dash_cooldown_timer = config.air_dash_cooldown


func refresh_air_dashes() -> void:
	air_dashes_remaining = config.air_dash_max_charges


func has_glide_clearance() -> bool:
	var world := get_world_3d()
	if world == null or world.direct_space_state == null:
		return not is_on_floor()
	var origin := global_position + Vector3(0.0, 0.1, 0.0)
	var target := origin + Vector3.DOWN * (config.glide_min_height + 0.1)
	var query := PhysicsRayQueryParameters3D.create(origin, target, 1, [get_rid()])
	var hit := world.direct_space_state.intersect_ray(query)
	return hit.is_empty()


func notify_landing(impact_vy: float) -> void:
	refresh_air_dashes()
	var impact_speed := absf(minf(impact_vy, 0.0))
	last_impact_speed = impact_speed
	if impact_speed >= config.heavy_land_speed_threshold:
		var denom := maxf(config.heavy_land_max_speed - config.heavy_land_speed_threshold, 0.001)
		var impact_ratio := clampf((impact_speed - config.heavy_land_speed_threshold) / denom, 0.05, 1.0)
		var trauma := lerpf(config.heavy_land_min_trauma, config.heavy_land_max_trauma, impact_ratio)
		if GameEventBus.instance != null:
			GameEventBus.instance.player_heavy_landed.emit(global_position, impact_ratio)
			GameEventBus.instance.camera_shake_requested.emit(trauma)


func consume_jump_buffer() -> void:
	jump_buffer_timer = 0.0


func has_coyote_time() -> bool:
	return coyote_timer > 0.0


func consume_coyote_time() -> void:
	coyote_timer = 0.0


func start_wall_reattach_cooldown() -> void:
	wall_reattach_timer = config.wall_reattach_cooldown


func compute_jump_velocity_for_height(height: float) -> float:
	var jump_mult: float = power_component.get_jump_height_multiplier() if power_component != null else 1.0
	return sqrt(maxf(2.0 * config.gravity * height * jump_mult, 0.0))


func apply_horizontal_velocity(target_horizontal: Vector3, accel: float, delta: float) -> void:
	var speed_mult: float = power_component.get_move_speed_multiplier() if power_component != null else 1.0
	var scaled_target: Vector3 = target_horizontal * speed_mult
	var current := Vector3(velocity.x, 0.0, velocity.z)
	var next := current.move_toward(scaled_target, accel * delta)
	velocity.x = next.x
	velocity.z = next.z


func apply_sprint_horizontal_velocity(target_horizontal: Vector3, delta: float) -> void:
	var speed_mult: float = power_component.get_move_speed_multiplier() if power_component != null else 1.0
	var scaled_target: Vector3 = target_horizontal * speed_mult
	var current := Vector3(velocity.x, 0.0, velocity.z)
	var blend := 1.0 - exp(-config.sprint_accel_rate * delta)
	var next := current.lerp(scaled_target, blend)
	velocity.x = next.x
	velocity.z = next.z


func apply_gravity(delta: float, multiplier: float = 1.0) -> void:
	if not is_on_floor():
		velocity.y = maxf(velocity.y - config.gravity * multiplier * delta, -config.max_fall_speed)
	elif velocity.y < 0.0:
		velocity.y = 0.0


func rotate_body_toward(direction: Vector3, delta: float, turn_rate: float = -1.0) -> void:
	if direction.length_squared() < 0.0001:
		return
	var rate := config.turn_speed if turn_rate < 0.0 else turn_rate
	var target_yaw := atan2(-direction.x, -direction.z)
	body_pivot.rotation.y = lerp_angle(
		body_pivot.rotation.y,
		target_yaw,
		clampf(rate * delta, 0.0, 1.0)
	)


func get_horizontal_speed() -> float:
	return Vector2(velocity.x, velocity.z).length()


func get_wall_sensor_state() -> Dictionary:
	var chest_hit := wall_ray_chest.is_colliding()
	var foot_hit := wall_ray_foot.is_colliding()
	var normal := Vector3.ZERO
	if chest_hit:
		normal = wall_ray_chest.get_collision_normal()
	elif foot_hit:
		normal = wall_ray_foot.get_collision_normal()
	return {
		"chest_hit": chest_hit,
		"foot_hit": foot_hit,
		"any_hit": chest_hit or foot_hit,
		"normal": normal,
	}


func can_start_wall_sprint(approach_speed: float = -1.0) -> bool:
	if wall_reattach_timer > 0.0:
		return false
	if not is_sprint_pressed():
		return false
	var input_dir := get_camera_relative_direction()
	if input_dir.is_zero_approx():
		return false
	var speed := approach_speed if approach_speed >= 0.0 else get_horizontal_speed()
	if speed < config.wall_sprint_min_speed:
		return false
	var wall := get_wall_sensor_state()
	if not (bool(wall["chest_hit"]) and bool(wall["foot_hit"])):
		return false
	var normal: Vector3 = wall["normal"]
	normal.y = 0.0
	if normal.length_squared() < 0.0001:
		return false
	normal = normal.normalized()
	var pushing_wall := input_dir.dot(normal) < config.wall_entry_dot_threshold
	var facing_wall := get_body_forward().dot(normal) < config.wall_entry_dot_threshold
	return pushing_wall or facing_wall


func can_vault_low_obstacle() -> bool:
	if wall_ray_foot == null or wall_ray_chest == null or config == null:
		return false
	wall_ray_foot.force_raycast_update()
	wall_ray_chest.force_raycast_update()
	if not wall_ray_foot.is_colliding() or wall_ray_chest.is_colliding():
		return false

	var foot_normal: Vector3 = wall_ray_foot.get_collision_normal()
	if absf(foot_normal.y) > 0.45:
		return false
	var horiz_normal: Vector3 = Vector3(foot_normal.x, 0.0, foot_normal.z)
	if horiz_normal.length_squared() < 0.0001:
		return false
	horiz_normal = horiz_normal.normalized()

	var fwd: Vector3 = get_body_forward()
	if fwd.dot(horiz_normal) > -0.25:
		return false

	var hit_point: Vector3 = wall_ray_foot.get_collision_point()
	var flat_dist: float = Vector2(hit_point.x - global_position.x, hit_point.z - global_position.z).length()
	if flat_dist > config.vault_check_distance:
		return false

	var world: World3D = get_world_3d()
	if world == null or world.direct_space_state == null:
		return false

	var probe_dist: float = minf(flat_dist + 0.14, config.vault_check_distance)
	var probe_xz: Vector3 = global_position + fwd * probe_dist
	var top_origin: Vector3 = Vector3(probe_xz.x, global_position.y + config.vault_max_height + 0.25, probe_xz.z)
	var top_end: Vector3 = Vector3(probe_xz.x, global_position.y + 0.05, probe_xz.z)
	var top_query := PhysicsRayQueryParameters3D.create(top_origin, top_end, 1, [get_rid()])
	var top_hit: Dictionary = world.direct_space_state.intersect_ray(top_query)
	if top_hit.is_empty():
		return false

	var hit_pos_v: Variant = top_hit.get("position", Vector3.ZERO)
	if not (hit_pos_v is Vector3):
		return false
	var top_y: float = (hit_pos_v as Vector3).y
	var obstacle_height: float = top_y - global_position.y
	if obstacle_height < 0.18 or obstacle_height > config.vault_max_height:
		return false

	var head_origin: Vector3 = Vector3(probe_xz.x, top_y + 0.12, probe_xz.z)
	var head_end: Vector3 = Vector3(probe_xz.x, top_y + 1.85, probe_xz.z)
	var head_query := PhysicsRayQueryParameters3D.create(head_origin, head_end, 1, [get_rid()])
	var head_hit: Dictionary = world.direct_space_state.intersect_ray(head_query)
	return head_hit.is_empty()


func get_telemetry() -> Dictionary:
	var wall := get_wall_sensor_state()
	var state_name := String(state_machine.get_current_state_name())
	return {
		"state": state_name,
		"horizontal_speed": get_horizontal_speed(),
		"vertical_speed": velocity.y,
		"is_on_floor": is_on_floor(),
		"wall_chest_hit": wall["chest_hit"],
		"wall_foot_hit": wall["foot_hit"],
		"wall_any_hit": wall["any_hit"],
		"wall_normal": wall["normal"],
		"position": global_position,
		"jump_charge_ratio": jump_charge_ratio,
		"fov": camera.fov if camera != null else config.base_fov,
		"wall_reattach_cooldown": wall_reattach_timer,
		"is_sprinting": state_name == "SprintState" or state_name == "WallSprintState",
		"air_dashes_remaining": air_dashes_remaining,
		"last_impact_speed": last_impact_speed,
		"comfort_mode": comfort_mode_enabled,
		"total_speed": velocity.length(),
		"camera_roll": camera.rotation.z if camera != null else 0.0,
		"active_power": String(power_component.active_offensive_id) if power_component != null else "fists",
		"active_defense": String(power_component.active_defensive_id) if power_component != null else "none",
		"hp": health_component.current_hp if health_component != null else 100.0,
		"max_hp": health_component.max_hp if health_component != null else 100.0,
		"critical_mass": health_component.critical_mass if health_component != null else 0.0,
	}


func _emit_telemetry() -> void:
	if GameEventBus.instance != null:
		GameEventBus.instance.player_telemetry_updated.emit(get_telemetry())
