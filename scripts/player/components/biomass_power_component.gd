class_name BiomassPowerComponent
extends Node

## Manages Alex Mercer's 8 data-driven biomass PowerConfigs (Fists, Claws, Blade, Hammerfist,
## Whipfist, Musclemass, Shield, Armor) plus Vision modes (Normal, Infected, Thermal).
## Synchronizes unlocks & active selections with GameState and EventBus.

const POWER_RESOURCE_PATHS: Dictionary = {
	&"fists": "res://resources/powers/fists.tres",
	&"claws": "res://resources/powers/claws.tres",
	&"blade": "res://resources/powers/blade.tres",
	&"hammerfist": "res://resources/powers/hammerfist.tres",
	&"whipfist": "res://resources/powers/whipfist.tres",
	&"musclemass": "res://resources/powers/musclemass.tres",
	&"shield": "res://resources/powers/shield.tres",
	&"armor": "res://resources/powers/armor.tres",
}

const OFFENSIVE_HOTKEY_ORDER: Array[StringName] = [
	&"claws",
	&"blade",
	&"hammerfist",
	&"whipfist",
	&"musclemass",
]

const VISION_MODES: Array[StringName] = [
	&"normal",
	&"infected",
	&"thermal",
]

@export var musclemass_throw_multiplier: float = 1.85

var active_offensive_id: StringName = &"fists"
var active_defensive_id: StringName = &"none"
var active_vision_id: StringName = &"normal"
var unlocked_powers: Array[StringName] = [&"fists", &"claws"]

var _configs: Dictionary = {}
var _is_broadcasting: bool = false


func _ready() -> void:
	_load_power_configs()
	_sync_from_game_state()
	if GameEventBus.instance != null:
		if not GameEventBus.instance.power_changed.is_connected(_on_external_power_changed):
			GameEventBus.instance.power_changed.connect(_on_external_power_changed)
		if GameEventBus.instance.has_signal(&"power_switch_requested"):
			GameEventBus.instance.connect(&"power_switch_requested", Callable(self, "_on_power_switch_requested"))


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.power_changed.is_connected(_on_external_power_changed):
			GameEventBus.instance.power_changed.disconnect(_on_external_power_changed)
		if GameEventBus.instance.has_signal(&"power_switch_requested"):
			var cb := Callable(self, "_on_power_switch_requested")
			if GameEventBus.instance.is_connected(&"power_switch_requested", cb):
				GameEventBus.instance.disconnect(&"power_switch_requested", cb)


func _load_power_configs() -> void:
	_configs.clear()
	for pid_v: Variant in POWER_RESOURCE_PATHS.keys():
		var pid: StringName = pid_v as StringName
		var path: String = str(POWER_RESOURCE_PATHS[pid])
		if ResourceLoader.exists(path):
			var res: Resource = ResourceLoader.load(path)
			var cfg: PowerConfig = res as PowerConfig
			if cfg != null:
				_configs[pid] = cfg
				if cfg.unlocked_by_default and not (pid in unlocked_powers):
					unlocked_powers.append(pid)
	if not _configs.has(&"fists"):
		var fallback := PowerConfig.new()
		fallback.power_id = &"fists"
		fallback.unlocked_by_default = true
		_configs[&"fists"] = fallback


func _sync_from_game_state() -> void:
	if BlacklightGameState.instance == null:
		return
	var gs: BlacklightGameState = BlacklightGameState.instance
	for pid: StringName in gs.unlocked_powers:
		if not (pid in unlocked_powers):
			unlocked_powers.append(pid)
	if is_power_unlocked(gs.active_offensive_power):
		active_offensive_id = gs.active_offensive_power
	if gs.active_defensive_power == &"none" or is_power_unlocked(gs.active_defensive_power):
		active_defensive_id = gs.active_defensive_power
	active_vision_id = gs.active_vision_mode


func get_power_config(power_id: StringName) -> PowerConfig:
	if _configs.has(power_id):
		return _configs[power_id] as PowerConfig
	return null


func get_all_power_ids() -> Array[StringName]:
	var out: Array[StringName] = []
	for pid_v: Variant in _configs.keys():
		out.append(pid_v as StringName)
	return out


func get_active_offensive_config() -> PowerConfig:
	var cfg: PowerConfig = get_power_config(active_offensive_id)
	if cfg != null:
		return cfg
	return get_power_config(&"fists")


func get_active_defensive_config() -> PowerConfig:
	if active_defensive_id == &"none":
		return null
	return get_power_config(active_defensive_id)


func unlock_power(power_id: StringName) -> bool:
	if power_id == &"" or not _configs.has(power_id):
		return false
	var added: bool = false
	if not (power_id in unlocked_powers):
		unlocked_powers.append(power_id)
		added = true
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.unlock_power(power_id)
	return added


func unlock_all_powers() -> void:
	for pid_v: Variant in _configs.keys():
		unlock_power(pid_v as StringName)


func is_power_unlocked(power_id: StringName) -> bool:
	if power_id == &"none" or power_id == &"fists":
		return true
	if BlacklightGameState.instance != null and BlacklightGameState.instance.is_power_unlocked(power_id):
		if not (power_id in unlocked_powers):
			unlocked_powers.append(power_id)
		return true
	return power_id in unlocked_powers


func select_power(power_id: StringName) -> bool:
	if power_id == &"none":
		return equip_power(&"defensive", &"none")
	if power_id in VISION_MODES:
		return equip_power(&"vision", power_id)
	var cfg: PowerConfig = get_power_config(power_id)
	if cfg == null:
		return false
	return equip_power(cfg.slot, power_id)


func equip_power(slot: StringName, power_id: StringName) -> bool:
	if slot == &"vision":
		if not (power_id in VISION_MODES):
			return false
		active_vision_id = power_id
		if BlacklightGameState.instance != null:
			BlacklightGameState.instance.set_active_power(&"vision", power_id)
		elif GameEventBus.instance != null:
			GameEventBus.instance.vision_mode_changed.emit(power_id)
		return true

	if not is_power_unlocked(power_id):
		return false

	if slot == &"offensive":
		if not _configs.has(power_id):
			return false
		active_offensive_id = power_id
	elif slot == &"defensive":
		if power_id != &"none" and not _configs.has(power_id):
			return false
		active_defensive_id = power_id
	else:
		return false

	_is_broadcasting = true
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.unlock_power(power_id)
		BlacklightGameState.instance.set_active_power(slot, power_id)
	elif GameEventBus.instance != null:
		GameEventBus.instance.power_changed.emit(slot, power_id)
	_is_broadcasting = false

	if GameEventBus.instance != null:
		var sfx: StringName = &"armor_equip" if power_id == &"armor" else &"morph_shift"
		var pos: Vector3 = (get_parent() as Node3D).global_position if get_parent() is Node3D else Vector3.ZERO
		GameEventBus.instance.sfx_requested.emit(sfx, pos, 0.85)
	return true


func toggle_offensive_slot(slot_index: int) -> bool:
	if slot_index < 0 or slot_index >= OFFENSIVE_HOTKEY_ORDER.size():
		return false
	var target: StringName = OFFENSIVE_HOTKEY_ORDER[slot_index]
	if active_offensive_id == target:
		return equip_power(&"offensive", &"fists")
	return equip_power(&"offensive", target)


func toggle_defense_power() -> StringName:
	var cycle: Array[StringName] = [&"none"]
	if is_power_unlocked(&"shield"):
		cycle.append(&"shield")
	if is_power_unlocked(&"armor"):
		cycle.append(&"armor")
	var idx: int = cycle.find(active_defensive_id)
	var next_id: StringName = cycle[(idx + 1) % cycle.size()]
	equip_power(&"defensive", next_id)
	return next_id


func cycle_vision_mode() -> StringName:
	var idx: int = VISION_MODES.find(active_vision_id)
	var next_mode: StringName = VISION_MODES[(idx + 1) % VISION_MODES.size()]
	equip_power(&"vision", next_mode)
	return next_mode


func has_overt_biomass_active() -> bool:
	return active_offensive_id != &"fists" or active_defensive_id != &"none"


func get_move_speed_multiplier() -> float:
	var mult: float = 1.0
	var off_cfg: PowerConfig = get_active_offensive_config()
	if off_cfg != null:
		mult *= off_cfg.move_speed_mult
	var def_cfg: PowerConfig = get_active_defensive_config()
	if def_cfg != null:
		mult *= def_cfg.move_speed_mult
	return mult


func get_jump_height_multiplier() -> float:
	var mult: float = 1.0
	var off_cfg: PowerConfig = get_active_offensive_config()
	if off_cfg != null:
		mult *= off_cfg.jump_height_mult
	var def_cfg: PowerConfig = get_active_defensive_config()
	if def_cfg != null:
		mult *= def_cfg.jump_height_mult
	return mult


func get_damage_reduction() -> float:
	var def_cfg: PowerConfig = get_active_defensive_config()
	if def_cfg != null:
		return clampf(def_cfg.damage_reduction, 0.0, 0.85)
	return 0.0


func get_throw_velocity_multiplier() -> float:
	if active_offensive_id == &"musclemass":
		return musclemass_throw_multiplier
	return 1.0


func _on_external_power_changed(slot: StringName, power_id: StringName) -> void:
	if _is_broadcasting:
		return
	if slot == &"offensive" and _configs.has(power_id):
		active_offensive_id = power_id
	elif slot == &"defensive" and (power_id == &"none" or _configs.has(power_id)):
		active_defensive_id = power_id


func _on_power_switch_requested(power_id: StringName) -> void:
	select_power(power_id)
