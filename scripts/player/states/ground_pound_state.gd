class_name GroundPoundState
extends PlayerState

## Active Prototype aerial dive-slam state:
## brief coil -> high-speed downward plunge -> seismic landing triggering heavy shockwave
## and Layer 4 radial AoE damage/knockback across nearby Layer 3 enemies & Layer 6 throwables.

@export var coil_duration: float = 0.08
@export var dive_vertical_speed: float = 36.0
@export var aoe_radius: float = 7.5
@export var aoe_damage: float = 75.0
@export var aoe_knockback: float = 18.0
@export var recovery_duration: float = 0.22

var _elapsed: float = 0.0
var _impacted: bool = false
var _recovery_elapsed: float = 0.0
var _start_y: float = 0.0


func enter(_previous_state: StringName, _data: Dictionary = {}) -> void:
	_elapsed = 0.0
	_impacted = false
	_recovery_elapsed = 0.0
	_start_y = player.global_position.y
	player.consume_glide_toggle()
	player.reset_visual_pose()
	player.set_target_fov(get_config().base_fov + 2.5)
	if player.visual_root != null and player.visual_root.has_method("play_action_animation"):
		player.visual_root.call("play_action_animation", "HeavyLand_3Pt", 1.1)


func exit() -> void:
	player.set_target_fov(get_config().base_fov)
	if player.visual_root != null and player.visual_root.has_method("clear_action_animation"):
		player.visual_root.call("clear_action_animation")


func physics_update(delta: float) -> void:
	if _impacted:
		_recovery_elapsed += delta
		player.apply_horizontal_velocity(Vector3.ZERO, get_config().ground_deceleration * 1.5, delta)
		player.apply_gravity(delta, 1.0)
		player.move_and_slide()
		if _recovery_elapsed >= recovery_duration:
			var move_dir: Vector3 = player.get_camera_relative_direction()
			if not move_dir.is_zero_approx():
				var next_st: StringName = &"SprintState" if player.is_sprint_pressed() else &"MoveState"
				state_machine.transition_to(next_st)
			else:
				state_machine.transition_to(&"IdleState")
		return

	_elapsed += delta
	if _elapsed < coil_duration:
		player.velocity.x = lerpf(player.velocity.x, 0.0, clampf(10.0 * delta, 0.0, 1.0))
		player.velocity.z = lerpf(player.velocity.z, 0.0, clampf(10.0 * delta, 0.0, 1.0))
		player.velocity.y = maxf(player.velocity.y * 0.5, 1.5)
	else:
		var move_dir: Vector3 = player.get_camera_relative_direction()
		player.apply_horizontal_velocity(move_dir * 4.5, get_config().air_acceleration, delta)
		player.velocity.y = -maxf(dive_vertical_speed, get_config().heavy_land_speed_threshold + 12.0)

	player.move_and_slide()

	if player.is_on_floor():
		_trigger_impact()


func _trigger_impact() -> void:
	_impacted = true
	_recovery_elapsed = 0.0
	player.refresh_air_dashes()
	var drop_height: float = maxf(_start_y - player.global_position.y, 2.0)
	var height_ratio: float = clampf(drop_height / 24.0, 0.55, 1.0)
	player.last_impact_speed = maxf(dive_vertical_speed, get_config().heavy_land_speed_threshold + 10.0)

	var power_bonus: float = 1.35 if (player.power_component != null and player.power_component.active_offensive_id == &"hammerfist") else 1.0
	if player.combat_component != null:
		player.combat_component.perform_radial_aoe(
			player.global_position,
			aoe_radius * lerpf(0.85, 1.25, height_ratio),
			aoe_damage * power_bonus * lerpf(0.8, 1.35, height_ratio),
			aoe_knockback * power_bonus,
			&"blunt",
			0.80
		)

	if GameEventBus.instance != null:
		GameEventBus.instance.player_heavy_landed.emit(player.global_position, height_ratio)
		GameEventBus.instance.camera_shake_requested.emit(lerpf(0.55, 0.90, height_ratio))
		GameEventBus.instance.sfx_requested.emit(&"hammer_slam", player.global_position, height_ratio)
