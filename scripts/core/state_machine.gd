class_name StateMachine
extends Node

## Node-based finite state machine that owns child State nodes and broadcasts transitions via EventBus.

@export var initial_state: State

var current_state: State
var _states: Dictionary = {}


func _ready() -> void:
	_register_states()
	if initial_state == null and not _states.is_empty():
		initial_state = _states.values()[0]
	if initial_state != null:
		current_state = initial_state
		current_state.enter(&"")
		if GameEventBus.instance != null:
			GameEventBus.instance.player_state_changed.emit(&"", current_state.name)


func _register_states() -> void:
	_states.clear()
	for child in get_children():
		if child is State:
			var state_node := child as State
			state_node.state_machine = self
			_states[state_node.name] = state_node


func handle_input(event: InputEvent) -> void:
	if current_state != null:
		current_state.handle_input(event)


func update(delta: float) -> void:
	if current_state != null:
		current_state.update(delta)


func physics_update(delta: float) -> void:
	if current_state != null:
		current_state.physics_update(delta)


func transition_to(target_state_name: StringName, data: Dictionary = {}) -> void:
	if not _states.has(target_state_name):
		push_error("StateMachine: target state '%s' not found." % target_state_name)
		return

	var next_state := _states[target_state_name] as State
	if next_state == current_state:
		return

	var previous_name: StringName = current_state.name if current_state != null else &""
	if current_state != null:
		current_state.exit()

	current_state = next_state
	current_state.enter(previous_name, data)

	if GameEventBus.instance != null:
		GameEventBus.instance.player_state_changed.emit(previous_name, current_state.name)


func get_current_state_name() -> StringName:
	return current_state.name if current_state != null else &"None"
