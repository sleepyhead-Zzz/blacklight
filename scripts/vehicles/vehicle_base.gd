class_name VehicleBase
extends CharacterBody3D

## Shared base class for all military and civilian vehicles (Tank, APC, Attack Helicopter, Traffic Car).
## Implements the frozen Prototype duck-typed interfaces for Damage, Hijack, Pilot Control,
## AI Target Acquisition, Articulated GLB Node Discovery, and Layer 4/5 Ordnance Firing.

class OrdnanceProjectile extends Area3D:
	var velocity: Vector3 = Vector3.ZERO
	var damage_amount: float = 40.0
	var splash_radius: float = 0.0
	var armor_pierce: float = 0.4
	var knockback_force: float = 12.0
	var damage_type: StringName = &"explosive"
	var source_node: Node = null
	var source_faction: StringName = &"blackwatch"
	var homing_target: Node3D = null
	var homing_turn_rate: float = 0.0
	var max_lifetime: float = 4.5
	var impact_sfx: StringName = &"explosion_heavy"
	var _age: float = 0.0
	var _detonated: bool = false

	func _ready() -> void:
		var col := CollisionShape3D.new()
		var sphere := SphereShape3D.new()
		sphere.radius = 0.35 if splash_radius > 0.5 else 0.20
		col.shape = sphere
		add_child(col)

		var visual := MeshInstance3D.new()
		visual.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.04 if splash_radius <= 0.5 else 0.09
		cyl.bottom_radius = cyl.top_radius * 1.25
		cyl.height = 0.55 if splash_radius <= 0.5 else 0.95
		visual.mesh = cyl
		visual.rotation_degrees = Vector3(90.0, 0.0, 0.0)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.24, 0.24, 0.22, 1.0) if splash_radius > 0.5 else Color(0.86, 0.72, 0.34, 1.0)
		mat.roughness = 0.42
		mat.metallic = 0.65
		visual.material_override = mat
		add_child(visual)

		body_entered.connect(_on_body_entered)

	func _valid_source() -> Node:
		return source_node if (source_node != null and is_instance_valid(source_node)) else null

	func _physics_process(delta: float) -> void:
		if _detonated:
			return
		_age += delta
		if _age >= max_lifetime:
			_detonated = true
			queue_free()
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
		if _detonated or body == null or (valid_src != null and body == valid_src):
			return
		_detonate(body, global_position)

	func _detonate(direct_target: Node, hit_pos: Vector3) -> void:
		if _detonated:
			return
		_detonated = true

		var valid_src: Node = _valid_source()
		var hit_set: Dictionary = {}
		if direct_target != null and (valid_src == null or direct_target != valid_src):
			_apply_hit_to_node(direct_target, hit_pos, 1.0)
			hit_set[direct_target.get_instance_id()] = true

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

				for prop_node: Node in tree.get_nodes_in_group("throwable"):
					if prop_node == null or not is_instance_valid(prop_node) or (valid_src != null and prop_node == valid_src):
						continue
					if prop_node is RigidBody3D:
						var rb: RigidBody3D = prop_node as RigidBody3D
						var delta_v: Vector3 = rb.global_position - hit_pos
						var dist: float = delta_v.length()
						if dist <= splash_radius:
							var dir: Vector3 = delta_v.normalized() if dist > 0.05 else Vector3.UP
							var scale_f: float = clampf(1.0 - dist / maxf(splash_radius, 0.1), 0.2, 1.0)
							rb.apply_central_impulse((dir + Vector3.UP * 0.45).normalized() * knockback_force * scale_f * rb.mass)

			if GameEventBus.instance != null:
				GameEventBus.instance.sfx_requested.emit(impact_sfx, hit_pos, 0.9)
				GameEventBus.instance.camera_shake_requested.emit(clampf(splash_radius / 18.0, 0.15, 0.55))

		queue_free()

	func _apply_hit_to_node(target: Node, hit_pos: Vector3, scale_factor: float) -> void:
		if not target.has_method("apply_damage"):
			return
		# Friendly fire guard: AI Blackwatch shells ignore fellow Blackwatch actors/vehicles.
		if target.has_method("get_faction"):
			var target_faction: StringName = StringName(str(target.call("get_faction")))
			if target_faction == source_faction and source_faction == &"blackwatch":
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


@export_group("Identity & Vitals")
@export var vehicle_type: StringName = &"apc"
@export var display_name: String = "Blackwatch Vehicle"
@export var model_rel_path: String = ""
@export var max_hp: float = 450.0
@export var armor_mitigation: float = 0.35
@export var ep_reward: int = 800
@export var faction: StringName = &"blackwatch"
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

@export_group("Visual Grounding")
@export var enable_contact_shadow: bool = true
@export var contact_shadow_size: Vector2 = Vector2.ZERO
@export_range(0.0, 0.95, 0.01) var contact_shadow_opacity: float = 0.66
@export var contact_shadow_max_distance: float = 6.0

var current_hp: float = 450.0
var primary_ammo: int = 40
var secondary_ammo: int = 240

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
var _main_rotor: Node3D = null
var _tail_rotor: Node3D = null
var _wheels: Array[Node3D] = []
var _front_wheels: Array[Node3D] = []
var _contact_shadow: ContactShadow3D = null


func _ready() -> void:
	current_hp = maxf(max_hp, 1.0)
	primary_ammo = primary_ammo_max
	secondary_ammo = secondary_ammo_max
	_setup_groups()
	_setup_model_and_nodes()


func _setup_groups() -> void:
	add_to_group("vehicle")
	add_to_group("damageable")
	if is_hijackable:
		add_to_group("hijackable")
	_sync_faction_groups()


func _sync_faction_groups() -> void:
	for grp: String in ["faction_blackwatch", "faction_civilian", "faction_player"]:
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


func enter_pilot_mode(pilot: Node3D) -> bool:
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

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.increment_stat("vehicles_hijacked", 1)
	if GameEventBus.instance != null:
		GameEventBus.instance.vehicle_hijacked.emit(pilot, self, vehicle_type)
	return true


func exit_pilot_mode() -> Vector3:
	var prev_pilot: Node3D = _pilot
	_pilot = null
	_hijacker = null
	_pilot_move_input = Vector2.ZERO
	_pilot_vertical_input = 0.0
	_pilot_fire_primary = false
	_pilot_fire_secondary = false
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

	if current_hp <= 0.0:
		_destroy_vehicle(info.source)


func _on_damaged(_info: DamageInfo, _final_damage: float) -> void:
	pass


func get_health_ratio() -> float:
	return clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)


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
	if is_in_group("hijackable"):
		remove_from_group("hijackable")

	if _pilot != null:
		exit_pilot_mode()
	_hijacker = null

	var blast_pos: Vector3 = global_position + Vector3(0.0, 1.2, 0.0)
	_apply_explosion_aoe(blast_pos, killer)
	_apply_destroyed_visual_tint()

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.increment_stat("vehicles_destroyed", 1)
		if killer != null and (killer is Player or killer.is_in_group("faction_player")):
			BlacklightGameState.instance.add_ep(ep_reward)

	if GameEventBus.instance != null:
		GameEventBus.instance.vehicle_destroyed.emit(self, blast_pos)
		GameEventBus.instance.entity_killed.emit(self, killer, vehicle_type, ep_reward, blast_pos)
		GameEventBus.instance.sfx_requested.emit(&"explosion_heavy", blast_pos, 1.0)
		GameEventBus.instance.camera_shake_requested.emit(0.65)

	_on_vehicle_destroyed(killer)


func _on_vehicle_destroyed(_killer: Node) -> void:
	pass


func _apply_explosion_aoe(blast_pos: Vector3, killer: Node) -> void:
	var tree := get_tree()
	if tree == null:
		return
	var blast_faction: StringName = &"player" if (killer != null and killer is Player) else &"neutral"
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


func _apply_destroyed_visual_tint() -> void:
	if _model_root == null:
		return
	var charred := StandardMaterial3D.new()
	charred.albedo_color = Color(0.11, 0.11, 0.115, 1.0)
	charred.roughness = 0.94
	charred.metallic = 0.12
	var stack: Array[Node] = [_model_root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			(n as MeshInstance3D).material_override = charred
		for child: Node in n.get_children():
			stack.append(child)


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
	var bolt := OrdnanceProjectile.new()
	bolt.velocity = dir * speed
	bolt.damage_amount = damage_amount
	bolt.splash_radius = splash_radius
	bolt.armor_pierce = armor_pierce
	bolt.knockback_force = knockback_force
	bolt.damage_type = damage_type
	bolt.source_node = self
	bolt.source_faction = get_faction()
	bolt.homing_target = homing_target
	bolt.homing_turn_rate = homing_turn_rate

	# Strict AGENTS.md collision contract:
	# Player-piloted ordnance = Layer 4 (bit 8, PlayerHitbox), Mask = World(1) | Enemy(4) | Throwable(32).
	# AI-fired ordnance       = Layer 5 (bit 16, EnemyHitbox), Mask = World(1) | Player(2) | Enemy(4).
	if is_player_piloted():
		bolt.collision_layer = 8
		bolt.collision_mask = 1 | 4 | 32
	else:
		bolt.collision_layer = 16
		bolt.collision_mask = 1 | 2 | 4

	var container: Node = get_parent() if get_parent() != null else self
	container.add_child(bolt)
	bolt.global_position = origin
	if dir.length_squared() > 0.001:
		var up_ref: Vector3 = Vector3.UP if absf(dir.dot(Vector3.UP)) < 0.98 else Vector3.RIGHT
		bolt.look_at(origin + dir, up_ref)

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(fire_sfx, origin, 0.85)
		GameEventBus.instance.attack_performed.emit(self, damage_type, vehicle_type)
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
		return my_faction == &"blackwatch" or my_faction == &"player"

	if my_faction == &"player":
		if target.is_in_group("faction_blackwatch") or target_faction == &"blackwatch":
			return true
		return false

	if my_faction == &"blackwatch":
		if target is Player or target.is_in_group("faction_player") or target_faction == &"player":
			return _is_player_hostile_to_blackwatch()
	return false


func _is_player_hostile_to_blackwatch() -> bool:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		return true
	if gs.stealth_state == &"compromised" or gs.alert_level >= 2:
		return true
	var disguised_as_bw: bool = gs.is_disguised and String(gs.active_disguise_id).begins_with("blackwatch")
	if disguised_as_bw:
		return false
	return not gs.is_disguised and gs.alert_level >= 1
