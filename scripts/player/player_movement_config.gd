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
@export var base_fov: float = 78.0
@export var sprint_fov: float = 83.0
@export var fov_lerp_speed: float = 4.0

@export_group("Jump & Gravity")
@export var normal_jump_height: float = 2.0
@export var max_charge_time: float = 0.8
@export var max_charge_jump_height: float = 15.0
@export var air_precharge_max_time: float = 0.6
@export var sprint_charge_height_bonus: float = 0.15
@export var charge_move_speed_multiplier: float = 0.35
@export var coyote_time: float = 0.12
@export var jump_buffer_time: float = 0.12
@export var gravity: float = 24.0
@export var fall_gravity_multiplier: float = 2.2
@export var max_fall_speed: float = 45.0

@export_group("Wall Sprint")
@export var wall_sprint_min_speed: float = 4.0
@export var wall_entry_dot_threshold: float = -0.35
@export var wall_climb_speed: float = 18.0
@export var wall_strafe_speed_ratio: float = 1.0
@export var wall_stick_speed: float = 4.5
@export var wall_turn_speed: float = 16.0
@export var wall_pose_lerp_speed: float = 14.0
@export var wall_visual_outward_offset: float = 0.42
@export var wall_camera_normal_offset: float = 1.45
@export var wall_camera_up_offset: float = 0.65
@export var wall_camera_offset_lerp_speed: float = 8.0
@export var wall_corner_wrap_lerp_duration: float = 0.18
@export var wall_corner_probe_distance: float = 1.6
@export var wall_descent_probe_depth: float = 1.65
@export var wall_descent_probe_back: float = 1.15
@export var wall_kick_input_blend: float = 0.8
@export var visual_pose_reset_duration: float = 0.14
@export var visual_pose_reset_max_deg_per_sec: float = 600.0
@export var ledge_topout_forward_speed: float = 8.5
@export var ledge_topout_up_speed: float = 11.5
@export var ledge_topout_assist_time: float = 0.28
@export var wall_jump_horizontal_speed: float = 15.0
@export var wall_jump_vertical_speed: float = 16.0
@export var wall_reattach_cooldown: float = 0.2

@export_group("Camera")
@export var mouse_sensitivity: float = 0.0018
@export var camera_initial_pitch_deg: float = -12.5
@export var camera_min_pitch_deg: float = -65.0
@export var camera_max_pitch_deg: float = 55.0
@export var camera_spring_length: float = 5.0
@export var camera_pivot_height: float = 1.55
@export var camera_follow_damping: float = 14.0
@export var camera_follow_max_lag: float = 0.35
@export var camera_spring_in_damping: float = 20.0
@export var camera_spring_out_damping: float = 6.0

@export_group("Comfort Mode")
@export var comfort_mode_default: bool = false
@export var comfort_mode_shake_multiplier: float = 0.3

@export_group("Wall Sensors")
@export var wall_ray_length: float = 1.15
@export var wall_ray_chest_height: float = 1.2
@export var wall_ray_foot_height: float = 0.3

@export_group("Glide")
@export var glide_horizontal_speed: float = 19.0
@export var glide_max_speed: float = 24.0
@export var glide_min_speed: float = 11.5
@export var glide_min_fall_speed: float = 1.2
@export var glide_max_fall_speed: float = 5.5
@export var glide_stall_duration: float = 3.0
@export var glide_vertical_damp_rate: float = 12.0
@export var glide_turn_speed: float = 5.5
@export var glide_min_height: float = 1.5
@export var glide_pitch_deg: float = 68.0
@export var glide_max_bank_deg: float = 28.0
@export var glide_pitch_lerp_speed: float = 12.0
@export var glide_fov_offset: float = 3.0
@export var glide_fov_lerp_speed: float = 3.5
@export var glide_dive_pitch_threshold_deg: float = -18.0
@export var glide_dive_speed_boost: float = 4.5
@export var glide_dive_fall_multiplier: float = 1.65
@export var glide_climb_pitch_threshold_deg: float = 6.0
@export var glide_dive_reserve_build_rate: float = 1.8
@export var glide_dive_reserve_decay_rate: float = 0.45
@export var glide_flare_duration: float = 0.8
@export var glide_flare_lift_vy: float = 4.2
@export var glide_flare_speed_boost: float = 3.5

@export_group("Air Dash")
@export var air_dash_speed: float = 28.0
@export var air_dash_exit_speed: float = 20.5
@export var air_dash_duration: float = 0.18
@export var air_dash_max_charges: int = 2
@export var air_dash_cooldown: float = 0.22
@export var air_dash_decay_exponent: float = 2.0
@export var air_dash_fov_offset: float = 4.0

@export_group("Heavy Landing & Camera Shake")
@export var heavy_land_speed_threshold: float = 18.0
@export var heavy_land_max_speed: float = 40.0
@export var shockwave_max_radius: float = 6.0
@export var shockwave_duration: float = 0.35
@export var camera_shake_max_offset: float = 0.35
@export var camera_shake_max_roll_deg: float = 0.0
@export var camera_shake_decay_rate: float = 4.5
@export var camera_shake_frequency: float = 28.0
@export var heavy_land_min_trauma: float = 0.35
@export var heavy_land_max_trauma: float = 0.95

@export_group("Parkour Vault & Dodge")
@export var vault_max_height: float = 1.35
@export var vault_forward_speed: float = 15.0
@export var vault_up_speed: float = 8.2
@export var vault_check_distance: float = 1.35
@export var vault_assist_time: float = 0.24
@export var vault_momentum_retention: float = 0.92
@export var vault_collision_mask: int = 37
@export var dodge_cancel_min_ratio: float = 0.25
@export var dodge_burst_speed: float = 20.0
@export var dodge_iframe_duration: float = 0.20

@export_group("Combat & Powers")
@export var whipfist_grab_range: float = 12.0
@export var whipfist_reel_speed: float = 34.0
@export var shield_frontal_damage_reduction: float = 0.72
@export var lock_on_camera_assist_speed: float = 3.8
