class_name DevastatorState
extends PlayerState

## Prototype Critical Mass super-attack state (Groundspike Graveyard / Tendril Barrage).
## Consumes Critical Mass, grants brief cast invulnerability, erupts massive obsidian groundspikes
## via EventBus.devastator_triggered, and deals devastating armor-piercing radial AoE damage.

@export var cast_duration: float = 0.72
@export var eruption_time: float = 0.22
@export var devastator_radius: float = 14.0
@export var devastator_damage: float = 240.0
@export var devastator_knockback: float = 26.0

var _devastator_id: StringName = &"groundspike_graveyard"
var _elapsed: float = 0.0
var _erupted: bool = false
var _valid_cast: bool = false


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_devastator_id = StringName(str(data.get("devastator_id", "groundspike_graveyard")))
	_elapsed = 0.0
	_erupted = false
	_valid_cast = false

	if player.health_component == null or not player.health_component.consume_critical_mass():
		return

	_valid_cast = true
	player.health_component.set_invulnerable(cast_duration + 0.15)
	player.velocity = Vector3.ZERO
	player.set_target_fov(get_config().base_fov + 3.0)

	if player.visual_root != null:
		if player.visual_root.has_method("play_action_animation"):
			player.visual_root.call("play_action_animation", "Devastator_Groundspike", 1.0)
		if player.visual_root.has_method("trigger_weapon_surge"):
			player.visual_root.call("trigger_weapon_surge", 1.0)

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"devastator_charge", player.global_position, 1.0)


func exit() -> void:
	player.set_target_fov(get_config().base_fov)
	if player.visual_root != null and player.visual_root.has_method("clear_action_animation"):
		player.visual_root.call("clear_action_animation")


func physics_update(delta: float) -> void:
	if not _valid_cast:
		state_machine.transition_to(&"IdleState" if player.is_on_floor() else &"FallState")
		return

	_elapsed += delta
	player.apply_horizontal_velocity(Vector3.ZERO, get_config().ground_deceleration * 2.0, delta)
	player.apply_gravity(delta, 1.0)
	player.move_and_slide()

	if not _erupted and _elapsed >= eruption_time:
		_trigger_eruption()

	if _elapsed >= cast_duration:
		if not player.is_on_floor():
			state_machine.transition_to(&"FallState")
		else:
			state_machine.transition_to(&"IdleState")


func _trigger_eruption() -> void:
	_erupted = true
	if player.combat_component != null:
		player.combat_component.perform_radial_aoe(
			player.global_position,
			devastator_radius,
			devastator_damage,
			devastator_knockback,
			&"devastator",
			1.0
		)
	if GameEventBus.instance != null:
		GameEventBus.instance.devastator_triggered.emit(_devastator_id, player.global_position, devastator_radius)
		GameEventBus.instance.camera_shake_requested.emit(0.95)
		GameEventBus.instance.sfx_requested.emit(&"devastator_groundspike", player.global_position, 1.0)
