class_name PlayerHealthComponent
extends Node

## Manages Subject Zero's Health, passive out-of-combat biomass regeneration, Critical Mass meter
## (fueling Devastator super attacks), damage mitigation, i-frames, and GameState/EventBus sync.

const APPLIES_CM_GAIN_MULT: bool = true
const ACTIVE_SHIELD_BLOCK_BASE_DR: float = 0.90
const ACTIVE_SHIELD_BLOCK_MAX_DR: float = 0.95
const PASSIVE_DR_MAX: float = 0.90

@export var max_hp: float = 100.0
@export var max_critical_mass: float = 1.0
@export var critical_mass_hp_capacity: float = 50.0
@export var devastator_cost: float = 1.0
@export var low_hp_adrenaline_ratio: float = 0.25
@export var low_hp_devastator_min_mass: float = 0.0
@export var regen_delay_sec: float = 4.5
@export var regen_rate_per_sec: float = 6.0
@export var hit_invulnerability_sec: float = 0.12

var current_hp: float = 100.0
var critical_mass: float = 0.0
var is_dead_flag: bool = false
var invulnerable_timer: float = 0.0

var _time_since_damage: float = 99.0
var _adrenaline_surge_available: bool = true


func _ready() -> void:
	if BlacklightGameState.instance != null:
		max_hp = BlacklightGameState.instance.player_max_hp
		current_hp = BlacklightGameState.instance.player_hp
		max_critical_mass = BlacklightGameState.instance.max_critical_mass
		critical_mass = BlacklightGameState.instance.critical_mass
	else:
		current_hp = max_hp
		critical_mass = 0.0
	is_dead_flag = current_hp <= 0.0
	_sync_state()


func _physics_process(delta: float) -> void:
	if invulnerable_timer > 0.0:
		invulnerable_timer = maxf(invulnerable_timer - delta, 0.0)
	if is_dead_flag:
		return
	_time_since_damage += delta
	if _time_since_damage >= regen_delay_sec and current_hp < max_hp:
		current_hp = minf(current_hp + regen_rate_per_sec * delta, max_hp)
		if get_health_ratio() > low_hp_adrenaline_ratio + 0.05:
			_adrenaline_surge_available = true
		_sync_state()


func apply_damage(info: DamageInfo, damage_reduction: float = 0.0, is_blocked: bool = false) -> float:
	if info == null or is_dead_flag or invulnerable_timer > 0.0:
		return 0.0

	var owner_player: Node = get_parent()
	if owner_player != null and owner_player.has_method("try_absorb_human_shield_hit"):
		if bool(owner_player.call("try_absorb_human_shield_hit", info)):
			return 0.0

	var resolved_dr: float = maxf(damage_reduction, 0.0)
	var effective_blocked: bool = is_blocked
	var active_shield_block: bool = false

	var biomass_power: BiomassPowerComponent = _resolve_biomass_power(owner_player)
	if biomass_power != null:
		var def_id: StringName = biomass_power.active_defensive_id
		var def_cfg: PowerConfig = biomass_power.get_active_defensive_config()
		if def_id == &"shield":
			var shield_bonus: float = maxf(UpgradeManager.get_modifier_value(&"shield_reduction_bonus", 0.0), 0.0)
			var is_actively_blocking: bool = (
				biomass_power.has_method("is_shield_blocking")
				and bool(biomass_power.call("is_shield_blocking"))
			)
			var has_direction: bool = (
				(info.source is Node3D and is_instance_valid(info.source))
				or not info.hit_position.is_zero_approx()
			)
			var is_frontal: bool = is_blocked or _is_hit_frontal(owner_player, info)
			if is_actively_blocking and (is_frontal or not has_direction):
				active_shield_block = true
				effective_blocked = true
				resolved_dr = maxf(resolved_dr, clampf(ACTIVE_SHIELD_BLOCK_BASE_DR + shield_bonus, 0.0, ACTIVE_SHIELD_BLOCK_MAX_DR))
			else:
				var base_shield_dr: float = def_cfg.damage_reduction if def_cfg != null else 0.45
				if is_blocked:
					var base_frontal_dr: float = base_shield_dr
					if owner_player is Player and (owner_player as Player).config != null:
						base_frontal_dr = (owner_player as Player).config.shield_frontal_damage_reduction
					resolved_dr = maxf(resolved_dr, base_frontal_dr + shield_bonus)
				else:
					resolved_dr = maxf(resolved_dr, base_shield_dr + shield_bonus)
		elif def_id == &"armor":
			var armor_bonus: float = maxf(UpgradeManager.get_modifier_value(&"armor_reduction_bonus", 0.0), 0.0)
			var base_armor_dr: float = def_cfg.damage_reduction if def_cfg != null else 0.65
			resolved_dr = maxf(resolved_dr, base_armor_dr + armor_bonus)

	var max_dr_cap: float = ACTIVE_SHIELD_BLOCK_MAX_DR if (active_shield_block or effective_blocked) else PASSIVE_DR_MAX
	var clamped_red: float = clampf(resolved_dr * (1.0 - info.armor_pierce * 0.35), 0.0, max_dr_cap)
	var final_damage: float = maxf(info.amount * (1.0 - clamped_red), 0.0)
	if final_damage <= 0.0001:
		return 0.0

	var remaining_damage: float = final_damage
	# Prototype 1 authentic Critical Mass: blue overcharge biomass acts as excess health
	# buffer and absorbs incoming damage BEFORE core red health is depleted.
	if critical_mass > 0.0 and critical_mass_hp_capacity > 0.001:
		var buffer_hp: float = critical_mass * critical_mass_hp_capacity
		var absorbed: float = minf(buffer_hp, remaining_damage)
		critical_mass = maxf((buffer_hp - absorbed) / critical_mass_hp_capacity, 0.0)
		remaining_damage = maxf(remaining_damage - absorbed, 0.0)

	if remaining_damage > 0.0:
		current_hp = maxf(current_hp - remaining_damage, 0.0)
	_time_since_damage = 0.0
	invulnerable_timer = maxf(invulnerable_timer, hit_invulnerability_sec)

	_sync_state()

	if GameEventBus.instance != null:
		var payload: Dictionary = info.to_dict()
		payload["final_amount"] = final_damage
		payload["blocked"] = effective_blocked
		GameEventBus.instance.damage_dealt.emit(get_parent(), payload)
		if final_damage >= 10.0:
			GameEventBus.instance.camera_shake_requested.emit(clampf(final_damage / 45.0, 0.15, 0.55))

	if current_hp <= 0.0:
		is_dead_flag = true
		if GameEventBus.instance != null:
			GameEventBus.instance.player_died.emit()

	return final_damage


func heal(amount: float) -> void:
	if amount <= 0.0 or is_dead_flag:
		return
	var prev_hp: float = current_hp
	current_hp = minf(current_hp + amount, max_hp)
	if get_health_ratio() > low_hp_adrenaline_ratio + 0.05:
		_adrenaline_surge_available = true
	# Overflow healing from Consuming enemies spills directly into Critical Mass!
	var overflow: float = maxf((prev_hp + amount) - max_hp, 0.0)
	if overflow > 0.0:
		var cm_mult: float = get_critical_mass_gain_mult()
		critical_mass = clampf(critical_mass + (overflow / maxf(max_hp, 1.0)) * 0.85 * cm_mult, 0.0, max_critical_mass)
	_sync_state()


func get_critical_mass_gain_mult() -> float:
	return maxf(UpgradeManager.get_modifier_value(&"critical_mass_gain_mult", 1.0), 0.1)


func add_critical_mass(amount: float) -> void:
	if amount == 0.0:
		return
	var scaled: float = amount * get_critical_mass_gain_mult() if amount > 0.0 else amount
	critical_mass = clampf(critical_mass + scaled, 0.0, max_critical_mass)
	_sync_state()


func _resolve_biomass_power(owner_node: Node) -> BiomassPowerComponent:
	if owner_node == null:
		return null
	if owner_node is Player:
		var p: Player = owner_node as Player
		if p.power_component != null:
			return p.power_component
	var direct: Node = owner_node.get_node_or_null("BiomassPowerComponent")
	if direct is BiomassPowerComponent:
		return direct as BiomassPowerComponent
	return null


func _is_hit_frontal(owner_node: Node, info: DamageInfo) -> bool:
	if not (owner_node is Node3D) or info == null:
		return false
	var has_direction: bool = (
		(info.source is Node3D and is_instance_valid(info.source))
		or not info.hit_position.is_zero_approx()
	)
	if not has_direction:
		return false
	var p3d: Node3D = owner_node as Node3D
	var attacker_pos: Vector3 = (info.source as Node3D).global_position if (info.source is Node3D and is_instance_valid(info.source)) else info.hit_position
	var to_attacker: Vector3 = attacker_pos - p3d.global_position
	to_attacker.y = 0.0
	if to_attacker.length_squared() < 0.001:
		return true
	var fwd: Vector3 = p3d.call("get_body_forward") as Vector3 if p3d.has_method("get_body_forward") else -p3d.global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() < 0.0001:
		return true
	return fwd.normalized().dot(to_attacker.normalized()) >= -0.15


func can_use_devastator() -> bool:
	if is_dead_flag:
		return false
	if critical_mass >= devastator_cost - 0.001:
		return true
	return is_adrenaline_surge_active()


func consume_critical_mass(amount: float = -1.0) -> bool:
	if is_dead_flag:
		return false
	var needed: float = devastator_cost if amount < 0.0 else amount
	if critical_mass >= needed - 0.001:
		critical_mass = maxf(critical_mass - needed, 0.0)
		_sync_state()
		return true
	if is_adrenaline_surge_active():
		critical_mass = 0.0
		_adrenaline_surge_available = false
		_sync_state()
		return true
	return false


func set_invulnerable(duration: float) -> void:
	invulnerable_timer = maxf(invulnerable_timer, maxf(duration, 0.0))


func get_health_ratio() -> float:
	return clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)


func is_adrenaline_surge_active() -> bool:
	return (
		not is_dead_flag
		and _adrenaline_surge_available
		and get_health_ratio() <= low_hp_adrenaline_ratio
		and critical_mass >= low_hp_devastator_min_mass
	)


func is_dead() -> bool:
	return is_dead_flag


func reset_vitals() -> void:
	is_dead_flag = false
	current_hp = max_hp
	critical_mass = 0.0
	invulnerable_timer = 0.0
	_time_since_damage = 99.0
	_adrenaline_surge_available = true
	_sync_state()


func _sync_state() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_health(current_hp, max_hp, critical_mass)
	elif GameEventBus.instance != null:
		GameEventBus.instance.player_health_changed.emit(current_hp, max_hp, critical_mass)
