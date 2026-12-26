class_name FactionComponent
extends Node

## Faction identity and hostility matrix for Blacklight's New Manhattan ecosystem:
## - aegis <-> infected: mutually hostile on sight
## - infected -> civilian & player: always hostile
## - aegis -> player: hostile ONLY when apparent faction != &"aegis"
##   AND (alert_level >= 2 OR player is undisguised/compromised/performing suspicious actions)
## - civilian: non-hostile; flees from infected, hunters, or active combat/explosions

const FACTION_PLAYER: StringName = &"player"
const FACTION_CIVILIAN: StringName = &"civilian"
const FACTION_AEGIS: StringName = &"aegis"
const FACTION_INFECTED: StringName = &"infected"
const FACTION_NEUTRAL: StringName = &"neutral"

@export var faction: StringName = FACTION_CIVILIAN


func _ready() -> void:
	var owner_node: Node = get_parent()
	if owner_node != null:
		owner_node.add_to_group("faction_%s" % String(faction))


func get_faction() -> StringName:
	return faction


func is_hostile(target: Node) -> bool:
	return is_hostile_to(target)


func is_hostile_to(target: Node) -> bool:
	return is_faction_hostile_to_node(faction, target)


static func is_node_patsy_framed(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if node.has_method("is_patsy_framed"):
		return bool(node.call("is_patsy_framed"))
	return false


func should_flee_from(target: Node) -> bool:
	if faction != FACTION_CIVILIAN:
		return false
	return should_civilian_flee_from(target)


static func get_entity_faction(node: Node) -> StringName:
	if node == null or not is_instance_valid(node):
		return FACTION_NEUTRAL
	# Framed Patsy military troopers are treated as disguised Blacklight hostiles so
	# nearby Aegis projectiles and squadmates engage and damage them!
	if is_node_patsy_framed(node):
		return FACTION_PLAYER
	if node.has_method("get_faction"):
		var raw_f: Variant = node.call("get_faction")
		if raw_f is StringName:
			return raw_f as StringName
		return StringName(str(raw_f))
	var fc: FactionComponent = node.get_node_or_null("FactionComponent") as FactionComponent
	if fc != null:
		return fc.faction
	if node is Player or node.is_in_group("player"):
		return FACTION_PLAYER
	if node.is_in_group("faction_aegis"):
		return FACTION_AEGIS
	if node.is_in_group("faction_infected"):
		return FACTION_INFECTED
	if node.is_in_group("faction_civilian"):
		return FACTION_CIVILIAN
	if node.is_in_group("faction_player"):
		return FACTION_PLAYER
	return FACTION_NEUTRAL


static func get_apparent_player_faction(player_node: Node = null) -> StringName:
	if player_node != null and is_instance_valid(player_node):
		if player_node.has_method("get_apparent_faction"):
			var raw_p: Variant = player_node.call("get_apparent_faction")
			return StringName(str(raw_p))
		var stealth_comp: Node = player_node.get_node_or_null("DisguiseStealthComponent")
		if stealth_comp != null and stealth_comp.has_method("get_apparent_faction"):
			var raw_s: Variant = stealth_comp.call("get_apparent_faction")
			return StringName(str(raw_s))

	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		return FACTION_PLAYER
	if gs.has_method("get_apparent_faction"):
		var raw_g: Variant = gs.call("get_apparent_faction")
		return StringName(str(raw_g))
	if not gs.is_disguised or gs.active_disguise_id == &"zero" or gs.stealth_state == &"compromised":
		return FACTION_PLAYER
	var disguise_lower: String = String(gs.active_disguise_id).to_lower()
	if disguise_lower.begins_with("aegis") or disguise_lower.contains("marine") or disguise_lower.contains("soldier") or disguise_lower.contains("commander"):
		return FACTION_AEGIS
	if disguise_lower.begins_with("civilian") or disguise_lower.contains("scientist"):
		return FACTION_CIVILIAN
	return FACTION_PLAYER


static func is_player_hostile_to_aegis(player_node: Node = null) -> bool:
	var apparent: StringName = get_apparent_player_faction(player_node)
	if apparent == FACTION_AEGIS:
		return false

	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		return true

	var doing_suspicious: bool = false
	if gs.active_offensive_power != &"fists" and gs.active_offensive_power != &"none" and gs.active_offensive_power != &"":
		doing_suspicious = true
	if gs.active_defensive_power != &"none" and gs.active_defensive_power != &"":
		doing_suspicious = true
	if gs.suspicion_ratio >= 0.75 or gs.stealth_state == &"compromised":
		doing_suspicious = true
	if player_node != null and is_instance_valid(player_node):
		if player_node.has_method("is_doing_suspicious_action"):
			if bool(player_node.call("is_doing_suspicious_action")):
				doing_suspicious = true
		var stealth_comp: Node = player_node.get_node_or_null("DisguiseStealthComponent")
		if stealth_comp != null and stealth_comp.has_method("is_doing_suspicious_action"):
			if bool(stealth_comp.call("is_doing_suspicious_action")):
				doing_suspicious = true

	var undisguised: bool = (not gs.is_disguised) or (gs.active_disguise_id == &"zero")
	return gs.alert_level >= 2 or undisguised or gs.stealth_state == &"compromised" or doing_suspicious


static func are_factions_hostile(observer_faction: StringName, target_faction: StringName, target_node: Node = null) -> bool:
	if target_node != null and is_node_patsy_framed(target_node):
		return (
			observer_faction == FACTION_AEGIS
			or observer_faction == FACTION_INFECTED
			or observer_faction == FACTION_PLAYER
		)
	if observer_faction == target_faction:
		return false
	if observer_faction == FACTION_CIVILIAN or observer_faction == FACTION_NEUTRAL:
		return false
	if observer_faction == FACTION_AEGIS:
		if target_faction == FACTION_INFECTED:
			return true
		if target_faction == FACTION_PLAYER:
			return is_player_hostile_to_aegis(target_node)
		return false
	if observer_faction == FACTION_INFECTED:
		return (
			target_faction == FACTION_AEGIS
			or target_faction == FACTION_CIVILIAN
			or target_faction == FACTION_PLAYER
		)
	if observer_faction == FACTION_PLAYER:
		return target_faction == FACTION_AEGIS or target_faction == FACTION_INFECTED
	return false


static func is_faction_hostile_to_node(observer_faction: StringName, target: Node) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		return false
	if is_node_patsy_framed(target):
		return (
			observer_faction == FACTION_AEGIS
			or observer_faction == FACTION_INFECTED
			or observer_faction == FACTION_PLAYER
		)
	var target_faction: StringName = get_entity_faction(target)
	return are_factions_hostile(observer_faction, target_faction, target)


static func should_civilian_flee_from(target: Node) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		return false
	var target_faction: StringName = get_entity_faction(target)
	if target_faction == FACTION_INFECTED:
		return true
	if target.has_method("is_in_combat") and bool(target.call("is_in_combat")):
		return true
	if target_faction == FACTION_PLAYER:
		var gs: BlacklightGameState = BlacklightGameState.instance
		if gs != null:
			var morph_active: bool = (
				(gs.active_offensive_power != &"fists" and gs.active_offensive_power != &"none" and gs.active_offensive_power != &"")
				or (gs.active_defensive_power != &"none" and gs.active_defensive_power != &"")
			)
			if gs.alert_level >= 2 or morph_active:
				return true
	return false
