class_name UpgradeManager
extends Node

## Manages Prototype Evolution Points (EP) progression across Movement, Powers, Combat,
## Survivability, Disguise, and Devastator upgrade trees.
## Enforces EP costs & prerequisites, unlocks powers in GameState, computes live stat
## multipliers, and applies upgrades to active Player/Health configs.

signal modifiers_recomputed(modifiers: Dictionary)

static var instance: UpgradeManager

const UPGRADES_DIR: String = "res://resources/upgrades"
const FALLBACK_UPGRADE_PATHS: PackedStringArray = [
	"res://resources/upgrades/upg_cbt_combo_mastery.tres",
	"res://resources/upgrades/upg_dev_groundspike.tres",
	"res://resources/upgrades/upg_dev_tendril_barrage.tres",
	"res://resources/upgrades/upg_mov_air_dash_3.tres",
	"res://resources/upgrades/upg_mov_glide_mastery.tres",
	"res://resources/upgrades/upg_mov_sprint_boost.tres",
	"res://resources/upgrades/upg_mov_super_jump.tres",
	"res://resources/upgrades/upg_pow_armor.tres",
	"res://resources/upgrades/upg_pow_blade.tres",
	"res://resources/upgrades/upg_pow_claws_rend.tres",
	"res://resources/upgrades/upg_pow_hammerfist.tres",
	"res://resources/upgrades/upg_pow_musclemass.tres",
	"res://resources/upgrades/upg_pow_shield.tres",
	"res://resources/upgrades/upg_pow_whipfist.tres",
	"res://resources/upgrades/upg_srv_critical_mass_1.tres",
	"res://resources/upgrades/upg_srv_health_boost_1.tres",
	"res://resources/upgrades/upg_stl_patsy_evasion.tres",
	"res://resources/upgrades/upg_stl_stealth_consume.tres",
]

const DEVASTATOR_IDS: Array[StringName] = [
	&"groundspike_graveyard",
	&"tendril_barrage",
	&"critical_pain",
]

const DEFAULT_STAT_MODIFIERS: Dictionary = {
	"sprint_speed_mult": 1.0,
	"jump_height_mult": 1.0,
	"glide_speed_mult": 1.0,
	"air_dash_bonus_charges": 0.0,
	"max_hp_bonus": 0.0,
	"max_critical_mass_bonus": 0.0,
	"melee_damage_mult": 1.0,
	"attack_speed_mult": 1.0,
	"claws_damage_mult": 1.0,
	"blade_damage_mult": 1.0,
	"hammerfist_damage_mult": 1.0,
	"whipfist_range_mult": 1.0,
	"throw_impulse_mult": 1.0,
	"shield_reduction_bonus": 0.0,
	"armor_reduction_bonus": 0.0,
	"critical_mass_gain_mult": 1.0,
	"consume_speed_mult": 1.0,
	"consume_heal_mult": 1.0,
	"suspicion_rate_mult": 1.0,
	"evasion_speed_mult": 1.0,
	"devastator_damage_mult": 1.0,
	"devastator_radius_mult": 1.0,
	"devastator_unlocked": 0.0,
}

var upgrades: Array[UpgradeDefinition] = []
var active_modifiers: Dictionary = {}

var _upgrades_by_id: Dictionary = {}
static var _base_player_config_values: Dictionary = {}
static var _last_synced_meta_dict: Dictionary = {}
static var _last_synced_upgrades: Array[StringName] = []


func _enter_tree() -> void:
	instance = self
	add_to_group(&"upgrade_manager")


func _exit_tree() -> void:
	if instance == self:
		instance = null
	_disconnect_events()


func _ready() -> void:
	_load_all_upgrades()
	_connect_events()
	recompute_modifiers_from_game_state()


func _connect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if not bus.load_completed.is_connected(_on_load_completed):
		bus.load_completed.connect(_on_load_completed)
	if bus.has_signal(&"upgrade_purchase_requested"):
		var cb := Callable(self, "_on_upgrade_purchase_requested")
		if not bus.is_connected(&"upgrade_purchase_requested", cb):
			bus.connect(&"upgrade_purchase_requested", cb)


func _disconnect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if bus.load_completed.is_connected(_on_load_completed):
		bus.load_completed.disconnect(_on_load_completed)
	if bus.has_signal(&"upgrade_purchase_requested"):
		var cb := Callable(self, "_on_upgrade_purchase_requested")
		if bus.is_connected(&"upgrade_purchase_requested", cb):
			bus.disconnect(&"upgrade_purchase_requested", cb)


func _on_load_completed(success: bool, _slot_path: String) -> void:
	if success:
		recompute_modifiers_from_game_state(true)


func _on_upgrade_purchase_requested(upgrade_id: StringName) -> void:
	purchase_upgrade(upgrade_id)


func _load_all_upgrades() -> void:
	upgrades.clear()
	_upgrades_by_id.clear()

	var paths: Array[String] = []
	var seen: Dictionary = {}
	var listed: PackedStringArray = ResourceLoader.list_directory(UPGRADES_DIR)
	for entry: String in listed:
		if entry.is_empty() or entry.ends_with("/") or entry.begins_with("."):
			continue
		var clean_name: String = entry.trim_suffix(".remap")
		if not clean_name.ends_with(".tres"):
			continue
		var full_path: String = "%s/%s" % [UPGRADES_DIR, clean_name]
		if not seen.has(full_path) and ResourceLoader.exists(full_path):
			seen[full_path] = true
			paths.append(full_path)

	if paths.is_empty():
		for fallback_path: String in FALLBACK_UPGRADE_PATHS:
			if not seen.has(fallback_path) and ResourceLoader.exists(fallback_path):
				seen[fallback_path] = true
				paths.append(fallback_path)

	paths.sort()

	for path: String in paths:
		var res: Resource = ResourceLoader.load(path)
		var def: UpgradeDefinition = res as UpgradeDefinition
		if def != null and def.upgrade_id != &"":
			upgrades.append(def)
			_upgrades_by_id[def.upgrade_id] = def


func get_all_upgrades() -> Array[UpgradeDefinition]:
	return upgrades


func get_upgrades_by_category(category: StringName) -> Array[UpgradeDefinition]:
	var out: Array[UpgradeDefinition] = []
	for def: UpgradeDefinition in upgrades:
		if def.category == category:
			out.append(def)
	return out


func get_upgrade(upgrade_id: StringName) -> UpgradeDefinition:
	if _upgrades_by_id.has(upgrade_id):
		return _upgrades_by_id[upgrade_id] as UpgradeDefinition
	return null


func is_owned(upgrade_id: StringName) -> bool:
	if BlacklightGameState.instance == null:
		return false
	return BlacklightGameState.instance.has_upgrade(upgrade_id)


func can_purchase(upgrade_id: StringName) -> Dictionary:
	var def: UpgradeDefinition = get_upgrade(upgrade_id)
	if def == null:
		return {"ok": false, "reason": "Upgrade '%s' not found." % String(upgrade_id)}
	if BlacklightGameState.instance == null:
		return {"ok": false, "reason": "GameState unavailable."}
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs.has_upgrade(upgrade_id):
		return {"ok": false, "reason": "Already unlocked."}
	for prereq: StringName in def.prerequisite_ids:
		if prereq != &"" and not gs.has_upgrade(prereq):
			return {"ok": false, "reason": "Requires prerequisite '%s'." % String(prereq)}
	if gs.ep < def.ep_cost:
		return {"ok": false, "reason": "Insufficient EP (%d / %d)." % [gs.ep, def.ep_cost]}
	return {"ok": true, "reason": ""}


func purchase_upgrade(upgrade_id: StringName) -> bool:
	var check: Dictionary = can_purchase(upgrade_id)
	if not bool(check["ok"]):
		return false
	var def: UpgradeDefinition = get_upgrade(upgrade_id)
	var gs: BlacklightGameState = BlacklightGameState.instance
	if not gs.spend_ep(def.ep_cost):
		return false

	if def.unlocks_power_id != &"":
		gs.unlock_power(def.unlocks_power_id)
	gs.unlock_upgrade(def.upgrade_id)
	recompute_modifiers_from_game_state()
	return true


func recompute_modifiers_from_game_state(sync_from_load: bool = false) -> Dictionary:
	active_modifiers = DEFAULT_STAT_MODIFIERS.duplicate(true)
	var max_hp_bonus: float = 0.0
	var max_cm_bonus: float = 0.0

	if BlacklightGameState.instance != null:
		var gs: BlacklightGameState = BlacklightGameState.instance
		for upg_id: StringName in gs.unlocked_upgrades:
			var def: UpgradeDefinition = get_upgrade(upg_id)
			if def == null:
				continue
			for k_v: Variant in def.stat_modifiers.keys():
				var key: String = str(k_v)
				var val: float = float(def.stat_modifiers[k_v])
				if key == "max_hp_bonus":
					max_hp_bonus += val
				elif key == "max_critical_mass_bonus":
					max_cm_bonus += val
				elif key.ends_with("_mult"):
					var prev_m: float = float(active_modifiers.get(key, 1.0))
					active_modifiers[key] = prev_m * val
				else:
					var prev_a: float = float(active_modifiers.get(key, 0.0))
					active_modifiers[key] = prev_a + val

		active_modifiers["max_hp_bonus"] = max_hp_bonus
		active_modifiers["max_critical_mass_bonus"] = max_cm_bonus

		var target_max_hp: float = BlacklightGameState.DEFAULT_MAX_HP + max_hp_bonus
		var target_max_cm: float = BlacklightGameState.DEFAULT_MAX_CRITICAL_MASS + max_cm_bonus
		if sync_from_load:
			target_max_hp = maxf(target_max_hp, gs.player_max_hp)
			target_max_cm = maxf(target_max_cm, gs.max_critical_mass)
		var hp_delta: float = 0.0 if sync_from_load else maxf(target_max_hp - gs.player_max_hp, 0.0)
		gs.max_critical_mass = target_max_cm
		gs.set_health(minf(gs.player_hp + hp_delta, target_max_hp), target_max_hp, gs.critical_mass)
		var meta_copy: Dictionary = active_modifiers.duplicate(true)
		_last_synced_meta_dict = meta_copy
		_last_synced_upgrades = gs.unlocked_upgrades.duplicate()
		gs.set_meta("upgrade_modifiers", meta_copy)
		gs.set_meta("unlocked_devastators", get_unlocked_devastators())

	_apply_live_player_modifiers(sync_from_load)
	modifiers_recomputed.emit(active_modifiers.duplicate(true))
	return active_modifiers


func _apply_live_player_modifiers(sync_from_load: bool = false) -> void:
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	var player_node: Player = _find_player(tree.root)
	if player_node == null:
		return

	if player_node.config != null:
		var cfg: PlayerMovementConfig = player_node.config
		var cfg_id: int = cfg.get_instance_id()
		if not _base_player_config_values.has(cfg_id):
			_base_player_config_values[cfg_id] = {
				"sprint_speed": cfg.sprint_speed,
				"wall_climb_speed": cfg.wall_climb_speed,
				"max_charge_jump_height": cfg.max_charge_jump_height,
				"glide_horizontal_speed": cfg.glide_horizontal_speed,
				"glide_max_speed": cfg.glide_max_speed,
				"air_dash_max_charges": cfg.air_dash_max_charges,
			}
		var base: Dictionary = _base_player_config_values[cfg_id] as Dictionary
		var sprint_m: float = get_modifier(&"sprint_speed_mult", 1.0)
		var jump_m: float = get_modifier(&"jump_height_mult", 1.0)
		var glide_m: float = get_modifier(&"glide_speed_mult", 1.0)
		var dash_bonus: int = int(round(get_modifier(&"air_dash_bonus_charges", 0.0)))

		cfg.sprint_speed = float(base["sprint_speed"]) * sprint_m
		cfg.wall_climb_speed = float(base["wall_climb_speed"]) * sprint_m
		cfg.max_charge_jump_height = float(base["max_charge_jump_height"]) * jump_m
		cfg.glide_horizontal_speed = float(base["glide_horizontal_speed"]) * glide_m
		cfg.glide_max_speed = float(base["glide_max_speed"]) * glide_m
		cfg.air_dash_max_charges = int(base["air_dash_max_charges"]) + dash_bonus

	if player_node.health_component != null and BlacklightGameState.instance != null:
		var hc: PlayerHealthComponent = player_node.health_component
		var gs: BlacklightGameState = BlacklightGameState.instance
		hc.max_hp = gs.player_max_hp
		hc.current_hp = clampf(gs.player_hp, 0.0, hc.max_hp)
		hc.max_critical_mass = gs.max_critical_mass
		hc.critical_mass = clampf(gs.critical_mass, 0.0, hc.max_critical_mass)
		hc.is_dead_flag = gs.player_hp <= 0.0
		if sync_from_load and hc.current_hp < hc.max_hp:
			hc._time_since_damage = 0.0


func _find_player(root: Node) -> Player:
	if root == null:
		return null
	if is_inside_tree():
		for n: Node in get_tree().get_nodes_in_group(&"player"):
			if n is Player and is_instance_valid(n) and not n.is_queued_for_deletion():
				return n as Player
	if root is Player:
		return root as Player
	for child: Node in root.get_children():
		var found: Player = _find_player(child)
		if found != null:
			return found
	return null


func get_modifier(key: StringName, default_val: float = 1.0) -> float:
	if BlacklightGameState.instance != null:
		var gs: BlacklightGameState = BlacklightGameState.instance
		if gs.has_meta("upgrade_modifiers"):
			var meta_v: Variant = gs.get_meta("upgrade_modifiers")
			if meta_v is Dictionary and not is_same(meta_v, _last_synced_meta_dict):
				var override_val: Variant = _lookup_modifier_in_dict(meta_v as Dictionary, key)
				if override_val != null:
					return float(override_val)
		if gs.unlocked_upgrades != _last_synced_upgrades:
			recompute_modifiers_from_game_state()
	var local_val: Variant = _lookup_modifier_in_dict(active_modifiers, key)
	if local_val != null:
		return float(local_val)
	if BlacklightGameState.instance != null and BlacklightGameState.instance.has_meta("upgrade_modifiers"):
		var meta_fallback: Variant = BlacklightGameState.instance.get_meta("upgrade_modifiers")
		if meta_fallback is Dictionary:
			var fallback_val: Variant = _lookup_modifier_in_dict(meta_fallback as Dictionary, key)
			if fallback_val != null:
				return float(fallback_val)
	return default_val


static func get_modifier_value(key: StringName, default_val: float = 1.0) -> float:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs != null and gs.has_meta("upgrade_modifiers"):
		var meta_v: Variant = gs.get_meta("upgrade_modifiers")
		if meta_v is Dictionary:
			var meta_dict: Dictionary = meta_v as Dictionary
			if not is_same(meta_dict, _last_synced_meta_dict):
				# Isolated test or external override wrote directly to GameState meta.
				var override_val: Variant = _lookup_modifier_in_dict(meta_dict, key)
				if override_val != null:
					return float(override_val)
			else:
				# Meta came from UpgradeManager: check if GameState upgrades changed since sync.
				if gs.unlocked_upgrades != _last_synced_upgrades:
					if instance != null and is_instance_valid(instance):
						instance.recompute_modifiers_from_game_state()
					elif gs.unlocked_upgrades.is_empty() and not _last_synced_upgrades.is_empty():
						# GameState was reset_to_defaults() after UpgradeManager exited.
						return default_val

	if instance != null and is_instance_valid(instance):
		return instance.get_modifier(key, default_val)

	if gs != null and gs.has_meta("upgrade_modifiers"):
		var fallback_v: Variant = gs.get_meta("upgrade_modifiers")
		if fallback_v is Dictionary:
			var found: Variant = _lookup_modifier_in_dict(fallback_v as Dictionary, key)
			if found != null:
				return float(found)
	return default_val


static func is_devastator_unlocked(devastator_id: StringName) -> bool:
	if devastator_id == &"groundspike_graveyard":
		return true
	var gs: BlacklightGameState = BlacklightGameState.instance
	if devastator_id == &"tendril_barrage":
		if gs != null:
			if gs.has_upgrade(&"upg_dev_tendril_barrage") or gs.is_power_unlocked(&"tendril_barrage"):
				return true
		return get_modifier_value(&"tendril_barrage_unlocked", 0.0) > 0.5
	if devastator_id == &"critical_pain":
		if gs != null:
			if (
				gs.has_upgrade(&"upg_dev_tendril_barrage")
				or gs.has_upgrade(&"upg_srv_critical_mass_1")
				or gs.is_power_unlocked(&"critical_pain")
				or gs.critical_mass >= 1.0 - 0.001
			):
				return true
		return get_modifier_value(&"critical_pain_unlocked", 0.0) > 0.5
	return false


static func get_unlocked_devastators() -> Array[StringName]:
	var out: Array[StringName] = []
	for dev_id: StringName in DEVASTATOR_IDS:
		if is_devastator_unlocked(dev_id):
			out.append(dev_id)
	return out


static func _lookup_modifier_in_dict(mods: Dictionary, key: StringName) -> Variant:
	if mods.has(key):
		return float(mods[key])
	var key_str: String = String(key)
	if mods.has(key_str):
		return float(mods[key_str])
	return null
