class_name MissionDefinition
extends Resource

## Data-driven story mission or side-event specification.

@export var mission_id: StringName = &""
@export var title: String = ""
@export_multiline var briefing: String = ""
@export var zone_id: StringName = &"midtown_yellow"
@export var is_story: bool = true
@export var event_type: StringName = &"story" ## &"story", &"glide", &"kill", &"infiltrate", &"hive_assault"
@export var order_index: int = 0
@export var time_limit_sec: float = 0.0 ## 0 = untimed
@export var objectives: Array[Dictionary] = []
@export var ep_reward: int = 2500
@export var unlocks_power_id: StringName = &""
@export var next_mission_id: StringName = &""
@export var start_marker_pos: Vector3 = Vector3.ZERO
