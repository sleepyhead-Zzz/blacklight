class_name PlayerCombatComponent
extends Node3D

## Owns the Player's Layer 4 (PlayerHitbox) Area3D attack sweep, per-swing hit deduplication,
## DamageInfo construction, single-source EventBus hitstop dispatch, bleed DoT, upgrade modifier
## scaling, and zero-allocation radial/line AoE impacts (Charge Moves, Air Attacks, GroundPound, Devastators).
## Hitbox stays strictly disabled (monitoring = false) outside active attack frames.

@onready var hitbox_area: Area3D = $HitboxArea
@onready var hitbox_shape: CollisionShape3D = $HitboxArea/CollisionShape3D

var _owner_player: Node3D = null
var _hitstop_ctrl: HitstopController = null
var _active_power: PowerConfig = null
var _active_attack_type: StringName = &"light"
var _active_combo_step: int = 1
var _active_move_opts: Dictionary = {}
var _hitbox_active: bool = false
var _hit_target_ids: Dictionary = {}

# Cached reusable physics shapes (zero per-call heap allocations in perform_radial_aoe / perform_line_aoe).
var _cached_aoe_sphere: SphereShape3D = null
var _cached_line_box: BoxShape3D = null
var _bleed_entries: Array[Dictionary] = []


func _ready() -> void:
	_resolve_owner_refs()
	_cached_aoe_sphere = SphereShape3D.new()
	_cached_aoe_sphere.radius = 4.0
	_cached_line_box = BoxShape3D.new()
	_cached_line_box.size = Vector3(2.0, 2.0, 8.0)

	if hitbox_area != null:
		hitbox_area.collision_layer = 8 # Layer 4: PlayerHitbox
		hitbox_area.collision_mask = 4 | 32 # Layer 3 (Enemy) | Layer 6 (Throwable)
		hitbox_area.monitoring = false
		hitbox_area.monitorable = false
		if not hitbox_area.body_entered.is_connected(_on_hitbox_body_entered):
			hitbox_area.body_entered.connect(_on_hitbox_body_entered)
		if not hitbox_area.area_entered.is_connected(_on_hitbox_area_entered):
			hitbox_area.area_entered.connect(_on_hitbox_area_entered)


func _exit_tree() -> void:
	_bleed_entries.clear()


func _resolve_owner_refs() -> void:
	var cur: Node = get_parent()
	while cur != null:
		if cur is Player:
			_owner_player = cur as Node3D
			_hitstop_ctrl = cur.get_node_or_null("HitstopController") as HitstopController
			return
		cur = cur.get_parent()


func get_cached_aoe_sphere() -> SphereShape3D:
	if _cached_aoe_sphere == null:
		_cached_aoe_sphere = SphereShape3D.new()
	return _cached_aoe_sphere


func get_active_bleed_count() -> int:
	return _bleed_entries.size()


func is_hitbox_active() -> bool:
	return _hitbox_active and hitbox_area != null and hitbox_area.monitoring


func begin_attack(
	attack_type: StringName,
	power_cfg: PowerConfig,
	combo_step: int = 1,
	move_opts: Dictionary = {}
) -> void:
	_active_attack_type = attack_type
	_active_power = power_cfg if power_cfg != null else PowerConfig.new()
	_active_combo_step = maxi(combo_step, 1)
	_active_move_opts = move_opts.duplicate()
	_hit_target_ids.clear()
	_configure_hitbox_geometry(_active_power, _active_move_opts)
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
	_active_move_opts.clear()


func _configure_hitbox_geometry(power_cfg: PowerConfig, move_opts: Dictionary = {}) -> void:
	if hitbox_shape == null or hitbox_area == null:
		return
	var box: BoxShape3D = hitbox_shape.shape as BoxShape3D
	if box == null:
		box = BoxShape3D.new()
		hitbox_shape.shape = box

	var range_mult: float = 1.0
	if power_cfg.power_id == &"whipfist":
		range_mult = maxf(BiomassPowerComponent.read_upgrade_modifier("whipfist_range_mult", 1.0), 0.5)

	var hb_scale: Vector3 = Vector3.ONE
	var scale_v: Variant = move_opts.get("hitbox_scale", Vector3.ONE)
	if scale_v is Vector3:
		hb_scale = scale_v as Vector3

	var ext: Vector3 = power_cfg.hitbox_extents
	var x_w: float = maxf(ext.x * hb_scale.x, 0.8)
	var y_h: float = maxf(ext.y * hb_scale.y, 1.0)
	var z_len: float = maxf(ext.z, power_cfg.range_m) * range_mult * hb_scale.z
	box.size = Vector3(x_w, y_h, z_len)
	# Extend hitbox forward along BodyPivot -Z starting just in front of Alex.
	hitbox_area.position = Vector3(0.0, 1.05, -(z_len * 0.5 + 0.25))


func _physics_process(delta: float) -> void:
	if _hitbox_active:
		_sweep_current_hitbox()
	if not _bleed_entries.is_empty():
		_tick_bleed_effects(delta)


func _tick_bleed_effects(delta: float) -> void:
	var idx: int = _bleed_entries.size() - 1
	while idx >= 0:
		var entry: Dictionary = _bleed_entries[idx]
		var target_v: Variant = entry.get("target", null)
		if not (target_v is Node) or not is_instance_valid(target_v):
			_bleed_entries.remove_at(idx)
			idx -= 1
			continue
		var target: Node = target_v as Node
		if not target.is_inside_tree() or (target.has_method("is_dead") and bool(target.call("is_dead"))):
			_bleed_entries.remove_at(idx)
			idx -= 1
			continue

		var timer: float = float(entry["timer"]) - delta
		if timer <= 0.0:
			var dmg_per_tick: float = float(entry["damage_per_tick"])
			var hit_pos: Vector3 = (target as Node3D).global_position + Vector3.UP * 1.0 if target is Node3D else global_position
			var bleed_info: DamageInfo = DamageInfo.create(
				dmg_per_tick,
				_owner_player,
				&"player",
				hit_pos,
				Vector3.ZERO,
				&"bleed",
				0.25,
				0.0
			)
			target.call("apply_damage", bleed_info)
			var ticks_left: int = int(entry["ticks_left"]) - 1
			if ticks_left <= 0:
				_bleed_entries.remove_at(idx)
			else:
				entry["ticks_left"] = ticks_left
				entry["timer"] = float(entry["tick_interval"])
		else:
			entry["timer"] = timer
		idx -= 1


func apply_bleed_to_target(target: Node, damage_per_tick: float, ticks: int = 3, interval: float = 0.45) -> void:
	if target == null or not is_instance_valid(target) or damage_per_tick <= 0.01:
		return
	var tid: int = target.get_instance_id()
	for entry: Dictionary in _bleed_entries:
		if int(entry.get("target_id", -1)) == tid:
			entry["ticks_left"] = maxi(int(entry["ticks_left"]), ticks)
			entry["damage_per_tick"] = maxf(float(entry["damage_per_tick"]), damage_per_tick)
			return
	_bleed_entries.append({
		"target": target,
		"target_id": tid,
		"ticks_left": ticks,
		"tick_interval": maxf(interval, 0.1),
		"timer": maxf(interval, 0.1),
		"damage_per_tick": damage_per_tick,
	})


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


func _is_armored_or_heavy_target(target: Node) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if target.is_in_group(&"vehicle") or target.is_in_group(&"tank") or target.is_in_group(&"hunter"):
		return true
	if "armor_mitigation" in target and float(target.get("armor_mitigation")) >= 0.20:
		return true
	if "archetype_id" in target:
		var arch: String = String(target.get("archetype_id")).to_lower()
		if arch.contains("hunter") or arch.contains("tank") or arch.contains("apc") or arch.contains("juggernaut") or arch.contains("boss"):
			return true
	if "stats_config" in target:
		var sc: Variant = target.get("stats_config")
		if sc != null and "armor_mitigation" in sc and float(sc.get("armor_mitigation")) >= 0.20:
			return true
	return false


func _grant_combat_critical_mass(base_amount: float) -> void:
	if _owner_player == null or base_amount <= 0.0:
		return
	var hc: PlayerHealthComponent = _owner_player.get_node_or_null("PlayerHealthComponent") as PlayerHealthComponent
	if hc == null:
		return
	# Avoid double-multiplying if PlayerHealthComponent applies critical_mass_gain_mult internally.
	var hc_scales_internally: bool = hc.has_method("get_critical_mass_gain_mult") or ("APPLIES_CM_GAIN_MULT" in hc)
	if hc_scales_internally:
		hc.add_critical_mass(base_amount)
	else:
		var cm_mult: float = maxf(BiomassPowerComponent.read_upgrade_modifier("critical_mass_gain_mult", 1.0), 0.1)
		hc.add_critical_mass(base_amount * cm_mult)


func _request_hitstop(duration: float, actors: Array, shake_trauma: float = 0.0) -> void:
	if duration <= 0.001:
		return
	if GameEventBus.instance != null:
		# Single-source dispatch via EventBus.hitstop_requested (no duplicate direct trigger!).
		GameEventBus.instance.hitstop_requested.emit(duration, actors)
		if shake_trauma > 0.001:
			GameEventBus.instance.camera_shake_requested.emit(shake_trauma)
	elif _hitstop_ctrl != null:
		_hitstop_ctrl.trigger(duration, actors)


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
	var move_dmg_mult: float = float(_active_move_opts.get("damage_mult", 1.0))
	dmg_amount *= move_dmg_mult

	var armored_crit: float = float(_active_move_opts.get("armored_crit_mult", 1.0))
	if armored_crit > 1.0 and _is_armored_or_heavy_target(target):
		dmg_amount *= armored_crit

	var fwd: Vector3 = -global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		fwd = Vector3.FORWARD
	else:
		fwd = fwd.normalized()

	var hit_pos: Vector3 = (target as Node3D).global_position + Vector3.UP * 1.0 if target is Node3D else global_position
	var default_kb_scale: float = 1.45 if (_active_attack_type == &"heavy" or _active_attack_type == &"charge") else (1.25 if _active_combo_step >= 3 else 1.0)
	var kb_scale: float = float(_active_move_opts.get("knockback_mult", default_kb_scale))
	var up_launch: float = float(_active_move_opts.get("upward_launch", 3.2 if _active_attack_type == &"heavy" else 1.4))
	var kb_vec: Vector3 = fwd * (_active_power.knockback * kb_scale) + Vector3.UP * up_launch
	var hitstop_mult: float = float(_active_move_opts.get("hitstop_mult", 1.35 if _active_attack_type == &"heavy" else 1.0))
	var hitstop_dur: float = _active_power.hitstop_sec * hitstop_mult
	var eff_ap: float = clampf(_active_power.armor_pierce + float(_active_move_opts.get("armor_pierce_bonus", 0.0)), 0.0, 1.0)

	var info: DamageInfo = DamageInfo.create(
		dmg_amount,
		_owner_player,
		&"player",
		hit_pos,
		kb_vec,
		_active_power.damage_type,
		eff_ap,
		hitstop_dur
	)
	target.call("apply_damage", info)

	if bool(_active_move_opts.get("applies_bleed", _active_power.power_id == &"claws")):
		apply_bleed_to_target(target, maxf(dmg_amount * 0.14, 3.0), 3, 0.45)

	# Build Critical Mass on landed melee strikes (scaled by critical_mass_gain_mult).
	var base_cm: float = 0.08 if (_active_attack_type == &"heavy" or _active_attack_type == &"charge" or _active_attack_type == &"air") else 0.04
	_grant_combat_critical_mass(base_cm)

	var shake: float = 0.28 if (_active_attack_type == &"heavy" or _active_attack_type == &"charge") else 0.12
	_request_hitstop(hitstop_dur, [_owner_player, target], shake)


func compute_scaled_damage(base_damage: float, power_cfg: PowerConfig) -> float:
	var melee_mult: float = maxf(BiomassPowerComponent.read_upgrade_modifier("melee_damage_mult", 1.0), 0.1)
	var power_mult: float = 1.0
	if power_cfg != null and power_cfg.power_id != &"":
		var specific_key: String = "%s_damage_mult" % String(power_cfg.power_id)
		power_mult = maxf(BiomassPowerComponent.read_upgrade_modifier(specific_key, 1.0), 0.1)
	return base_damage * melee_mult * power_mult


func get_combo_damage(power_cfg: PowerConfig, attack_type: StringName, combo_step: int) -> float:
	if power_cfg == null:
		return 15.0
	var base_dmg: float = power_cfg.damage_light
	if attack_type == &"heavy" or attack_type == &"charge" or attack_type == &"air":
		base_dmg = power_cfg.damage_heavy
	else:
		var step_mult: float = 1.0
		if combo_step == 2:
			step_mult = 1.15
		elif combo_step == 3:
			step_mult = 1.40
		elif combo_step >= 4:
			step_mult = 1.60
		base_dmg = power_cfg.damage_light * step_mult
	return compute_scaled_damage(base_dmg, power_cfg)


func perform_radial_aoe(
	origin: Vector3,
	radius: float,
	damage_amount: float,
	knockback: float,
	damage_type: StringName = &"blunt",
	armor_pierce: float = 0.70,
	hitstop_dur: float = 0.0,
	armored_crit_mult: float = 1.0,
	applies_bleed: bool = false,
	exclude_already_hit: bool = false
) -> Array[Node]:
	var affected: Array[Node] = []
	var world: World3D = get_world_3d()
	if world == null or world.direct_space_state == null:
		return affected

	if _cached_aoe_sphere == null:
		_cached_aoe_sphere = SphereShape3D.new()
	_cached_aoe_sphere.radius = maxf(radius, 0.5)

	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _cached_aoe_sphere
	query.transform = Transform3D(Basis.IDENTITY, origin)
	query.collision_mask = 4 | 32 # Layer 3 (Enemy) | Layer 6 (Throwable)
	query.collide_with_bodies = true
	query.collide_with_areas = true
	if _owner_player is CollisionObject3D:
		query.exclude = [(_owner_player as CollisionObject3D).get_rid()]

	var seen_ids: Dictionary = {}
	var hits: Array[Dictionary] = world.direct_space_state.intersect_shape(query, 32)
	var hitstop_actors: Array = [_owner_player]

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
		if seen_ids.has(tid) or (exclude_already_hit and _hit_target_ids.has(tid)):
			continue
		seen_ids[tid] = true
		if exclude_already_hit:
			_hit_target_ids[tid] = true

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
			var final_dmg: float = damage_amount * falloff
			if armored_crit_mult > 1.0 and _is_armored_or_heavy_target(target):
				final_dmg *= armored_crit_mult
			var info: DamageInfo = DamageInfo.create(
				final_dmg,
				_owner_player,
				&"player",
				target_pos,
				impulse,
				damage_type,
				armor_pierce,
				maxf(hitstop_dur, 0.06)
			)
			target.call("apply_damage", info)
			if applies_bleed:
				apply_bleed_to_target(target, maxf(final_dmg * 0.14, 3.0), 3, 0.45)
			if hitstop_actors.size() < 5:
				hitstop_actors.append(target)
		elif target is RigidBody3D:
			var rb: RigidBody3D = target as RigidBody3D
			rb.apply_central_impulse(impulse * rb.mass * 0.6)

		affected.append(target)

	if not affected.is_empty():
		if damage_type != &"devastator":
			_grant_combat_critical_mass(0.06)
		if hitstop_dur > 0.001:
			_request_hitstop(hitstop_dur, hitstop_actors, 0.22)

	return affected


func perform_line_aoe(
	origin: Vector3,
	direction: Vector3,
	length: float,
	half_width: float,
	damage_amount: float,
	knockback: float,
	damage_type: StringName = &"pierce",
	armor_pierce: float = 0.65,
	hitstop_dur: float = 0.055,
	applies_bleed: bool = false,
	exclude_already_hit: bool = false
) -> Array[Node]:
	var affected: Array[Node] = []
	var world: World3D = get_world_3d()
	if world == null or world.direct_space_state == null:
		return affected

	var dir: Vector3 = Vector3(direction.x, 0.0, direction.z)
	if dir.length_squared() < 0.0001:
		dir = -global_transform.basis.z
		dir.y = 0.0
	if dir.length_squared() < 0.0001:
		dir = Vector3.FORWARD
	else:
		dir = dir.normalized()

	var clamped_len: float = maxf(length, 1.0)
	var clamped_w: float = maxf(half_width, 0.6)
	if _cached_line_box == null:
		_cached_line_box = BoxShape3D.new()
	_cached_line_box.size = Vector3(clamped_w * 2.0, 2.6, clamped_len)

	var yaw: float = atan2(-dir.x, -dir.z)
	var box_basis: Basis = Basis(Vector3.UP, yaw)
	var box_center: Vector3 = origin + Vector3(0.0, 1.1, 0.0) + dir * (clamped_len * 0.5 + 0.35)

	var query := PhysicsShapeQueryParameters3D.new()
	query.shape = _cached_line_box
	query.transform = Transform3D(box_basis, box_center)
	query.collision_mask = 4 | 32
	query.collide_with_bodies = true
	query.collide_with_areas = true
	if _owner_player is CollisionObject3D:
		query.exclude = [(_owner_player as CollisionObject3D).get_rid()]

	var seen_ids: Dictionary = {}
	var hits: Array[Dictionary] = world.direct_space_state.intersect_shape(query, 32)
	var hitstop_actors: Array = [_owner_player]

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
		if seen_ids.has(tid) or (exclude_already_hit and _hit_target_ids.has(tid)):
			continue
		seen_ids[tid] = true
		if exclude_already_hit:
			_hit_target_ids[tid] = true

		var target_pos: Vector3 = (target as Node3D).global_position if target is Node3D else box_center
		var impulse: Vector3 = dir * knockback + Vector3.UP * (knockback * 0.45)

		if target.is_in_group(&"damageable") and target.has_method("apply_damage"):
			var info: DamageInfo = DamageInfo.create(
				damage_amount,
				_owner_player,
				&"player",
				target_pos,
				impulse,
				damage_type,
				armor_pierce,
				maxf(hitstop_dur, 0.05)
			)
			target.call("apply_damage", info)
			if applies_bleed:
				apply_bleed_to_target(target, maxf(damage_amount * 0.12, 3.0), 3, 0.45)
			if hitstop_actors.size() < 5:
				hitstop_actors.append(target)
		elif target is RigidBody3D:
			var rb: RigidBody3D = target as RigidBody3D
			rb.apply_central_impulse(impulse * rb.mass * 0.65)

		affected.append(target)

	if not affected.is_empty():
		_grant_combat_critical_mass(0.08)
		if hitstop_dur > 0.001:
			_request_hitstop(hitstop_dur, hitstop_actors, 0.28)

	return affected
