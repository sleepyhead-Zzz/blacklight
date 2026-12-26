class_name PlayerVisualController
extends Node3D

## EventBus-driven visual controller attached to BodyPivot/VisualRoot.
## Drives rigged 53-bone DEF-* (subject_zero.glb / disguise skins) or legacy Mixamo Skeleton3D
## via a programmatic AnimationTree (AnimationNodeBlendTree with 1D Locomotion BlendSpace,
## UpperBody bone-mask layer, traversal/combat state transitions, and hitstop pause support),
## mounts remodeled biomass weapons & armor with smooth 0.18s retract morph dissolve (0.0 idle emission),
## applies anatomical Musclemass hypertrophy & sleek procedural Glide posture, and manages
## secondary lean/squash strictly on ModelSlot (only smoothly resetting VisualRoot on request).

const WEAPON_SHADER: Shader = preload("res://shaders/biomass_weapon.gdshader")
const WHIPFIST_SEGMENT_GLB_PATH: String = "res://assets/remodeled/weapons/whipfist_segment.glb"
const NEUTRAL_VISUAL_POSITION: Vector3 = Vector3(0.0, 0.9, 0.0)

const FULL_BODY_ACTION_PREFIXES: PackedStringArray = [
	"heavyland",
	"devastator",
	"consume",
	"vault",
	"roll",
]

@export var sprint_lean_deg: float = 12.0
@export var air_dash_lean_deg: float = 18.0
@export var charge_squash_amount: float = 0.22
@export var land_squash_amount: float = 0.22
@export var pose_lerp_speed: float = 12.0
@export var weapon_morph_duration: float = 0.22
@export var weapon_retract_duration: float = 0.18
@export var whipfist_segment_count: int = 16
@export var whipfist_segment_step: float = 0.30
@export var visual_pose_reset_duration: float = 0.15
@export var visual_pose_reset_max_deg_per_frame: float = 11.5
@export var musclemass_arm_scale: float = 1.20
@export var musclemass_shoulder_scale: float = 1.03

@onready var model_slot: Node3D = $ModelSlot

var _owner_player: Node = null
var _current_state: StringName = &"IdleState"
var _horizontal_speed: float = 0.0
var _jump_charge_ratio: float = 0.0
var _land_squash: float = 0.0
var _biomass_intensity: float = 0.0

var _anim_player: AnimationPlayer
var _anim_tree: AnimationTree = null
var _blend_tree: AnimationNodeBlendTree = null
var _upper_clip_a: AnimationNodeAnimation = null
var _upper_clip_b: AnimationNodeAnimation = null
var _upper_body_blend_node: AnimationNodeBlend2 = null
var _locomotion_blend_space: AnimationNodeBlendSpace1D = null
var _anim_tree_ready: bool = false
var _current_tree_state: StringName = &""
var _upper_slot_is_a: bool = true
var _upper_current_clip: StringName = &""
var _upper_blend_amount: float = 0.0
var _loco_blend_pos: float = 0.0
var _upper_body_filter_paths: Array[NodePath] = []

var _hitstop_paused: bool = false
var _saved_anim_player_speed: float = 1.0
var _visual_pose_resetting: bool = false
var _vault_anim_timer: float = 0.0
var _morph_overlay_timer: float = 0.0

var _skeleton: Skeleton3D
var _is_def_rig: bool = false
var _using_dropin: bool = false
var _tendrils: BiomassTendrils
var _coat_tail_attach: BoneAttachment3D
var _coat_tail_left: MeshInstance3D
var _coat_tail_right: MeshInstance3D
var _last_anim_name: StringName = &""
var _action_anim_override: String = ""
var _action_anim_speed: float = 1.0
var _bone_cache: Dictionary = {}
var _applied_bone_offsets: Dictionary = {}
var _bone_last_written_q: Dictionary = {}
var _scaled_bone_indices: Array[int] = []
var _pose_time: float = 0.0
var _glide_pose_blend: float = 0.0
var _musclemass_blend: float = 0.0
var _showcase_pose_override: String = ""

# Biomass weapon/armor bone attachments & shader state
var _right_hand_mount: Node3D = null
var _left_hand_mount: Node3D = null
var _right_forearm_mount: Node3D = null
var _left_forearm_mount: Node3D = null
var _torso_armor_mount: Node3D = null
var _head_armor_mount: Node3D = null
var _armor_helm_node: Node3D = null
var _armor_undersuit_mat: StandardMaterial3D = null
var _armor_undersuit_applied: bool = false
var _musclemass_sinew_mat: StandardMaterial3D = null
var _musclemass_accent_applied: bool = false
var _weapon_instances: Dictionary = {} # key -> Node3D
var _weapon_key_materials: Dictionary = {} # key -> Array[ShaderMaterial]
var _weapon_key_morph: Dictionary = {} # key -> float (0..1)
var _weapon_key_target_visible: Dictionary = {} # key -> bool
var _weapon_materials: Array[ShaderMaterial] = []
var _active_offensive_id: StringName = &"fists"
var _active_defensive_id: StringName = &"none"
var _weapon_morph_progress: float = 1.0
var _weapon_surge: float = 0.0
var _current_disguise_path: String = ""

# Dedicated articulated Whipfist lash container (kept separate from _weapon_instances)
var _whip_container: Node3D = null
var _whip_segments: Array[Node3D] = []
var _whip_materials: Array[ShaderMaterial] = []
var _whip_active: bool = false
var _whip_showcase_pinned: bool = false
var _whip_elapsed: float = 0.0
var _whip_duration: float = 0.46
var _whip_attack_type: StringName = &"light"


func _ready() -> void:
	# Run after AnimationTree (-10) so procedural bone overlays & Musclemass scales layer cleanly.
	process_priority = 20
	_resolve_owner_player()
	_setup_rigged_character()

	if GameEventBus.instance != null:
		if not GameEventBus.instance.player_state_changed.is_connected(_on_player_state_changed):
			GameEventBus.instance.player_state_changed.connect(_on_player_state_changed)
		if not GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			GameEventBus.instance.player_telemetry_updated.connect(_on_player_telemetry_updated)
		if not GameEventBus.instance.player_heavy_landed.is_connected(_on_player_heavy_landed):
			GameEventBus.instance.player_heavy_landed.connect(_on_player_heavy_landed)
		if not GameEventBus.instance.power_changed.is_connected(_on_power_changed):
			GameEventBus.instance.power_changed.connect(_on_power_changed)
		if not GameEventBus.instance.attack_performed.is_connected(_on_attack_performed):
			GameEventBus.instance.attack_performed.connect(_on_attack_performed)


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.player_state_changed.is_connected(_on_player_state_changed):
			GameEventBus.instance.player_state_changed.disconnect(_on_player_state_changed)
		if GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			GameEventBus.instance.player_telemetry_updated.disconnect(_on_player_telemetry_updated)
		if GameEventBus.instance.player_heavy_landed.is_connected(_on_player_heavy_landed):
			GameEventBus.instance.player_heavy_landed.disconnect(_on_player_heavy_landed)
		if GameEventBus.instance.power_changed.is_connected(_on_power_changed):
			GameEventBus.instance.power_changed.disconnect(_on_power_changed)
		if GameEventBus.instance.attack_performed.is_connected(_on_attack_performed):
			GameEventBus.instance.attack_performed.disconnect(_on_attack_performed)
	_clear_anim_tree()
	for wmat: ShaderMaterial in _weapon_materials:
		if wmat != null:
			wmat.shader = null
	_weapon_materials.clear()
	_weapon_key_materials.clear()
	_weapon_key_morph.clear()
	_weapon_key_target_visible.clear()
	for smat: ShaderMaterial in _whip_materials:
		if smat != null:
			smat.shader = null
	_whip_materials.clear()
	_whip_segments.clear()
	_whip_container = null
	_armor_undersuit_mat = null
	_musclemass_sinew_mat = null


func reset_visual_pose(smooth: bool = true) -> void:
	if not smooth:
		_visual_pose_resetting = false
		transform = Transform3D(Basis.IDENTITY, NEUTRAL_VISUAL_POSITION)
		return
	_visual_pose_resetting = true


func set_hitstop_paused(paused: bool) -> void:
	_hitstop_paused = paused
	if _anim_tree != null and is_instance_valid(_anim_tree):
		if _anim_tree_ready:
			_anim_tree.set("parameters/MasterTimeScale/scale", 0.0 if paused else 1.0)
		_anim_tree.active = not paused
	if _anim_player != null and is_instance_valid(_anim_player):
		if paused:
			if _anim_player.speed_scale > 0.001:
				_saved_anim_player_speed = _anim_player.speed_scale
			_anim_player.speed_scale = 0.0
			if not _anim_tree_ready and _anim_player.is_playing():
				_anim_player.pause()
		else:
			_anim_player.speed_scale = _saved_anim_player_speed
			if not _anim_tree_ready and not _last_anim_name.is_empty():
				_anim_player.play()


func is_hitstop_paused() -> bool:
	return _hitstop_paused


func get_animation_tree() -> AnimationTree:
	return _anim_tree


func get_upper_body_filter_paths() -> Array[NodePath]:
	return _upper_body_filter_paths.duplicate()


func is_weapon_retracting() -> bool:
	for k_v: Variant in _weapon_instances.keys():
		var key: String = str(k_v)
		var node: Node3D = _weapon_instances[key] as Node3D
		if node != null and is_instance_valid(node) and node.visible and not bool(_weapon_key_target_visible.get(key, false)):
			return true
	return false


func get_weapon_morph_progress(cache_key: String) -> float:
	if _weapon_key_morph.has(cache_key):
		return float(_weapon_key_morph[cache_key])
	return 0.0


func play_vault_animation(duration: float = 0.24) -> void:
	_vault_anim_timer = maxf(duration, 0.12)
	if _anim_tree_ready and _anim_tree != null:
		_set_tree_state(&"vault", true)


func _setup_rigged_character() -> void:
	if model_slot == null:
		return

	var dropin_hero: Node3D = DropinAssetLoader.load_hero_instance(1.80)
	_using_dropin = dropin_hero != null
	if _using_dropin:
		var default_rig: Node = model_slot.get_node_or_null("ProtagonistRig")
		if default_rig != null:
			model_slot.remove_child(default_rig)
			default_rig.queue_free()
		dropin_hero.name = "DropinHero"
		dropin_hero.position = Vector3(0.0, -0.9, 0.0)
		model_slot.add_child(dropin_hero)

	_bind_rig_from_model_slot(_using_dropin)


func _clear_anim_tree() -> void:
	if _anim_tree != null and is_instance_valid(_anim_tree):
		_anim_tree.active = false
		if _anim_tree.get_parent() != null:
			_anim_tree.get_parent().remove_child(_anim_tree)
		_anim_tree.queue_free()
	_anim_tree = null
	_blend_tree = null
	_upper_clip_a = null
	_upper_clip_b = null
	_upper_body_blend_node = null
	_locomotion_blend_space = null
	_anim_tree_ready = false
	_current_tree_state = &""
	_upper_current_clip = &""
	_upper_blend_amount = 0.0
	_loco_blend_pos = 0.0
	_upper_body_filter_paths.clear()


func _bind_rig_from_model_slot(using_remodeled_or_dropin: bool) -> void:
	_strip_colliders(model_slot)
	_clear_anim_tree()
	_clear_weapon_mounts()
	_applied_bone_offsets.clear()
	_bone_last_written_q.clear()
	_scaled_bone_indices.clear()
	_last_anim_name = &""
	_coat_tail_attach = null
	_coat_tail_left = null
	_coat_tail_right = null
	_armor_undersuit_applied = false
	_musclemass_accent_applied = false

	_anim_player = _find_node_of_type(model_slot, AnimationPlayer) as AnimationPlayer
	_skeleton = _find_node_of_type(model_slot, Skeleton3D) as Skeleton3D
	_is_def_rig = _skeleton != null and (_skeleton.find_bone("DEF-hips") != -1 or _skeleton.find_bone("DEF-spine.002") != -1)

	if _skeleton != null:
		_cache_bones(_skeleton)

	if _anim_player != null:
		var _extra_anim_count: int = DropinAssetLoader.load_extra_animations(_anim_player)
		for anim_key: String in [
			"Idle", "Walk", "Jog_Fwd", "Run", "Sprint",
			"WallRun", "WallRun_Loop", "Glide", "Glide_Dive",
			"Guard_Block", "Guard_Block_Loop", "Crouch_Idle", "CrouchIdle", "Push", "Driving",
		]:
			var found: StringName = _resolve_anim_name(anim_key)
			if not found.is_empty():
				var anim: Animation = _anim_player.get_animation(found)
				if anim != null:
					anim.loop_mode = Animation.LOOP_LINEAR
		_setup_animation_tree()
		if not _anim_tree_ready:
			_play_anim("Idle", 1.0, 0.0)

	if _skeleton != null:
		if not using_remodeled_or_dropin:
			_attach_hood_and_coat_tails(_skeleton)
		_setup_weapon_bone_mounts(_skeleton)
		_refresh_weapon_meshes(true)

		_tendrils = get_node_or_null("BiomassTendrils") as BiomassTendrils
		if _tendrils == null:
			_tendrils = BiomassTendrils.new()
			_tendrils.name = "BiomassTendrils"
			add_child(_tendrils)
		_tendrils.bind_skeleton(_skeleton)


func _setup_animation_tree() -> void:
	_clear_anim_tree()
	if _anim_player == null or _anim_player.get_parent() == null:
		return
	var anim_list: PackedStringArray = _anim_player.get_animation_list()
	if anim_list.is_empty():
		return

	var host: Node = _anim_player.get_parent()
	_anim_tree = AnimationTree.new()
	_anim_tree.name = "PlayerAnimationTree"
	_anim_tree.process_priority = -10
	host.add_child(_anim_tree)

	_anim_tree.anim_player = _anim_tree.get_path_to(_anim_player)
	_anim_tree.root_node = _anim_player.root_node

	var bt := AnimationNodeBlendTree.new()
	_blend_tree = bt

	# 1. Locomotion 1D BlendSpace (Idle -> Walk -> Jog_Fwd -> Sprint)
	var loco_bs := AnimationNodeBlendSpace1D.new()
	loco_bs.min_space = 0.0
	loco_bs.max_space = 1.0
	loco_bs.blend_mode = AnimationNodeBlendSpace1D.BLEND_MODE_INTERPOLATED
	var idle_clip: StringName = _resolve_anim_chain(["Idle"])
	if idle_clip.is_empty():
		idle_clip = StringName(anim_list[0])
	var walk_clip: StringName = _resolve_anim_chain(["Walk", String(idle_clip)])
	var jog_clip: StringName = _resolve_anim_chain(["Jog_Fwd", "Run", "Walk", String(idle_clip)])
	var sprint_clip: StringName = _resolve_anim_chain(["Sprint", "Run", "Jog_Fwd", "Walk", String(idle_clip)])

	_add_blend_space_point(loco_bs, idle_clip, 0.0, &"idle")
	_add_blend_space_point(loco_bs, walk_clip, 0.35, &"walk")
	_add_blend_space_point(loco_bs, jog_clip, 0.68, &"jog")
	_add_blend_space_point(loco_bs, sprint_clip, 1.0, &"sprint")
	_locomotion_blend_space = loco_bs

	var loco_ts := AnimationNodeTimeScale.new()
	bt.add_node(&"Locomotion", loco_bs, Vector2(-680, -140))
	bt.add_node(&"LocoTimeScale", loco_ts, Vector2(-460, -140))
	bt.connect_node(&"LocoTimeScale", 0, &"Locomotion")

	# 2. Full-Body StateTransition (Locomotion + Jump/Fall/WallRun/Glide/AirDash/Crouch/GroundPound/HeavyLand/Consume/Vault/Devastator/Driving)
	var state_specs: Array[Array] = [
		[&"jump", ["Jump_Start", "Jump", String(idle_clip)]],
		[&"fall", ["Fall", "Jump", String(idle_clip)]],
		[&"wall_run", ["WallRun_Loop", "WallRun", "Sprint", "Run", String(idle_clip)]],
		[&"glide", ["Glide_Dive", "Glide", String(idle_clip)]],
		[&"air_dash", ["AirDash_Surge", "AirDash", "Sprint", "Run", String(idle_clip)]],
		[&"crouch", ["Crouch_Idle", "CrouchIdle", String(idle_clip)]],
		[&"ground_pound", ["HeavyLand_3Pt", "HeavyLand", "Fall", String(idle_clip)]],
		[&"heavy_land", ["HeavyLand_3Pt", "HeavyLand", "Jump_Land", "Land", String(idle_clip)]],
		[&"consume", ["Consume_Grab", "Consume", "Interact", String(idle_clip)]],
		[&"vault", ["Roll", "Jump_Start", "Jump", "Sprint", "Run", String(idle_clip)]],
		[&"devastator", ["Devastator_Groundspike", "HeavyLand_3Pt", "HeavyLand", String(idle_clip)]],
		[&"driving", ["Driving", String(idle_clip)]],
	]

	var state_trans := AnimationNodeTransition.new()
	state_trans.xfade_time = 0.12
	state_trans.input_count = 1 + state_specs.size()
	state_trans.set_input_name(0, &"locomotion")
	bt.add_node(&"StateTransition", state_trans, Vector2(-180, -40))
	bt.connect_node(&"StateTransition", 0, &"LocoTimeScale")

	for i: int in range(state_specs.size()):
		var spec: Array = state_specs[i]
		var state_key: StringName = spec[0] as StringName
		var cands: Array = spec[1] as Array
		var clip_name: StringName = _resolve_anim_chain(cands)
		if clip_name.is_empty():
			clip_name = idle_clip
		var clip_node := AnimationNodeAnimation.new()
		clip_node.animation = clip_name
		var node_id := StringName("StateClip_" + String(state_key))
		bt.add_node(node_id, clip_node, Vector2(-500, 40 + i * 70))
		state_trans.set_input_name(i + 1, state_key)
		bt.connect_node(&"StateTransition", i + 1, node_id)

	var state_ts := AnimationNodeTimeScale.new()
	bt.add_node(&"StateTimeScale", state_ts, Vector2(60, -40))
	bt.connect_node(&"StateTimeScale", 0, &"StateTransition")

	# 3. UpperBody Bone-Mask Layer (ping-pong A/B transition for smooth attack/block/grab/morph overlays)
	_upper_clip_a = AnimationNodeAnimation.new()
	_upper_clip_a.animation = idle_clip
	_upper_clip_b = AnimationNodeAnimation.new()
	_upper_clip_b.animation = idle_clip

	var upper_trans := AnimationNodeTransition.new()
	upper_trans.xfade_time = 0.08
	upper_trans.input_count = 2
	upper_trans.set_input_name(0, &"slot_a")
	upper_trans.set_input_name(1, &"slot_b")

	var upper_ts := AnimationNodeTimeScale.new()
	bt.add_node(&"UpperClipA", _upper_clip_a, Vector2(-460, 260))
	bt.add_node(&"UpperClipB", _upper_clip_b, Vector2(-460, 360))
	bt.add_node(&"UpperTransition", upper_trans, Vector2(-220, 300))
	bt.add_node(&"UpperTimeScale", upper_ts, Vector2(20, 300))
	bt.connect_node(&"UpperTransition", 0, &"UpperClipA")
	bt.connect_node(&"UpperTransition", 1, &"UpperClipB")
	bt.connect_node(&"UpperTimeScale", 0, &"UpperTransition")

	var upper_blend := AnimationNodeBlend2.new()
	upper_blend.filter_enabled = true
	_configure_upper_body_filter(upper_blend)
	_upper_body_blend_node = upper_blend

	bt.add_node(&"UpperBodyBlend", upper_blend, Vector2(260, 40))
	bt.connect_node(&"UpperBodyBlend", 0, &"StateTimeScale")
	bt.connect_node(&"UpperBodyBlend", 1, &"UpperTimeScale")

	# 4. Master Hitstop TimeScale -> output
	var master_ts := AnimationNodeTimeScale.new()
	bt.add_node(&"MasterTimeScale", master_ts, Vector2(480, 40))
	bt.connect_node(&"MasterTimeScale", 0, &"UpperBodyBlend")
	bt.connect_node(&"output", 0, &"MasterTimeScale")

	_anim_tree.tree_root = bt
	_anim_tree.set("parameters/Locomotion/blend_position", 0.0)
	_anim_tree.set("parameters/LocoTimeScale/scale", 1.0)
	_anim_tree.set("parameters/StateTimeScale/scale", 1.0)
	_anim_tree.set("parameters/UpperTimeScale/scale", 1.0)
	_anim_tree.set("parameters/UpperBodyBlend/blend_amount", 0.0)
	_anim_tree.set("parameters/MasterTimeScale/scale", 0.0 if _hitstop_paused else 1.0)
	_anim_tree.set("parameters/StateTransition/transition_request", "locomotion")
	_anim_tree.set("parameters/UpperTransition/transition_request", "slot_a")

	_current_tree_state = &"locomotion"
	_upper_slot_is_a = true
	_upper_current_clip = idle_clip
	_upper_blend_amount = 0.0
	_loco_blend_pos = 0.0
	_anim_tree.active = not _hitstop_paused
	_anim_tree_ready = true


func _add_blend_space_point(bs: AnimationNodeBlendSpace1D, clip_name: StringName, pos: float, point_name: StringName = &"") -> void:
	var anim_node := AnimationNodeAnimation.new()
	anim_node.animation = clip_name
	bs.add_blend_point(anim_node, pos, -1, point_name if not point_name.is_empty() else clip_name)


func _get_skeleton_anim_path() -> String:
	if _skeleton == null or _anim_player == null:
		return "Skeleton3D"
	var anim_root: Node = null
	if not _anim_player.root_node.is_empty():
		anim_root = _anim_player.get_node_or_null(_anim_player.root_node)
	if anim_root == null:
		anim_root = _anim_player.get_parent()
	if anim_root == null:
		return String(_skeleton.name)
	var parts: Array[String] = []
	var cur: Node = _skeleton
	while cur != null and cur != anim_root:
		parts.append(String(cur.name))
		cur = cur.get_parent()
	if cur == anim_root and not parts.is_empty():
		parts.reverse()
		return "/".join(parts)
	return String(_skeleton.name)


func _configure_upper_body_filter(upper_blend: AnimationNodeBlend2) -> void:
	_upper_body_filter_paths.clear()
	if upper_blend == null or _skeleton == null:
		return

	var skel_path: String = _get_skeleton_anim_path()
	var upper_bone_set: Dictionary = {}
	var spine_root_idx: int = int(_bone_cache.get("Spine", -1))

	# 1. Include spine root and every bone descending from it (chest, neck, head, shoulders, arms, hands, fingers).
	if spine_root_idx != -1:
		upper_bone_set[spine_root_idx] = true
		for bi: int in range(_skeleton.get_bone_count()):
			var cur: int = bi
			var guard: int = 0
			while cur != -1 and guard < 64:
				if cur == spine_root_idx:
					upper_bone_set[bi] = true
					break
				cur = _skeleton.get_bone_parent(cur)
				guard += 1

	# 2. Fallback/supplement token match supporting both DEF-* and mixamorig:* / mixamorig_* skeletons.
	for bi: int in range(_skeleton.get_bone_count()):
		var bname: String = _skeleton.get_bone_name(bi)
		var low: String = bname.to_lower()
		var is_lower: bool = (
			low.contains("hips")
			or low.contains("pelvis")
			or low == "root"
			or low.contains("thigh")
			or low.contains("upleg")
			or low.contains("shin")
			or low.contains("calf")
			or low.contains("foot")
			or low.contains("toe")
			or (low.contains("leg") and not low.contains("arm"))
		)
		if is_lower:
			upper_bone_set.erase(bi)
			continue
		if (
			low.contains("spine")
			or low.contains("chest")
			or low.contains("neck")
			or low.contains("head")
			or low.contains("shoulder")
			or low.contains("clavicle")
			or low.contains("arm")
			or low.contains("forearm")
			or low.contains("hand")
			or low.contains("thumb")
			or low.contains("index")
			or low.contains("middle")
			or low.contains("ring")
			or low.contains("pinky")
			or low.contains("finger")
			or low.contains("def-f_")
		):
			upper_bone_set[bi] = true

	for bi_v: Variant in upper_bone_set.keys():
		var bi: int = int(bi_v)
		var bname: String = _skeleton.get_bone_name(bi)
		var track_path := NodePath("%s:%s" % [skel_path, bname])
		upper_blend.set_filter_path(track_path, true)
		_upper_body_filter_paths.append(track_path)


func _set_tree_state(state_key: StringName, force_restart: bool = false) -> void:
	if not _anim_tree_ready or _anim_tree == null:
		return
	if _current_tree_state != state_key or force_restart:
		_current_tree_state = state_key
		_anim_tree.set("parameters/StateTransition/transition_request", String(state_key))


func _request_upper_body_clip(clip_name: StringName, force_restart: bool = false) -> void:
	if not _anim_tree_ready or _anim_tree == null or clip_name.is_empty():
		return
	if not force_restart and _upper_current_clip == clip_name:
		return
	_upper_current_clip = clip_name
	_upper_slot_is_a = not _upper_slot_is_a
	if _upper_slot_is_a:
		if _upper_clip_a != null:
			_upper_clip_a.animation = clip_name
		_anim_tree.set("parameters/UpperTransition/transition_request", "slot_a")
	else:
		if _upper_clip_b != null:
			_upper_clip_b.animation = clip_name
		_anim_tree.set("parameters/UpperTransition/transition_request", "slot_b")


func _is_full_body_action_name(anim_name: String) -> bool:
	if anim_name.is_empty():
		return false
	var low: String = anim_name.to_lower()
	for pref: String in FULL_BODY_ACTION_PREFIXES:
		if low.begins_with(pref) or low.contains(pref):
			return true
	return false


func _map_full_body_action_to_tree_state(anim_name: String) -> StringName:
	var low: String = anim_name.to_lower()
	if low.contains("devastator"):
		return &"devastator"
	if low.contains("consume"):
		return &"consume"
	if low.contains("vault") or low.contains("roll"):
		return &"vault"
	return &"heavy_land"


func swap_disguise_model(model_path: String) -> bool:
	if model_slot == null:
		return false
	if model_path == _current_disguise_path:
		return true

	var new_rig: Node3D = null
	if model_path.is_empty():
		new_rig = DropinAssetLoader.load_hero_instance(1.80)
		if new_rig == null and ResourceLoader.exists("res://assets/characters/protagonist_base.glb"):
			var packed: PackedScene = ResourceLoader.load("res://assets/characters/protagonist_base.glb") as PackedScene
			if packed != null:
				new_rig = packed.instantiate() as Node3D
	else:
		if not ResourceLoader.exists(model_path):
			return false
		new_rig = DropinAssetLoader.load_normalized_scene(model_path, 1.80)
		if new_rig != null:
			DropinAssetLoader.ensure_animation_player(new_rig)

	if new_rig == null:
		return false

	for child: Node in model_slot.get_children():
		model_slot.remove_child(child)
		child.queue_free()

	new_rig.name = "DropinHero" if model_path.is_empty() else "DisguiseRig"
	new_rig.position = Vector3(0.0, -0.9, 0.0)
	model_slot.add_child(new_rig)
	_current_disguise_path = model_path
	_using_dropin = true
	_bind_rig_from_model_slot(true)
	return true


func play_action_animation(anim_name: String, speed_scale: float = 1.0) -> void:
	_action_anim_override = anim_name
	_action_anim_speed = maxf(speed_scale, 0.1)
	if anim_name.is_empty():
		return
	if _anim_tree_ready and _anim_tree != null:
		if _is_full_body_action_name(anim_name):
			var state_key: StringName = _map_full_body_action_to_tree_state(anim_name)
			_anim_tree.set("parameters/StateTimeScale/scale", _action_anim_speed)
			_set_tree_state(state_key, true)
		else:
			var resolved: StringName = _resolve_anim_chain([anim_name, "Sword_Attack", "Punch_Jab", "Idle"])
			if not resolved.is_empty():
				_request_upper_body_clip(resolved, true)
				_anim_tree.set("parameters/UpperTimeScale/scale", _action_anim_speed)
				_upper_blend_amount = 1.0
				_anim_tree.set("parameters/UpperBodyBlend/blend_amount", 1.0)
	else:
		_last_anim_name = &""
		_play_anim_chain([anim_name, "Sword_Attack", "Punch_Jab", "Idle"], _action_anim_speed, 0.06)


func clear_action_animation() -> void:
	_action_anim_override = ""
	_action_anim_speed = 1.0
	_retract_whipfist_lash()


func trigger_whipfist_showcase() -> void:
	play_action_animation("Whip_Lash", 0.15)
	trigger_weapon_surge(0.42)
	_trigger_whipfist_lash(&"heavy", true)


func trigger_weapon_surge(intensity: float = 0.6) -> void:
	_weapon_surge = clampf(maxf(_weapon_surge, intensity), 0.0, 1.0)
	if _tendrils != null and intensity >= 0.65:
		_tendrils.trigger_flare(intensity)


func sync_power_visuals(offensive_id: StringName, defensive_id: StringName) -> void:
	var offensive_changed: bool = _active_offensive_id != offensive_id
	var changed: bool = offensive_changed or (_active_defensive_id != defensive_id)
	_active_offensive_id = offensive_id
	_active_defensive_id = defensive_id
	if changed or offensive_id != &"whipfist":
		_retract_whipfist_lash()
	if changed:
		_weapon_morph_progress = 0.0
		if offensive_changed and offensive_id != &"fists":
			_morph_overlay_timer = 0.22
		_refresh_weapon_meshes(false)


func get_active_weapon_nodes() -> Array[Node3D]:
	var active: Array[Node3D] = []
	for key_v: Variant in _weapon_instances.keys():
		var key: String = str(key_v)
		var node: Node3D = _weapon_instances[key] as Node3D
		if node != null and is_instance_valid(node) and node.visible and bool(_weapon_key_target_visible.get(key, false)):
			active.append(node)
	return active


func _resolve_owner_player() -> void:
	var cur: Node = get_parent()
	while cur != null:
		if cur is Player or cur.is_in_group(&"player"):
			_owner_player = cur
			return
		cur = cur.get_parent()


func _on_power_changed(slot: StringName, power_id: StringName) -> void:
	if slot == &"offensive":
		sync_power_visuals(power_id, _active_defensive_id)
	elif slot == &"defensive":
		sync_power_visuals(_active_offensive_id, power_id)


func _on_attack_performed(attacker: Node, attack_type: StringName, power_id: StringName) -> void:
	if _owner_player == null:
		_resolve_owner_player()
	if _owner_player == null or attacker != _owner_player:
		return
	if power_id == &"whipfist":
		_trigger_whipfist_lash(attack_type, false)


func _ensure_whipfist_chain() -> void:
	if _whip_container == null or not is_instance_valid(_whip_container):
		_whip_container = Node3D.new()
		_whip_container.name = "WhipfistLashContainer"
		_whip_container.visible = false
		add_child(_whip_container)
	if not _whip_segments.is_empty():
		return
	if not ResourceLoader.exists(WHIPFIST_SEGMENT_GLB_PATH):
		return
	var packed: PackedScene = ResourceLoader.load(WHIPFIST_SEGMENT_GLB_PATH) as PackedScene
	if packed == null:
		return
	var seg_total: int = maxi(whipfist_segment_count, 6)
	for i: int in range(seg_total):
		var raw_seg: Node = packed.instantiate()
		if raw_seg == null:
			continue
		var cleaned: Node = DropinAssetLoader.strip_colliders_safe(raw_seg)
		var seg_node: Node3D = cleaned as Node3D
		if seg_node == null:
			if cleaned != null:
				cleaned.free()
			continue
		seg_node.name = "WhipfistSegment_%02d" % i
		seg_node.visible = false
		_apply_weapon_shader(seg_node, false, true, "")
		_whip_container.add_child(seg_node)
		_whip_segments.append(seg_node)


func _trigger_whipfist_lash(attack_type: StringName, showcase_pinned: bool) -> void:
	_ensure_whipfist_chain()
	_whip_active = true
	_whip_showcase_pinned = showcase_pinned
	_whip_attack_type = attack_type
	_whip_duration = 0.52 if attack_type == &"heavy" else 0.42
	_whip_elapsed = _whip_duration * 0.42 if showcase_pinned else 0.0
	_pose_whipfist_chain(0.88 if showcase_pinned else 0.35)


func _retract_whipfist_lash() -> void:
	_whip_active = false
	_whip_showcase_pinned = false
	_whip_elapsed = 0.0
	if _whip_container != null and is_instance_valid(_whip_container):
		_whip_container.visible = false
	for seg: Node3D in _whip_segments:
		if seg != null and is_instance_valid(seg):
			seg.visible = false


func _pose_whipfist_chain(extension_ratio: float) -> void:
	if _whip_container == null or not is_instance_valid(_whip_container) or _whip_segments.is_empty():
		return
	var active_ext: float = clampf(extension_ratio, 0.0, 1.0)
	if active_ext <= 0.01:
		_retract_whipfist_lash()
		return
	_whip_container.visible = true

	var origin_local: Vector3 = Vector3(0.32, 0.32, -0.35)
	if _right_hand_mount != null and is_instance_valid(_right_hand_mount):
		origin_local = to_local(_right_hand_mount.global_position)
	_whip_container.position = origin_local

	var seg_count: int = _whip_segments.size()
	var wave_phase: float = 0.65 if _whip_showcase_pinned else (_pose_time * 9.5)
	var wt: float = clampf(_whip_elapsed / maxf(_whip_duration, 0.05), 0.0, 1.0)
	var sweep_arc: float = 0.24 if _whip_showcase_pinned else (0.30 * sin(wt * PI))
	var curve_pts: Array[Vector3] = []
	curve_pts.resize(seg_count + 1)
	curve_pts[0] = Vector3.ZERO
	var cursor: Vector3 = Vector3.ZERO
	for idx: int in range(seg_count):
		var u_mid: float = (float(idx) + 0.5) / float(seg_count)
		var seg_scale_m: float = lerpf(1.12, 0.55, pow(u_mid, 0.85))
		var step_len: float = whipfist_segment_step * seg_scale_m * 0.95 * active_ext
		var s_env: float = sin(u_mid * PI * 0.92)
		var lat_x: float = (
			sin(u_mid * PI * 1.90 - wave_phase) * 0.42 * s_env
			- sweep_arc * pow(u_mid, 1.20) * 0.85
		)
		var arc_y: float = (
			sin(u_mid * PI * 2.15 + 0.15 - wave_phase * 0.35) * 0.56 * s_env
			+ 0.14 * sin(u_mid * PI)
		)
		var dir: Vector3 = Vector3(lat_x, arc_y, -1.0).normalized()
		cursor += dir * step_len
		curve_pts[idx + 1] = cursor

	for idx: int in range(seg_count):
		var seg: Node3D = _whip_segments[idx]
		if seg == null or not is_instance_valid(seg):
			continue
		var u: float = float(idx) / float(maxi(seg_count - 1, 1))
		var p0: Vector3 = curve_pts[idx]
		var p1: Vector3 = curve_pts[idx + 1]
		var dir: Vector3 = p1 - p0
		if dir.length_squared() < 0.00001:
			dir = Vector3.FORWARD
		else:
			dir = dir.normalized()
		var up_y: Vector3 = dir
		var ref_axis: Vector3 = Vector3.UP if absf(up_y.dot(Vector3.UP)) < 0.94 else Vector3.RIGHT
		var right_x: Vector3 = up_y.cross(ref_axis).normalized()
		var fwd_z: Vector3 = right_x.cross(up_y).normalized()
		var seg_scale: float = lerpf(1.12, 0.55, pow(u, 0.85)) * lerpf(0.68, 1.0, active_ext)
		var twist_angle: float = u * PI * 2.4 + wave_phase * 0.5
		var seg_basis: Basis = Basis(right_x, up_y, fwd_z).rotated(up_y, twist_angle).scaled(Vector3.ONE * seg_scale)
		seg.visible = true
		seg.position = p0
		seg.basis = seg_basis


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
	for child: Node in root.get_children():
		var found: Node = _find_node_of_type(child, target_type)
		if found != null:
			return found
	return null


func _cache_bones(skel: Skeleton3D) -> void:
	_bone_cache.clear()
	# Map both 53-bone DEF-* UAL skeleton names and legacy Mixamo names onto unified logical keys.
	var candidates: Dictionary = {
		"Hips": ["DEF-hips", "Hips"],
		"Spine": ["DEF-spine.001", "Spine"],
		"Spine1": ["DEF-spine.002", "Spine1"],
		"Spine2": ["DEF-spine.003", "Spine2"],
		"Neck": ["DEF-neck", "Neck"],
		"Head": ["DEF-head", "Head"],
		"LeftShoulder": ["DEF-shoulder.L", "LeftShoulder"],
		"RightShoulder": ["DEF-shoulder.R", "RightShoulder"],
		"LeftArm": ["DEF-upper_arm.L", "LeftArm"],
		"RightArm": ["DEF-upper_arm.R", "RightArm"],
		"LeftForeArm": ["DEF-forearm.L", "LeftForeArm"],
		"RightForeArm": ["DEF-forearm.R", "RightForeArm"],
		"LeftHand": ["DEF-hand.L", "LeftHand"],
		"RightHand": ["DEF-hand.R", "RightHand"],
		"LeftUpLeg": ["DEF-thigh.L", "LeftUpLeg"],
		"RightUpLeg": ["DEF-thigh.R", "RightUpLeg"],
		"LeftLeg": ["DEF-shin.L", "LeftLeg"],
		"RightLeg": ["DEF-shin.R", "RightLeg"],
		"LeftFoot": ["DEF-foot.L", "LeftFoot"],
		"RightFoot": ["DEF-foot.R", "RightFoot"],
	}
	for logical_v: Variant in candidates.keys():
		var logical: String = str(logical_v)
		var aliases: Array = candidates[logical] as Array
		var matched: int = -1
		for alias_v: Variant in aliases:
			var alias: String = str(alias_v)
			for i: int in range(skel.get_bone_count()):
				var bname: String = skel.get_bone_name(i)
				if bname == alias or bname.ends_with(":" + alias) or bname.ends_with("_" + alias):
					matched = i
					break
			if matched != -1:
				break
		if matched != -1:
			_bone_cache[logical] = matched


func _bone_scale_comp(skel: Skeleton3D) -> Vector3:
	var s: Vector3 = skel.global_transform.basis.get_scale()
	var avg: float = (absf(s.x) + absf(s.y) + absf(s.z)) / 3.0
	if avg > 0.0001 and absf(avg - 1.0) > 0.01:
		return Vector3.ONE / avg
	return Vector3.ONE


func _clear_weapon_mounts() -> void:
	_retract_whipfist_lash()
	for k_v: Variant in _weapon_instances.keys():
		var inst: Node3D = _weapon_instances[k_v] as Node3D
		if inst != null and is_instance_valid(inst):
			inst.queue_free()
	_weapon_instances.clear()
	_weapon_key_materials.clear()
	_weapon_key_morph.clear()
	_weapon_key_target_visible.clear()
	if _armor_helm_node != null and is_instance_valid(_armor_helm_node):
		_armor_helm_node.queue_free()
	_armor_helm_node = null
	_armor_undersuit_applied = false
	_musclemass_accent_applied = false
	_weapon_materials.clear()
	_right_hand_mount = null
	_left_hand_mount = null
	_right_forearm_mount = null
	_left_forearm_mount = null
	_torso_armor_mount = null
	_head_armor_mount = null


func _setup_weapon_bone_mounts(skel: Skeleton3D) -> void:
	var comp: Vector3 = _bone_scale_comp(skel)
	_right_hand_mount = _create_bone_mount(skel, "RightHand", "RightHandWeaponMount", comp)
	_left_hand_mount = _create_bone_mount(skel, "LeftHand", "LeftHandWeaponMount", comp)
	_right_forearm_mount = _create_bone_mount(skel, "RightForeArm", "RightForeArmWeaponMount", comp)
	_left_forearm_mount = _create_bone_mount(skel, "LeftForeArm", "LeftForeArmWeaponMount", comp)
	_torso_armor_mount = _create_bone_mount(skel, "Spine1", "TorsoArmorMount", comp)
	_head_armor_mount = _create_bone_mount(skel, "Head", "HeadArmorMount", comp)


func _create_bone_mount(skel: Skeleton3D, logical_bone: String, mount_name: String, comp: Vector3) -> Node3D:
	if not _bone_cache.has(logical_bone):
		return null
	var attach := BoneAttachment3D.new()
	attach.name = mount_name
	attach.bone_name = skel.get_bone_name(int(_bone_cache[logical_bone]))
	skel.add_child(attach)
	var holder := Node3D.new()
	holder.name = mount_name + "_Holder"
	holder.scale = comp
	attach.add_child(holder)
	return holder


func _refresh_weapon_meshes(immediate_hide: bool = false) -> void:
	var desired_keys: Dictionary = {}

	# Offensive biomass weapon meshes aligned along exact UAL forearm/wrist pivots.
	match _active_offensive_id:
		&"claws":
			desired_keys["claws_r"] = ["res://assets/remodeled/weapons/claws_r.glb", _right_hand_mount]
			desired_keys["claws_l"] = ["res://assets/remodeled/weapons/claws_l.glb", _left_hand_mount]
		&"blade":
			var blade_mount: Node3D = _right_forearm_mount if _right_forearm_mount != null else _right_hand_mount
			desired_keys["blade_r"] = ["res://assets/remodeled/weapons/blade_r.glb", blade_mount]
		&"hammerfist":
			desired_keys["hammerfist_r"] = ["res://assets/remodeled/weapons/hammerfist_r.glb", _right_hand_mount]
			desired_keys["hammerfist_l"] = ["res://assets/remodeled/weapons/hammerfist_l.glb", _left_hand_mount]
		&"whipfist":
			desired_keys["whipfist_arm"] = ["res://assets/remodeled/weapons/whipfist_arm.glb", _right_hand_mount]
		_:
			pass

	# Defensive biomass shield / armor carapace.
	match _active_defensive_id:
		&"shield":
			var shield_mount: Node3D = _left_forearm_mount if _left_forearm_mount != null else _left_hand_mount
			desired_keys["shield_l"] = ["res://assets/remodeled/weapons/shield_l.glb", shield_mount]
		&"armor":
			desired_keys["armor_carapace"] = ["res://assets/remodeled/weapons/armor_carapace.glb", _torso_armor_mount]
		_:
			pass

	# Smooth retract dissolve: mark previously visible non-desired keys for 0.18s retract (1.0 -> 0.0) instead of 1-frame pop!
	for k_v: Variant in _weapon_instances.keys():
		var key: String = str(k_v)
		if desired_keys.has(key):
			continue
		var node: Node3D = _weapon_instances[key] as Node3D
		_weapon_key_target_visible[key] = false
		if immediate_hide or node == null or not is_instance_valid(node) or not node.visible:
			_weapon_key_morph[key] = 0.0
			if node != null and is_instance_valid(node):
				node.visible = false
			if key == "armor_carapace" and _armor_helm_node != null and is_instance_valid(_armor_helm_node):
				_armor_helm_node.visible = false
		else:
			# Ensure retracting mesh starts from at least its current progress (or 1.0 if newly retracted)
			var cur_mp: float = float(_weapon_key_morph.get(key, 1.0))
			if cur_mp <= 0.05:
				cur_mp = 1.0
			_weapon_key_morph[key] = cur_mp
			_apply_key_shader_params(key, cur_mp, _weapon_surge)

	# Show/unveil desired weapon meshes.
	for key_v: Variant in desired_keys.keys():
		var key: String = str(key_v)
		var spec: Array = desired_keys[key] as Array
		var glb_path: String = str(spec[0])
		var mount: Node3D = spec[1] as Node3D
		var was_active: bool = bool(_weapon_key_target_visible.get(key, false))
		_show_weapon_on_mount(key, glb_path, mount)
		_weapon_key_target_visible[key] = true
		if immediate_hide:
			_weapon_key_morph[key] = 1.0
		elif not was_active:
			_weapon_key_morph[key] = float(_weapon_key_morph.get(key, 0.0))
		_apply_key_shader_params(key, float(_weapon_key_morph.get(key, 1.0)), _weapon_surge)

	# Keep armor undersuit sealed while Bio-Armor is equipped; Musclemass dark-sinew accent when active without Bio-Armor.
	if _active_defensive_id == &"armor":
		_set_musclemass_accent_active(false)
		_set_armor_undersuit_active(true)
	else:
		if immediate_hide or not _weapon_instances.has("armor_carapace") or not (_weapon_instances["armor_carapace"] as Node3D).visible:
			_set_armor_undersuit_active(false)
		_set_musclemass_accent_active(_active_offensive_id == &"musclemass")


func _apply_key_shader_params(cache_key: String, morph_val: float, surge_val: float) -> void:
	if not _weapon_key_materials.has(cache_key):
		return
	var mats: Array = _weapon_key_materials[cache_key] as Array
	for m_v: Variant in mats:
		var mat: ShaderMaterial = m_v as ShaderMaterial
		if mat != null:
			mat.set_shader_parameter("morph_progress", clampf(morph_val, 0.0, 1.0))
			mat.set_shader_parameter("surge_intensity", clampf(surge_val, 0.0, 1.0))


func _set_armor_undersuit_active(active: bool) -> void:
	if _armor_undersuit_applied == active or model_slot == null:
		return
	_armor_undersuit_applied = active
	if active and _armor_undersuit_mat == null:
		_armor_undersuit_mat = StandardMaterial3D.new()
		_armor_undersuit_mat.albedo_color = Color(0.055, 0.058, 0.066, 1.0)
		_armor_undersuit_mat.roughness = 0.62
		_armor_undersuit_mat.metallic = 0.24
		_armor_undersuit_mat.emission_enabled = false

	var stack: Array[Node] = [model_slot]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi: MeshInstance3D = n as MeshInstance3D
			var lname: String = String(mi.name).to_lower()
			if mi.skin != null or lname.contains("zero") or lname.contains("body") or lname.contains("hero"):
				var sc: int = mi.mesh.get_surface_count() if mi.mesh != null else 0
				for si: int in range(sc):
					var base_m: Material = mi.mesh.surface_get_material(si)
					var mname: String = base_m.resource_name.to_lower() if base_m != null else ""
					if mname.contains("shirt") or mname.contains("hoodie") or mname.contains("skin") or mname.contains("eye") or mname.contains("jacket") or mname.contains("stripe") or mname.contains("cuff"):
						mi.set_surface_override_material(si, _armor_undersuit_mat if active else null)
		for child: Node in n.get_children():
			stack.append(child)


func _set_musclemass_accent_active(active: bool) -> void:
	if _musclemass_accent_applied == active or model_slot == null:
		return
	if active and _armor_undersuit_applied:
		return
	_musclemass_accent_applied = active
	if active and _musclemass_sinew_mat == null:
		# Restrained dark-sinew material accent (strictly zero emission per ART_BIBLE).
		_musclemass_sinew_mat = StandardMaterial3D.new()
		_musclemass_sinew_mat.albedo_color = Color(0.145, 0.052, 0.055, 1.0)
		_musclemass_sinew_mat.roughness = 0.44
		_musclemass_sinew_mat.metallic = 0.06
		_musclemass_sinew_mat.emission_enabled = false

	var stack: Array[Node] = [model_slot]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi: MeshInstance3D = n as MeshInstance3D
			var lname: String = String(mi.name).to_lower()
			if mi.skin != null or lname.contains("zero") or lname.contains("body") or lname.contains("hero"):
				var sc: int = mi.mesh.get_surface_count() if mi.mesh != null else 0
				for si: int in range(sc):
					var base_m: Material = mi.mesh.surface_get_material(si)
					var mname: String = base_m.resource_name.to_lower() if base_m != null else ""
					if mname.contains("stripe") or mname.contains("cuff") or mname.contains("crimson"):
						if not _armor_undersuit_applied:
							mi.set_surface_override_material(si, _musclemass_sinew_mat if active else null)
		for child: Node in n.get_children():
			stack.append(child)


func _show_weapon_on_mount(cache_key: String, glb_path: String, mount: Node3D) -> void:
	if mount == null or glb_path.is_empty():
		return
	if _weapon_instances.has(cache_key):
		var cached: Node3D = _weapon_instances[cache_key] as Node3D
		if cached != null and is_instance_valid(cached):
			cached.visible = true
			if cache_key == "armor_carapace" and _armor_helm_node != null and is_instance_valid(_armor_helm_node):
				_armor_helm_node.visible = true
			return
	if not ResourceLoader.exists(glb_path):
		return
	var res: Resource = ResourceLoader.load(glb_path)
	var packed: PackedScene = res as PackedScene
	if packed == null:
		return
	var raw_node: Node = packed.instantiate()
	if raw_node == null:
		return
	var cleaned: Node = DropinAssetLoader.strip_colliders_safe(raw_node)
	var weapon_node: Node3D = cleaned as Node3D
	if weapon_node == null:
		if cleaned != null:
			cleaned.free()
		return
	weapon_node.name = "Weapon_" + cache_key
	_apply_weapon_shader(weapon_node, cache_key == "armor_carapace", false, cache_key)
	mount.add_child(weapon_node)
	_weapon_instances[cache_key] = weapon_node

	# Track ArmorHelm directly on DEF-head so the faceted predator helmet hugs Alex's skull
	# cleanly through every lean, slash, and sprint pose (zero bobblehead/bowling-ball offset!).
	if cache_key == "armor_carapace" and _head_armor_mount != null:
		var helm: Node3D = _find_node_by_name_ci(weapon_node, "armorhelm")
		if helm != null:
			var helm_parent: Node = helm.get_parent()
			if helm_parent != null:
				helm_parent.remove_child(helm)
			helm.transform = Transform3D.IDENTITY
			_head_armor_mount.add_child(helm)
			_armor_helm_node = helm


func _find_node_by_name_ci(root: Node, target_lower: String) -> Node3D:
	if String(root.name).to_lower() == target_lower and root is Node3D:
		return root as Node3D
	for child: Node in root.get_children():
		var found: Node3D = _find_node_by_name_ci(child, target_lower)
		if found != null:
			return found
	return null


func _apply_weapon_shader(root: Node, is_armor: bool = false, is_whip_segment: bool = false, cache_key: String = "") -> void:
	if WEAPON_SHADER == null:
		return
	var key_list: Array = []
	if not cache_key.is_empty():
		if not _weapon_key_materials.has(cache_key):
			_weapon_key_materials[cache_key] = []
		key_list = _weapon_key_materials[cache_key] as Array

	var stack: Array[Node] = [root]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is MeshInstance3D:
			var mi: MeshInstance3D = n as MeshInstance3D
			var surf_count: int = mi.mesh.get_surface_count() if mi.mesh != null else 0
			for si: int in range(surf_count):
				var mat := ShaderMaterial.new()
				mat.shader = WEAPON_SHADER
				mat.set_shader_parameter("surge_intensity", 0.0)
				mat.set_shader_parameter("morph_progress", _weapon_morph_progress)
				var src_std: StandardMaterial3D = mi.mesh.surface_get_material(si) as StandardMaterial3D
				var mname: String = src_std.resource_name.to_lower() if src_std != null else ""
				if is_armor:
					# Wet-obsidian chitin exo-armor with cool steel-slate specular highlights (zero bronze glare, 0.0 idle emission)
					if mname.contains("edge"):
						mat.set_shader_parameter("carapace_color", Color(0.11, 0.12, 0.145))
						mat.set_shader_parameter("ridge_highlight_color", Color(0.28, 0.30, 0.35))
						mat.set_shader_parameter("carapace_metallic", 0.76)
						mat.set_shader_parameter("carapace_roughness", 0.22)
						mat.set_shader_parameter("wetness", 0.55)
						mat.set_shader_parameter("use_textures", 0.74)
					elif mname.contains("sinew"):
						mat.set_shader_parameter("carapace_color", Color(0.085, 0.016, 0.018))
						mat.set_shader_parameter("ridge_highlight_color", Color(0.14, 0.028, 0.028))
						mat.set_shader_parameter("sinew_color", Color(0.12, 0.018, 0.020))
						mat.set_shader_parameter("carapace_metallic", 0.06)
						mat.set_shader_parameter("carapace_roughness", 0.36)
						mat.set_shader_parameter("wetness", 0.42)
					else:
						mat.set_shader_parameter("carapace_color", Color(0.012, 0.013, 0.016))
						mat.set_shader_parameter("ridge_highlight_color", Color(0.14, 0.16, 0.20))
						mat.set_shader_parameter("carapace_metallic", 0.18)
						mat.set_shader_parameter("carapace_roughness", 0.26)
						mat.set_shader_parameter("wetness", 0.62)
						mat.set_shader_parameter("use_textures", 0.64)
				elif mname.contains("edge"):
					# Tempered forged-steel cutting bevel contrasting sharply against wet-obsidian blade spine!
					mat.set_shader_parameter("carapace_color", Color(0.12, 0.135, 0.16))
					mat.set_shader_parameter("ridge_highlight_color", Color(0.32, 0.35, 0.40))
					mat.set_shader_parameter("carapace_metallic", 0.80)
					mat.set_shader_parameter("carapace_roughness", 0.15)
					mat.set_shader_parameter("wetness", 0.75)
					mat.set_shader_parameter("use_textures", 0.72)
				elif mname.contains("sinew"):
					mat.set_shader_parameter("carapace_color", Color(0.095, 0.016, 0.018))
					mat.set_shader_parameter("ridge_highlight_color", Color(0.16, 0.026, 0.026))
					mat.set_shader_parameter("sinew_color", Color(0.15, 0.020, 0.022))
					mat.set_shader_parameter("carapace_metallic", 0.06)
					mat.set_shader_parameter("carapace_roughness", 0.34)
					mat.set_shader_parameter("wetness", 0.52)
				else:
					mat.set_shader_parameter("carapace_color", Color(0.012, 0.013, 0.016))
					mat.set_shader_parameter("ridge_highlight_color", Color(0.14, 0.16, 0.20))
					mat.set_shader_parameter("carapace_metallic", 0.18)
					mat.set_shader_parameter("carapace_roughness", 0.24)
					mat.set_shader_parameter("wetness", 0.76)
					mat.set_shader_parameter("normal_depth", 1.30)
					mat.set_shader_parameter("use_textures", 0.62)
				if src_std != null:
					if src_std.albedo_texture != null:
						mat.set_shader_parameter("albedo_tex", src_std.albedo_texture)
					if src_std.normal_texture != null:
						mat.set_shader_parameter("normal_tex", src_std.normal_texture)
					if src_std.roughness_texture != null:
						mat.set_shader_parameter("roughness_tex", src_std.roughness_texture)
				mi.set_surface_override_material(si, mat)
				if is_whip_segment:
					_whip_materials.append(mat)
				else:
					_weapon_materials.append(mat)
					if not cache_key.is_empty():
						key_list.append(mat)
		for child: Node in n.get_children():
			stack.append(child)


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
	var st: SurfaceTool = SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var segs: int = 20
	var top_ring: Array[Vector3] = []
	var bottom_ring: Array[Vector3] = []
	for i: int in range(segs):
		var ang: float = (float(i) / float(segs)) * TAU
		var s: float = sin(ang)
		var c: float = cos(ang)
		var back_factor: float = clampf(-c, 0.0, 1.0)
		var rx_top: float = 0.106
		var rz_top: float = 0.112
		var rx_bot: float = 0.138
		var rz_bot: float = 0.140
		var y_top: float = 0.032 + back_factor * 0.030
		var y_bot: float = -0.036
		top_ring.append(Vector3(s * rx_top, y_top, c * rz_top))
		bottom_ring.append(Vector3(s * rx_bot, y_bot, c * rz_bot))

	for i: int in range(segs):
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
	for r: int in range(rows + 1):
		var v := float(r) / float(rows)
		var y := -v * 0.44
		var z := -v * 0.055
		var row: Array[Vector3] = []
		for c: int in range(cols + 1):
			var u := float(c) / float(cols)
			var w := lerpf(0.18, 0.25, v)
			var x := side_sign * (0.012 + u * w)
			var wrap_z := pow(u, 1.5) * 0.12
			row.append(Vector3(x, y, z + wrap_z))
		verts.append(row)
	for r: int in range(rows):
		for c: int in range(cols):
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
	if _anim_player == null or target.is_empty():
		return &""
	if _anim_player.has_animation(target):
		return StringName(target)
	var low := target.to_lower()
	for anim_n: String in _anim_player.get_animation_list():
		if anim_n.to_lower() == low:
			return StringName(anim_n)
	for anim_n: String in _anim_player.get_animation_list():
		if anim_n.to_lower().contains(low):
			return StringName(anim_n)
	return &""


func _resolve_anim_chain(candidates: Array) -> StringName:
	for cand_v: Variant in candidates:
		var cand: String = str(cand_v)
		var found: StringName = _resolve_anim_name(cand)
		if not found.is_empty():
			return found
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


func _play_anim_chain(candidates: Array, speed_scale: float, blend: float = 0.14) -> void:
	var found: StringName = _resolve_anim_chain(candidates)
	if not found.is_empty():
		_play_anim(String(found), speed_scale, blend)


func set_showcase_pose(pose_name: String) -> void:
	_showcase_pose_override = pose_name
	if _tendrils != null:
		if pose_name == "hero_flare":
			_tendrils.set_erupt_override(0.38)
		else:
			_tendrils.set_erupt_override(-1.0)


func _on_player_state_changed(_previous_state: StringName, current_state: StringName) -> void:
	_current_state = current_state
	if current_state == &"WallSprintState" or current_state == &"GlideState":
		# Cancel any in-flight pose reset immediately when WallSprint/Glide takes ownership of VisualRoot.
		_visual_pose_resetting = false
	if current_state != &"GrabState" and not _whip_active and _whip_container != null and is_instance_valid(_whip_container):
		_whip_container.visible = false


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	_horizontal_speed = float(telemetry.get("horizontal_speed", 0.0))
	_jump_charge_ratio = clampf(float(telemetry.get("jump_charge_ratio", 0.0)), 0.0, 1.0)


func _on_player_heavy_landed(_world_position: Vector3, impact_ratio: float) -> void:
	_land_squash = clampf(maxf(_land_squash, impact_ratio), 0.35, 1.0)
	if _anim_tree_ready and _anim_tree != null:
		_set_tree_state(&"heavy_land", true)


func _update_visual_pose_reset(delta: float) -> void:
	if not _visual_pose_resetting:
		return
	if _current_state == &"WallSprintState" or _current_state == &"GlideState":
		_visual_pose_resetting = false
		return

	var dt: float = minf(delta, 0.05)
	var cur_q: Quaternion = basis.orthonormalized().get_rotation_quaternion()
	var rem_angle: float = cur_q.angle_to(Quaternion.IDENTITY)
	var angular_speed: float = (PI * 0.5) / maxf(visual_pose_reset_duration, 0.05)
	var max_step: float = minf(angular_speed * dt, deg_to_rad(visual_pose_reset_max_deg_per_frame))
	var t_rot: float = 1.0 if rem_angle <= 0.0015 else clampf(max_step / rem_angle, 0.0, 1.0)
	basis = Basis(cur_q.slerp(Quaternion.IDENTITY, t_rot)).orthonormalized()

	var t_pos: float = clampf(dt / maxf(visual_pose_reset_duration, 0.05), 0.0, 1.0)
	position = position.lerp(NEUTRAL_VISUAL_POSITION, maxf(t_pos, 0.16))

	if rem_angle <= 0.002 and position.distance_to(NEUTRAL_VISUAL_POSITION) <= 0.002:
		transform = Transform3D(Basis.IDENTITY, NEUTRAL_VISUAL_POSITION)
		_visual_pose_resetting = false


func _drive_animation_tree(delta: float) -> void:
	if not _anim_tree_ready or _anim_tree == null:
		_drive_legacy_anim_player()
		return

	var walk_speed: float = 7.5
	var sprint_speed: float = 18.0
	if _owner_player != null and "config" in _owner_player:
		var cfg_v: Variant = _owner_player.get("config")
		if cfg_v is PlayerMovementConfig:
			var cfg: PlayerMovementConfig = cfg_v as PlayerMovementConfig
			walk_speed = maxf(cfg.move_speed, 2.0)
			sprint_speed = maxf(cfg.sprint_speed, walk_speed + 2.0)

	# 1. Compute continuous 1D Locomotion BlendSpace position (Idle 0.0 -> Walk 0.35 -> Jog 0.68 -> Sprint 1.0).
	var target_loco: float = 0.0
	var jog_speed: float = lerpf(walk_speed, sprint_speed, 0.48)
	if _showcase_pose_override == "hero_flare":
		target_loco = 0.0
	elif _horizontal_speed > 0.15:
		if _horizontal_speed <= walk_speed:
			target_loco = lerpf(0.06, 0.35, clampf(_horizontal_speed / walk_speed, 0.0, 1.0))
		elif _horizontal_speed <= jog_speed:
			target_loco = lerpf(0.35, 0.68, clampf((_horizontal_speed - walk_speed) / maxf(jog_speed - walk_speed, 0.5), 0.0, 1.0))
		else:
			target_loco = lerpf(0.68, 1.0, clampf((_horizontal_speed - jog_speed) / maxf(sprint_speed - jog_speed, 0.5), 0.0, 1.0))
	elif _current_state == &"MoveState":
		target_loco = 0.35
	elif _current_state == &"SprintState":
		target_loco = 1.0

	var loco_w: float = 1.0 - exp(-12.0 * delta)
	_loco_blend_pos = lerpf(_loco_blend_pos, target_loco, loco_w)
	if target_loco == 0.0 and _loco_blend_pos < 0.005:
		_loco_blend_pos = 0.0
	_anim_tree.set("parameters/Locomotion/blend_position", _loco_blend_pos)

	# Match stride cadence gently to actual horizontal velocity to prevent foot-sliding.
	var loco_scale: float = 1.0
	if _loco_blend_pos > 0.08 and _horizontal_speed > 0.2:
		var nominal_speed: float = lerpf(walk_speed * 0.8, sprint_speed * 0.92, _loco_blend_pos)
		loco_scale = clampf(_horizontal_speed / maxf(nominal_speed, 1.0), 0.80, 1.38)
	_anim_tree.set("parameters/LocoTimeScale/scale", loco_scale)

	# 2. Select full-body / lower-body state on StateTransition.
	var desired_state: StringName = &"locomotion"
	var state_scale: float = 1.0

	if _showcase_pose_override == "hero_flare":
		desired_state = &"locomotion"
		state_scale = 0.85
	elif _vault_anim_timer > 0.0:
		desired_state = &"vault"
		state_scale = 1.35
	elif not _action_anim_override.is_empty() and _is_full_body_action_name(_action_anim_override):
		desired_state = _map_full_body_action_to_tree_state(_action_anim_override)
		state_scale = _action_anim_speed
	else:
		match _current_state:
			&"WallSprintState":
				desired_state = &"wall_run"
				state_scale = 1.35
			&"GlideState":
				desired_state = &"glide"
				state_scale = 0.85
			&"AirDashState":
				desired_state = &"air_dash"
				state_scale = 1.45
			&"ChargeJumpState":
				desired_state = &"crouch"
				state_scale = 0.60
			&"JumpState":
				desired_state = &"jump"
				state_scale = 1.0
			&"FallState":
				desired_state = &"fall"
				state_scale = 1.0
			&"GroundPoundState":
				desired_state = &"ground_pound"
				state_scale = 1.1
			&"DevastatorState":
				desired_state = &"devastator"
				state_scale = 1.0
			&"ConsumeState":
				desired_state = &"consume"
				state_scale = 1.0
			&"VehicleHijackState":
				desired_state = &"driving"
				state_scale = 1.0
			_:
				if _land_squash > 0.25 and _horizontal_speed < 1.5:
					desired_state = &"heavy_land"
					state_scale = 1.0
				else:
					desired_state = &"locomotion"
					state_scale = 1.0

	_set_tree_state(desired_state, false)
	_anim_tree.set("parameters/StateTimeScale/scale", state_scale)

	# 3. Drive UpperBody Bone-Mask Layer (combat attacks, grab/carry, shield block, power morph overlay).
	var target_upper_blend: float = 0.0
	var upper_speed: float = 1.0

	if not _action_anim_override.is_empty() and not _is_full_body_action_name(_action_anim_override):
		var atk_clip: StringName = _resolve_anim_chain([_action_anim_override, "Sword_Attack", "Punch_Jab", "Idle"])
		if not atk_clip.is_empty():
			_request_upper_body_clip(atk_clip, false)
			target_upper_blend = 1.0
			upper_speed = _action_anim_speed
	elif _current_state == &"GrabState":
		var grab_clip: StringName = _resolve_anim_chain(["Push", "Interact", "Idle"])
		if not grab_clip.is_empty():
			_request_upper_body_clip(grab_clip, false)
			target_upper_blend = 0.85
			upper_speed = 1.0
	elif _active_defensive_id == &"shield" and (_current_state == &"IdleState" or _current_state == &"MoveState"):
		var guard_clip: StringName = _resolve_anim_chain(["Guard_Block", "Guard_Block_Loop", "Idle"])
		if not guard_clip.is_empty():
			_request_upper_body_clip(guard_clip, false)
			target_upper_blend = 0.58
			upper_speed = 0.85
	elif _morph_overlay_timer > 0.0 and (_current_state == &"IdleState" or _current_state == &"MoveState" or _current_state == &"SprintState"):
		var morph_clip: StringName = _resolve_anim_chain(["Punch_Enter", "Interact", "Idle"])
		if not morph_clip.is_empty():
			_request_upper_body_clip(morph_clip, false)
			target_upper_blend = clampf(_morph_overlay_timer / 0.22, 0.0, 1.0) * 0.42
			upper_speed = 1.15

	var upper_w: float = 1.0 - exp(-18.0 * delta)
	_upper_blend_amount = lerpf(_upper_blend_amount, target_upper_blend, upper_w)
	if target_upper_blend == 0.0 and _upper_blend_amount < 0.005:
		_upper_blend_amount = 0.0
	_anim_tree.set("parameters/UpperTimeScale/scale", upper_speed)
	_anim_tree.set("parameters/UpperBodyBlend/blend_amount", _upper_blend_amount)


func _drive_legacy_anim_player() -> void:
	if _showcase_pose_override == "hero_flare":
		_play_anim("Idle", 0.85, 0.1)
	elif not _action_anim_override.is_empty():
		_play_anim_chain([_action_anim_override, "Sword_Attack", "Punch_Jab", "Idle"], _action_anim_speed, 0.07)
	else:
		match _current_state:
			&"MoveState":
				_play_anim_chain(["Walk"], clampf(_horizontal_speed / 5.5, 0.75, 1.45), 0.14)
			&"SprintState":
				_play_anim_chain(["Sprint", "Run"], clampf(_horizontal_speed / 10.5, 1.15, 1.75), 0.12)
			&"WallSprintState":
				_play_anim_chain(["WallRun_Loop", "WallRun", "Sprint", "Run"], 1.35, 0.10)
			&"GlideState":
				_play_anim_chain(["Glide_Dive", "Glide", "Idle"], 0.85, 0.14)
			&"AirDashState":
				_play_anim_chain(["AirDash_Surge", "AirDash", "Sprint", "Run"], 1.5, 0.08)
			&"ChargeJumpState":
				_play_anim_chain(["Crouch_Idle", "Idle"], 0.55, 0.12)
			&"JumpState":
				_play_anim_chain(["Jump_Start", "Jump", "Idle"], 1.0, 0.10)
			&"FallState":
				_play_anim_chain(["Fall", "Jump", "Idle"], 1.0, 0.14)
			&"GroundPoundState":
				_play_anim_chain(["HeavyLand_3Pt", "Fall"], 1.1, 0.08)
			&"DevastatorState":
				_play_anim_chain(["Devastator_Groundspike", "HeavyLand_3Pt"], 1.0, 0.08)
			&"ConsumeState":
				_play_anim_chain(["Consume_Grab", "Interact", "Idle"], 1.0, 0.08)
			&"GrabState":
				_play_anim_chain(["Push", "Walk", "Idle"] if _horizontal_speed > 0.5 else ["Idle"], 1.0, 0.12)
			&"VehicleHijackState":
				_play_anim_chain(["Driving", "Idle"], 1.0, 0.12)
			_:
				if _land_squash > 0.25:
					_play_anim_chain(["HeavyLand_3Pt", "Jump_Land", "Land", "Idle"], 1.0, 0.08)
				else:
					_play_anim("Idle", 1.0, 0.16)


func _update_weapon_morphs(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	if _weapon_morph_progress < 1.0:
		_weapon_morph_progress = minf(_weapon_morph_progress + dt / maxf(weapon_morph_duration, 0.05), 1.0)
	if _weapon_surge > 0.0:
		_weapon_surge = maxf(_weapon_surge - dt * 2.4, 0.0)

	var morph_in_step: float = dt / maxf(weapon_morph_duration, 0.05)
	var retract_step: float = dt / maxf(weapon_retract_duration, 0.05)

	for key_v: Variant in _weapon_instances.keys():
		var key: String = str(key_v)
		var node: Node3D = _weapon_instances[key] as Node3D
		if node == null or not is_instance_valid(node):
			continue
		var want_vis: bool = bool(_weapon_key_target_visible.get(key, false))
		var cur_mp: float = float(_weapon_key_morph.get(key, 1.0 if want_vis else 0.0))

		if want_vis:
			cur_mp = minf(cur_mp + morph_in_step, 1.0)
			_weapon_key_morph[key] = cur_mp
			node.visible = true
			if key == "armor_carapace" and _armor_helm_node != null and is_instance_valid(_armor_helm_node):
				_armor_helm_node.visible = true
			_apply_key_shader_params(key, cur_mp, _weapon_surge)
		elif node.visible:
			cur_mp = maxf(cur_mp - retract_step, 0.0)
			_weapon_key_morph[key] = cur_mp
			_apply_key_shader_params(key, cur_mp, _weapon_surge)
			if cur_mp <= 0.001:
				_weapon_key_morph[key] = 0.0
				node.visible = false
				if key == "armor_carapace":
					if _armor_helm_node != null and is_instance_valid(_armor_helm_node):
						_armor_helm_node.visible = false
					_set_armor_undersuit_active(false)
					_set_musclemass_accent_active(_active_offensive_id == &"musclemass")

		# Keep Whipfist forearm coil cleanly compact during idle/move/sprint and unfurl slightly during active lash/grab.
		if key == "whipfist_arm" and node.visible:
			var lash_or_grab: bool = _whip_active or (_current_state == &"GrabState")
			var target_coil_scale: Vector3 = Vector3.ONE if lash_or_grab else Vector3(0.86, 0.76, 0.86)
			node.scale = node.scale.lerp(target_coil_scale, 1.0 - exp(-14.0 * dt))

	for smat: ShaderMaterial in _whip_materials:
		if smat != null:
			smat.set_shader_parameter("morph_progress", 1.0)
			smat.set_shader_parameter("surge_intensity", _weapon_surge)


func _process(delta: float) -> void:
	if _hitstop_paused:
		return

	var dt: float = minf(delta, 0.05)
	_pose_time += dt
	_land_squash = maxf(_land_squash - dt * 2.6, 0.0)
	if _vault_anim_timer > 0.0:
		_vault_anim_timer = maxf(_vault_anim_timer - dt, 0.0)
	if _morph_overlay_timer > 0.0:
		_morph_overlay_timer = maxf(_morph_overlay_timer - dt, 0.0)

	# Smoothly blend VisualRoot back to neutral after WallSprint/Glide exit without 1-frame snap.
	_update_visual_pose_reset(dt)

	# 1. Drive AnimationTree (1D Locomotion BlendSpace + UpperBody bone-mask + StateTransition).
	_drive_animation_tree(dt)

	# 2. Keep viral veins strictly dormant (0.0) during normal traversal; subtle flare only on AirDash/impact.
	var target_bio: float = 0.0
	if _current_state == &"AirDashState" or _current_state == &"DevastatorState" or _showcase_pose_override == "hero_flare":
		target_bio = 0.35
	if _land_squash > 0.01:
		target_bio = maxf(target_bio, minf(_land_squash * 0.35, 0.35))
	var bio_w: float = 1.0 - exp(-10.0 * dt)
	_biomass_intensity = lerpf(_biomass_intensity, target_bio, bio_w)
	if target_bio == 0.0 and _biomass_intensity < 0.002:
		_biomass_intensity = 0.0

	# 3. Animate biomass weapon morph unveil & smooth 0.18s retract dissolve (zero idle emission).
	_update_weapon_morphs(dt)

	# Smoothly blend Musclemass hypertrophy and Glide procedural posture weights.
	var mm_target: float = 1.0 if _active_offensive_id == &"musclemass" else 0.0
	var mm_rate: float = 1.0 / maxf(weapon_morph_duration if mm_target > 0.5 else weapon_retract_duration, 0.05)
	_musclemass_blend = move_toward(_musclemass_blend, mm_target, dt * mm_rate)

	var glide_target: float = 1.0 if _current_state == &"GlideState" else 0.0
	_glide_pose_blend = lerpf(_glide_pose_blend, glide_target, 1.0 - exp(-14.0 * dt))
	if glide_target == 0.0 and _glide_pose_blend < 0.005:
		_glide_pose_blend = 0.0

	# Drive Whipfist segmented lash ONLY during active attack lash or Whipfist grab frames.
	if _whip_active:
		if _whip_showcase_pinned:
			_pose_whipfist_chain(0.88)
		else:
			_whip_elapsed += dt
			var wt: float = clampf(_whip_elapsed / maxf(_whip_duration, 0.05), 0.0, 1.0)
			if wt >= 1.0:
				_retract_whipfist_lash()
			else:
				var ext: float = 1.0
				if wt < 0.24:
					ext = lerpf(0.35, 1.0, ease(wt / 0.24, 0.35))
				elif wt > 0.72:
					ext = lerpf(1.0, 0.0, (wt - 0.72) / 0.28)
				_pose_whipfist_chain(ext)
	elif _current_state == &"GrabState" and _active_offensive_id == &"whipfist":
		_ensure_whipfist_chain()
		_pose_whipfist_chain(0.55)
	elif _whip_container != null and is_instance_valid(_whip_container) and _whip_container.visible:
		_retract_whipfist_lash()

	if _coat_tail_left != null and _coat_tail_right != null:
		var flutter := sin(_pose_time * 11.0) * 0.05 * clampf(_horizontal_speed / 12.0, 0.1, 1.0)
		var base_flare := clampf(_horizontal_speed / 22.0, 0.0, 0.65)
		if _current_state == &"GlideState":
			base_flare = 0.82
		_coat_tail_left.rotation.x = base_flare + flutter
		_coat_tail_right.rotation.x = base_flare - flutter

	# 4. Apply secondary lean/squash strictly on ModelSlot (never overwriting VisualRoot tilt!).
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

		var weight := 1.0 - exp(-pose_lerp_speed * dt)
		model_slot.rotation.x = lerpf(model_slot.rotation.x, target_pitch, weight)
		model_slot.rotation.y = 0.0
		model_slot.rotation.z = 0.0
		model_slot.scale = model_slot.scale.lerp(target_scale, weight)
		model_slot.position = model_slot.position.lerp(Vector3(0.0, target_y_offset, 0.0), weight)

	# 5. Procedural Skeleton3D silhouette refinements (Glide posture, Musclemass hypertrophy, idle relaxation).
	_apply_procedural_bone_pose()


func _apply_procedural_bone_pose() -> void:
	if _skeleton == null:
		return

	# Undo prior frame's procedural rotation deltas only if AnimationTree/AnimationPlayer didn't overwrite the bone.
	for bone_idx_v: Variant in _applied_bone_offsets.keys():
		var bone_idx: int = int(bone_idx_v)
		var prev_offset: Quaternion = _applied_bone_offsets[bone_idx]
		var last_written: Quaternion = _bone_last_written_q[bone_idx]
		var cur_q: Quaternion = _skeleton.get_bone_pose_rotation(bone_idx)
		if cur_q.angle_to(last_written) < 0.0005:
			_skeleton.set_bone_pose_rotation(bone_idx, cur_q * prev_offset.inverse())
	_applied_bone_offsets.clear()
	_bone_last_written_q.clear()

	# Apply / restore Musclemass anatomical shoulder/arm bone hypertrophy (~1.18-1.24x cumulative arm width).
	_apply_musclemass_bone_scales()

	# Sleek aerodynamic Glide posture on both DEF-* and legacy Mixamo skeletons:
	# straightens bent knees from Glide_Dive (~67-75 deg -> sleek ~13-17 deg) and sweeps arms dynamically wide/back.
	if _glide_pose_blend > 0.001:
		var g: float = _glide_pose_blend
		var wind_sway: float = sin(_pose_time * 3.8) * 0.045
		if _is_def_rig:
			# Straighten shins cleanly backward (DEF-shin +X bends knee back; -X extends legs sleekly).
			_offset_bone_rot("LeftLeg", Vector3(deg_to_rad(-56.0) * g, 0.0, 0.0))
			_offset_bone_rot("RightLeg", Vector3(deg_to_rad(-62.0) * g, 0.0, 0.0))
			# Flatten upward banana thigh arch from Glide_Dive into a long, streamlined trailing silhouette.
			_offset_bone_rot("LeftUpLeg", Vector3(deg_to_rad(-16.0) * g, deg_to_rad(6.0) * g, deg_to_rad(8.0) * g))
			_offset_bone_rot("RightUpLeg", Vector3(deg_to_rad(-22.0) * g, deg_to_rad(-6.0) * g, deg_to_rad(-8.0) * g))
			_offset_bone_rot("LeftFoot", Vector3(deg_to_rad(18.0) * g, 0.0, 0.0))
			_offset_bone_rot("RightFoot", Vector3(deg_to_rad(18.0) * g, 0.0, 0.0))
			# Sweep arms down from overhead Y-pose into wide swept-back hawk wings with subtle airstream sway.
			_offset_bone_rot("LeftArm", Vector3(deg_to_rad(-12.0) * g, deg_to_rad(-6.0) * g, (deg_to_rad(-38.0) + wind_sway) * g))
			_offset_bone_rot("RightArm", Vector3(deg_to_rad(-12.0) * g, deg_to_rad(6.0) * g, (deg_to_rad(38.0) - wind_sway) * g))
			_offset_bone_rot("LeftForeArm", Vector3(deg_to_rad(-10.0) * g, 0.0, 0.0))
			_offset_bone_rot("RightForeArm", Vector3(deg_to_rad(-10.0) * g, 0.0, 0.0))
			_offset_bone_rot("Spine1", Vector3(deg_to_rad(6.0) * g, 0.0, 0.0))
			_offset_bone_rot("Spine2", Vector3(deg_to_rad(4.0) * g, 0.0, 0.0))
			_offset_bone_rot("Head", Vector3(deg_to_rad(-10.0) * g, 0.0, 0.0))
		else:
			_offset_bone_rot("LeftArm", Vector3(-0.35 * g, 0.25 * g, (0.55 + wind_sway) * g))
			_offset_bone_rot("RightArm", Vector3(-0.35 * g, -0.25 * g, (-0.55 - wind_sway) * g))
			_offset_bone_rot("Spine1", Vector3(0.22 * g, 0.0, 0.0))
			_offset_bone_rot("LeftUpLeg", Vector3(0.22 * g, 0.0, -0.05 * g))
			_offset_bone_rot("RightUpLeg", Vector3(0.16 * g, 0.0, 0.05 * g))
			_offset_bone_rot("LeftLeg", Vector3(-0.28 * g, 0.0, 0.0))
			_offset_bone_rot("RightLeg", Vector3(-0.24 * g, 0.0, 0.0))
		return

	# Soften stiff UAL idle arms on DEF-* rig into Subject Zero's loose street stance.
	if _is_def_rig and _current_state == &"IdleState" and _action_anim_override.is_empty() and _land_squash <= 0.05 and _active_defensive_id != &"shield":
		var breath: float = sin(_pose_time * 1.9) * 0.015
		_offset_bone_rot("LeftArm", Vector3(0.06, 0.0, -0.18 + breath))
		_offset_bone_rot("RightArm", Vector3(0.06, 0.0, 0.18 - breath))
		_offset_bone_rot("LeftForeArm", Vector3(0.14, 0.0, -0.05))
		_offset_bone_rot("RightForeArm", Vector3(0.14, 0.0, 0.05))
		return

	if _current_state == &"ChargeJumpState":
		_offset_bone_rot("Spine1", Vector3(-0.42 * _jump_charge_ratio, 0.0, 0.0))
		_offset_bone_rot("LeftArm", Vector3(0.45 * _jump_charge_ratio, 0.0, 0.25 * _jump_charge_ratio))
		_offset_bone_rot("RightArm", Vector3(0.45 * _jump_charge_ratio, 0.0, -0.25 * _jump_charge_ratio))
	elif _land_squash > 0.08 and not _is_def_rig and _current_state != &"GlideState" and _current_state != &"WallSprintState":
		_offset_bone_rot("Spine1", Vector3(-0.55 * _land_squash, 0.0, 0.0))
		_offset_bone_rot("RightArm", Vector3(-0.75 * _land_squash, 0.0, -0.22 * _land_squash))
		_offset_bone_rot("LeftArm", Vector3(0.45 * _land_squash, 0.0, 0.42 * _land_squash))
	elif _showcase_pose_override == "hero_flare":
		_offset_bone_rot("LeftArm", Vector3(-0.18, 0.0, 0.34))
		_offset_bone_rot("RightArm", Vector3(-0.18, 0.0, -0.34))
		_offset_bone_rot("Spine2", Vector3(-0.08, 0.0, 0.0))


func _apply_musclemass_bone_scales() -> void:
	if _skeleton == null:
		return
	if _musclemass_blend <= 0.001:
		if not _scaled_bone_indices.is_empty():
			for idx: int in _scaled_bone_indices:
				if idx >= 0 and idx < _skeleton.get_bone_count():
					_skeleton.set_bone_pose_scale(idx, Vector3.ONE)
			_scaled_bone_indices.clear()
		return

	var b: float = _musclemass_blend
	var sh_xz: float = lerpf(1.0, musclemass_shoulder_scale, b)
	var sh_y: float = lerpf(1.0, 1.02, b)
	var arm_xz: float = lerpf(1.0, musclemass_arm_scale, b)
	var arm_y: float = lerpf(1.0, 1.04, b)
	var fa_xz: float = lerpf(1.0, 1.02, b)
	var hand_xz: float = lerpf(1.0, 0.96, b)
	var chest_xz: float = lerpf(1.0, 1.08, b)

	var targets: Dictionary = {
		"Spine2": Vector3(chest_xz, 1.0, chest_xz),
		"LeftShoulder": Vector3(sh_xz, sh_y, sh_xz),
		"RightShoulder": Vector3(sh_xz, sh_y, sh_xz),
		"LeftArm": Vector3(arm_xz, arm_y, arm_xz),
		"RightArm": Vector3(arm_xz, arm_y, arm_xz),
		"LeftForeArm": Vector3(fa_xz, 1.0, fa_xz),
		"RightForeArm": Vector3(fa_xz, 1.0, fa_xz),
		"LeftHand": Vector3(hand_xz, 1.0, hand_xz),
		"RightHand": Vector3(hand_xz, 1.0, hand_xz),
	}

	_scaled_bone_indices.clear()
	for logical_v: Variant in targets.keys():
		var logical: String = str(logical_v)
		if not _bone_cache.has(logical):
			continue
		var idx: int = int(_bone_cache[logical])
		_skeleton.set_bone_pose_scale(idx, targets[logical] as Vector3)
		_scaled_bone_indices.append(idx)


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
