class_name DistrictConfig
extends Resource

## Data-driven Manhattan district zone configuration (Green Civilian, Yellow Quarantine, Red Infected, Military Base).

@export var zone_id: StringName = &"midtown_yellow"
@export var display_name: String = "Midtown Quarantine"
@export var zone_type: StringName = &"yellow_quarantine" ## &"green_civilian", &"yellow_quarantine", &"red_infected", &"blackwatch_base"
@export var bounds: Rect2 = Rect2(-100.0, -100.0, 200.0, 200.0)
@export var fog_color_override: Color = Color(0.68, 0.73, 0.79, 1.0)
@export var sky_hdri_path: String = "res://assets/hdri/manhattan_overcast.hdr"
@export var ambient_alert_floor: int = 0
@export var initial_infection: float = 0.35
@export var max_active_npcs: int = 24
@export var faction_weights: Dictionary = {
	&"civilian": 0.45,
	&"blackwatch": 0.35,
	&"infected": 0.20,
}
@export var has_hive: bool = false
@export var has_military_base: bool = false
