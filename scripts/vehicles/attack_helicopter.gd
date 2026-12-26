class_name AttackHelicopter
extends VehicleBase

## Aegis Division attack gunship controller.
## Spins articulated MainRotor & TailRotor with translucent high-RPM RotorBlurDisc,
## pitches chin M230 GunPitch, flies with 3D hover/bank/pitch physics in both AI Strike Team
## patrol/strafe mode AND Player-piloted 3D flight mode (WASD move, Space/Ctrl ascend/descend,
## LMB M230 chain-gun/Hydra rockets [primary_ammo = 400], RMB Hellfire lock-on missile [secondary_ammo = 16]).

@export_group("Flight Dynamics")
@export var cruise_speed: float = 28.0
@export var strafe_speed: float = 18.0
@export var vertical_speed: float = 14.0
@export var flight_acceleration: float = 34.0
@export var vertical_acceleration: float = 28.0
@export var flight_drag: float = 5.0
@export var yaw_turn_speed: float = 2.4
@export var max_pitch_tilt_deg: float = 18.0
@export var max_bank_roll_deg: float = 24.0
@export var tilt_lerp_speed: float = 6.5
@export var min_altitude: float = 2.0
@export var max_altitude: float = 115.0
@export var crash_gravity: float = 24.0

@export_group("Rotors & Chin Gun")
@export var main_rotor_rpm: float = 420.0
@export var tail_rotor_rpm: float = 1400.0
@export var rotor_blur_min_speed_scale: float = 0.28
@export var rotor_blur_full_speed_scale: float = 0.78
@export var rotor_blur_max_alpha: float = 0.64
@export var gun_pitch_min_deg: float = -48.0
@export var gun_pitch_max_deg: float = 12.0

@export_group("Weapons")
@export var chaingun_cooldown: float = 0.14
@export var chaingun_damage: float = 24.0
@export var chaingun_speed: float = 95.0
@export var rocket_every_n_shots: int = 4
@export var rocket_damage: float = 68.0
@export var rocket_splash_radius: float = 4.8
@export var rocket_speed: float = 62.0

@export var missile_cooldown: float = 2.0
@export var missile_damage: float = 165.0
@export var missile_splash_radius: float = 7.2
@export var missile_speed: float = 54.0
@export var missile_turn_rate: float = 4.8
@export var missile_lock_range: float = 95.0

@export_group("AI Strike Team Gunship")
@export var ai_patrol_altitude: float = 24.0
@export var ai_orbit_radius: float = 32.0
@export var ai_orbit_angular_speed: float = 0.45

var _patrol_center: Vector3 = Vector3.ZERO
var _orbit_angle: float = 0.0
var _chaingun_cd_timer: float = 0.0
var _missile_cd_timer: float = 0.0
var _chaingun_burst_counter: int = 0
var _shots_fired_primary: int = 0
var _shots_fired_missiles: int = 0
var _locked_missile_target: Node3D = null
var _rotor_speed_scale: float = 1.0
var _main_rotor_total_spin_rad: float = 0.0
var _tail_rotor_total_spin_rad: float = 0.0

var _rotor_blur_disc: MeshInstance3D = null
var _rotor_blur_material: StandardMaterial3D = null
var _rotor_blur_texture: ImageTexture = null
var _rotor_blur_alpha: float = 0.0


func _init() -> void:
	primary_ammo_max = 400
	secondary_ammo_max = 16


func _ready() -> void:
	# Normalize legacy swapped scene exports (aegis_heli.tscn previously had primary=16, secondary=400)
	# so Primary (LMB M230 chaingun/Hydra rockets) = 400 and Secondary (RMB Hellfire missiles) = 16.
	if primary_ammo_max < secondary_ammo_max and primary_ammo_max <= 32 and secondary_ammo_max >= 100:
		var tmp: int = primary_ammo_max
		primary_ammo_max = secondary_ammo_max
		secondary_ammo_max = tmp
	super._ready()
	_patrol_center = global_position
	_setup_rotor_blur_disc()
	_update_rotor_blur_disc(1.0)


func _exit_tree() -> void:
	_rotor_blur_material = null
	_rotor_blur_texture = null
	_rotor_blur_disc = null
	super._exit_tree()


func _physics_process(delta: float) -> void:
	_tick_vehicle_lifecycle(delta)
	_chaingun_cd_timer = maxf(_chaingun_cd_timer - delta, 0.0)
	_missile_cd_timer = maxf(_missile_cd_timer - delta, 0.0)

	_spin_rotors(delta)

	if _is_dead:
		_step_crash_descent(delta)
		return

	var speed_mult: float = get_damage_speed_multiplier()
	var desired_vel: Vector3 = Vector3.ZERO
	var aim_world: Vector3 = global_position - global_transform.basis.z * 50.0 + Vector3(0.0, -6.0, 0.0)
	var want_primary: bool = false
	var want_secondary: bool = false

	if _pilot != null:
		if _pilot_has_aim_point:
			aim_world = _pilot_aim_point
			# Gently align helicopter yaw toward aim azimuth while flying.
			var to_aim: Vector3 = aim_world - global_position
			to_aim.y = 0.0
			if to_aim.length_squared() > 4.0:
				var desired_yaw: float = atan2(-to_aim.x, -to_aim.z)
				rotation.y = lerp_angle(rotation.y, desired_yaw, clampf(yaw_turn_speed * delta, 0.0, 1.0))

		var fwd: Vector3 = -global_transform.basis.z
		fwd.y = 0.0
		fwd = fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD
		var right: Vector3 = global_transform.basis.x
		right.y = 0.0
		right = right.normalized() if right.length_squared() > 0.0001 else Vector3.RIGHT

		var forward_cmd: float = -_pilot_move_input.y
		var strafe_cmd: float = _pilot_move_input.x
		desired_vel = fwd * (forward_cmd * cruise_speed * speed_mult) + right * (strafe_cmd * strafe_speed * speed_mult)
		desired_vel.y = _pilot_vertical_input * vertical_speed

		want_primary = _pilot_fire_primary
		want_secondary = _pilot_fire_secondary
		_locked_missile_target = _find_missile_lock_target(aim_world)
	elif ai_enabled and _hijacker == null:
		var ai_cmd: Dictionary = _compute_ai_flight(delta)
		desired_vel = (ai_cmd["desired_vel"] as Vector3) * speed_mult
		aim_world = ai_cmd["aim_world"] as Vector3
		want_primary = bool(ai_cmd["fire_primary"])
		want_secondary = bool(ai_cmd["fire_secondary"])
		_locked_missile_target = _ai_target

	# Decouple horizontal cyclic thrust from vertical collective lift so climbing stays snappy during forward flight.
	var horiz_cur: Vector2 = Vector2(velocity.x, velocity.z)
	var horiz_des: Vector2 = Vector2(desired_vel.x, desired_vel.z)
	var h_accel: float = flight_acceleration if horiz_des.length_squared() > 0.01 else flight_drag
	var horiz_next: Vector2 = horiz_cur.move_toward(horiz_des, h_accel * delta)
	var v_accel: float = vertical_acceleration if absf(desired_vel.y) > 0.01 else flight_drag
	velocity.x = horiz_next.x
	velocity.z = horiz_next.y
	velocity.y = move_toward(velocity.y, desired_vel.y, v_accel * delta)
	move_and_slide()

	# Keep active piloted helicopter above minimum hover floor and below city ceiling.
	if global_position.y < min_altitude and _pilot != null and _pilot_vertical_input >= 0.0:
		global_position.y = min_altitude
		if velocity.y < 0.0:
			velocity.y = 0.0
	elif global_position.y > max_altitude:
		global_position.y = max_altitude
		if velocity.y > 0.0:
			velocity.y = 0.0

	_update_visual_flight_tilt(delta)
	_update_chin_gun_pitch(aim_world, delta)

	if want_primary and _chaingun_cd_timer <= 0.0:
		fire_primary_gun_or_rocket(aim_world)
	if want_secondary and _missile_cd_timer <= 0.0:
		fire_hellfire_missile(aim_world, _locked_missile_target)


func _setup_rotor_blur_disc() -> void:
	var parent_node: Node3D = _main_rotor if (_main_rotor != null and is_instance_valid(_main_rotor)) else _model_root
	if parent_node == null:
		return

	var existing: MeshInstance3D = parent_node.get_node_or_null("RotorBlurDisc") as MeshInstance3D
	if existing != null:
		_rotor_blur_disc = existing
		return

	var radius: float = 6.75
	if _main_rotor is MeshInstance3D:
		var mi: MeshInstance3D = _main_rotor as MeshInstance3D
		var exact_r: float = _measure_rotor_tip_radius(mi.mesh)
		if exact_r > 1.5:
			radius = clampf(exact_r, 3.8, 7.6)
		else:
			var aabb: AABB = mi.get_aabb()
			var diag_span: float = Vector2(aabb.size.x, aabb.size.z).length() * 0.5
			if diag_span > 1.5:
				radius = clampf(diag_span, 3.8, 7.6)

	_rotor_blur_texture = _build_rotor_blur_texture()

	_rotor_blur_material = StandardMaterial3D.new()
	_rotor_blur_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_rotor_blur_material.cull_mode = BaseMaterial3D.CULL_DISABLED
	_rotor_blur_material.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	_rotor_blur_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_rotor_blur_material.render_priority = 1
	_rotor_blur_material.albedo_texture = _rotor_blur_texture
	_rotor_blur_material.albedo_color = Color(0.92, 0.94, 0.96, 0.0)
	_rotor_blur_material.emission_enabled = false

	var quad := QuadMesh.new()
	quad.size = Vector2(radius * 2.0, radius * 2.0)

	var disc := MeshInstance3D.new()
	disc.name = "RotorBlurDisc"
	disc.mesh = quad
	disc.material_override = _rotor_blur_material
	disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	disc.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
	disc.position = Vector3(0.0, 0.06, 0.0) if parent_node == _main_rotor else Vector3(0.0, 3.22, 0.0)
	parent_node.add_child(disc)
	_rotor_blur_disc = disc


func _measure_rotor_tip_radius(mesh: Mesh) -> float:
	if mesh == null:
		return 0.0
	var max_r_sq: float = 0.0
	var surf_count: int = mesh.get_surface_count()
	for s: int in range(surf_count):
		var arrays: Array = mesh.surface_get_arrays(s)
		if arrays.size() <= Mesh.ARRAY_VERTEX:
			continue
		var verts_v: Variant = arrays[Mesh.ARRAY_VERTEX]
		if not (verts_v is PackedVector3Array):
			continue
		var verts: PackedVector3Array = verts_v as PackedVector3Array
		for v: Vector3 in verts:
			var r_sq: float = v.x * v.x + v.z * v.z
			if r_sq > max_r_sq:
				max_r_sq = r_sq
	return sqrt(max_r_sq)


func _build_rotor_blur_texture() -> ImageTexture:
	const SIZE: int = 256
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGBA8)
	var half: float = float(SIZE - 1) * 0.5
	for y: int in range(SIZE):
		var dy: float = (float(y) - half) / half
		for x: int in range(SIZE):
			var dx: float = (float(x) - half) / half
			var r: float = sqrt(dx * dx + dy * dy)
			if r > 1.0 or r < 0.08:
				img.set_pixel(x, y, Color(0.18, 0.19, 0.20, 0.0))
				continue
			# Smooth hollow hub inner fade and crisp feathered outer blade tip edge.
			var inner_fade: float = smoothstep(0.08, 0.17, r)
			var outer_fade: float = 1.0 - smoothstep(0.94, 1.0, r)
			# 4-blade wide swept angular motion-blur wedges (continuous unit-circle vector, zero atan seam).
			var ux: float = dx / maxf(r, 0.001)
			var ux2: float = ux * ux
			var cos4: float = 8.0 * ux2 * ux2 - 8.0 * ux2 + 1.0
			var blade_arc: float = 0.5 + 0.5 * cos4
			# Secondary subtle 8-lobe harmonic for realistic high-RPM shutter sweep.
			var cos8: float = 2.0 * cos4 * cos4 - 1.0
			var shimmer: float = 0.5 + 0.5 * cos8
			var streak_alpha: float = 0.44 + 0.44 * pow(blade_arc, 1.15) + 0.10 * shimmer
			# Concentric motion tracks + restrained thin matte tactical blade-tip stripe (zero glow/halo).
			var inner_ring: float = smoothstep(0.22, 0.27, r) * (1.0 - smoothstep(0.30, 0.36, r))
			var mid_ring: float = smoothstep(0.56, 0.60, r) * (1.0 - smoothstep(0.63, 0.68, r))
			var tip_ring: float = smoothstep(0.925, 0.945, r) * (1.0 - smoothstep(0.96, 0.98, r))
			# Daylight-calibrated matte gunmetal-grey disc so it reads cleanly against both sky & dark buildings.
			var base_shade: float = lerpf(0.28, 0.12, blade_arc) + mid_ring * 0.05 - inner_ring * 0.04
			var shade_r: float = clampf(base_shade + tip_ring * 0.16, 0.08, 0.42)
			var shade_g: float = clampf(base_shade + tip_ring * 0.15, 0.08, 0.40)
			var shade_b: float = clampf(base_shade * 1.03 + tip_ring * 0.09, 0.09, 0.36)
			var alpha: float = clampf(
				inner_fade * outer_fade * (streak_alpha * 0.88 + tip_ring * 0.22 + mid_ring * 0.12),
				0.0,
				1.0
			)
			img.set_pixel(x, y, Color(shade_r, shade_g, shade_b, alpha))
	return ImageTexture.create_from_image(img)


func _update_rotor_blur_disc(delta: float) -> void:
	if _rotor_blur_disc == null or not is_instance_valid(_rotor_blur_disc) or _rotor_blur_material == null:
		return
	var norm_speed: float = clampf(
		(_rotor_speed_scale - rotor_blur_min_speed_scale) / maxf(rotor_blur_full_speed_scale - rotor_blur_min_speed_scale, 0.05),
		0.0,
		1.0
	)
	var target_alpha: float = norm_speed * clampf(rotor_blur_max_alpha, 0.05, 0.88)
	var blend: float = clampf(delta * 6.0, 0.0, 1.0)
	_rotor_blur_alpha = lerpf(_rotor_blur_alpha, target_alpha, blend)
	_rotor_blur_material.albedo_color = Color(0.92, 0.94, 0.96, _rotor_blur_alpha)
	_rotor_blur_disc.visible = _rotor_blur_alpha > 0.01


func _spin_rotors(delta: float) -> void:
	if _is_dead:
		_rotor_speed_scale = maxf(_rotor_speed_scale - delta * 0.65, 0.0)
	else:
		_rotor_speed_scale = lerpf(_rotor_speed_scale, 1.0, clampf(4.0 * delta, 0.0, 1.0))

	if _main_rotor != null and is_instance_valid(_main_rotor):
		var main_step: float = (main_rotor_rpm * TAU / 60.0) * _rotor_speed_scale * delta
		_main_rotor.rotate_y(main_step)
		_main_rotor_total_spin_rad += absf(main_step)
	if _tail_rotor != null and is_instance_valid(_tail_rotor):
		var tail_step: float = (tail_rotor_rpm * TAU / 60.0) * _rotor_speed_scale * delta
		_tail_rotor.rotate_x(tail_step)
		_tail_rotor_total_spin_rad += absf(tail_step)
	_update_rotor_blur_disc(delta)


func _on_vehicle_destroyed(_killer: Node) -> void:
	# Instant rotor lift failure on lethal damage so an ascending gunship immediately drops into crash descent.
	velocity.y = minf(velocity.y, -2.5)
	velocity.x *= 0.45
	velocity.z *= 0.45


func _step_crash_descent(delta: float) -> void:
	if is_on_floor():
		velocity = velocity.move_toward(Vector3.ZERO, 20.0 * delta)
		move_and_slide()
		return
	velocity.y = maxf(velocity.y - crash_gravity * delta, -38.0)
	rotation.y += 2.2 * delta
	move_and_slide()


func _update_visual_flight_tilt(delta: float) -> void:
	if _model_root == null or not is_instance_valid(_model_root):
		return
	var local_vel: Vector3 = global_transform.basis.inverse() * velocity
	# Forward velocity (-Z) tilts nose down (-X); rightward strafe (+X) banks right (-Z).
	var target_pitch: float = clampf(local_vel.z / maxf(cruise_speed, 1.0), -1.0, 1.0) * deg_to_rad(max_pitch_tilt_deg)
	var target_roll: float = clampf(-local_vel.x / maxf(strafe_speed, 1.0), -1.0, 1.0) * deg_to_rad(max_bank_roll_deg)
	var w: float = 1.0 - exp(-tilt_lerp_speed * delta)
	_model_root.rotation.x = lerpf(_model_root.rotation.x, target_pitch, w)
	_model_root.rotation.z = lerpf(_model_root.rotation.z, target_roll, w)


func _update_chin_gun_pitch(aim_world: Vector3, delta: float) -> void:
	if _gun_pitch == null or not is_instance_valid(_gun_pitch):
		return
	var local_dir: Vector3 = global_transform.basis.inverse() * (aim_world - _gun_pitch.global_position)
	var horiz: float = maxf(Vector2(local_dir.x, local_dir.z).length(), 0.01)
	var desired_pitch: float = clampf(
		atan2(local_dir.y, horiz),
		deg_to_rad(gun_pitch_min_deg),
		deg_to_rad(gun_pitch_max_deg)
	)
	_gun_pitch.rotation.x = lerpf(_gun_pitch.rotation.x, desired_pitch, clampf(10.0 * delta, 0.0, 1.0))


func _compute_ai_flight(delta: float) -> Dictionary:
	_update_ai_target_scan(delta)
	_orbit_angle = wrapf(_orbit_angle + ai_orbit_angular_speed * delta, 0.0, TAU)

	var center: Vector3 = _patrol_center
	var aim_world: Vector3 = center
	var fire_primary: bool = false
	var fire_secondary: bool = false

	if _ai_target != null and is_instance_valid(_ai_target):
		center = _ai_target.global_position
		aim_world = _ai_target.global_position + Vector3(0.0, 1.0, 0.0)

	var orbit_pos: Vector3 = Vector3(
		center.x + cos(_orbit_angle) * ai_orbit_radius,
		maxf(center.y + ai_patrol_altitude, ai_patrol_altitude),
		center.z + sin(_orbit_angle) * ai_orbit_radius
	)
	var to_orbit: Vector3 = orbit_pos - global_position
	var desired_vel: Vector3 = to_orbit.limit_length(cruise_speed * 0.72)

	# Face target (or flight direction during patrol).
	var look_dir: Vector3 = (aim_world - global_position) if _ai_target != null else to_orbit
	look_dir.y = 0.0
	if look_dir.length_squared() > 1.0:
		var desired_yaw: float = atan2(-look_dir.x, -look_dir.z)
		rotation.y = lerp_angle(rotation.y, desired_yaw, clampf(yaw_turn_speed * delta, 0.0, 1.0))

	if _ai_target != null and is_instance_valid(_ai_target):
		var dist: float = global_position.distance_to(_ai_target.global_position)
		if dist <= ai_engage_range + 16.0:
			fire_primary = primary_ammo > 0
			fire_secondary = secondary_ammo > 0

	return {
		"desired_vel": desired_vel,
		"aim_world": aim_world,
		"fire_primary": fire_primary,
		"fire_secondary": fire_secondary,
	}


func _find_missile_lock_target(aim_world: Vector3) -> Node3D:
	var tree := get_tree()
	if tree == null:
		return null
	var aim_dir: Vector3 = (aim_world - global_position).normalized()
	var best: Node3D = null
	var best_score: float = -1.0
	for n: Node in tree.get_nodes_in_group("damageable"):
		if not (n is Node3D):
			continue
		var c3d: Node3D = n as Node3D
		if not _is_valid_hostile(c3d):
			continue
		var delta_v: Vector3 = c3d.global_position - global_position
		var dist: float = delta_v.length()
		if dist > missile_lock_range or dist < 1.0:
			continue
		var align: float = aim_dir.dot(delta_v / dist)
		if align < 0.45:
			continue
		var score: float = align - (dist / missile_lock_range) * 0.35
		if score > best_score:
			best_score = score
			best = c3d
	return best


func get_muzzle_world_position() -> Vector3:
	if _muzzle_point != null and is_instance_valid(_muzzle_point):
		return _muzzle_point.global_position
	return global_position + Vector3(0.0, 0.65, 0.0) - global_transform.basis.z * 5.2


func fire_primary_gun_or_rocket(aim_world: Vector3) -> OrdnanceProjectile:
	if _is_dead:
		return null
	if primary_ammo <= 0:
		_chaingun_cd_timer = maxf(chaingun_cooldown, 0.25)
		_try_emit_dry_click(get_muzzle_world_position())
		return null
	_chaingun_cd_timer = chaingun_cooldown
	_chaingun_burst_counter += 1
	_shots_fired_primary += 1
	primary_ammo = maxi(primary_ammo - 1, 0)

	var origin: Vector3 = get_muzzle_world_position()
	var dir: Vector3 = (aim_world - origin).normalized() if origin.distance_squared_to(aim_world) > 1.0 else -global_transform.basis.z.normalized()

	var is_hydra_rocket: bool = (rocket_every_n_shots > 0 and (_chaingun_burst_counter % rocket_every_n_shots) == 0)
	if is_hydra_rocket:
		return _spawn_ordnance(
			origin,
			dir,
			rocket_speed,
			rocket_damage,
			rocket_splash_radius,
			0.65,
			14.0,
			&"explosive",
			&"heli_rocket"
		)

	return _spawn_ordnance(
		origin,
		dir,
		chaingun_speed,
		chaingun_damage,
		0.0,
		0.35,
		6.0,
		&"bullet",
		&"rifle_burst"
	)


func fire_hellfire_missile(aim_world: Vector3, lock_target: Node3D = null) -> OrdnanceProjectile:
	if _is_dead:
		return null
	if secondary_ammo <= 0:
		_missile_cd_timer = minf(missile_cooldown, 0.35)
		_try_emit_dry_click(get_muzzle_world_position())
		return null
	_missile_cd_timer = missile_cooldown
	_shots_fired_missiles += 1
	secondary_ammo = maxi(secondary_ammo - 1, 0)

	var origin: Vector3 = get_muzzle_world_position() + global_transform.basis.x * (1.2 if (_shots_fired_missiles % 2 == 0) else -1.2)
	var target_pos: Vector3 = lock_target.global_position + Vector3(0.0, 1.0, 0.0) if (lock_target != null and is_instance_valid(lock_target)) else aim_world
	var dir: Vector3 = (target_pos - origin).normalized() if origin.distance_squared_to(target_pos) > 1.0 else -global_transform.basis.z.normalized()
	if GameEventBus.instance != null and is_player_piloted():
		GameEventBus.instance.camera_shake_requested.emit(0.22)
	return _spawn_ordnance(
		origin,
		dir,
		missile_speed,
		missile_damage,
		missile_splash_radius,
		0.90,
		22.0,
		&"explosive",
		&"heli_rocket",
		lock_target,
		missile_turn_rate
	)


func get_main_rotor_spin_rad() -> float:
	return _main_rotor_total_spin_rad


func get_tail_rotor_spin_rad() -> float:
	return _tail_rotor_total_spin_rad


func get_rotor_blur_disc() -> MeshInstance3D:
	return _rotor_blur_disc


func get_rotor_blur_alpha() -> float:
	return _rotor_blur_alpha
