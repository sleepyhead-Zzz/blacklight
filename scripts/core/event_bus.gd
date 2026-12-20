class_name GameEventBus
extends Node

## Global event bus Autoload for decoupled cross-module communication.
## Registered in project.godot as Autoload "EventBus" and exposed via GameEventBus.instance
## so both runtime and `godot --check-only --script` stay strictly typed.

static var instance: GameEventBus

signal player_state_changed(previous_state: StringName, current_state: StringName)
signal player_telemetry_updated(telemetry: Dictionary)
signal debug_hud_toggled(is_visible: bool)
signal comfort_mode_toggled(enabled: bool)
signal player_heavy_landed(world_position: Vector3, impact_ratio: float)
signal camera_shake_requested(trauma: float)


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null
