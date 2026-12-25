class_name AtmosphereDirector
extends Node

## AAA Prototype (2009) Lighting, Rendering, Volumetric Atmosphere & Post-Process Director (Round 2).
## Cleanly upgrades and harmonizes:
##   - WorldEnvironment (ACES Filmic, balanced SSAO/SSIL, subtle Volumetric Fog, Horizon Depth Fog,
##     sky_affect <= 0.02 so brooding storm clouds stay razor-crisp, lifted daylight ambient for
##     clear figure-ground separation with ZERO crushed black cutouts!)
##   - DirectionalLight3D (raking Manhattan sunlight, 4-split PSSM shadows, shadow_opacity=0.70)
##   - Full-screen gritty 2009 Prototype filmic post-process CanvasLayer (layer = 1, below HUD layer = 5)
##   - Subtle organic firelight flicker & Comfort-Mode attenuation for BurningWreckSmoke plumes
## Zero ObjectDB/RID leaks (no static const Shader preload, clean teardown in _exit_tree()), >= 60 FPS on M1 Pro.

const CINEMATIC_GRADE_SHADER_PATH: String = "res://shaders/cinematic_grade.gdshader"

@export_group("Scene Bindings")
@export var world_environment_path: NodePath = NodePath("../WorldEnvironment")
@export var sun_light_path: NodePath = NodePath("../DirectionalLight3D")
@export var district_manager_path: NodePath = NodePath("../WorldSystems/DistrictManager")

@export_group("Lighting & Shadows")
@export var sun_rotation_degrees: Vector3 = Vector3(-33.0, 156.0, 0.0)
@export var sun_color_green: Color = Color(1.0, 0.96, 0.89, 1.0)
@export var sun_color_yellow: Color = Color(0.99, 0.91, 0.77, 1.0)
@export var sun_color_red: Color = Color(0.96, 0.81, 0.58, 1.0)
@export var sun_energy_green: float = 1.92
@export var sun_energy_red: float = 1.76
@export var shadow_opacity: float = 0.70
@export var shadow_max_distance: float = 175.0

@export_group("Rendering Quality (Metal 4.0 / M1 Pro)")
@export var enable_ssao: bool = true
@export var ssao_radius: float = 1.65
@export var ssao_intensity: float = 1.35
@export var ssao_power: float = 1.25
@export var enable_ssil: bool = true
@export var ssil_radius: float = 3.0
@export var ssil_intensity: float = 0.38
@export var enable_volumetric_fog: bool = true
@export var volumetric_fog_density_green: float = 0.0018
@export var volumetric_fog_density_red: float = 0.0034
@export var volumetric_fog_length: float = 155.0
@export var volumetric_fog_anisotropy: float = 0.52
@export var volumetric_fog_sky_affect: float = 0.02

@export_group("Depth Fog & Tonemapping")
@export var fog_depth_begin: float = 52.0
@export var fog_depth_end: float = 310.0
@export var fog_sky_affect: float = 0.02
@export var fog_color_green: Color = Color(0.58, 0.63, 0.68, 1.0)
@export var fog_color_yellow: Color = Color(0.62, 0.61, 0.55, 1.0)
@export var fog_color_red: Color = Color(0.66, 0.55, 0.36, 1.0)
@export var tonemap_exposure_green: float = 1.10
@export var tonemap_exposure_red: float = 1.06
@export var ambient_energy_green: float = 0.78
@export var ambient_energy_red: float = 0.70

@export_group("Filmic Post-Process Grade")
@export var enable_post_grade: bool = true
@export var grade_canvas_layer: int = 1
@export var contrast_strength: float = 0.10
@export var shadow_crush: float = 0.003
@export var sharpen_strength: float = 0.10
@export var saturation_scale: float = 0.90
@export var vignette_strength: float = 0.20
@export var grain_strength: float = 0.014
@export var comfort_attenuation: float = 0.30

var _world_env: WorldEnvironment = null
var _sun_light: DirectionalLight3D = null
var _district_mgr: DistrictManager = null
var _grade_layer: CanvasLayer = null
var _grade_rect: ColorRect = null
var _grade_mat: ShaderMaterial = null
var _comfort_scale: float = 1.0
var _time_accum: float = 0.0
var _current_blend: float = -1.0


func _ready() -> void:
	process_priority = 10
	_resolve_scene_nodes()
	_configure_sun_light()
	_configure_world_environment()
	_setup_post_process_layer()
	_connect_events()
	_sync_atmosphere(true)


func _exit_tree() -> void:
	_disconnect_events()
	if _grade_rect != null and is_instance_valid(_grade_rect):
		_grade_rect.material = null
	if _grade_mat != null:
		_grade_mat.shader = null
		_grade_mat = null
	_grade_rect = null
	_grade_layer = null


func _resolve_scene_nodes() -> void:
	_world_env = get_node_or_null(world_environment_path) as WorldEnvironment
	_sun_light = get_node_or_null(sun_light_path) as DirectionalLight3D
	_district_mgr = get_node_or_null(district_manager_path) as DistrictManager

	var scene_root: Node = get_parent()
	if scene_root != null:
		if _world_env == null:
			_world_env = scene_root.get_node_or_null("WorldEnvironment") as WorldEnvironment
		if _sun_light == null:
			_sun_light = scene_root.get_node_or_null("DirectionalLight3D") as DirectionalLight3D
		if _district_mgr == null:
			_district_mgr = scene_root.get_node_or_null("WorldSystems/DistrictManager") as DistrictManager
	if _district_mgr == null and DistrictManager.instance != null:
		_district_mgr = DistrictManager.instance


func _connect_events() -> void:
	if GameEventBus.instance != null and not GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		GameEventBus.instance.comfort_mode_toggled.connect(_on_comfort_mode_toggled)


func _disconnect_events() -> void:
	if GameEventBus.instance != null and GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		GameEventBus.instance.comfort_mode_toggled.disconnect(_on_comfort_mode_toggled)


func _on_comfort_mode_toggled(enabled: bool) -> void:
	_comfort_scale = comfort_attenuation if enabled else 1.0
	if _grade_mat != null:
		_grade_mat.set_shader_parameter("comfort_scale", _comfort_scale)


func _configure_sun_light() -> void:
	if _sun_light == null:
		return
	_sun_light.rotation_degrees = sun_rotation_degrees
	_sun_light.shadow_enabled = true
	_sun_light.shadow_opacity = shadow_opacity
	_sun_light.shadow_bias = 0.04
	_sun_light.shadow_normal_bias = 1.65
	_sun_light.shadow_blur = 1.15
	_sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun_light.directional_shadow_blend_splits = true
	_sun_light.directional_shadow_max_distance = shadow_max_distance
	_sun_light.directional_shadow_split_1 = 0.09
	_sun_light.directional_shadow_split_2 = 0.24
	_sun_light.directional_shadow_split_3 = 0.54


func _configure_world_environment() -> void:
	if _world_env == null or _world_env.environment == null:
		return
	var env: Environment = _world_env.environment

	# ACES Filmic tonemapping + natural overcast sky-IBL shadow fill (ZERO crushed blacks!)
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_white = 5.5
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.78

	# Clean grounded contact SSAO (wheels, boots, curbs, crevices — never turning actors black)
	env.ssao_enabled = enable_ssao
	env.ssao_radius = ssao_radius
	env.ssao_intensity = ssao_intensity
	env.ssao_power = ssao_power
	env.ssao_detail = 0.50
	env.ssao_horizon = 0.08
	env.ssao_light_affect = 0.14

	# Subtle urban bounce SSIL
	env.ssil_enabled = enable_ssil
	env.ssil_radius = ssil_radius
	env.ssil_intensity = ssil_intensity
	env.ssil_sharpness = 0.96

	# Subtle HDR Glow (ignites explosion fireballs & embers; strictly 0.0 glow on idle hero)
	env.glow_enabled = true
	env.glow_normalized = true
	env.glow_intensity = 0.24
	env.glow_strength = 0.68
	env.glow_bloom = 0.028
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SOFTLIGHT
	env.glow_hdr_threshold = 1.35
	env.glow_hdr_scale = 1.8

	# Depth haze dissolving distant skyline while keeping sky_affect <= 0.02 so storm clouds stay crisp!
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_begin = fog_depth_begin
	env.fog_depth_end = fog_depth_end
	env.fog_depth_curve = 1.15
	env.fog_sky_affect = fog_sky_affect
	env.fog_aerial_perspective = 0.18

	# Restrained volumetric Manhattan canyon atmosphere (zero yellow-soup sky erasure!)
	env.volumetric_fog_enabled = enable_volumetric_fog
	env.volumetric_fog_length = volumetric_fog_length
	env.volumetric_fog_detail_spread = 2.6
	env.volumetric_fog_anisotropy = volumetric_fog_anisotropy
	env.volumetric_fog_ambient_inject = 0.22
	env.volumetric_fog_sky_affect = volumetric_fog_sky_affect
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.volumetric_fog_temporal_reprojection_amount = 0.88

	# Clean balanced adjustments (no stacked shadow crushing!)
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.01
	env.adjustment_contrast = 1.02
	env.adjustment_saturation = 0.94


func _setup_post_process_layer() -> void:
	if not enable_post_grade or DisplayServer.get_name() == "headless":
		return
	if _grade_layer != null and is_instance_valid(_grade_layer):
		return
	if not ResourceLoader.exists(CINEMATIC_GRADE_SHADER_PATH):
		return
	var grade_shader: Shader = ResourceLoader.load(CINEMATIC_GRADE_SHADER_PATH) as Shader
	if grade_shader == null:
		return

	_grade_layer = CanvasLayer.new()
	_grade_layer.name = "CinematicGradeLayer"
	_grade_layer.layer = grade_canvas_layer

	_grade_mat = ShaderMaterial.new()
	_grade_mat.shader = grade_shader
	_grade_mat.set_shader_parameter("infection_blend", _get_infection_blend())
	_grade_mat.set_shader_parameter("comfort_scale", _comfort_scale)
	_grade_mat.set_shader_parameter("contrast_strength", contrast_strength)
	_grade_mat.set_shader_parameter("shadow_crush", shadow_crush)
	_grade_mat.set_shader_parameter("sharpen_strength", sharpen_strength)
	_grade_mat.set_shader_parameter("saturation_scale", saturation_scale)
	_grade_mat.set_shader_parameter("vignette_strength", vignette_strength)
	_grade_mat.set_shader_parameter("grain_strength", grain_strength)

	_grade_rect = ColorRect.new()
	_grade_rect.name = "CinematicGradeRect"
	_grade_rect.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_grade_rect.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grade_rect.color = Color.WHITE
	_grade_rect.material = _grade_mat

	_grade_layer.add_child(_grade_rect)
	add_child(_grade_layer)


func _get_infection_blend() -> float:
	if _district_mgr != null and is_instance_valid(_district_mgr):
		return clampf(_district_mgr.infection_blend, 0.0, 1.0)
	if DistrictManager.instance != null:
		return clampf(DistrictManager.instance.infection_blend, 0.0, 1.0)
	return 0.28


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	_time_accum += dt
	_sync_atmosphere(false)
	_animate_wreck_fire_lights()


func _sync_atmosphere(_force: bool) -> void:
	var inf: float = _get_infection_blend()
	_current_blend = inf

	var sun_col: Color
	var fog_col: Color
	if inf <= 0.5:
		var t0: float = inf * 2.0
		sun_col = sun_color_green.lerp(sun_color_yellow, t0)
		fog_col = fog_color_green.lerp(fog_color_yellow, t0)
	else:
		var t1: float = (inf - 0.5) * 2.0
		sun_col = sun_color_yellow.lerp(sun_color_red, t1)
		fog_col = fog_color_yellow.lerp(fog_color_red, t1)

	if _sun_light != null and is_instance_valid(_sun_light):
		_sun_light.light_color = sun_col
		_sun_light.light_energy = lerpf(sun_energy_green, sun_energy_red, inf)

	if _world_env != null and is_instance_valid(_world_env) and _world_env.environment != null:
		var env: Environment = _world_env.environment
		env.ambient_light_energy = lerpf(ambient_energy_green, ambient_energy_red, inf)
		env.ambient_light_color = Color(0.68, 0.73, 0.78, 1.0).lerp(Color(0.68, 0.61, 0.46, 1.0), inf)
		env.tonemap_exposure = lerpf(tonemap_exposure_green, tonemap_exposure_red, inf)
		env.fog_light_color = fog_col
		env.fog_light_energy = lerpf(0.92, 0.88, inf)

		if env.volumetric_fog_enabled:
			env.volumetric_fog_density = lerpf(volumetric_fog_density_green, volumetric_fog_density_red, inf)
			env.volumetric_fog_albedo = Color(0.66, 0.70, 0.74, 1.0).lerp(Color(0.74, 0.63, 0.44, 1.0), inf)
			env.volumetric_fog_emission = Color(0.08, 0.09, 0.11, 1.0).lerp(Color(0.14, 0.11, 0.06, 1.0), inf)
			env.volumetric_fog_emission_energy = lerpf(0.06, 0.09, inf)

	if _grade_mat != null:
		_grade_mat.set_shader_parameter("infection_blend", inf)
		_grade_mat.set_shader_parameter("comfort_scale", _comfort_scale)


func _animate_wreck_fire_lights() -> void:
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	var lights: Array[Node] = tree.get_nodes_in_group(&"burning_wreck_light")
	for idx: int in range(lights.size()):
		var light_node: OmniLight3D = lights[idx] as OmniLight3D
		if light_node == null or not is_instance_valid(light_node):
			continue
		var phase: float = float(idx) * 2.17
		var flicker: float = 0.82 + 0.14 * sin(_time_accum * 7.8 + phase) + 0.08 * sin(_time_accum * 15.3 + phase * 1.9)
		var base_energy: float = float(light_node.get_meta("base_energy", 1.85))
		light_node.light_energy = base_energy * flicker * _comfort_scale
