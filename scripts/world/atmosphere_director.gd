class_name AtmosphereDirector
extends Node

## AAA Prototype (2009) Lighting, Rendering, Volumetric Atmosphere & Post-Process Director (Round 2).
## Cleanly upgrades and harmonizes:
##   - WorldEnvironment (ACES Filmic, tight crevice/contact SSAO, SSIL, cool-slate overcast depth fog
##     pushing horizon haze past 88m so mid-ground buildings & bridge stay crisp, Red-Zone olive haze
##     reserved strictly for infection > 0.65)
##   - DirectionalLight3D (sole shadow caster, crisp 4-split PSSM shadows, shadow_opacity=0.84)
##   - Full-screen gritty 2009 Prototype filmic post-process CanvasLayer (layer = 1, below HUD layer = 5)
##   - Viral & Thermal Vision Mode post-grade + entity silhouette overlays
##   - Subtle organic firelight flicker & Comfort-Mode attenuation for BurningWreckSmoke plumes
## Zero ObjectDB/RID leaks (no static const Shader preload, clean teardown in _exit_tree()), >= 60 FPS on M1 Pro.

const CINEMATIC_GRADE_SHADER_PATH: String = "res://shaders/cinematic_grade.gdshader"
const VISION_HIGHLIGHT_SHADER_PATH: String = "res://shaders/vision_highlight.gdshader"
const VISION_REFRESH_INTERVAL: float = 0.25
const VISION_OVERLAY_RENDER_PRIORITY: int = 8
const THERMAL_COLD_STRUCTURE_GROUPS: Array[StringName] = [
	&"military_base",
	&"viral_detector",
	&"military_structure",
	&"cold_structure",
	&"static_structure",
]

@export_group("Scene Bindings")
@export var world_environment_path: NodePath = NodePath("../WorldEnvironment")
@export var sun_light_path: NodePath = NodePath("../DirectionalLight3D")
@export var district_manager_path: NodePath = NodePath("../WorldSystems/DistrictManager")

@export_group("Lighting & Shadows")
@export var sun_rotation_degrees: Vector3 = Vector3(-40.0, 162.0, 0.0)
@export var sun_color_green: Color = Color(0.99, 0.97, 0.93, 1.0)
@export var sun_color_yellow: Color = Color(0.98, 0.93, 0.85, 1.0)
@export var sun_color_red: Color = Color(0.96, 0.82, 0.60, 1.0)
@export var sun_energy_green: float = 1.85
@export var sun_energy_red: float = 1.72
@export var shadow_opacity: float = 0.84
@export var shadow_max_distance: float = 152.0
@export var shadow_bias: float = 0.025
@export var shadow_normal_bias: float = 0.55
@export var shadow_blur: float = 0.65

@export_group("Rendering Quality (Metal 4.0 / M1 Pro)")
@export var enable_ssao: bool = true
@export var ssao_radius: float = 0.72
@export var ssao_intensity: float = 1.75
@export var ssao_power: float = 1.45
@export var ssao_detail: float = 0.85
@export var enable_ssil: bool = true
@export var ssil_radius: float = 2.8
@export var ssil_intensity: float = 0.34
@export var enable_volumetric_fog: bool = true
@export var volumetric_fog_density_green: float = 0.0011
@export var volumetric_fog_density_red: float = 0.0024
@export var volumetric_fog_length: float = 170.0
@export var volumetric_fog_anisotropy: float = 0.48
@export var volumetric_fog_sky_affect: float = 0.02

@export_group("Depth Fog & Tonemapping")
@export var fog_depth_begin: float = 88.0
@export var fog_depth_end: float = 360.0
@export var fog_sky_affect: float = 0.02
@export var fog_color_green: Color = Color(0.54, 0.58, 0.63, 1.0)
@export var fog_color_yellow: Color = Color(0.55, 0.58, 0.61, 1.0)
@export var fog_color_red: Color = Color(0.64, 0.54, 0.40, 1.0)
@export var tonemap_exposure_green: float = 1.04
@export var tonemap_exposure_red: float = 1.00
@export var ambient_energy_green: float = 0.56
@export var ambient_energy_red: float = 0.48

@export_group("Filmic Post-Process Grade")
@export var enable_post_grade: bool = true
@export var grade_canvas_layer: int = 1
@export var contrast_strength: float = 0.13
@export var shadow_crush: float = 0.0015
@export var sharpen_strength: float = 0.13
@export var saturation_scale: float = 0.86
@export var vignette_strength: float = 0.22
@export var grain_strength: float = 0.015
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
var _active_vision_mode: StringName = &"normal"
var _vision_refresh_accum: float = 0.0
var _vision_highlight_shader: Shader = null
var _vision_materials: Dictionary = {}
var _tracked_overlay_meshes: Dictionary = {}


func _ready() -> void:
	process_priority = 10
	_resolve_scene_nodes()
	_configure_sun_light()
	_configure_world_environment()
	if BlacklightGameState.instance != null:
		_active_vision_mode = _normalize_vision_mode(BlacklightGameState.instance.active_vision_mode)
	_setup_post_process_layer()
	_connect_events()
	_apply_vision_mode(_active_vision_mode)
	_sync_atmosphere(true)


func _exit_tree() -> void:
	_disconnect_events()
	_clear_all_vision_overlays()
	for key_v: Variant in _vision_materials.keys():
		var mat: ShaderMaterial = _vision_materials[key_v] as ShaderMaterial
		if mat != null:
			mat.shader = null
	_vision_materials.clear()
	_vision_highlight_shader = null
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
	if GameEventBus.instance != null:
		if not GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
			GameEventBus.instance.comfort_mode_toggled.connect(_on_comfort_mode_toggled)
		if not GameEventBus.instance.vision_mode_changed.is_connected(_on_vision_mode_changed):
			GameEventBus.instance.vision_mode_changed.connect(_on_vision_mode_changed)


func _disconnect_events() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
			GameEventBus.instance.comfort_mode_toggled.disconnect(_on_comfort_mode_toggled)
		if GameEventBus.instance.vision_mode_changed.is_connected(_on_vision_mode_changed):
			GameEventBus.instance.vision_mode_changed.disconnect(_on_vision_mode_changed)


func _on_comfort_mode_toggled(enabled: bool) -> void:
	_comfort_scale = comfort_attenuation if enabled else 1.0
	if _grade_mat != null:
		_grade_mat.set_shader_parameter("comfort_scale", _comfort_scale)
	for key_v: Variant in _vision_materials.keys():
		var mat: ShaderMaterial = _vision_materials[key_v] as ShaderMaterial
		if mat != null:
			mat.set_shader_parameter("comfort_scale", _comfort_scale)


func _on_vision_mode_changed(vision_id: StringName) -> void:
	_apply_vision_mode(vision_id)


func _configure_sun_light() -> void:
	if _sun_light == null:
		return
	_sun_light.rotation_degrees = sun_rotation_degrees
	_sun_light.shadow_enabled = true
	_sun_light.shadow_opacity = shadow_opacity
	_sun_light.shadow_bias = shadow_bias
	_sun_light.shadow_normal_bias = shadow_normal_bias
	_sun_light.shadow_blur = shadow_blur
	_sun_light.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	_sun_light.directional_shadow_blend_splits = true
	_sun_light.directional_shadow_max_distance = shadow_max_distance
	_sun_light.directional_shadow_split_1 = 0.07
	_sun_light.directional_shadow_split_2 = 0.21
	_sun_light.directional_shadow_split_3 = 0.50


func _configure_world_environment() -> void:
	if _world_env == null or _world_env.environment == null:
		return
	var env: Environment = _world_env.environment

	# ACES Filmic tonemapping + balanced sky-IBL shadow fill
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.tonemap_white = 5.5
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 0.70

	# Tight crevice & contact-grounding SSAO (wheels, boots, curbs, wall bases)
	env.ssao_enabled = enable_ssao
	env.ssao_radius = ssao_radius
	env.ssao_intensity = ssao_intensity
	env.ssao_power = ssao_power
	env.ssao_detail = ssao_detail
	env.ssao_horizon = 0.06
	env.ssao_light_affect = 0.12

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

	# Depth haze pushed past 88m so mid-ground architecture & bridge stay crisp and sculptural
	env.fog_enabled = true
	env.fog_mode = Environment.FOG_MODE_DEPTH
	env.fog_depth_begin = fog_depth_begin
	env.fog_depth_end = fog_depth_end
	env.fog_depth_curve = 1.15
	env.fog_sky_affect = fog_sky_affect
	env.fog_aerial_perspective = 0.22

	# Restrained volumetric Manhattan canyon atmosphere (cool slate in Green/Yellow, amber only in deep Red)
	env.volumetric_fog_enabled = enable_volumetric_fog
	env.volumetric_fog_length = volumetric_fog_length
	env.volumetric_fog_detail_spread = 2.6
	env.volumetric_fog_anisotropy = volumetric_fog_anisotropy
	env.volumetric_fog_ambient_inject = 0.18
	env.volumetric_fog_sky_affect = volumetric_fog_sky_affect
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.volumetric_fog_temporal_reprojection_amount = 0.88

	# Clean balanced adjustments (no stacked shadow crushing!)
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.00
	env.adjustment_contrast = 1.03
	env.adjustment_saturation = 0.92


func _setup_post_process_layer() -> void:
	if not enable_post_grade:
		return
	if not ResourceLoader.exists(CINEMATIC_GRADE_SHADER_PATH):
		return
	if _grade_mat == null:
		var grade_shader: Shader = ResourceLoader.load(CINEMATIC_GRADE_SHADER_PATH) as Shader
		if grade_shader == null:
			return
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
	_grade_mat.set_shader_parameter("vision_mode", _vision_mode_to_int(_active_vision_mode))

	if DisplayServer.get_name() == "headless":
		return
	if _grade_layer != null and is_instance_valid(_grade_layer):
		return

	_grade_layer = CanvasLayer.new()
	_grade_layer.name = "CinematicGradeLayer"
	_grade_layer.layer = grade_canvas_layer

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
	if _active_vision_mode != &"normal":
		_vision_refresh_accum += dt
		if _vision_refresh_accum >= VISION_REFRESH_INTERVAL:
			_vision_refresh_accum = 0.0
			_refresh_vision_overlays()


func _sync_atmosphere(_force: bool) -> void:
	var inf: float = _get_infection_blend()
	_current_blend = inf
	var red_haze_t: float = clampf((inf - 0.65) / 0.35, 0.0, 1.0)
	var cool_t: float = clampf(inf / 0.65, 0.0, 1.0)

	var sun_col: Color
	if inf <= 0.65:
		sun_col = sun_color_green.lerp(sun_color_yellow, cool_t)
	else:
		sun_col = sun_color_yellow.lerp(sun_color_red, red_haze_t)

	var fog_col: Color
	if inf <= 0.65:
		fog_col = fog_color_green.lerp(fog_color_yellow, cool_t)
	else:
		fog_col = fog_color_yellow.lerp(fog_color_red, red_haze_t)

	if _sun_light != null and is_instance_valid(_sun_light):
		_sun_light.light_color = sun_col
		_sun_light.light_energy = lerpf(sun_energy_green, sun_energy_red, inf)

	if _world_env != null and is_instance_valid(_world_env) and _world_env.environment != null:
		var env: Environment = _world_env.environment
		env.ambient_light_energy = lerpf(ambient_energy_green, ambient_energy_red, inf)
		env.ambient_light_color = Color(0.62, 0.68, 0.75, 1.0).lerp(Color(0.64, 0.58, 0.46, 1.0), red_haze_t)
		env.tonemap_exposure = lerpf(tonemap_exposure_green, tonemap_exposure_red, inf)
		env.fog_light_color = fog_col
		env.fog_light_energy = lerpf(0.86, 0.84, red_haze_t)

		if env.volumetric_fog_enabled:
			env.volumetric_fog_density = lerpf(volumetric_fog_density_green, volumetric_fog_density_red, red_haze_t)
			env.volumetric_fog_albedo = Color(0.54, 0.58, 0.63, 1.0).lerp(Color(0.64, 0.54, 0.40, 1.0), red_haze_t)
			env.volumetric_fog_emission = Color(0.06, 0.07, 0.09, 1.0).lerp(Color(0.12, 0.09, 0.05, 1.0), red_haze_t)
			env.volumetric_fog_emission_energy = lerpf(0.04, 0.07, red_haze_t)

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


func _normalize_vision_mode(vision_id: StringName) -> StringName:
	if vision_id == &"infected" or vision_id == &"thermal":
		return vision_id
	return &"normal"


func _vision_mode_to_int(vision_id: StringName) -> int:
	if vision_id == &"infected":
		return 1
	if vision_id == &"thermal":
		return 2
	return 0


func _apply_vision_mode(vision_id: StringName) -> void:
	_active_vision_mode = _normalize_vision_mode(vision_id)
	_vision_refresh_accum = 0.0
	if _grade_mat != null:
		_grade_mat.set_shader_parameter("vision_mode", _vision_mode_to_int(_active_vision_mode))
	if _active_vision_mode == &"normal":
		_clear_all_vision_overlays()
	else:
		_refresh_vision_overlays()


func _get_or_create_vision_material(
	preset_key: StringName,
	highlight_color: Color,
	intensity: float,
	pulse_speed: float,
	smoke_pierce_rim: float = 0.72
) -> ShaderMaterial:
	if _vision_materials.has(preset_key):
		var cached: ShaderMaterial = _vision_materials[preset_key] as ShaderMaterial
		if cached != null:
			cached.set_shader_parameter("comfort_scale", _comfort_scale)
			return cached

	if _vision_highlight_shader == null:
		if not ResourceLoader.exists(VISION_HIGHLIGHT_SHADER_PATH):
			return null
		_vision_highlight_shader = ResourceLoader.load(VISION_HIGHLIGHT_SHADER_PATH) as Shader
		if _vision_highlight_shader == null:
			return null

	var mat := ShaderMaterial.new()
	mat.shader = _vision_highlight_shader
	mat.render_priority = VISION_OVERLAY_RENDER_PRIORITY
	mat.set_shader_parameter("highlight_color", highlight_color)
	mat.set_shader_parameter("intensity", intensity)
	mat.set_shader_parameter("pulse_speed", pulse_speed)
	mat.set_shader_parameter("comfort_scale", _comfort_scale)
	mat.set_shader_parameter("smoke_pierce_rim", smoke_pierce_rim)
	mat.set_shader_parameter("silhouette_clarity", 0.45)
	_vision_materials[preset_key] = mat
	return mat


func _get_vision_tiers_for_mode(vision_mode: StringName) -> Array[Dictionary]:
	var tiers: Array[Dictionary] = []
	if vision_mode == &"infected":
		var player_mat: ShaderMaterial = _get_or_create_vision_material(
			&"inf_player", Color(0.85, 0.45, 0.14), 0.85, 0.8, 0.60
		)
		var infected_mat: ShaderMaterial = _get_or_create_vision_material(
			&"inf_infected", Color(1.28, 0.24, 0.08), 1.22, 3.2, 0.78
		)
		tiers.append({"groups": [&"player", &"faction_player"], "mat": player_mat})
		tiers.append({"groups": [&"faction_infected", &"hive", &"viral_carrier"], "mat": infected_mat})
	elif vision_mode == &"thermal":
		# Strict ART_BIBLE thermal whitelist: ONLY living entities & hot vehicle bodies/engines.
		# Cold static structures (watchtowers, concrete barriers, viral detector gates, buildings) are strictly excluded!
		var player_mat: ShaderMaterial = _get_or_create_vision_material(
			&"thm_player", Color(1.05, 0.62, 0.22), 1.00, 1.0, 0.85
		)
		var infected_mat: ShaderMaterial = _get_or_create_vision_material(
			&"thm_infected", Color(1.20, 0.28, 0.10), 1.15, 2.0, 0.85
		)
		var aegis_mat: ShaderMaterial = _get_or_create_vision_material(
			&"thm_aegis", Color(1.35, 0.68, 0.14), 1.22, 1.6, 0.92
		)
		var vehicle_mat: ShaderMaterial = _get_or_create_vision_material(
			&"thm_vehicle", Color(1.28, 0.58, 0.14), 1.15, 1.4, 0.88
		)
		var civilian_mat: ShaderMaterial = _get_or_create_vision_material(
			&"thm_civilian", Color(0.90, 0.48, 0.18), 0.90, 1.0, 0.80
		)
		tiers.append({"groups": [&"player", &"faction_player"], "mat": player_mat})
		tiers.append({"groups": [&"faction_infected", &"hive"], "mat": infected_mat})
		tiers.append({"groups": [&"faction_aegis"], "mat": aegis_mat})
		tiers.append({"groups": [&"vehicle", &"thermal_hot_body"], "mat": vehicle_mat})
		tiers.append({"groups": [&"faction_civilian"], "mat": civilian_mat})
	return tiers


func _is_cold_static_structure(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if node is MilitaryBase or node is ViralDetector:
		return true
	for grp: StringName in THERMAL_COLD_STRUCTURE_GROUPS:
		if node.is_in_group(grp):
			return true
	return false


func _refresh_vision_overlays() -> void:
	if _active_vision_mode == &"normal":
		_clear_all_vision_overlays()
		return
	var tree: SceneTree = get_tree()
	if tree == null:
		return

	var exclude_cold_structures: bool = _active_vision_mode == &"thermal"
	var desired_meshes: Dictionary = {}
	var desired_mats: Dictionary = {}
	var tiers: Array[Dictionary] = _get_vision_tiers_for_mode(_active_vision_mode)

	for tier: Dictionary in tiers:
		var mat: ShaderMaterial = tier.get("mat", null) as ShaderMaterial
		if mat == null:
			continue
		var groups_v: Variant = tier.get("groups", [])
		if not (groups_v is Array):
			continue
		var groups: Array = groups_v as Array
		for grp_v: Variant in groups:
			var grp_name: StringName = grp_v as StringName
			var nodes: Array[Node] = tree.get_nodes_in_group(grp_name)
			for entity_node: Node in nodes:
				if exclude_cold_structures and _is_cold_static_structure(entity_node):
					continue
				var meshes: Array[MeshInstance3D] = []
				_collect_eligible_meshes(entity_node, meshes, exclude_cold_structures)
				for mesh_node: MeshInstance3D in meshes:
					var mesh_id: int = mesh_node.get_instance_id()
					if not desired_meshes.has(mesh_id):
						desired_meshes[mesh_id] = mesh_node
						desired_mats[mesh_id] = mat

	for old_id_v: Variant in _tracked_overlay_meshes.keys():
		var raw_old: Variant = _tracked_overlay_meshes[old_id_v]
		if not is_instance_valid(raw_old) or not (raw_old is MeshInstance3D):
			continue
		if not desired_meshes.has(old_id_v):
			(raw_old as MeshInstance3D).material_overlay = null

	_tracked_overlay_meshes.clear()
	for id_v: Variant in desired_meshes.keys():
		var raw_mesh: Variant = desired_meshes[id_v]
		var mat: ShaderMaterial = desired_mats[id_v] as ShaderMaterial
		if is_instance_valid(raw_mesh) and raw_mesh is MeshInstance3D and mat != null:
			var mesh_node: MeshInstance3D = raw_mesh as MeshInstance3D
			if mesh_node.material_overlay != mat:
				mesh_node.material_overlay = mat
			_tracked_overlay_meshes[id_v] = mesh_node


func _collect_eligible_meshes(root: Node, out_meshes: Array[MeshInstance3D], exclude_cold_structures: bool = false) -> void:
	if root == null or not is_instance_valid(root):
		return
	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var current: Node = stack.pop_back()
		if current == null or not is_instance_valid(current):
			continue
		if current is BiomassTrail or current is GPUParticles3D or current is Decal or current is ContactShadow3D:
			continue
		if exclude_cold_structures and _is_cold_static_structure(current):
			continue
		if current is MeshInstance3D:
			out_meshes.append(current as MeshInstance3D)
		var children: Array[Node] = current.get_children()
		for i: int in range(children.size()):
			stack.append(children[i])


func _clear_all_vision_overlays() -> void:
	for id_v: Variant in _tracked_overlay_meshes.keys():
		var raw: Variant = _tracked_overlay_meshes[id_v]
		if is_instance_valid(raw) and raw is MeshInstance3D:
			(raw as MeshInstance3D).material_overlay = null
	_tracked_overlay_meshes.clear()
