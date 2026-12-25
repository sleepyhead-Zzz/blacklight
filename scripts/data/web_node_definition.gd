class_name WebNodeDefinition
extends Resource

## Data-driven Web of Intrigue conspiracy memory node unlocked by consuming target NPCs.

@export var node_id: StringName = &""
@export var target_name: String = ""
@export var target_role: String = ""
@export var memory_title: String = ""
@export_multiline var memory_transcript: String = ""
@export var connected_ids: Array[StringName] = []
@export var zone_id: StringName = &"midtown_yellow"
@export var graph_position: Vector2 = Vector2.ZERO
@export var ep_bonus: int = 1200
@export var lore_flag: StringName = &""
