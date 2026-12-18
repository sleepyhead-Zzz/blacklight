class_name PlayerState
extends State

## Typed base state for Player FSM states.

var player: Player


func _ready() -> void:
	var owner_node := owner
	if owner_node is Player:
		player = owner_node as Player
	else:
		var parent_sm := get_parent()
		if parent_sm != null and parent_sm.get_parent() is Player:
			player = parent_sm.get_parent() as Player


func get_config() -> PlayerMovementConfig:
	return player.config
