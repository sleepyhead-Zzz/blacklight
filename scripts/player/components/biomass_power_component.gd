class_name BiomassPowerComponent
extends Node

## Manages Subject Zero's 8 data-driven biomass PowerConfigs (Fists, Claws, Blade, Hammerfist,
## Whipfist, Musclemass, Shield, Armor), Vision modes (Normal, Infected, Thermal),
## active Shield blocking, Devastator selection/cycling, and live UpgradeManager modifier queries.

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

const DEVASTATOR_IDS: Array[StringName] = [
	&"groundspike_graveyard",
	&"tendril_barrage",
	&"critical_pain",
]

const ACTIVE_SHIELD_BLOCK_REDUCTION: float = 0.90

@export var musclemass_throw_multiplier: float = 1.85

var active_offensive_id: StringName = &"fists"
var active_defensive_id: StringName = &"none"
var active_vision_id: StringName = &"normal"
var active_devastator_id: StringName = &"groundspike_graveyard"
var unlocked_powers: Array[StringName] = [&"fists", &"claws"]
var unlocked_devastators: Array[StringName] = [&"groundspike_graveyard"]

var _configs: Dictionary = {}
var _power_mesh_manifest: Dictionary = {} # power_id -> { "primary": String, "secondary": String }
var _is_broadcasting: bool = false
var _shield_blocking: bool = false


static func read_upgrade_modifier(key: String, default_val: float = 1.0) -> float:
	if BlacklightGameState.instance != null and BlacklightGameState.instance.has_meta("upgrade_modifiers"):
		var meta_v: Variant = BlacklightGameState.instance.get_meta("upgrade_modifiers")
		if meta_v is Dictionary:
			var d: Dictionary = meta_v as Dictionary
			if d.has(key):
				return float(d[key])
			var sn := StringName(key)
			if d.has(sn):
				return float(d[sn])
	if UpgradeManager.instance != null:
		return UpgradeManager.instance.get_modifier(key, default_val)
	return default_val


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
	_power_mesh_manifest.clear()
	for pid_v: Variant in POWER_RESOURCE_PATHS.keys():
		var pid: StringName = pid_v as StringName
		var path: String = str(POWER_RESOURCE_PATHS[pid])
		if ResourceLoader.exists(path):
			var res: Resource = ResourceLoader.load(path)
			var cfg: PowerConfig = res as PowerConfig
			if cfg != null:
				_configs[pid] = cfg
				_power_mesh_manifest[pid] = {
					"primary": cfg.weapon_mesh_path,
					"secondary": cfg.secondary_mesh_path,
				}
				if cfg.unlocked_by_default and not (pid in unlocked_powers):
					unlocked_powers.append(pid)
	if not _configs.has(&"fists"):
		var fallback := PowerConfig.new()
		fallback.power_id = &"fists"
		fallback.unlocked_by_default = true
		_configs[&"fists"] = fallback
		_power_mesh_manifest[&"fists"] = {"primary": "", "secondary": ""}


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
	if active_defensive_id != &"shield":
		_shield_blocking = false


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


func get_power_mesh_paths(power_id: StringName) -> Dictionary:
	if _power_mesh_manifest.has(power_id):
		return (_power_mesh_manifest[power_id] as Dictionary).duplicate()
	var cfg: PowerConfig = get_power_config(power_id)
	if cfg != null:
		return {"primary": cfg.weapon_mesh_path, "secondary": cfg.secondary_mesh_path}
	return {"primary": "", "secondary": ""}


func get_active_weapon_mesh_paths() -> Array[String]:
	var out: Array[String] = []
	var off_cfg: PowerConfig = get_active_offensive_config()
	if off_cfg != null:
		if not off_cfg.weapon_mesh_path.is_empty():
			out.append(off_cfg.weapon_mesh_path)
		if not off_cfg.secondary_mesh_path.is_empty():
			out.append(off_cfg.secondary_mesh_path)
	var def_cfg: PowerConfig = get_active_defensive_config()
	if def_cfg != null:
		if not def_cfg.weapon_mesh_path.is_empty():
			out.append(def_cfg.weapon_mesh_path)
		if not def_cfg.secondary_mesh_path.is_empty():
			out.append(def_cfg.secondary_mesh_path)
	return out


func get_active_tendril_flare() -> float:
	var flare: float = 0.0
	var off_cfg: PowerConfig = get_active_offensive_config()
	if off_cfg != null:
		flare = maxf(flare, off_cfg.tendril_flare)
	var def_cfg: PowerConfig = get_active_defensive_config()
	if def_cfg != null:
		flare = maxf(flare, def_cfg.tendril_flare)
	return clampf(flare, 0.0, 1.0)


func is_devastator_compatible() -> bool:
	var off_cfg: PowerConfig = get_active_offensive_config()
	if off_cfg != null:
		return off_cfg.is_devastator_compatible
	return true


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
		if active_defensive_id != &"shield":
			_shield_blocking = false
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


# --- Devastator Unlock & Cycling ---
func unlock_devastator(dev_id: StringName) -> bool:
	if not (dev_id in DEVASTATOR_IDS):
		return false
	if not (dev_id in unlocked_devastators):
		unlocked_devastators.append(dev_id)
		return true
	return false


func unlock_all_devastators() -> void:
	for dev_id: StringName in DEVASTATOR_IDS:
		unlock_devastator(dev_id)


func is_devastator_unlocked(dev_id: StringName) -> bool:
	if dev_id == &"groundspike_graveyard":
		return true
	if dev_id in unlocked_devastators:
		return true
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs != null:
		if gs.is_power_unlocked(dev_id):
			return true
		if dev_id == &"tendril_barrage":
			if gs.has_upgrade(&"upg_dev_tendril_barrage") or gs.has_upgrade(&"devastator_tendril"):
				return true
		elif dev_id == &"critical_pain":
			if (
				gs.has_upgrade(&"upg_dev_critical_pain")
				or gs.has_upgrade(&"devastator_critical_pain")
				or gs.has_upgrade(&"upg_dev_tendril_barrage")
				or gs.has_upgrade(&"upg_srv_critical_mass_1")
				or gs.max_critical_mass > BlacklightGameState.DEFAULT_MAX_CRITICAL_MASS + 0.01
			):
				return true
	return false


func get_unlocked_devastators() -> Array[StringName]:
	var out: Array[StringName] = []
	for dev_id: StringName in DEVASTATOR_IDS:
		if is_devastator_unlocked(dev_id):
			out.append(dev_id)
	if out.is_empty():
		out.append(&"groundspike_graveyard")
	return out


func get_active_devastator_id() -> StringName:
	if is_devastator_unlocked(active_devastator_id):
		return active_devastator_id
	active_devastator_id = &"groundspike_graveyard"
	return active_devastator_id


func set_active_devastator(dev_id: StringName) -> bool:
	if not (dev_id in DEVASTATOR_IDS) or not is_devastator_unlocked(dev_id):
		return false
	active_devastator_id = dev_id
	return true


func cycle_devastator() -> StringName:
	var unlocked: Array[StringName] = get_unlocked_devastators()
	var idx: int = unlocked.find(active_devastator_id)
	active_devastator_id = unlocked[(idx + 1) % unlocked.size()]
	if unlocked.size() > 1 and GameEventBus.instance != null:
		var pos: Vector3 = (get_parent() as Node3D).global_position if get_parent() is Node3D else Vector3.ZERO
		GameEventBus.instance.sfx_requested.emit(&"ui_wheel_tick", pos, 0.72)
	return active_devastator_id


# --- Active Shield Block ---
func set_shield_blocking(blocking: bool) -> bool:
	_shield_blocking = blocking and (active_defensive_id == &"shield")
	return _shield_blocking


func is_shield_blocking() -> bool:
	return _shield_blocking and (active_defensive_id == &"shield")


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
	if is_shield_blocking():
		mult *= 0.72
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


func get_damage_reduction(is_frontal: bool = false, passive_frontal_dr: float = 0.72) -> float:
	var def_cfg: PowerConfig = get_active_defensive_config()
	if def_cfg == null:
		return 0.0
	if active_defensive_id == &"armor":
		var armor_bonus: float = read_upgrade_modifier("armor_reduction_bonus", 0.0)
		return clampf(def_cfg.damage_reduction + armor_bonus, 0.0, 0.90)
	if active_defensive_id == &"shield":
		var shield_bonus: float = read_upgrade_modifier("shield_reduction_bonus", 0.0)
		if is_frontal:
			if is_shield_blocking():
				return clampf(ACTIVE_SHIELD_BLOCK_REDUCTION + shield_bonus, 0.0, 0.95)
			return clampf(passive_frontal_dr + shield_bonus, 0.0, 0.90)
		return clampf(def_cfg.damage_reduction + shield_bonus, 0.0, 0.85)
	return clampf(def_cfg.damage_reduction, 0.0, 0.85)


func get_effective_range(power_cfg: PowerConfig = null) -> float:
	var cfg: PowerConfig = power_cfg if power_cfg != null else get_active_offensive_config()
	if cfg == null:
		return 2.2
	var eff_range: float = cfg.range_m
	if cfg.power_id == &"whipfist":
		eff_range *= maxf(read_upgrade_modifier("whipfist_range_mult", 1.0), 0.5)
	return eff_range


func get_attack_speed_multiplier() -> float:
	return maxf(read_upgrade_modifier("attack_speed_mult", 1.0), 0.25)


func get_power_damage_multiplier(power_id: StringName) -> float:
	var melee_mult: float = read_upgrade_modifier("melee_damage_mult", 1.0)
	var specific_key: String = "%s_damage_mult" % String(power_id)
	var specific_mult: float = read_upgrade_modifier(specific_key, 1.0)
	return maxf(melee_mult * specific_mult, 0.1)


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
		if active_defensive_id != &"shield":
			_shield_blocking = false


func _on_power_switch_requested(power_id: StringName) -> void:
	select_power(power_id)
