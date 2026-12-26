class_name VehicleBase
extends CharacterBody3D

## Shared base class for all military and civilian vehicles (Tank, APC, Attack Helicopter, Traffic Car).
## Implements the frozen Prototype duck-typed interfaces for Damage, Hijack, Pilot Control,
## AI Target Acquisition, Articulated GLB Node Discovery, Pooled Layer 4/5 Ordnance Firing,
## 4-Stage Vehicle Damage State Machine (INTACT -> DAMAGED -> CRITICAL -> WRECKED), and Wreck Cleanup.

enum DamageStage {
	INTACT,
	DAMAGED,
	CRITICAL,
	WRECKED,
}

const ORDNANCE_POOL_CAP: int = 48
const SMOKE_TEX_PATH: String = "res://assets/textures/custom/vfx_smoke_puff.png"
const FIRE_TEX_PATH: String = "res://assets/textures/custom/vfx_fire_puff.png"
const EMBER_TEX_PATH: String = "res://assets/textures/custom/vfx_ember_spark.png"


class OrdnancePoolHost extends Node:
	var shape_small: SphereShape3D = null
	var shape_large: SphereShape3D = null
	var mesh_small: CylinderMesh = null
	var mesh_large: CylinderMesh = null
	var mat_bullet: StandardMaterial3D = null
	var mat_shell: StandardMaterial3D = null
	var resource_alloc_count: int = 0

	var pool: Array[OrdnanceProjectile] = []
	var active_cursor: int = 0
	var total_spawns: int = 0
	var reuse_count: int = 0

	func ensure_shared_resources() -> void:
		if shape_small != null:
			return
		shape_small = SphereShape3D.new()
		shape_small.radius = 0.20
		shape_large = SphereShape3D.new()
		shape_large.radius = 0.35

		mesh_small = CylinderMesh.new()
		mesh_small.top_radius = 0.04
		mesh_small.bottom_radius = 0.05
		mesh_small.height = 0.55

		mesh_large = CylinderMesh.new()
		mesh_large.top_radius = 0.09
		mesh_large.bottom_radius = 0.1125
		mesh_large.height = 0.95

		mat_bullet = StandardMaterial3D.new()
		mat_bullet.albedo_color = Color(0.86, 0.72, 0.34, 1.0)
		mat_bullet.roughness = 0.42
		mat_bullet.metallic = 0.65

		mat_shell = StandardMaterial3D.new()
		mat_shell.albedo_color = Color(0.24, 0.24, 0.22, 1.0)
		mat_shell.roughness = 0.42
		mat_shell.metallic = 0.65

		resource_alloc_count += 6

	func acquire() -> OrdnanceProjectile:
		ensure_shared_resources()
		_prune_invalid()

		for bolt: OrdnanceProjectile in pool:
			if not bolt.is_active_in_pool():
				reuse_count += 1
				total_spawns += 1
				return bolt

		if pool.size() < VehicleBase.ORDNANCE_POOL_CAP:
			var created := OrdnanceProjectile.new()
			created.init_pool_nodes(self)
			add_child(created)
			pool.append(created)
			total_spawns += 1
			return created

		var recycled: OrdnanceProjectile = pool[active_cursor % pool.size()]
		active_cursor = (active_cursor + 1) % pool.size()
		recycled.deactivate_to_pool()
		reuse_count += 1
		total_spawns += 1
		return recycled

	func get_stats() -> Dictionary:
		_prune_invalid()
		var active_count: int = 0
		for bolt: OrdnanceProjectile in pool:
			if bolt.is_active_in_pool():
				active_count += 1
		return {
			"pool_size": pool.size(),
			"pool_cap": VehicleBase.ORDNANCE_POOL_CAP,
			"active_count": active_count,
			"resource_alloc_count": resource_alloc_count,
			"total_spawns": total_spawns,
			"reuse_count": reuse_count,
		}

	func _prune_invalid() -> void:
		var idx: int = pool.size() - 1
		while idx >= 0:
			var p: OrdnanceProjectile = pool[idx]
			if p == null or not is_instance_valid(p) or p.is_queued_for_deletion():
				pool.remove_at(idx)
			idx -= 1

	func _exit_tree() -> void:
		pool.clear()
		shape_small = null
		shape_large = null
		mesh_small = null
		mesh_large = null
		mat_bullet = null
		mat_shell = null
		if VehicleBase._ordnance_pool_host == self:
			VehicleBase._ordnance_pool_host = null


class OrdnanceProjectile extends Area3D:
	var velocity: Vector3 = Vector3.ZERO
	var damage_amount: float = 40.0
	var splash_radius: float = 0.0
	var armor_pierce: float = 0.4
	var knockback_force: float = 12.0
	var damage_type: StringName = &"explosive"
	var source_node: Node = null
	var source_faction: StringName = &"aegis"
	var homing_target: Node3D = null
	var homing_turn_rate: float = 0.0
	var max_lifetime: float = 4.5
	var impact_sfx: StringName = &"explosion_heavy"

	var _pool_host: OrdnancePoolHost = null
	var _col_shape: CollisionShape3D = null
	var _visual_mesh: MeshInstance3D = null
	var _age: float = 0.0
	var _detonated: bool = false
	var _active: bool = false

	func init_pool_nodes(host: OrdnancePoolHost) -> void:
		_pool_host = host
		if _col_shape == null:
			_col_shape = CollisionShape3D.new()
			_col_shape.name = "OrdnanceShape"
			add_child(_col_shape)
		if _visual_mesh == null:
			_visual_mesh = MeshInstance3D.new()
			_visual_mesh.name = "OrdnanceVisual"
			_visual_mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			_visual_mesh.rotation_degrees = Vector3(90.0, 0.0, 0.0)
			add_child(_visual_mesh)
		if not body_entered.is_connected(_on_body_entered):
			body_entered.connect(_on_body_entered)
		deactivate_to_pool()

	func _ready() -> void:
		if _col_shape == null or _visual_mesh == null:
			init_pool_nodes(_pool_host)

	func activate_from_pool(
		origin: Vector3,
		dir: Vector3,
		speed: float,
		p_damage: float,
		p_splash: float,
		p_pierce: float,
		p_knockback: float,
		p_damage_type: StringName,
		p_source: Node,
		p_faction: StringName,
		p_layer: int,
		p_mask: int,
		p_homing_target: Node3D,
		p_homing_turn_rate: float
	) -> void:
		if _pool_host != null:
			_pool_host.ensure_shared_resources()
			var is_explosive: bool = p_splash > 0.5
			if _col_shape != null:
				_col_shape.shape = _pool_host.shape_large if is_explosive else _pool_host.shape_small
				_col_shape.disabled = false
			if _visual_mesh != null:
				_visual_mesh.mesh = _pool_host.mesh_large if is_explosive else _pool_host.mesh_small
				_visual_mesh.material_override = _pool_host.mat_shell if is_explosive else _pool_host.mat_bullet

		velocity = dir * speed
		damage_amount = p_damage
		splash_radius = p_splash
		armor_pierce = p_pierce
		knockback_force = p_knockback
		damage_type = p_damage_type
		source_node = p_source
		source_faction = p_faction
		homing_target = p_homing_target
		homing_turn_rate = p_homing_turn_rate
		_age = 0.0
		_detonated = false
		_active = true

		collision_layer = p_layer
		collision_mask = p_mask
		monitoring = true
		monitorable = true
		visible = true
		global_position = origin
		if dir.length_squared() > 0.001:
			var up_ref: Vector3 = Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
			look_at(origin + dir, up_ref)
		set_physics_process(true)

	func deactivate_to_pool() -> void:
		_active = false
		_detonated = true
		_age = 0.0
		velocity = Vector3.ZERO
		source_node = null
		homing_target = null
		homing_turn_rate = 0.0
		collision_layer = 0
		collision_mask = 0
		visible = false
		set_physics_process(false)
		if is_inside_tree():
			global_position = Vector3(0.0, -500.0, 0.0)
			call_deferred(&"_apply_pool_physics_state")
		else:
			_apply_pool_physics_state()

	func _apply_pool_physics_state() -> void:
		if _active:
			return
		monitoring = false
		monitorable = false
		if _col_shape != null:
			_col_shape.disabled = true

	func is_active_in_pool() -> bool:
		return _active

	func get_visual_mesh() -> Mesh:
		return _visual_mesh.mesh if _visual_mesh != null else null

	func get_visual_material() -> Material:
		return _visual_mesh.material_override if _visual_mesh != null else null

	func get_collision_shape_res() -> Shape3D:
		return _col_shape.shape if _col_shape != null else null

	func _valid_source() -> Node:
		return source_node if (source_node != null and is_instance_valid(source_node)) else null

	func _physics_process(delta: float) -> void:
		if not _active or _detonated:
			return
		_age += delta
		if _age >= max_lifetime:
			deactivate_to_pool()
			return

		if homing_turn_rate > 0.0 and homing_target != null and is_instance_valid(homing_target):
			if homing_target.has_method("is_dead") and bool(homing_target.call("is_dead")):
				homing_target = null
			else:
				var speed: float = velocity.length()
				if speed > 0.1:
					var aim_pos: Vector3 = homing_target.global_position + Vector3(0.0, 1.0, 0.0)
					var desired: Vector3 = (aim_pos - global_position).normalized()
					var current_dir: Vector3 = velocity / speed
					var next_dir: Vector3 = current_dir.lerp(desired, clampf(homing_turn_rate * delta, 0.0, 1.0)).normalized()
					velocity = next_dir * speed

		var start_pos: Vector3 = global_position
		var step: Vector3 = velocity * delta
		var end_pos: Vector3 = start_pos + step

		var world := get_world_3d()
		if world != null and world.direct_space_state != null and step.length_squared() > 0.0001:
			var exclude: Array[RID] = [get_rid()]
			var valid_src: Node = _valid_source()
			if valid_src is CollisionObject3D:
				exclude.append((valid_src as CollisionObject3D).get_rid())
			var query := PhysicsRayQueryParameters3D.create(start_pos, end_pos, collision_mask, exclude)
			var hit: Dictionary = world.direct_space_state.intersect_ray(query)
			if not hit.is_empty():
				var hit_pos: Vector3 = hit["position"] as Vector3
				var collider_v: Variant = hit.get("collider", null)
				var hit_body: Node = collider_v as Node if collider_v is Node else null
				global_position = hit_pos
				_detonate(hit_body, hit_pos)
				return

		global_position = end_pos
		if velocity.length_squared() > 0.01:
			var move_dir: Vector3 = velocity.normalized()
			var up_ref: Vector3 = Vector3.UP if absf(move_dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
			look_at(global_position + move_dir, up_ref)

	func _on_body_entered(body: Node3D) -> void:
		var valid_src: Node = _valid_source()
		if not _active or _detonated or body == null or (valid_src != null and body == valid_src):
			return
		_detonate(body, global_position)

	func _detonate(direct_target: Node, hit_pos: Vector3) -> void:
		if _detonated:
			return
		_detonated = true

		var valid_src: Node = _valid_source()
		var hit_set: Dictionary = {}
		var impulse_set: Dictionary = {}
		if direct_target != null and (valid_src == null or direct_target != valid_src):
			_apply_hit_to_node(direct_target, hit_pos, 1.0)
			hit_set[direct_target.get_instance_id()] = true
			if splash_radius > 0.1 and direct_target is Node3D and direct_target.has_method("apply_explosion_impulse"):
				var d_node: Node3D = direct_target as Node3D
				var d_vec: Vector3 = d_node.global_position - hit_pos
				var d_dir: Vector3 = d_vec.normalized() if d_vec.length_squared() > 0.0025 else (velocity.normalized() if velocity.length_squared() > 0.01 else Vector3.UP)
				d_node.call("apply_explosion_impulse", (d_dir + Vector3.UP * 0.65).normalized() * maxf(knockback_force, 14.0), 0.0)
				impulse_set[direct_target.get_instance_id()] = true

		if splash_radius > 0.1:
			var tree := get_tree()
			if tree != null:
				for candidate: Node in tree.get_nodes_in_group("damageable"):
					if candidate == null or not is_instance_valid(candidate) or (valid_src != null and candidate == valid_src):
						continue
					if hit_set.has(candidate.get_instance_id()):
						continue
					if not (candidate is Node3D):
						continue
					var c3d: Node3D = candidate as Node3D
					var dist: float = c3d.global_position.distance_to(hit_pos)
					if dist <= splash_radius:
						var falloff: float = clampf(1.0 - (dist / maxf(splash_radius, 0.1)) * 0.75, 0.25, 1.0)
						_apply_hit_to_node(candidate, hit_pos, falloff)
						hit_set[candidate.get_instance_id()] = true

				var prop_candidates: Array[Node] = []
				for prop_node: Node in tree.get_nodes_in_group("throwable"):
					prop_candidates.append(prop_node)
				for car_node: Node in tree.get_nodes_in_group("traffic_car"):
					if not (car_node in prop_candidates):
						prop_candidates.append(car_node)

				for prop_node: Node in prop_candidates:
					if prop_node == null or not is_instance_valid(prop_node) or (valid_src != null and prop_node == valid_src):
						continue
					var pid: int = prop_node.get_instance_id()
					if impulse_set.has(pid):
						continue
					if prop_node is RigidBody3D:
						var rb: RigidBody3D = prop_node as RigidBody3D
						var delta_v: Vector3 = rb.global_position - hit_pos
						var dist: float = delta_v.length()
						if dist <= splash_radius:
							var dir: Vector3 = delta_v.normalized() if dist > 0.05 else Vector3.UP
							var scale_f: float = clampf(1.0 - dist / maxf(splash_radius, 0.1), 0.25, 1.0)
							rb.apply_central_impulse((dir + Vector3.UP * 0.45).normalized() * knockback_force * scale_f * rb.mass)
							impulse_set[pid] = true
					elif prop_node is Node3D and prop_node.has_method("apply_explosion_impulse"):
						var p3d: Node3D = prop_node as Node3D
						var delta_v: Vector3 = p3d.global_position - hit_pos
						var dist: float = delta_v.length()
						if dist <= splash_radius:
							var dir: Vector3 = delta_v.normalized() if dist > 0.05 else Vector3.UP
							var scale_f: float = clampf(1.0 - dist / maxf(splash_radius, 0.1), 0.30, 1.0)
							var blast_impulse: Vector3 = (dir + Vector3.UP * 0.65).normalized() * maxf(knockback_force, 14.0) * scale_f
							var extra_dmg: float = 0.0 if hit_set.has(pid) else damage_amount * scale_f
							p3d.call("apply_explosion_impulse", blast_impulse, extra_dmg)
							impulse_set[pid] = true

			if GameEventBus.instance != null:
				GameEventBus.instance.sfx_requested.emit(impact_sfx, hit_pos, 0.9)
				GameEventBus.instance.camera_shake_requested.emit(clampf(splash_radius / 18.0, 0.15, 0.55))

		deactivate_to_pool()

	func _apply_hit_to_node(target: Node, hit_pos: Vector3, scale_factor: float) -> void:
		if not target.has_method("apply_damage"):
			return
		# Friendly fire guard: AI Aegis shells ignore fellow Aegis actors/vehicles.
		if target.has_method("get_faction"):
			var target_faction: StringName = StringName(str(target.call("get_faction")))
			if target_faction == source_faction and source_faction == &"aegis":
				return
		var dir: Vector3 = Vector3.FORWARD
		if target is Node3D:
			var delta_v: Vector3 = (target as Node3D).global_position - hit_pos
			if delta_v.length_squared() > 0.001:
				dir = delta_v.normalized()
			elif velocity.length_squared() > 0.01:
				dir = velocity.normalized()
		var kb: Vector3 = (dir + Vector3.UP * 0.35).normalized() * knockback_force * scale_factor
		var dmg: DamageInfo = DamageInfo.create(
			damage_amount * scale_factor,
			_valid_source(),
			source_faction,
			hit_pos,
			kb,
			damage_type,
			armor_pierce,
			0.03 if splash_radius > 0.5 else 0.0
		)
		target.call("apply_damage", dmg)


static var _ordnance_pool_host: OrdnancePoolHost = null

@export_group("Identity & Vitals")
@export var vehicle_type: StringName = &"apc"
@export var display_name: String = "Aegis Vehicle"
@export var model_rel_path: String = ""
@export var max_hp: float = 450.0
@export var armor_mitigation: float = 0.35
@export var ep_reward: int = 800
@export var faction: StringName = &"aegis"
@export var is_hijackable: bool = true

@export_group("AI & Sensing")
@export var ai_enabled: bool = true
@export var ai_detect_range: float = 68.0
@export var ai_engage_range: float = 54.0
@export var ai_target_scan_interval: float = 0.25

@export_group("Pilot & Destruction")
@export var eject_offset: Vector3 = Vector3(2.8, 1.8, 0.0)
@export var camera_follow_offset: Vector3 = Vector3(0.0, 2.0, 4.2)
@export var explosion_radius: float = 9.0
@export var explosion_damage: float = 120.0
@export var explosion_knockback: float = 18.0
@export var primary_ammo_max: int = 40
@export var secondary_ammo_max: int = 240
@export var wreck_despawn_sec: float = 18.0
@export var wreck_fade_duration: float = 2.0
@export var damaged_speed_multiplier: float = 0.85
@export var critical_alarm_interval: float = 0.9
@export var dry_click_sfx: StringName = &"ui_wheel_tick"
@export var critical_alarm_sfx: StringName = &"alert_siren"

@export_group("Visual Grounding")
@export var enable_contact_shadow: bool = true
@export var contact_shadow_size: Vector2 = Vector2.ZERO
@export_range(0.0, 0.95, 0.01) var contact_shadow_opacity: float = 0.66
@export var contact_shadow_max_distance: float = 6.0

var current_hp: float = 450.0
var primary_ammo: int = 40
var secondary_ammo: int = 240
var damage_stage: DamageStage = DamageStage.INTACT
var eject_warning_active: bool = false

var _is_dead: bool = false
var _pilot: Node3D = null
var _hijacker: Node3D = null
var _ai_target: Node3D = null
var _ai_scan_timer: float = 0.0

var _pilot_move_input: Vector2 = Vector2.ZERO
var _pilot_vertical_input: float = 0.0
var _pilot_aim_point: Vector3 = Vector3.ZERO
var _pilot_has_aim_point: bool = false
var _pilot_fire_primary: bool = false
var _pilot_fire_secondary: bool = false

var _model_root: Node3D = null
var _turret_yaw: Node3D = null
var _gun_pitch: Node3D = null
var _muzzle_point: Node3D = null
var _hijack_socket: Node3D = null
var _engine_damage_anchor: Node3D = null
var _main_rotor: Node3D = null
var _tail_rotor: Node3D = null
var _wheels: Array[Node3D] = []
var _front_wheels: Array[Node3D] = []
var _contact_shadow: ContactShadow3D = null

var _damage_vfx_root: Node3D = null
var _smoke_particles: GPUParticles3D = null
var _sparks_particles: GPUParticles3D = null
var _fire_particles: GPUParticles3D = null
var _wreck_fire_light: OmniLight3D = null
var _damage_vfx_materials: Array[Material] = []
var _wreck_fade_material: StandardMaterial3D = null

var _critical_alarm_timer: float = 0.0
var _critical_alarm_pulse_count: int = 0
var _wreck_timer: float = 0.0
var _wreck_cleanup_scheduled: bool = false
var _dry_click_cd: float = 0.0


static func get_ordnance_pool_stats() -> Dictionary:
	if _ordnance_pool_host != null and is_instance_valid(_ordnance_pool_host):
		return _ordnance_pool_host.get_stats()
	return {
		"pool_size": 0,
		"pool_cap": ORDNANCE_POOL_CAP,
		"active_count": 0,
		"resource_alloc_count": 0,
		"total_spawns": 0,
		"reuse_count": 0,
	}


func _ready() -> void:
	current_hp = maxf(max_hp, 1.0)
	primary_ammo = primary_ammo_max
	secondary_ammo = secondary_ammo_max
	damage_stage = DamageStage.INTACT
	eject_warning_active = false
	_setup_groups()
	_setup_model_and_nodes()


func _exit_tree() -> void:
	_wreck_fade_material = null
	_damage_vfx_materials.clear()


func _physics_process(delta: float) -> void:
	_tick_vehicle_lifecycle(delta)


func _tick_vehicle_lifecycle(delta: float) -> void:
	var dt: float = maxf(delta, 0.0)
	if _dry_click_cd > 0.0:
		_dry_click_cd = maxf(_dry_click_cd - dt, 0.0)

	if damage_stage == DamageStage.CRITICAL and not _is_dead:
		eject_warning_active = is_player_piloted()
		if eject_warning_active:
			_critical_alarm_timer -= dt
			if _critical_alarm_timer <= 0.0:
				_critical_alarm_timer = maxf(critical_alarm_interval, 0.2)
				_emit_critical_alarm_pulse()
		else:
			_critical_alarm_timer = 0.0
	else:
		eject_warning_active = false

	if _wreck_cleanup_scheduled:
		_wreck_timer += dt
		var despawn_time: float = maxf(wreck_despawn_sec, 0.05)
		var fade_len: float = clampf(wreck_fade_duration, 0.05, despawn_time)
		var fade_start: float = maxf(despawn_time - fade_len, 0.0)
		if _wreck_timer >= fade_start:
			var fade_t: float = clampf((_wreck_timer - fade_start) / maxf(fade_len, 0.01), 0.0, 1.0)
			_apply_wreck_fade_progress(1.0 - fade_t)
		if _wreck_timer >= despawn_time:
			_wreck_cleanup_scheduled = false
			queue_free()


func _setup_groups() -> void:
	add_to_group("vehicle")
	add_to_group("damageable")
	if is_hijackable:
		add_to_group("hijackable")
	_sync_faction_groups()


func _sync_faction_groups() -> void:
	for grp: String in ["faction_aegis", "faction_civilian", "faction_player"]:
		if is_in_group(grp):
			remove_from_group(grp)
	var eff_faction: StringName = get_faction()
	add_to_group("faction_%s" % String(eff_faction))


func _setup_model_and_nodes() -> void:
	_model_root = get_node_or_null("ModelRoot") as Node3D
	if _model_root == null:
		_model_root = Node3D.new()
		_model_root.name = "ModelRoot"
		add_child(_model_root)

	if _model_root.get_child_count() == 0 and not model_rel_path.is_empty():
		var loaded: Node3D = DropinAssetLoader.load_remodeled_scene(model_rel_path, -1.0)
		if loaded != null:
			_model_root.add_child(loaded)
	else:
		# Ensure any scene-embedded visual GLB has zero accidental physics colliders.
		for child: Node in _model_root.get_children():
			DropinAssetLoader.strip_colliders_safe(child)

	_cache_articulated_nodes()
	_setup_contact_shadow()


func _setup_contact_shadow() -> void:
	if not enable_contact_shadow or vehicle_type == &"helicopter":
		return
	var existing: ContactShadow3D = get_node_or_null("ContactShadow") as ContactShadow3D
	if existing != null:
		_contact_shadow = existing
		return
	var resolved_size: Vector2 = contact_shadow_size
	if resolved_size.x <= 0.05 or resolved_size.y <= 0.05:
		var col_shape: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D
		if col_shape != null and col_shape.shape is BoxShape3D:
			var box_sz: Vector3 = (col_shape.shape as BoxShape3D).size
			resolved_size = Vector2(box_sz.x * 1.12, box_sz.z * 1.08)
		else:
			resolved_size = Vector2(2.40, 5.20)
	var shadow := ContactShadow3D.new()
	shadow.name = "ContactShadow"
	shadow.shadow_size = resolved_size
	shadow.base_opacity = contact_shadow_opacity
	shadow.corner_roundness = 0.30
	shadow.edge_softness = 0.52
	shadow.falloff_power = 1.45
	shadow.max_ray_distance = contact_shadow_max_distance
	shadow.ray_origin_offset_y = 1.05
	shadow.airborne_scale_max = 1.25
	shadow.follow_parent_yaw = true
	add_child(shadow)
	_contact_shadow = shadow


func _cache_articulated_nodes() -> void:
	_turret_yaw = null
	_gun_pitch = null
	_muzzle_point = null
	_hijack_socket = null
	_engine_damage_anchor = null
	_main_rotor = null
	_tail_rotor = null
	_wheels.clear()
	_front_wheels.clear()

	if _model_root == null:
		return

	var stack: Array[Node] = [_model_root]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		if node is Node3D:
			var n3d: Node3D = node as Node3D
			var n_name: String = String(n3d.name)
			if n_name == "TurretYaw":
				_turret_yaw = n3d
			elif n_name == "GunPitch":
				_gun_pitch = n3d
			elif n_name == "BarrelMuzzle" or n_name == "MuzzlePoint":
				_muzzle_point = n3d
			elif n_name == "HijackSocket":
				_hijack_socket = n3d
			elif n_name == "EngineDamageAnchor":
				_engine_damage_anchor = n3d
			elif n_name == "MainRotor":
				_main_rotor = n3d
			elif n_name == "TailRotor":
				_tail_rotor = n3d
			elif n_name.begins_with("Wheel_"):
				_wheels.append(n3d)
				if n_name.begins_with("Wheel_F"):
					_front_wheels.append(n3d)
		for child: Node in node.get_children():
			stack.append(child)


# --- Frozen Duck-Typed Vehicle / Hijack / Damage Interfaces ---

func can_be_hijacked() -> bool:
	return is_hijackable and not _is_dead and _pilot == null and _hijacker == null


func get_hijack_socket_position() -> Vector3:
	if _hijack_socket != null and is_instance_valid(_hijack_socket):
		return _hijack_socket.global_position
	return global_position + Vector3(0.0, 2.35, 0.0)


func begin_hijack(pilot: Node3D) -> bool:
	if not can_be_hijacked() or pilot == null:
		return false
	_hijacker = pilot
	_pilot_fire_primary = false
	_pilot_fire_secondary = false
	return true


func cancel_hijack(pilot: Node3D) -> void:
	if _hijacker == pilot:
		_hijacker = null


func enter_pilot_mode(pilot: Node3D, disguise_board: bool = false) -> bool:
	if _is_dead or pilot == null:
		return false
	if _pilot != null and _pilot != pilot:
		return false
	_pilot = pilot
	_hijacker = null
	ai_enabled = false
	_ai_target = null
	_pilot_move_input = Vector2.ZERO
	_pilot_vertical_input = 0.0
	_pilot_fire_primary = false
	_pilot_fire_secondary = false
	_sync_faction_groups()

	eject_warning_active = (damage_stage == DamageStage.CRITICAL)
	if eject_warning_active:
		_critical_alarm_timer = 0.0

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.increment_stat("vehicles_hijacked", 1)

	var bus: GameEventBus = GameEventBus.instance
	if bus != null:
		var alert_cb: Callable = Callable()
		var reconnect_alert: bool = false
		if disguise_board and AlertDirector.instance != null:
			alert_cb = Callable(AlertDirector.instance, &"_on_vehicle_hijacked")
			if bus.vehicle_hijacked.is_connected(alert_cb):
				bus.vehicle_hijacked.disconnect(alert_cb)
				reconnect_alert = true
		bus.vehicle_hijacked.emit(pilot, self, vehicle_type)
		if reconnect_alert and AlertDirector.instance != null and is_instance_valid(AlertDirector.instance):
			if not bus.vehicle_hijacked.is_connected(alert_cb):
				bus.vehicle_hijacked.connect(alert_cb)
	return true


func exit_pilot_mode() -> Vector3:
	var prev_pilot: Node3D = _pilot
	_pilot = null
	_hijacker = null
	_pilot_move_input = Vector2.ZERO
	_pilot_vertical_input = 0.0
	_pilot_fire_primary = false
	_pilot_fire_secondary = false
	eject_warning_active = false
	_sync_faction_groups()

	var eject_pos: Vector3 = _compute_safe_eject_position()
	if prev_pilot != null and GameEventBus.instance != null:
		GameEventBus.instance.vehicle_exited.emit(prev_pilot, self)
	return eject_pos


func _compute_safe_eject_position() -> Vector3:
	var primary_pos: Vector3 = global_transform * eject_offset
	var world := get_world_3d()
	if world == null or world.direct_space_state == null:
		return primary_pos
	var origin: Vector3 = global_position + Vector3(0.0, 1.35, 0.0)
	var exclude: Array[RID] = [get_rid()]
	var q_right := PhysicsRayQueryParameters3D.create(origin, primary_pos + Vector3(0.0, 0.9, 0.0), 1, exclude)
	if world.direct_space_state.intersect_ray(q_right).is_empty():
		return primary_pos
	var left_offset: Vector3 = Vector3(-eject_offset.x, eject_offset.y, eject_offset.z)
	var left_pos: Vector3 = global_transform * left_offset
	var q_left := PhysicsRayQueryParameters3D.create(origin, left_pos + Vector3(0.0, 0.9, 0.0), 1, exclude)
	if world.direct_space_state.intersect_ray(q_left).is_empty():
		return left_pos
	return get_hijack_socket_position() + Vector3(0.0, 0.85, 0.0)


func destroy_from_hijack() -> void:
	if _is_dead:
		return
	var killer: Node = _hijacker if _hijacker != null else _pilot
	_hijacker = null
	_pilot = null
	_sync_faction_groups()
	_destroy_vehicle(killer)


func apply_damage(info: DamageInfo) -> void:
	if _is_dead or info == null:
		return
	var effective_mit: float = clampf(armor_mitigation * (1.0 - clampf(info.armor_pierce, 0.0, 1.0)), 0.0, 0.90)
	var final_damage: float = maxf(info.amount * (1.0 - effective_mit), 0.0)
	current_hp = maxf(current_hp - final_damage, 0.0)

	var payload: Dictionary = info.to_dict()
	payload["final_amount"] = final_damage
	if GameEventBus.instance != null:
		GameEventBus.instance.damage_dealt.emit(self, payload)

	_on_damaged(info, final_damage)
	_update_damage_stage()

	if current_hp <= 0.0:
		_destroy_vehicle(info.source)


func _on_damaged(_info: DamageInfo, _final_damage: float) -> void:
	pass


func get_health_ratio() -> float:
	return clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)


func get_damage_stage() -> DamageStage:
	return damage_stage


func get_damage_stage_name() -> StringName:
	match damage_stage:
		DamageStage.DAMAGED:
			return &"damaged"
		DamageStage.CRITICAL:
			return &"critical"
		DamageStage.WRECKED:
			return &"wrecked"
		_:
			return &"intact"


func get_damage_speed_multiplier() -> float:
	match damage_stage:
		DamageStage.DAMAGED, DamageStage.CRITICAL:
			return clampf(damaged_speed_multiplier, 0.25, 1.0)
		DamageStage.WRECKED:
			return 0.0
		_:
			return 1.0


func is_eject_warning_active() -> bool:
	return eject_warning_active


func get_critical_alarm_pulse_count() -> int:
	return _critical_alarm_pulse_count


func get_damage_vfx_node() -> Node3D:
	return _damage_vfx_root


func is_dead() -> bool:
	return _is_dead


func get_faction() -> StringName:
	return &"player" if _pilot != null else faction


func is_player_piloted() -> bool:
	return _pilot != null


func get_pilot() -> Node3D:
	return _pilot


func get_pilot_camera_anchor() -> Vector3:
	return global_position + Vector3(0.0, camera_follow_offset.y, 0.0)


func get_vehicle_hud_state() -> Dictionary:
	return {
		"vehicle_type": vehicle_type,
		"display_name": display_name,
		"hp": current_hp,
		"max_hp": max_hp,
		"health_ratio": get_health_ratio(),
		"primary_ammo": primary_ammo,
		"primary_ammo_max": primary_ammo_max,
		"secondary_ammo": secondary_ammo,
		"secondary_ammo_max": secondary_ammo_max,
		"damage_stage": damage_stage,
		"damage_stage_name": get_damage_stage_name(),
		"eject_warning": eject_warning_active,
	}


func set_pilot_inputs(
	move_input: Vector2,
	vertical_input: float,
	aim_point: Vector3,
	fire_primary: bool,
	fire_secondary: bool,
	has_aim_point: bool = true
) -> void:
	_pilot_move_input = Vector2(clampf(move_input.x, -1.0, 1.0), clampf(move_input.y, -1.0, 1.0))
	_pilot_vertical_input = clampf(vertical_input, -1.0, 1.0)
	_pilot_aim_point = aim_point
	_pilot_has_aim_point = has_aim_point
	_pilot_fire_primary = fire_primary
	_pilot_fire_secondary = fire_secondary


# --- 4-Stage Damage State Machine & Visual Emitters ---

func _compute_target_damage_stage() -> DamageStage:
	if _is_dead or current_hp <= 0.0:
		return DamageStage.WRECKED
	var ratio: float = get_health_ratio()
	if ratio <= 0.25:
		return DamageStage.CRITICAL
	if ratio <= 0.50:
		return DamageStage.DAMAGED
	return DamageStage.INTACT


func _update_damage_stage() -> void:
	var next_stage: DamageStage = _compute_target_damage_stage()
	if next_stage == damage_stage:
		return
	damage_stage = next_stage

	match damage_stage:
		DamageStage.INTACT:
			eject_warning_active = false
			if _smoke_particles != null:
				_smoke_particles.emitting = false
			if _sparks_particles != null:
				_sparks_particles.emitting = false
			if _fire_particles != null:
				_fire_particles.emitting = false
			if _wreck_fire_light != null:
				_wreck_fire_light.light_energy = 0.0
				_wreck_fire_light.visible = false
		DamageStage.DAMAGED:
			eject_warning_active = false
			_ensure_damage_vfx_nodes()
			if _smoke_particles != null:
				_smoke_particles.amount_ratio = 0.65
				_smoke_particles.emitting = true
			if _sparks_particles != null:
				_sparks_particles.emitting = true
			if _fire_particles != null:
				_fire_particles.emitting = false
			if _wreck_fire_light != null:
				_wreck_fire_light.light_energy = 0.0
				_wreck_fire_light.visible = false
		DamageStage.CRITICAL:
			_ensure_damage_vfx_nodes()
			if _smoke_particles != null:
				_smoke_particles.amount_ratio = 1.0
				_smoke_particles.emitting = true
			if _sparks_particles != null:
				_sparks_particles.emitting = true
			if _fire_particles != null:
				_fire_particles.amount_ratio = 0.85
				_fire_particles.emitting = true
			if _wreck_fire_light != null:
				_wreck_fire_light.visible = true
				_wreck_fire_light.light_energy = 1.15
			eject_warning_active = is_player_piloted()
			if eject_warning_active:
				_critical_alarm_timer = maxf(critical_alarm_interval, 0.2)
				_emit_critical_alarm_pulse()
		DamageStage.WRECKED:
			eject_warning_active = false
			_ensure_damage_vfx_nodes()
			if _smoke_particles != null:
				_smoke_particles.amount_ratio = 1.0
				_smoke_particles.emitting = true
			if _sparks_particles != null:
				_sparks_particles.emitting = true
			if _fire_particles != null:
				_fire_particles.amount_ratio = 1.0
				_fire_particles.emitting = true
			if _wreck_fire_light != null:
				_wreck_fire_light.visible = true
				_wreck_fire_light.light_energy = 1.55


func _emit_critical_alarm_pulse() -> void:
	_critical_alarm_pulse_count += 1
	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(critical_alarm_sfx, global_position, 0.72)
		GameEventBus.instance.camera_shake_requested.emit(0.10)


func _try_emit_dry_click(origin: Vector3) -> void:
	if _dry_click_cd > 0.0:
		return
	_dry_click_cd = 0.22
	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(dry_click_sfx, origin, 0.55)


func _ensure_damage_vfx_nodes() -> void:
	if _damage_vfx_root != null and is_instance_valid(_damage_vfx_root):
		return
	_damage_vfx_root = Node3D.new()
	_damage_vfx_root.name = "VehicleDamageVFX"
	if _engine_damage_anchor != null and is_instance_valid(_engine_damage_anchor):
		_engine_damage_anchor.add_child(_damage_vfx_root)
		_damage_vfx_root.position = Vector3.ZERO
	else:
		add_child(_damage_vfx_root)
		var top_y: float = 1.95
		var col_shape: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D
		if col_shape != null and col_shape.shape is BoxShape3D:
			top_y = col_shape.position.y + (col_shape.shape as BoxShape3D).size.y * 0.45
		_damage_vfx_root.position = Vector3(0.0, top_y, 0.45)

	# Smoke emitter (soft grey-charcoal rising plume, zero pitch-black spheres).
	var smoke_grad := Gradient.new()
	smoke_grad.set_color(0, Color(0.24, 0.24, 0.25, 0.0))
	smoke_grad.set_color(1, Color(0.32, 0.32, 0.33, 0.0))
	smoke_grad.add_point(0.18, Color(0.18, 0.18, 0.19, 0.52))
	smoke_grad.add_point(0.62, Color(0.26, 0.26, 0.27, 0.30))
	var smoke_ramp := GradientTexture1D.new()
	smoke_ramp.gradient = smoke_grad

	var smoke_pm := ParticleProcessMaterial.new()
	smoke_pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	smoke_pm.emission_sphere_radius = 0.38
	smoke_pm.direction = Vector3(0.12, 1.0, -0.10)
	smoke_pm.spread = 18.0
	smoke_pm.initial_velocity_min = 2.0
	smoke_pm.initial_velocity_max = 3.8
	smoke_pm.gravity = Vector3(0.25, 0.75, -0.20)
	smoke_pm.damping_min = 0.25
	smoke_pm.damping_max = 0.55
	smoke_pm.scale_min = 0.65
	smoke_pm.scale_max = 1.45
	smoke_pm.turbulence_enabled = true
	smoke_pm.turbulence_noise_strength = 0.95
	smoke_pm.turbulence_noise_scale = 2.4
	smoke_pm.color_ramp = smoke_ramp

	var smoke_mat := StandardMaterial3D.new()
	smoke_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	smoke_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	smoke_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	smoke_mat.vertex_color_use_as_albedo = true
	smoke_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	smoke_mat.billboard_keep_scale = true
	if ResourceLoader.exists(SMOKE_TEX_PATH):
		smoke_mat.albedo_texture = ResourceLoader.load(SMOKE_TEX_PATH) as Texture2D
	_damage_vfx_materials.append(smoke_mat)

	var smoke_quad := QuadMesh.new()
	smoke_quad.size = Vector2(2.1, 2.1)
	smoke_quad.material = smoke_mat

	_smoke_particles = GPUParticles3D.new()
	_smoke_particles.name = "DamageSmoke"
	_smoke_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_smoke_particles.amount = 24
	_smoke_particles.lifetime = 3.2
	_smoke_particles.emitting = false
	_smoke_particles.visibility_aabb = AABB(Vector3(-6.0, -1.5, -6.0), Vector3(12.0, 18.0, 12.0))
	_smoke_particles.process_material = smoke_pm
	_smoke_particles.draw_pass_1 = smoke_quad
	_damage_vfx_root.add_child(_smoke_particles)

	# Sparks / embers emitter (intermittent warm orange-gold flecks).
	var spark_grad := Gradient.new()
	spark_grad.set_color(0, Color(1.35, 0.85, 0.35, 0.0))
	spark_grad.set_color(1, Color(0.45, 0.12, 0.02, 0.0))
	spark_grad.add_point(0.18, Color(1.25, 0.62, 0.16, 0.90))
	spark_grad.add_point(0.75, Color(0.88, 0.28, 0.05, 0.50))
	var spark_ramp := GradientTexture1D.new()
	spark_ramp.gradient = spark_grad

	var spark_pm := ParticleProcessMaterial.new()
	spark_pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	spark_pm.emission_sphere_radius = 0.32
	spark_pm.direction = Vector3(0.0, 1.0, 0.0)
	spark_pm.spread = 48.0
	spark_pm.initial_velocity_min = 2.4
	spark_pm.initial_velocity_max = 5.2
	spark_pm.gravity = Vector3(0.0, -5.5, 0.0)
	spark_pm.scale_min = 0.18
	spark_pm.scale_max = 0.42
	spark_pm.color_ramp = spark_ramp

	var spark_mat := StandardMaterial3D.new()
	spark_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	spark_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	spark_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	spark_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	spark_mat.vertex_color_use_as_albedo = true
	spark_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	spark_mat.billboard_keep_scale = true
	if ResourceLoader.exists(EMBER_TEX_PATH):
		spark_mat.albedo_texture = ResourceLoader.load(EMBER_TEX_PATH) as Texture2D
	_damage_vfx_materials.append(spark_mat)

	var spark_quad := QuadMesh.new()
	spark_quad.size = Vector2(0.18, 0.24)
	spark_quad.material = spark_mat

	_sparks_particles = GPUParticles3D.new()
	_sparks_particles.name = "DamageSparks"
	_sparks_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sparks_particles.amount = 16
	_sparks_particles.lifetime = 1.15
	_sparks_particles.emitting = false
	_sparks_particles.visibility_aabb = AABB(Vector3(-4.0, -1.5, -4.0), Vector3(8.0, 8.0, 8.0))
	_sparks_particles.process_material = spark_pm
	_sparks_particles.draw_pass_1 = spark_quad
	_damage_vfx_root.add_child(_sparks_particles)

	# Fire core emitter (active in CRITICAL & WRECKED stages).
	var fire_grad := Gradient.new()
	fire_grad.set_color(0, Color(1.45, 0.95, 0.35, 0.0))
	fire_grad.set_color(1, Color(0.16, 0.04, 0.01, 0.0))
	fire_grad.add_point(0.18, Color(1.38, 0.58, 0.12, 0.90))
	fire_grad.add_point(0.58, Color(0.88, 0.24, 0.04, 0.48))
	var fire_ramp := GradientTexture1D.new()
	fire_ramp.gradient = fire_grad

	var fire_pm := ParticleProcessMaterial.new()
	fire_pm.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	fire_pm.emission_sphere_radius = 0.34
	fire_pm.direction = Vector3(0.05, 1.0, -0.05)
	fire_pm.spread = 20.0
	fire_pm.initial_velocity_min = 1.4
	fire_pm.initial_velocity_max = 2.8
	fire_pm.gravity = Vector3(0.12, 1.65, -0.08)
	fire_pm.scale_min = 0.52
	fire_pm.scale_max = 1.05
	fire_pm.color_ramp = fire_ramp

	var fire_mat := StandardMaterial3D.new()
	fire_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	fire_mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	fire_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	fire_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	fire_mat.vertex_color_use_as_albedo = true
	fire_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	fire_mat.billboard_keep_scale = true
	if ResourceLoader.exists(FIRE_TEX_PATH):
		fire_mat.albedo_texture = ResourceLoader.load(FIRE_TEX_PATH) as Texture2D
	_damage_vfx_materials.append(fire_mat)

	var fire_quad := QuadMesh.new()
	fire_quad.size = Vector2(1.35, 1.65)
	fire_quad.material = fire_mat

	_fire_particles = GPUParticles3D.new()
	_fire_particles.name = "DamageFire"
	_fire_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_fire_particles.amount = 18
	_fire_particles.lifetime = 0.72
	_fire_particles.emitting = false
	_fire_particles.visibility_aabb = AABB(Vector3(-3.0, -1.0, -3.0), Vector3(6.0, 6.0, 6.0))
	_fire_particles.process_material = fire_pm
	_fire_particles.draw_pass_1 = fire_quad
	_damage_vfx_root.add_child(_fire_particles)

	_wreck_fire_light = OmniLight3D.new()
	_wreck_fire_light.name = "DamageFireLight"
	_wreck_fire_light.position = Vector3(0.0, 0.65, 0.0)
	_wreck_fire_light.light_color = Color(1.0, 0.50, 0.15, 1.0)
	_wreck_fire_light.light_energy = 0.0
	_wreck_fire_light.omni_range = 8.0
	_wreck_fire_light.omni_attenuation = 1.45
	_wreck_fire_light.shadow_enabled = false
	_wreck_fire_light.visible = false
	_damage_vfx_root.add_child(_wreck_fire_light)


func _apply_wreck_fade_progress(remaining_alpha: float) -> void:
	var a: float = clampf(remaining_alpha, 0.0, 1.0)
	if _wreck_fade_material != null:
		if a < 0.99:
			_wreck_fade_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_wreck_fade_material.albedo_color = Color(0.11, 0.11, 0.115, a)
	if _smoke_particles != null:
		_smoke_particles.emitting = a > 0.25
	if _fire_particles != null:
		_fire_particles.emitting = a > 0.25
	if _sparks_particles != null:
		_sparks_particles.emitting = a > 0.25
	if _wreck_fire_light != null:
		_wreck_fire_light.light_energy = 1.55 * a
		if a <= 0.05:
			_wreck_fire_light.visible = false


# --- Shared Destruction, Ordnance & AI Targeting Helpers ---

func _destroy_vehicle(killer: Node) -> void:
	if _is_dead:
		return
	_is_dead = true
	if _contact_shadow != null and is_instance_valid(_contact_shadow):
		_contact_shadow.set_shadow_suppressed(true)
	current_hp = 0.0
	ai_enabled = false
	_ai_target = null
	_pilot_fire_primary = false
	_pilot_fire_secondary = false
	eject_warning_active = false
	if is_in_group("hijackable"):
		remove_from_group("hijackable")
	if is_in_group("vehicle"):
		remove_from_group("vehicle")

	if _pilot != null:
		exit_pilot_mode()
	_hijacker = null

	_update_damage_stage()

	var blast_pos: Vector3 = global_position + Vector3(0.0, 1.2, 0.0)
	_apply_explosion_aoe(blast_pos, killer)
	_apply_destroyed_visual_tint()

	_wreck_timer = 0.0
	_wreck_cleanup_scheduled = true

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.increment_stat("vehicles_destroyed", 1)
		if killer != null and (killer is Player or killer.is_in_group("faction_player")):
			BlacklightGameState.instance.add_ep(ep_reward)

	if GameEventBus.instance != null:
		GameEventBus.instance.vehicle_destroyed.emit(self, blast_pos)
		GameEventBus.instance.entity_killed.emit(self, killer, vehicle_type, ep_reward, blast_pos)
		GameEventBus.instance.camera_shake_requested.emit(0.65)

	_on_vehicle_destroyed(killer)


func _on_vehicle_destroyed(_killer: Node) -> void:
	pass


func _apply_explosion_aoe(blast_pos: Vector3, killer: Node) -> void:
	var tree := get_tree()
	if tree == null:
		return
	var blast_faction: StringName = &"player" if (killer != null and killer is Player) else &"neutral"
	var damaged_ids: Dictionary = {}
	for candidate: Node in tree.get_nodes_in_group("damageable"):
		if candidate == null or not is_instance_valid(candidate) or candidate == self:
			continue
		if candidate == killer:
			continue
		if not (candidate is Node3D):
			continue
		var c3d: Node3D = candidate as Node3D
		var dist: float = c3d.global_position.distance_to(blast_pos)
		if dist <= explosion_radius and candidate.has_method("apply_damage"):
			var falloff: float = clampf(1.0 - dist / maxf(explosion_radius, 0.1), 0.25, 1.0)
			var dir: Vector3 = (c3d.global_position - blast_pos).normalized() if dist > 0.05 else Vector3.UP
			var dmg: DamageInfo = DamageInfo.create(
				explosion_damage * falloff,
				killer if killer != null else self,
				blast_faction,
				blast_pos,
				(dir + Vector3.UP * 0.5).normalized() * explosion_knockback * falloff,
				&"explosive",
				0.75,
				0.04
			)
			candidate.call("apply_damage", dmg)
			damaged_ids[candidate.get_instance_id()] = true

	var impulse_targets: Array[Node] = []
	for prop_node: Node in tree.get_nodes_in_group("throwable"):
		impulse_targets.append(prop_node)
	for car_node: Node in tree.get_nodes_in_group("traffic_car"):
		if not (car_node in impulse_targets):
			impulse_targets.append(car_node)

	var launched_ids: Dictionary = {}
	for prop_node: Node in impulse_targets:
		if prop_node == null or not is_instance_valid(prop_node) or prop_node == self or prop_node == killer:
			continue
		var pid: int = prop_node.get_instance_id()
		if launched_ids.has(pid):
			continue
		if prop_node is RigidBody3D:
			var rb: RigidBody3D = prop_node as RigidBody3D
			var delta_v: Vector3 = rb.global_position - blast_pos
			var dist: float = delta_v.length()
			if dist <= explosion_radius:
				var dir: Vector3 = delta_v.normalized() if dist > 0.05 else Vector3.UP
				var falloff: float = clampf(1.0 - dist / maxf(explosion_radius, 0.1), 0.25, 1.0)
				rb.apply_central_impulse((dir + Vector3.UP * 0.55).normalized() * explosion_knockback * falloff * rb.mass)
				launched_ids[pid] = true
		elif prop_node is Node3D and prop_node.has_method("apply_explosion_impulse"):
			var p3d: Node3D = prop_node as Node3D
			var delta_v: Vector3 = p3d.global_position - blast_pos
			var dist: float = delta_v.length()
			if dist <= explosion_radius:
				var dir: Vector3 = delta_v.normalized() if dist > 0.05 else Vector3.UP
				var falloff: float = clampf(1.0 - dist / maxf(explosion_radius, 0.1), 0.30, 1.0)
				var extra_dmg: float = 0.0 if damaged_ids.has(pid) else explosion_damage * falloff
				p3d.call("apply_explosion_impulse", (dir + Vector3.UP * 0.65).normalized() * explosion_knockback * falloff, extra_dmg)
				launched_ids[pid] = true


func _apply_destroyed_visual_tint() -> void:
	if _model_root == null:
		return
	var charred := StandardMaterial3D.new()
	charred.albedo_color = Color(0.11, 0.11, 0.115, 1.0)
	charred.roughness = 0.94
	charred.metallic = 0.12
	_wreck_fade_material = charred
	var stack: Array[Node] = [_model_root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi: MeshInstance3D = n as MeshInstance3D
			if String(mi.name) != "RotorBlurDisc":
				mi.material_override = charred
		for child: Node in n.get_children():
			stack.append(child)


func _get_or_create_ordnance_pool() -> OrdnancePoolHost:
	if _ordnance_pool_host != null and is_instance_valid(_ordnance_pool_host) and _ordnance_pool_host.is_inside_tree():
		return _ordnance_pool_host
	var host := OrdnancePoolHost.new()
	host.name = "VehicleOrdnancePool"
	var tree: SceneTree = get_tree()
	var mount_parent: Node = null
	if tree != null and tree.current_scene != null:
		mount_parent = tree.current_scene
	elif get_parent() != null:
		mount_parent = get_parent()
	else:
		mount_parent = self
	mount_parent.add_child(host)
	_ordnance_pool_host = host
	return host


func _spawn_ordnance(
	origin: Vector3,
	direction: Vector3,
	speed: float,
	damage_amount: float,
	splash_radius: float,
	armor_pierce: float,
	knockback_force: float,
	damage_type: StringName,
	fire_sfx: StringName,
	homing_target: Node3D = null,
	homing_turn_rate: float = 0.0
) -> OrdnanceProjectile:
	var dir: Vector3 = direction.normalized() if direction.length_squared() > 0.0001 else -global_transform.basis.z.normalized()
	var pool_host: OrdnancePoolHost = _get_or_create_ordnance_pool()
	var bolt: OrdnanceProjectile = pool_host.acquire()

	# Strict AGENTS.md collision contract:
	# Player-piloted ordnance = Layer 4 (bit 8, PlayerHitbox), Mask = World(1) | Enemy(4) | Throwable(32).
	# AI-fired ordnance       = Layer 5 (bit 16, EnemyHitbox), Mask = World(1) | Player(2) | Enemy(4).
	var col_layer: int = 8 if is_player_piloted() else 16
	var col_mask: int = (1 | 4 | 32) if is_player_piloted() else (1 | 2 | 4)

	bolt.activate_from_pool(
		origin,
		dir,
		speed,
		damage_amount,
		splash_radius,
		armor_pierce,
		knockback_force,
		damage_type,
		self,
		get_faction(),
		col_layer,
		col_mask,
		homing_target,
		homing_turn_rate
	)

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(fire_sfx, origin, 0.85)
	return bolt


func _update_ai_target_scan(delta: float) -> void:
	_ai_scan_timer -= delta
	if _ai_scan_timer > 0.0 and _is_valid_hostile(_ai_target):
		return
	_ai_scan_timer = maxf(ai_target_scan_interval, 0.05)
	_ai_target = _find_nearest_hostile(ai_detect_range)


func _find_nearest_hostile(max_range: float) -> Node3D:
	var tree := get_tree()
	if tree == null:
		return null
	var best: Node3D = null
	var best_dist_sq: float = max_range * max_range

	var candidates: Array[Node] = []
	for n: Node in tree.get_nodes_in_group("damageable"):
		candidates.append(n)
	for n: Node in tree.get_nodes_in_group("ai_actor"):
		if not (n in candidates):
			candidates.append(n)

	# Also discover Player node cleanly if not in "damageable" yet.
	var root_node: Node = tree.current_scene
	if root_node != null:
		var p_node: Node = root_node.get_node_or_null("Player")
		if p_node != null and not (p_node in candidates):
			candidates.append(p_node)

	for node: Node in candidates:
		if not (node is Node3D):
			continue
		var c3d: Node3D = node as Node3D
		if not _is_valid_hostile(c3d):
			continue
		var d_sq: float = global_position.distance_squared_to(c3d.global_position)
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best = c3d
	return best


func _is_valid_hostile(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target) or target == self:
		return false
	if target == _pilot or target == _hijacker:
		return false
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		return false

	var my_faction: StringName = get_faction()
	var target_faction: StringName = StringName(str(target.call("get_faction"))) if target.has_method("get_faction") else &""
	if target.is_in_group("faction_infected") or target_faction == &"infected":
		return my_faction == &"aegis" or my_faction == &"player"

	if my_faction == &"player":
		if target.is_in_group("faction_aegis") or target_faction == &"aegis":
			return true
		return false

	if my_faction == &"aegis":
		if target is Player or target.is_in_group("faction_player") or target_faction == &"player":
			return _is_player_hostile_to_aegis()
	return false


func _is_player_hostile_to_aegis() -> bool:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		return true
	if gs.stealth_state == &"compromised" or gs.alert_level >= 2:
		return true
	var disguised_as_aegis: bool = gs.is_disguised and String(gs.active_disguise_id).begins_with("aegis")
	if disguised_as_aegis:
		return false
	return not gs.is_disguised and gs.alert_level >= 1
