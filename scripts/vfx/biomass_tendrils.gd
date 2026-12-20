class_name BiomassTendrils
extends Node3D

## EventBus-driven erupting dark-crimson organic biomass tendrils attached to hero skeleton bones.
## Purely visual (zero colliders). Automatically compensates for Mixamo 0.01 cm->m root scale.

const TENDRIL_SHADER: Shader = preload("res://shaders/biomass_tendril.gdshader")

@export var idle_erupt: float = 0.0
@export var move_erupt: float = 0.0
@export var sprint_erupt: float = 0.0
@export var wall_sprint_erupt: float = 0.0
@export var glide_erupt: float = 0.0
@export var air_dash_erupt: float = 0.38
@export var heavy_land_flare: float = 0.42
@export var lerp_speed: float = 7.5

var _attachments: Array[BoneAttachment3D] = []
var _materials: Array[ShaderMaterial] = []
var _current_state: StringName = &"IdleState"
var _horizontal_speed: float = 0.0
var _erupt_value: float = 0.0
var _erupt_override: float = -1.0
var _land_flare: float = 0.0
var _skeleton: Skeleton3D


func _ready() -> void:
	if GameEventBus.instance != null:
		if not GameEventBus.instance.player_state_changed.is_connected(_on_player_state_changed):
			GameEventBus.instance.player_state_changed.connect(_on_player_state_changed)
		if not GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			GameEventBus.instance.player_telemetry_updated.connect(_on_player_telemetry_updated)
		if not GameEventBus.instance.player_heavy_landed.is_connected(_on_player_heavy_landed):
			GameEventBus.instance.player_heavy_landed.connect(_on_player_heavy_landed)


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.player_state_changed.is_connected(_on_player_state_changed):
			GameEventBus.instance.player_state_changed.disconnect(_on_player_state_changed)
		if GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			GameEventBus.instance.player_telemetry_updated.disconnect(_on_player_telemetry_updated)
		if GameEventBus.instance.player_heavy_landed.is_connected(_on_player_heavy_landed):
			GameEventBus.instance.player_heavy_landed.disconnect(_on_player_heavy_landed)


func bind_skeleton(skel: Skeleton3D) -> void:
	if skel == null or _skeleton == skel:
		return
	_skeleton = skel
	_clear_attachments()

	# Bone spec: suffix, length (meters), base_radius (meters), local rotation Euler (deg), phase.
	var specs: Array[Dictionary] = [
		{"bone": "Spine2", "len": 1.18, "rad": 0.068, "rot": Vector3(-135.0, -28.0, 12.0), "pos": Vector3(-0.14, 0.14, -0.14), "phase": 0.0},
		{"bone": "Spine2", "len": 1.24, "rad": 0.072, "rot": Vector3(-138.0, 26.0, -10.0), "pos": Vector3(0.14, 0.14, -0.14), "phase": 1.4},
		{"bone": "Spine2", "len": 0.96, "rad": 0.056, "rot": Vector3(-156.0, -52.0, 22.0), "pos": Vector3(-0.18, 0.06, -0.12), "phase": 2.7},
		{"bone": "Spine2", "len": 0.98, "rad": 0.058, "rot": Vector3(-154.0, 54.0, -22.0), "pos": Vector3(0.18, 0.06, -0.12), "phase": 4.1},
		{"bone": "LeftShoulder", "len": 0.84, "rad": 0.052, "rot": Vector3(-118.0, -64.0, 32.0), "pos": Vector3(-0.08, 0.08, -0.06), "phase": 0.8},
		{"bone": "RightShoulder", "len": 0.84, "rad": 0.052, "rot": Vector3(-118.0, 64.0, -32.0), "pos": Vector3(0.08, 0.08, -0.06), "phase": 2.2},
		{"bone": "LeftForeArm", "len": 0.72, "rad": 0.044, "rot": Vector3(-148.0, -26.0, 18.0), "pos": Vector3(-0.03, 0.08, -0.03), "phase": 3.5},
		{"bone": "RightForeArm", "len": 0.72, "rad": 0.044, "rot": Vector3(-148.0, 26.0, -18.0), "pos": Vector3(0.03, 0.08, -0.03), "phase": 5.0},
	]

	for i in range(specs.size()):
		var sp := specs[i]
		var bone_name := _find_bone_name(skel, String(sp["bone"]))
		if bone_name.is_empty():
			continue

		var attach := BoneAttachment3D.new()
		attach.name = "TendrilAttach_%d" % i
		attach.bone_name = bone_name
		skel.add_child(attach)
		_attachments.append(attach)

		# Compensate Mixamo 0.01 scale if present so meshes stay in real human meters.
		var holder := Node3D.new()
		holder.name = "TendrilScaleComp_%d" % i
		holder.scale = _compute_inverse_scale_compensation(skel)
		attach.add_child(holder)

		var mi := MeshInstance3D.new()
		mi.name = "BiomassTendril_%d" % i
		mi.mesh = _build_curved_tendril_mesh(float(sp["len"]), float(sp["rad"]), float(sp["phase"]))
		mi.position = sp["pos"]
		mi.rotation_degrees = sp["rot"]
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		var mat: ShaderMaterial = ShaderMaterial.new()
		mat.shader = TENDRIL_SHADER
		mat.set_shader_parameter("phase_offset", float(sp["phase"]))
		mat.set_shader_parameter("erupt_factor", _erupt_value)
		mi.material_override = mat
		holder.add_child(mi)
		_materials.append(mat)
		attach.visible = _erupt_value > 0.02


func set_erupt_override(value: float) -> void:
	_erupt_override = value
	if value >= 0.0:
		_erupt_value = clampf(value, 0.0, 1.35)
		var is_vis: bool = _erupt_value > 0.02
		for attach in _attachments:
			if is_instance_valid(attach):
				attach.visible = is_vis
		for mat in _materials:
			mat.set_shader_parameter("erupt_factor", _erupt_value)


func trigger_flare(intensity: float = 1.0) -> void:
	_land_flare = maxf(_land_flare, clampf(intensity, 0.3, 1.3))


func _compute_inverse_scale_compensation(skel: Skeleton3D) -> Vector3:
	var s: Vector3 = skel.global_transform.basis.get_scale()
	var avg: float = (absf(s.x) + absf(s.y) + absf(s.z)) / 3.0
	if avg > 0.0001 and absf(avg - 1.0) > 0.01:
		return Vector3.ONE / avg
	return Vector3.ONE


func _find_bone_name(skel: Skeleton3D, suffix: String) -> String:
	for i in range(skel.get_bone_count()):
		var bname := skel.get_bone_name(i)
		if bname == suffix or bname.ends_with(":" + suffix) or bname.ends_with("_" + suffix):
			return bname
	return ""


func _clear_attachments() -> void:
	for a in _attachments:
		if is_instance_valid(a):
			a.queue_free()
	_attachments.clear()
	_materials.clear()


func _build_curved_tendril_mesh(length: float, base_radius: float, phase: float) -> ArrayMesh:
	var segs_len := 10
	var segs_rad := 6
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var rings: Array[Array] = []
	for iy in range(segs_len + 1):
		var t := float(iy) / float(segs_len)
		# Organic whip taper & subtle arch curvature.
		var r := base_radius * pow(1.0 - t, 1.35) + 0.003 * (1.0 - t)
		var curve_x := sin(t * 2.6 + phase * 0.5) * length * 0.12 * t
		var curve_z := -pow(t, 1.8) * length * 0.24
		var center := Vector3(curve_x, t * length, curve_z)
		var ring: Array[Vector3] = []
		for ir in range(segs_rad):
			var ang := (float(ir) / float(segs_rad)) * TAU
			var rib := 1.0 + 0.22 * sin(ang * 3.0 + t * 8.0)
			ring.append(center + Vector3(cos(ang) * r * rib, 0.0, sin(ang) * r * rib))
		rings.append(ring)

	for iy in range(segs_len):
		var t0 := float(iy) / float(segs_len)
		var t1 := float(iy + 1) / float(segs_len)
		for ir in range(segs_rad):
			var ir_next := (ir + 1) % segs_rad
			var u0 := float(ir) / float(segs_rad)
			var u1 := float(ir + 1) / float(segs_rad)

			var a: Vector3 = rings[iy][ir]
			var b: Vector3 = rings[iy][ir_next]
			var c: Vector3 = rings[iy + 1][ir_next]
			var d: Vector3 = rings[iy + 1][ir]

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


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	_horizontal_speed = float(telemetry.get("horizontal_speed", 0.0))


func _on_player_heavy_landed(_world_position: Vector3, impact_ratio: float) -> void:
	trigger_flare(lerpf(0.55, 1.0, clampf(impact_ratio, 0.0, 1.0)))


func _process(delta: float) -> void:
	_land_flare = maxf(_land_flare - delta * 4.0, 0.0)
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
			&"ChargeJumpState":
				target = 0.0
	target = maxf(target, _land_flare * heavy_land_flare)

	var weight: float = 1.0 - exp(-lerp_speed * delta)
	_erupt_value = lerpf(_erupt_value, target, weight)
	if target == 0.0 and _erupt_value < 0.005:
		_erupt_value = 0.0
	var is_vis: bool = _erupt_value > 0.02
	for attach in _attachments:
		if is_instance_valid(attach):
			attach.visible = is_vis
	for mat in _materials:
		mat.set_shader_parameter("erupt_factor", _erupt_value)
