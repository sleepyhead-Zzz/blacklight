class_name CombatVfxSpawner
extends Node3D

## Decoupled Prototype Daylight Combat, Consume, Devastator & Explosion VFX Spawner.
## Subscribes to EventBus signals, spawns non-colliding VFX scenes under scenes/vfx/,
## caches & pools ALL shared materials, gradients, quad meshes, process materials, and scenes
## (zero per-hit material/texture/mesh heap allocations after cache warm-up),
## enforces M1 Pro particle/light budgets (zero extra shadow casters, max_active_vfx cap),
## honors F4 Comfort Mode attenuation, and cleans up cleanly on _exit_tree() (zero RID leaks).

const SLASH_SCENE_PATH: String = "res://scenes/vfx/biomass_slash_vfx.tscn"
const CONSUME_SCENE_PATH: String = "res://scenes/vfx/consume_vortex_vfx.tscn"
const EXPLOSION_SCENE_PATH: String = "res://scenes/vfx/vehicle_explosion_vfx.tscn"
const DEVASTATOR_SCENE_PATH: String = "res://scenes/vfx/devastator_groundspike_vfx.tscn"
const MUZZLE_HIT_SCENE_PATH: String = "res://scenes/vfx/muzzle_hit_vfx.tscn"
const GROUNDSPIKE_GLB_PATH: String = "res://assets/remodeled/weapons/groundspike_cluster.glb"
const SPIKE_OBSIDIAN_SHADER_PATH: String = "res://shaders/groundspike_obsidian.gdshader"
const CRATER_ALBEDO_PATH: String = "res://assets/textures/custom/crater_decal_albedo.png"
const CRATER_NORMAL_PATH: String = "res://assets/textures/custom/crater_decal_normal.png"

@export var max_active_vfx: int = 24
@export var comfort_flash_scale: float = 0.3
@export var wall_dust_interval_sec: float = 0.14

var _comfort_mode_enabled: bool = false
var _current_player_state: StringName = &"IdleState"
var _player_pos: Vector3 = Vector3.ZERO
var _wall_normal: Vector3 = Vector3.ZERO
var _wall_dust_timer: float = 0.0
var _active_entries: Array[Dictionary] = []
var spawn_counts: Dictionary = {
	"slash": 0,
	"hit": 0,
	"shield_deflect": 0,
	"wall_dust": 0,
	"consume": 0,
	"devastator": 0,
	"devastator_groundspike": 0,
	"devastator_tendril_barrage": 0,
	"devastator_critical_pain": 0,
	"explosion": 0,
}

# Cached textures & scenes
var _tex_smoke: Texture2D = null
var _tex_dust: Texture2D = null
var _tex_fire: Texture2D = null
var _tex_ember: Texture2D = null
var _tex_slash: Texture2D = null
var _tex_blood: Texture2D = null
var _tex_chitin: Texture2D = null
var _tex_muzzle: Texture2D = null
var _tex_crater_albedo: Texture2D = null
var _tex_crater_normal: Texture2D = null
var _fallback_radial_tex: Texture2D = null
var _obsidian_shader: Shader = null
var _scene_cache: Dictionary = {}

# Shared resource caches & pools (zero per-hit heap allocations!)
var _shared_quad_meshes: Dictionary = {}
var _shared_sprite_materials: Dictionary = {}
var _shared_gradients: Dictionary = {}
var _shared_process_materials: Dictionary = {}
var _slash_mat_pool: Array[StandardMaterial3D] = []
var _obsidian_mat_pool: Array[ShaderMaterial] = []
var _tendril_spear_mesh: CylinderMesh = null
var _beam_core_mesh: CylinderMesh = null
var _beam_sheath_mesh: CylinderMesh = null
var _tendril_mat_pool: Array[StandardMaterial3D] = []
var _beam_core_mat_pool: Array[StandardMaterial3D] = []
var _beam_sheath_mat_pool: Array[StandardMaterial3D] = []
var _resource_alloc_count: int = 0


func _ready() -> void:
	_load_vfx_textures()
	_prewarm_resource_caches()
	_connect_events()


func _exit_tree() -> void:
	_disconnect_events()
	clear_active_vfx()
	for smat: ShaderMaterial in _obsidian_mat_pool:
		if smat != null:
			smat.shader = null
	_obsidian_mat_pool.clear()
	_slash_mat_pool.clear()
	_tendril_mat_pool.clear()
	_beam_core_mat_pool.clear()
	_beam_sheath_mat_pool.clear()
	_tendril_spear_mesh = null
	_beam_core_mesh = null
	_beam_sheath_mesh = null
	_shared_quad_meshes.clear()
	_shared_sprite_materials.clear()
	_shared_gradients.clear()
	_shared_process_materials.clear()
	_scene_cache.clear()
	_obsidian_shader = null
	_fallback_radial_tex = null


func _load_vfx_textures() -> void:
	_tex_smoke = _safe_load_tex("res://assets/textures/custom/vfx_smoke_puff.png")
	_tex_dust = _safe_load_tex("res://assets/textures/custom/vfx_dust_cloud.png")
	_tex_fire = _safe_load_tex("res://assets/textures/custom/vfx_fire_puff.png")
	_tex_ember = _safe_load_tex("res://assets/textures/custom/vfx_ember_spark.png")
	_tex_slash = _safe_load_tex("res://assets/textures/custom/vfx_slash_arc.png")
	_tex_blood = _safe_load_tex("res://assets/textures/custom/vfx_blood_mist.png")
	_tex_chitin = _safe_load_tex("res://assets/textures/custom/vfx_chitin_fleck.png")
	_tex_muzzle = _safe_load_tex("res://assets/textures/custom/vfx_muzzle_flash.png")
	_tex_crater_albedo = _safe_load_tex(CRATER_ALBEDO_PATH)
	_tex_crater_normal = _safe_load_tex(CRATER_NORMAL_PATH)
	if ResourceLoader.exists(SPIKE_OBSIDIAN_SHADER_PATH):
		_obsidian_shader = ResourceLoader.load(SPIKE_OBSIDIAN_SHADER_PATH) as Shader


func _safe_load_tex(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		return ResourceLoader.load(path) as Texture2D
	return null


func _get_soft_radial_fallback() -> Texture2D:
	if _fallback_radial_tex != null:
		return _fallback_radial_tex
	# Strictly set_color(0) & set_color(1) BEFORE add_point per GODOT_PITFALLS
	var g: Gradient = Gradient.new()
	g.set_color(0, Color(1.0, 1.0, 1.0, 0.90))
	g.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	g.add_point(0.35, Color(1.0, 1.0, 1.0, 0.38))
	var gt: GradientTexture2D = GradientTexture2D.new()
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(0.5, 0.0)
	gt.width = 64
	gt.height = 64
	_fallback_radial_tex = gt
	_resource_alloc_count += 1
	return _fallback_radial_tex


func _prewarm_resource_caches() -> void:
	# Pre-populate scene cache & core particle presets + material pools so combat hits allocate ZERO resources.
	for spath: String in [
		SLASH_SCENE_PATH,
		CONSUME_SCENE_PATH,
		EXPLOSION_SCENE_PATH,
		DEVASTATOR_SCENE_PATH,
		MUZZLE_HIT_SCENE_PATH,
		GROUNDSPIKE_GLB_PATH,
	]:
		if ResourceLoader.exists(spath):
			_scene_cache[spath] = ResourceLoader.load(spath) as PackedScene

	# Pre-allocate slash & obsidian pools up to max_active_vfx / 4
	var slash_pool_size: int = clampi(max_active_vfx, 4, 24)
	for _i: int in range(slash_pool_size):
		_slash_mat_pool.append(_create_slash_material())
	var obs_pool_size: int = 4
	for _j: int in range(obs_pool_size):
		var omat: ShaderMaterial = _create_obsidian_material()
		if omat != null:
			_obsidian_mat_pool.append(omat)
		_tendril_mat_pool.append(_create_tendril_barrage_material())
		_beam_core_mat_pool.append(_create_critical_pain_core_material())
		_beam_sheath_mat_pool.append(_create_critical_pain_sheath_material())

	# Pre-build shared Devastator Tendril Barrage & Critical Pain meshes (ART_BIBLE: obsidian + dark crimson, zero neon)
	_tendril_spear_mesh = CylinderMesh.new()
	_tendril_spear_mesh.top_radius = 0.025
	_tendril_spear_mesh.bottom_radius = 0.14
	_tendril_spear_mesh.height = 1.0
	_tendril_spear_mesh.radial_segments = 6
	_tendril_spear_mesh.rings = 1

	_beam_core_mesh = CylinderMesh.new()
	_beam_core_mesh.top_radius = 0.42
	_beam_core_mesh.bottom_radius = 0.56
	_beam_core_mesh.height = 1.0
	_beam_core_mesh.radial_segments = 10
	_beam_core_mesh.rings = 1

	_beam_sheath_mesh = CylinderMesh.new()
	_beam_sheath_mesh.top_radius = 1.05
	_beam_sheath_mesh.bottom_radius = 0.85
	_beam_sheath_mesh.height = 1.0
	_beam_sheath_mesh.radial_segments = 10
	_beam_sheath_mesh.rings = 1
	_resource_alloc_count += 3

	# Pre-build all shared particle presets
	var spark_tex: Texture2D = _tex_ember if _tex_ember != null else (_tex_muzzle if _tex_muzzle != null else _get_soft_radial_fallback())
	var dust_tex: Texture2D = _tex_dust if _tex_dust != null else _get_soft_radial_fallback()
	var biomass_tex: Texture2D = _tex_blood if _tex_blood != null else _get_soft_radial_fallback()
	var chitin_tex: Texture2D = _tex_chitin if _tex_chitin != null else biomass_tex

	_ensure_particle_preset(&"slash_flecks", _tex_chitin, 0.26, 3.2, 8.2, Color(0.28, 0.04, 0.04, 0.94), Color(0.06, 0.04, 0.04, 0.0), false, false, 0.55, Vector3(0.0, 0.78, 0.0), 82.0, Vector3(0.0, -4.5, 0.0), 0.72, 1.65)
	_ensure_particle_preset(&"hit_ballistic", spark_tex, 0.12, 4.5, 9.8, Color(1.25, 0.82, 0.36, 0.92), Color(0.55, 0.22, 0.06, 0.0), false, true, 0.12, Vector3(0.0, 0.78, 0.0), 82.0, Vector3(0.0, -14.0, 0.0), 0.55, 1.10)
	_ensure_particle_preset(&"hit_blood", _tex_blood, 0.72, 2.4, 6.4, Color(0.42, 0.04, 0.04, 0.88), Color(0.18, 0.02, 0.02, 0.0), false, false, 0.55, Vector3(0.0, 0.78, 0.0), 82.0, Vector3(0.0, -4.5, 0.0), 0.72, 1.65)
	_ensure_particle_preset(&"shield_deflect", spark_tex, 0.16, 6.2, 13.5, Color(1.50, 1.04, 0.42, 0.96), Color(0.65, 0.24, 0.04, 0.0), false, true, 0.16, Vector3(0.0, 0.78, 0.0), 82.0, Vector3(0.0, -14.0, 0.0), 0.50, 1.15)
	_ensure_particle_preset(&"wall_dust", dust_tex, 0.76, 1.2, 3.0, Color(0.56, 0.54, 0.50, 0.38), Color(0.48, 0.46, 0.44, 0.0), false, false, 0.22, Vector3(0.0, 0.65, 0.75).normalized(), 58.0, Vector3(0.0, 0.65, 0.0), 0.65, 1.25)
	_ensure_particle_preset(&"consume_swirl", _tex_chitin, 0.52, 2.2, 5.4, Color(0.32, 0.035, 0.035, 0.92), Color(0.05, 0.02, 0.02, 0.0), true, false, 1.15, Vector3(0.0, 0.78, 0.0), 82.0, Vector3(0.0, 0.5, 0.0), 0.72, 1.65)
	_ensure_particle_preset(&"consume_mist", _tex_blood, 1.25, 1.2, 3.2, Color(0.38, 0.035, 0.035, 0.78), Color(0.14, 0.025, 0.025, 0.0), false, false, 0.55, Vector3(0.0, 0.78, 0.0), 82.0, Vector3(0.0, -4.5, 0.0), 0.72, 1.65)
	_ensure_particle_preset(&"explosion_fire", _tex_fire, 3.2, 3.8, 10.2, Color(1.45, 0.92, 0.44, 0.96), Color(0.24, 0.06, 0.02, 0.0), false, true, 0.55, Vector3(0.0, 0.78, 0.0), 82.0, Vector3(0.0, 3.4, 0.0), 0.72, 1.65)
	_ensure_particle_preset(&"explosion_smoke", _tex_smoke, 4.4, 2.4, 8.0, Color(0.14, 0.135, 0.13, 0.68), Color(0.26, 0.25, 0.24, 0.0), false, false, 0.55, Vector3(0.0, 0.78, 0.0), 82.0, Vector3(0.35, 3.8, -0.25), 0.72, 1.65)
	_ensure_particle_preset(&"explosion_ember", spark_tex, 0.34, 5.5, 14.5, Color(1.4, 0.78, 0.24, 0.95), Color(0.45, 0.12, 0.02, 0.0), false, true, 0.55, Vector3(0.0, 0.78, 0.0), 82.0, Vector3(0.0, -7.5, 0.0), 0.72, 1.65)
	_ensure_particle_preset(&"devastator_dust", dust_tex, 3.4, 4.5, 11.2, Color(0.36, 0.35, 0.33, 0.40), Color(0.42, 0.41, 0.39, 0.0), false, false, 0.55, Vector3(0.0, 0.78, 0.0), 82.0, Vector3(0.0, -4.5, 0.0), 0.72, 1.65)
	_ensure_particle_preset(&"devastator_fire", _tex_fire, 4.0, 5.2, 13.0, Color(1.5, 1.05, 0.56, 0.94), Color(0.26, 0.06, 0.02, 0.0), false, true, 0.55, Vector3(0.0, 1.0, 0.0), 32.0, Vector3(0.0, 3.2, 0.0), 0.72, 1.65)
	_ensure_particle_preset(&"devastator_smoke", _tex_smoke, 4.4, 4.8, 12.2, Color(0.18, 0.175, 0.17, 0.44), Color(0.28, 0.27, 0.25, 0.0), false, false, 0.55, Vector3(0.0, 1.0, 0.0), 40.0, Vector3(0.35, 3.0, -0.25), 0.72, 1.65)
	_ensure_particle_preset(&"tendril_barrage_mist", chitin_tex, 0.85, 8.5, 18.5, Color(0.30, 0.032, 0.035, 0.90), Color(0.05, 0.018, 0.02, 0.0), false, false, 0.85, Vector3(0.0, 0.35, 0.0), 180.0, Vector3(0.0, -3.0, 0.0), 0.75, 1.80)
	_ensure_particle_preset(&"critical_pain_jet", biomass_tex, 1.15, 18.0, 32.0, Color(0.36, 0.035, 0.038, 0.90), Color(0.06, 0.018, 0.02, 0.0), false, false, 0.65, Vector3(0.0, 0.0, -1.0), 12.0, Vector3.ZERO, 0.75, 1.65)


func _create_slash_material() -> StandardMaterial3D:
	var arc_mat: StandardMaterial3D = StandardMaterial3D.new()
	arc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	arc_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	arc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	arc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	arc_mat.albedo_texture = _tex_slash
	arc_mat.albedo_color = Color(0.95, 0.88, 0.86, 0.88)
	_resource_alloc_count += 1
	return arc_mat


func _acquire_slash_material() -> StandardMaterial3D:
	if not _slash_mat_pool.is_empty():
		var mat: StandardMaterial3D = _slash_mat_pool.pop_back() as StandardMaterial3D
		if mat != null:
			mat.albedo_color = Color(0.95, 0.88, 0.86, 0.88)
			return mat
	return _create_slash_material()


func _release_slash_material(mat: StandardMaterial3D) -> void:
	if mat != null and _slash_mat_pool.size() < maxi(max_active_vfx, 8):
		_slash_mat_pool.append(mat)


func _create_obsidian_material() -> ShaderMaterial:
	if _obsidian_shader == null:
		return null
	var omat: ShaderMaterial = ShaderMaterial.new()
	omat.shader = _obsidian_shader
	omat.set_shader_parameter("erupt_progress", 0.001)
	omat.set_shader_parameter("wetness", 0.94)
	_resource_alloc_count += 1
	return omat


func _acquire_obsidian_material() -> ShaderMaterial:
	if not _obsidian_mat_pool.is_empty():
		var mat: ShaderMaterial = _obsidian_mat_pool.pop_back() as ShaderMaterial
		if mat != null:
			mat.set_shader_parameter("erupt_progress", 0.001)
			mat.set_shader_parameter("wetness", 0.94)
			return mat
	return _create_obsidian_material()


func _release_obsidian_material(mat: ShaderMaterial) -> void:
	if mat != null and _obsidian_mat_pool.size() < 8:
		_obsidian_mat_pool.append(mat)


func _create_tendril_barrage_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.albedo_color = Color(0.08, 0.022, 0.025, 0.96)
	mat.roughness = 0.24
	mat.metallic = 0.18
	mat.emission_enabled = true
	mat.emission = Color(0.28, 0.025, 0.028)
	mat.emission_energy_multiplier = 0.30
	_resource_alloc_count += 1
	return mat


func _acquire_tendril_barrage_material() -> StandardMaterial3D:
	if not _tendril_mat_pool.is_empty():
		var mat: StandardMaterial3D = _tendril_mat_pool.pop_back() as StandardMaterial3D
		if mat != null:
			mat.albedo_color = Color(0.08, 0.022, 0.025, 0.96)
			mat.emission_energy_multiplier = 0.30
			return mat
	return _create_tendril_barrage_material()


func _release_tendril_barrage_material(mat: StandardMaterial3D) -> void:
	if mat != null and _tendril_mat_pool.size() < 8:
		_tendril_mat_pool.append(mat)


func _create_critical_pain_core_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(0.32, 0.032, 0.035, 0.92)
	mat.roughness = 0.22
	mat.metallic = 0.12
	mat.emission_enabled = true
	mat.emission = Color(0.42, 0.04, 0.04)
	mat.emission_energy_multiplier = 0.34
	_resource_alloc_count += 1
	return mat


func _acquire_critical_pain_core_material() -> StandardMaterial3D:
	if not _beam_core_mat_pool.is_empty():
		var mat: StandardMaterial3D = _beam_core_mat_pool.pop_back() as StandardMaterial3D
		if mat != null:
			mat.albedo_color = Color(0.32, 0.032, 0.035, 0.92)
			mat.emission_energy_multiplier = 0.34
			return mat
	return _create_critical_pain_core_material()


func _release_critical_pain_core_material(mat: StandardMaterial3D) -> void:
	if mat != null and _beam_core_mat_pool.size() < 8:
		_beam_core_mat_pool.append(mat)


func _create_critical_pain_sheath_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	mat.albedo_color = Color(0.07, 0.02, 0.024, 0.72)
	mat.roughness = 0.28
	mat.metallic = 0.15
	mat.emission_enabled = true
	mat.emission = Color(0.24, 0.02, 0.022)
	mat.emission_energy_multiplier = 0.25
	_resource_alloc_count += 1
	return mat


func _acquire_critical_pain_sheath_material() -> StandardMaterial3D:
	if not _beam_sheath_mat_pool.is_empty():
		var mat: StandardMaterial3D = _beam_sheath_mat_pool.pop_back() as StandardMaterial3D
		if mat != null:
			mat.albedo_color = Color(0.07, 0.02, 0.024, 0.72)
			mat.emission_energy_multiplier = 0.25
			return mat
	return _create_critical_pain_sheath_material()


func _release_critical_pain_sheath_material(mat: StandardMaterial3D) -> void:
	if mat != null and _beam_sheath_mat_pool.size() < 8:
		_beam_sheath_mat_pool.append(mat)


func _ensure_particle_preset(
	preset_id: StringName,
	tex: Texture2D,
	quad_size: float,
	vel_min: float,
	vel_max: float,
	col_start: Color,
	col_end: Color,
	orbit_inward: bool,
	additive: bool,
	sphere_radius: float,
	direction: Vector3,
	spread: float,
	gravity: Vector3,
	scale_min: float,
	scale_max: float
) -> void:
	if _shared_quad_meshes.has(preset_id) and _shared_process_materials.has(preset_id):
		return

	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if additive:
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.proximity_fade_enabled = true
	mat.proximity_fade_distance = 1.4
	mat.albedo_texture = tex
	mat.albedo_color = Color.WHITE
	mat.vertex_color_use_as_albedo = true

	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(quad_size, quad_size)
	quad.material = mat

	# Strictly set_color(0) & set_color(1) BEFORE add_point per GODOT_PITFALLS
	var grad: Gradient = Gradient.new()
	grad.set_color(0, col_start)
	grad.set_color(1, col_end)
	grad.add_point(0.35, col_start.lerp(col_end, 0.25))
	var gtex: GradientTexture1D = GradientTexture1D.new()
	gtex.gradient = grad

	var proc: ParticleProcessMaterial = ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = sphere_radius
	proc.direction = direction
	proc.spread = spread
	proc.initial_velocity_min = vel_min
	proc.initial_velocity_max = vel_max
	proc.damping_min = 2.0
	proc.damping_max = 3.8
	proc.gravity = gravity
	proc.angle_min = -180.0
	proc.angle_max = 180.0
	proc.angular_velocity_min = -55.0
	proc.angular_velocity_max = 55.0
	if orbit_inward:
		proc.radial_accel_min = -14.0
		proc.radial_accel_max = -8.0
		proc.tangential_accel_min = 6.0
		proc.tangential_accel_max = 12.0
	proc.scale_min = scale_min
	proc.scale_max = scale_max
	proc.color_ramp = gtex

	_shared_sprite_materials[preset_id] = mat
	_shared_quad_meshes[preset_id] = quad
	_shared_gradients[preset_id] = gtex
	_shared_process_materials[preset_id] = proc
	_resource_alloc_count += 4


func get_cached_resource_stats() -> Dictionary:
	return {
		"alloc_count": _resource_alloc_count,
		"quad_meshes": _shared_quad_meshes.size(),
		"sprite_materials": _shared_sprite_materials.size(),
		"gradients": _shared_gradients.size(),
		"process_materials": _shared_process_materials.size(),
		"slash_pool_free": _slash_mat_pool.size(),
		"obsidian_pool_free": _obsidian_mat_pool.size(),
	}


func _connect_events() -> void:
	if GameEventBus.instance == null:
		return
	var bus: GameEventBus = GameEventBus.instance
	if not bus.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		bus.comfort_mode_toggled.connect(_on_comfort_mode_toggled)
	if not bus.attack_performed.is_connected(_on_attack_performed):
		bus.attack_performed.connect(_on_attack_performed)
	if not bus.damage_dealt.is_connected(_on_damage_dealt):
		bus.damage_dealt.connect(_on_damage_dealt)
	if not bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.connect(_on_entity_consumed)
	if not bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.connect(_on_devastator_triggered)
	if not bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.connect(_on_vehicle_destroyed)
	if not bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.connect(_on_landmark_destroyed)
	if not bus.player_state_changed.is_connected(_on_player_state_changed):
		bus.player_state_changed.connect(_on_player_state_changed)
	if not bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		bus.player_telemetry_updated.connect(_on_player_telemetry_updated)


func _disconnect_events() -> void:
	if GameEventBus.instance == null:
		return
	var bus: GameEventBus = GameEventBus.instance
	if bus.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		bus.comfort_mode_toggled.disconnect(_on_comfort_mode_toggled)
	if bus.attack_performed.is_connected(_on_attack_performed):
		bus.attack_performed.disconnect(_on_attack_performed)
	if bus.damage_dealt.is_connected(_on_damage_dealt):
		bus.damage_dealt.disconnect(_on_damage_dealt)
	if bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.disconnect(_on_entity_consumed)
	if bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.disconnect(_on_devastator_triggered)
	if bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.disconnect(_on_vehicle_destroyed)
	if bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.disconnect(_on_landmark_destroyed)
	if bus.player_state_changed.is_connected(_on_player_state_changed):
		bus.player_state_changed.disconnect(_on_player_state_changed)
	if bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		bus.player_telemetry_updated.disconnect(_on_player_telemetry_updated)


func _release_entry_pooled_resources(entry: Dictionary) -> void:
	var vtype: String = String(entry.get("type", ""))
	if vtype == "slash":
		var smat: StandardMaterial3D = entry.get("mat", null) as StandardMaterial3D
		var arc_mi: MeshInstance3D = entry.get("arc_mi", null) as MeshInstance3D
		if arc_mi != null and is_instance_valid(arc_mi):
			arc_mi.material_override = null
		_release_slash_material(smat)
	elif vtype == "devastator":
		var omat: ShaderMaterial = entry.get("obsidian_mat", null) as ShaderMaterial
		var holder: Node3D = entry.get("spike_holder", null) as Node3D
		if holder != null and is_instance_valid(holder):
			_clear_shader_recursive(holder)
		_release_obsidian_material(omat)
	elif vtype == "devastator_tendril_barrage":
		var tmat: StandardMaterial3D = entry.get("tendril_mat", null) as StandardMaterial3D
		var root_node: Node3D = entry.get("node", null) as Node3D
		if root_node != null and is_instance_valid(root_node):
			_clear_shader_recursive(root_node)
		_release_tendril_barrage_material(tmat)
	elif vtype == "devastator_critical_pain":
		var cmat: StandardMaterial3D = entry.get("core_mat", null) as StandardMaterial3D
		var smat_b: StandardMaterial3D = entry.get("sheath_mat", null) as StandardMaterial3D
		var root_node: Node3D = entry.get("node", null) as Node3D
		if root_node != null and is_instance_valid(root_node):
			_clear_shader_recursive(root_node)
		_release_critical_pain_core_material(cmat)
		_release_critical_pain_sheath_material(smat_b)


func clear_active_vfx() -> void:
	for entry: Dictionary in _active_entries:
		_release_entry_pooled_resources(entry)
		var n: Node = entry.get("node", null) as Node
		if is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			n.free()
	_active_entries.clear()


func get_active_vfx_count() -> int:
	return _active_entries.size()


func _enforce_pool_cap() -> void:
	while _active_entries.size() >= maxi(max_active_vfx, 1):
		var oldest: Dictionary = _active_entries.pop_front()
		_release_entry_pooled_resources(oldest)
		var n: Node = oldest.get("node", null) as Node
		if is_instance_valid(n):
			n.queue_free()


func _get_cached_scene(path: String) -> PackedScene:
	if _scene_cache.has(path):
		return _scene_cache[path] as PackedScene
	if not ResourceLoader.exists(path):
		return null
	var packed: PackedScene = ResourceLoader.load(path) as PackedScene
	_scene_cache[path] = packed
	return packed


func _instantiate_vfx_scene(path: String) -> Node3D:
	var packed: PackedScene = _get_cached_scene(path)
	if packed == null:
		return Node3D.new()
	var inst: Node3D = packed.instantiate() as Node3D
	return inst if inst != null else Node3D.new()


func _on_comfort_mode_toggled(enabled: bool) -> void:
	_comfort_mode_enabled = enabled


func _on_attack_performed(attacker: Node, attack_type: StringName, power_id: StringName) -> void:
	var a3d: Node3D = attacker as Node3D
	if a3d == null or not is_instance_valid(a3d):
		return
	var forward: Vector3 = -a3d.global_transform.basis.z.normalized()
	if forward.length_squared() < 0.01:
		forward = Vector3.FORWARD
	var pos: Vector3 = a3d.global_position + Vector3(0.0, 1.25, 0.0) + forward * 1.15
	spawn_biomass_slash(pos, forward, power_id, attack_type)


func _on_player_state_changed(_previous_state: StringName, current_state: StringName) -> void:
	_current_player_state = current_state
	if current_state != &"WallSprintState":
		_wall_dust_timer = 0.0


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	if telemetry.has("position") and telemetry["position"] is Vector3:
		_player_pos = telemetry["position"] as Vector3
	if telemetry.has("wall_normal") and telemetry["wall_normal"] is Vector3:
		_wall_normal = telemetry["wall_normal"] as Vector3
	if telemetry.has("state"):
		_current_player_state = StringName(str(telemetry["state"]))


func _on_damage_dealt(target: Node, damage_info: Dictionary) -> void:
	var hit_pos: Vector3 = Vector3.ZERO
	if damage_info.has("hit_position") and damage_info["hit_position"] is Vector3:
		var hp_v: Vector3 = damage_info["hit_position"] as Vector3
		if not hp_v.is_zero_approx():
			hit_pos = hp_v
	if hit_pos.is_zero_approx() and target is Node3D and is_instance_valid(target):
		hit_pos = (target as Node3D).global_position + Vector3(0.0, 1.15, 0.0)
	if bool(damage_info.get("blocked", false)):
		spawn_shield_deflect(hit_pos)
		return
	var is_ballistic: bool = String(damage_info.get("damage_type", "")).to_lower().contains("bullet")
	spawn_hit_impact(hit_pos, is_ballistic)


func _on_entity_consumed(
	consumer: Node,
	_victim_archetype: StringName,
	_disguise_id: StringName,
	_heal_amount: float,
	_was_stealth: bool,
	_web_node_id: StringName
) -> void:
	var pos: Vector3 = Vector3.ZERO
	if consumer is Node3D and is_instance_valid(consumer):
		pos = (consumer as Node3D).global_position + Vector3(0.0, 1.0, 0.0)
	spawn_consume_vortex(pos)


func _on_devastator_triggered(devastator_id: StringName, world_pos: Vector3, radius: float) -> void:
	if devastator_id == &"tendril_barrage":
		spawn_devastator_tendril_barrage(world_pos, maxf(radius, 10.0))
	elif devastator_id == &"critical_pain":
		spawn_devastator_critical_pain(world_pos, _resolve_player_forward(), maxf(radius, 12.0))
	else:
		spawn_devastator_groundspike(world_pos, maxf(radius, 8.0), devastator_id)


func _resolve_player_forward() -> Vector3:
	if is_inside_tree():
		var players: Array[Node] = get_tree().get_nodes_in_group(&"player")
		for p: Node in players:
			if p is Player and is_instance_valid(p):
				return (p as Player).get_body_forward()
			if p is Node3D and is_instance_valid(p):
				var f: Vector3 = -(p as Node3D).global_transform.basis.z
				f.y = 0.0
				if f.length_squared() > 0.001:
					return f.normalized()
	return Vector3.FORWARD


func _on_vehicle_destroyed(_vehicle: Node3D, world_pos: Vector3) -> void:
	spawn_vehicle_explosion(world_pos, 1.0)


func _on_landmark_destroyed(_landmark_id: StringName, _landmark_type: StringName, world_pos: Vector3) -> void:
	spawn_vehicle_explosion(world_pos, 1.45)


# --- Public Spawn APIs ---
func spawn_biomass_slash(world_pos: Vector3, forward_dir: Vector3, power_id: StringName, attack_type: StringName = &"light") -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(SLASH_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos
	var yaw: float = atan2(forward_dir.x, forward_dir.z)
	var is_heavy: bool = String(attack_type).to_lower().contains("heavy") or power_id == &"blade" or power_id == &"hammerfist"
	var tilt: float = deg_to_rad(-28.0 if is_heavy else 18.0)
	root.rotation = Vector3(tilt, yaw, deg_to_rad(12.0 if power_id == &"claws" else -16.0))

	var arc_mi: MeshInstance3D = root.get_node_or_null("SlashArc") as MeshInstance3D
	var arc_mat: StandardMaterial3D = _acquire_slash_material()
	if arc_mi != null:
		arc_mi.material_override = arc_mat
		var arc_scale: float = 1.85 if power_id == &"blade" else (1.55 if power_id == &"whipfist" else 1.15)
		arc_mi.scale = Vector3(arc_scale, arc_scale * 0.72, 1.0)

	var flecks: GPUParticles3D = root.get_node_or_null("ChitinFlecks") as GPUParticles3D
	if flecks != null:
		_apply_cached_particle_preset(flecks, &"slash_flecks", 20, 0.36, 0.88)

	spawn_counts["slash"] = int(spawn_counts["slash"]) + 1
	_active_entries.append({
		"type": "slash",
		"node": root,
		"elapsed": 0.0,
		"duration": 0.36,
		"mat": arc_mat,
		"arc_mi": arc_mi,
	})
	return root


func spawn_hit_impact(world_pos: Vector3, is_ballistic: bool = false) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(MUZZLE_HIT_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos

	var mist: GPUParticles3D = root.get_node_or_null("ImpactBurst") as GPUParticles3D
	if mist != null:
		if is_ballistic:
			_apply_cached_particle_preset(mist, &"hit_ballistic", 10, 0.14, 0.88)
		else:
			_apply_cached_particle_preset(mist, &"hit_blood", 18, 0.46, 0.88)

	var flash: OmniLight3D = root.get_node_or_null("HitFlash") as OmniLight3D
	if flash != null:
		flash.shadow_enabled = false
		flash.light_color = Color(1.0, 0.72, 0.36) if is_ballistic else Color(0.55, 0.12, 0.10)
		flash.light_energy = (1.8 if is_ballistic else 0.45) * (comfort_flash_scale if _comfort_mode_enabled else 1.0)

	spawn_counts["hit"] = int(spawn_counts["hit"]) + 1
	_active_entries.append({
		"type": "hit",
		"node": root,
		"elapsed": 0.0,
		"duration": 0.48,
		"flash": flash,
		"flash_base": flash.light_energy if flash != null else 0.0,
	})
	return root


func spawn_shield_deflect(world_pos: Vector3) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(MUZZLE_HIT_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos

	var sparks: GPUParticles3D = root.get_node_or_null("ImpactBurst") as GPUParticles3D
	if sparks != null:
		_apply_cached_particle_preset(sparks, &"shield_deflect", 14, 0.22, 0.88)

	var flash: OmniLight3D = root.get_node_or_null("HitFlash") as OmniLight3D
	if flash != null:
		flash.shadow_enabled = false
		flash.light_color = Color(1.0, 0.78, 0.36)
		flash.light_energy = 2.2 * (comfort_flash_scale if _comfort_mode_enabled else 1.0)

	spawn_counts["shield_deflect"] = int(spawn_counts.get("shield_deflect", 0)) + 1
	_active_entries.append({
		"type": "hit",
		"node": root,
		"elapsed": 0.0,
		"duration": 0.38,
		"flash": flash,
		"flash_base": flash.light_energy if flash != null else 0.0,
	})
	return root


func spawn_wall_dust_puff(world_pos: Vector3, wall_normal: Vector3 = Vector3.ZERO) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = Node3D.new()
	root.name = "WallDustPuff"
	add_child(root)
	root.global_position = world_pos
	if wall_normal.length_squared() > 0.01:
		var flat_n: Vector3 = Vector3(wall_normal.x, 0.0, wall_normal.z)
		if flat_n.length_squared() > 0.001:
			root.rotation.y = atan2(flat_n.x, flat_n.z)

	var puff: GPUParticles3D = GPUParticles3D.new()
	puff.name = "MasonryDustParticles"
	puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(puff)

	_apply_cached_particle_preset(puff, &"wall_dust", 8, 0.55, 0.88)

	spawn_counts["wall_dust"] = int(spawn_counts.get("wall_dust", 0)) + 1
	_active_entries.append({
		"type": "wall_dust",
		"node": root,
		"elapsed": 0.0,
		"duration": 0.62,
	})
	return root


func spawn_consume_vortex(world_pos: Vector3) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(CONSUME_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos

	var tendrils: GPUParticles3D = root.get_node_or_null("BiomassSwirl") as GPUParticles3D
	if tendrils != null:
		_apply_cached_particle_preset(tendrils, &"consume_swirl", 36, 0.72, 0.55)

	var mist: GPUParticles3D = root.get_node_or_null("CrimsonMist") as GPUParticles3D
	if mist != null:
		_apply_cached_particle_preset(mist, &"consume_mist", 24, 0.80, 0.88)

	spawn_counts["consume"] = int(spawn_counts["consume"]) + 1
	_active_entries.append({
		"type": "consume",
		"node": root,
		"elapsed": 0.0,
		"duration": 0.92,
	})
	return root


func spawn_vehicle_explosion(world_pos: Vector3, scale_mul: float = 1.0) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(EXPLOSION_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos

	var s: float = clampf(scale_mul, 0.5, 2.2)
	root.scale = Vector3(s, s, s)

	var fire: GPUParticles3D = root.get_node_or_null("FireballParticles") as GPUParticles3D
	if fire != null:
		_apply_cached_particle_preset(fire, &"explosion_fire", 32, 0.96, 0.88)

	var smoke: GPUParticles3D = root.get_node_or_null("SmokePlumeParticles") as GPUParticles3D
	if smoke != null:
		_apply_cached_particle_preset(smoke, &"explosion_smoke", 44, 2.9, 0.88)

	var embers: GPUParticles3D = root.get_node_or_null("EmberParticles") as GPUParticles3D
	if embers != null and _tex_ember != null:
		_apply_cached_particle_preset(embers, &"explosion_ember", 28, 1.65, 0.88)

	var scorch: Decal = root.get_node_or_null("ScorchDecal") as Decal
	if scorch != null:
		scorch.cull_mask = 2
		scorch.size = Vector3(8.5, 2.4, 8.5)
		if _tex_crater_albedo != null:
			scorch.texture_albedo = _tex_crater_albedo

	var flash: OmniLight3D = root.get_node_or_null("ExplosionFlash") as OmniLight3D
	if flash != null:
		flash.shadow_enabled = false
		flash.light_color = Color(1.0, 0.62, 0.24)
		flash.light_energy = 4.6 * s * (comfort_flash_scale if _comfort_mode_enabled else 1.0)
		flash.omni_range = 20.0 * s

	spawn_counts["explosion"] = int(spawn_counts["explosion"]) + 1
	_active_entries.append({
		"type": "explosion",
		"node": root,
		"elapsed": 0.0,
		"duration": 3.6,
		"flash": flash,
		"flash_base": flash.light_energy if flash != null else 0.0,
		"scorch": scorch,
	})
	return root


func spawn_devastator_groundspike(world_pos: Vector3, radius: float = 10.0, _devastator_id: StringName = &"groundspike") -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(DEVASTATOR_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos

	var spike_holder: Node3D = root.get_node_or_null("SpikeRings") as Node3D
	var obsidian_mat: ShaderMaterial = _acquire_obsidian_material()

	var packed: PackedScene = _get_cached_scene(GROUNDSPIKE_GLB_PATH)
	if spike_holder != null and packed != null:
		var ring_offsets: Array[Vector3] = [
			Vector3.ZERO,
			Vector3(radius * 0.42, 0.0, 0.0),
			Vector3(-radius * 0.42, 0.0, 0.0),
			Vector3(0.0, 0.0, radius * 0.42),
			Vector3(0.0, 0.0, -radius * 0.42),
		]
		for i: int in range(ring_offsets.size()):
			var raw: Node = packed.instantiate()
			var cleaned: Node = DropinAssetLoader.strip_colliders_safe(raw)
			var c3: Node3D = cleaned as Node3D
			if c3 != null:
				c3.position = ring_offsets[i]
				c3.rotation.y = float(i) * 1.25
				var s_f: float = 1.32 if i == 0 else 0.92
				c3.scale = Vector3(s_f, s_f, s_f)
				if obsidian_mat != null:
					_apply_shader_recursive(c3, obsidian_mat)
				spike_holder.add_child(c3)

	var dust: GPUParticles3D = root.get_node_or_null("DevastatorDust") as GPUParticles3D
	if dust != null:
		_apply_cached_particle_preset(dust, &"devastator_dust", 50, 2.2, 0.88)

	var fireball: GPUParticles3D = root.get_node_or_null("DevastatorFireball") as GPUParticles3D
	if fireball != null:
		_apply_cached_particle_preset(fireball, &"devastator_fire", 30, 1.0, 0.88)

	var smoke_plume: GPUParticles3D = root.get_node_or_null("DevastatorSmokePlume") as GPUParticles3D
	if smoke_plume != null:
		_apply_cached_particle_preset(smoke_plume, &"devastator_smoke", 36, 2.8, 0.88)

	var flash: OmniLight3D = root.get_node_or_null("DevastatorFlash") as OmniLight3D
	if flash != null:
		flash.shadow_enabled = false
		flash.light_color = Color(1.0, 0.64, 0.24)
		flash.light_energy = 5.2 * (comfort_flash_scale if _comfort_mode_enabled else 1.0)
		flash.omni_range = maxf(radius * 2.2, 20.0)

	var crater: Decal = root.get_node_or_null("DevastatorCrater") as Decal
	if crater != null:
		crater.cull_mask = 2
		crater.size = Vector3(radius * 1.9, 2.6, radius * 1.9)
		if _tex_crater_albedo != null:
			crater.texture_albedo = _tex_crater_albedo
		if _tex_crater_normal != null:
			crater.texture_normal = _tex_crater_normal

	spawn_counts["devastator"] = int(spawn_counts["devastator"]) + 1
	spawn_counts["devastator_groundspike"] = int(spawn_counts.get("devastator_groundspike", 0)) + 1
	_active_entries.append({
		"type": "devastator",
		"node": root,
		"elapsed": 0.0,
		"duration": 4.2,
		"obsidian_mat": obsidian_mat,
		"spike_holder": spike_holder,
		"crater": crater,
		"flash": flash,
		"flash_base": flash.light_energy if flash != null else 0.0,
	})
	return root


func spawn_devastator_tendril_barrage(world_pos: Vector3, radius: float = 22.0) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = Node3D.new()
	root.name = "DevastatorTendrilBarrageVfx"
	add_child(root)
	root.global_position = world_pos + Vector3(0.0, 1.2, 0.0)

	var tendril_mat: StandardMaterial3D = _acquire_tendril_barrage_material()
	var spears_holder := Node3D.new()
	spears_holder.name = "TendrilSpears"
	root.add_child(spears_holder)

	# 360 deg multi-elevation obsidian/dark-crimson tendril spears piercing ground, walls & air.
	var elevation_rings: Array[Dictionary] = [
		{"pitch_deg": 8.0, "count": 8, "scale_r": 1.0},
		{"pitch_deg": 34.0, "count": 6, "scale_r": 0.96},
		{"pitch_deg": 62.0, "count": 4, "scale_r": 0.92},
		{"pitch_deg": 84.0, "count": 2, "scale_r": 0.88},
	]
	var spear_pivots: Array[Node3D] = []
	for ring_idx: int in range(elevation_rings.size()):
		var ring: Dictionary = elevation_rings[ring_idx]
		var pitch_rad: float = deg_to_rad(float(ring["pitch_deg"]))
		var count: int = int(ring["count"])
		var r_scale: float = float(ring["scale_r"])
		var yaw_offset: float = float(ring_idx) * 0.41
		for k: int in range(count):
			var yaw: float = (TAU * float(k) / float(count)) + yaw_offset
			var dir := Vector3(
				cos(pitch_rad) * sin(yaw),
				sin(pitch_rad),
				cos(pitch_rad) * cos(yaw)
			).normalized()
			var pivot := Node3D.new()
			var up_ref: Vector3 = Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT
			var x_ax: Vector3 = up_ref.cross(dir).normalized()
			var z_ax: Vector3 = dir.cross(x_ax).normalized()
			pivot.basis = Basis(x_ax, dir, z_ax).orthonormalized()
			pivot.scale = Vector3(1.0, 0.05, 1.0)
			pivot.set_meta(&"target_len", radius * r_scale)

			var mi := MeshInstance3D.new()
			mi.mesh = _tendril_spear_mesh
			mi.material_override = tendril_mat
			mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			mi.position = Vector3(0.0, 0.5, 0.0)
			pivot.add_child(mi)
			spears_holder.add_child(pivot)
			spear_pivots.append(pivot)

	var mist := GPUParticles3D.new()
	mist.name = "TendrilMistParticles"
	mist.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(mist)
	_apply_cached_particle_preset(mist, &"tendril_barrage_mist", 44, 1.15, 0.90)

	var flash := OmniLight3D.new()
	flash.name = "TendrilFlash"
	flash.shadow_enabled = false
	flash.light_color = Color(0.58, 0.08, 0.08)
	flash.light_energy = 2.6 * (comfort_flash_scale if _comfort_mode_enabled else 1.0)
	flash.omni_range = clampf(radius * 1.1, 14.0, 26.0)
	root.add_child(flash)

	spawn_counts["devastator"] = int(spawn_counts["devastator"]) + 1
	spawn_counts["devastator_tendril_barrage"] = int(spawn_counts.get("devastator_tendril_barrage", 0)) + 1
	_active_entries.append({
		"type": "devastator_tendril_barrage",
		"node": root,
		"elapsed": 0.0,
		"duration": 1.85,
		"tendril_mat": tendril_mat,
		"spear_pivots": spear_pivots,
		"flash": flash,
		"flash_base": flash.light_energy,
	})
	return root


func spawn_devastator_critical_pain(world_pos: Vector3, forward_dir: Vector3, beam_length: float = 28.0) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = Node3D.new()
	root.name = "DevastatorCriticalPainVfx"
	add_child(root)
	root.global_position = world_pos + Vector3(0.0, 1.2, 0.0)

	var dir: Vector3 = forward_dir.normalized() if forward_dir.length_squared() > 0.0001 else Vector3.FORWARD
	var up_ref: Vector3 = Vector3.UP if absf(dir.y) < 0.95 else Vector3.RIGHT
	var x_ax: Vector3 = up_ref.cross(dir).normalized()
	var z_ax: Vector3 = dir.cross(x_ax).normalized()
	# Orient root so local -Z points along beam forward_dir (matches particle preset direction).
	root.basis = Basis(x_ax, z_ax, -dir).orthonormalized()

	var core_mat: StandardMaterial3D = _acquire_critical_pain_core_material()
	var sheath_mat: StandardMaterial3D = _acquire_critical_pain_sheath_material()

	var beam_rig := Node3D.new()
	beam_rig.name = "BiomassBeamRig"
	beam_rig.scale = Vector3(1.0, 1.0, 0.05)
	root.add_child(beam_rig)

	# Core cylinder aligned along -Z via +90 deg X rotation
	var core_mi := MeshInstance3D.new()
	core_mi.name = "BeamCore"
	core_mi.mesh = _beam_core_mesh
	core_mi.material_override = core_mat
	core_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	core_mi.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	core_mi.position = Vector3(0.0, 0.0, -0.5)
	beam_rig.add_child(core_mi)

	var sheath_mi := MeshInstance3D.new()
	sheath_mi.name = "BeamSheath"
	sheath_mi.mesh = _beam_sheath_mesh
	sheath_mi.material_override = sheath_mat
	sheath_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	sheath_mi.rotation_degrees = Vector3(90.0, 0.0, 0.0)
	sheath_mi.position = Vector3(0.0, 0.0, -0.5)
	beam_rig.add_child(sheath_mi)

	# 6 concentrated obsidian/crimson rib tendrils framing the frontal biomass jet
	for k: int in range(6):
		var angle: float = TAU * float(k) / 6.0
		var rib := MeshInstance3D.new()
		rib.mesh = _tendril_spear_mesh
		rib.material_override = sheath_mat
		rib.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		rib.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
		rib.position = Vector3(cos(angle) * 0.72, sin(angle) * 0.72, -0.5)
		rib.scale = Vector3(1.15, 1.0, 1.15)
		beam_rig.add_child(rib)

	var jet := GPUParticles3D.new()
	jet.name = "CriticalPainJetParticles"
	jet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(jet)
	_apply_cached_particle_preset(jet, &"critical_pain_jet", 42, 0.85, 0.65)

	var flash := OmniLight3D.new()
	flash.name = "CriticalPainFlash"
	flash.shadow_enabled = false
	flash.light_color = Color(0.62, 0.08, 0.08)
	flash.light_energy = 2.8 * (comfort_flash_scale if _comfort_mode_enabled else 1.0)
	flash.omni_range = 16.0
	flash.position = Vector3(0.0, 0.0, -2.5)
	root.add_child(flash)

	spawn_counts["devastator"] = int(spawn_counts["devastator"]) + 1
	spawn_counts["devastator_critical_pain"] = int(spawn_counts.get("devastator_critical_pain", 0)) + 1
	_active_entries.append({
		"type": "devastator_critical_pain",
		"node": root,
		"elapsed": 0.0,
		"duration": 1.35,
		"beam_rig": beam_rig,
		"beam_length": maxf(beam_length, 8.0),
		"core_mat": core_mat,
		"sheath_mat": sheath_mat,
		"flash": flash,
		"flash_base": flash.light_energy,
	})
	return root


func _apply_shader_recursive(node: Node, mat: ShaderMaterial) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for child: Node in node.get_children():
		_apply_shader_recursive(child, mat)


func _clear_shader_recursive(node: Node) -> void:
	if node is MeshInstance3D:
		(node as MeshInstance3D).material_override = null
	for child: Node in node.get_children():
		_clear_shader_recursive(child)


func _apply_cached_particle_preset(
	gp: GPUParticles3D,
	preset_id: StringName,
	amount: int,
	lifetime: float,
	explosiveness: float
) -> void:
	var quad: QuadMesh = _shared_quad_meshes.get(preset_id, null) as QuadMesh
	var proc: ParticleProcessMaterial = _shared_process_materials.get(preset_id, null) as ParticleProcessMaterial
	if quad == null or proc == null:
		return
	gp.amount = amount
	gp.lifetime = lifetime
	gp.one_shot = true
	gp.explosiveness = explosiveness
	gp.process_material = proc
	gp.draw_pass_1 = quad
	gp.restart()
	gp.emitting = true


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	if _current_player_state == &"WallSprintState":
		_wall_dust_timer -= dt
		if _wall_dust_timer <= 0.0:
			_wall_dust_timer = maxf(wall_dust_interval_sec, 0.05)
			var n_off: Vector3 = -_wall_normal.normalized() * 0.32 if _wall_normal.length_squared() > 0.01 else Vector3.ZERO
			spawn_wall_dust_puff(_player_pos + Vector3(0.0, 0.25, 0.0) + n_off, _wall_normal)

	var i: int = _active_entries.size() - 1
	while i >= 0:
		var entry: Dictionary = _active_entries[i]
		var n: Node3D = entry.get("node", null) as Node3D
		if not is_instance_valid(n):
			_release_entry_pooled_resources(entry)
			_active_entries.remove_at(i)
			i -= 1
			continue

		var elapsed: float = float(entry["elapsed"]) + dt
		var duration: float = maxf(float(entry["duration"]), 0.05)
		entry["elapsed"] = elapsed
		var t: float = clampf(elapsed / duration, 0.0, 1.0)
		var vtype: String = String(entry["type"])

		if vtype == "slash":
			var mat: StandardMaterial3D = entry.get("mat", null) as StandardMaterial3D
			if mat != null:
				mat.albedo_color.a = (1.0 - t * t) * 0.88
			n.scale = Vector3.ONE * lerpf(0.82, 1.24, ease(t, 0.35))
		elif vtype == "hit" or vtype == "explosion":
			var flash: OmniLight3D = entry.get("flash", null) as OmniLight3D
			if flash != null and is_instance_valid(flash):
				var ft: float = clampf(1.0 - elapsed / (0.34 if vtype == "explosion" else 0.14), 0.0, 1.0)
				flash.light_energy = float(entry.get("flash_base", 0.0)) * ft * ft
			var scorch: Decal = entry.get("scorch", null) as Decal
			if scorch != null and is_instance_valid(scorch):
				var sf: float = clampf((elapsed - (duration - 1.2)) / 1.2, 0.0, 1.0)
				scorch.modulate = Color(1.0, 1.0, 1.0, 1.0 - sf)
		elif vtype == "devastator":
			var pop: float = 0.0
			if elapsed < 0.14:
				pop = ease(clampf(elapsed / 0.14, 0.0, 1.0), 0.28)
			elif elapsed < duration - 1.2:
				pop = 1.0
			else:
				var rt: float = clampf((elapsed - (duration - 1.2)) / 1.2, 0.0, 1.0)
				pop = 1.0 - rt * rt
			var omat: ShaderMaterial = entry.get("obsidian_mat", null) as ShaderMaterial
			if omat != null:
				omat.set_shader_parameter("erupt_progress", maxf(pop, 0.001))
			var holder: Node3D = entry.get("spike_holder", null) as Node3D
			if holder != null and is_instance_valid(holder):
				holder.visible = pop > 0.01
			var dflash: OmniLight3D = entry.get("flash", null) as OmniLight3D
			if dflash != null and is_instance_valid(dflash):
				var dft: float = clampf(1.0 - elapsed / 0.45, 0.0, 1.0)
				dflash.light_energy = float(entry.get("flash_base", 0.0)) * dft * dft
			var crater: Decal = entry.get("crater", null) as Decal
			if crater != null and is_instance_valid(crater):
				var cf: float = clampf((elapsed - (duration - 1.4)) / 1.4, 0.0, 1.0)
				crater.modulate = Color(1.0, 1.0, 1.0, 1.0 - cf)
		elif vtype == "devastator_tendril_barrage":
			var ext: float = 0.0
			if elapsed < 0.16:
				ext = ease(clampf(elapsed / 0.16, 0.0, 1.0), 0.25)
			elif elapsed < duration - 0.55:
				ext = 1.0
			else:
				var rt_tb: float = clampf((elapsed - (duration - 0.55)) / 0.55, 0.0, 1.0)
				ext = 1.0 - rt_tb * rt_tb
			var pivots_v: Variant = entry.get("spear_pivots", [])
			if pivots_v is Array:
				for p_v: Variant in (pivots_v as Array):
					var pv: Node3D = p_v as Node3D
					if pv != null and is_instance_valid(pv):
						var tlen: float = float(pv.get_meta(&"target_len", 22.0))
						var thick: float = lerpf(0.35, 1.15, ext)
						pv.scale = Vector3(thick, maxf(tlen * ext, 0.05), thick)
			var tmat: StandardMaterial3D = entry.get("tendril_mat", null) as StandardMaterial3D
			if tmat != null:
				tmat.albedo_color.a = clampf(ext * 0.96, 0.0, 0.96)
			var tb_flash: OmniLight3D = entry.get("flash", null) as OmniLight3D
			if tb_flash != null and is_instance_valid(tb_flash):
				var tft: float = clampf(1.0 - elapsed / 0.42, 0.0, 1.0)
				tb_flash.light_energy = float(entry.get("flash_base", 0.0)) * tft * tft
		elif vtype == "devastator_critical_pain":
			var beam_ext: float = 0.0
			var beam_alpha: float = 1.0
			if elapsed < 0.12:
				beam_ext = ease(clampf(elapsed / 0.12, 0.0, 1.0), 0.30)
			else:
				beam_ext = 1.0
				if elapsed > duration - 0.50:
					var fade_t: float = clampf((elapsed - (duration - 0.50)) / 0.50, 0.0, 1.0)
					beam_alpha = 1.0 - fade_t * fade_t
			var beam_rig: Node3D = entry.get("beam_rig", null) as Node3D
			if beam_rig != null and is_instance_valid(beam_rig):
				var blen: float = float(entry.get("beam_length", 28.0))
				var pulse_w: float = (0.92 + 0.14 * sin(elapsed * 36.0)) * lerpf(0.35, 1.0, beam_alpha)
				beam_rig.scale = Vector3(pulse_w, pulse_w, maxf(blen * beam_ext, 0.1))
				beam_rig.rotation.z = elapsed * 4.5
			var cmat: StandardMaterial3D = entry.get("core_mat", null) as StandardMaterial3D
			if cmat != null:
				cmat.albedo_color.a = 0.92 * beam_alpha
			var smat_b: StandardMaterial3D = entry.get("sheath_mat", null) as StandardMaterial3D
			if smat_b != null:
				smat_b.albedo_color.a = 0.72 * beam_alpha
			var cp_flash: OmniLight3D = entry.get("flash", null) as OmniLight3D
			if cp_flash != null and is_instance_valid(cp_flash):
				var cft: float = clampf(1.0 - elapsed / 0.65, 0.0, 1.0)
				cp_flash.light_energy = float(entry.get("flash_base", 0.0)) * cft * cft

		if elapsed >= duration:
			_release_entry_pooled_resources(entry)
			n.queue_free()
			_active_entries.remove_at(i)
		i -= 1
