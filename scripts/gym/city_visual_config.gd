class_name CityVisualConfig
extends Resource

## Data-driven configuration for Slice 1.5 Manhattan dusk atmosphere,
## architectural dressing, streetlamp lighting, quarantine props, and distant skyline.

@export_group("Streetlamps")
@export var lamp_height: float = 7.2
@export var lamp_arm_length: float = 2.1
@export var lamp_bulb_color: Color = Color(1.0, 0.67, 0.31, 1.0)
@export var lamp_emission_energy: float = 3.2
@export var lamp_spot_energy: float = 7.5
@export var lamp_spot_range: float = 20.0
@export var lamp_spot_angle: float = 54.0
@export var lamp_volumetric_energy: float = 1.9

@export_group("Quarantine Beacons & Billboards")
@export var beacon_color: Color = Color(1.0, 0.08, 0.10, 1.0)
@export var beacon_emission_energy: float = 3.8
@export var beacon_omni_energy: float = 2.6
@export var beacon_omni_range: float = 8.5
@export var beacon_blink_speed: float = 3.4
@export var billboard_emission_energy: float = 1.35

@export_group("Distant Skyline")
@export var skyline_count: int = 68
@export var skyline_inner_radius: float = 76.0
@export var skyline_mid_radius: float = 152.0
@export var skyline_outer_radius: float = 320.0
@export var skyline_min_height: float = 26.0
@export var skyline_max_height: float = 142.0
@export var skyline_seed: int = 202604

@export_group("Atmosphere Particles")
@export var rain_particle_count: int = 650
@export var rain_comfort_ratio: float = 0.4
@export var rain_area_half_extent: float = 34.0
@export var rain_fall_height: float = 28.0
@export var steam_particle_count: int = 28
