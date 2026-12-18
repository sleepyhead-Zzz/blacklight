class_name State
extends Node

## Base class for node-based finite state machine states.

var state_machine: StateMachine


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	pass


func exit() -> void:
	pass


func handle_input(_event: InputEvent) -> void:
	pass


func update(_delta: float) -> void:
	pass


func physics_update(_delta: float) -> void:
	pass
