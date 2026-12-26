class_name LandingShockwave
extends Node3D

## Prototype (2009) AAA Heavy Landing & Groundspike Impact VFX:
## 1) Impact-centered alpha-feathered shattered asphalt CraterDecal (cull_mask=2 -> ground only)
## 2) Subtle translucent concrete-dust pressure wave rings (shockwave_ring.gdshader)
## 3) 10 low-profile flat fractured dark-asphalt PBR pavement chips (non-emissive StandardMaterial3D)
##    + remodeled wet jet-black groundspike_cluster.glb spires (groundspike_obsidian.gdshader, ZERO emission)
## 4) Fiery orange-white core burst (Devastator only) + rising dark-gray smoke crown
##    + low-hugging rolling ground dust veil + flying dark fractured asphalt debris shards
## 5) Shadowless fiery orange-amber ImpactFlash OmniLight3D (strict 0.3x Comfort Mode ratio)
## Zero hardcoded screenshot-hack offsets (all layers centered on true impact origin) and zero RID leaks.

const RING_SHADER_PATH: String = "res://shaders/shockwave_ring.gdshader"
const SPIKE_OBSIDIAN_SHADER_PATH: String = "res://shaders/groundspike_obsidian.gdshader"
const GROUNDSPIKE_GLB_PATH: String = "res://assets/remodeled/weapons/groundspike_cluster.glb"
const DUST_CLOUD_TEX_PATH: String = "res://assets/textures/custom/vfx_dust_cloud.png"
const SMOKE_PUFF_TEX_PATH: String = "res://assets/textures/custom/vfx_smoke_puff.png"
const FIRE_PUFF_TEX_PATH: String = "res://assets/textures/custom/vfx_fire_puff.png"
const ASPHALT_ALB_PATH: String = "res://assets/textures/pbr/asphalt_nyc_albedo.png"
const ASPHALT_NRM_PATH: String = "res://assets/textures/pbr/asphalt_nyc_normal.png"
const ASPHALT_RGH_PATH: String = "res://assets/textures/pbr/asphalt_nyc_roughness.png"

@onready var crater_decal: Decal = $CraterDecal
@onready var outer_ring: MeshInstance3D = $OuterRing
@onready var inner_ring: MeshInstance3D = $InnerRing
@onready var biomass_spikes: Node3D = $BiomassSpikes
@onready var debris_particles: GPUParticles3D = $DebrisParticles
@onready var dust_particles: GPUParticles3D = $DustParticles
@onready var fireburst_particles: GPUParticles3D = $FireburstParticles
@onready var smoke_plume_particles: GPUParticles3D = $SmokePlumeParticles
@onready var impact_flash: OmniLight3D = $ImpactFlash

var _max_radius: float = 6.0
var _duration: float = 0.42
var _crater_duration: float = 4.8
var _elapsed: float = 0.0
var _impact_ratio: float = 1.0
var _outer_mat: ShaderMaterial = null
var _inner_mat: ShaderMaterial = null
var _obsidian_mat: ShaderMaterial = null
var _obsidian_cluster: Node3D = null
var _obsidian_base_scale: float = 0.72
var _chunk_nodes: Array[MeshInstance3D] = []
var _chunk_base_scales: Array[Vector3] = []
var _chunk_base_y: Array[float] = []
var _comfort_scale: float = 1.0
var _burst_count: int = 0
var _pending_setup: bool = false
var _is_devastator_mode: bool = false


func _ready() -> void:
	_setup_layers()
	if _pending_setup:
		_pending_setup = false
		if crater_decal != null:
			crater_decal.size = Vector3(_max_radius * 1.45, 2.2, _max_radius * 1.45)
		_trigger_burst()
	_apply_progress(0.0)
	if GameEventBus.instance != null and not GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		GameEventBus.instance.comfort_mode_toggled.connect(_on_comfort_mode_toggled)


func _exit_tree() -> void:
	if GameEventBus.instance != null and GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		GameEventBus.instance.comfort_mode_toggled.disconnect(_on_comfort_mode_toggled)

	if outer_ring != null and is_instance_valid(outer_ring):
		outer_ring.material_override = null
	if inner_ring != null and is_instance_valid(inner_ring):
		inner_ring.material_override = null
	if _outer_mat != null:
		_outer_mat.shader = null
		_outer_mat = null
	if _inner_mat != null:
		_inner_mat.shader = null
		_inner_mat = null

	if _obsidian_cluster != null and is_instance_valid(_obsidian_cluster):
		_clear_material_override_recursive(_obsidian_cluster)
	if _obsidian_mat != null:
		_obsidian_mat.shader = null
		_obsidian_mat = null
	_obsidian_cluster = null

	for chunk_node: MeshInstance3D in _chunk_nodes:
		if chunk_node != null and is_instance_valid(chunk_node):
			chunk_node.material_override = null
	_chunk_nodes.clear()
	_chunk_base_scales.clear()
	_chunk_base_y.clear()


func _clear_material_override_recursive(node: Node) -> void:
	if node is MeshInstance3D:
		(node as MeshInstance3D).material_override = null
	for child: Node in node.get_children():
		_clear_material_override_recursive(child)


func _on_comfort_mode_toggled(enabled: bool) -> void:
	_comfort_scale = 0.3 if enabled else 1.0
	_apply_progress(clampf(_elapsed / _duration, 0.0, 1.0))


func setup(max_radius: float, duration: float, impact_ratio: float, comfort_scale: float = 1.0) -> void:
	_is_devastator_mode = false
	_impact_ratio = clampf(impact_ratio, 0.2, 1.0)
	_comfort_scale = clampf(comfort_scale, 0.0, 1.0)
	var scale_factor: float = lerpf(0.75, 1.08, _impact_ratio)
	_max_radius = maxf(max_radius * scale_factor, 1.5)
	_duration = maxf(duration, 0.12)
	_obsidian_base_scale = lerpf(0.42, 0.80, _impact_ratio)
	_elapsed = 0.0
	if is_node_ready():
		if crater_decal != null:
			crater_decal.size = Vector3(_max_radius * 1.45, 2.2, _max_radius * 1.45)
		_trigger_burst()
		_apply_progress(0.0)
	else:
		_pending_setup = true


func setup_devastator(radius: float, duration: float = 0.65, comfort_scale: float = 1.0) -> void:
	_is_devastator_mode = true
	_impact_ratio = 1.0
	_comfort_scale = clampf(comfort_scale, 0.0, 1.0)
	_max_radius = maxf(radius, 8.0)
	_duration = maxf(duration, 0.25)
	_crater_duration = 5.4
	_obsidian_base_scale = clampf(radius / 6.8, 1.05, 1.55)
	_elapsed = 0.0
	if is_node_ready():
		if crater_decal != null:
			crater_decal.size = Vector3(_max_radius * 1.45, 2.4, _max_radius * 1.45)
		_trigger_burst()
		_apply_progress(0.0)
	else:
		_pending_setup = true


func _setup_layers() -> void:
	# 1. Impact-centered ground-only shattered asphalt CraterDecal (cull_mask=2 -> never stains boots/vehicles).
	if crater_decal != null:
		crater_decal.cull_mask = 2
		crater_decal.position = Vector3.ZERO
		if ResourceLoader.exists("res://assets/textures/custom/crater_decal_albedo.png"):
			crater_decal.texture_albedo = ResourceLoader.load("res://assets/textures/custom/crater_decal_albedo.png") as Texture2D
		if ResourceLoader.exists("res://assets/textures/custom/crater_decal_normal.png"):
			crater_decal.texture_normal = ResourceLoader.load("res://assets/textures/custom/crater_decal_normal.png") as Texture2D
		crater_decal.size = Vector3(_max_radius * 1.45, 2.2, _max_radius * 1.45)

	# 2. Restrained smoky-ash concrete pressure wave rings (no glowing neon rings!).
	var ring_shader: Shader = ResourceLoader.load(RING_SHADER_PATH) as Shader if ResourceLoader.exists(RING_SHADER_PATH) else null
	if ring_shader != null:
		_outer_mat = ShaderMaterial.new()
		_outer_mat.shader = ring_shader
		_outer_mat.set_shader_parameter("core_color", Color(0.54, 0.52, 0.48))
		_outer_mat.set_shader_parameter("outer_color", Color(0.24, 0.24, 0.23))
		_outer_mat.set_shader_parameter("ring_thickness", 0.24)
		_outer_mat.set_shader_parameter("alpha_strength", 0.42)
		if outer_ring != null:
			outer_ring.material_override = _outer_mat

		_inner_mat = ShaderMaterial.new()
		_inner_mat.shader = ring_shader
		_inner_mat.set_shader_parameter("core_color", Color(0.62, 0.58, 0.52))
		_inner_mat.set_shader_parameter("outer_color", Color(0.30, 0.29, 0.27))
		_inner_mat.set_shader_parameter("ring_thickness", 0.16)
		_inner_mat.set_shader_parameter("alpha_strength", 0.34)
		if inner_ring != null:
			inner_ring.material_override = _inner_mat

	# 3. 10 low-profile flat cracked dark-asphalt chips around true impact origin
	#    (strictly non-emissive StandardMaterial3D; replaces oversized blocky grey boulders!)
	#    + remodeled wet jet-black obsidian groundspike_cluster.glb centered cleanly at origin.
	if biomass_spikes != null and biomass_spikes.get_child_count() == 0:
		var chip_mat: StandardMaterial3D = _build_asphalt_chip_pbr_material()

		var count: int = 10
		for i: int in range(count):
			var angle: float = (float(i) / float(count)) * TAU + sin(float(i) * 3.17) * 0.22
			var r_dist: float = lerpf(0.85, 1.85, absf(sin(float(i) * 1.93 + 0.4)))
			var chip_h: float = lerpf(0.035, 0.085, absf(cos(float(i) * 2.41)))
			var chip_w: float = lerpf(0.24, 0.48, absf(sin(float(i) * 1.57 + 0.9)))
			var chip_d: float = lerpf(0.18, 0.36, absf(cos(float(i) * 3.13)))
			var target_y: float = -0.015
			var chip: MeshInstance3D = MeshInstance3D.new()
			chip.name = "AsphaltChip_%d" % i
			chip.mesh = _build_asphalt_chip_mesh(chip_w, chip_h, chip_d, float(i) * 1.7 + 0.5)
			chip.position = Vector3(cos(angle) * r_dist, target_y, sin(angle) * r_dist)
			var outward_tilt: float = deg_to_rad(lerpf(6.0, 18.0, absf(cos(float(i) * 2.1))))
			var roll_tilt: float = deg_to_rad(sin(float(i) * 4.3) * 10.0)
			chip.rotation = Vector3(0.0, -angle + PI * 0.5, roll_tilt)
			chip.rotate_object_local(Vector3.RIGHT, outward_tilt)
			var base_scale: Vector3 = Vector3.ONE
			chip.scale = base_scale
			chip.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			chip.material_override = chip_mat
			biomass_spikes.add_child(chip)
			_chunk_nodes.append(chip)
			_chunk_base_scales.append(base_scale)
			_chunk_base_y.append(target_y)

		_mount_obsidian_spike_cluster()

	# 4. Fractured debris shards, rolling dark ground dust, Devastator fireball & rising smoke crown.
	_setup_particle_bursts()

	# 5. Fiery shadowless impact flash OmniLight3D (strict 0.3x Comfort Mode attenuation).
	if impact_flash != null:
		impact_flash.light_color = Color(1.0, 0.68, 0.32, 1.0)
		impact_flash.omni_range = 16.0
		impact_flash.shadow_enabled = false


func _build_asphalt_chip_pbr_material() -> StandardMaterial3D:
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.albedo_color = Color(0.10, 0.105, 0.11, 1.0)
	mat.roughness = 0.88
	mat.metallic = 0.0
	mat.emission_enabled = false
	mat.uv1_scale = Vector3(2.2, 2.2, 2.2)
	if ResourceLoader.exists(ASPHALT_ALB_PATH):
		mat.albedo_texture = ResourceLoader.load(ASPHALT_ALB_PATH) as Texture2D
		mat.albedo_color = Color(0.28, 0.285, 0.295, 1.0)
	if ResourceLoader.exists(ASPHALT_NRM_PATH):
		mat.normal_enabled = true
		mat.normal_texture = ResourceLoader.load(ASPHALT_NRM_PATH) as Texture2D
		mat.normal_scale = 0.75
	if ResourceLoader.exists(ASPHALT_RGH_PATH):
		mat.roughness_texture = ResourceLoader.load(ASPHALT_RGH_PATH) as Texture2D
	return mat


func _mount_obsidian_spike_cluster() -> void:
	if biomass_spikes == null or not ResourceLoader.exists(GROUNDSPIKE_GLB_PATH):
		return
	var packed: PackedScene = ResourceLoader.load(GROUNDSPIKE_GLB_PATH) as PackedScene
	if packed == null:
		return
	var raw_inst: Node = packed.instantiate()
	if raw_inst == null:
		return
	var cleaned: Node = DropinAssetLoader.strip_colliders_safe(raw_inst)
	var cluster_3d: Node3D = cleaned as Node3D
	if cluster_3d == null:
		if cleaned != null:
			cleaned.free()
		return

	var spike_shader: Shader = ResourceLoader.load(SPIKE_OBSIDIAN_SHADER_PATH) as Shader if ResourceLoader.exists(SPIKE_OBSIDIAN_SHADER_PATH) else null
	if spike_shader != null:
		_obsidian_mat = ShaderMaterial.new()
		_obsidian_mat.shader = spike_shader
		_obsidian_mat.set_shader_parameter("erupt_progress", 0.001)
		_obsidian_mat.set_shader_parameter("wetness", 0.92)
		_apply_obsidian_material_recursive(cluster_3d, _obsidian_mat)

	var holder: Node3D = Node3D.new()
	holder.name = "ObsidianSpikeCluster"
	holder.position = Vector3(0.0, -0.06, 0.0)
	holder.add_child(cluster_3d)
	biomass_spikes.add_child(holder)
	_obsidian_cluster = holder


func _apply_obsidian_material_recursive(node: Node, mat: ShaderMaterial) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for child: Node in node.get_children():
		_apply_obsidian_material_recursive(child, mat)


func _add_flat_tri(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, uva: Vector2, uvb: Vector2, uvc: Vector2) -> void:
	var n: Vector3 = (b - a).cross(c - a).normalized()
	if n.length_squared() < 0.0001:
		n = Vector3.UP
	st.set_normal(n)
	st.set_uv(uva)
	st.add_vertex(a)
	st.set_normal(n)
	st.set_uv(uvb)
	st.add_vertex(b)
	st.set_normal(n)
	st.set_uv(uvc)
	st.add_vertex(c)


func _build_asphalt_chip_mesh(width: float, height: float, depth: float, seed_val: float) -> ArrayMesh:
	# Low-profile flat cracked asphalt pavement slab (thin fractured tarmac shard, never a tall grey boulder!)
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs: int = 7
	var base_ring: Array[Vector3] = []
	var top_ring: Array[Vector3] = []
	for i: int in range(segs):
		var a: float = (float(i) / float(segs)) * TAU + sin(float(i) * 3.7 + seed_val) * 0.18
		var j_base: float = 0.66 + 0.44 * absf(sin(a * 2.3 + seed_val * 2.1))
		var j_top: float = j_base * lerpf(0.78, 0.96, absf(cos(a * 1.9 + seed_val * 2.7)))

		var bx: float = cos(a) * width * 0.5 * j_base
		var bz: float = sin(a) * depth * 0.5 * j_base
		var tx: float = cos(a - 0.04) * width * 0.5 * j_top
		var tz: float = sin(a - 0.04) * depth * 0.5 * j_top
		var th: float = height * lerpf(0.75, 1.08, absf(sin(a * 1.7 + seed_val * 3.1)))

		base_ring.append(Vector3(bx, 0.0, bz))
		top_ring.append(Vector3(tx, th, tz))

	var top_center: Vector3 = Vector3(
		sin(seed_val * 2.7) * width * 0.06,
		height * lerpf(0.86, 1.04, absf(cos(seed_val * 1.9))),
		cos(seed_val * 1.3) * depth * 0.06
	)
	for i: int in range(segs):
		var n: int = (i + 1) % segs
		var u0: float = float(i) / float(segs)
		var u1: float = float(i + 1) / float(segs)
		# Thin cracked asphalt edge wall
		_add_flat_tri(st, base_ring[i], base_ring[n], top_ring[n], Vector2(u0, 0.0), Vector2(u1, 0.0), Vector2(u1, 1.0))
		_add_flat_tri(st, base_ring[i], top_ring[n], top_ring[i], Vector2(u0, 0.0), Vector2(u1, 1.0), Vector2(u0, 1.0))
		# Flat weathered top tarmac surface
		var uv_ti: Vector2 = Vector2(top_ring[i].x / maxf(width, 0.1) + 0.5, top_ring[i].z / maxf(depth, 0.1) + 0.5)
		var uv_tn: Vector2 = Vector2(top_ring[n].x / maxf(width, 0.1) + 0.5, top_ring[n].z / maxf(depth, 0.1) + 0.5)
		_add_flat_tri(st, top_ring[i], top_ring[n], top_center, uv_ti, uv_tn, Vector2(0.5, 0.5))
	st.generate_tangents()
	return st.commit()


func _build_debris_shard_mesh() -> ArrayMesh:
	# Compact fractured dark asphalt chip flying off crater (~0.09m diameter)
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var v_top: Vector3 = Vector3(0.010, 0.036, -0.008)
	var v_bot: Vector3 = Vector3(-0.012, -0.028, 0.008)
	var ring: Array[Vector3] = [
		Vector3(0.056, 0.008, 0.018),
		Vector3(0.018, -0.008, 0.058),
		Vector3(-0.050, 0.010, 0.034),
		Vector3(-0.056, -0.010, -0.026),
		Vector3(0.008, 0.006, -0.054),
	]
	var count: int = ring.size()
	for i: int in range(count):
		var n: int = (i + 1) % count
		_add_flat_tri(st, ring[i], ring[n], v_top, Vector2(0.0, 0.0), Vector2(1.0, 0.0), Vector2(0.5, 1.0))
		_add_flat_tri(st, ring[n], ring[i], v_bot, Vector2(1.0, 0.0), Vector2(0.0, 0.0), Vector2(0.5, 1.0))
	st.generate_tangents()
	return st.commit()


func _load_or_radial_fallback(tex_path: String) -> Texture2D:
	if ResourceLoader.exists(tex_path):
		var loaded: Texture2D = ResourceLoader.load(tex_path) as Texture2D
		if loaded != null:
			return loaded
	# Safe fallback soft radial gradient (set_color 0 & 1 BEFORE add_point per GODOT_PITFALLS)
	var dg: Gradient = Gradient.new()
	dg.set_color(0, Color(1.0, 1.0, 1.0, 0.88))
	dg.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	dg.add_point(0.35, Color(1.0, 1.0, 1.0, 0.36))
	var gtex2d: GradientTexture2D = GradientTexture2D.new()
	gtex2d.gradient = dg
	gtex2d.fill = GradientTexture2D.FILL_RADIAL
	gtex2d.fill_from = Vector2(0.5, 0.5)
	gtex2d.fill_to = Vector2(0.5, 0.0)
	gtex2d.width = 64
	gtex2d.height = 64
	return gtex2d


func _setup_particle_bursts() -> void:
	# A. Compact fractured asphalt/concrete chips bursting outward from true impact origin
	if debris_particles != null and debris_particles.draw_pass_1 == null:
		var shard: ArrayMesh = _build_debris_shard_mesh()
		var cmat: StandardMaterial3D = _build_asphalt_chip_pbr_material()
		shard.surface_set_material(0, cmat)

		var proc: ParticleProcessMaterial = ParticleProcessMaterial.new()
		proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
		proc.emission_ring_radius = 1.45
		proc.emission_ring_inner_radius = 0.25
		proc.emission_ring_height = 0.22
		proc.direction = Vector3(0.0, 1.0, 0.0)
		proc.spread = 54.0
		proc.initial_velocity_min = 7.5
		proc.initial_velocity_max = 17.5
		proc.gravity = Vector3(0.0, -25.0, 0.0)
		proc.particle_flag_rotate_y = true
		proc.particle_flag_align_y = true
		proc.angle_min = -180.0
		proc.angle_max = 180.0
		proc.angular_velocity_min = -420.0
		proc.angular_velocity_max = 420.0
		proc.scale_min = 0.65
		proc.scale_max = 1.25

		debris_particles.position = Vector3(0.0, 0.05, 0.0)
		debris_particles.amount = 36
		debris_particles.lifetime = 1.15
		debris_particles.one_shot = true
		debris_particles.explosiveness = 0.94
		debris_particles.process_material = proc
		debris_particles.draw_pass_1 = shard

	# B. Low-hugging translucent ground dust collar centered at origin
	if dust_particles != null and dust_particles.draw_pass_1 == null:
		var dtex: Texture2D = _load_or_radial_fallback(DUST_CLOUD_TEX_PATH)
		var quad: QuadMesh = QuadMesh.new()
		quad.size = Vector2(2.2, 2.2)
		var dmat: StandardMaterial3D = StandardMaterial3D.new()
		dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		dmat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		dmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		dmat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		dmat.billboard_keep_scale = true
		dmat.proximity_fade_enabled = true
		dmat.proximity_fade_distance = 1.2
		dmat.albedo_texture = dtex
		dmat.albedo_color = Color.WHITE
		dmat.vertex_color_use_as_albedo = true
		quad.material = dmat

		var dproc: ParticleProcessMaterial = ParticleProcessMaterial.new()
		dproc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
		dproc.emission_ring_radius = 1.65
		dproc.emission_ring_inner_radius = 0.45
		dproc.emission_ring_height = 0.25
		dproc.direction = Vector3(0.0, 0.08, 0.0)
		dproc.spread = 88.0
		dproc.initial_velocity_min = 4.2
		dproc.initial_velocity_max = 9.5
		dproc.damping_min = 3.8
		dproc.damping_max = 5.8
		dproc.gravity = Vector3(0.0, -0.35, 0.0)
		dproc.angle_min = -180.0
		dproc.angle_max = 180.0
		dproc.angular_velocity_min = -32.0
		dproc.angular_velocity_max = 32.0
		dproc.scale_min = 0.75
		dproc.scale_max = 1.45
		var grad: Gradient = Gradient.new()
		grad.set_color(0, Color(0.42, 0.40, 0.37, 0.44))
		grad.set_color(1, Color(0.46, 0.45, 0.42, 0.0))
		grad.add_point(0.40, Color(0.44, 0.42, 0.39, 0.28))
		var gtex: GradientTexture1D = GradientTexture1D.new()
		gtex.gradient = grad
		dproc.color_ramp = gtex

		dust_particles.position = Vector3(0.0, 0.28, 0.0)
		dust_particles.amount = 42
		dust_particles.lifetime = 1.75
		dust_particles.one_shot = true
		dust_particles.explosiveness = 0.92
		dust_particles.process_material = dproc
		dust_particles.draw_pass_1 = quad

	# C. Blazing fiery orange-white core burst (Devastator only, centered cleanly on origin)
	if fireburst_particles != null and fireburst_particles.draw_pass_1 == null:
		var ftex: Texture2D = _load_or_radial_fallback(FIRE_PUFF_TEX_PATH)
		var fquad: QuadMesh = QuadMesh.new()
		fquad.size = Vector2(2.7, 2.7)
		var fmat: StandardMaterial3D = StandardMaterial3D.new()
		fmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		fmat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
		fmat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		fmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		fmat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		fmat.billboard_keep_scale = true
		fmat.proximity_fade_enabled = true
		fmat.proximity_fade_distance = 0.85
		fmat.render_priority = -1
		fmat.albedo_texture = ftex
		fmat.albedo_color = Color.WHITE
		fmat.vertex_color_use_as_albedo = true
		fquad.material = fmat

		var fproc: ParticleProcessMaterial = ParticleProcessMaterial.new()
		fproc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		fproc.emission_sphere_radius = 0.58
		fproc.direction = Vector3(0.0, 1.0, 0.0)
		fproc.spread = 32.0
		fproc.initial_velocity_min = 6.2
		fproc.initial_velocity_max = 13.8
		fproc.damping_min = 4.6
		fproc.damping_max = 6.8
		fproc.gravity = Vector3(0.0, 2.6, 0.0)
		fproc.angle_min = -180.0
		fproc.angle_max = 180.0
		fproc.angular_velocity_min = -75.0
		fproc.angular_velocity_max = 75.0
		fproc.scale_min = 0.80
		fproc.scale_max = 1.65
		var fgrad: Gradient = Gradient.new()
		fgrad.set_color(0, Color(1.55, 1.15, 0.66, 0.92))
		fgrad.set_color(1, Color(0.24, 0.06, 0.02, 0.0))
		fgrad.add_point(0.32, Color(1.30, 0.56, 0.14, 0.82))
		fgrad.add_point(0.66, Color(0.62, 0.16, 0.03, 0.36))
		var fgtex: GradientTexture1D = GradientTexture1D.new()
		fgtex.gradient = fgrad
		fproc.color_ramp = fgtex

		fireburst_particles.position = Vector3(0.0, 1.15, 0.0)
		fireburst_particles.amount = 24
		fireburst_particles.lifetime = 0.90
		fireburst_particles.one_shot = true
		fireburst_particles.explosiveness = 0.90
		fireburst_particles.visible = false
		fireburst_particles.emitting = false
		fireburst_particles.process_material = fproc
		fireburst_particles.draw_pass_1 = fquad

	# D. Translucent rising warm-grey smoke crown centered cleanly on impact origin
	if smoke_plume_particles != null and smoke_plume_particles.draw_pass_1 == null:
		var stex: Texture2D = _load_or_radial_fallback(SMOKE_PUFF_TEX_PATH)
		var squad: QuadMesh = QuadMesh.new()
		squad.size = Vector2(3.0, 3.0)
		var smat: StandardMaterial3D = StandardMaterial3D.new()
		smat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		smat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		smat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		smat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		smat.billboard_keep_scale = true
		smat.proximity_fade_enabled = true
		smat.proximity_fade_distance = 1.4
		smat.render_priority = -2
		smat.albedo_texture = stex
		smat.albedo_color = Color.WHITE
		smat.vertex_color_use_as_albedo = true
		squad.material = smat

		var sproc: ParticleProcessMaterial = ParticleProcessMaterial.new()
		sproc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
		sproc.emission_sphere_radius = 0.78
		sproc.direction = Vector3(0.0, 1.0, 0.0)
		sproc.spread = 36.0
		sproc.initial_velocity_min = 6.2
		sproc.initial_velocity_max = 12.8
		sproc.damping_min = 3.6
		sproc.damping_max = 5.4
		sproc.gravity = Vector3(0.25, 2.2, -0.20)
		sproc.angle_min = -180.0
		sproc.angle_max = 180.0
		sproc.angular_velocity_min = -42.0
		sproc.angular_velocity_max = 42.0
		sproc.scale_min = 0.80
		sproc.scale_max = 1.60
		var sgrad: Gradient = Gradient.new()
		sgrad.set_color(0, Color(0.24, 0.23, 0.215, 0.40))
		sgrad.set_color(1, Color(0.32, 0.31, 0.29, 0.0))
		sgrad.add_point(0.32, Color(0.26, 0.25, 0.235, 0.34))
		sgrad.add_point(0.70, Color(0.30, 0.29, 0.27, 0.16))
		var sgtex: GradientTexture1D = GradientTexture1D.new()
		sgtex.gradient = sgrad
		sproc.color_ramp = sgtex

		smoke_plume_particles.position = Vector3(0.0, 1.65, 0.0)
		smoke_plume_particles.amount = 24
		smoke_plume_particles.lifetime = 2.35
		smoke_plume_particles.one_shot = true
		smoke_plume_particles.explosiveness = 0.86
		smoke_plume_particles.process_material = sproc
		smoke_plume_particles.draw_pass_1 = squad


func _trigger_burst() -> void:
	_burst_count += 1
	if debris_particles != null:
		debris_particles.restart()
		debris_particles.emitting = true
	if dust_particles != null:
		dust_particles.restart()
		dust_particles.emitting = true
	if smoke_plume_particles != null:
		smoke_plume_particles.restart()
		smoke_plume_particles.emitting = true
	if fireburst_particles != null:
		var show_fire: bool = _is_devastator_mode
		fireburst_particles.visible = show_fire
		if show_fire:
			fireburst_particles.amount_ratio = clampf(_impact_ratio * lerpf(0.45, 1.0, _comfort_scale), 0.25, 1.0)
			fireburst_particles.restart()
			fireburst_particles.emitting = true
		else:
			fireburst_particles.emitting = false


func _process(delta: float) -> void:
	_elapsed += minf(delta, 0.05)
	var t_ring: float = clampf(_elapsed / _duration, 0.0, 1.0)
	_apply_progress(t_ring)
	if _elapsed >= _crater_duration:
		queue_free()


func _apply_progress(t_ring: float) -> void:
	var ease_out: float = 1.0 - pow(1.0 - t_ring, 3.0)
	var radius: float = lerpf(1.2, _max_radius * 1.45, ease_out)
	var ring_visible: bool = t_ring < 1.0
	if outer_ring != null:
		outer_ring.visible = ring_visible
		outer_ring.scale = Vector3(radius, 1.0, radius)
	if inner_ring != null:
		inner_ring.visible = ring_visible
		inner_ring.scale = Vector3(radius * 0.78, 1.0, radius * 0.78)
	if _outer_mat != null:
		_outer_mat.set_shader_parameter("progress", t_ring)
	if _inner_mat != null:
		_inner_mat.set_shader_parameter("progress", clampf(t_ring * 1.15, 0.0, 1.0))

	# Spikes & flat asphalt chips erupt sharply in 0.11s, hold cleanly, then settle/retract.
	var spike_pop: float = 0.0
	if _elapsed < 0.11:
		spike_pop = ease(clampf(_elapsed / 0.11, 0.0, 1.0), 0.30)
	elif _elapsed < _crater_duration - 1.4:
		spike_pop = 1.0
	else:
		var retract_t: float = clampf((_elapsed - (_crater_duration - 1.4)) / 1.4, 0.0, 1.0)
		spike_pop = 1.0 - retract_t * retract_t

	var impact_scale: float = lerpf(0.75, 1.12, _impact_ratio)
	for i: int in range(_chunk_nodes.size()):
		var chunk_node: MeshInstance3D = _chunk_nodes[i]
		if not is_instance_valid(chunk_node):
			continue
		var base_s: Vector3 = _chunk_base_scales[i]
		var target_y: float = _chunk_base_y[i]
		var pop_y: float = maxf(spike_pop, 0.001) * impact_scale
		chunk_node.scale = Vector3(base_s.x * impact_scale, base_s.y * pop_y, base_s.z * impact_scale)
		chunk_node.position.y = lerpf(target_y - 0.12, target_y, spike_pop)

	if _obsidian_cluster != null and is_instance_valid(_obsidian_cluster):
		var show_obsidian: bool = (_is_devastator_mode or _impact_ratio >= 0.45) and spike_pop > 0.01
		_obsidian_cluster.visible = show_obsidian
		var s_xy: float = _obsidian_base_scale * lerpf(0.78, 1.0, spike_pop)
		var s_y: float = _obsidian_base_scale * maxf(spike_pop, 0.001)
		_obsidian_cluster.scale = Vector3(s_xy, s_y, s_xy)
		if _obsidian_mat != null:
			_obsidian_mat.set_shader_parameter("erupt_progress", maxf(spike_pop, 0.001))

	if biomass_spikes != null:
		biomass_spikes.visible = spike_pop > 0.01

	if impact_flash != null:
		var ft: float = clampf(1.0 - _elapsed / 0.42, 0.0, 1.0)
		impact_flash.light_energy = 3.4 * _impact_ratio * _comfort_scale * ft * ft

	if crater_decal != null:
		var fade_t: float = clampf((_elapsed - (_crater_duration - 1.8)) / 1.8, 0.0, 1.0)
		crater_decal.modulate = Color(1.0, 1.0, 1.0, 1.0 - fade_t)
