class_name PlayerVisualController
extends Node3D

## EventBus-driven visual controller attached to BodyPivot/VisualRoot.
## Drives rigged Skeleton3D + AnimationPlayer blending, Alex Mercer hood/coat-tail accessories,
## viral suit vein emission, erupting BiomassTendrils, and secondary lean/squash on ModelSlot.
## Never overwrites VisualRoot's own transform (owned by GlideState & WallSprintState).

const SUIT_SHADER: Shader = preload("res://shaders/blacklight_suit.gdshader")

@export var sprint_lean_deg: float = 12.0
@export var air_dash_lean_deg: float = 18.0
@export var charge_squash_amount: float = 0.22
@export var land_squash_amount: float = 0.22
@export var pose_lerp_speed: float = 12.0

@onready var model_slot: Node3D = $ModelSlot

var _current_state: StringName = &"IdleState"
var _horizontal_speed: float = 0.0
var _jump_charge_ratio: float = 0.0
var _land_squash: float = 0.0
var _biomass_intensity: float = 0.0

var _anim_player: AnimationPlayer
var _skeleton: Skeleton3D
var _suit_mat: ShaderMaterial
var _tendrils: BiomassTendrils
var _coat_tail_attach: BoneAttachment3D
var _coat_tail_left: MeshInstance3D
var _coat_tail_right: MeshInstance3D
var _last_anim_name: StringName = &""
var _bone_cache: Dictionary = {}
var _applied_bone_offsets: Dictionary = {}
var _bone_last_written_q: Dictionary = {}
var _pose_time: float = 0.0
var _showcase_pose_override: String = ""


func _ready() -> void:
	_setup_rigged_character()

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


func _setup_rigged_character() -> void:
	if model_slot == null:
		return

	var dropin_hero: Node3D = DropinAssetLoader.load_hero_instance(1.80)
	var using_dropin: bool = dropin_hero != null
	if using_dropin:
		var default_rig: Node = model_slot.get_node_or_null("ProtagonistRig")
		if default_rig != null:
			model_slot.remove_child(default_rig)
			default_rig.queue_free()
		dropin_hero.name = "DropinHero"
		dropin_hero.position = Vector3(0.0, -0.9, 0.0)
		model_slot.add_child(dropin_hero)

	_strip_colliders(model_slot)

	_anim_player = _find_node_of_type(model_slot, AnimationPlayer) as AnimationPlayer
	_skeleton = _find_node_of_type(model_slot, Skeleton3D) as Skeleton3D

	if _anim_player != null:
		var _extra_anim_count: int = DropinAssetLoader.load_extra_animations(_anim_player)
		for anim_key: String in ["Idle", "Walk", "Run", "WallRun"]:
			var found: StringName = _resolve_anim_name(anim_key)
			if not found.is_empty():
				var anim: Animation = _anim_player.get_animation(found)
				if anim != null:
					anim.loop_mode = Animation.LOOP_LINEAR
		_play_anim("Idle", 1.0, 0.0)

	if not using_dropin:
		_apply_blacklight_materials(model_slot)

	if _skeleton != null:
		_cache_bones(_skeleton)
		if not using_dropin:
			_attach_hood_and_coat_tails(_skeleton)
		_tendrils = get_node_or_null("BiomassTendrils") as BiomassTendrils
		if _tendrils == null:
			_tendrils = BiomassTendrils.new()
			_tendrils.name = "BiomassTendrils"
			add_child(_tendrils)
		_tendrils.bind_skeleton(_skeleton)


func _strip_colliders(root: Node) -> void:
	var i: int = 0
	while i < root.get_child_count():
		var child: Node = root.get_child(i)
		if child is CollisionShape3D:
			root.remove_child(child)
			child.queue_free()
			continue
		if child is CollisionObject3D:
			var child_xform: Transform3D = (child as Node3D).transform if child is Node3D else Transform3D.IDENTITY
			while child.get_child_count() > 0:
				var nested: Node = child.get_child(0)
				child.remove_child(nested)
				if nested is CollisionShape3D:
					nested.queue_free()
				else:
					root.add_child(nested)
					if nested is Node3D:
						(nested as Node3D).transform = child_xform * (nested as Node3D).transform
			root.remove_child(child)
			child.queue_free()
			continue
		_strip_colliders(child)
		i += 1


func _find_node_of_type(root: Node, target_type: Variant) -> Node:
	if is_instance_of(root, target_type):
		return root
	for child in root.get_children():
		var found := _find_node_of_type(child, target_type)
		if found != null:
			return found
	return null


func _apply_blacklight_materials(root: Node) -> void:
	_suit_mat = ShaderMaterial.new()
	_suit_mat.shader = SUIT_SHADER
	if ResourceLoader.exists("res://assets/textures/pbr/leather/normal.jpg"):
		_suit_mat.set_shader_parameter("leather_normal", load("res://assets/textures/pbr/leather/normal.jpg"))
	if ResourceLoader.exists("res://assets/textures/pbr/leather/roughness.jpg"):
		_suit_mat.set_shader_parameter("leather_roughness", load("res://assets/textures/pbr/leather/roughness.jpg"))
	_suit_mat.set_shader_parameter("biomass_intensity", _biomass_intensity)

	var shadow_visor_mat := StandardMaterial3D.new()
	shadow_visor_mat.albedo_color = Color(0.015, 0.015, 0.02, 1.0)
	shadow_visor_mat.roughness = 0.25
	shadow_visor_mat.metallic = 0.45

	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			var lname := mi.name.to_lower()
			if lname.contains("visor"):
				mi.material_override = shadow_visor_mat
			else:
				mi.material_override = _suit_mat
		for child in n.get_children():
			stack.append(child)


func _cache_bones(skel: Skeleton3D) -> void:
	_bone_cache.clear()
	for logical in ["Hips", "Spine", "Spine1", "Spine2", "Neck", "Head", "LeftShoulder", "RightShoulder", "LeftArm", "RightArm", "LeftForeArm", "RightForeArm", "LeftUpLeg", "RightUpLeg", "LeftLeg", "RightLeg"]:
		for i in range(skel.get_bone_count()):
			var bname := skel.get_bone_name(i)
			if bname == logical or bname.ends_with(":" + logical) or bname.ends_with("_" + logical):
				_bone_cache[logical] = i
				break


func _bone_scale_comp(skel: Skeleton3D) -> Vector3:
	var s: Vector3 = skel.global_transform.basis.get_scale()
	var avg: float = (absf(s.x) + absf(s.y) + absf(s.z)) / 3.0
	if avg > 0.0001 and absf(avg - 1.0) > 0.01:
		return Vector3.ONE / avg
	return Vector3.ONE


func _attach_hood_and_coat_tails(skel: Skeleton3D) -> void:
	var comp: Vector3 = _bone_scale_comp(skel)

	var coat_mat: StandardMaterial3D = StandardMaterial3D.new()
	coat_mat.albedo_color = Color(0.07, 0.073, 0.08, 1.0)
	coat_mat.roughness = 0.78
	coat_mat.metallic = 0.04
	coat_mat.emission_enabled = false
	coat_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	var collar_mat: StandardMaterial3D = StandardMaterial3D.new()
	collar_mat.albedo_color = Color(0.38, 0.40, 0.43, 1.0)
	collar_mat.roughness = 0.88
	collar_mat.metallic = 0.0
	collar_mat.emission_enabled = false
	collar_mat.cull_mode = BaseMaterial3D.CULL_DISABLED

	# 1. Slim, natural matte heather-gray hoodie collar hugging the neck/shoulders (no bulky sphere cowl).
	if _bone_cache.has("Head"):
		var head_attach: BoneAttachment3D = BoneAttachment3D.new()
		head_attach.name = "HoodAttachment"
		head_attach.bone_name = skel.get_bone_name(int(_bone_cache["Head"]))
		skel.add_child(head_attach)

		var head_comp: Node3D = Node3D.new()
		head_comp.scale = comp
		head_attach.add_child(head_comp)

		var collar_mi: MeshInstance3D = MeshInstance3D.new()
		collar_mi.name = "HoodCollar"
		collar_mi.mesh = _build_hood_collar_mesh()
		collar_mi.material_override = collar_mat
		collar_mi.position = Vector3(0.0, -0.068, -0.008)
		head_comp.add_child(collar_mi)

	# 2. Split matte dark leather coat-tails attached to Hips bone (reacts to speed/glide).
	if _bone_cache.has("Hips"):
		_coat_tail_attach = BoneAttachment3D.new()
		_coat_tail_attach.name = "CoatTailAttachment"
		_coat_tail_attach.bone_name = skel.get_bone_name(int(_bone_cache["Hips"]))
		skel.add_child(_coat_tail_attach)

		var hips_comp: Node3D = Node3D.new()
		hips_comp.scale = comp
		_coat_tail_attach.add_child(hips_comp)

		_coat_tail_left = MeshInstance3D.new()
		_coat_tail_left.name = "CoatTailLeft"
		_coat_tail_left.mesh = _build_coat_tail_panel(-1.0)
		_coat_tail_left.material_override = coat_mat
		_coat_tail_left.position = Vector3(-0.02, -0.04, -0.10)
		hips_comp.add_child(_coat_tail_left)

		_coat_tail_right = MeshInstance3D.new()
		_coat_tail_right.name = "CoatTailRight"
		_coat_tail_right.mesh = _build_coat_tail_panel(1.0)
		_coat_tail_right.material_override = coat_mat
		_coat_tail_right.position = Vector3(0.02, -0.04, -0.10)
		hips_comp.add_child(_coat_tail_right)


func _build_hood_collar_mesh() -> ArrayMesh:
	# Slim contoured heather-gray hoodie collar ring dipping gently at front throat and rising slightly behind neck.
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs: int = 20
	var top_ring: Array[Vector3] = []
	var bottom_ring: Array[Vector3] = []
	for i in range(segs):
		var ang: float = (float(i) / float(segs)) * TAU
		var s: float = sin(ang)
		var c: float = cos(ang)
		# Back of neck is -Z (c < 0); front throat is +Z (c > 0).
		var back_factor: float = clampf(-c, 0.0, 1.0)
		var rx_top: float = 0.106
		var rz_top: float = 0.112
		var rx_bot: float = 0.138
		var rz_bot: float = 0.140
		var y_top: float = 0.032 + back_factor * 0.030
		var y_bot: float = -0.036
		top_ring.append(Vector3(s * rx_top, y_top, c * rz_top))
		bottom_ring.append(Vector3(s * rx_bot, y_bot, c * rz_bot))

	for i in range(segs):
		var n: int = (i + 1) % segs
		st.add_vertex(bottom_ring[i])
		st.add_vertex(bottom_ring[n])
		st.add_vertex(top_ring[n])
		st.add_vertex(bottom_ring[i])
		st.add_vertex(top_ring[n])
		st.add_vertex(top_ring[i])
	st.generate_normals()
	return st.commit()


func _build_coat_tail_panel(side_sign: float) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var rows := 5
	var cols := 4
	var verts: Array[Array] = []
	for r in range(rows + 1):
		var v := float(r) / float(rows)
		var y := -v * 0.44
		var z := -v * 0.055
		var row: Array[Vector3] = []
		for c in range(cols + 1):
			var u := float(c) / float(cols)
			var w := lerpf(0.18, 0.25, v)
			var x := side_sign * (0.012 + u * w)
			# Wrap gently forward around outer hip contour.
			var wrap_z := pow(u, 1.5) * 0.12
			row.append(Vector3(x, y, z + wrap_z))
		verts.append(row)
	for r in range(rows):
		for c in range(cols):
			var a: Vector3 = verts[r][c]
			var b: Vector3 = verts[r][c + 1]
			var d: Vector3 = verts[r + 1][c + 1]
			var e: Vector3 = verts[r + 1][c]
			st.add_vertex(a)
			st.add_vertex(b)
			st.add_vertex(d)
			st.add_vertex(a)
			st.add_vertex(d)
			st.add_vertex(e)
	st.generate_normals()
	return st.commit()


func _resolve_anim_name(target: String) -> StringName:
	if _anim_player == null:
		return &""
	if _anim_player.has_animation(target):
		return StringName(target)
	var low := target.to_lower()
	for name in _anim_player.get_animation_list():
		if name.to_lower().contains(low):
			return StringName(name)
	return &""


func _play_anim(target: String, speed_scale: float, blend: float = 0.14) -> void:
	if _anim_player == null:
		return
	var anim_name := _resolve_anim_name(target)
	if anim_name.is_empty():
		return
	_anim_player.speed_scale = speed_scale
	if _last_anim_name != anim_name:
		_anim_player.play(anim_name, blend)
		_last_anim_name = anim_name


func _play_anim_with_fallback(primary: String, fallback: String, primary_speed: float, fallback_speed: float, blend: float = 0.14) -> void:
	if not _resolve_anim_name(primary).is_empty():
		_play_anim(primary, primary_speed, blend)
	else:
		_play_anim(fallback, fallback_speed, blend)


func set_showcase_pose(pose_name: String) -> void:
	_showcase_pose_override = pose_name
	if _tendrils != null:
		if pose_name == "hero_flare":
			_tendrils.set_erupt_override(0.38)
		else:
			_tendrils.set_erupt_override(-1.0)


func _on_player_state_changed(_previous_state: StringName, current_state: StringName) -> void:
	_current_state = current_state


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	_horizontal_speed = float(telemetry.get("horizontal_speed", 0.0))
	_jump_charge_ratio = clampf(float(telemetry.get("jump_charge_ratio", 0.0)), 0.0, 1.0)


func _on_player_heavy_landed(_world_position: Vector3, impact_ratio: float) -> void:
	_land_squash = clampf(maxf(_land_squash, impact_ratio), 0.35, 1.0)


func _process(delta: float) -> void:
	_pose_time += delta
	_land_squash = maxf(_land_squash - delta * 2.6, 0.0)

	# 1. Drive AnimationPlayer base clip (prefer drop-in Jump/Fall/Land/WallRun when present).
	if _showcase_pose_override == "hero_flare":
		_play_anim("Idle", 0.85, 0.1)
	else:
		match _current_state:
			&"MoveState":
				_play_anim("Walk", clampf(_horizontal_speed / 5.5, 0.75, 1.45), 0.14)
			&"SprintState":
				_play_anim("Run", clampf(_horizontal_speed / 10.5, 1.25, 1.9), 0.12)
			&"WallSprintState":
				_play_anim_with_fallback("WallRun", "Run", 1.35, 2.05, 0.10)
			&"GlideState":
				_play_anim("Idle", 0.4, 0.15)
			&"AirDashState":
				_play_anim("Run", 1.8, 0.08)
			&"ChargeJumpState":
				_play_anim("Idle", 0.35, 0.12)
			&"JumpState":
				_play_anim_with_fallback("Jump", "Idle", 1.0, 0.5, 0.12)
			&"FallState":
				_play_anim_with_fallback("Fall", "Idle", 1.0, 0.5, 0.16)
			_:
				if _land_squash > 0.25 and not _resolve_anim_name("Land").is_empty():
					_play_anim("Land", 1.0, 0.08)
				else:
					_play_anim("Idle", 1.0, 0.16)

	# 2. Keep viral veins strictly dormant (0.0) during normal traversal; subtle flare only on AirDash/impact.
	var target_bio: float = 0.0
	if _current_state == &"AirDashState" or _showcase_pose_override == "hero_flare":
		target_bio = 0.35
	if _land_squash > 0.01:
		target_bio = maxf(target_bio, minf(_land_squash * 0.35, 0.35))
	var bio_w: float = 1.0 - exp(-10.0 * delta)
	_biomass_intensity = lerpf(_biomass_intensity, target_bio, bio_w)
	if target_bio == 0.0 and _biomass_intensity < 0.002:
		_biomass_intensity = 0.0
	if _suit_mat != null:
		_suit_mat.set_shader_parameter("biomass_intensity", _biomass_intensity)

	if _coat_tail_left != null and _coat_tail_right != null:
		var flutter := sin(_pose_time * 11.0) * 0.05 * clampf(_horizontal_speed / 12.0, 0.1, 1.0)
		# mixamorig:Hips local +Z faces world forward, so positive X rotation flares coat-tails backward.
		var base_flare := clampf(_horizontal_speed / 22.0, 0.0, 0.65)
		if _current_state == &"GlideState":
			base_flare = 0.82
		_coat_tail_left.rotation.x = base_flare + flutter
		_coat_tail_right.rotation.x = base_flare - flutter

	# 3. Apply secondary lean/squash strictly on ModelSlot (never on VisualRoot!).
	if model_slot != null:
		var target_pitch := 0.0
		var target_scale := Vector3.ONE
		var target_y_offset := 0.0

		if _current_state == &"SprintState":
			var sf := clampf(_horizontal_speed / 18.0, 0.0, 1.0)
			target_pitch = -deg_to_rad(sprint_lean_deg) * sf
			target_y_offset = -0.04 * sf
		elif _current_state == &"AirDashState":
			target_pitch = -deg_to_rad(air_dash_lean_deg)
			target_scale = Vector3(0.95, 0.97, 1.08)
		elif _current_state == &"ChargeJumpState":
			var sq := charge_squash_amount * _jump_charge_ratio
			target_scale = Vector3(1.0 + sq * 0.25, 1.0 - sq, 1.0 + sq * 0.25)
			target_y_offset = -0.55 * sq
			target_pitch = -deg_to_rad(10.0) * _jump_charge_ratio
		elif _current_state == &"MoveState":
			var wf := clampf(_horizontal_speed / 7.5, 0.0, 1.0)
			target_pitch = -deg_to_rad(4.0) * wf

		if _land_squash > 0.01 and _current_state != &"GlideState" and _current_state != &"WallSprintState":
			var ls := land_squash_amount * _land_squash
			target_scale = Vector3(target_scale.x * (1.0 + ls * 0.28), target_scale.y * (1.0 - ls * 0.85), target_scale.z * (1.0 + ls * 0.28))
			target_y_offset -= 0.42 * ls
			target_pitch = minf(target_pitch, -deg_to_rad(18.0) * _land_squash)

		var weight := 1.0 - exp(-pose_lerp_speed * delta)
		model_slot.rotation.x = lerpf(model_slot.rotation.x, target_pitch, weight)
		model_slot.rotation.y = 0.0
		model_slot.rotation.z = 0.0
		model_slot.scale = model_slot.scale.lerp(target_scale, weight)
		model_slot.position = model_slot.position.lerp(Vector3(0.0, target_y_offset, 0.0), weight)

	# 4. Subtle procedural Skeleton3D silhouette overrides for signature aerial/landing poses.
	_apply_procedural_bone_pose()


func _apply_procedural_bone_pose() -> void:
	if _skeleton == null:
		return
	# Un-apply prior frame's procedural offsets on bones not overwritten by AnimationPlayer
	# so unkeyed or stopped bones never accumulate cumulative rotation spin.
	for bone_idx_v: Variant in _applied_bone_offsets.keys():
		var bone_idx: int = int(bone_idx_v)
		var prev_offset: Quaternion = _applied_bone_offsets[bone_idx]
		var last_written: Quaternion = _bone_last_written_q[bone_idx]
		var cur_q: Quaternion = _skeleton.get_bone_pose_rotation(bone_idx)
		if cur_q.angle_to(last_written) < 0.0005:
			_skeleton.set_bone_pose_rotation(bone_idx, cur_q * prev_offset.inverse())
	_applied_bone_offsets.clear()
	_bone_last_written_q.clear()

	if _current_state == &"GlideState":
		_offset_bone_rot("LeftArm", Vector3(-0.35, 0.25, 0.55))
		_offset_bone_rot("RightArm", Vector3(-0.35, -0.25, -0.55))
		_offset_bone_rot("Spine1", Vector3(0.22, 0.0, 0.0))
	elif _current_state == &"ChargeJumpState":
		_offset_bone_rot("Spine1", Vector3(-0.42 * _jump_charge_ratio, 0.0, 0.0))
		_offset_bone_rot("LeftArm", Vector3(0.45 * _jump_charge_ratio, 0.0, 0.25 * _jump_charge_ratio))
		_offset_bone_rot("RightArm", Vector3(0.45 * _jump_charge_ratio, 0.0, -0.25 * _jump_charge_ratio))
	elif _land_squash > 0.08 and _current_state != &"GlideState" and _current_state != &"WallSprintState":
		# Superhero three-point impact crouch accent.
		_offset_bone_rot("Spine1", Vector3(-0.55 * _land_squash, 0.0, 0.0))
		_offset_bone_rot("RightArm", Vector3(-0.75 * _land_squash, 0.0, -0.22 * _land_squash))
		_offset_bone_rot("LeftArm", Vector3(0.45 * _land_squash, 0.0, 0.42 * _land_squash))
	elif _showcase_pose_override == "hero_flare":
		_offset_bone_rot("LeftArm", Vector3(-0.18, 0.0, 0.34))
		_offset_bone_rot("RightArm", Vector3(-0.18, 0.0, -0.34))
		_offset_bone_rot("Spine2", Vector3(-0.08, 0.0, 0.0))


func _offset_bone_rot(logical: String, euler_offset: Vector3) -> void:
	if not _bone_cache.has(logical):
		return
	var idx: int = int(_bone_cache[logical])
	var base_q: Quaternion = _skeleton.get_bone_pose_rotation(idx)
	var offset_q: Quaternion = Quaternion.from_euler(euler_offset)
	var final_q: Quaternion = base_q * offset_q
	_skeleton.set_bone_pose_rotation(idx, final_q)
	_applied_bone_offsets[idx] = offset_q
	_bone_last_written_q[idx] = final_q
