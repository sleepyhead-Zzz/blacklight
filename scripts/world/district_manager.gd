class_name DistrictManager
extends Node

## Manages Manhattan's 3 open-world districts (Green Midtown, Yellow Quarantine, Red Infected Core).
## Tracks player position, computes smooth infection_blend (0.0..1.0), drives sky/fog/surface
## atmosphere shaders within ART_BIBLE daylight bounds, updates GameState, and responds to
## Hive destruction and Military Base capture.

signal district_changed(zone_id: StringName, zone_type: StringName, infection_blend: float, display_name: String)

static var instance: DistrictManager

const DEFAULT_DISTRICT_PATHS: PackedStringArray = [
	"res://resources/world/districts/green_midtown.tres",
	"res://resources/world/districts/yellow_quarantine.tres",
	"res://resources/world/districts/red_infected_core.tres",
]
const SMOG_SKY_SHADER_PATH: String = "res://shaders/smog_sky_atmosphere.gdshader"
const OVERCAST_HDRI_PATH: String = "res://assets/hdri/manhattan_overcast.hdr"
const SMOG_HDRI_PATH: String = "res://assets/hdri/manhattan_infected_smog.hdr"

@export var districts: Array[DistrictConfig] = []
@export var blend_lerp_speed: float = 2.4
@export var hive_destroy_infection_drop: float = 0.40
@export var base_destroy_infection_bump: float = 0.12
@export var auto_upgrade_sky_shader: bool = false

var current_district: DistrictConfig = null
var current_zone_id: StringName = &"yellow_quarantine"
var infection_blend: float = 0.35
var target_infection_blend: float = 0.35

var _district_by_id: Dictionary = {}
var _dynamic_infection: Dictionary = {}
var _world_env: WorldEnvironment = null
var _sky_shader_mat: ShaderMaterial = null
var _floor_mesh: MeshInstance3D = null
var _last_player_pos: Vector3 = Vector3.ZERO
var _has_player_pos: bool = false


func _enter_tree() -> void:
	instance = self
	add_to_group(&"district_manager")


func _exit_tree() -> void:
	if instance == self:
		instance = null
	_disconnect_events()


func _ready() -> void:
	_load_districts_if_empty()
	_sync_initial_infection()
	_connect_events()
	_auto_bind_scene_atmosphere()
	update_player_position(Vector3(0.0, 0.0, 14.0), 1.0)


func _connect_events() -> void:
	if GameEventBus.instance == null:
		return
	if not GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		GameEventBus.instance.player_telemetry_updated.connect(_on_player_telemetry_updated)
	if not GameEventBus.instance.landmark_destroyed.is_connected(_on_landmark_destroyed):
		GameEventBus.instance.landmark_destroyed.connect(_on_landmark_destroyed)


func _disconnect_events() -> void:
	if GameEventBus.instance == null:
		return
	if GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		GameEventBus.instance.player_telemetry_updated.disconnect(_on_player_telemetry_updated)
	if GameEventBus.instance.landmark_destroyed.is_connected(_on_landmark_destroyed):
		GameEventBus.instance.landmark_destroyed.disconnect(_on_landmark_destroyed)


func _load_districts_if_empty() -> void:
	if districts.is_empty():
		for path: String in DEFAULT_DISTRICT_PATHS:
			if ResourceLoader.exists(path):
				var res: Resource = ResourceLoader.load(path)
				var cfg: DistrictConfig = res as DistrictConfig
				if cfg != null:
					districts.append(cfg)
	_district_by_id.clear()
	for cfg: DistrictConfig in districts:
		if cfg != null and cfg.zone_id != &"":
			_district_by_id[cfg.zone_id] = cfg


func _sync_initial_infection() -> void:
	_dynamic_infection.clear()
	for cfg: DistrictConfig in districts:
		if cfg == null:
			continue
		var initial_val: float = clampf(cfg.initial_infection, 0.0, 1.0)
		if BlacklightGameState.instance != null and BlacklightGameState.instance.district_infection.has(cfg.zone_id):
			initial_val = clampf(float(BlacklightGameState.instance.district_infection[cfg.zone_id]), 0.0, 1.0)
		_dynamic_infection[cfg.zone_id] = initial_val
		if BlacklightGameState.instance != null:
			BlacklightGameState.instance.district_infection[cfg.zone_id] = initial_val


func _auto_bind_scene_atmosphere() -> void:
	var parent_node: Node = get_parent()
	if parent_node == null:
		return
	var env_node: WorldEnvironment = parent_node.get_node_or_null("WorldEnvironment") as WorldEnvironment
	if env_node != null:
		bind_world_environment(env_node, auto_upgrade_sky_shader)
	var floor_node: MeshInstance3D = parent_node.get_node_or_null("Floor/FloorMesh") as MeshInstance3D
	if floor_node != null:
		_floor_mesh = floor_node


func bind_world_environment(env_node: WorldEnvironment, install_smog_sky: bool = false) -> void:
	_world_env = env_node
	_sky_shader_mat = null
	if _world_env == null or _world_env.environment == null:
		return
	if _world_env.environment.sky != null:
		var existing_mat: Material = _world_env.environment.sky.sky_material
		if existing_mat is ShaderMaterial:
			_sky_shader_mat = existing_mat as ShaderMaterial
		elif install_smog_sky and ResourceLoader.exists(SMOG_SKY_SHADER_PATH):
			var sh_res: Resource = ResourceLoader.load(SMOG_SKY_SHADER_PATH)
			var sh: Shader = sh_res as Shader
			if sh != null:
				var mat := ShaderMaterial.new()
				mat.shader = sh
				if ResourceLoader.exists(OVERCAST_HDRI_PATH):
					mat.set_shader_parameter("overcast_sky_tex", ResourceLoader.load(OVERCAST_HDRI_PATH))
				if ResourceLoader.exists(SMOG_HDRI_PATH):
					mat.set_shader_parameter("infected_smog_tex", ResourceLoader.load(SMOG_HDRI_PATH))
				mat.set_shader_parameter("infection_blend", infection_blend)
				_world_env.environment.sky.sky_material = mat
				_sky_shader_mat = mat


func _process(delta: float) -> void:
	if _has_player_pos:
		_step_atmosphere_blend(delta)


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	var pos_v: Variant = telemetry.get("position", null)
	if pos_v is Vector3:
		update_player_position(pos_v as Vector3, get_process_delta_time())


func _on_landmark_destroyed(_landmark_id: StringName, landmark_type: StringName, world_pos: Vector3) -> void:
	var dist: DistrictConfig = get_district_at(world_pos)
	if dist == null:
		return
	var cur_inf: float = get_infection_level(dist.zone_id)
	if landmark_type == &"hive":
		set_infection_level(dist.zone_id, maxf(cur_inf - hive_destroy_infection_drop, 0.12))
	elif landmark_type == &"military_base":
		set_infection_level(dist.zone_id, minf(cur_inf + base_destroy_infection_bump, 1.0))
	if _has_player_pos:
		target_infection_blend = _compute_spatial_infection_blend(_last_player_pos)
		_apply_atmosphere_visuals()


func update_player_position(world_pos: Vector3, delta: float = 0.016) -> void:
	_last_player_pos = world_pos
	_has_player_pos = true

	var next_district: DistrictConfig = get_district_at(world_pos)
	target_infection_blend = _compute_spatial_infection_blend(world_pos)

	if next_district != null and (current_district == null or next_district.zone_id != current_zone_id):
		current_district = next_district
		current_zone_id = next_district.zone_id
		if BlacklightGameState.instance != null:
			BlacklightGameState.instance.current_zone_id = current_zone_id
		district_changed.emit(
			next_district.zone_id,
			next_district.zone_type,
			target_infection_blend,
			next_district.display_name
		)
		if GameEventBus.instance != null:
			GameEventBus.instance.zone_entered.emit(
				next_district.zone_id,
				next_district.zone_type,
				next_district.display_name
			)
			if GameEventBus.instance.has_signal(&"district_changed"):
				GameEventBus.instance.emit_signal(
					&"district_changed",
					next_district.zone_id,
					next_district.zone_type,
					target_infection_blend,
					next_district.display_name
				)

	_step_atmosphere_blend(delta)


func _step_atmosphere_blend(delta: float) -> void:
	if delta >= 0.99:
		infection_blend = target_infection_blend
	else:
		var weight: float = 1.0 - exp(-blend_lerp_speed * maxf(delta, 0.0))
		infection_blend = lerpf(infection_blend, target_infection_blend, weight)
	_apply_atmosphere_visuals()


func _apply_atmosphere_visuals() -> void:
	if _sky_shader_mat != null:
		_sky_shader_mat.set_shader_parameter("infection_blend", infection_blend)

	if _world_env != null and _world_env.environment != null:
		var green_fog := Color(0.66, 0.72, 0.78, 1.0)
		var yellow_fog := Color(0.65, 0.67, 0.66, 1.0)
		var red_fog := Color(0.64, 0.56, 0.42, 1.0)
		var fog_col: Color
		if infection_blend <= 0.5:
			fog_col = green_fog.lerp(yellow_fog, infection_blend * 2.0)
		else:
			fog_col = yellow_fog.lerp(red_fog, (infection_blend - 0.5) * 2.0)
		_world_env.environment.fog_light_color = fog_col

	if _floor_mesh != null and _floor_mesh.material_override is ShaderMaterial:
		var road_mat: ShaderMaterial = _floor_mesh.material_override as ShaderMaterial
		road_mat.set_shader_parameter("infection_blend", infection_blend)


func _compute_spatial_infection_blend(world_pos: Vector3) -> float:
	# Smooth N-S corridor gradient across z in [+120 (Green), 0 (Yellow), -120 (Red)],
	# modulated by each district's live dynamic infection level (drops when Hives fall).
	var green_inf: float = get_infection_level(&"green_midtown")
	var yellow_inf: float = get_infection_level(&"yellow_quarantine")
	var red_inf: float = get_infection_level(&"red_infected_core")
	var z: float = world_pos.z
	if z >= 0.0:
		var t_south: float = clampf(z / 80.0, 0.0, 1.0)
		return clampf(lerpf(yellow_inf, green_inf, t_south), 0.0, 1.0)
	var t_north: float = clampf(-z / 80.0, 0.0, 1.0)
	return clampf(lerpf(yellow_inf, red_inf, t_north), 0.0, 1.0)


func get_district_at(world_pos: Vector3) -> DistrictConfig:
	var pt := Vector2(world_pos.x, world_pos.z)
	for cfg: DistrictConfig in districts:
		if cfg != null and cfg.bounds.has_point(pt):
			return cfg
	# Fallback to nearest district center if outside nominal Rect2 bounds.
	var best: DistrictConfig = null
	var best_dist_sq: float = INF
	for cfg: DistrictConfig in districts:
		if cfg == null:
			continue
		var center: Vector2 = cfg.bounds.get_center()
		var d_sq: float = pt.distance_squared_to(center)
		if d_sq < best_dist_sq:
			best_dist_sq = d_sq
			best = cfg
	return best


func get_district_by_id(zone_id: StringName) -> DistrictConfig:
	if _district_by_id.has(zone_id):
		return _district_by_id[zone_id] as DistrictConfig
	return null


func get_infection_level(zone_id: StringName) -> float:
	if _dynamic_infection.has(zone_id):
		return clampf(float(_dynamic_infection[zone_id]), 0.0, 1.0)
	if BlacklightGameState.instance != null and BlacklightGameState.instance.district_infection.has(zone_id):
		return clampf(float(BlacklightGameState.instance.district_infection[zone_id]), 0.0, 1.0)
	var cfg: DistrictConfig = get_district_by_id(zone_id)
	return clampf(cfg.initial_infection, 0.0, 1.0) if cfg != null else 0.35


func set_infection_level(zone_id: StringName, value: float) -> void:
	var clamped: float = clampf(value, 0.0, 1.0)
	_dynamic_infection[zone_id] = clamped
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.district_infection[zone_id] = clamped


func get_active_faction_weights() -> Dictionary:
	if current_district != null and not current_district.faction_weights.is_empty():
		return current_district.faction_weights.duplicate()
	return {
		&"civilian": 0.45,
		&"blackwatch": 0.35,
		&"infected": 0.20,
	}


func get_zone_summary() -> Dictionary:
	return {
		"zone_id": current_zone_id,
		"zone_type": current_district.zone_type if current_district != null else &"yellow_quarantine",
		"display_name": current_district.display_name if current_district != null else "Yellow Quarantine",
		"infection_blend": infection_blend,
		"district_infection": _dynamic_infection.duplicate(),
	}
