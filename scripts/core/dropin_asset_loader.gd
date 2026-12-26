class_name DropinAssetLoader
extends RefCounted

## Unified GLB/GLTF/FBX loader for remodeled CC0 assets (res://assets/remodeled/) and
## optional user drop-ins (res://assets/dropin/) across hero, characters, weapons,
## vehicles, buildings, props, and multi-clip animation libraries.
## - Export-safe discovery via ResourceLoader.list_directory() (.remap stripping) + static fallback manifests
## - Global static AnimationLibrary cache keyed by skeleton bone-signature & relative path
## - Always strips accidental CollisionShape3D/CollisionObject3D nodes and safely returns
##   empty/null/0 when optional directories or files are absent.

const REMODELED_ROOT: String = "res://assets/remodeled"
const DROPIN_ROOT: String = "res://assets/dropin"
const SUPPORTED_EXTS: PackedStringArray = ["glb", "gltf", "fbx"]
const LOOPING_ANIMATIONS: PackedStringArray = [
	"Idle",
	"Walk",
	"Run",
	"WallRun",
	"Glide",
	"CrouchIdle",
	"CrouchWalk",
	"Driving",
	"Walker_Shamble",
	"WallRun_Loop",
	"Glide_Dive",
]

const FALLBACK_REMODELED_BUILDINGS: PackedStringArray = [
	"res://assets/remodeled/buildings/nyc_bldg_artdeco_tower.glb",
	"res://assets/remodeled/buildings/nyc_bldg_brownstone.glb",
	"res://assets/remodeled/buildings/nyc_bldg_industrial_loft.glb",
	"res://assets/remodeled/buildings/nyc_bldg_midtown_office.glb",
]

const FALLBACK_DROPIN_ANIMATIONS: PackedStringArray = [
	"res://assets/dropin/animations/AnimationLibrary_Godot_Standard.gltf",
]

const FALLBACK_REMODELED_ANIMATIONS: PackedStringArray = [
	"res://assets/remodeled/animations/zero_actions.glb",
]

## Global static AnimationLibrary cache keyed by skeleton bone-signature + skeleton path + sources.
## Eliminates redundant GLTF/GLB parsing and ~1,500 duplicated Animation resources across NPCs & disguises.
static var _animation_library_cache: Dictionary = {}
static var _animation_cache_hits: int = 0
static var _animation_cache_misses: int = 0


static func get_animation_cache_stats() -> Dictionary:
	return {
		"entries": _animation_library_cache.size(),
		"hits": _animation_cache_hits,
		"misses": _animation_cache_misses,
	}


static func clear_animation_cache() -> void:
	_animation_library_cache.clear()
	_animation_cache_hits = 0
	_animation_cache_misses = 0


static func find_remodeled_file(rel_path_or_base: String) -> String:
	if rel_path_or_base.is_empty():
		return ""
	if rel_path_or_base.begins_with("res://"):
		return rel_path_or_base if ResourceLoader.exists(rel_path_or_base) else ""
	var direct: String = "%s/%s" % [REMODELED_ROOT, rel_path_or_base]
	if ResourceLoader.exists(direct):
		return direct
	if rel_path_or_base.get_extension().is_empty():
		for ext: String in SUPPORTED_EXTS:
			var candidate: String = "%s.%s" % [direct, ext]
			if ResourceLoader.exists(candidate):
				return candidate
	return ""


static func find_dropin_file(base_name: String) -> String:
	if base_name.is_empty():
		return ""
	for ext: String in SUPPORTED_EXTS:
		var candidate: String = "%s/%s.%s" % [DROPIN_ROOT, base_name, ext]
		if ResourceLoader.exists(candidate):
			return candidate
	return ""


static func resolve_asset_path(
	remodeled_rel_path: String,
	dropin_base_name: String = "",
	legacy_res_path: String = ""
) -> String:
	var remodeled: String = find_remodeled_file(remodeled_rel_path)
	if not remodeled.is_empty():
		return remodeled
	if not dropin_base_name.is_empty():
		var dropin: String = find_dropin_file(dropin_base_name)
		if not dropin.is_empty():
			return dropin
	if not legacy_res_path.is_empty() and ResourceLoader.exists(legacy_res_path):
		return legacy_res_path
	return ""


static func load_normalized_scene(res_path: String, target_height: float = -1.0) -> Node3D:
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


static func load_remodeled_scene(
	remodeled_rel_path: String,
	target_height: float = -1.0,
	fallback_dropin_name: String = "",
	legacy_res_path: String = ""
) -> Node3D:
	var resolved: String = resolve_asset_path(remodeled_rel_path, fallback_dropin_name, legacy_res_path)
	if resolved.is_empty():
		return null
	return load_normalized_scene(resolved, target_height)


static func load_hero_instance(target_height: float = 1.80) -> Node3D:
	var path: String = resolve_asset_path("hero/subject_zero.glb", "hero")
	if path.is_empty():
		return null
	var inst: Node3D = load_normalized_scene(path, target_height)
	if inst != null:
		ensure_animation_player(inst)
	return inst


static func load_taxi_instance(target_height: float = 1.50) -> Node3D:
	var path: String = resolve_asset_path("vehicles/nyc_taxi.glb", "taxi")
	if path.is_empty():
		return null
	return load_normalized_scene(path, target_height)


static func load_weapon_instance(weapon_name: String, target_height: float = -1.0) -> Node3D:
	return load_remodeled_scene("weapons/" + weapon_name, target_height)


static func load_character_instance(category: String, model_name: String, target_height: float = 1.80) -> Node3D:
	var inst: Node3D = load_remodeled_scene("characters/%s/%s" % [category, model_name], target_height)
	if inst != null:
		ensure_animation_player(inst)
	return inst


static func ensure_animation_player(root: Node3D) -> AnimationPlayer:
	if root == null:
		return null
	var existing: AnimationPlayer = _find_animation_player(root)
	if existing != null:
		return existing
	var skel: Skeleton3D = _find_skeleton(root)
	if skel == null:
		return null
	var host: Node = skel.get_parent()
	if host == null:
		host = root
	var ap: AnimationPlayer = AnimationPlayer.new()
	ap.name = "AnimationPlayer"
	host.add_child(ap)
	return ap


static func load_vehicle_instance(vehicle_name: String, target_height: float = -1.0) -> Node3D:
	return load_remodeled_scene("vehicles/" + vehicle_name, target_height)


static func load_prop_instance(prop_name: String, target_height: float = -1.0, legacy_res_path: String = "") -> Node3D:
	return load_remodeled_scene("props/" + prop_name, target_height, "", legacy_res_path)


static func list_remodeled_buildings() -> PackedStringArray:
	return _scan_dir_models(REMODELED_ROOT + "/buildings", FALLBACK_REMODELED_BUILDINGS)


static func list_dropin_buildings() -> PackedStringArray:
	var result: PackedStringArray = _scan_dir_models(REMODELED_ROOT + "/buildings", FALLBACK_REMODELED_BUILDINGS)
	var dropin_files: PackedStringArray = _scan_dir_models(DROPIN_ROOT + "/buildings")
	for p: String in dropin_files:
		if not (p in result):
			result.append(p)
	return result


static func load_extra_animations(anim_player: AnimationPlayer) -> int:
	if anim_player == null:
		return 0

	# Load base CC0 library clips first (dropin/animations), then remodeled Blacklight clips
	# so custom Blacklight action clips override generic defaults cleanly.
	var source_files: Array[Dictionary] = []
	for dropin_path: String in _scan_dir_models(DROPIN_ROOT + "/animations", FALLBACK_DROPIN_ANIMATIONS):
		source_files.append({"path": dropin_path, "tier_bonus": 0})
	for remodeled_path: String in _scan_dir_models(REMODELED_ROOT + "/animations", FALLBACK_REMODELED_ANIMATIONS):
		source_files.append({"path": remodeled_path, "tier_bonus": 10})

	if source_files.is_empty():
		return 0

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
			bone_lookup[_normalize_bone_key(bname)] = bname

	var cache_key: String = _compute_animation_cache_key(skel_rel_path, target_skel, source_files)
	if _animation_library_cache.has(cache_key):
		_animation_cache_hits += 1
		var cached_entry: Dictionary = _animation_library_cache[cache_key] as Dictionary
		var cached_count: int = int(cached_entry.get("clip_count", 0))
		if cached_count <= 0:
			return 0
		var cached_lib: AnimationLibrary = cached_entry.get("library", null) as AnimationLibrary
		if cached_lib != null:
			_apply_cached_library_to_player(anim_player, cached_lib)
		return cached_count

	_animation_cache_misses += 1
	var built_lib := AnimationLibrary.new()
	var loaded_count: int = 0
	var alias_priorities: Dictionary = {}

	for entry: Dictionary in source_files:
		var res_path: String = str(entry["path"])
		var tier_bonus: int = int(entry["tier_bonus"])
		var res: Resource = ResourceLoader.load(res_path)
		var packed: PackedScene = res as PackedScene
		if packed == null:
			continue
		var temp_node: Node = packed.instantiate()
		if temp_node == null:
			continue
		var src_player: AnimationPlayer = _find_animation_player(temp_node)
		if src_player != null:
			var clip_names: PackedStringArray = src_player.get_animation_list()
			var valid_clips: Array[StringName] = []
			for raw_name: String in clip_names:
				if raw_name.to_upper() == "RESET":
					continue
				valid_clips.append(StringName(raw_name))

			var is_multi_clip_library: bool = valid_clips.size() > 1
			var file_mapped: Dictionary = _map_animation_entry(res_path.get_file().get_basename())

			for src_anim_name: StringName in valid_clips:
				var src_anim: Animation = src_player.get_animation(src_anim_name)
				if src_anim == null:
					continue
				# Skip importing clips from an incompatible skeleton family (e.g., DEF-* onto legacy mixamorig Soldier.glb).
				if target_skel != null and not _is_animation_compatible_with_skeleton(src_anim, target_skel, bone_lookup):
					continue

				var should_loop: bool = _should_clip_loop(String(src_anim_name)) or src_anim.loop_mode == Animation.LOOP_LINEAR

				# 1. Preserve every multi-clip library animation under its native clip name (e.g. Punch_Jab, Sprint, WallRun_Loop).
				if is_multi_clip_library:
					var native_dup: Animation = _duplicate_and_remap(src_anim, skel_rel_path, target_skel, bone_lookup, should_loop)
					if native_dup != null:
						if built_lib.has_animation(src_anim_name):
							built_lib.remove_animation(src_anim_name)
						built_lib.add_animation(src_anim_name, native_dup)
						loaded_count += 1

				# 2. Also register canonical alias name (Idle, Walk, Run, Jump, Fall, Land, WallRun, Glide, AttackLight1, ...).
				var clip_mapped: Dictionary = _map_animation_entry(String(src_anim_name), src_anim.loop_mode == Animation.LOOP_LINEAR)
				var alias_name: StringName = clip_mapped["name"] as StringName
				var alias_prio: int = int(clip_mapped["priority"]) + tier_bonus
				if alias_name == &"" and not is_multi_clip_library:
					alias_name = file_mapped["name"] as StringName
					alias_prio = int(file_mapped["priority"]) + tier_bonus

				if alias_name != &"" and alias_name != src_anim_name:
					if not alias_priorities.has(alias_name) or alias_prio > int(alias_priorities[alias_name]):
						var alias_loop: bool = should_loop or (String(alias_name) in LOOPING_ANIMATIONS)
						var alias_dup: Animation = _duplicate_and_remap(src_anim, skel_rel_path, target_skel, bone_lookup, alias_loop)
						if alias_dup != null:
							if built_lib.has_animation(alias_name):
								built_lib.remove_animation(alias_name)
							built_lib.add_animation(alias_name, alias_dup)
							alias_priorities[alias_name] = alias_prio
							if not is_multi_clip_library:
								loaded_count += 1
				elif alias_name == src_anim_name:
					if not alias_priorities.has(alias_name) or alias_prio > int(alias_priorities[alias_name]):
						var direct_loop: bool = should_loop or (String(alias_name) in LOOPING_ANIMATIONS)
						var direct_dup: Animation = _duplicate_and_remap(src_anim, skel_rel_path, target_skel, bone_lookup, direct_loop)
						if direct_dup != null:
							if built_lib.has_animation(alias_name):
								built_lib.remove_animation(alias_name)
							built_lib.add_animation(alias_name, direct_dup)
							alias_priorities[alias_name] = alias_prio
							if not is_multi_clip_library:
								loaded_count += 1
		temp_node.free()

	_animation_library_cache[cache_key] = {
		"library": built_lib,
		"clip_count": loaded_count,
	}
	if loaded_count > 0:
		_apply_cached_library_to_player(anim_player, built_lib)
	return loaded_count


static func _compute_animation_cache_key(
	skel_rel_path: String,
	target_skel: Skeleton3D,
	source_files: Array[Dictionary]
) -> String:
	var bone_names: PackedStringArray = PackedStringArray()
	if target_skel != null:
		for bi: int in range(target_skel.get_bone_count()):
			bone_names.append(target_skel.get_bone_name(bi))
	var src_paths: PackedStringArray = PackedStringArray()
	for entry: Dictionary in source_files:
		src_paths.append(str(entry["path"]))
	return "%s||%s||%s" % [skel_rel_path, "|".join(bone_names), ";".join(src_paths)]


static func _apply_cached_library_to_player(anim_player: AnimationPlayer, cached_lib: AnimationLibrary) -> void:
	if anim_player == null or cached_lib == null:
		return
	var existing_lib: AnimationLibrary = anim_player.get_animation_library(&"") if anim_player.has_animation_library(&"") else null
	var has_native_clips: bool = false
	if existing_lib != null:
		for existing_name: StringName in existing_lib.get_animation_list():
			if String(existing_name).to_upper() != "RESET":
				has_native_clips = true
				break

	if not has_native_clips:
		if anim_player.has_animation_library(&""):
			anim_player.remove_animation_library(&"")
		anim_player.add_animation_library(&"", cached_lib)
		return

	# Preserve native clips while referencing cached Animation resources without duplicating them.
	var merged_lib := AnimationLibrary.new()
	for native_name: StringName in existing_lib.get_animation_list():
		merged_lib.add_animation(native_name, existing_lib.get_animation(native_name))
	for cached_name: StringName in cached_lib.get_animation_list():
		if merged_lib.has_animation(cached_name):
			merged_lib.remove_animation(cached_name)
		merged_lib.add_animation(cached_name, cached_lib.get_animation(cached_name))
	anim_player.remove_animation_library(&"")
	anim_player.add_animation_library(&"", merged_lib)


static func _duplicate_and_remap(
	src_anim: Animation,
	skel_rel_path: String,
	target_skel: Skeleton3D,
	bone_lookup: Dictionary,
	loop_linear: bool
) -> Animation:
	var dup_res: Resource = src_anim.duplicate(true)
	var anim_dup: Animation = dup_res as Animation
	if anim_dup == null:
		return null
	_remap_animation_tracks(anim_dup, skel_rel_path, target_skel, bone_lookup)
	if loop_linear:
		anim_dup.loop_mode = Animation.LOOP_LINEAR
	return anim_dup


static func _is_animation_compatible_with_skeleton(
	anim: Animation,
	target_skel: Skeleton3D,
	bone_lookup: Dictionary
) -> bool:
	var total_bone_tracks: int = 0
	var matched_bone_tracks: int = 0
	for track_idx: int in range(anim.get_track_count()):
		var track_path: NodePath = anim.track_get_path(track_idx)
		var raw_bone: String = track_path.get_concatenated_subnames()
		if raw_bone.is_empty():
			continue
		total_bone_tracks += 1
		if target_skel.find_bone(raw_bone) != -1 or bone_lookup.has(_normalize_bone_key(raw_bone)):
			matched_bone_tracks += 1
	if total_bone_tracks == 0:
		return true
	# Match if at least 6 core skeleton bones match directly (allows finger-less LOD rigs)
	# OR >= 45% of all animated bone tracks resolve cleanly. Incompatible rig families match 0.
	return matched_bone_tracks >= 6 or (float(matched_bone_tracks) / float(total_bone_tracks) >= 0.45)


static func _normalize_bone_key(bone_name: String) -> String:
	return bone_name.replace(":", "_").replace(".", "_").replace("-", "_").to_lower()


static func _should_clip_loop(clip_name: String) -> bool:
	if clip_name in LOOPING_ANIMATIONS:
		return true
	var low: String = clip_name.to_lower()
	return low.ends_with("_loop") or low.contains("loop")


static func _scan_dir_models(
	dir_path: String,
	fallback_manifest: PackedStringArray = PackedStringArray()
) -> PackedStringArray:
	var result: PackedStringArray = PackedStringArray()
	var collected: Array[String] = []
	var seen: Dictionary = {}

	# Export-safe directory listing (works in both editor and exported .pck archives).
	var entries: PackedStringArray = ResourceLoader.list_directory(dir_path)
	for entry: String in entries:
		if entry.is_empty() or entry.ends_with("/") or entry.begins_with(".") or entry.ends_with(".import"):
			continue
		var clean_name: String = entry.trim_suffix(".remap")
		var ext: String = clean_name.get_extension().to_lower()
		if ext in SUPPORTED_EXTS:
			var full_path: String = "%s/%s" % [dir_path, clean_name]
			if not seen.has(full_path) and ResourceLoader.exists(full_path):
				seen[full_path] = true
				collected.append(full_path)

	if collected.is_empty() and not fallback_manifest.is_empty():
		for fallback_path: String in fallback_manifest:
			if not seen.has(fallback_path) and ResourceLoader.exists(fallback_path):
				seen[fallback_path] = true
				collected.append(fallback_path)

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


static func _map_animation_entry(base_name: String, is_looping_clip: bool = false) -> Dictionary:
	var normalized: String = base_name.strip_edges().to_lower()

	# Godot's glTF importer strips `_Loop` from `Jump_Loop` -> `Jump` while marking it LOOP_LINEAR.
	if normalized == "jump" and is_looping_clip:
		return {"name": &"Fall", "priority": 4}

	# Exact high-priority clip mappings for Quaternius CC0 46-clip library & custom Blacklight clips.
	var exact_map: Dictionary = {
		"idle": [&"Idle", 5],
		"idle_loop": [&"Idle", 4],
		"walk": [&"Walk", 5],
		"walk_loop": [&"Walk", 4],
		"run": [&"Run", 5],
		"sprint": [&"Run", 5],
		"sprint_loop": [&"Run", 4],
		"jog_fwd": [&"Run", 2],
		"jog_fwd_loop": [&"Run", 2],
		"jump": [&"Jump", 4],
		"jump_start": [&"Jump", 5],
		"fall": [&"Fall", 5],
		"jump_loop": [&"Fall", 5],
		"land": [&"Land", 5],
		"jump_land": [&"Land", 4],
		"heavyland_3pt": [&"HeavyLand", 5],
		"wallrun": [&"WallRun", 5],
		"wall_run": [&"WallRun", 5],
		"wallrun_loop": [&"WallRun", 5],
		"glide": [&"Glide", 5],
		"glide_dive": [&"Glide", 5],
		"airdash_surge": [&"AirDash", 5],
		"punch_jab": [&"AttackLight1", 4],
		"punch_cross": [&"AttackLight2", 4],
		"sword_attack": [&"AttackHeavy", 4],
		"hit_chest": [&"HitReact", 4],
		"death01": [&"Death", 4],
		"crouch_idle": [&"CrouchIdle", 4],
		"crouch_idle_loop": [&"CrouchIdle", 4],
		"crouch_fwd": [&"CrouchWalk", 4],
		"crouch_fwd_loop": [&"CrouchWalk", 4],
		"driving": [&"Driving", 4],
		"driving_loop": [&"Driving", 4],
		"consume_grab": [&"Consume", 5],
	}
	if exact_map.has(normalized):
		var spec: Array = exact_map[normalized] as Array
		return {"name": spec[0] as StringName, "priority": int(spec[1])}

	var tokens: PackedStringArray = _tokenize_anim_name(base_name)
	# Exclude unrelated specialized idle/walk variants from stealing primary Idle/Walk slots.
	var is_specialized_variant: bool = (
		"talking" in tokens
		or "torch" in tokens
		or "sitting" in tokens
		or "swim" in tokens
		or "crouch" in tokens
		or "pistol" in tokens
		or "sword" in tokens
		or "spell" in tokens
		or "formal" in tokens
		or "rm" in tokens
	)

	var mapped: StringName = &""
	var priority: int = 1
	if "wallrun" in tokens or ("wall" in tokens and ("run" in tokens or "sprint" in tokens or "climb" in tokens)):
		mapped = &"WallRun"
		priority = 3
	elif "glide" in tokens:
		mapped = &"Glide"
		priority = 3
	elif "land" in tokens:
		mapped = &"Land"
		priority = 2
	elif "fall" in tokens:
		mapped = &"Fall"
		priority = 2
	elif "jump" in tokens and not ("loop" in tokens):
		mapped = &"Jump"
		priority = 2
	elif not is_specialized_variant and "idle" in tokens:
		mapped = &"Idle"
		priority = 2
	elif not is_specialized_variant and "walk" in tokens:
		mapped = &"Walk"
		priority = 2
	elif not is_specialized_variant and ("run" in tokens or "sprint" in tokens):
		mapped = &"Run"
		priority = 2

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
			var key: String = _normalize_bone_key(raw_bone)
			if bone_lookup.has(key):
				resolved_bone = String(bone_lookup[key])
		if not resolved_bone.is_empty():
			anim.track_set_path(track_idx, NodePath("%s:%s" % [skel_rel_path, resolved_bone]))
