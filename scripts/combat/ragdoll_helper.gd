class_name RagdollHelper
extends RefCounted

## Lightweight 6-8 bone PhysicalBoneSimulator3D ragdoll utility for Godot 4.8.
## - Dynamically inspects any Skeleton3D and builds 7 core PhysicalBone3D joints
##   (hips, torso, head, left/right upper arms, left/right thighs).
## - Supports BOTH Rigify (DEF-*) and Mixamo (mixamorig:* / mixamorig_*) bone naming.
## - Configures clean CapsuleShape3D colliders on Layer 6 (bit 32) colliding with
##   Layer 1 World (bit 1) ONLY so corpses tumble off walls/ground without blocking
##   Layer 2 Player or Layer 3 Enemy movement.
## - Automatically freezes & bakes settled bone poses after sleep_after_sec to keep
##   Apple M1 Pro physics budget lean, with zero errors or RID leaks on headless/mock rigs.

const LAYER_RAGDOLL_DEBRIS: int = 32 # Layer 6: Throwable / Non-blocking debris
const MASK_WORLD_ONLY: int = 1 # Layer 1: World only
const SIMULATOR_NODE_NAME: String = "RagdollBoneSimulator"
const SLEEP_TIMER_NODE_NAME: String = "RagdollSleepTimer"
const MIN_CORE_BONES: int = 2
const MAX_LAUNCH_SPEED: float = 26.0

## 7 core humanoid ragdoll bone definitions in strict parent-to-child order.
static func _get_core_bone_specs() -> Array[Dictionary]:
	return [
		{
			"slot": "hips",
			"candidates": PackedStringArray([
				"DEF-hips", "DEF-pelvis",
				"mixamorig:Hips", "mixamorig_Hips",
				"Hips", "Pelvis", "hips", "pelvis",
			]),
			"radius": 0.14,
			"height": 0.32,
			"mass": 14.0,
			"joint": PhysicalBone3D.JOINT_TYPE_NONE,
			"swing_span": 0.0,
			"twist_span": 0.0,
			"impulse_weight": 1.0,
			"spin_weight": 0.85,
		},
		{
			"slot": "torso",
			"candidates": PackedStringArray([
				"DEF-spine.002", "DEF-spine.003", "DEF-spine.001",
				"mixamorig:Spine2", "mixamorig_Spine2",
				"mixamorig:Spine1", "mixamorig_Spine1",
				"mixamorig:Spine", "mixamorig_Spine",
				"Spine2", "Spine1", "Chest", "UpperChest", "Spine",
			]),
			"radius": 0.16,
			"height": 0.40,
			"mass": 16.0,
			"joint": PhysicalBone3D.JOINT_TYPE_CONE,
			"swing_span": 35.0,
			"twist_span": 25.0,
			"impulse_weight": 1.15,
			"spin_weight": 1.05,
		},
		{
			"slot": "head",
			"candidates": PackedStringArray([
				"DEF-head",
				"mixamorig:Head", "mixamorig_Head",
				"Head", "head",
			]),
			"radius": 0.11,
			"height": 0.24,
			"mass": 5.0,
			"joint": PhysicalBone3D.JOINT_TYPE_CONE,
			"swing_span": 45.0,
			"twist_span": 40.0,
			"impulse_weight": 1.25,
			"spin_weight": 1.35,
		},
		{
			"slot": "upper_arm_l",
			"candidates": PackedStringArray([
				"DEF-upper_arm.L",
				"mixamorig:LeftArm", "mixamorig_LeftArm",
				"LeftArm", "LeftUpperArm", "upper_arm.L",
			]),
			"radius": 0.075,
			"height": 0.34,
			"mass": 4.0,
			"joint": PhysicalBone3D.JOINT_TYPE_CONE,
			"swing_span": 75.0,
			"twist_span": 45.0,
			"impulse_weight": 0.90,
			"spin_weight": 1.20,
		},
		{
			"slot": "upper_arm_r",
			"candidates": PackedStringArray([
				"DEF-upper_arm.R",
				"mixamorig:RightArm", "mixamorig_RightArm",
				"RightArm", "RightUpperArm", "upper_arm.R",
			]),
			"radius": 0.075,
			"height": 0.34,
			"mass": 4.0,
			"joint": PhysicalBone3D.JOINT_TYPE_CONE,
			"swing_span": 75.0,
			"twist_span": 45.0,
			"impulse_weight": 0.90,
			"spin_weight": 1.20,
		},
		{
			"slot": "thigh_l",
			"candidates": PackedStringArray([
				"DEF-thigh.L",
				"mixamorig:LeftUpLeg", "mixamorig_LeftUpLeg",
				"LeftUpLeg", "LeftThigh", "thigh.L",
			]),
			"radius": 0.095,
			"height": 0.42,
			"mass": 8.0,
			"joint": PhysicalBone3D.JOINT_TYPE_CONE,
			"swing_span": 60.0,
			"twist_span": 30.0,
			"impulse_weight": 0.70,
			"spin_weight": 0.75,
		},
		{
			"slot": "thigh_r",
			"candidates": PackedStringArray([
				"DEF-thigh.R",
				"mixamorig:RightUpLeg", "mixamorig_RightUpLeg",
				"RightUpLeg", "RightThigh", "thigh.R",
			]),
			"radius": 0.095,
			"height": 0.42,
			"mass": 8.0,
			"joint": PhysicalBone3D.JOINT_TYPE_CONE,
			"swing_span": 60.0,
			"twist_span": 30.0,
			"impulse_weight": 0.70,
			"spin_weight": 0.75,
		},
	]


## Triggers a lightweight 6-8 bone ragdoll on any Rigify (DEF-*) or Mixamo (mixamorig:*) Skeleton3D.
## Stops parent AnimationPlayer/AnimationTree, attaches and activates PhysicalBoneSimulator3D,
## applies knockback impulse + angular tumble, and schedules automatic freeze/sleep cleanup.
## Returns null safely (graceful no-op) if skeleton is null, detached, or missing core bones.
static func trigger_ragdoll(
	skeleton: Skeleton3D,
	impulse: Vector3,
	sleep_after_sec: float = 2.5
) -> PhysicalBoneSimulator3D:
	if skeleton == null or not is_instance_valid(skeleton) or not skeleton.is_inside_tree():
		return null
	if skeleton.get_bone_count() < MIN_CORE_BONES:
		return null

	# Reuse existing simulator if ragdoll was already triggered on this skeleton.
	var existing_sim: PhysicalBoneSimulator3D = skeleton.get_node_or_null(SIMULATOR_NODE_NAME) as PhysicalBoneSimulator3D
	if existing_sim != null and is_instance_valid(existing_sim):
		if existing_sim.is_simulating_physics():
			var existing_bones: Array[PhysicalBone3D] = get_physical_bones(existing_sim)
			_apply_ragdoll_impulse(existing_bones, impulse)
			return existing_sim
		cleanup_ragdoll(existing_sim)
		existing_sim.queue_free()

	var resolved_entries: Array[Dictionary] = _resolve_core_bones(skeleton)
	if resolved_entries.size() < MIN_CORE_BONES:
		return null

	_stop_parent_animations(skeleton)

	var rig_scale: float = _estimate_character_scale(skeleton, resolved_entries)
	var sim := PhysicalBoneSimulator3D.new()
	sim.name = SIMULATOR_NODE_NAME

	var built_bones: Array[PhysicalBone3D] = []
	for i: int in range(resolved_entries.size()):
		var entry: Dictionary = resolved_entries[i]
		var spec: Dictionary = entry["spec"] as Dictionary
		var bone_name: String = str(entry["bone_name"])
		var is_root_bone: bool = (i == 0)

		var pb := PhysicalBone3D.new()
		pb.name = "PhysicalBone_%s" % str(spec["slot"])
		# Must set bone_name BEFORE adding PhysicalBone3D to simulator so Godot binds bone_id cleanly.
		pb.set("bone_name", bone_name)
		pb.collision_layer = LAYER_RAGDOLL_DEBRIS
		pb.collision_mask = MASK_WORLD_ONLY
		pb.mass = maxf(float(spec["mass"]) * rig_scale, 1.0)
		pb.friction = 0.78
		pb.bounce = 0.12
		pb.linear_damp = 0.25
		pb.angular_damp = 0.65
		pb.can_sleep = true
		pb.set_meta(&"ragdoll_impulse_weight", float(spec["impulse_weight"]))
		pb.set_meta(&"ragdoll_spin_weight", float(spec["spin_weight"]))

		if is_root_bone:
			pb.joint_type = PhysicalBone3D.JOINT_TYPE_NONE
		else:
			var jtype: int = int(spec["joint"])
			pb.joint_type = jtype as PhysicalBone3D.JointType
			if jtype == PhysicalBone3D.JOINT_TYPE_CONE:
				pb.set("joint_constraints/swing_span", float(spec["swing_span"]))
				pb.set("joint_constraints/twist_span", float(spec["twist_span"]))
				pb.set("joint_constraints/bias", 0.3)
				pb.set("joint_constraints/softness", 0.8)
				pb.set("joint_constraints/relaxation", 1.0)

		var col := CollisionShape3D.new()
		col.name = "CapsuleCollider"
		var cap := CapsuleShape3D.new()
		var radius: float = clampf(float(spec["radius"]) * rig_scale, 0.04, 0.35)
		var height: float = clampf(float(spec["height"]) * rig_scale, radius * 2.1, 0.95)
		cap.radius = radius
		cap.height = height
		col.shape = cap
		pb.add_child(col)

		sim.add_child(pb)
		built_bones.append(pb)

	skeleton.add_child(sim)
	sim.active = true
	sim.physical_bones_start_simulation()

	if not sim.is_simulating_physics():
		cleanup_ragdoll(sim)
		sim.queue_free()
		return null

	_apply_ragdoll_impulse(built_bones, impulse)

	if sleep_after_sec > 0.0:
		_schedule_sleep_timer(sim, sleep_after_sec)

	return sim


## Freezes an active ragdoll in its settled pose and stops physics simulation so CPU/physics
## budget stays lean. Safe to call multiple times or on already-freed simulators.
static func freeze_ragdoll(simulator: PhysicalBoneSimulator3D) -> void:
	if simulator == null or not is_instance_valid(simulator):
		return

	var skel: Skeleton3D = simulator.get_parent() as Skeleton3D
	var bones: Array[PhysicalBone3D] = get_physical_bones(simulator)
	var cached_poses: Dictionary = {}

	if skel != null and is_instance_valid(skel) and skel.is_inside_tree():
		var skel_inv: Transform3D = skel.global_transform.affine_inverse()
		for pb: PhysicalBone3D in bones:
			var bid: int = pb.get_bone_id()
			if bid >= 0 and bid < skel.get_bone_count():
				var pose: Transform3D = skel_inv * pb.global_transform * pb.body_offset.affine_inverse()
				cached_poses[bid] = pose

	for pb: PhysicalBone3D in bones:
		pb.linear_velocity = Vector3.ZERO
		pb.angular_velocity = Vector3.ZERO
		pb.collision_layer = 0
		pb.collision_mask = 0
		var rid: RID = pb.get_rid()
		if rid.is_valid():
			PhysicsServer3D.body_set_state(rid, PhysicsServer3D.BODY_STATE_SLEEPING, true)

	if simulator.is_simulating_physics():
		simulator.physical_bones_stop_simulation()
	simulator.active = false

	# Bake final ragdoll pose onto Skeleton3D so the corpse remains slumped instead of snapping upright.
	if skel != null and is_instance_valid(skel) and skel.is_inside_tree():
		for bid_v: Variant in cached_poses.keys():
			var bid: int = int(bid_v)
			var pose_xform: Transform3D = cached_poses[bid_v] as Transform3D
			skel.set_bone_global_pose(bid, pose_xform)

	var timer: Timer = simulator.get_node_or_null(SLEEP_TIMER_NODE_NAME) as Timer
	if timer != null and is_instance_valid(timer):
		timer.stop()


## Stops simulation and clears collision layers cleanly prior to freeing the actor/skeleton.
static func cleanup_ragdoll(simulator: PhysicalBoneSimulator3D) -> void:
	if simulator == null or not is_instance_valid(simulator):
		return
	var timer: Timer = simulator.get_node_or_null(SLEEP_TIMER_NODE_NAME) as Timer
	if timer != null and is_instance_valid(timer):
		timer.stop()
	for pb: PhysicalBone3D in get_physical_bones(simulator):
		pb.collision_layer = 0
		pb.collision_mask = 0
	if simulator.is_simulating_physics():
		simulator.physical_bones_stop_simulation()
	simulator.active = false


## Returns all PhysicalBone3D children managed by the simulator.
static func get_physical_bones(simulator: PhysicalBoneSimulator3D) -> Array[PhysicalBone3D]:
	var out: Array[PhysicalBone3D] = []
	if simulator == null or not is_instance_valid(simulator):
		return out
	for child: Node in simulator.get_children():
		if child is PhysicalBone3D:
			out.append(child as PhysicalBone3D)
	return out


static func _schedule_sleep_timer(sim: PhysicalBoneSimulator3D, sleep_after_sec: float) -> void:
	var existing: Timer = sim.get_node_or_null(SLEEP_TIMER_NODE_NAME) as Timer
	if existing != null and is_instance_valid(existing):
		existing.queue_free()
	var timer := Timer.new()
	timer.name = SLEEP_TIMER_NODE_NAME
	timer.one_shot = true
	timer.wait_time = maxf(sleep_after_sec, 0.05)
	timer.process_callback = Timer.TIMER_PROCESS_PHYSICS
	timer.timeout.connect(_on_sleep_timer_timeout.bind(sim))
	sim.add_child(timer)
	timer.start()


static func _on_sleep_timer_timeout(sim: PhysicalBoneSimulator3D) -> void:
	freeze_ragdoll(sim)


static func _apply_ragdoll_impulse(bones: Array[PhysicalBone3D], raw_impulse: Vector3) -> void:
	if bones.is_empty():
		return

	var launch_vel: Vector3 = raw_impulse
	var speed: float = launch_vel.length()
	if speed > MAX_LAUNCH_SPEED:
		launch_vel = launch_vel * (MAX_LAUNCH_SPEED / speed)
		speed = MAX_LAUNCH_SPEED

	var horiz := Vector3(launch_vel.x, 0.0, launch_vel.z)
	var horiz_len: float = horiz.length()
	if horiz_len > 1.0:
		# Subtle upward lift prevents asphalt friction from immediately swallowing knockback.
		launch_vel.y = maxf(launch_vel.y, minf(horiz_len * 0.22, 4.5))

	var tumble_axis: Vector3 = Vector3.RIGHT
	if horiz_len > 0.05:
		var cross_axis: Vector3 = Vector3.UP.cross(horiz / horiz_len)
		if cross_axis.length_squared() > 0.001:
			tumble_axis = cross_axis.normalized()

	var base_spin: float = clampf(speed * 0.42, 1.5, 9.0)
	for i: int in range(bones.size()):
		var pb: PhysicalBone3D = bones[i]
		if pb == null or not is_instance_valid(pb):
			continue
		var imp_w: float = float(pb.get_meta(&"ragdoll_impulse_weight", 1.0))
		var spin_w: float = float(pb.get_meta(&"ragdoll_spin_weight", 1.0))
		var bone_vel: Vector3 = launch_vel * imp_w
		pb.apply_central_impulse(bone_vel * pb.mass)

		# Deterministic slight yaw/roll spread across limbs for natural airborne tumble.
		var side_sign: float = -1.0 if (i % 2 == 0) else 1.0
		var ang_vel: Vector3 = (
			tumble_axis * (base_spin * spin_w)
			+ Vector3(0.0, side_sign * base_spin * 0.28 * spin_w, side_sign * base_spin * 0.16)
		)
		pb.angular_velocity = ang_vel


static func _resolve_core_bones(skeleton: Skeleton3D) -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	var used_ids: Dictionary = {}
	for spec: Dictionary in _get_core_bone_specs():
		var candidates: PackedStringArray = spec["candidates"] as PackedStringArray
		var bone_idx: int = _find_bone_index_candidates(skeleton, candidates)
		if bone_idx == -1 or used_ids.has(bone_idx):
			continue
		used_ids[bone_idx] = true
		entries.append({
			"bone_idx": bone_idx,
			"bone_name": skeleton.get_bone_name(bone_idx),
			"spec": spec,
		})
	return entries


static func _find_bone_index_candidates(skel: Skeleton3D, candidates: PackedStringArray) -> int:
	for cand: String in candidates:
		var exact_idx: int = skel.find_bone(cand)
		if exact_idx != -1:
			return exact_idx
	var count: int = skel.get_bone_count()
	for cand: String in candidates:
		var cand_low: String = cand.to_lower()
		for i: int in range(count):
			var blow: String = skel.get_bone_name(i).to_lower()
			if (
				blow == cand_low
				or blow.ends_with(":" + cand_low)
				or blow.ends_with("_" + cand_low)
				or blow.ends_with("." + cand_low)
				or blow.ends_with("/" + cand_low)
			):
				return i
	return -1


static func _estimate_character_scale(skeleton: Skeleton3D, resolved_entries: Array[Dictionary]) -> float:
	var hips_idx: int = -1
	var head_idx: int = -1
	for entry: Dictionary in resolved_entries:
		var spec: Dictionary = entry["spec"] as Dictionary
		var slot: String = str(spec["slot"])
		if slot == "hips":
			hips_idx = int(entry["bone_idx"])
		elif slot == "head":
			head_idx = int(entry["bone_idx"])

	if hips_idx >= 0 and head_idx >= 0:
		var hips_world: Vector3 = skeleton.global_transform * skeleton.get_bone_global_rest(hips_idx).origin
		var head_world: Vector3 = skeleton.global_transform * skeleton.get_bone_global_rest(head_idx).origin
		var torso_span: float = hips_world.distance_to(head_world)
		if torso_span > 0.15:
			# Standard ~1.75m humanoid has ~0.65m hips-to-head span (works for both 1.0 Rigify and 0.01 Mixamo).
			return clampf(torso_span / 0.65, 0.65, 1.75)

	var basis_scale: Vector3 = skeleton.global_transform.basis.get_scale()
	var avg_scale: float = (absf(basis_scale.x) + absf(basis_scale.y) + absf(basis_scale.z)) / 3.0
	if avg_scale > 0.25:
		return clampf(avg_scale, 0.65, 1.75)
	return 1.0


static func _stop_parent_animations(skeleton: Skeleton3D) -> void:
	# Inspect direct animator children on skeleton and up to 4 rig ancestors without
	# crossing into sibling actors or world containers.
	var cur: Node = skeleton
	for depth: int in range(5):
		if cur == null or not is_instance_valid(cur):
			break
		if depth > 0 and (cur is Window or cur is SubViewport or cur is CharacterBody3D or cur is RigidBody3D or cur is Area3D):
			break
		for child: Node in cur.get_children():
			if child is AnimationTree:
				var at: AnimationTree = child as AnimationTree
				at.active = false
			elif child is AnimationPlayer:
				var ap: AnimationPlayer = child as AnimationPlayer
				ap.stop(true)
		if depth > 0 and (cur.name == "CharacterRig" or cur.name == "ModelSlot" or cur.name == "VisualRoot"):
			break
		cur = cur.get_parent()
