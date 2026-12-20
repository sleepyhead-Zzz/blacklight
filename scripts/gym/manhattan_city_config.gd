class_name ManhattanCityConfig
extends Resource

## Data-driven configuration for Slice 1.6 daylight 400m x 400m Manhattan avenue slice.

@export_group("Avenue Geometry")
@export var avenue_half_width: float = 12.0
@export var sidewalk_width: float = 5.5
@export var cross_street_z: float = 54.0
@export var cross_road_half_width: float = 9.0

@export_group("Distant Skyline")
@export var skyline_count: int = 88
@export var skyline_inner_radius: float = 145.0
@export var skyline_mid_radius: float = 280.0
@export var skyline_outer_radius: float = 480.0
@export var skyline_min_height: float = 38.0
@export var skyline_max_height: float = 180.0

@export_group("Street Dressing")
@export var tree_spacing: float = 18.0
@export var lamp_spacing: float = 24.0
@export var taxi_count: int = 8
@export var seed: int = 202616
