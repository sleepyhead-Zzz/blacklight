class_name LandingShockwave
extends Node3D

## Slice 1.6 5-layer daylight heavy landing impact VFX:
## 1) Alpha-feathered shattered asphalt CraterDecal (with Sobel normal map)
## 2) Translucent pale-gray concrete dust pressure wave rings (shockwave_ring.gdshader)
## 3) 10 low-profile matte dark-gray concrete/asphalt upturned chunks around the crater lip
## 4) Energetic concrete debris + billowing daylight dust GPUParticles3D burst
## 5) Subtle daylight dust-scatter ImpactFlash OmniLight3D (Comfort-Mode attenuated)

const RING_SHADER: Shader = preload("res://shaders/shockwave_ring.gdshader")

@onready var crater_decal: Decal = $CraterDecal
@onready var outer_ring: MeshInstance3D = $OuterRing
@onready var inner_ring: MeshInstance3D = $InnerRing
@onready var biomass_spikes: Node3D = $BiomassSpikes
@onready var debris_particles: GPUParticles3D = $DebrisParticles
@onready var dust_particles: GPUParticles3D = $DustParticles
@onready var impact_flash: OmniLight3D = $ImpactFlash

var _max_radius: float = 6.0
var _duration: float = 0.42
var _crater_duration: float = 4.6
var _elapsed: float = 0.0
var _impact_ratio: float = 1.0
var _outer_mat: ShaderMaterial
var _inner_mat: ShaderMaterial
var _chunk_nodes: Array[MeshInstance3D] = []
var _chunk_base_scales: Array[Vector3] = []
var _chunk_base_y: Array[float] = []
var _comfort_scale: float = 1.0
var _burst_count: int = 0
var _pending_setup: bool = false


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


func _on_comfort_mode_toggled(enabled: bool) -> void:
	_comfort_scale = 0.3 if enabled else 1.0
	_apply_progress(clampf(_elapsed / _duration, 0.0, 1.0))


func setup(max_radius: float, duration: float, impact_ratio: float, comfort_scale: float = 1.0) -> void:
	_impact_ratio = clampf(impact_ratio, 0.2, 1.0)
	_comfort_scale = clampf(comfort_scale, 0.0, 1.0)
	var scale_factor := lerpf(0.75, 1.08, _impact_ratio)
	_max_radius = maxf(max_radius * scale_factor, 1.5)
	_duration = maxf(duration, 0.12)
	_elapsed = 0.0
	if is_node_ready():
		if crater_decal != null:
			crater_decal.size = Vector3(_max_radius * 1.45, 2.2, _max_radius * 1.45)
		_trigger_burst()
		_apply_progress(0.0)
	else:
		_pending_setup = true


func _setup_layers() -> void:
	# 1. Crater Decal (alpha-feathered albedo + normal map).
	if crater_decal != null:
		if ResourceLoader.exists("res://assets/textures/custom/crater_decal_albedo.png"):
			crater_decal.texture_albedo = load("res://assets/textures/custom/crater_decal_albedo.png")
		if ResourceLoader.exists("res://assets/textures/custom/crater_decal_normal.png"):
			crater_decal.texture_normal = load("res://assets/textures/custom/crater_decal_normal.png")
		crater_decal.size = Vector3(_max_radius * 1.45, 2.2, _max_radius * 1.45)

	# 2. Translucent pale-gray daylight concrete dust pressure wave rings.
	_outer_mat = ShaderMaterial.new()
	_outer_mat.shader = RING_SHADER
	_outer_mat.set_shader_parameter("core_color", Color(0.86, 0.85, 0.82))
	_outer_mat.set_shader_parameter("outer_color", Color(0.58, 0.58, 0.56))
	_outer_mat.set_shader_parameter("ring_thickness", 0.22)
	_outer_mat.set_shader_parameter("alpha_strength", 0.50)
	if outer_ring != null:
		outer_ring.material_override = _outer_mat

	_inner_mat = ShaderMaterial.new()
	_inner_mat.shader = RING_SHADER
	_inner_mat.set_shader_parameter("core_color", Color(0.90, 0.88, 0.84))
	_inner_mat.set_shader_parameter("outer_color", Color(0.64, 0.63, 0.60))
	_inner_mat.set_shader_parameter("ring_thickness", 0.14)
	_inner_mat.set_shader_parameter("alpha_strength", 0.40)
	if inner_ring != null:
		inner_ring.material_override = _inner_mat

	# 3. 10 low-profile irregular matte dark-gray concrete/asphalt upturned chunks.
	if biomass_spikes != null and biomass_spikes.get_child_count() == 0:
		var chunk_mat: StandardMaterial3D = StandardMaterial3D.new()
		chunk_mat.albedo_color = Color(0.18, 0.19, 0.21, 1.0)
		chunk_mat.roughness = 0.92
		chunk_mat.metallic = 0.0
		chunk_mat.emission_enabled = false

		var count: int = 10
		for i in range(count):
			var angle: float = (float(i) / float(count)) * TAU + sin(float(i) * 2.3) * 0.22
			var r_dist: float = lerpf(1.0, 2.3, absf(sin(float(i) * 1.73)))
			var slab_h: float = lerpf(0.35, 0.72, absf(cos(float(i) * 2.11)))
			var slab_w: float = lerpf(0.44, 0.82, absf(sin(float(i) * 1.37 + 0.8)))
			var slab_d: float = lerpf(0.22, 0.36, absf(cos(float(i) * 3.07)))
			var target_y: float = -0.06
			var chunk: MeshInstance3D = MeshInstance3D.new()
			chunk.name = "ConcreteChunk_%d" % i
			chunk.mesh = _build_concrete_chunk_mesh(slab_w, slab_h, slab_d, float(i))
			chunk.position = Vector3(cos(angle) * r_dist, target_y, sin(angle) * r_dist)
			var outward_tilt: float = deg_to_rad(lerpf(28.0, 56.0, absf(cos(float(i) * 1.9))))
			chunk.rotation = Vector3(0.0, -angle + PI * 0.5, 0.0)
			chunk.rotate_object_local(Vector3.RIGHT, outward_tilt)
			var base_scale: Vector3 = Vector3(1.0, 1.0, 1.0)
			chunk.scale = base_scale
			chunk.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
			chunk.material_override = chunk_mat
			biomass_spikes.add_child(chunk)
			_chunk_nodes.append(chunk)
			_chunk_base_scales.append(base_scale)
			_chunk_base_y.append(target_y)

	# 4. Debris & dust burst particles.
	_setup_particle_bursts()

	# 5. Subtle shadowless daylight dust-scatter impact flash.
	if impact_flash != null:
		impact_flash.light_color = Color(0.96, 0.95, 0.92, 1.0)
		impact_flash.omni_range = 10.0
		impact_flash.shadow_enabled = false


func _build_concrete_chunk_mesh(width: float, height: float, depth: float, seed_val: float) -> ArrayMesh:
	# Irregular beveled wedge/slab prism resembling upturned broken asphalt/concrete.
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs: int = 6
	var base_ring: Array[Vector3] = []
	var top_ring: Array[Vector3] = []
	for i in range(segs):
		var a: float = (float(i) / float(segs)) * TAU
		var j_r: float = 0.82 + 0.30 * absf(sin(a * 2.0 + seed_val * 1.9))
		var bx: float = cos(a) * width * 0.5 * j_r
		var bz: float = sin(a) * depth * 0.5 * j_r
		var tx: float = bx * lerpf(0.58, 0.82, absf(cos(a + seed_val)))
		var tz: float = bz * lerpf(0.45, 0.72, absf(sin(a * 1.5 + seed_val)))
		var th: float = height * (0.72 + 0.42 * absf(sin(a * 1.7 + seed_val * 2.3)))
		base_ring.append(Vector3(bx, 0.0, bz))
		top_ring.append(Vector3(tx, th, tz))

	var top_center: Vector3 = Vector3(
		sin(seed_val * 2.7) * width * 0.08,
		height * 0.95,
		cos(seed_val * 1.3) * depth * 0.10
	)
	for i in range(segs):
		var n: int = (i + 1) % segs
		var u0: float = float(i) / float(segs)
		var u1: float = float(i + 1) / float(segs)
		# Side quad
		st.set_uv(Vector2(u0, 0.0))
		st.add_vertex(base_ring[i])
		st.set_uv(Vector2(u1, 0.0))
		st.add_vertex(base_ring[n])
		st.set_uv(Vector2(u1, 1.0))
		st.add_vertex(top_ring[n])

		st.set_uv(Vector2(u0, 0.0))
		st.add_vertex(base_ring[i])
		st.set_uv(Vector2(u1, 1.0))
		st.add_vertex(top_ring[n])
		st.set_uv(Vector2(u0, 1.0))
		st.add_vertex(top_ring[i])

		# Jagged beveled top cap
		st.set_uv(Vector2(u0, 1.0))
		st.add_vertex(top_ring[i])
		st.set_uv(Vector2(u1, 1.0))
		st.add_vertex(top_ring[n])
		st.set_uv(Vector2((u0 + u1) * 0.5, 0.5))
		st.add_vertex(top_center)

	st.generate_normals()
	return st.commit()


func _build_debris_shard_mesh() -> ArrayMesh:
	# Flat irregular broken asphalt/concrete shard so flying debris avoids uniform box silhouettes.
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var pts: Array[Vector2] = [
		Vector2(-0.11, -0.06),
		Vector2(0.03, -0.09),
		Vector2(0.12, -0.02),
		Vector2(0.08, 0.07),
		Vector2(-0.04, 0.08),
		Vector2(-0.12, 0.02),
	]
	var half_t: float = 0.032
	var top_verts: Array[Vector3] = []
	var bot_verts: Array[Vector3] = []
	for i in range(pts.size()):
		var p: Vector2 = pts[i]
		var jitter_t: float = 1.0 + 0.25 * sin(float(i) * 2.1)
		top_verts.append(Vector3(p.x * 0.88, half_t * jitter_t, p.y * 0.88))
		bot_verts.append(Vector3(p.x, -half_t, p.y))
	var top_c: Vector3 = Vector3(0.0, half_t * 1.15, 0.0)
	var bot_c: Vector3 = Vector3(0.0, -half_t * 1.1, 0.0)
	var count: int = pts.size()
	for i in range(count):
		var n: int = (i + 1) % count
		st.add_vertex(top_verts[i])
		st.add_vertex(top_verts[n])
		st.add_vertex(top_c)
		st.add_vertex(bot_verts[n])
		st.add_vertex(bot_verts[i])
		st.add_vertex(bot_c)
		st.add_vertex(bot_verts[i])
		st.add_vertex(bot_verts[n])
		st.add_vertex(top_verts[n])
		st.add_vertex(bot_verts[i])
		st.add_vertex(top_verts[n])
		st.add_vertex(top_verts[i])
	st.generate_normals()
	return st.commit()


func _setup_particle_bursts() -> void:
	if debris_particles != null and debris_particles.draw_pass_1 == null:
		var shard: ArrayMesh = _build_debris_shard_mesh()
		var cmat: StandardMaterial3D = StandardMaterial3D.new()
		cmat.albedo_color = Color(0.20, 0.21, 0.23, 1.0)
		cmat.roughness = 0.92
		cmat.metallic = 0.0
		shard.surface_set_material(0, cmat)

		var proc: ParticleProcessMaterial = ParticleProcessMaterial.new()
		proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
		proc.emission_ring_radius = 1.25
		proc.emission_ring_inner_radius = 0.25
		proc.emission_ring_height = 0.2
		proc.direction = Vector3(0.0, 1.0, 0.0)
		proc.spread = 66.0
		proc.initial_velocity_min = 6.0
		proc.initial_velocity_max = 13.5
		proc.gravity = Vector3(0.0, -26.0, 0.0)
		proc.angular_velocity_min = -240.0
		proc.angular_velocity_max = 240.0
		proc.scale_min = 0.35
		proc.scale_max = 1.10

		debris_particles.amount = 48
		debris_particles.lifetime = 0.90
		debris_particles.one_shot = true
		debris_particles.explosiveness = 0.94
		debris_particles.process_material = proc
		debris_particles.draw_pass_1 = shard

	if dust_particles != null and dust_particles.draw_pass_1 == null:
		var dg: Gradient = Gradient.new()
		dg.set_color(0, Color(1.0, 1.0, 1.0, 0.88))
		dg.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
		dg.add_point(0.35, Color(1.0, 1.0, 1.0, 0.36))
		var dtex: GradientTexture2D = GradientTexture2D.new()
		dtex.gradient = dg
		dtex.fill = GradientTexture2D.FILL_RADIAL
		dtex.fill_from = Vector2(0.5, 0.5)
		dtex.fill_to = Vector2(0.5, 0.0)
		dtex.width = 64
		dtex.height = 64

		var quad: QuadMesh = QuadMesh.new()
		quad.size = Vector2(2.8, 2.8)
		var dmat: StandardMaterial3D = StandardMaterial3D.new()
		dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		dmat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
		dmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		dmat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
		dmat.proximity_fade_enabled = true
		dmat.proximity_fade_distance = 1.4
		dmat.albedo_texture = dtex
		dmat.albedo_color = Color(1.0, 1.0, 1.0, 1.0)
		dmat.vertex_color_use_as_albedo = true
		quad.material = dmat

		var dproc: ParticleProcessMaterial = ParticleProcessMaterial.new()
		dproc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_RING
		dproc.emission_ring_radius = 1.4
		dproc.emission_ring_inner_radius = 0.35
		dproc.emission_ring_height = 0.45
		dproc.direction = Vector3(0.0, 0.38, 0.0)
		dproc.spread = 88.0
		dproc.initial_velocity_min = 3.4
		dproc.initial_velocity_max = 8.4
		dproc.damping_min = 2.8
		dproc.damping_max = 4.6
		dproc.gravity = Vector3(0.0, 0.65, 0.0)
		dproc.scale_min = 0.75
		dproc.scale_max = 1.85
		var grad: Gradient = Gradient.new()
		grad.set_color(0, Color(0.70, 0.69, 0.66, 0.48))
		grad.set_color(1, Color(0.62, 0.63, 0.65, 0.0))
		grad.add_point(0.38, Color(0.66, 0.66, 0.65, 0.32))
		var gtex: GradientTexture1D = GradientTexture1D.new()
		gtex.gradient = grad
		dproc.color_ramp = gtex

		dust_particles.position = Vector3(0.0, 0.55, 0.0)
		dust_particles.amount = 42
		dust_particles.lifetime = 1.25
		dust_particles.one_shot = true
		dust_particles.explosiveness = 0.92
		dust_particles.process_material = dproc
		dust_particles.draw_pass_1 = quad


func _trigger_burst() -> void:
	_burst_count += 1
	if debris_particles != null:
		debris_particles.restart()
		debris_particles.emitting = true
	if dust_particles != null:
		dust_particles.restart()
		dust_particles.emitting = true


func _process(delta: float) -> void:
	_elapsed += minf(delta, 0.05)
	var t_ring := clampf(_elapsed / _duration, 0.0, 1.0)
	_apply_progress(t_ring)
	if _elapsed >= _crater_duration:
		queue_free()


func _apply_progress(t_ring: float) -> void:
	var ease_out := 1.0 - pow(1.0 - t_ring, 3.0)
	var radius := lerpf(1.2, _max_radius * 1.45, ease_out)
	var ring_visible := t_ring < 1.0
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

	# Concrete slabs heave upward in 0.09s, hold along crater lip, then settle out cleanly.
	var chunk_pop: float = 0.0
	if _elapsed < 0.09:
		chunk_pop = ease(clampf(_elapsed / 0.09, 0.0, 1.0), 0.35)
	elif _elapsed < _crater_duration - 1.4:
		chunk_pop = 1.0
	else:
		var retract_t: float = clampf((_elapsed - (_crater_duration - 1.4)) / 1.4, 0.0, 1.0)
		chunk_pop = 1.0 - retract_t * retract_t
	var impact_scale: float = lerpf(0.75, 1.12, _impact_ratio)
	for i in range(_chunk_nodes.size()):
		var chunk_node: MeshInstance3D = _chunk_nodes[i]
		if not is_instance_valid(chunk_node):
			continue
		var base_s: Vector3 = _chunk_base_scales[i]
		var target_y: float = _chunk_base_y[i]
		var pop_y: float = maxf(chunk_pop, 0.001) * impact_scale
		chunk_node.scale = Vector3(base_s.x * impact_scale, base_s.y * pop_y, base_s.z * impact_scale)
		chunk_node.position.y = lerpf(target_y - 0.35, target_y, chunk_pop)
	if biomass_spikes != null:
		biomass_spikes.visible = chunk_pop > 0.01

	# Impact flash decays sharply over 0.30s (subtle daylight dust scatter).
	if impact_flash != null:
		var ft: float = clampf(1.0 - _elapsed / 0.30, 0.0, 1.0)
		impact_flash.light_energy = 1.2 * _impact_ratio * _comfort_scale * ft * ft

	# Crater decal stays bold for ~2.5s then fades smoothly out by 4.6s.
	if crater_decal != null:
		var fade_t := clampf((_elapsed - (_crater_duration - 1.8)) / 1.8, 0.0, 1.0)
		crater_decal.modulate = Color(1.0, 1.0, 1.0, 1.0 - fade_t)
