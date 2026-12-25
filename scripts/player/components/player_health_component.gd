class_name PlayerHealthComponent
extends Node

## Manages Alex Mercer's Health, passive out-of-combat biomass regeneration, Critical Mass meter
## (fueling Devastator super attacks), damage mitigation, i-frames, and GameState/EventBus sync.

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
	var clamped_red: float = clampf(damage_reduction * (1.0 - info.armor_pierce * 0.35), 0.0, 0.85)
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
		payload["blocked"] = is_blocked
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
		critical_mass = clampf(critical_mass + (overflow / maxf(max_hp, 1.0)) * 0.85, 0.0, max_critical_mass)
	_sync_state()


func add_critical_mass(amount: float) -> void:
	if amount == 0.0:
		return
	critical_mass = clampf(critical_mass + amount, 0.0, max_critical_mass)
	_sync_state()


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
