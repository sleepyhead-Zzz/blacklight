class_name PlayerCombatComponent
extends Node3D

## Owns the Player's Layer 4 (PlayerHitbox) Area3D attack sweep, per-swing hit deduplication,
## DamageInfo construction, hitstop dispatch, and radial AoE impacts (GroundPound / Devastators).
## Hitbox stays strictly disabled (monitoring = false) outside active attack frames.

@onready var hitbox_area: Area3D = $HitboxArea
@onready var hitbox_shape: CollisionShape3D = $HitboxArea/CollisionShape3D

var _owner_player: Node3D = null
var _hitstop_ctrl: HitstopController = null
var _active_power: PowerConfig = null
var _active_attack_type: StringName = &"light"
var _active_combo_step: int = 1
var _hitbox_active: bool = false
var _hit_target_ids: Dictionary = {}


func _ready() -> void:
	_resolve_owner_refs()
	if hitbox_area != null:
		hitbox_area.collision_layer = 8 # Layer 4: PlayerHitbox
		hitbox_area.collision_mask = 4 | 32 # Layer 3 (Enemy) | Layer 6 (Throwable)
		hitbox_area.monitoring = false
		hitbox_area.monitorable = false
		if not hitbox_area.body_entered.is_connected(_on_hitbox_body_entered):
			hitbox_area.body_entered.connect(_on_hitbox_body_entered)
		if not hitbox_area.area_entered.is_connected(_on_hitbox_area_entered):
			hitbox_area.area_entered.connect(_on_hitbox_area_entered)


func _resolve_owner_refs() -> void:
	var cur: Node = get_parent()
	while cur != null:
		if cur is Player:
			_owner_player = cur as Node3D
			_hitstop_ctrl = cur.get_node_or_null("HitstopController") as HitstopController
			return
		cur = cur.get_parent()


func is_hitbox_active() -> bool:
	return _hitbox_active and hitbox_area != null and hitbox_area.monitoring


func begin_attack(attack_type: StringName, power_cfg: PowerConfig, combo_step: int = 1) -> void:
	_active_attack_type = attack_type
	_active_power = power_cfg if power_cfg != null else PowerConfig.new()
	_active_combo_step = maxi(combo_step, 1)
	_hit_target_ids.clear()
	_configure_hitbox_geometry(_active_power)
	set_hitbox_active(false)

	if GameEventBus.instance != null:
		GameEventBus.instance.attack_performed.emit(_owner_player, _active_attack_type, _active_power.power_id)


func set_hitbox_active(active: bool) -> void:
	_hitbox_active = active
	if hitbox_area == null:
		return
	hitbox_area.monitoring = active
	hitbox_area.monitorable = active
	if active:
		_sweep_current_hitbox()


func end_attack() -> void:
	set_hitbox_active(false)
	_hit_target_ids.clear()


func _configure_hitbox_geometry(power_cfg: PowerConfig) -> void:
	if hitbox_shape == null or hitbox_area == null:
		return
	var box: BoxShape3D = hitbox_shape.shape as BoxShape3D
	if box == null:
		box = BoxShape3D.new()
		hitbox_shape.shape = box
	var ext: Vector3 = power_cfg.hitbox_extents
	var z_len: float = maxf(ext.z, power_cfg.range_m)
	box.size = Vector3(maxf(ext.x, 0.8), maxf(ext.y, 1.0), z_len)
	# Extend hitbox forward along BodyPivot -Z starting just in front of Alex.
	hitbox_area.position = Vector3(0.0, 1.05, -(z_len * 0.5 + 0.25))


func _physics_process(_delta: float) -> void:
	if _hitbox_active:
		_sweep_current_hitbox()


func _sweep_current_hitbox() -> void:
	if hitbox_area == null or hitbox_shape == null:
		return
	# 1. Check Area3D overlapping bodies & areas.
	for body: Node3D in hitbox_area.get_overlapping_bodies():
		_try_hit_target(body)
	for area: Area3D in hitbox_area.get_overlapping_areas():
		_try_hit_target(area)

	# 2. Immediate direct_space_state shape query guarantees zero-latency hits even on the first active physics frame.
	var world: World3D = get_world_3d()
	if world == null or world.direct_space_state == null or hitbox_shape.shape == null:
		return
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = hitbox_shape.shape
	query.transform = hitbox_shape.global_transform
	query.collision_mask = 4 | 32
	query.collide_with_bodies = true
	query.collide_with_areas = true
	if _owner_player is CollisionObject3D:
		query.exclude = [(_owner_player as CollisionObject3D).get_rid()]
	var hits: Array[Dictionary] = world.direct_space_state.intersect_shape(query, 16)
	for hit: Dictionary in hits:
		var collider_v: Variant = hit.get("collider", null)
		if collider_v is Node:
			_try_hit_target(collider_v as Node)


func _on_hitbox_body_entered(body: Node3D) -> void:
	if _hitbox_active:
		_try_hit_target(body)


func _on_hitbox_area_entered(area: Area3D) -> void:
	if _hitbox_active:
		_try_hit_target(area)


func _resolve_damageable(node: Node) -> Node:
	var cur: Node = node
	while cur != null:
		if cur == _owner_player:
			return null
		if cur.is_in_group(&"damageable") and cur.has_method("apply_damage"):
			return cur
		cur = cur.get_parent()
	return null


func _try_hit_target(raw_node: Node) -> void:
	if not _hitbox_active or raw_node == null or _active_power == null:
		return
	var target: Node = _resolve_damageable(raw_node)
	if target == null:
		return
	var tid: int = target.get_instance_id()
	if _hit_target_ids.has(tid):
		return
	_hit_target_ids[tid] = true

	var dmg_amount: float = get_combo_damage(_active_power, _active_attack_type, _active_combo_step)
	var fwd: Vector3 = -global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		fwd = Vector3.FORWARD
	else:
		fwd = fwd.normalized()

	var hit_pos: Vector3 = (target as Node3D).global_position + Vector3.UP * 1.0 if target is Node3D else global_position
	var kb_scale: float = 1.45 if _active_attack_type == &"heavy" else (1.25 if _active_combo_step >= 3 else 1.0)
	var kb_vec: Vector3 = fwd * (_active_power.knockback * kb_scale) + Vector3.UP * (3.2 if _active_attack_type == &"heavy" else 1.4)
	var hitstop_dur: float = _active_power.hitstop_sec * (1.35 if _active_attack_type == &"heavy" else 1.0)

	var info: DamageInfo = DamageInfo.create(
		dmg_amount,
		_owner_player,
		&"player",
		hit_pos,
		kb_vec,
		_active_power.damage_type,
		_active_power.armor_pierce,
		hitstop_dur
	)
	target.call("apply_damage", info)

	# Build small Critical Mass on landed melee strikes.
	if _owner_player != null:
		var hc: PlayerHealthComponent = _owner_player.get_node_or_null("PlayerHealthComponent") as PlayerHealthComponent
		if hc != null:
			hc.add_critical_mass(0.08 if _active_attack_type == &"heavy" else 0.04)

	if hitstop_dur > 0.001:
		if _hitstop_ctrl != null:
			_hitstop_ctrl.trigger(hitstop_dur, [_owner_player, target])
		if GameEventBus.instance != null:
			GameEventBus.instance.hitstop_requested.emit(hitstop_dur, [_owner_player, target])
			GameEventBus.instance.camera_shake_requested.emit(0.26 if _active_attack_type == &"heavy" else 0.12)


func get_combo_damage(power_cfg: PowerConfig, attack_type: StringName, combo_step: int) -> float:
	if power_cfg == null:
		return 15.0
	if attack_type == &"heavy":
		return power_cfg.damage_heavy
	var step_mult: float = 1.0
	if combo_step == 2:
		step_mult = 1.15
	elif combo_step >= 3:
		step_mult = 1.40
	return power_cfg.damage_light * step_mult


func perform_radial_aoe(
	origin: Vector3,
	radius: float,
	damage_amount: float,
	knockback: float,
	damage_type: StringName = &"blunt",
	armor_pierce: float = 0.70
) -> Array[Node]:
	var affected: Array[Node] = []
	var world: World3D = get_world_3d()
	if world == null or world.direct_space_state == null:
		return affected

	var sphere := SphereShape3D.new()
	sphere.radius = maxf(radius, 0.5)
	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = sphere
	query.transform = Transform3D(Basis.IDENTITY, origin)
	query.collision_mask = 4 | 32 # Layer 3 (Enemy) | Layer 6 (Throwable)
	query.collide_with_bodies = true
	query.collide_with_areas = true
	if _owner_player is CollisionObject3D:
		query.exclude = [(_owner_player as CollisionObject3D).get_rid()]

	var seen_ids: Dictionary = {}
	var hits: Array[Dictionary] = world.direct_space_state.intersect_shape(query, 32)
	for hit: Dictionary in hits:
		var collider_v: Variant = hit.get("collider", null)
		if not (collider_v is Node):
			continue
		var raw: Node = collider_v as Node
		var target: Node = _resolve_damageable(raw)
		if target == null and raw is RigidBody3D and raw != _owner_player:
			target = raw
		if target == null:
			continue
		var tid: int = target.get_instance_id()
		if seen_ids.has(tid):
			continue
		seen_ids[tid] = true

		var target_pos: Vector3 = (target as Node3D).global_position if target is Node3D else origin
		var delta_vec: Vector3 = target_pos - origin
		var dist: float = delta_vec.length()
		var horiz_dir: Vector3 = Vector3(delta_vec.x, 0.0, delta_vec.z)
		if horiz_dir.length_squared() < 0.001:
			horiz_dir = Vector3.FORWARD
		else:
			horiz_dir = horiz_dir.normalized()

		var falloff: float = clampf(1.0 - (dist / maxf(radius, 0.5)) * 0.55, 0.45, 1.0)
		var impulse: Vector3 = horiz_dir * (knockback * falloff) + Vector3.UP * (knockback * 0.42 * falloff)

		if target.is_in_group(&"damageable") and target.has_method("apply_damage"):
			var info: DamageInfo = DamageInfo.create(
				damage_amount * falloff,
				_owner_player,
				&"player",
				target_pos,
				impulse,
				damage_type,
				armor_pierce,
				0.06
			)
			target.call("apply_damage", info)
		elif target is RigidBody3D:
			var rb: RigidBody3D = target as RigidBody3D
			rb.apply_central_impulse(impulse * rb.mass * 0.6)

		affected.append(target)

	return affected
