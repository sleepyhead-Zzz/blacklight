class_name UpgradeManager
extends Node

## Manages Prototype Evolution Points (EP) progression across Movement, Powers, Combat,
## Survivability, Disguise, and Devastator upgrade trees.
## Enforces EP costs & prerequisites, unlocks powers in GameState, computes live stat
## multipliers, and applies upgrades to active Player/Health configs.

signal modifiers_recomputed(modifiers: Dictionary)

static var instance: UpgradeManager

const UPGRADES_DIR: String = "res://resources/upgrades"

var upgrades: Array[UpgradeDefinition] = []
var active_modifiers: Dictionary = {}

var _upgrades_by_id: Dictionary = {}
var _base_player_config_values: Dictionary = {}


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
		recompute_modifiers_from_game_state()


func _on_upgrade_purchase_requested(upgrade_id: StringName) -> void:
	purchase_upgrade(upgrade_id)


func _load_all_upgrades() -> void:
	upgrades.clear()
	_upgrades_by_id.clear()
	if not DirAccess.dir_exists_absolute(UPGRADES_DIR):
		return
	var dir: DirAccess = DirAccess.open(UPGRADES_DIR)
	if dir == null:
		return

	var paths: Array[String] = []
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and entry.ends_with(".tres"):
			paths.append("%s/%s" % [UPGRADES_DIR, entry])
		entry = dir.get_next()
	dir.list_dir_end()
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

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"ui_upgrade_unlock", Vector3.ZERO, 1.0)
	return true


func recompute_modifiers_from_game_state() -> Dictionary:
	active_modifiers.clear()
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
		var hp_delta: float = maxf(target_max_hp - gs.player_max_hp, 0.0)
		gs.max_critical_mass = BlacklightGameState.DEFAULT_MAX_CRITICAL_MASS + max_cm_bonus
		gs.set_health(minf(gs.player_hp + hp_delta, target_max_hp), target_max_hp)
		gs.set_meta("upgrade_modifiers", active_modifiers.duplicate(true))

	_apply_live_player_modifiers()
	modifiers_recomputed.emit(active_modifiers.duplicate(true))
	return active_modifiers


func _apply_live_player_modifiers() -> void:
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	var player_node: Player = _find_player(tree.root)
	if player_node == null or player_node.config == null:
		return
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
	var sprint_m: float = get_modifier("sprint_speed_mult", 1.0)
	var jump_m: float = get_modifier("jump_height_mult", 1.0)
	var glide_m: float = get_modifier("glide_speed_mult", 1.0)
	var dash_bonus: int = int(round(get_modifier("air_dash_bonus_charges", 0.0)))

	cfg.sprint_speed = float(base["sprint_speed"]) * sprint_m
	cfg.wall_climb_speed = float(base["wall_climb_speed"]) * sprint_m
	cfg.max_charge_jump_height = float(base["max_charge_jump_height"]) * jump_m
	cfg.glide_horizontal_speed = float(base["glide_horizontal_speed"]) * glide_m
	cfg.glide_max_speed = float(base["glide_max_speed"]) * glide_m
	cfg.air_dash_max_charges = int(base["air_dash_max_charges"]) + dash_bonus


func _find_player(root: Node) -> Player:
	if root == null:
		return null
	if root is Player:
		return root as Player
	for child: Node in root.get_children():
		var found: Player = _find_player(child)
		if found != null:
			return found
	return null


func get_modifier(key: String, default_val: float = 1.0) -> float:
	if active_modifiers.has(key):
		return float(active_modifiers[key])
	return default_val
