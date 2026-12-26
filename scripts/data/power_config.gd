class_name PowerConfig
extends Resource

## Data-driven configuration for Blacklight biomass offensive, defensive, and vision powers.

@export_group("Identity")
@export var power_id: StringName = &"fists"
@export var slot: StringName = &"offensive" ## &"offensive", &"defensive", or &"vision"
@export var display_name: String = "Unarmed"
@export var description: String = ""
@export var unlock_ep_cost: int = 0
@export var unlocked_by_default: bool = false

@export_group("Combat")
@export var damage_light: float = 20.0
@export var damage_heavy: float = 42.0
@export var damage_type: StringName = &"blunt"
@export var range_m: float = 2.2
@export var attack_duration: float = 0.42
@export var active_window_start: float = 0.25
@export var active_window_end: float = 0.65
@export var hitstop_sec: float = 0.045
@export var knockback: float = 8.0
@export var armor_pierce: float = 0.1
@export var hitbox_extents: Vector3 = Vector3(1.1, 1.2, 1.8)
@export var is_devastator_compatible: bool = true

@export_group("Modifiers & Visuals")
@export var move_speed_mult: float = 1.0
@export var jump_height_mult: float = 1.0
@export var damage_reduction: float = 0.0
@export var weapon_mesh_path: String = ""
@export var secondary_mesh_path: String = ""
@export var tendril_flare: float = 0.25
@export var anim_light_1: StringName = &"Punch_Jab"
@export var anim_light_2: StringName = &"Punch_Cross"
@export var anim_heavy: StringName = &"Sword_Attack"
