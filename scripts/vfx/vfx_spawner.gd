class_name VfxSpawner
extends Node3D

## Decoupled VFX coordinator listening to EventBus gameplay signals.
## Spawns procedural shockwaves without coupling FSM states to VFX scenes.

@export var config: PlayerMovementConfig = preload("res://resources/default_player_movement.tres")
@export var shockwave_scene: PackedScene = preload("res://scenes/vfx/landing_shockwave.tscn")
@export var shockwave_ground_offset: float = 0.08


func _ready() -> void:
	if GameEventBus.instance != null and not GameEventBus.instance.player_heavy_landed.is_connected(_on_player_heavy_landed):
		GameEventBus.instance.player_heavy_landed.connect(_on_player_heavy_landed)


func _exit_tree() -> void:
	if GameEventBus.instance != null and GameEventBus.instance.player_heavy_landed.is_connected(_on_player_heavy_landed):
		GameEventBus.instance.player_heavy_landed.disconnect(_on_player_heavy_landed)


func _on_player_heavy_landed(world_position: Vector3, impact_ratio: float) -> void:
	if shockwave_scene == null:
		return
	var instance := shockwave_scene.instantiate() as LandingShockwave
	if instance == null:
		return
	add_child(instance)
	instance.global_position = world_position + Vector3(0.0, shockwave_ground_offset, 0.0)
	var max_radius := config.shockwave_max_radius if config != null else 6.0
	var duration := config.shockwave_duration if config != null else 0.35
	instance.setup(max_radius, duration, impact_ratio)
