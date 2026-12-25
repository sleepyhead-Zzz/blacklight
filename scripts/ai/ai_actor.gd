class_name AiActor
extends CharacterBody3D

## Modular Prototype AI actor base for Civilians, Blackwatch Soldiers/Heavies/Commanders,
## Infected Walkers, and Hunters.
## - Strictly Layer 3 Enemy (collision_layer = 4), Mask Layer 1 World (collision_mask = 1).
## - Owns StateMachine with broadcast_player_state = false (never pollutes Player HUD/VFX/Audio).
## - Implements cross-system duck-typed interfaces: "damageable", "ai_actor", "consumable".
## - Dynamically mounts remodeled 53-bone DEF-* GLBs & Blackwatch rifle with ZERO visual colliders.

const LAYER_ENEMY: int = 4
const MASK_WORLD: int = 1
const LAYER_ENEMY_HITBOX: int = 16
const MASK_PLAYER_ENEMY: int = 2 | 4
const RIFLE_REL_PATH: String = "characters/blackwatch/blackwatch_rifle.glb"

@export var stats: EntityStatsConfig = null
@export var web_node_id: StringName = &""
@export var is_commander: bool = false
@export var equip_rifle: bool = false
@export var patrol_radius: float = 14.0
@export var gravity: float = 24.0
@export var death_cleanup_delay: float = 3.5
@export var model_variant_paths: PackedStringArray = PackedStringArray()
@export var enable_contact_shadow: bool = true
@export_range(0.0, 0.95, 0.01) var contact_shadow_opacity: float = 0.50
@export var contact_shadow_max_distance: float = 8.0

@onready var body_pivot: Node3D = $BodyPivot
@onready var model_slot: Node3D = $BodyPivot/ModelSlot
@onready var melee_hitbox: Area3D = $BodyPivot/MeleeHitbox
@onready var muzzle_point: Marker3D = $BodyPivot/MuzzlePoint
@onready var faction_component: FactionComponent = $FactionComponent
@onready var perception: AiPerception = $AiPerception
@onready var state_machine: StateMachine = $StateMachine

var current_hp: float = 60.0
var spawn_origin: Vector3 = Vector3.ZERO
var has_roared: bool = false
var pounce_cooldown_timer: float = 0.0
var ranged_cooldown_timer: float = 0.0
var melee_cooldown_timer: float = 0.0

var _is_dead: bool = false
var _is_being_consumed: bool = false
var _is_consume_vulnerable: bool = false
var _death_timer: float = 0.0
var _resolved_model_path: String = ""
var _model_instance: Node3D = null
var _skeleton: Skeleton3D = null
var _anim_player: AnimationPlayer = null
var _rifle_attachment: BoneAttachment3D = null
var _contact_shadow: ContactShadow3D = null
var _last_anim_name: StringName = &""
var _active_swing_hits: Dictionary = {}
var _active_swing_damage: float = 10.0
var _active_swing_knockback: float = 6.0
var _active_swing_damage_type: StringName = &"blunt"
var _active_swing_armor_pierce: float = 0.1
var _consume_consumer: Node3D = null


func _ready() -> void:
	if stats == null:
		stats = EntityStatsConfig.new()

	collision_layer = LAYER_ENEMY
	collision_mask = MASK_WORLD
	current_hp = maxf(stats.max_hp, 1.0)
	spawn_origin = global_position

	if faction_component != null:
		faction_component.faction = stats.faction

	if state_machine != null:
		state_machine.broadcast_player_state = false

	add_to_group("damageable")
	add_to_group("ai_actor")
	add_to_group("faction_%s" % String(stats.faction))
	if stats.can_be_consumed:
		add_to_group("consumable")

	_setup_melee_hitbox()
	_setup_visual_model()


func _exit_tree() -> void:
	if melee_hitbox != null:
		if melee_hitbox.body_entered.is_connected(_on_melee_body_entered):
			melee_hitbox.body_entered.disconnect(_on_melee_body_entered)
		if melee_hitbox.area_entered.is_connected(_on_melee_area_entered):
			melee_hitbox.area_entered.disconnect(_on_melee_area_entered)


func _setup_melee_hitbox() -> void:
	if melee_hitbox == null:
		return
	melee_hitbox.collision_layer = LAYER_ENEMY_HITBOX
	melee_hitbox.collision_mask = MASK_PLAYER_ENEMY
	melee_hitbox.monitoring = false
	melee_hitbox.monitorable = false
	if not melee_hitbox.body_entered.is_connected(_on_melee_body_entered):
		melee_hitbox.body_entered.connect(_on_melee_body_entered)
	if not melee_hitbox.area_entered.is_connected(_on_melee_area_entered):
		melee_hitbox.area_entered.connect(_on_melee_area_entered)


func _setup_visual_model() -> void:
	if model_slot == null:
		return
	# UAL remodeled characters face +Z in Godot; rotate ModelSlot 180 deg so visual front aligns with -Z forward.
	model_slot.rotation = Vector3(0.0, PI, 0.0)

	var chosen_rel: String = stats.model_rel_path
	if not model_variant_paths.is_empty():
		var variant_idx: int = absi(int(get_instance_id())) % model_variant_paths.size()
		var candidate: String = model_variant_paths[variant_idx]
		if not candidate.is_empty():
			chosen_rel = candidate

	_resolved_model_path = DropinAssetLoader.resolve_asset_path(chosen_rel)
	if _resolved_model_path.is_empty():
		return

	# Pass target_height = -1.0 to preserve authored scale (1.66m civilians .. 2.65m Hunter, including commander antenna).
	_model_instance = DropinAssetLoader.load_normalized_scene(_resolved_model_path, -1.0)
	if _model_instance == null:
		return
	_model_instance.name = "CharacterRig"
	model_slot.add_child(_model_instance)

	_skeleton = _find_node_of_type(_model_instance, Skeleton3D) as Skeleton3D
	_anim_player = DropinAssetLoader.ensure_animation_player(_model_instance)
	if _anim_player != null:
		DropinAssetLoader.load_extra_animations(_anim_player)
		if stats.archetype_id == &"walker_civilian" or stats.archetype_id == &"walker_hazmat":
			play_animation(PackedStringArray(["Walker_Shamble", "Idle"]), 0.75, 0.0)
		elif stats.faction == FactionComponent.FACTION_BLACKWATCH:
			play_animation(PackedStringArray(["Pistol_Idle", "Idle"]), 1.0, 0.0)
		else:
			play_animation(PackedStringArray(["Idle"]), 1.0, 0.0)

	if equip_rifle and _skeleton != null:
		_attach_blackwatch_rifle()

	_setup_contact_shadow()


func _setup_contact_shadow() -> void:
	if not enable_contact_shadow:
		return
	var existing: ContactShadow3D = get_node_or_null("ContactShadow") as ContactShadow3D
	if existing != null:
		_contact_shadow = existing
		return
	var shadow := ContactShadow3D.new()
	shadow.name = "ContactShadow"
	var diameter: float = 1.65 if (stats != null and stats.archetype_id == &"hunter_brawler") else 1.02
	shadow.shadow_size = Vector2(diameter, diameter)
	shadow.base_opacity = contact_shadow_opacity
	shadow.max_ray_distance = contact_shadow_max_distance
	shadow.corner_roundness = 1.0
	shadow.follow_parent_yaw = false
	add_child(shadow)
	_contact_shadow = shadow


func _attach_blackwatch_rifle() -> void:
	if _skeleton == null:
		return
	var hand_bone: String = _find_bone_name(_skeleton, "DEF-hand.R")
	if hand_bone.is_empty():
		return
	var rifle_path: String = DropinAssetLoader.resolve_asset_path(RIFLE_REL_PATH)
	if rifle_path.is_empty() or not ResourceLoader.exists(rifle_path):
		return
	var rifle_res: Resource = ResourceLoader.load(rifle_path)
	var rifle_packed: PackedScene = rifle_res as PackedScene
	if rifle_packed == null:
		return
	var raw_rifle: Node = rifle_packed.instantiate()
	var cleaned_rifle: Node = DropinAssetLoader.strip_colliders_safe(raw_rifle)
	var rifle_inst: Node3D = cleaned_rifle as Node3D
	if rifle_inst == null:
		if cleaned_rifle != null:
			cleaned_rifle.free()
		return

	_rifle_attachment = BoneAttachment3D.new()
	_rifle_attachment.name = "RifleHandAttachment"
	_rifle_attachment.bone_name = hand_bone
	_skeleton.add_child(_rifle_attachment)

	var scale_comp: Node3D = Node3D.new()
	scale_comp.name = "RifleScaleComp"
	scale_comp.scale = _compute_inverse_scale_comp(_skeleton)
	_rifle_attachment.add_child(scale_comp)

	rifle_inst.name = "BlackwatchRifle"
	# Preserve authored (0,0,0) pistol-grip origin while aligning barrel forward in right-hand UAL bone frame.
	rifle_inst.rotation_degrees = Vector3(-12.0, 180.0, 0.0)
	scale_comp.add_child(rifle_inst)


func _physics_process(delta: float) -> void:
	if _is_dead:
		_death_timer += delta
		if _death_timer >= death_cleanup_delay:
			queue_free()
		return

	pounce_cooldown_timer = maxf(pounce_cooldown_timer - delta, 0.0)
	ranged_cooldown_timer = maxf(ranged_cooldown_timer - delta, 0.0)
	melee_cooldown_timer = maxf(melee_cooldown_timer - delta, 0.0)

	if _is_being_consumed:
		velocity = Vector3.ZERO
		if _consume_consumer != null and is_instance_valid(_consume_consumer):
			var to_consumer: Vector3 = _consume_consumer.global_position - global_position
			to_consumer.y = 0.0
			if to_consumer.length_squared() > 0.001:
				rotate_body_toward(to_consumer.normalized(), delta, 16.0)
		return

	if state_machine != null:
		state_machine.physics_update(delta)


func _process(delta: float) -> void:
	if _is_dead or _is_being_consumed:
		return
	if state_machine != null:
		state_machine.update(delta)


func apply_gravity(delta: float) -> void:
	if not is_on_floor():
		velocity.y = maxf(velocity.y - gravity * delta, -40.0)
	elif velocity.y < 0.0:
		velocity.y = 0.0


func apply_horizontal_velocity(target_horizontal: Vector3, accel: float, delta: float) -> void:
	var cur := Vector3(velocity.x, 0.0, velocity.z)
	var next: Vector3 = cur.move_toward(target_horizontal, accel * delta)
	velocity.x = next.x
	velocity.z = next.z


func rotate_body_toward(direction: Vector3, delta: float, turn_rate: float = -1.0) -> void:
	if body_pivot == null:
		return
	var flat := Vector3(direction.x, 0.0, direction.z)
	if flat.length_squared() < 0.0001:
		return
	flat = flat.normalized()
	var rate: float = stats.turn_speed if turn_rate < 0.0 else turn_rate
	var target_yaw: float = atan2(-flat.x, -flat.z)
	body_pivot.rotation.y = lerp_angle(
		body_pivot.rotation.y,
		target_yaw,
		clampf(rate * delta, 0.0, 1.0)
	)


func get_body_forward() -> Vector3:
	if body_pivot == null:
		return Vector3.FORWARD
	var fwd: Vector3 = -body_pivot.global_transform.basis.z
	fwd.y = 0.0
	return fwd.normalized() if fwd.length_squared() > 0.0001 else Vector3.FORWARD


func get_muzzle_position() -> Vector3:
	if muzzle_point != null:
		return muzzle_point.global_position
	return global_position + Vector3(0.0, 1.45, 0.0) + get_body_forward() * 0.65


func get_stats() -> EntityStatsConfig:
	return stats


func get_faction() -> StringName:
	return faction_component.faction if faction_component != null else stats.faction


func get_archetype_id() -> StringName:
	return stats.archetype_id


func get_health_ratio() -> float:
	if stats == null or stats.max_hp <= 0.0:
		return 0.0
	return clampf(current_hp / stats.max_hp, 0.0, 1.0)


func is_dead() -> bool:
	return _is_dead


func is_in_combat() -> bool:
	if _is_dead or state_machine == null:
		return false
	var st: StringName = state_machine.get_current_state_name()
	return st == &"AiChaseState" or st == &"AiMeleeState" or st == &"AiRangedState"


func is_consume_vulnerable() -> bool:
	return _is_consume_vulnerable or (
		state_machine != null and state_machine.get_current_state_name() == &"AiConsumeVulnerableState"
	)


func set_consume_vulnerable(value: bool) -> void:
	_is_consume_vulnerable = value


func play_animation(preferred_names: PackedStringArray, speed_scale: float = 1.0, blend: float = 0.14) -> StringName:
	if _anim_player == null:
		return &""
	var chosen: StringName = &""
	for candidate: String in preferred_names:
		var resolved: StringName = _resolve_anim_name(candidate)
		if resolved != &"":
			chosen = resolved
			break
	if chosen == &"":
		return &""
	_anim_player.speed_scale = speed_scale
	if _last_anim_name != chosen or not _anim_player.is_playing():
		_anim_player.play(chosen, blend)
		_last_anim_name = chosen
	return chosen


func activate_melee_hitbox(
	p_damage: float,
	p_knockback: float = 6.0,
	p_damage_type: StringName = &"slash",
	p_armor_pierce: float = 0.15
) -> void:
	_active_swing_hits.clear()
	_active_swing_damage = maxf(p_damage, 0.0)
	_active_swing_knockback = maxf(p_knockback, 0.0)
	_active_swing_damage_type = p_damage_type
	_active_swing_armor_pierce = clampf(p_armor_pierce, 0.0, 1.0)
	if melee_hitbox != null:
		melee_hitbox.monitoring = true
		poll_melee_hitbox()


func poll_melee_hitbox() -> void:
	if melee_hitbox == null or not melee_hitbox.monitoring or _is_dead:
		return
	for body: Node3D in melee_hitbox.get_overlapping_bodies():
		_try_melee_hit(body)
	for area: Area3D in melee_hitbox.get_overlapping_areas():
		var resolved: Node = AiProjectile._resolve_damageable_node(area)
		if resolved != null:
			_try_melee_hit(resolved)


func deactivate_melee_hitbox() -> void:
	if melee_hitbox != null:
		melee_hitbox.monitoring = false
	_active_swing_hits.clear()


func fire_projectile_toward(target_pos: Vector3, spread_rad: float = 0.025) -> AiProjectile:
	var origin: Vector3 = get_muzzle_position()
	var aim_dir: Vector3 = (target_pos - origin)
	if aim_dir.length_squared() < 0.001:
		aim_dir = get_body_forward()
	else:
		aim_dir = aim_dir.normalized()

	if spread_rad > 0.0001:
		var yaw_off: float = randf_range(-spread_rad, spread_rad)
		var pitch_off: float = randf_range(-spread_rad * 0.6, spread_rad * 0.6)
		aim_dir = aim_dir.rotated(Vector3.UP, yaw_off)
		var right_axis: Vector3 = aim_dir.cross(Vector3.UP)
		if right_axis.length_squared() > 0.001:
			aim_dir = aim_dir.rotated(right_axis.normalized(), pitch_off)
		aim_dir = aim_dir.normalized()

	var proj := AiProjectile.new()
	proj.name = "AiProjectile"
	var host: Node = get_parent()
	if host == null:
		host = self
	host.add_child(proj)
	proj.launch(
		origin,
		aim_dir,
		self,
		get_faction(),
		stats.attack_damage,
		stats.projectile_speed,
		0.20 if stats.archetype_id == &"blackwatch_heavy" else 0.10,
		3.5,
		&"bullet"
	)
	return proj


func apply_damage(info: DamageInfo) -> void:
	if _is_dead or _is_being_consumed or info == null:
		return

	# Prevent friendly fire between AI squadmates of the same faction.
	var my_faction: StringName = get_faction()
	if (
		info.source != null
		and info.source != self
		and info.source_faction == my_faction
		and my_faction != FactionComponent.FACTION_NEUTRAL
	):
		return

	var mitigation: float = 0.0
	if stats.is_armored:
		mitigation = clampf(stats.armor_mitigation * (1.0 - clampf(info.armor_pierce, 0.0, 1.0)), 0.0, 0.85)
	var final_damage: float = maxf(info.amount * (1.0 - mitigation), 0.0)
	current_hp = maxf(current_hp - final_damage, 0.0)

	var kb_scale: float = 0.35 if (stats.is_armored or stats.archetype_id == &"hunter_brawler") else 1.0
	velocity += info.knockback_impulse * kb_scale

	if perception != null and info.source != null:
		perception.notify_attacked_by(info.source)

	if GameEventBus.instance != null:
		var payload: Dictionary = info.to_dict()
		payload["final_damage"] = final_damage
		GameEventBus.instance.damage_dealt.emit(self, payload)

	if current_hp <= 0.0:
		_die(info.source)
		return

	# Heavy Blackwatch & Hunters become explicitly consume-vulnerable below stun_hp_ratio (default 30%).
	var requires_weakening: bool = stats.is_armored or stats.archetype_id == &"hunter_brawler"
	if requires_weakening and get_health_ratio() <= stats.stun_hp_ratio:
		_is_consume_vulnerable = true
		if state_machine != null and state_machine.has_state(&"AiConsumeVulnerableState"):
			if state_machine.get_current_state_name() != &"AiConsumeVulnerableState":
				state_machine.transition_to(&"AiConsumeVulnerableState")
		return

	# Trigger brief stagger on heavy hit or civilian panic.
	if my_faction == FactionComponent.FACTION_CIVILIAN:
		if state_machine != null and state_machine.has_state(&"AiFleeState"):
			state_machine.transition_to(&"AiFleeState")
		return

	var heavy_hit: bool = final_damage >= stats.max_hp * 0.22 or info.knockback_impulse.length() >= 8.0
	if heavy_hit and state_machine != null and state_machine.has_state(&"AiStaggerState"):
		if state_machine.get_current_state_name() != &"AiConsumeVulnerableState":
			state_machine.transition_to(&"AiStaggerState", {"duration": 0.35 if requires_weakening else 0.55})


func can_be_consumed() -> bool:
	if _is_dead or _is_being_consumed or stats == null or not stats.can_be_consumed:
		return false
	var requires_weakening: bool = stats.is_armored or stats.archetype_id == &"hunter_brawler"
	if not requires_weakening:
		return true
	if _is_consume_vulnerable or get_health_ratio() <= stats.stun_hp_ratio:
		return true
	if state_machine != null:
		var st: StringName = state_machine.get_current_state_name()
		if st == &"AiConsumeVulnerableState" or st == &"AiStaggerState":
			return true
	return false


func get_consume_data() -> Dictionary:
	return {
		"archetype_id": stats.archetype_id,
		"display_name": stats.display_name,
		"faction": get_faction(),
		"disguise_id": stats.disguise_id,
		"model_path": _resolved_model_path,
		"heal_amount": stats.consume_heal,
		"critical_mass_gain": stats.critical_mass_gain,
		"ep_reward": stats.ep_reward,
		"web_node_id": web_node_id,
		"is_commander": is_commander,
	}


func begin_consume_grapple(consumer: Node3D) -> void:
	if _is_dead:
		return
	_is_being_consumed = true
	_is_consume_vulnerable = true
	_consume_consumer = consumer
	velocity = Vector3.ZERO
	deactivate_melee_hitbox()
	if state_machine != null and state_machine.has_state(&"AiConsumeVulnerableState"):
		state_machine.transition_to(&"AiConsumeVulnerableState", {"grappled": true})
	play_animation(PackedStringArray(["Hit_Chest", "Crouch_Idle", "Idle"]), 0.85, 0.08)


func finish_consumed() -> void:
	if _is_dead:
		return
	_is_dead = true
	_is_being_consumed = false
	_is_consume_vulnerable = false
	_consume_consumer = null
	current_hp = 0.0
	deactivate_melee_hitbox()
	_disable_actor_participation()
	queue_free()


func _die(killer: Node) -> void:
	if _is_dead:
		return
	_is_dead = true
	_is_being_consumed = false
	_is_consume_vulnerable = false
	_death_timer = 0.0
	velocity = Vector3.ZERO
	deactivate_melee_hitbox()
	_disable_actor_participation()
	play_animation(PackedStringArray(["Death01", "Hit_Head", "Hit_Chest"]), 1.0, 0.08)

	var killer_is_player: bool = (
		killer != null
		and is_instance_valid(killer)
		and (killer is Player or killer.is_in_group("player"))
	)
	if killer_is_player and BlacklightGameState.instance != null:
		BlacklightGameState.instance.increment_stat("kills", 1)
		if stats.ep_reward > 0:
			BlacklightGameState.instance.add_ep(stats.ep_reward)

	if GameEventBus.instance != null:
		GameEventBus.instance.entity_killed.emit(self, killer, stats.archetype_id, stats.ep_reward, global_position)


func _disable_actor_participation() -> void:
	if _contact_shadow != null and is_instance_valid(_contact_shadow):
		_contact_shadow.set_shadow_suppressed(true)
	if is_in_group("damageable"):
		remove_from_group("damageable")
	if is_in_group("consumable"):
		remove_from_group("consumable")
	if is_in_group("ai_actor"):
		remove_from_group("ai_actor")
	collision_layer = 0
	collision_mask = 0
	var col: CollisionShape3D = get_node_or_null("CollisionShape3D") as CollisionShape3D
	if col != null:
		col.set_deferred("disabled", true)
	if perception != null:
		perception.clear_perception()


func _on_melee_body_entered(body: Node3D) -> void:
	_try_melee_hit(body)


func _on_melee_area_entered(area: Area3D) -> void:
	var target: Node = AiProjectile._resolve_damageable_node(area)
	if target != null:
		_try_melee_hit(target)


func _try_melee_hit(node: Node) -> void:
	if _is_dead or node == null or not is_instance_valid(node) or node == self:
		return
	var target: Node = AiProjectile._resolve_damageable_node(node)
	if target == null or target == self or _active_swing_hits.has(target):
		return
	var my_faction: StringName = get_faction()
	if not FactionComponent.is_faction_hostile_to_node(my_faction, target):
		return
	_active_swing_hits[target] = true
	var hit_pos: Vector3 = (target as Node3D).global_position + Vector3(0.0, 1.0, 0.0) if target is Node3D else global_position
	var kb_dir: Vector3 = get_body_forward()
	if target is Node3D:
		var delta_v: Vector3 = (target as Node3D).global_position - global_position
		delta_v.y = 0.0
		if delta_v.length_squared() > 0.001:
			kb_dir = delta_v.normalized()
	var kb: Vector3 = kb_dir * _active_swing_knockback + Vector3(0.0, 2.2, 0.0)
	var info: DamageInfo = DamageInfo.create(
		_active_swing_damage,
		self,
		my_faction,
		hit_pos,
		kb,
		_active_swing_damage_type,
		_active_swing_armor_pierce,
		0.0
	)
	target.call("apply_damage", info)


func _resolve_anim_name(target: String) -> StringName:
	if _anim_player == null or target.is_empty():
		return &""
	if _anim_player.has_animation(target):
		return StringName(target)
	var low: String = target.to_lower()
	for anim_name: String in _anim_player.get_animation_list():
		if anim_name.to_lower() == low:
			return StringName(anim_name)
	for anim_name: String in _anim_player.get_animation_list():
		if anim_name.to_lower().contains(low):
			return StringName(anim_name)
	return &""


static func _find_node_of_type(root: Node, target_type: Variant) -> Node:
	if root == null:
		return null
	if is_instance_of(root, target_type):
		return root
	for child: Node in root.get_children():
		var found: Node = _find_node_of_type(child, target_type)
		if found != null:
			return found
	return null


static func _find_bone_name(skel: Skeleton3D, target_name: String) -> String:
	var direct_idx: int = skel.find_bone(target_name)
	if direct_idx != -1:
		return skel.get_bone_name(direct_idx)
	var low: String = target_name.to_lower()
	for i: int in range(skel.get_bone_count()):
		var bn: String = skel.get_bone_name(i)
		if bn.to_lower() == low or bn.to_lower().ends_with(low):
			return bn
	return ""


static func _compute_inverse_scale_comp(skel: Skeleton3D) -> Vector3:
	var s: Vector3 = skel.global_transform.basis.get_scale()
	var avg: float = (absf(s.x) + absf(s.y) + absf(s.z)) / 3.0
	if avg > 0.0001 and absf(avg - 1.0) > 0.01:
		return Vector3.ONE / avg
	return Vector3.ONE
