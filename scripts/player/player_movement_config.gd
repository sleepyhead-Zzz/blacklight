class_name PlayerMovementConfig
extends Resource

## Data-driven tuning parameters for Player movement, sprint, charge jump, wall sprint, camera, and sensors.

@export_group("Locomotion")
@export var move_speed: float = 7.5
@export var ground_acceleration: float = 42.0
@export var ground_deceleration: float = 36.0
@export var air_acceleration: float = 18.0
@export var air_deceleration: float = 6.0
@export var turn_speed: float = 12.0
@export var stop_speed_threshold: float = 0.1

@export_group("Sprint")
@export var sprint_speed: float = 18.0
@export var sprint_accel_rate: float = 5.5
@export var sprint_deceleration: float = 40.0
@export var base_fov: float = 75.0
@export var sprint_fov: float = 88.0
@export var fov_lerp_speed: float = 7.5

@export_group("Jump & Gravity")
@export var jump_velocity: float = 9.5
@export var normal_jump_height: float = 2.0
@export var max_charge_time: float = 0.8
@export var max_charge_jump_height: float = 15.0
@export var charge_move_speed_multiplier: float = 0.35
@export var coyote_time: float = 0.12
@export var jump_buffer_time: float = 0.12
@export var gravity: float = 24.0
@export var fall_gravity_multiplier: float = 2.2
@export var max_fall_speed: float = 45.0

@export_group("Wall Sprint")
@export var wall_sprint_min_speed: float = 8.0
@export var wall_entry_dot_threshold: float = -0.6
@export var wall_climb_speed: float = 16.0
@export var wall_strafe_speed_ratio: float = 0.45
@export var wall_stick_speed: float = 4.0
@export var wall_turn_speed: float = 16.0
@export var ledge_topout_forward_speed: float = 6.0
@export var ledge_topout_up_speed: float = 10.5
@export var ledge_topout_assist_time: float = 0.28
@export var wall_jump_horizontal_speed: float = 12.0
@export var wall_jump_vertical_speed: float = 13.5
@export var wall_reattach_cooldown: float = 0.2

@export_group("Camera")
@export var mouse_sensitivity: float = 0.0025
@export var camera_initial_pitch_deg: float = -12.5
@export var camera_min_pitch_deg: float = -65.0
@export var camera_max_pitch_deg: float = 55.0
@export var camera_spring_length: float = 5.0
@export var camera_pivot_height: float = 1.55

@export_group("Wall Sensors")
@export var wall_ray_length: float = 1.15
@export var wall_ray_chest_height: float = 1.2
@export var wall_ray_foot_height: float = 0.3
