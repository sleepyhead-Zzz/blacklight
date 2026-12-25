class_name EntityStatsConfig
extends Resource

## Data-driven stats and AI sensing parameters for NPC archetypes (Civilians, Blackwatch, Walkers, Hunters).

@export_group("Identity")
@export var archetype_id: StringName = &"civilian"
@export var display_name: String = "Civilian"
@export var faction: StringName = &"civilian" ## &"civilian", &"blackwatch", &"infected"
@export var model_rel_path: String = ""

@export_group("Vitals & Rewards")
@export var max_hp: float = 60.0
@export var stun_hp_ratio: float = 0.30
@export var is_armored: bool = false
@export var armor_mitigation: float = 0.0
@export var ep_reward: int = 100
@export var consume_heal: float = 35.0
@export var critical_mass_gain: float = 0.22
@export var can_be_consumed: bool = true
@export var disguise_id: StringName = &"civilian"
@export var alert_weight: float = 0.25

@export_group("Locomotion & Sensing")
@export var move_speed: float = 2.6
@export var run_speed: float = 6.2
@export var turn_speed: float = 9.0
@export var sight_range: float = 28.0
@export var sight_angle_deg: float = 110.0
@export var hearing_range: float = 18.0

@export_group("Combat")
@export var is_ranged: bool = false
@export var attack_range: float = 2.0
@export var attack_damage: float = 10.0
@export var attack_cooldown: float = 1.1
@export var projectile_speed: float = 42.0
@export var leap_range: float = 0.0
