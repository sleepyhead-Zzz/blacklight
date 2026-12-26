class_name BlacklightGameState
extends Node

## Persistent runtime state Autoload registered in project.godot as "GameState".
## Accessed via BlacklightGameState.instance so both runtime and --check-only stay strictly typed.

static var instance: BlacklightGameState

const DEFAULT_MAX_HP: float = 100.0
const DEFAULT_MAX_CRITICAL_MASS: float = 1.0
const DEFAULT_ZONE_ID: StringName = &"yellow_quarantine"
const LEGACY_ZONE_ID_ALIASES: Dictionary = {
	&"midtown_green": &"green_midtown",
	&"midtown_yellow": &"yellow_quarantine",
}

var player_hp: float = DEFAULT_MAX_HP
var player_max_hp: float = DEFAULT_MAX_HP
var critical_mass: float = 0.0
var max_critical_mass: float = DEFAULT_MAX_CRITICAL_MASS

var ep: int = 0
var unlocked_powers: Array[StringName] = [&"fists", &"claws"]
var unlocked_upgrades: Array[StringName] = []
var active_offensive_power: StringName = &"fists"
var active_defensive_power: StringName = &"none"
var active_vision_mode: StringName = &"normal"

var active_disguise_id: StringName = &"zero"
var is_disguised: bool = false
var stealth_state: StringName = &"clear"
var suspicion_ratio: float = 0.0
var alert_level: int = 0
var strike_team_eta: float = 0.0
var last_known_pos: Vector3 = Vector3.ZERO

var current_zone_id: StringName = DEFAULT_ZONE_ID
var district_infection: Dictionary = {
	&"green_midtown": 0.08,
	&"yellow_quarantine": 0.40,
	&"red_infected_core": 0.92,
}
var destroyed_landmarks: Array[StringName] = []

var active_mission_id: StringName = &""
var completed_missions: Array[StringName] = []
var completed_side_events: Dictionary = {}
var unlocked_web_nodes: Array[StringName] = []
var lore_flags: Array[StringName] = []

var stats: Dictionary = {
	"kills": 0,
	"consumes": 0,
	"stealth_consumes": 0,
	"vehicles_hijacked": 0,
	"vehicles_destroyed": 0,
	"hives_destroyed": 0,
	"bases_destroyed": 0,
}


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null


func reset_to_defaults() -> void:
	player_max_hp = DEFAULT_MAX_HP
	player_hp = DEFAULT_MAX_HP
	max_critical_mass = DEFAULT_MAX_CRITICAL_MASS
	critical_mass = 0.0
	ep = 0
	unlocked_powers = [&"fists", &"claws"]
	unlocked_upgrades = []
	active_offensive_power = &"fists"
	active_defensive_power = &"none"
	active_vision_mode = &"normal"
	active_disguise_id = &"zero"
	is_disguised = false
	stealth_state = &"clear"
	suspicion_ratio = 0.0
	alert_level = 0
	strike_team_eta = 0.0
	last_known_pos = Vector3.ZERO
	current_zone_id = DEFAULT_ZONE_ID
	district_infection = {
		&"green_midtown": 0.08,
		&"yellow_quarantine": 0.40,
		&"red_infected_core": 0.92,
	}
	destroyed_landmarks = []
	active_mission_id = &""
	completed_missions = []
	completed_side_events = {}
	unlocked_web_nodes = []
	lore_flags = []
	stats = {
		"kills": 0,
		"consumes": 0,
		"stealth_consumes": 0,
		"vehicles_hijacked": 0,
		"vehicles_destroyed": 0,
		"hives_destroyed": 0,
		"bases_destroyed": 0,
	}


func add_ep(delta_ep: int) -> void:
	if delta_ep <= 0:
		return
	ep += delta_ep
	if GameEventBus.instance != null:
		GameEventBus.instance.ep_changed.emit(ep, delta_ep)


func spend_ep(cost: int) -> bool:
	if cost < 0 or ep < cost:
		return false
	ep -= cost
	if GameEventBus.instance != null:
		GameEventBus.instance.ep_changed.emit(ep, -cost)
	return true


func unlock_power(power_id: StringName) -> bool:
	if power_id == &"":
		return false
	if power_id in unlocked_powers:
		return false
	unlocked_powers.append(power_id)
	return true


func is_power_unlocked(power_id: StringName) -> bool:
	return power_id == &"none" or power_id in unlocked_powers


func set_active_power(slot: StringName, power_id: StringName) -> bool:
	if slot == &"offensive":
		if not is_power_unlocked(power_id):
			return false
		active_offensive_power = power_id
	elif slot == &"defensive":
		if not is_power_unlocked(power_id):
			return false
		active_defensive_power = power_id
	elif slot == &"vision":
		active_vision_mode = power_id
		if GameEventBus.instance != null:
			GameEventBus.instance.vision_mode_changed.emit(power_id)
		return true
	else:
		return false
	if GameEventBus.instance != null:
		GameEventBus.instance.power_changed.emit(slot, power_id)
	return true


func unlock_upgrade(upgrade_id: StringName) -> bool:
	if upgrade_id == &"" or upgrade_id in unlocked_upgrades:
		return false
	unlocked_upgrades.append(upgrade_id)
	if GameEventBus.instance != null:
		GameEventBus.instance.upgrade_purchased.emit(upgrade_id)
	return true


func has_upgrade(upgrade_id: StringName) -> bool:
	return upgrade_id in unlocked_upgrades


func set_health(new_hp: float, new_max_hp: float = -1.0, new_critical_mass: float = -1.0) -> void:
	if new_max_hp > 0.0:
		player_max_hp = new_max_hp
	player_hp = clampf(new_hp, 0.0, player_max_hp)
	if new_critical_mass >= 0.0:
		critical_mass = clampf(new_critical_mass, 0.0, max_critical_mass)
	if GameEventBus.instance != null:
		GameEventBus.instance.player_health_changed.emit(player_hp, player_max_hp, critical_mass)


func add_critical_mass(amount: float) -> void:
	if amount == 0.0:
		return
	critical_mass = clampf(critical_mass + amount, 0.0, max_critical_mass)
	if GameEventBus.instance != null:
		GameEventBus.instance.player_health_changed.emit(player_hp, player_max_hp, critical_mass)


func set_disguise(disguise_id: StringName) -> void:
	var target_id: StringName = disguise_id if disguise_id != &"" else &"zero"
	active_disguise_id = target_id
	is_disguised = (target_id != &"zero")
	if GameEventBus.instance != null:
		GameEventBus.instance.disguise_changed.emit(active_disguise_id, is_disguised)


func set_stealth_state(new_state: StringName, new_suspicion: float) -> void:
	stealth_state = new_state
	suspicion_ratio = clampf(new_suspicion, 0.0, 1.0)
	if GameEventBus.instance != null:
		GameEventBus.instance.stealth_state_changed.emit(stealth_state, suspicion_ratio)


func set_alert_level(level: int, eta: float = 0.0, known_pos: Vector3 = Vector3.ZERO) -> void:
	alert_level = clampi(level, 0, 5)
	strike_team_eta = maxf(eta, 0.0)
	last_known_pos = known_pos
	if GameEventBus.instance != null:
		GameEventBus.instance.alert_level_changed.emit(alert_level, strike_team_eta, last_known_pos)


func unlock_web_node(node_id: StringName, memory_title: String = "") -> bool:
	if node_id == &"" or node_id in unlocked_web_nodes:
		return false
	unlocked_web_nodes.append(node_id)
	if GameEventBus.instance != null:
		GameEventBus.instance.web_node_unlocked.emit(node_id, memory_title)
	return true


func complete_mission(mission_id: StringName, ep_reward: int = 0) -> bool:
	if mission_id == &"":
		return false
	var newly_completed: bool = not (mission_id in completed_missions)
	if newly_completed:
		completed_missions.append(mission_id)
	if active_mission_id == mission_id:
		active_mission_id = &""
	if ep_reward > 0:
		add_ep(ep_reward)
	if GameEventBus.instance != null:
		GameEventBus.instance.mission_completed.emit(mission_id, ep_reward)
	return newly_completed


func mark_landmark_destroyed(landmark_id: StringName, landmark_type: StringName, world_pos: Vector3, zone_id: StringName = &"") -> bool:
	if landmark_id == &"" or landmark_id in destroyed_landmarks:
		return false
	destroyed_landmarks.append(landmark_id)
	if landmark_type == &"hive":
		increment_stat("hives_destroyed", 1)
		var norm_zone: StringName = normalize_zone_id(zone_id)
		if norm_zone != &"" and district_infection.has(norm_zone):
			district_infection[norm_zone] = maxf(float(district_infection[norm_zone]) - 0.35, 0.0)
	elif landmark_type == &"military_base":
		increment_stat("bases_destroyed", 1)
	if GameEventBus.instance != null:
		GameEventBus.instance.landmark_destroyed.emit(landmark_id, landmark_type, world_pos)
	return true


func increment_stat(stat_key: String, delta: int = 1) -> void:
	var prev: int = int(stats.get(stat_key, 0))
	stats[stat_key] = prev + delta


func to_save_dict() -> Dictionary:
	var inf_dict: Dictionary = {}
	for k: Variant in district_infection.keys():
		inf_dict[str(k)] = float(district_infection[k])
	var side_dict: Dictionary = {}
	for k: Variant in completed_side_events.keys():
		side_dict[str(k)] = str(completed_side_events[k])
	return {
		"version": 1,
		"player_hp": player_hp,
		"player_max_hp": player_max_hp,
		"critical_mass": critical_mass,
		"max_critical_mass": max_critical_mass,
		"ep": ep,
		"unlocked_powers": _sn_array_to_strings(unlocked_powers),
		"unlocked_upgrades": _sn_array_to_strings(unlocked_upgrades),
		"active_offensive_power": str(active_offensive_power),
		"active_defensive_power": str(active_defensive_power),
		"active_vision_mode": str(active_vision_mode),
		"active_disguise_id": str(active_disguise_id),
		"is_disguised": is_disguised,
		"current_zone_id": str(current_zone_id),
		"district_infection": inf_dict,
		"destroyed_landmarks": _sn_array_to_strings(destroyed_landmarks),
		"active_mission_id": str(active_mission_id),
		"completed_missions": _sn_array_to_strings(completed_missions),
		"completed_side_events": side_dict,
		"unlocked_web_nodes": _sn_array_to_strings(unlocked_web_nodes),
		"lore_flags": _sn_array_to_strings(lore_flags),
		"stats": stats.duplicate(true),
	}


func from_save_dict(data: Dictionary) -> void:
	reset_to_defaults()
	player_max_hp = maxf(float(data.get("player_max_hp", DEFAULT_MAX_HP)), 1.0)
	player_hp = clampf(float(data.get("player_hp", player_max_hp)), 0.0, player_max_hp)
	max_critical_mass = maxf(float(data.get("max_critical_mass", DEFAULT_MAX_CRITICAL_MASS)), DEFAULT_MAX_CRITICAL_MASS)
	critical_mass = clampf(float(data.get("critical_mass", 0.0)), 0.0, max_critical_mass)
	ep = maxi(int(data.get("ep", 0)), 0)
	unlocked_powers = _strings_to_sn_array(data.get("unlocked_powers", ["fists", "claws"]))
	if not (&"fists" in unlocked_powers):
		unlocked_powers.append(&"fists")
	unlocked_upgrades = _strings_to_sn_array(data.get("unlocked_upgrades", []))
	active_offensive_power = StringName(str(data.get("active_offensive_power", "fists")))
	active_defensive_power = StringName(str(data.get("active_defensive_power", "none")))
	active_vision_mode = StringName(str(data.get("active_vision_mode", "normal")))
	active_disguise_id = StringName(str(data.get("active_disguise_id", "zero")))
	is_disguised = bool(data.get("is_disguised", active_disguise_id != &"zero"))
	current_zone_id = normalize_zone_id(StringName(str(data.get("current_zone_id", String(DEFAULT_ZONE_ID)))))

	var inf_v: Variant = data.get("district_infection", {})
	if inf_v is Dictionary and not (inf_v as Dictionary).is_empty():
		district_infection.clear()
		var inf_in: Dictionary = inf_v as Dictionary
		for k: Variant in inf_in.keys():
			var norm_k: StringName = normalize_zone_id(StringName(str(k)))
			district_infection[norm_k] = clampf(float(inf_in[k]), 0.0, 1.0)

	destroyed_landmarks = _strings_to_sn_array(data.get("destroyed_landmarks", []))
	active_mission_id = StringName(str(data.get("active_mission_id", "")))
	completed_missions = _strings_to_sn_array(data.get("completed_missions", []))

	var side_v: Variant = data.get("completed_side_events", {})
	if side_v is Dictionary:
		completed_side_events.clear()
		var side_in: Dictionary = side_v as Dictionary
		for k: Variant in side_in.keys():
			completed_side_events[StringName(str(k))] = StringName(str(side_in[k]))

	unlocked_web_nodes = _strings_to_sn_array(data.get("unlocked_web_nodes", []))
	lore_flags = _strings_to_sn_array(data.get("lore_flags", []))

	var stats_v: Variant = data.get("stats", {})
	if stats_v is Dictionary:
		var stats_in: Dictionary = stats_v as Dictionary
		for k: Variant in stats_in.keys():
			stats[str(k)] = int(stats_in[k])


static func normalize_zone_id(raw_zone_id: StringName) -> StringName:
	if LEGACY_ZONE_ID_ALIASES.has(raw_zone_id):
		return StringName(LEGACY_ZONE_ID_ALIASES[raw_zone_id])
	return raw_zone_id


static func _sn_array_to_strings(arr: Array[StringName]) -> Array[String]:
	var out: Array[String] = []
	for item: StringName in arr:
		out.append(str(item))
	return out


static func _strings_to_sn_array(raw: Variant) -> Array[StringName]:
	var out: Array[StringName] = []
	if raw is Array:
		var arr: Array = raw as Array
		for item: Variant in arr:
			var sn := StringName(str(item))
			if sn != &"" and not (sn in out):
				out.append(sn)
	return out
