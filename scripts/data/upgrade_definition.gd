class_name UpgradeDefinition
extends Resource

## Data-driven EP upgrade entry for Blacklight progression tree.

@export var upgrade_id: StringName = &""
@export var category: StringName = &"Combat" ## &"Movement", &"Combat", &"Powers", &"Survivability", &"Disguise", &"Vehicles"
@export var display_name: String = ""
@export var description: String = ""
@export var ep_cost: int = 500
@export var prerequisite_ids: Array[StringName] = []
@export var unlocks_power_id: StringName = &""
@export var stat_modifiers: Dictionary = {}
