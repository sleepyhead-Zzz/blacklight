class_name DropinAssetLoader
extends RefCounted

## Optional drop-in GLB/GLTF/FBX loader for hero, animations, taxis, and buildings.
## Safely returns empty/null/0 when res://assets/dropin/ is missing or empty.

const DROPIN_ROOT: String = "res://assets/dropin"
const SUPPORTED_EXTS: PackedStringArray = ["glb", "gltf", "fbx"]
const LOOPING_ANIMATIONS: PackedStringArray = ["Idle", "Walk", "Run", "WallRun"]


static func find_dropin_file(base_name: String) -> String:
	if base_name.is_empty():
		return ""
	if not DirAccess.dir_exists_absolute(DROPIN_ROOT):
		return ""
	for ext: String in SUPPORTED_EXTS:
		var candidate: String = "%s/%s.%s" % [DROPIN_ROOT, base_name, ext]
		if ResourceLoader.exists(candidate):
			return candidate
	return ""


static func load_normalized_scene(res_path: String, target_height: float) -> Node3D:
	if res_path.is_empty() or not ResourceLoader.exists(res_path):
		return null
	var res: Resource = ResourceLoader.load(res_path)
	var packed: PackedScene = res as PackedScene
	if packed == null:
		return null
	var raw_node: Node = packed.instantiate()
	if raw_node == null:
		return null
	if not (raw_node is Node3D):
		raw_node.free()
		return null

	var cleaned_node: Node = strip_colliders_safe(raw_node)
	if cleaned_node == null or not (cleaned_node is Node3D):
		if cleaned_node != null:
			cleaned_node.free()
		return null

	var instance: Node3D = cleaned_node as Node3D

	var aabb_state: Dictionary = {
		"has_aabb": false,
		"aabb": AABB(),
	}
	_accumulate_visual_aabb(instance, instance.transform, aabb_state)

	var scale_factor: float = 1.0
	var center_x: float = 0.0
	var center_z: float = 0.0
	var min_y: float = 0.0
	var has_aabb: bool = bool(aabb_state["has_aabb"])
	if has_aabb:
		var combined: AABB = aabb_state["aabb"] as AABB
		if combined.size.y >= 0.001 and target_height > 0.0:
			scale_factor = target_height / combined.size.y
		center_x = combined.position.x + combined.size.x * 0.5
		center_z = combined.position.z + combined.size.z * 0.5
		min_y = combined.position.y

	var wrapper: Node3D = Node3D.new()
	wrapper.name = "DropinNormalized"
	var offset_pivot: Node3D = Node3D.new()
	offset_pivot.name = "OffsetPivot"
	offset_pivot.scale = Vector3.ONE * scale_factor
	offset_pivot.position = Vector3(-center_x * scale_factor, -min_y * scale_factor, -center_z * scale_factor)
	offset_pivot.add_child(instance)
	wrapper.add_child(offset_pivot)
	return wrapper


static func load_hero_instance(target_height: float = 1.80) -> Node3D:
	var path: String = find_dropin_file("hero")
	if path.is_empty():
		return null
	return load_normalized_scene(path, target_height)


static func load_taxi_instance(target_height: float = 1.50) -> Node3D:
	var path: String = find_dropin_file("taxi")
	if path.is_empty():
		return null
	return load_normalized_scene(path, target_height)


static func list_dropin_buildings() -> PackedStringArray:
	return _scan_dir_models(DROPIN_ROOT + "/buildings")


static func load_extra_animations(anim_player: AnimationPlayer) -> int:
	if anim_player == null:
		return 0
	var files: PackedStringArray = _scan_dir_models(DROPIN_ROOT + "/animations")
	if files.is_empty():
		return 0

	var target_lib: AnimationLibrary = null
	if anim_player.has_animation_library(&""):
		var existing_lib: AnimationLibrary = anim_player.get_animation_library(&"")
		var dup_lib_res: Resource = existing_lib.duplicate(false)
		target_lib = dup_lib_res as AnimationLibrary
		anim_player.remove_animation_library(&"")
		if target_lib == null:
			target_lib = AnimationLibrary.new()
		anim_player.add_animation_library(&"", target_lib)
	else:
		target_lib = AnimationLibrary.new()
		anim_player.add_animation_library(&"", target_lib)

	var anim_root: Node = null
	if not anim_player.root_node.is_empty():
		anim_root = anim_player.get_node_or_null(anim_player.root_node)
	if anim_root == null:
		anim_root = anim_player.get_parent()
	var target_skel: Skeleton3D = _find_skeleton(anim_root)
	if target_skel == null and anim_player.owner != null:
		target_skel = _find_skeleton(anim_player.owner)
	var skel_rel_path: String = ""
	var bone_lookup: Dictionary = {}
	if target_skel != null and anim_root != null:
		skel_rel_path = _relative_node_path(anim_root, target_skel)
		for bi: int in range(target_skel.get_bone_count()):
			var bname: String = target_skel.get_bone_name(bi)
			bone_lookup[bname.replace(":", "_").to_lower()] = bname

	var loaded_count: int = 0
	var loaded_priorities: Dictionary = {}
	for res_path: String in files:
		var mapped_entry: Dictionary = _map_animation_entry(res_path.get_file().get_basename())
		var mapped_name: StringName = mapped_entry["name"] as StringName
		var prio: int = int(mapped_entry["priority"])
		if mapped_name == &"":
			continue
		if loaded_priorities.has(mapped_name) and prio <= int(loaded_priorities[mapped_name]):
			continue
		var res: Resource = ResourceLoader.load(res_path)
		var packed: PackedScene = res as PackedScene
		if packed == null:
			continue
		var temp_node: Node = packed.instantiate()
		if temp_node == null:
			continue
		var src_player: AnimationPlayer = _find_animation_player(temp_node)
		if src_player != null:
			var src_anim_name: StringName = _pick_primary_animation(src_player)
			if src_anim_name != &"":
				var src_anim: Animation = src_player.get_animation(src_anim_name)
				if src_anim != null:
					var dup_res: Resource = src_anim.duplicate(true)
					var anim_dup: Animation = dup_res as Animation
					if anim_dup != null:
						_remap_animation_tracks(anim_dup, skel_rel_path, target_skel, bone_lookup)
						if String(mapped_name) in LOOPING_ANIMATIONS:
							anim_dup.loop_mode = Animation.LOOP_LINEAR
						if target_lib.has_animation(mapped_name):
							target_lib.remove_animation(mapped_name)
						target_lib.add_animation(mapped_name, anim_dup)
						loaded_priorities[mapped_name] = prio
						loaded_count += 1
		temp_node.free()
	return loaded_count


static func _scan_dir_models(dir_path: String) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	if not DirAccess.dir_exists_absolute(dir_path):
		return result
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return result

	var collected: Array[String] = []
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and not entry.begins_with("."):
			var ext: String = entry.get_extension().to_lower()
			if ext in SUPPORTED_EXTS:
				var full_path: String = "%s/%s" % [dir_path, entry]
				if ResourceLoader.exists(full_path):
					collected.append(full_path)
		entry = dir.get_next()
	dir.list_dir_end()

	collected.sort()
	for p: String in collected:
		result.append(p)
	return result


static func strip_colliders_safe(root: Node) -> Node:
	if root == null:
		return null
	if root is CollisionShape3D or root is CollisionObject3D:
		_strip_children_colliders(root)
		var replacement: Node3D = Node3D.new()
		replacement.name = root.name
		if root is Node3D:
			replacement.transform = (root as Node3D).transform
		var survivors: Array[Node] = root.get_children()
		for survivor: Node in survivors:
			root.remove_child(survivor)
			replacement.add_child(survivor)
		root.free()
		return replacement
	_strip_children_colliders(root)
	return root


static func _strip_children_colliders(parent: Node) -> void:
	var snapshot: Array[Node] = parent.get_children()
	for child: Node in snapshot:
		if child is CollisionShape3D or child is CollisionObject3D:
			_strip_children_colliders(child)
			var child_is_3d: bool = child is Node3D
			var child_xform: Transform3D = (child as Node3D).transform if child_is_3d else Transform3D.IDENTITY
			var survivors: Array[Node] = child.get_children()
			for survivor: Node in survivors:
				var keep_xform: bool = child_is_3d and survivor is Node3D
				var merged_xform: Transform3D = child_xform * (survivor as Node3D).transform if keep_xform else Transform3D.IDENTITY
				child.remove_child(survivor)
				parent.add_child(survivor)
				if keep_xform:
					(survivor as Node3D).transform = merged_xform
			parent.remove_child(child)
			child.free()
		else:
			_strip_children_colliders(child)


static func _accumulate_visual_aabb(node: Node, accum_xform: Transform3D, state: Dictionary) -> void:
	if node is VisualInstance3D:
		var vi: VisualInstance3D = node as VisualInstance3D
		var local_aabb: AABB = vi.get_aabb()
		if local_aabb.size.length_squared() > 0.0:
			var world_aabb: AABB = _transform_aabb(local_aabb, accum_xform)
			if not bool(state["has_aabb"]):
				state["aabb"] = world_aabb
				state["has_aabb"] = true
			else:
				var current: AABB = state["aabb"] as AABB
				state["aabb"] = current.merge(world_aabb)

	for child: Node in node.get_children():
		var child_xform: Transform3D = accum_xform
		if child is Node3D:
			var child3d: Node3D = child as Node3D
			child_xform = accum_xform * child3d.transform
		_accumulate_visual_aabb(child, child_xform, state)


static func _transform_aabb(aabb: AABB, xform: Transform3D) -> AABB:
	var p: Vector3 = aabb.position
	var s: Vector3 = aabb.size
	var corners: Array[Vector3] = [
		p,
		p + Vector3(s.x, 0.0, 0.0),
		p + Vector3(0.0, s.y, 0.0),
		p + Vector3(0.0, 0.0, s.z),
		p + Vector3(s.x, s.y, 0.0),
		p + Vector3(s.x, 0.0, s.z),
		p + Vector3(0.0, s.y, s.z),
		p + s,
	]
	var min_v: Vector3 = xform * corners[0]
	var max_v: Vector3 = min_v
	for i: int in range(1, corners.size()):
		var pt: Vector3 = xform * corners[i]
		min_v.x = minf(min_v.x, pt.x)
		min_v.y = minf(min_v.y, pt.y)
		min_v.z = minf(min_v.z, pt.z)
		max_v.x = maxf(max_v.x, pt.x)
		max_v.y = maxf(max_v.y, pt.y)
		max_v.z = maxf(max_v.z, pt.z)
	return AABB(min_v, max_v - min_v)


static func _tokenize_anim_name(base_name: String) -> PackedStringArray:
	var tokens: PackedStringArray = PackedStringArray()
	var current: String = ""
	var length: int = base_name.length()
	for i: int in range(length):
		var ch: String = base_name.substr(i, 1)
		var code: int = ch.unicode_at(0)
		var is_alnum: bool = (code >= 48 and code <= 57) or (code >= 65 and code <= 90) or (code >= 97 and code <= 122)
		if not is_alnum:
			if not current.is_empty():
				tokens.append(current.to_lower())
				current = ""
			continue
		var is_upper: bool = code >= 65 and code <= 90
		if is_upper and not current.is_empty():
			var prev_code: int = base_name.unicode_at(i - 1)
			var prev_lower: bool = prev_code >= 97 and prev_code <= 122
			if prev_lower:
				tokens.append(current.to_lower())
				current = ""
		current += ch
	if not current.is_empty():
		tokens.append(current.to_lower())
	return tokens


static func _map_animation_entry(base_name: String) -> Dictionary:
	var tokens: PackedStringArray = _tokenize_anim_name(base_name)
	var normalized: String = base_name.strip_edges().to_lower()
	var exact_names: PackedStringArray = [
		"idle",
		"walk",
		"run",
		"sprint",
		"jump",
		"fall",
		"land",
		"wallrun",
		"wall_run",
	]
	var priority: int = 2 if normalized in exact_names else 1
	var mapped: StringName = &""
	if "idle" in tokens:
		mapped = &"Idle"
	elif "walk" in tokens:
		mapped = &"Walk"
	elif "wallrun" in tokens or ("wall" in tokens and ("run" in tokens or "sprint" in tokens or "climb" in tokens)):
		mapped = &"WallRun"
	elif "jump" in tokens:
		mapped = &"Jump"
	elif "fall" in tokens:
		mapped = &"Fall"
	elif "land" in tokens:
		mapped = &"Land"
	elif "wall" in tokens:
		mapped = &"WallRun"
	elif "run" in tokens or "sprint" in tokens:
		mapped = &"Run"
	return {"name": mapped, "priority": priority}


static func _find_animation_player(node: Node) -> AnimationPlayer:
	if node == null:
		return null
	if node is AnimationPlayer:
		return node as AnimationPlayer
	for child: Node in node.get_children():
		var found: AnimationPlayer = _find_animation_player(child)
		if found != null:
			return found
	return null


static func _find_skeleton(node: Node) -> Skeleton3D:
	if node == null:
		return null
	if node is Skeleton3D:
		return node as Skeleton3D
	for child: Node in node.get_children():
		var found: Skeleton3D = _find_skeleton(child)
		if found != null:
			return found
	return null


static func _relative_node_path(from_node: Node, to_node: Node) -> String:
	if from_node == null or to_node == null:
		return ""
	if from_node == to_node:
		return "."
	var parts: Array[String] = []
	var cur: Node = to_node
	while cur != null and cur != from_node:
		parts.append(String(cur.name))
		cur = cur.get_parent()
	if cur == from_node:
		parts.reverse()
		return "/".join(parts)
	if from_node.is_inside_tree() and to_node.is_inside_tree():
		return String(from_node.get_path_to(to_node))
	return String(to_node.name)


static func _remap_animation_tracks(
	anim: Animation,
	skel_rel_path: String,
	target_skel: Skeleton3D,
	bone_lookup: Dictionary
) -> void:
	if target_skel == null or skel_rel_path.is_empty():
		return
	for track_idx: int in range(anim.get_track_count()):
		var track_path: NodePath = anim.track_get_path(track_idx)
		var raw_bone: String = track_path.get_concatenated_subnames()
		if raw_bone.is_empty():
			continue
		var resolved_bone: String = ""
		if target_skel.find_bone(raw_bone) != -1:
			resolved_bone = raw_bone
		else:
			var key: String = raw_bone.replace(":", "_").to_lower()
			if bone_lookup.has(key):
				resolved_bone = String(bone_lookup[key])
		if not resolved_bone.is_empty():
			anim.track_set_path(track_idx, NodePath("%s:%s" % [skel_rel_path, resolved_bone]))


static func _pick_primary_animation(src_player: AnimationPlayer) -> StringName:
	var anim_list: PackedStringArray = src_player.get_animation_list()
	for anim_name: String in anim_list:
		if anim_name.to_upper() != "RESET":
			return StringName(anim_name)
	return &""
