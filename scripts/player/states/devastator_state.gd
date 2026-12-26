class_name DevastatorState
extends PlayerState

## Prototype Critical Mass Devastator FSM state supporting all 3 distinct Devastators:
##   1. `groundspike_graveyard`: r=14.0m ground-level radial AoE (240 dmg, AP=1.0, kb=26)
##   2. `tendril_barrage`: r=22.0m full 3D sphere piercing AoE (210 dmg, AP=0.85, kb=20) hitting airborne helis & walls
##   3. `critical_pain`: 28.0m frontal piercing biomass beam (r=3.2m capsule, 420 dmg, AP=1.0, kb=30)
## Consumes `devastator_damage_mult` & `devastator_radius_mult` upgrade modifiers and reuses cached shapes (0 per-cast allocs).

const DEVASTATOR_GROUNDSPIKE: StringName = &"groundspike_graveyard"
const DEVASTATOR_TENDRIL_BARRAGE: StringName = &"tendril_barrage"
const DEVASTATOR_CRITICAL_PAIN: StringName = &"critical_pain"

@export var cast_duration: float = 0.72
@export var eruption_time: float = 0.22

@export_group("Groundspike Graveyard")
@export var devastator_radius: float = 14.0
@export var devastator_damage: float = 240.0
@export var devastator_knockback: float = 26.0
@export var devastator_armor_pierce: float = 1.0
@export var groundspike_max_height: float = 5.5

@export_group("Tendril Barrage")
@export var tendril_radius: float = 22.0
@export var tendril_damage: float = 210.0
@export var tendril_knockback: float = 20.0
@export var tendril_armor_pierce: float = 0.85

@export_group("Critical Pain")
@export var critical_pain_length: float = 28.0
@export var critical_pain_radius: float = 3.2
@export var critical_pain_damage: float = 420.0
@export var critical_pain_knockback: float = 30.0
@export var critical_pain_armor_pierce: float = 1.0

var _devastator_id: StringName = DEVASTATOR_GROUNDSPIKE
var _elapsed: float = 0.0
var _erupted: bool = false
var _valid_cast: bool = false
var _last_affected_count: int = 0
var _last_effective_radius: float = 0.0
var _last_effective_damage: float = 0.0

var _cached_sphere: SphereShape3D = null
var _cached_capsule: CapsuleShape3D = null
var _cached_query: PhysicsShapeQueryParameters3D = null


func _exit_tree() -> void:
	_cached_query = null
	_cached_sphere = null
	_cached_capsule = null


func get_active_devastator_id() -> StringName:
	return _devastator_id


func get_last_affected_count() -> int:
	return _last_affected_count


func get_last_effective_radius() -> float:
	return _last_effective_radius


func get_last_effective_damage() -> float:
	return _last_effective_damage


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_devastator_id = _resolve_devastator_id(data)
	_elapsed = 0.0
	_erupted = false
	_valid_cast = false
	_last_affected_count = 0

	if player.health_component == null or not player.health_component.consume_critical_mass():
		return

	_valid_cast = true
	player.health_component.set_invulnerable(cast_duration + 0.15)
	player.velocity = Vector3.ZERO
	player.set_target_fov(get_config().base_fov + 3.0)

	if player.visual_root != null:
		if player.visual_root.has_method("play_action_animation"):
			player.visual_root.call("play_action_animation", "Devastator_Groundspike", 1.0)
		if player.visual_root.has_method("trigger_weapon_surge"):
			player.visual_root.call("trigger_weapon_surge", 1.0)

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"devastator_charge", player.global_position, 1.0)


func exit() -> void:
	player.set_target_fov(get_config().base_fov)
	if player.visual_root != null and player.visual_root.has_method("clear_action_animation"):
		player.visual_root.call("clear_action_animation")


func physics_update(delta: float) -> void:
	if not _valid_cast:
		state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")
		return

	_elapsed += delta
	player.apply_horizontal_velocity(Vector3.ZERO, get_config().ground_deceleration * 2.0, delta)
	player.apply_gravity(delta, 1.0)
	player.move_and_slide()

	if not _erupted and _elapsed >= eruption_time:
		_trigger_eruption()

	if _elapsed >= cast_duration:
		if not player.is_on_floor():
			state_machine.transition_to(&"FallState")
		else:
			state_machine.transition_to(&"IdleState")


func _resolve_devastator_id(data: Dictionary) -> StringName:
	var req: StringName = &""
	if data.has("devastator_id"):
		req = StringName(str(data.get("devastator_id", "")))
	if req == &"":
		if player.power_component != null and player.power_component.has_method("get_active_devastator_id"):
			req = StringName(str(player.power_component.call("get_active_devastator_id")))
		else:
			var bp: Variant = player.get("biomass_power")
			if bp is Object and (bp as Object).has_method("get_active_devastator_id"):
				req = StringName(str((bp as Object).call("get_active_devastator_id")))
	if req == &"" or req == &"groundspike":
		return DEVASTATOR_GROUNDSPIKE
	if req == DEVASTATOR_TENDRIL_BARRAGE or req == DEVASTATOR_CRITICAL_PAIN or req == DEVASTATOR_GROUNDSPIKE:
		return req
	return DEVASTATOR_GROUNDSPIKE


func _trigger_eruption() -> void:
	_erupted = true
	var dmg_mult: float = maxf(_get_upgrade_modifier("devastator_damage_mult", 1.0), 0.1)
	var rad_mult: float = maxf(_get_upgrade_modifier("devastator_radius_mult", 1.0), 0.1)

	var affected: Array[Node] = []
	var broadcast_radius: float = devastator_radius * rad_mult

	if _devastator_id == DEVASTATOR_TENDRIL_BARRAGE:
		var eff_radius: float = tendril_radius * rad_mult
		var eff_dmg: float = tendril_damage * dmg_mult
		broadcast_radius = eff_radius
		_last_effective_radius = eff_radius
		_last_effective_damage = eff_dmg
		affected = _perform_3d_sphere_aoe(
			player.global_position + Vector3.UP * 1.2,
			eff_radius,
			eff_dmg,
			tendril_knockback,
			tendril_armor_pierce
		)
	elif _devastator_id == DEVASTATOR_CRITICAL_PAIN:
		var eff_length: float = critical_pain_length * rad_mult
		var eff_beam_radius: float = critical_pain_radius * rad_mult
		var eff_dmg: float = critical_pain_damage * dmg_mult
		broadcast_radius = eff_length
		_last_effective_radius = eff_length
		_last_effective_damage = eff_dmg
		var beam_dir: Vector3 = _resolve_beam_direction()
		affected = _perform_frontal_beam_aoe(
			player.global_position + Vector3.UP * 1.2,
			beam_dir,
			eff_length,
			eff_beam_radius,
			eff_dmg,
			critical_pain_knockback,
			critical_pain_armor_pierce
		)
	else:
		var eff_radius: float = devastator_radius * rad_mult
		var eff_dmg: float = devastator_damage * dmg_mult
		broadcast_radius = eff_radius
		_last_effective_radius = eff_radius
		_last_effective_damage = eff_dmg
		affected = _perform_ground_radial_aoe(
			player.global_position,
			eff_radius,
			groundspike_max_height,
			eff_dmg,
			devastator_knockback,
			devastator_armor_pierce
		)

	_last_affected_count = affected.size()

	if GameEventBus.instance != null:
		GameEventBus.instance.devastator_triggered.emit(_devastator_id, player.global_position, broadcast_radius)
		GameEventBus.instance.camera_shake_requested.emit(1.0 if _devastator_id == DEVASTATOR_TENDRIL_BARRAGE else 0.95)
		GameEventBus.instance.sfx_requested.emit(&"devastator_groundspike", player.global_position, 1.0)


func _ensure_cached_query() -> PhysicsShapeQueryParameters3D:
	if _cached_query == null:
		_cached_query = PhysicsShapeQueryParameters3D.new()
		_cached_query.collision_mask = 4 | 32 # Layer 3 (Enemy) | Layer 6 (Throwable)
		_cached_query.collide_with_bodies = true
		_cached_query.collide_with_areas = true
	if player is CollisionObject3D:
		_cached_query.exclude = [player.get_rid()]
	return _cached_query


func _ensure_cached_sphere(radius: float) -> SphereShape3D:
	if _cached_sphere == null:
		_cached_sphere = SphereShape3D.new()
	_cached_sphere.radius = maxf(radius, 0.5)
	return _cached_sphere


func _ensure_cached_capsule(radius: float, height: float) -> CapsuleShape3D:
	if _cached_capsule == null:
		_cached_capsule = CapsuleShape3D.new()
	_cached_capsule.radius = maxf(radius, 0.5)
	_cached_capsule.height = maxf(height, _cached_capsule.radius * 2.0 + 0.5)
	return _cached_capsule


func _resolve_damageable(raw: Node) -> Node:
	var cur: Node = raw
	while cur != null:
		if cur == player:
			return null
		if cur.is_in_group(&"damageable") and cur.has_method("apply_damage"):
			return cur
		cur = cur.get_parent()
	return null


func _perform_ground_radial_aoe(
	origin: Vector3,
	radius: float,
	max_height_diff: float,
	damage_amount: float,
	knockback: float,
	armor_pierce: float
) -> Array[Node]:
	var affected: Array[Node] = []
	var world: World3D = player.get_world_3d()
	if world == null or world.direct_space_state == null:
		return affected

	var query: PhysicsShapeQueryParameters3D = _ensure_cached_query()
	query.shape = _ensure_cached_sphere(radius)
	query.transform = Transform3D(Basis.IDENTITY, origin)

	var seen_ids: Dictionary = {}
	var hits: Array[Dictionary] = world.direct_space_state.intersect_shape(query, 48)
	for hit: Dictionary in hits:
		var col_v: Variant = hit.get("collider", null)
		if not (col_v is Node):
			continue
		var raw: Node = col_v as Node
		var target: Node = _resolve_damageable(raw)
		if target == null and raw is RigidBody3D and raw != player:
			target = raw
		if target == null:
			continue
		var tid: int = target.get_instance_id()
		if seen_ids.has(tid):
			continue

		var target_pos: Vector3 = (target as Node3D).global_position if target is Node3D else origin
		# Groundspike Graveyard erupts along ground level and does not strike high airborne gunships.
		if absf(target_pos.y - origin.y) > max_height_diff:
			continue

		seen_ids[tid] = true
		var delta_vec: Vector3 = target_pos - origin
		var horiz_vec := Vector3(delta_vec.x, 0.0, delta_vec.z)
		var horiz_dist: float = horiz_vec.length()
		var horiz_dir: Vector3 = horiz_vec.normalized() if horiz_dist > 0.001 else Vector3.FORWARD
		var falloff: float = clampf(1.0 - (horiz_dist / maxf(radius, 0.5)) * 0.45, 0.55, 1.0)
		var impulse: Vector3 = horiz_dir * (knockback * falloff) + Vector3.UP * (knockback * 0.45 * falloff)

		_deliver_devastator_hit(target, target_pos, damage_amount * falloff, impulse, armor_pierce)
		affected.append(target)

	return affected


func _perform_3d_sphere_aoe(
	origin: Vector3,
	radius: float,
	damage_amount: float,
	knockback: float,
	armor_pierce: float
) -> Array[Node]:
	var affected: Array[Node] = []
	var world: World3D = player.get_world_3d()
	if world == null or world.direct_space_state == null:
		return affected

	var query: PhysicsShapeQueryParameters3D = _ensure_cached_query()
	query.shape = _ensure_cached_sphere(radius)
	query.transform = Transform3D(Basis.IDENTITY, origin)

	var seen_ids: Dictionary = {}
	var hits: Array[Dictionary] = world.direct_space_state.intersect_shape(query, 64)
	for hit: Dictionary in hits:
		var col_v: Variant = hit.get("collider", null)
		if not (col_v is Node):
			continue
		var raw: Node = col_v as Node
		var target: Node = _resolve_damageable(raw)
		if target == null and raw is RigidBody3D and raw != player:
			target = raw
		if target == null:
			continue
		var tid: int = target.get_instance_id()
		if seen_ids.has(tid):
			continue
		seen_ids[tid] = true

		var target_pos: Vector3 = (target as Node3D).global_position if target is Node3D else origin
		var delta_vec: Vector3 = target_pos - origin
		var dist_3d: float = delta_vec.length()
		var push_dir: Vector3 = delta_vec.normalized() if dist_3d > 0.001 else Vector3.UP
		var falloff: float = clampf(1.0 - (dist_3d / maxf(radius, 0.5)) * 0.40, 0.60, 1.0)
		var impulse: Vector3 = push_dir * (knockback * falloff) + Vector3.UP * (knockback * 0.25 * falloff)

		_deliver_devastator_hit(target, target_pos, damage_amount * falloff, impulse, armor_pierce)
		affected.append(target)

	return affected


func _perform_frontal_beam_aoe(
	origin: Vector3,
	beam_dir: Vector3,
	beam_length: float,
	beam_radius: float,
	damage_amount: float,
	knockback: float,
	armor_pierce: float
) -> Array[Node]:
	var affected: Array[Node] = []
	var world: World3D = player.get_world_3d()
	if world == null or world.direct_space_state == null:
		return affected

	var dir: Vector3 = beam_dir.normalized() if beam_dir.length_squared() > 0.0001 else Vector3.FORWARD
	var up_ref: Vector3 = Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT
	var x_axis: Vector3 = up_ref.cross(dir).normalized()
	var z_axis: Vector3 = dir.cross(x_axis).normalized()
	var capsule_basis := Basis(x_axis, dir, z_axis).orthonormalized()
	var capsule_center: Vector3 = origin + dir * (beam_length * 0.5)

	var query: PhysicsShapeQueryParameters3D = _ensure_cached_query()
	query.shape = _ensure_cached_capsule(beam_radius, beam_length + beam_radius * 2.0)
	query.transform = Transform3D(capsule_basis, capsule_center)

	var seen_ids: Dictionary = {}
	var hits: Array[Dictionary] = world.direct_space_state.intersect_shape(query, 64)
	for hit: Dictionary in hits:
		var col_v: Variant = hit.get("collider", null)
		if not (col_v is Node):
			continue
		var raw: Node = col_v as Node
		var target: Node = _resolve_damageable(raw)
		if target == null and raw is RigidBody3D and raw != player:
			target = raw
		if target == null:
			continue
		var tid: int = target.get_instance_id()
		if seen_ids.has(tid):
			continue

		var target_pos: Vector3 = (target as Node3D).global_position if target is Node3D else origin
		var target_center: Vector3 = target_pos + Vector3.UP * 1.0
		var rel: Vector3 = target_center - origin
		var along: float = rel.dot(dir)
		# Strictly frontal beam: targets behind the player are never struck.
		if along < 0.0 or along > beam_length + 1.5:
			continue
		var perp_dist: float = (rel - dir * along).length()
		if perp_dist > beam_radius + 1.2:
			continue

		seen_ids[tid] = true
		var falloff: float = clampf(1.0 - (along / maxf(beam_length, 1.0)) * 0.25, 0.75, 1.0)
		var impulse: Vector3 = dir * (knockback * falloff) + Vector3.UP * (knockback * 0.30 * falloff)

		_deliver_devastator_hit(target, target_center, damage_amount * falloff, impulse, armor_pierce)
		affected.append(target)

	return affected


func _deliver_devastator_hit(
	target: Node,
	hit_pos: Vector3,
	damage_amount: float,
	impulse: Vector3,
	armor_pierce: float
) -> void:
	if target.is_in_group(&"damageable") and target.has_method("apply_damage"):
		var info: DamageInfo = DamageInfo.create(
			damage_amount,
			player,
			&"player",
			hit_pos,
			impulse,
			&"devastator",
			armor_pierce,
			0.06
		)
		target.call("apply_damage", info)
	elif target is RigidBody3D:
		var rb: RigidBody3D = target as RigidBody3D
		rb.apply_central_impulse(impulse * rb.mass * 0.6)


func _resolve_beam_direction() -> Vector3:
	if player.targeting_component != null:
		var locked: Node3D = player.targeting_component.get_locked_target()
		if locked != null and is_instance_valid(locked):
			var to_locked: Vector3 = (locked.global_position + Vector3.UP * 1.0) - (player.global_position + Vector3.UP * 1.2)
			if to_locked.length_squared() > 0.01:
				return to_locked.normalized()
	if player.camera_pivot != null:
		var raw_cam_fwd: Vector3 = -player.camera_pivot.global_transform.basis.z
		# Allow aiming upward at airborne targets while keeping default downward shoulder pitch horizontal.
		if raw_cam_fwd.y > 0.08:
			return raw_cam_fwd.normalized()
	return player.get_body_forward()


func _get_upgrade_modifier(key: String, default_val: float = 1.0) -> float:
	var sn_key: StringName = StringName(key)
	if BlacklightGameState.instance != null:
		var mods_v: Variant = BlacklightGameState.instance.get_meta("upgrade_modifiers", {})
		if mods_v is Dictionary:
			var mods: Dictionary = mods_v as Dictionary
			if mods.has(key):
				return float(mods[key])
			if mods.has(sn_key):
				return float(mods[sn_key])
	if UpgradeManager.instance != null:
		var um_mods: Dictionary = UpgradeManager.instance.active_modifiers
		if um_mods.has(key):
			return float(um_mods[key])
		if um_mods.has(sn_key):
			return float(um_mods[sn_key])
	return default_val
