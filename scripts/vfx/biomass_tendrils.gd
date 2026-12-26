class_name BiomassTendrils
extends Node3D

## EventBus-driven erupting dark-crimson organic biomass tendrils attached to hero skeleton bones.
## Purely visual (zero colliders). Supports BOTH Rigify DEF-* bones (DEF-spine.002, DEF-shoulder.L/R,
## DEF-upper_arm.L/R, DEF-forearm.L/R) AND Mixamo bone names so 8/8 tendrils bind cleanly.
## Keeps intensity strictly 0.0 during idle/move/sprint/wall/glide, flaring cleanly (0.25-0.45s) on
## AirDash / Consume / Devastator / extreme heavy landings. Zero RID leaks on _exit_tree().

const TENDRIL_SHADER_PATH: String = "res://shaders/biomass_tendril.gdshader"

@export var idle_erupt: float = 0.0
@export var move_erupt: float = 0.0
@export var sprint_erupt: float = 0.0
@export var wall_sprint_erupt: float = 0.0
@export var glide_erupt: float = 0.0
@export var air_dash_erupt: float = 0.72
@export var consume_flare_intensity: float = 0.88
@export var devastator_flare_intensity: float = 1.0
@export var extreme_heavy_land_threshold: float = 0.65
@export var heavy_land_flare: float = 0.92
@export var rise_lerp_speed: float = 18.0
@export var fall_lerp_speed: float = 10.5

var _tendril_shader: Shader = null
var _attachments: Array[BoneAttachment3D] = []
var _materials: Array[ShaderMaterial] = []
var _current_state: StringName = &"IdleState"
var _horizontal_speed: float = 0.0
var _erupt_value: float = 0.0
var _erupt_override: float = -1.0
var _flare_timer: float = 0.0
var _flare_duration: float = 0.35
var _flare_peak: float = 0.0
var _skeleton: Skeleton3D = null


func _ready() -> void:
	if GameEventBus.instance != null:
		var bus: GameEventBus = GameEventBus.instance
		if not bus.player_state_changed.is_connected(_on_player_state_changed):
			bus.player_state_changed.connect(_on_player_state_changed)
		if not bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			bus.player_telemetry_updated.connect(_on_player_telemetry_updated)
		if not bus.player_heavy_landed.is_connected(_on_player_heavy_landed):
			bus.player_heavy_landed.connect(_on_player_heavy_landed)
		if not bus.entity_consumed.is_connected(_on_entity_consumed):
			bus.entity_consumed.connect(_on_entity_consumed)
		if not bus.devastator_triggered.is_connected(_on_devastator_triggered):
			bus.devastator_triggered.connect(_on_devastator_triggered)


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		var bus: GameEventBus = GameEventBus.instance
		if bus.player_state_changed.is_connected(_on_player_state_changed):
			bus.player_state_changed.disconnect(_on_player_state_changed)
		if bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			bus.player_telemetry_updated.disconnect(_on_player_telemetry_updated)
		if bus.player_heavy_landed.is_connected(_on_player_heavy_landed):
			bus.player_heavy_landed.disconnect(_on_player_heavy_landed)
		if bus.entity_consumed.is_connected(_on_entity_consumed):
			bus.entity_consumed.disconnect(_on_entity_consumed)
		if bus.devastator_triggered.is_connected(_on_devastator_triggered):
			bus.devastator_triggered.disconnect(_on_devastator_triggered)
	_clear_attachments()
	_tendril_shader = null
	_skeleton = null


func bind_skeleton(skel: Skeleton3D) -> void:
	if skel == null or _skeleton == skel:
		return
	_skeleton = skel
	_clear_attachments()

	if _tendril_shader == null and ResourceLoader.exists(TENDRIL_SHADER_PATH):
		_tendril_shader = ResourceLoader.load(TENDRIL_SHADER_PATH) as Shader

	# 8 dual-rig bone specs supporting BOTH Rigify DEF-* and Mixamo skeletons.
	var specs: Array[Dictionary] = [
		{
			"bones": PackedStringArray(["DEF-spine.002", "DEF-spine.003", "Spine2", "Spine1"]),
			"len": 1.18, "rad": 0.068, "rot": Vector3(-135.0, -28.0, 12.0), "pos": Vector3(-0.14, 0.14, -0.14), "phase": 0.0,
		},
		{
			"bones": PackedStringArray(["DEF-spine.002", "DEF-spine.003", "Spine2", "Spine1"]),
			"len": 1.24, "rad": 0.072, "rot": Vector3(-138.0, 26.0, -10.0), "pos": Vector3(0.14, 0.14, -0.14), "phase": 1.4,
		},
		{
			"bones": PackedStringArray(["DEF-shoulder.L", "LeftShoulder"]),
			"len": 0.88, "rad": 0.054, "rot": Vector3(-118.0, -64.0, 32.0), "pos": Vector3(-0.08, 0.08, -0.06), "phase": 0.8,
		},
		{
			"bones": PackedStringArray(["DEF-shoulder.R", "RightShoulder"]),
			"len": 0.88, "rad": 0.054, "rot": Vector3(-118.0, 64.0, -32.0), "pos": Vector3(0.08, 0.08, -0.06), "phase": 2.2,
		},
		{
			"bones": PackedStringArray(["DEF-upper_arm.L", "LeftArm", "DEF-shoulder.L", "LeftShoulder"]),
			"len": 0.82, "rad": 0.050, "rot": Vector3(-148.0, -48.0, 22.0), "pos": Vector3(-0.05, 0.06, -0.05), "phase": 2.7,
		},
		{
			"bones": PackedStringArray(["DEF-upper_arm.R", "RightArm", "DEF-shoulder.R", "RightShoulder"]),
			"len": 0.82, "rad": 0.050, "rot": Vector3(-148.0, 48.0, -22.0), "pos": Vector3(0.05, 0.06, -0.05), "phase": 4.1,
		},
		{
			"bones": PackedStringArray(["DEF-forearm.L", "LeftForeArm"]),
			"len": 0.72, "rad": 0.044, "rot": Vector3(-148.0, -26.0, 18.0), "pos": Vector3(-0.03, 0.08, -0.03), "phase": 3.5,
		},
		{
			"bones": PackedStringArray(["DEF-forearm.R", "RightForeArm"]),
			"len": 0.72, "rad": 0.044, "rot": Vector3(-148.0, 26.0, -18.0), "pos": Vector3(0.03, 0.08, -0.03), "phase": 5.0,
		},
	]

	var inv_scale: Vector3 = _compute_inverse_scale_compensation(skel)
	for i: int in range(specs.size()):
		var sp: Dictionary = specs[i]
		var candidates: PackedStringArray = sp["bones"] as PackedStringArray
		var bone_name: String = _find_bone_name_candidates(skel, candidates)
		if bone_name.is_empty():
			continue

		var attach: BoneAttachment3D = BoneAttachment3D.new()
		attach.name = "TendrilAttach_%d" % i
		attach.bone_name = bone_name
		skel.add_child(attach)
		_attachments.append(attach)

		# Compensate Mixamo 0.01 scale if present so meshes stay in real human meters.
		var holder: Node3D = Node3D.new()
		holder.name = "TendrilScaleComp_%d" % i
		holder.scale = inv_scale
		attach.add_child(holder)

		var mi: MeshInstance3D = MeshInstance3D.new()
		mi.name = "BiomassTendril_%d" % i
		mi.mesh = _build_curved_tendril_mesh(float(sp["len"]), float(sp["rad"]), float(sp["phase"]))
		mi.position = sp["pos"] as Vector3
		mi.rotation_degrees = sp["rot"] as Vector3
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		if _tendril_shader != null:
			var mat: ShaderMaterial = ShaderMaterial.new()
			mat.shader = _tendril_shader
			mat.set_shader_parameter("phase_offset", float(sp["phase"]))
			mat.set_shader_parameter("erupt_factor", _erupt_value)
			mi.material_override = mat
			_materials.append(mat)
		holder.add_child(mi)
		attach.visible = _erupt_value > 0.02


func get_bound_tendril_count() -> int:
	return _attachments.size()


func get_erupt_value() -> float:
	return _erupt_value


func set_erupt_override(value: float) -> void:
	_erupt_override = value
	if value >= 0.0:
		_erupt_value = clampf(value, 0.0, 1.35)
		var is_vis: bool = _erupt_value > 0.02
		for attach: BoneAttachment3D in _attachments:
			if is_instance_valid(attach):
				attach.visible = is_vis
		for mat: ShaderMaterial in _materials:
			if mat != null:
				mat.set_shader_parameter("erupt_factor", _erupt_value)


func trigger_flare(intensity: float = 1.0, duration: float = 0.35) -> void:
	var clamped_dur: float = clampf(duration, 0.25, 0.45)
	_flare_duration = maxf(_flare_duration, clamped_dur) if _flare_timer > 0.0 else clamped_dur
	_flare_timer = maxf(_flare_timer, clamped_dur)
	_flare_peak = maxf(_flare_peak, clampf(intensity, 0.35, 1.3))


func _compute_inverse_scale_compensation(skel: Skeleton3D) -> Vector3:
	var s: Vector3 = skel.global_transform.basis.get_scale()
	var avg: float = (absf(s.x) + absf(s.y) + absf(s.z)) / 3.0
	if avg > 0.0001 and absf(avg - 1.0) > 0.01:
		return Vector3.ONE / avg
	return Vector3.ONE


func _find_bone_name_candidates(skel: Skeleton3D, candidates: PackedStringArray) -> String:
	for cand: String in candidates:
		var exact_idx: int = skel.find_bone(cand)
		if exact_idx != -1:
			return skel.get_bone_name(exact_idx)
	for cand: String in candidates:
		var cand_low: String = cand.to_lower()
		for i: int in range(skel.get_bone_count()):
			var bname: String = skel.get_bone_name(i)
			var blow: String = bname.to_lower()
			if blow == cand_low or blow.ends_with(":" + cand_low) or blow.ends_with("_" + cand_low) or blow.ends_with("." + cand_low):
				return bname
	return ""


func _clear_attachments() -> void:
	for mat: ShaderMaterial in _materials:
		if mat != null:
			mat.shader = null
	_materials.clear()
	for a: BoneAttachment3D in _attachments:
		if is_instance_valid(a):
			a.queue_free()
	_attachments.clear()


func _build_curved_tendril_mesh(length: float, base_radius: float, phase: float) -> ArrayMesh:
	var segs_len: int = 10
	var segs_rad: int = 6
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var rings: Array[Array] = []
	for iy: int in range(segs_len + 1):
		var t: float = float(iy) / float(segs_len)
		# Organic whip taper & subtle arch curvature.
		var r: float = base_radius * pow(1.0 - t, 1.35) + 0.003 * (1.0 - t)
		var curve_x: float = sin(t * 2.6 + phase * 0.5) * length * 0.12 * t
		var curve_z: float = -pow(t, 1.8) * length * 0.24
		var center: Vector3 = Vector3(curve_x, t * length, curve_z)
		var ring: Array[Vector3] = []
		for ir: int in range(segs_rad):
			var ang: float = (float(ir) / float(segs_rad)) * TAU
			var rib: float = 1.0 + 0.22 * sin(ang * 3.0 + t * 8.0)
			ring.append(center + Vector3(cos(ang) * r * rib, 0.0, sin(ang) * r * rib))
		rings.append(ring)

	for iy: int in range(segs_len):
		var t0: float = float(iy) / float(segs_len)
		var t1: float = float(iy + 1) / float(segs_len)
		for ir: int in range(segs_rad):
			var ir_next: int = (ir + 1) % segs_rad
			var u0: float = float(ir) / float(segs_rad)
			var u1: float = float(ir + 1) / float(segs_rad)

			var a: Vector3 = rings[iy][ir] as Vector3
			var b: Vector3 = rings[iy][ir_next] as Vector3
			var c: Vector3 = rings[iy + 1][ir_next] as Vector3
			var d: Vector3 = rings[iy + 1][ir] as Vector3

			st.set_uv(Vector2(u0, t0))
			st.add_vertex(a)
			st.set_uv(Vector2(u1, t0))
			st.add_vertex(b)
			st.set_uv(Vector2(u1, t1))
			st.add_vertex(c)

			st.set_uv(Vector2(u0, t0))
			st.add_vertex(a)
			st.set_uv(Vector2(u1, t1))
			st.add_vertex(c)
			st.set_uv(Vector2(u0, t1))
			st.add_vertex(d)

	st.generate_normals()
	return st.commit()


func _on_player_state_changed(_previous_state: StringName, current_state: StringName) -> void:
	_current_state = current_state
	if current_state == &"AirDashState":
		trigger_flare(air_dash_erupt, 0.30)
	elif current_state == &"ConsumeState":
		trigger_flare(consume_flare_intensity, 0.38)


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	_horizontal_speed = float(telemetry.get("horizontal_speed", 0.0))


func _on_player_heavy_landed(_world_position: Vector3, impact_ratio: float) -> void:
	var ratio: float = clampf(impact_ratio, 0.0, 1.0)
	if ratio >= extreme_heavy_land_threshold:
		var norm: float = clampf((ratio - extreme_heavy_land_threshold) / maxf(1.0 - extreme_heavy_land_threshold, 0.01), 0.0, 1.0)
		trigger_flare(lerpf(0.65, heavy_land_flare, norm), 0.36)


func _on_entity_consumed(
	_consumer: Node,
	_victim_archetype: StringName,
	_disguise_id: StringName,
	_heal_amount: float,
	_was_stealth: bool,
	_web_node_id: StringName
) -> void:
	trigger_flare(consume_flare_intensity, 0.38)


func _on_devastator_triggered(_devastator_id: StringName, _world_pos: Vector3, _radius: float) -> void:
	trigger_flare(devastator_flare_intensity, 0.45)


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	var flare_val: float = 0.0
	if _flare_timer > 0.0:
		_flare_timer = maxf(_flare_timer - dt, 0.0)
		var rem_ratio: float = clampf(_flare_timer / maxf(_flare_duration, 0.01), 0.0, 1.0)
		flare_val = _flare_peak * pow(rem_ratio, 0.65)
		if _flare_timer <= 0.0:
			_flare_peak = 0.0

	var target: float = idle_erupt
	if _erupt_override >= 0.0:
		target = _erupt_override
	else:
		match _current_state:
			&"MoveState":
				target = move_erupt
			&"SprintState":
				target = sprint_erupt
			&"WallSprintState":
				target = wall_sprint_erupt
			&"GlideState":
				target = glide_erupt
			&"AirDashState":
				target = air_dash_erupt
			&"ConsumeState":
				target = consume_flare_intensity
			_:
				target = 0.0
		target = maxf(target, flare_val)

	var speed: float = rise_lerp_speed if target > _erupt_value else fall_lerp_speed
	var weight: float = 1.0 - exp(-speed * dt)
	_erupt_value = lerpf(_erupt_value, target, weight)
	if target == 0.0 and _erupt_value < 0.005:
		_erupt_value = 0.0

	var is_vis: bool = _erupt_value > 0.02
	for attach: BoneAttachment3D in _attachments:
		if is_instance_valid(attach):
			attach.visible = is_vis
	for mat: ShaderMaterial in _materials:
		if mat != null:
			mat.set_shader_parameter("erupt_factor", _erupt_value)
