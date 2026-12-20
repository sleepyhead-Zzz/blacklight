class_name BiomassTrail
extends MeshInstance3D

## Procedural organic crimson/dark-black biomass ribbon trail rendered via ImmediateMesh.
## Preserves top_level IDENTITY contract & _points telemetry while upgrading visuals with
## biomass_trail.gdshader and subtle trailing crimson ember particles.

const TRAIL_SHADER: Shader = preload("res://shaders/biomass_trail.gdshader")

@export var min_emit_speed: float = 8.5
@export var max_points: int = 32
@export var point_lifetime: float = 0.36
@export var min_sample_distance: float = 0.20
@export var teleport_reset_distance: float = 4.0
@export var trail_back_offset: float = 0.42
@export var base_width: float = 0.26
@export var max_width: float = 0.48
@export var core_color: Color = Color(0.46, 0.42, 0.42, 0.72)
@export var mid_color: Color = Color(0.26, 0.13, 0.13, 0.48)
@export var tail_color: Color = Color(0.20, 0.21, 0.23, 0.0)

var _immediate_mesh: ImmediateMesh
var _points: Array[Dictionary] = []
var _current_state: StringName = &"IdleState"
var _total_speed: float = 0.0
var _last_emitter_pos: Vector3 = Vector3.ZERO
var _move_dir: Vector3 = Vector3.FORWARD
var _has_last_pos: bool = false
var _ember_particles: GPUParticles3D


func _ready() -> void:
	top_level = true
	global_transform = Transform3D.IDENTITY
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_immediate_mesh = ImmediateMesh.new()
	mesh = _immediate_mesh

	var mat := ShaderMaterial.new()
	mat.shader = TRAIL_SHADER
	material_override = mat

	_setup_embers()

	if GameEventBus.instance != null:
		if not GameEventBus.instance.player_state_changed.is_connected(_on_player_state_changed):
			GameEventBus.instance.player_state_changed.connect(_on_player_state_changed)
		if not GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			GameEventBus.instance.player_telemetry_updated.connect(_on_player_telemetry_updated)


func _setup_embers() -> void:
	_ember_particles = GPUParticles3D.new()
	_ember_particles.name = "BiomassEmbers"
	_ember_particles.amount = 24
	_ember_particles.lifetime = 0.45
	_ember_particles.emitting = false
	_ember_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var g: Gradient = Gradient.new()
	g.set_color(0, Color(0.76, 0.74, 0.75, 0.85))
	g.set_color(1, Color(0.28, 0.29, 0.31, 0.0))
	g.add_point(0.35, Color(0.50, 0.49, 0.52, 0.48))
	var spark_tex: GradientTexture2D = GradientTexture2D.new()
	spark_tex.gradient = g
	spark_tex.fill = GradientTexture2D.FILL_RADIAL
	spark_tex.fill_from = Vector2(0.5, 0.5)
	spark_tex.fill_to = Vector2(0.5, 0.0)
	spark_tex.width = 32
	spark_tex.height = 32

	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(0.09, 0.09)
	var emat: StandardMaterial3D = StandardMaterial3D.new()
	emat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	emat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	emat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	emat.albedo_texture = spark_tex
	emat.albedo_color = Color(0.55, 0.53, 0.55, 0.55)
	quad.material = emat
	_ember_particles.draw_pass_1 = quad

	var proc := ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 0.25
	proc.direction = Vector3(0.0, 0.6, 0.0)
	proc.spread = 80.0
	proc.initial_velocity_min = 0.8
	proc.initial_velocity_max = 2.6
	proc.gravity = Vector3(0.0, 1.4, 0.0)
	proc.scale_min = 0.5
	proc.scale_max = 1.3
	_ember_particles.process_material = proc
	add_child(_ember_particles)


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.player_state_changed.is_connected(_on_player_state_changed):
			GameEventBus.instance.player_state_changed.disconnect(_on_player_state_changed)
		if GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			GameEventBus.instance.player_telemetry_updated.disconnect(_on_player_telemetry_updated)


func _on_player_state_changed(_previous_state: StringName, current_state: StringName) -> void:
	_current_state = current_state


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	_total_speed = float(telemetry.get("total_speed", telemetry.get("horizontal_speed", 0.0)))


func _is_trail_active() -> bool:
	if _current_state == &"AirDashState":
		return true
	if _current_state == &"SprintState" or _current_state == &"WallSprintState" or _current_state == &"GlideState":
		return _total_speed >= min_emit_speed
	return false


func clear_trail() -> void:
	_points.clear()
	_has_last_pos = false
	if _immediate_mesh != null:
		_immediate_mesh.clear_surfaces()


func _process(delta: float) -> void:
	var parent_3d := get_parent() as Node3D
	if parent_3d == null or _immediate_mesh == null:
		return

	var raw_pos := parent_3d.global_position
	if _has_last_pos:
		var delta_vec := raw_pos - _last_emitter_pos
		var dist := delta_vec.length()
		if dist > teleport_reset_distance:
			clear_trail()
		elif dist > 0.005:
			_move_dir = delta_vec / dist
	_last_emitter_pos = raw_pos
	_has_last_pos = true

	var emitter_pos := raw_pos - _move_dir * trail_back_offset
	var active := _is_trail_active()

	if _ember_particles != null:
		_ember_particles.global_position = emitter_pos
		_ember_particles.emitting = active

	var age_scale := 1.0 if active else 2.2
	var i := _points.size() - 1
	while i >= 0:
		_points[i]["age"] = float(_points[i]["age"]) + delta * age_scale
		if float(_points[i]["age"]) >= point_lifetime:
			_points.remove_at(i)
		i -= 1

	if active:
		var speed_ratio := clampf((_total_speed - min_emit_speed) / 16.0, 0.0, 1.0)
		if _current_state == &"AirDashState":
			speed_ratio = 1.0
		var sample_width := lerpf(base_width, max_width, speed_ratio)
		var should_append := _points.is_empty()
		if not should_append:
			var last_pos: Vector3 = _points[_points.size() - 1]["pos"]
			should_append = last_pos.distance_to(emitter_pos) >= min_sample_distance
		if should_append:
			_points.append({
				"pos": emitter_pos,
				"age": 0.0,
				"width": sample_width,
				"intensity": lerpf(0.65, 1.0, speed_ratio),
			})
			while _points.size() > max_points:
				_points.remove_at(0)

	_rebuild_mesh()


func _rebuild_mesh() -> void:
	_immediate_mesh.clear_surfaces()
	var count := _points.size()
	if count < 2:
		return

	var viewport := get_viewport()
	var cam: Camera3D = viewport.get_camera_3d() if viewport != null else null
	var last_pt_pos: Vector3 = _points[count - 1]["pos"]
	var cam_pos: Vector3 = cam.global_position if cam != null else (last_pt_pos + Vector3(0.0, 2.0, 5.0))

	_immediate_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	for idx in range(count):
		var pt: Dictionary = _points[idx]
		var pos: Vector3 = pt["pos"]
		var age_t := clampf(float(pt["age"]) / maxf(point_lifetime, 0.01), 0.0, 1.0)
		var intensity: float = float(pt["intensity"])

		var tangent: Vector3
		if idx == 0:
			tangent = (_points[1]["pos"] - pos).normalized()
		elif idx == count - 1:
			tangent = (pos - _points[idx - 1]["pos"]).normalized()
		else:
			tangent = (_points[idx + 1]["pos"] - _points[idx - 1]["pos"]).normalized()

		if tangent.length_squared() < 0.0001:
			tangent = Vector3.FORWARD

		var to_cam := (cam_pos - pos).normalized()
		var side := tangent.cross(to_cam)
		if side.length_squared() < 0.0001:
			side = Vector3.RIGHT
		else:
			side = side.normalized()

		var tail_taper := pow(clampf(1.0 - age_t, 0.0, 1.0), 1.1)
		var from_head := float(count - 1 - idx)
		var head_taper := clampf(from_head / 3.0, 0.14, 1.0)
		var half_w := float(pt["width"]) * 0.5 * tail_taper * head_taper

		var col: Color
		if age_t < 0.35:
			col = core_color.lerp(mid_color, age_t / 0.35)
		else:
			col = mid_color.lerp(tail_color, (age_t - 0.35) / 0.65)
		col.a *= intensity * (1.0 - age_t) * clampf(from_head / 2.0, 0.3, 1.0)

		var u := float(idx) / float(count - 1)
		_immediate_mesh.surface_set_color(col)
		_immediate_mesh.surface_set_uv(Vector2(u, 0.0))
		_immediate_mesh.surface_add_vertex(pos - side * half_w)
		_immediate_mesh.surface_set_color(col)
		_immediate_mesh.surface_set_uv(Vector2(u, 1.0))
		_immediate_mesh.surface_add_vertex(pos + side * half_w)
	_immediate_mesh.surface_end()
