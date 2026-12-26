class_name ManhattanCityBuilder
extends Node3D

## Builds the full Prototype (2009) 400m x 400m Daylight Overcast / Red-Zone Manhattan Avenue:
## - Weathered NYC tarmac & concrete flagstone sidewalks (WS4 PBR maps) on Floor/FloorMesh
## - 16 three-tier setback NYC buildings under $Buildings (strict Layer 1 BoxShape3D physics)
##   pairing our 4 remodeled modular NYC building GLBs with weathered brick/limestone/glass towers
## - ZERO Blacklist #6 primitives: ALL street trees use remodeled nyc_tree_01/02.glb,
##   ALL vehicles use remodeled nyc_taxi/sedan/suv/nypd_cruiser.glb, ALL street/rooftop props
##   use remodeled WS4 GLBs (water towers, HVAC, fire escapes, lamps, traffic gantries,
##   hydrants, dumpsters, iron railings)
## - Red Zone (north, z < -54m) dressed with hive_wall_growth.glb + biomass_ground_patch.glb
## - Yellow Quarantine borders dressed with checkpoint_barricade.glb + checkpoint_sandbags.glb
## - Strictly ZERO CollisionShape3D / CollisionObject3D anywhere under $EnvironmentDress!

const ASPHALT_SHADER_PATH: String = "res://shaders/manhattan_day_asphalt.gdshader"
const FACADE_SHADER_PATH: String = "res://shaders/manhattan_day_facade.gdshader"
const SKYLINE_SHADER_PATH: String = "res://shaders/manhattan_day_skyline.gdshader"

const BUILDING_KIT_BY_STYLE: Dictionary = {
	0: "res://assets/remodeled/buildings/nyc_bldg_brownstone.glb",
	1: "res://assets/remodeled/buildings/nyc_bldg_artdeco_tower.glb",
	2: "res://assets/remodeled/buildings/nyc_bldg_midtown_office.glb",
	3: "res://assets/remodeled/buildings/nyc_bldg_industrial_loft.glb",
}

@export var config: ManhattanCityConfig = preload("res://resources/manhattan_city_config.tres")

var _is_built: bool = false
var _rooftop_spot: Vector3 = Vector3(26.0, 46.05, -2.0)
var _rooftop_look_target: Vector3 = Vector3(-8.0, 22.0, -96.0)
var _wall_sprint_face_pos: Vector3 = Vector3(17.5, 0.0, -2.0)
var _wall_sprint_normal: Vector3 = Vector3(-1.0, 0.0, 0.0)
var _packed_cache: Dictionary = {}
var _static_vehicle_shadows: Array[Dictionary] = []
var _minimap_buildings: Array[Dictionary] = []
var _building_footprints: Array[Rect2] = []
var _nav_region: NavigationRegion3D = null
var _floor_mesh: MeshInstance3D = null
var _buildings_root: Node3D = null
var _shader_materials: Array[ShaderMaterial] = []
var _asphalt_shader: Shader = null
var _facade_shader: Shader = null
var _skyline_shader: Shader = null


func _enter_tree() -> void:
	add_to_group(&"city_map_source")


func _exit_tree() -> void:
	if _floor_mesh != null and is_instance_valid(_floor_mesh):
		_floor_mesh.material_override = null
	_floor_mesh = null
	if _nav_region != null and is_instance_valid(_nav_region):
		_nav_region.navigation_mesh = null
	_nav_region = null
	_building_footprints.clear()
	if _buildings_root != null and is_instance_valid(_buildings_root):
		_clear_shader_material_overrides(_buildings_root)
	_buildings_root = null
	_clear_shader_material_overrides(self)
	for smat: ShaderMaterial in _shader_materials:
		if smat != null:
			smat.shader = null
	_shader_materials.clear()
	_asphalt_shader = null
	_facade_shader = null
	_skyline_shader = null
	_packed_cache.clear()


func _clear_shader_material_overrides(root: Node) -> void:
	if root is GeometryInstance3D:
		var gi: GeometryInstance3D = root as GeometryInstance3D
		if gi.material_override is ShaderMaterial:
			gi.material_override = null
	for child: Node in root.get_children():
		_clear_shader_material_overrides(child)


func build_all(floor_mesh: MeshInstance3D, buildings_root: Node3D, _player_node: Node3D = null) -> void:
	if _is_built:
		return
	_is_built = true
	_floor_mesh = floor_mesh
	_buildings_root = buildings_root
	if not is_in_group(&"city_map_source"):
		add_to_group(&"city_map_source")
	if config == null:
		config = ManhattanCityConfig.new()

	var rng := RandomNumberGenerator.new()
	rng.seed = config.seed
	_static_vehicle_shadows.clear()
	_minimap_buildings.clear()
	_building_footprints.clear()

	_apply_asphalt_material(floor_mesh)
	var bldg_specs: Array[Dictionary] = _build_manhattan_buildings(buildings_root, rng)
	_build_street_navigation(buildings_root)
	_build_architectural_dressing(bldg_specs)
	_build_street_dressing(rng)
	_build_zone_dressing(bldg_specs)
	_build_curbside_vehicles()
	_build_static_vehicle_contact_shadows()
	_build_horizon_closure(rng)
	_build_distant_skyline()


func get_rooftop_capture_spot() -> Vector3:
	return _rooftop_spot


func get_rooftop_look_target() -> Vector3:
	return _rooftop_look_target


func get_wall_sprint_spawn() -> Vector3:
	return _wall_sprint_face_pos + _wall_sprint_normal * 4.0 + Vector3(0.0, 0.05, 0.0)


func get_wall_sprint_normal() -> Vector3:
	return _wall_sprint_normal


func get_minimap_layout() -> Dictionary:
	var cfg: ManhattanCityConfig = config if config != null else ManhattanCityConfig.new()
	return {
		"avenue_half_width": cfg.avenue_half_width,
		"sidewalk_width": cfg.sidewalk_width,
		"cross_street_z": cfg.cross_street_z,
		"cross_road_half_width": cfg.cross_road_half_width,
		"buildings": _minimap_buildings.duplicate(true),
	}


func get_nav_region() -> NavigationRegion3D:
	return _nav_region if (_nav_region != null and is_instance_valid(_nav_region)) else null


func is_point_clear_of_buildings(world_pos: Vector3, margin: float = 3.0) -> bool:
	var pad: float = maxf(margin, 0.0)
	var p2 := Vector2(world_pos.x, world_pos.z)
	if not _building_footprints.is_empty():
		for fp: Rect2 in _building_footprints:
			if fp.grow(pad).has_point(p2):
				return false
		return true
	for item: Dictionary in _minimap_buildings:
		var rect_v: Variant = item.get("rect", null)
		if rect_v is Rect2:
			if (rect_v as Rect2).grow(pad).has_point(p2):
				return false
	return true


func get_nearest_nav_point(world_pos: Vector3) -> Vector3:
	if is_inside_tree():
		var map_rid: RID = RID()
		if _nav_region != null and is_instance_valid(_nav_region):
			map_rid = _nav_region.get_navigation_map()
		if not map_rid.is_valid() and get_world_3d() != null:
			map_rid = get_world_3d().navigation_map
		if map_rid.is_valid() and NavigationServer3D.map_get_iteration_id(map_rid) > 0:
			var closest: Vector3 = NavigationServer3D.map_get_closest_point(map_rid, Vector3(world_pos.x, 0.05, world_pos.z))
			if closest.is_finite():
				return Vector3(closest.x, 0.0, closest.z)

	# Pre-sync or headless fallback: clamp inside playable 400x400m plane and push out of any building footprint.
	var p := Vector3(clampf(world_pos.x, -194.0, 194.0), 0.0, clampf(world_pos.z, -194.0, 194.0))
	var pad: float = 1.25
	var p2 := Vector2(p.x, p.z)
	for fp: Rect2 in _building_footprints:
		var grown: Rect2 = fp.grow(pad)
		if grown.has_point(p2):
			var d_left: float = absf(p2.x - grown.position.x)
			var d_right: float = absf(grown.end.x - p2.x)
			var d_top: float = absf(p2.y - grown.position.y)
			var d_bottom: float = absf(grown.end.y - p2.y)
			var min_d: float = minf(minf(d_left, d_right), minf(d_top, d_bottom))
			if is_equal_approx(min_d, d_left):
				p2.x = grown.position.x - 0.1
			elif is_equal_approx(min_d, d_right):
				p2.x = grown.end.x + 0.1
			elif is_equal_approx(min_d, d_top):
				p2.y = grown.position.y - 0.1
			else:
				p2.y = grown.end.y + 0.1
	p.x = clampf(p2.x, -194.0, 194.0)
	p.z = clampf(p2.y, -194.0, 194.0)
	return p


func _build_street_navigation(buildings_root: Node3D) -> void:
	var existing: NavigationRegion3D = get_node_or_null("StreetNavRegion") as NavigationRegion3D
	if existing != null:
		existing.queue_free()
		_nav_region = null

	var footprints: Array[Rect2] = _collect_building_footprints(buildings_root)
	_building_footprints = footprints

	var half_extent: float = 196.0
	var nav_margin: float = 0.85
	var nav_y: float = 0.05

	var obstacles: Array[Rect2] = []
	var raw_xs: Array[float] = [-half_extent, half_extent]
	var raw_zs: Array[float] = [-half_extent, half_extent]

	for fp: Rect2 in footprints:
		var obs: Rect2 = fp.grow(nav_margin)
		obstacles.append(obs)
		raw_xs.append(clampf(obs.position.x, -half_extent, half_extent))
		raw_xs.append(clampf(obs.end.x, -half_extent, half_extent))
		raw_zs.append(clampf(obs.position.y, -half_extent, half_extent))
		raw_zs.append(clampf(obs.end.y, -half_extent, half_extent))

	var xs: Array[float] = _subdivide_cuts(_dedupe_sorted_floats(raw_xs, 0.15), 22.0)
	var zs: Array[float] = _subdivide_cuts(_dedupe_sorted_floats(raw_zs, 0.15), 22.0)

	var nx: int = xs.size()
	var nz: int = zs.size()
	if nx < 2 or nz < 2:
		return

	var vertices := PackedVector3Array()
	vertices.resize(nx * nz)
	for zi: int in range(nz):
		var z_val: float = zs[zi]
		var row_offset: int = zi * nx
		for xi: int in range(nx):
			vertices[row_offset + xi] = Vector3(xs[xi], nav_y, z_val)

	var nav_mesh := NavigationMesh.new()
	nav_mesh.agent_radius = 0.65
	nav_mesh.agent_height = 2.4
	nav_mesh.cell_size = 0.25
	nav_mesh.cell_height = 0.25
	nav_mesh.set_vertices(vertices)

	for zi: int in range(nz - 1):
		var cz: float = (zs[zi] + zs[zi + 1]) * 0.5
		var row0: int = zi * nx
		var row1: int = (zi + 1) * nx
		for xi: int in range(nx - 1):
			var cx: float = (xs[xi] + xs[xi + 1]) * 0.5
			var center := Vector2(cx, cz)
			var blocked: bool = false
			for obs: Rect2 in obstacles:
				if obs.has_point(center):
					blocked = true
					break
			if blocked:
				continue
			# Clockwise from +Y (Godot front-face / Detour walkable quad) with shared grid vertices.
			var v00: int = row0 + xi
			var v10: int = row0 + xi + 1
			var v11: int = row1 + xi + 1
			var v01: int = row1 + xi
			nav_mesh.add_polygon(PackedInt32Array([v00, v10, v11, v01]))

	var region := NavigationRegion3D.new()
	region.name = "StreetNavRegion"
	region.navigation_mesh = nav_mesh
	region.enabled = true
	add_child(region)
	_nav_region = region


func _collect_building_footprints(buildings_root: Node3D) -> Array[Rect2]:
	var result: Array[Rect2] = []
	for item: Dictionary in _minimap_buildings:
		var rect_v: Variant = item.get("rect", null)
		if rect_v is Rect2:
			result.append(rect_v as Rect2)

	if buildings_root == null:
		return result

	# Also sweep any manually placed Layer-1 BoxShape3D StaticBody3D under buildings_root.
	for child: Node in buildings_root.get_children():
		if not (child is StaticBody3D):
			continue
		var body: StaticBody3D = child as StaticBody3D
		if (body.collision_layer & 1) == 0:
			continue
		for sub: Node in body.get_children():
			if not (sub is CollisionShape3D):
				continue
			var col: CollisionShape3D = sub as CollisionShape3D
			if not (col.shape is BoxShape3D):
				continue
			var sz: Vector3 = (col.shape as BoxShape3D).size
			var center_pos: Vector3 = body.position + col.position
			var rect := Rect2(center_pos.x - sz.x * 0.5, center_pos.z - sz.z * 0.5, sz.x, sz.z)
			var already_covered: bool = false
			for existing: Rect2 in result:
				if existing.grow(0.25).encloses(rect):
					already_covered = true
					break
			if not already_covered:
				result.append(rect)

	return result


static func _dedupe_sorted_floats(values: Array[float], epsilon: float = 0.15) -> Array[float]:
	var sorted: Array[float] = values.duplicate()
	sorted.sort()
	var out: Array[float] = []
	for v: float in sorted:
		if out.is_empty() or absf(v - out[out.size() - 1]) > epsilon:
			out.append(v)
	return out


static func _subdivide_cuts(cuts: Array[float], max_span: float = 20.0) -> Array[float]:
	if cuts.size() < 2:
		return cuts
	var out: Array[float] = [cuts[0]]
	for i: int in range(cuts.size() - 1):
		var a: float = cuts[i]
		var b: float = cuts[i + 1]
		var span: float = b - a
		if span > max_span:
			var steps: int = int(ceilf(span / max_span))
			for s: int in range(1, steps):
				out.append(lerpf(a, b, float(s) / float(steps)))
		out.append(b)
	return out


func _load_tex(res_path: String) -> Texture2D:
	if not ResourceLoader.exists(res_path):
		return null
	return ResourceLoader.load(res_path) as Texture2D


func _load_shader(res_path: String) -> Shader:
	if res_path.is_empty() or not ResourceLoader.exists(res_path):
		return null
	return ResourceLoader.load(res_path) as Shader


func _load_packed_cached(res_path: String) -> PackedScene:
	if res_path.is_empty() or not ResourceLoader.exists(res_path):
		return null
	if _packed_cache.has(res_path):
		return _packed_cache[res_path] as PackedScene
	var packed: PackedScene = ResourceLoader.load(res_path) as PackedScene
	if packed != null:
		_packed_cache[res_path] = packed
	return packed


func _strip_colliders(node: Node) -> void:
	var to_remove: Array[Node] = []
	for child: Node in node.get_children():
		if child is CollisionShape3D:
			to_remove.append(child)
		elif child is CollisionObject3D:
			_strip_colliders(child)
			var preserved: Array[Node] = child.get_children()
			for grand: Node in preserved:
				child.remove_child(grand)
				node.add_child(grand)
				if child is Node3D and grand is Node3D:
					var c3: Node3D = child as Node3D
					var g3: Node3D = grand as Node3D
					g3.transform = c3.transform * g3.transform
			to_remove.append(child)
		else:
			_strip_colliders(child)
	for n: Node in to_remove:
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.queue_free()


func _append_box_xform(target_arr: Array[Transform3D], size: Vector3, pos: Vector3, rot_deg: Vector3 = Vector3.ZERO) -> void:
	var basis: Basis = Basis.IDENTITY
	if rot_deg != Vector3.ZERO:
		basis = Basis.from_euler(Vector3(deg_to_rad(rot_deg.x), deg_to_rad(rot_deg.y), deg_to_rad(rot_deg.z)))
	basis = basis.scaled_local(size)
	target_arr.append(Transform3D(basis, pos))


func _make_box_multimesh(
	parent: Node3D,
	node_name: String,
	xforms: Array[Transform3D],
	mat: Material,
	cast_shadows: bool = false,
	max_vis_dist: float = 0.0
) -> MultiMeshInstance3D:
	if xforms.is_empty():
		return null
	var mm_node := MultiMeshInstance3D.new()
	mm_node.name = node_name
	mm_node.material_override = mat
	if not cast_shadows:
		mm_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	if max_vis_dist > 0.0:
		mm_node.visibility_range_end = max_vis_dist
		mm_node.visibility_range_end_margin = 16.0
	var box := BoxMesh.new()
	box.size = Vector3.ONE
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = box
	mm.instance_count = xforms.size()
	for i: int in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
	mm_node.multimesh = mm
	parent.add_child(mm_node)
	return mm_node


func _add_box_visual(parent: Node3D, node_name: String, size: Vector3, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	if rot_deg != Vector3.ZERO:
		mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _compute_mesh_aabb(root_node: Node3D) -> AABB:
	var has_bounds: bool = false
	var combined := AABB()
	var stack: Array[Dictionary] = [{"node": root_node, "xform": Transform3D.IDENTITY}]
	while not stack.is_empty():
		var item: Dictionary = stack.pop_back()
		var n: Node = item["node"] as Node
		var xform: Transform3D = item["xform"] as Transform3D
		if n is MeshInstance3D:
			var mi: MeshInstance3D = n as MeshInstance3D
			if mi.mesh != null:
				var local_aabb: AABB = mi.mesh.get_aabb()
				for corner_i: int in range(8):
					var p: Vector3 = xform * local_aabb.get_endpoint(corner_i)
					if not has_bounds:
						combined = AABB(p, Vector3.ZERO)
						has_bounds = true
					else:
						combined = combined.expand(p)
		for child: Node in n.get_children():
			if child is Node3D:
				stack.append({"node": child, "xform": xform * (child as Node3D).transform})
	return combined


func _apply_render_hints(root_node: Node, cast_shadows: bool, max_vis_dist: float) -> void:
	if root_node is GeometryInstance3D:
		var gi: GeometryInstance3D = root_node as GeometryInstance3D
		if not cast_shadows:
			gi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		if max_vis_dist > 0.0:
			gi.visibility_range_end = max_vis_dist
			gi.visibility_range_end_margin = 14.0
	for child: Node in root_node.get_children():
		_apply_render_hints(child, cast_shadows, max_vis_dist)


func _spawn_remodeled_glb(
	parent: Node3D,
	res_path: String,
	node_name: String,
	pos: Vector3,
	yaw_deg: float = 0.0,
	uniform_scale: float = 1.0,
	target_height: float = -1.0,
	cast_shadows: bool = true,
	max_vis_dist: float = 0.0
) -> Node3D:
	var packed: PackedScene = _load_packed_cached(res_path)
	if packed == null:
		return null
	var raw: Node = packed.instantiate()
	if raw == null:
		return null
	var cleaned: Node = DropinAssetLoader.strip_colliders_safe(raw)
	var inst: Node3D = cleaned as Node3D
	if inst == null:
		if cleaned != null:
			cleaned.free()
		return null

	var holder := Node3D.new()
	holder.name = node_name
	holder.position = pos
	holder.rotation.y = deg_to_rad(yaw_deg)
	parent.add_child(holder)

	var aabb: AABB = _compute_mesh_aabb(inst)
	var s: float = uniform_scale
	if target_height > 0.0 and aabb.size.y > 0.001:
		s = target_height / aabb.size.y
	inst.scale = Vector3.ONE * s
	var y_ground: float = -aabb.position.y * s if aabb.size.y > 0.001 else 0.0
	inst.position = Vector3(0.0, y_ground, 0.0)
	if not cast_shadows or max_vis_dist > 0.0:
		_apply_render_hints(inst, cast_shadows, max_vis_dist)
	holder.add_child(inst)
	return holder


func _apply_asphalt_material(floor_mesh: MeshInstance3D) -> void:
	if floor_mesh == null:
		return
	if _asphalt_shader == null:
		_asphalt_shader = _load_shader(ASPHALT_SHADER_PATH)
	if _asphalt_shader == null:
		return
	var mat := ShaderMaterial.new()
	mat.shader = _asphalt_shader
	_shader_materials.append(mat)
	mat.set_shader_parameter("road_half_width", config.avenue_half_width)
	mat.set_shader_parameter("cross_street_z", config.cross_street_z)
	mat.set_shader_parameter("cross_road_half_width", config.cross_road_half_width)
	mat.set_shader_parameter("infection_blend", 0.25)

	# Prefer WS4 weathered NYC tarmac & concrete flagstone PBR maps; safely fall back to Slice 1.6/1.5 maps.
	var a_alb: Texture2D = _load_tex("res://assets/textures/pbr/asphalt_nyc_albedo.png")
	var a_nrm: Texture2D = _load_tex("res://assets/textures/pbr/asphalt_nyc_normal.png")
	var a_rgh: Texture2D = _load_tex("res://assets/textures/pbr/asphalt_nyc_roughness.png")
	if a_alb == null:
		a_alb = _load_tex("res://assets/textures/pbr/day_asphalt/albedo.jpg")
	if a_nrm == null:
		a_nrm = _load_tex("res://assets/textures/pbr/day_asphalt/normal.jpg")
	if a_rgh == null:
		a_rgh = _load_tex("res://assets/textures/pbr/day_asphalt/roughness.jpg")

	var s_alb: Texture2D = _load_tex("res://assets/textures/pbr/sidewalk_nyc_albedo.png")
	var s_nrm: Texture2D = _load_tex("res://assets/textures/pbr/sidewalk_nyc_normal.png")
	var s_rgh: Texture2D = _load_tex("res://assets/textures/pbr/sidewalk_nyc_roughness.png")
	if s_alb == null:
		s_alb = _load_tex("res://assets/textures/pbr/sidewalk/albedo.jpg")
	if s_nrm == null:
		s_nrm = _load_tex("res://assets/textures/pbr/sidewalk/normal.jpg")
	if s_rgh == null:
		s_rgh = _load_tex("res://assets/textures/pbr/sidewalk/roughness.jpg")

	if a_alb != null:
		mat.set_shader_parameter("asphalt_albedo", a_alb)
	if a_nrm != null:
		mat.set_shader_parameter("asphalt_normal", a_nrm)
	if a_rgh != null:
		mat.set_shader_parameter("asphalt_roughness", a_rgh)
	if s_alb != null:
		mat.set_shader_parameter("sidewalk_albedo", s_alb)
	if s_nrm != null:
		mat.set_shader_parameter("sidewalk_normal", s_nrm)
	if s_rgh != null:
		mat.set_shader_parameter("sidewalk_roughness", s_rgh)

	floor_mesh.material_override = mat


func _make_facade_material(
	style_idx: int,
	seed_val: float,
	z_center: float,
	brick_alb: Texture2D,
	brick_nrm: Texture2D,
	brick_rgh: Texture2D,
	conc_alb: Texture2D,
	conc_nrm: Texture2D,
	conc_rgh: Texture2D,
	roof_alb: Texture2D,
	roof_nrm: Texture2D,
	roof_rgh: Texture2D,
	atlas: Texture2D
) -> ShaderMaterial:
	if _facade_shader == null:
		_facade_shader = _load_shader(FACADE_SHADER_PATH)
	var mat := ShaderMaterial.new()
	mat.shader = _facade_shader
	_shader_materials.append(mat)
	if brick_alb != null:
		mat.set_shader_parameter("brick_albedo", brick_alb)
	if brick_nrm != null:
		mat.set_shader_parameter("brick_normal", brick_nrm)
	if brick_rgh != null:
		mat.set_shader_parameter("brick_roughness", brick_rgh)
	if conc_alb != null:
		mat.set_shader_parameter("concrete_albedo", conc_alb)
	if conc_nrm != null:
		mat.set_shader_parameter("concrete_normal", conc_nrm)
	if conc_rgh != null:
		mat.set_shader_parameter("concrete_roughness", conc_rgh)
	if roof_alb != null:
		mat.set_shader_parameter("rooftop_albedo", roof_alb)
		mat.set_shader_parameter("use_rooftop_pbr", 1.0)
	if roof_nrm != null:
		mat.set_shader_parameter("rooftop_normal", roof_nrm)
	if roof_rgh != null:
		mat.set_shader_parameter("rooftop_roughness", roof_rgh)
	if atlas != null:
		mat.set_shader_parameter("interior_atlas", atlas)

	mat.set_shader_parameter("facade_style", float(style_idx))
	mat.set_shader_parameter("building_seed", seed_val)
	# Northern Red Zone buildings pick up creeping street-level biomass staining.
	var zone_inf: float = clampf((-z_center - 40.0) / 80.0, 0.0, 0.90)
	mat.set_shader_parameter("infection_blend", zone_inf)

	if style_idx == 0:
		mat.set_shader_parameter("bay_width", 2.6)
		mat.set_shader_parameter("floor_height", 3.2)
		mat.set_shader_parameter("stone_trim_color", Color(0.54, 0.50, 0.45))
		mat.set_shader_parameter("glass_sky_reflect", Color(0.34, 0.40, 0.46))
	elif style_idx == 1:
		mat.set_shader_parameter("bay_width", 2.8)
		mat.set_shader_parameter("floor_height", 3.5)
		mat.set_shader_parameter("stone_trim_color", Color(0.58, 0.55, 0.50))
		mat.set_shader_parameter("glass_sky_reflect", Color(0.38, 0.44, 0.52))
	elif style_idx == 2:
		mat.set_shader_parameter("bay_width", 3.1)
		mat.set_shader_parameter("floor_height", 3.6)
		mat.set_shader_parameter("stone_trim_color", Color(0.46, 0.48, 0.50))
		mat.set_shader_parameter("glass_sky_reflect", Color(0.38, 0.45, 0.54))
	else:
		mat.set_shader_parameter("bay_width", 2.7)
		mat.set_shader_parameter("floor_height", 3.8)
		mat.set_shader_parameter("glass_sky_reflect", Color(0.40, 0.48, 0.58))
		mat.set_shader_parameter("glass_deep_tint", Color(0.03, 0.045, 0.065))

	return mat


func _build_manhattan_buildings(buildings_root: Node3D, _rng: RandomNumberGenerator) -> Array[Dictionary]:
	var built_specs: Array[Dictionary] = []
	if buildings_root == null:
		return built_specs

	var brick_alb: Texture2D = _load_tex("res://assets/textures/pbr/facade_brick_nyc_albedo.png")
	var brick_nrm: Texture2D = _load_tex("res://assets/textures/pbr/facade_brick_nyc_normal.png")
	var brick_rgh: Texture2D = _load_tex("res://assets/textures/pbr/facade_brick_nyc_roughness.png")
	if brick_alb == null:
		brick_alb = _load_tex("res://assets/textures/pbr/nyc_brick/albedo.jpg")
	if brick_nrm == null:
		brick_nrm = _load_tex("res://assets/textures/pbr/nyc_brick/normal.jpg")
	if brick_rgh == null:
		brick_rgh = _load_tex("res://assets/textures/pbr/nyc_brick/roughness.jpg")

	var conc_alb: Texture2D = _load_tex("res://assets/textures/pbr/facade_limestone_nyc_albedo.png")
	var conc_nrm: Texture2D = _load_tex("res://assets/textures/pbr/facade_limestone_nyc_normal.png")
	var conc_rgh: Texture2D = _load_tex("res://assets/textures/pbr/facade_limestone_nyc_roughness.png")
	if conc_alb == null:
		conc_alb = _load_tex("res://assets/textures/pbr/concrete/albedo.jpg")
	if conc_nrm == null:
		conc_nrm = _load_tex("res://assets/textures/pbr/concrete/normal.jpg")
	if conc_rgh == null:
		conc_rgh = _load_tex("res://assets/textures/pbr/concrete/roughness.jpg")

	var roof_alb: Texture2D = _load_tex("res://assets/textures/pbr/rooftop_tar_albedo.png")
	var roof_nrm: Texture2D = _load_tex("res://assets/textures/pbr/rooftop_tar_normal.png")
	var roof_rgh: Texture2D = _load_tex("res://assets/textures/pbr/rooftop_tar_roughness.png")
	var atlas: Texture2D = _load_tex("res://assets/textures/custom/office_interior_atlas.png")

	var facade_line: float = config.avenue_half_width + config.sidewalk_width # 17.5m

	# 8 West + 8 East Manhattan blocks across Red Zone (north), Yellow Quarantine (center), Green Midtown (south).
	# `kit`: true uses one of our 4 remodeled WS4 modular 3D building GLBs paired with exact Layer 1 BoxShape3D!
	var lot_defs: Array[Dictionary] = [
		# --- West Side (east face flush at x = -17.5) ---
		{"side": -1.0, "z": -134.0, "w": 26.0, "d": 22.0, "h": 68.0, "style": 3, "tiers": 2, "kit": false},
		{"side": -1.0, "z": -105.0, "w": 28.0, "d": 28.0, "h": 82.0, "style": 1, "tiers": 3, "kit": false},
		{"side": -1.0, "z": -78.0,  "w": 22.0, "d": 22.0, "h": 24.0, "style": 0, "tiers": 1, "kit": true},
		{"side": -1.0, "z": -28.0,  "w": 22.0, "d": 22.0, "h": 36.0, "style": 2, "tiers": 1, "kit": true},
		{"side": -1.0, "z": -2.0,   "w": 22.0, "d": 22.0, "h": 24.0, "style": 0, "tiers": 1, "kit": true},
		{"side": -1.0, "z": 26.0,   "w": 22.0, "d": 22.0, "h": 26.0, "style": 3, "tiers": 1, "kit": true},
		{"side": -1.0, "z": 82.0,   "w": 22.0, "d": 22.0, "h": 52.0, "style": 1, "tiers": 1, "kit": true},
		{"side": -1.0, "z": 112.0,  "w": 28.0, "d": 24.0, "h": 72.0, "style": 1, "tiers": 3, "kit": false},
		# --- East Side (west face flush at x = +17.5) ---
		{"side": 1.0, "z": -134.0, "w": 28.0, "d": 22.0, "h": 84.0, "style": 1, "tiers": 3, "kit": false},
		{"side": 1.0, "z": -105.0, "w": 22.0, "d": 22.0, "h": 36.0, "style": 2, "tiers": 1, "kit": true},
		{"side": 1.0, "z": -78.0,  "w": 26.0, "d": 20.0, "h": 74.0, "style": 3, "tiers": 2, "kit": false},
		{"side": 1.0, "z": -28.0,  "w": 22.0, "d": 22.0, "h": 24.0, "style": 0, "tiers": 1, "kit": true},
		{"side": 1.0, "z": -2.0,   "w": 26.0, "d": 24.0, "h": 46.0, "style": 1, "tiers": 2, "kit": false}, # Hero rooftop & wall_sprint target
		{"side": 1.0, "z": 26.0,   "w": 22.0, "d": 22.0, "h": 52.0, "style": 1, "tiers": 1, "kit": true},
		{"side": 1.0, "z": 82.0,   "w": 22.0, "d": 22.0, "h": 26.0, "style": 3, "tiers": 1, "kit": true},
		{"side": 1.0, "z": 112.0,  "w": 26.0, "d": 24.0, "h": 38.0, "style": 2, "tiers": 2, "kit": false},
	]

	for i: int in range(lot_defs.size()):
		var lot: Dictionary = lot_defs[i]
		var side: float = float(lot["side"])
		var z_center: float = float(lot["z"])
		var base_w: float = float(lot["w"])
		var base_d: float = float(lot["d"])
		var total_h: float = float(lot["h"])
		var style_idx: int = int(lot["style"])
		var tier_count: int = int(lot["tiers"])
		var use_kit: bool = bool(lot["kit"])
		var x_center: float = side * (facade_line + base_w * 0.5)
		var side_tag: String = "W" if side < 0.0 else "E"
		var bldg_name: String = "Bldg_%s_%02d_S%d" % [side_tag, i, style_idx]
		var is_hero_rooftop: bool = (side > 0.0 and is_equal_approx(z_center, -2.0))

		var facade_mat: ShaderMaterial = _make_facade_material(
			style_idx, float(i + 1) * 3.7, z_center,
			brick_alb, brick_nrm, brick_rgh,
			conc_alb, conc_nrm, conc_rgh,
			roof_alb, roof_nrm, roof_rgh,
			atlas
		)

		var tiers_data: Array[Dictionary] = []
		var podium_top_y: float = total_h
		if tier_count == 1:
			tiers_data.append({"name": "%s_T0" % bldg_name, "pos": Vector3(x_center, total_h * 0.5, z_center), "size": Vector3(base_w, total_h, base_d)})
		elif tier_count == 2:
			var h0: float = roundf(total_h * 0.52)
			var h1: float = total_h - h0
			var w1: float = base_w * 0.78
			var d1: float = base_d * 0.76
			var x1: float = x_center + side * (base_w - w1) * 0.35
			tiers_data.append({"name": "%s_T0" % bldg_name, "pos": Vector3(x_center, h0 * 0.5, z_center), "size": Vector3(base_w, h0, base_d)})
			tiers_data.append({"name": "%s_T1" % bldg_name, "pos": Vector3(x1, h0 + h1 * 0.5, z_center), "size": Vector3(w1, h1, d1)})
			podium_top_y = h0
		else:
			var h0: float = roundf(total_h * 0.34)
			var h1: float = roundf(total_h * 0.38)
			var h2: float = total_h - h0 - h1
			var w1: float = base_w * 0.80
			var d1: float = base_d * 0.78
			var x1: float = x_center + side * (base_w - w1) * 0.30
			var w2: float = base_w * 0.54
			var d2: float = base_d * 0.52
			var x2: float = x1 + side * (w1 - w2) * 0.25
			tiers_data.append({"name": "%s_T0" % bldg_name, "pos": Vector3(x_center, h0 * 0.5, z_center), "size": Vector3(base_w, h0, base_d)})
			tiers_data.append({"name": "%s_T1" % bldg_name, "pos": Vector3(x1, h0 + h1 * 0.5, z_center), "size": Vector3(w1, h1, d1)})
			tiers_data.append({"name": "%s_T2" % bldg_name, "pos": Vector3(x2, h0 + h1 + h2 * 0.5, z_center), "size": Vector3(w2, h2, d2)})
			podium_top_y = h0

		if is_hero_rooftop:
			var top_tier: Dictionary = tiers_data[tiers_data.size() - 1]
			var top_pos: Vector3 = top_tier["pos"] as Vector3
			var top_size: Vector3 = top_tier["size"] as Vector3
			_rooftop_spot = Vector3(top_pos.x - top_size.x * 0.38, top_pos.y + top_size.y * 0.5 + 0.05, top_pos.z - top_size.z * 0.24)
			_rooftop_look_target = Vector3(-10.0, 26.0, -90.0)
			_wall_sprint_face_pos = Vector3(facade_line, 0.0, z_center)
			_wall_sprint_normal = Vector3(-1.0, 0.0, 0.0)

		var kit_path: String = str(BUILDING_KIT_BY_STYLE.get(style_idx, "")) if use_kit else ""
		var mounted_kit: bool = false

		for ti: int in range(tiers_data.size()):
			var td: Dictionary = tiers_data[ti]
			var t_name: String = str(td["name"])
			var t_pos: Vector3 = td["pos"] as Vector3
			var t_size: Vector3 = td["size"] as Vector3

			var body := StaticBody3D.new()
			body.name = t_name
			body.position = t_pos
			body.collision_layer = 1
			body.collision_mask = 0
			buildings_root.add_child(body)

			var col := CollisionShape3D.new()
			col.name = "CollisionShape3D"
			var shape := BoxShape3D.new()
			shape.size = t_size
			col.shape = shape
			body.add_child(col)

			var placed_kit_here: bool = false
			if use_kit and ti == 0 and not kit_path.is_empty():
				var packed_kit: PackedScene = _load_packed_cached(kit_path)
				if packed_kit != null:
					var raw_kit: Node = packed_kit.instantiate()
					var clean_kit: Node = DropinAssetLoader.strip_colliders_safe(raw_kit)
					var kit_node: Node3D = clean_kit as Node3D
					if kit_node != null:
						kit_node.name = "RemodeledBuildingKit"
						var k_aabb: AABB = _compute_mesh_aabb(kit_node)
						# Fit kit cleanly to exact Layer 1 BoxShape3D bounds (never overhanging sidewalk).
						var sx: float = t_size.x / maxf(k_aabb.size.x, 0.1)
						var sy: float = t_size.y / maxf(k_aabb.size.y, 0.1)
						var sz: float = t_size.z / maxf(k_aabb.size.z, 0.1)
						kit_node.scale = Vector3(sx, sy, sz)
						var cx: float = (k_aabb.position.x + k_aabb.size.x * 0.5) * sx
						var cz: float = (k_aabb.position.z + k_aabb.size.z * 0.5) * sz
						var min_y_scaled: float = k_aabb.position.y * sy
						kit_node.position = Vector3(-cx, -t_size.y * 0.5 - min_y_scaled, -cz)
						# Orient storefront face toward the central avenue.
						kit_node.rotation.y = deg_to_rad(90.0 if side < 0.0 else -90.0)
						body.add_child(kit_node)
						placed_kit_here = true
						mounted_kit = true

			if not placed_kit_here:
				var mi := MeshInstance3D.new()
				mi.name = "MeshInstance3D"
				var bm := BoxMesh.new()
				bm.size = t_size
				mi.mesh = bm
				mi.material_override = facade_mat
				body.add_child(mi)

		var footprint := Rect2(x_center - base_w * 0.5, z_center - base_d * 0.5, base_w, base_d)
		_building_footprints.append(footprint)
		_minimap_buildings.append({
			"rect": footprint,
			"height": total_h,
			"zone_z": z_center,
		})

		built_specs.append({
			"name": bldg_name,
			"side": side,
			"z": z_center,
			"style": style_idx,
			"tiers": tiers_data,
			"podium_top_y": podium_top_y,
			"base_w": base_w,
			"base_d": base_d,
			"total_h": total_h,
			"is_hero_rooftop": is_hero_rooftop,
			"uses_kit": mounted_kit,
		})

	return built_specs


func _build_architectural_dressing(bldg_specs: Array[Dictionary]) -> void:
	var arch_root := Node3D.new()
	arch_root.name = "BuildingDress"
	add_child(arch_root)

	var stone_mat := StandardMaterial3D.new()
	stone_mat.albedo_color = Color(0.24, 0.245, 0.255, 1.0)
	stone_mat.roughness = 0.90
	var c_alb: Texture2D = _load_tex("res://assets/textures/pbr/facade_limestone_nyc_albedo.png")
	if c_alb == null:
		c_alb = _load_tex("res://assets/textures/pbr/concrete/albedo.jpg")
	if c_alb != null:
		stone_mat.albedo_texture = c_alb
	stone_mat.uv1_triplanar = true
	stone_mat.uv1_world_triplanar = true
	stone_mat.uv1_scale = Vector3(0.24, 0.24, 0.24)

	var roof_tar_mat := StandardMaterial3D.new()
	roof_tar_mat.albedo_color = Color(0.46, 0.47, 0.49, 1.0)
	roof_tar_mat.roughness = 0.90
	roof_tar_mat.metallic = 0.02
	var r_alb: Texture2D = _load_tex("res://assets/textures/pbr/rooftop_tar_albedo.png")
	if r_alb != null:
		roof_tar_mat.albedo_texture = r_alb
	roof_tar_mat.uv1_triplanar = true
	roof_tar_mat.uv1_world_triplanar = true
	roof_tar_mat.uv1_scale = Vector3(0.22, 0.22, 0.22)

	var dark_trim_mat := StandardMaterial3D.new()
	dark_trim_mat.albedo_color = Color(0.15, 0.165, 0.18, 1.0)
	dark_trim_mat.roughness = 0.68
	dark_trim_mat.metallic = 0.28

	var awning_mat := StandardMaterial3D.new()
	awning_mat.albedo_color = Color(0.14, 0.17, 0.16, 1.0)
	awning_mat.roughness = 0.90
	awning_mat.metallic = 0.02

	var shop_glass_mat := StandardMaterial3D.new()
	shop_glass_mat.albedo_color = Color(0.84, 0.88, 0.92, 1.0)
	var interior_atlas: Texture2D = _load_tex("res://assets/textures/custom/office_interior_atlas.png")
	if interior_atlas != null:
		shop_glass_mat.albedo_texture = interior_atlas
	shop_glass_mat.uv1_scale = Vector3(0.5, 0.5, 1.0)
	shop_glass_mat.uv1_offset = Vector3(0.5, 0.0, 0.0)
	shop_glass_mat.roughness = 0.14
	shop_glass_mat.metallic = 0.06
	shop_glass_mat.emission_enabled = false

	var stone_xforms: Array[Transform3D] = []
	var roof_tar_xforms: Array[Transform3D] = []
	var dark_xforms: Array[Transform3D] = []
	var awning_xforms: Array[Transform3D] = []
	var glass_xforms: Array[Transform3D] = []

	var facade_line: float = config.avenue_half_width + config.sidewalk_width
	var p_water_tower: String = "res://assets/remodeled/props/nyc_water_tower.glb"
	var p_hvac: String = "res://assets/remodeled/props/nyc_rooftop_hvac.glb"
	var p_fire_escape: String = "res://assets/remodeled/props/nyc_fire_escape.glb"

	for bi: int in range(bldg_specs.size()):
		var spec: Dictionary = bldg_specs[bi]
		var side: float = float(spec["side"])
		var style_idx: int = int(spec["style"])
		var tiers: Array = spec["tiers"] as Array
		var is_hero_rooftop: bool = bool(spec["is_hero_rooftop"])
		var uses_kit: bool = bool(spec["uses_kit"])
		var street_dir: float = -side
		var use_dark_trim: bool = (style_idx == 3)

		for ti: int in range(tiers.size()):
			var td: Dictionary = tiers[ti]
			var t_pos: Vector3 = td["pos"] as Vector3
			var t_size: Vector3 = td["size"] as Vector3
			var top_y: float = t_pos.y + t_size.y * 0.5

			# Batched parapets, stone coping caps, cornices & Art Deco ground-floor storefronts
			# (modular GLB kits already include sculpted parapets, storefronts, awnings & signs).
			if not uses_kit:
				var ph: float = 0.88 if ti < tiers.size() - 1 else 1.08
				var pt: float = 0.44
				var trim_arr: Array[Transform3D] = dark_xforms if use_dark_trim else stone_xforms
				_append_box_xform(trim_arr, Vector3(t_size.x + 0.14, ph, pt), Vector3(t_pos.x, top_y + ph * 0.5, t_pos.z - t_size.z * 0.5 + pt * 0.5))
				_append_box_xform(trim_arr, Vector3(t_size.x + 0.14, ph, pt), Vector3(t_pos.x, top_y + ph * 0.5, t_pos.z + t_size.z * 0.5 - pt * 0.5))
				_append_box_xform(trim_arr, Vector3(pt, ph, maxf(t_size.z - pt * 2.0, 1.0)), Vector3(t_pos.x + t_size.x * 0.5 - pt * 0.5, top_y + ph * 0.5, t_pos.z))
				_append_box_xform(trim_arr, Vector3(pt, ph, maxf(t_size.z - pt * 2.0, 1.0)), Vector3(t_pos.x - t_size.x * 0.5 + pt * 0.5, top_y + ph * 0.5, t_pos.z))
				# Stone parapet cap coping lip along top edge (crisp architectural rim on rooftops!)
				_append_box_xform(stone_xforms, Vector3(t_size.x + 0.28, 0.16, pt + 0.16), Vector3(t_pos.x, top_y + ph + 0.08, t_pos.z - t_size.z * 0.5 + pt * 0.5))
				_append_box_xform(stone_xforms, Vector3(t_size.x + 0.28, 0.16, pt + 0.16), Vector3(t_pos.x, top_y + ph + 0.08, t_pos.z + t_size.z * 0.5 - pt * 0.5))
				_append_box_xform(stone_xforms, Vector3(pt + 0.16, 0.16, maxf(t_size.z - pt * 1.4, 1.0)), Vector3(t_pos.x + t_size.x * 0.5 - pt * 0.5, top_y + ph + 0.08, t_pos.z))
				_append_box_xform(stone_xforms, Vector3(pt + 0.16, 0.16, maxf(t_size.z - pt * 1.4, 1.0)), Vector3(t_pos.x - t_size.x * 0.5 + pt * 0.5, top_y + ph + 0.08, t_pos.z))

				var c_pad_x: float = 0.06 if (is_hero_rooftop and ti == 0) else 0.48
				_append_box_xform(trim_arr, Vector3(t_size.x + c_pad_x, 0.52, t_size.z + 0.48), Vector3(t_pos.x + (side * c_pad_x * 0.5 if is_hero_rooftop and ti == 0 else 0.0), top_y - 0.18, t_pos.z))

				# Ground-floor dark steel Art Deco storefronts, bronze mullions, reflective display windows & awnings
				if ti == 0:
					var face_x: float = side * facade_line
					var bay_count: int = maxi(int(floorf(t_size.z / 4.2)), 3)
					var bay_span: float = (t_size.z - 1.6) / float(bay_count)
					var z0: float = t_pos.z - (t_size.z - 1.6) * 0.5
					if is_hero_rooftop:
						# Flush-relief (<0.12m) Art Deco bronze lobby pilasters & dark reflective storefront bays
						# so wall-sprint climb lane at x=+17.5 stays 100% smooth and snag-free while killing blank grey wall!
						_append_box_xform(dark_xforms, Vector3(0.14, 0.42, t_size.z + 0.04), Vector3(face_x + street_dir * 0.05, 4.35, t_pos.z))
						_append_box_xform(dark_xforms, Vector3(0.12, 0.32, t_size.z + 0.04), Vector3(face_x + street_dir * 0.04, 0.24, t_pos.z))
						for b_i: int in range(bay_count + 1):
							var pz: float = z0 + float(b_i) * bay_span
							_append_box_xform(dark_xforms, Vector3(0.12, 4.25, 0.28), Vector3(face_x + street_dir * 0.04, 2.15, pz))
						for b_i: int in range(bay_count):
							var mz: float = z0 + (float(b_i) + 0.5) * bay_span
							_append_box_xform(glass_xforms, Vector3(0.05, 3.55, bay_span - 0.36), Vector3(face_x + street_dir * 0.025, 2.25, mz))
							_append_box_xform(dark_xforms, Vector3(0.10, 0.12, bay_span - 0.28), Vector3(face_x + street_dir * 0.04, 3.35, mz))
					else:
						# Full projecting NYC entablature, marquee, dark reflective display glass & sloped shopfront awnings!
						_append_box_xform(dark_xforms, Vector3(0.42, 0.55, t_size.z + 0.24), Vector3(face_x + street_dir * 0.18, 4.45, t_pos.z))
						_append_box_xform(dark_xforms, Vector3(1.55, 0.26, minf(t_size.z * 0.42, 8.8)), Vector3(face_x + street_dir * 0.78, 3.88, t_pos.z))
						for b_i: int in range(bay_count + 1):
							var pz: float = z0 + float(b_i) * bay_span
							_append_box_xform(dark_xforms, Vector3(0.24, 4.35, 0.34), Vector3(face_x + street_dir * 0.08, 2.18, pz))
						for b_i: int in range(bay_count):
							var mz: float = z0 + (float(b_i) + 0.5) * bay_span
							_append_box_xform(glass_xforms, Vector3(0.06, 3.55, bay_span - 0.42), Vector3(face_x + street_dir * 0.03, 2.25, mz))
							# Sloped NYC fabric shopfront awning over outer bays (skip center marquee bay)
							if b_i != int(float(bay_count) * 0.5):
								var tilt_z: float = -24.0 if side < 0.0 else 24.0
								_append_box_xform(awning_xforms, Vector3(1.45, 0.14, bay_span - 0.45), Vector3(face_x + street_dir * 0.68, 3.62, mz), Vector3(0.0, 0.0, tilt_z))

				# Hero Rooftop Architectural Detail (corner Art Deco finials, stairwell penthouse, skylight, HVAC ducts —
				# strictly >= 4.5m clear of _rooftop_spot so Alex stands unobstructed in foreground!)
				if is_hero_rooftop and ti == tiers.size() - 1:
					for cx_s: float in [-1.0, 1.0]:
						for cz_s: float in [-1.0, 1.0]:
							_append_box_xform(
								stone_xforms,
								Vector3(0.86, 1.55, 0.86),
								Vector3(t_pos.x + cx_s * (t_size.x * 0.5 - 0.36), top_y + 0.78, t_pos.z + cz_s * (t_size.z * 0.5 - 0.36))
							)
					# Matte tar parapet flashing trim along inner parapet base
					_append_box_xform(roof_tar_xforms, Vector3(t_size.x - 1.0, 0.14, 0.36), Vector3(t_pos.x, top_y + 0.07, t_pos.z - t_size.z * 0.5 + 0.62))
					_append_box_xform(roof_tar_xforms, Vector3(0.36, 0.14, t_size.z - 1.0), Vector3(t_pos.x - t_size.x * 0.5 + 0.62, top_y + 0.07, t_pos.z))
					# Galvanized steel HVAC duct trunk + exhaust vent along north-east roof strip
					_append_box_xform(dark_xforms, Vector3(7.6, 0.68, 0.92), Vector3(t_pos.x + 1.8, top_y + 0.46, t_pos.z - t_size.z * 0.5 + 1.55))
					_append_box_xform(dark_xforms, Vector3(1.15, 1.05, 1.15), Vector3(t_pos.x - 2.4, top_y + 0.54, t_pos.z - t_size.z * 0.5 + 1.55))
					# Pipe conduits connecting HVAC trunk toward bulkhead
					_append_box_xform(dark_xforms, Vector3(0.12, 0.12, 6.2), Vector3(t_pos.x + 4.8, top_y + 0.14, t_pos.z - 1.2))
					_append_box_xform(dark_xforms, Vector3(0.12, 0.12, 6.2), Vector3(t_pos.x + 5.15, top_y + 0.14, t_pos.z - 1.2))
					# Rooftop framed industrial skylight (central-east, clear of hero spot)
					_append_box_xform(dark_xforms, Vector3(3.4, 0.42, 4.2), Vector3(t_pos.x + 1.2, top_y + 0.21, t_pos.z + 0.4))
					_append_box_xform(glass_xforms, Vector3(3.0, 0.10, 3.8), Vector3(t_pos.x + 1.2, top_y + 0.44, t_pos.z + 0.4))
					# Rooftop stairwell access bulkhead penthouse on far east-south quadrant w/ dark tar apron & roof cap
					_append_box_xform(roof_tar_xforms, Vector3(5.1, 0.16, 4.7), Vector3(t_pos.x + 5.8, top_y + 0.08, t_pos.z + 4.4))
					_append_box_xform(stone_xforms, Vector3(4.6, 3.1, 4.2), Vector3(t_pos.x + 5.8, top_y + 1.55, t_pos.z + 4.4))
					_append_box_xform(roof_tar_xforms, Vector3(4.9, 0.26, 4.5), Vector3(t_pos.x + 5.8, top_y + 3.22, t_pos.z + 4.4))
					_append_box_xform(dark_xforms, Vector3(0.14, 2.2, 1.15), Vector3(t_pos.x + 3.48, top_y + 1.1, t_pos.z + 4.4))
					# Rooftop radio/TV whip antennas on east edge (clear of foreground hero spot)
					_append_box_xform(dark_xforms, Vector3(0.08, 3.8, 0.08), Vector3(t_pos.x + 7.4, top_y + 4.9, t_pos.z + 5.8))
					_append_box_xform(dark_xforms, Vector3(0.07, 3.1, 0.07), Vector3(t_pos.x + 8.6, top_y + 1.6, t_pos.z - 5.6))
				elif ti == tiers.size() - 1:
					# Adjacent visible non-kit roof decks: dark tar parapet flashing, pipe conduits & vent stacks
					_append_box_xform(roof_tar_xforms, Vector3(t_size.x - 1.2, 0.14, 0.42), Vector3(t_pos.x, top_y + 0.07, t_pos.z - t_size.z * 0.5 + 0.65))
					_append_box_xform(roof_tar_xforms, Vector3(t_size.x - 1.2, 0.14, 0.42), Vector3(t_pos.x, top_y + 0.07, t_pos.z + t_size.z * 0.5 - 0.65))
					_append_box_xform(dark_xforms, Vector3(t_size.x * 0.45, 0.16, 0.16), Vector3(t_pos.x - side * t_size.x * 0.12, top_y + 0.16, t_pos.z + 0.4))
					_append_box_xform(dark_xforms, Vector3(0.85, 0.92, 0.85), Vector3(t_pos.x - side * t_size.x * 0.24, top_y + 0.46, t_pos.z - t_size.z * 0.20))
					_append_box_xform(dark_xforms, Vector3(0.08, 3.4, 0.08), Vector3(t_pos.x + side * (t_size.x * 0.36), top_y + 1.7, t_pos.z - t_size.z * 0.32))

			# Remodeled wrought-iron fire escape mounted cleanly onto non-kit brick street facades
			if ti == 0 and style_idx == 0 and not uses_kit and not is_hero_rooftop:
				var fe_yaw: float = 90.0 if side < 0.0 else -90.0
				_spawn_remodeled_glb(
					arch_root,
					p_fire_escape,
					"FireEscape_%d" % bi,
					Vector3(side * facade_line + street_dir * 0.04, 4.6, t_pos.z),
					fe_yaw,
					1.0,
					7.45,
					false,
					115.0
				)

			# Top-tier remodeled NYC wooden water towers & HVAC units.
			if ti == tiers.size() - 1:
				var back_x: float = t_pos.x + side * t_size.x * 0.18
				_spawn_remodeled_glb(
					arch_root,
					p_hvac,
					"RooftopHVAC_%d" % bi,
					Vector3(back_x, top_y, t_pos.z - t_size.z * 0.22),
					90.0 if side < 0.0 else -90.0,
					1.0,
					2.75,
					false,
					115.0
				)
				if style_idx <= 1 or bi % 2 == 0:
					_spawn_remodeled_glb(
						arch_root,
						p_water_tower,
						"WaterTower_%d" % bi,
						Vector3(back_x, top_y, t_pos.z + t_size.z * 0.16),
						0.0,
						1.0,
						8.2,
						true,
						210.0
					)

	# Also batch raised stone sidewalk curbs cleanly broken at z = +/-54m cross-streets into ArchStoneTrimMM!
	var curb_spans: Array[Vector2] = [
		Vector2(-150.0, -(config.cross_street_z + config.cross_road_half_width)),
		Vector2(-(config.cross_street_z - config.cross_road_half_width), (config.cross_street_z - config.cross_road_half_width)),
		Vector2((config.cross_street_z + config.cross_road_half_width), 130.0),
	]
	for sx: float in [-1.0, 1.0]:
		for sp: Vector2 in curb_spans:
			var len_z: float = sp.y - sp.x
			var mid_z: float = (sp.x + sp.y) * 0.5
			_append_box_xform(stone_xforms, Vector3(0.32, 0.14, len_z), Vector3(sx * (config.avenue_half_width + 0.06), 0.07, mid_z))

	_make_box_multimesh(arch_root, "ArchStoneTrimMM", stone_xforms, stone_mat, false, 0.0)
	_make_box_multimesh(arch_root, "ArchRoofTarTrimMM", roof_tar_xforms, roof_tar_mat, false, 0.0)
	_make_box_multimesh(arch_root, "ArchDarkSteelMM", dark_xforms, dark_trim_mat, false, 0.0)
	_make_box_multimesh(arch_root, "ArchAwningFabricMM", awning_xforms, awning_mat, false, 0.0)
	_make_box_multimesh(arch_root, "ArchDarkGlassMM", glass_xforms, shop_glass_mat, false, 0.0)


func _is_in_cross_street(z: float, margin: float) -> bool:
	return absf(absf(z) - config.cross_street_z) < (config.cross_road_half_width + margin)


func _build_street_dressing(rng: RandomNumberGenerator) -> void:
	var street_root := Node3D.new()
	street_root.name = "StreetProps"
	add_child(street_root)

	# 1. Real remodeled branched NYC Street Trees (ZERO SphereMesh lollipop blobs!).
	var p_tree_1: String = "res://assets/remodeled/props/nyc_tree_01.glb"
	var p_tree_2: String = "res://assets/remodeled/props/nyc_tree_02.glb"
	var tree_idx: int = 0
	var z_tree: float = -126.0
	while z_tree <= 118.0:
		if not _is_in_cross_street(z_tree, 6.5):
			for sx: float in [-1.0, 1.0]:
				var tree_path: String = p_tree_1 if (tree_idx % 2 == 0) else p_tree_2
				var h: float = rng.randf_range(5.6, 7.0)
				_spawn_remodeled_glb(
					street_root,
					tree_path,
					"StreetTree_%d" % tree_idx,
					Vector3(sx * 14.3, 0.0, z_tree),
					rng.randf_range(0.0, 360.0),
					1.0,
					h,
					true,
					155.0
				)
				tree_idx += 1
		z_tree += maxf(config.tree_spacing, 20.0)

	# 2. Remodeled NYC street lamps along both curbs (x = +/-12.75m).
	var p_lamp: String = "res://assets/remodeled/props/nyc_street_lamp.glb"
	var lamp_idx: int = 0
	var z_lamp: float = -124.0
	while z_lamp <= 116.0:
		if not _is_in_cross_street(z_lamp, 5.0):
			for sx: float in [-1.0, 1.0]:
				_spawn_remodeled_glb(
					street_root,
					p_lamp,
					"StreetLamp_%d" % lamp_idx,
					Vector3(sx * 12.75, 0.0, z_lamp),
					90.0 if sx < 0.0 else -90.0,
					1.0,
					7.6,
					false,
					140.0
				)
				lamp_idx += 1
		z_lamp += config.lamp_spacing

	# 3. Remodeled NYC wrought-iron sidewalk railings along midtown blocks (matching street_wallrun.jpg).
	var p_railing: String = "res://assets/remodeled/props/nyc_street_railing.glb"
	var rail_idx: int = 0
	for rail_z: float in [-18.0, -14.8, -11.6, 18.0, 21.2, 24.4, -76.0, -72.8]:
		for sx: float in [-1.0, 1.0]:
			_spawn_remodeled_glb(
				street_root,
				p_railing,
				"StreetRailing_%d" % rail_idx,
				Vector3(sx * 12.45, 0.0, rail_z),
				90.0,
				1.0,
				1.24,
				false,
				75.0
			)
			rail_idx += 1

	# 4. Remodeled NYC traffic light gantries at z = +/-54m intersections.
	var p_traffic: String = "res://assets/remodeled/props/nyc_traffic_light.glb"
	var g_idx: int = 0
	for cz: float in [-config.cross_street_z, config.cross_street_z]:
		_spawn_remodeled_glb(
			street_root,
			p_traffic,
			"TrafficGantry_%d" % g_idx,
			Vector3(-12.9, 0.0, cz - config.cross_road_half_width - 0.8),
			0.0,
			1.0,
			6.75,
			false,
			145.0
		)
		g_idx += 1
		_spawn_remodeled_glb(
			street_root,
			p_traffic,
			"TrafficGantry_%d" % g_idx,
			Vector3(12.9, 0.0, cz + config.cross_road_half_width + 0.8),
			180.0,
			1.0,
			6.75,
			false,
			145.0
		)
		g_idx += 1

	# 5. Remodeled NYC fire hydrants & alley dumpsters along sidewalks.
	var p_hyd: String = "res://assets/remodeled/props/nyc_hydrant.glb"
	var p_dump: String = "res://assets/remodeled/props/nyc_dumpster.glb"
	var p_idx: int = 0
	var z_prop: float = -96.0
	while z_prop <= 96.0:
		if not _is_in_cross_street(z_prop, 5.0):
			_spawn_remodeled_glb(street_root, p_hyd, "Hydrant_%d" % p_idx, Vector3(-12.65, 0.0, z_prop), 90.0, 1.0, 0.88, false, 65.0)
			p_idx += 1
		if not _is_in_cross_street(z_prop + 10.0, 5.0):
			_spawn_remodeled_glb(street_root, p_dump, "Dumpster_%d" % p_idx, Vector3(16.1, 0.0, z_prop + 10.0), -90.0, 1.0, 1.50, false, 80.0)
			p_idx += 1
		if not _is_in_cross_street(z_prop + 18.0, 5.0):
			_spawn_remodeled_glb(street_root, p_hyd, "Hydrant_%d" % p_idx, Vector3(12.65, 0.0, z_prop + 18.0), -90.0, 1.0, 0.88, false, 65.0)
			p_idx += 1
		z_prop += 38.0

	# 6. Foreground & Mid-Avenue Street Micro-Detail Dressing (z = -90..+90m, cast_shadow = OFF, 0 colliders).
	#    Keeps driving/sprint lane x = -8..+8m completely clear of 3D obstructions.
	_build_avenue_surface_details(street_root, rng)


func _make_storm_grate_texture() -> ImageTexture:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y: int in range(64):
		for x: int in range(64):
			var border: bool = x < 5 or x >= 59 or y < 5 or y >= 59
			var mid_bar: bool = y >= 30 and y <= 33
			var slot: bool = (not border) and (not mid_bar) and ((x % 8) >= 3 and (x % 8) <= 6)
			if slot:
				img.set_pixel(x, y, Color(0.025, 0.026, 0.028, 1.0))
			else:
				var shade: float = 0.14 if border else 0.17
				img.set_pixel(x, y, Color(shade, shade * 0.98, shade * 0.95, 1.0))
	return ImageTexture.create_from_image(img)


func _make_manhole_texture() -> ImageTexture:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y: int in range(64):
		for x: int in range(64):
			var dx: float = (float(x) + 0.5) / 32.0 - 1.0
			var dy: float = (float(y) + 0.5) / 32.0 - 1.0
			var r: float = sqrt(dx * dx + dy * dy)
			var ring: float = absf(sin(r * 16.0))
			var col: float = 0.12 + 0.04 * ring
			if r > 0.90:
				col = 0.08
			img.set_pixel(x, y, Color(col, col * 0.98, col * 0.96, 1.0))
	return ImageTexture.create_from_image(img)


func _make_tar_patch_texture() -> ImageTexture:
	var img := Image.create(64, 64, false, Image.FORMAT_RGBA8)
	for y: int in range(64):
		for x: int in range(64):
			var dx: float = (float(x) + 0.5) / 32.0 - 1.0
			var dy: float = (float(y) + 0.5) / 32.0 - 1.0
			var ang: float = atan2(dy, dx)
			var wobble: float = 0.86 + 0.10 * sin(ang * 3.0) + 0.06 * cos(ang * 5.0)
			var r: float = sqrt(dx * dx + dy * dy) / wobble
			var a: float = clampf((1.0 - smoothstep(0.62, 0.98, r)) * 0.68, 0.0, 1.0)
			img.set_pixel(x, y, Color(0.055, 0.057, 0.060, a))
	return ImageTexture.create_from_image(img)


func _make_contact_shadow_texture() -> ImageTexture:
	var img := Image.create(128, 128, false, Image.FORMAT_RGBA8)
	for y: int in range(128):
		for x: int in range(128):
			var dx: float = (float(x) + 0.5) / 64.0 - 1.0
			var dy: float = (float(y) + 0.5) / 64.0 - 1.0
			var r: float = sqrt(dx * dx + dy * dy)
			var falloff: float = pow(clampf(1.0 - r, 0.0, 1.0), 1.85)
			img.set_pixel(x, y, Color(0.012, 0.013, 0.015, falloff * 0.80))
	return ImageTexture.create_from_image(img)


func _build_plane_multimesh(
	parent: Node3D,
	node_name: String,
	xforms: Array[Transform3D],
	mat: Material,
	mesh_size: Vector2 = Vector2.ONE
) -> MultiMeshInstance3D:
	if xforms.is_empty():
		return null
	var mm_node := MultiMeshInstance3D.new()
	mm_node.name = node_name
	mm_node.material_override = mat
	mm_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var plane := PlaneMesh.new()
	plane.size = mesh_size
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = plane
	mm.instance_count = xforms.size()
	for i: int in range(xforms.size()):
		mm.set_instance_transform(i, xforms[i])
	mm_node.multimesh = mm
	parent.add_child(mm_node)
	return mm_node


func _build_avenue_surface_details(street_root: Node3D, rng: RandomNumberGenerator) -> void:
	# A. Curb Storm-Drain Grates along both curbs (x = +/-10.6m, z = -88..+88m, y = 0.013)
	var drain_mat := StandardMaterial3D.new()
	drain_mat.albedo_texture = _make_storm_grate_texture()
	drain_mat.roughness = 0.72
	drain_mat.metallic = 0.45
	var drain_xforms: Array[Transform3D] = []
	var z_drain: float = -86.0
	while z_drain <= 86.0:
		if not _is_in_cross_street(z_drain, 3.0):
			for sx: float in [-1.0, 1.0]:
				drain_xforms.append(Transform3D(Basis.IDENTITY, Vector3(sx * 10.6, 0.013, z_drain)))
		z_drain += 18.0
	_build_plane_multimesh(street_root, "StreetStormDrainsMM", drain_xforms, drain_mat, Vector2(0.76, 1.42))

	# B. Cast-Iron Utility Manhole Covers in driving lanes (z = -84..+84m, flush y = 0.008)
	var manhole_mat := StandardMaterial3D.new()
	manhole_mat.albedo_texture = _make_manhole_texture()
	manhole_mat.roughness = 0.68
	manhole_mat.metallic = 0.52
	var manhole_xforms: Array[Transform3D] = []
	var lane_xs: Array[float] = [-4.2, 3.8, -2.6, 4.4]
	var mh_idx: int = 0
	var z_mh: float = -82.0
	while z_mh <= 82.0:
		if not _is_in_cross_street(z_mh, 2.5):
			var mx: float = lane_xs[mh_idx % lane_xs.size()]
			manhole_xforms.append(Transform3D(Basis.IDENTITY, Vector3(mx, 0.008, z_mh)))
			mh_idx += 1
		z_mh += 16.0
	if not manhole_xforms.is_empty():
		var mh_node := MultiMeshInstance3D.new()
		mh_node.name = "StreetManholesMM"
		mh_node.material_override = manhole_mat
		mh_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var cyl := CylinderMesh.new()
		cyl.top_radius = 0.44
		cyl.bottom_radius = 0.46
		cyl.height = 0.012
		cyl.radial_segments = 16
		var mh_mm := MultiMesh.new()
		mh_mm.transform_format = MultiMesh.TRANSFORM_3D
		mh_mm.mesh = cyl
		mh_mm.instance_count = manhole_xforms.size()
		for i: int in range(manhole_xforms.size()):
			mh_mm.set_instance_transform(i, manhole_xforms[i])
		mh_node.multimesh = mh_mm
		street_root.add_child(mh_node)

	# C. Weathered Crosswalks & Stop Bars (z = +/-54m intersection approaches + mid-block weathered markings)
	var paint_mat := StandardMaterial3D.new()
	paint_mat.albedo_color = Color(0.56, 0.55, 0.51, 0.72)
	paint_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	paint_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	paint_mat.roughness = 0.92
	paint_mat.metallic = 0.0
	var mark_xforms: Array[Transform3D] = []
	for cw_z: float in [-64.2, -43.8, -19.5, 22.0, 43.8, 64.2]:
		var is_midblock: bool = absf(cw_z) < 30.0
		var stripe_step: float = 1.65 if not is_midblock else 2.2
		var x_stripe: float = -8.8
		while x_stripe <= 8.81:
			_append_box_xform(mark_xforms, Vector3(0.58, 0.008, 2.35), Vector3(x_stripe, 0.009, cw_z))
			x_stripe += stripe_step
		# Stop bar slightly back from crosswalk
		var bar_offset: float = 2.4 if cw_z > 0.0 else -2.4
		if absf(absf(cw_z) - 43.8) < 1.0:
			bar_offset = 2.4 if cw_z < 0.0 else -2.4
		_append_box_xform(mark_xforms, Vector3(9.8, 0.008, 0.42), Vector3(-5.2 if cw_z > 0.0 else 5.2, 0.009, cw_z + bar_offset))
	_make_box_multimesh(street_root, "StreetRoadMarkingsMM", mark_xforms, paint_mat, false, 0.0)

	# D. Weathered Asphalt Repair Tar Patches across foreground/mid-avenue (z = -88..+88m)
	var tar_mat := StandardMaterial3D.new()
	tar_mat.albedo_texture = _make_tar_patch_texture()
	tar_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	tar_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	tar_mat.roughness = 0.78
	var tar_xforms: Array[Transform3D] = []
	for _pi: int in range(26):
		var pz: float = rng.randf_range(-88.0, 88.0)
		var px: float = rng.randf_range(-8.4, 8.4)
		var pw: float = rng.randf_range(1.4, 3.2)
		var pd: float = rng.randf_range(1.8, 4.0)
		var pyaw: float = rng.randf_range(-0.35, 0.35)
		var b: Basis = Basis(Vector3.UP, pyaw).scaled_local(Vector3(pw, 1.0, pd))
		tar_xforms.append(Transform3D(b, Vector3(px, 0.011, pz)))
	_build_plane_multimesh(street_root, "StreetTarPatchesMM", tar_xforms, tar_mat, Vector2.ONE)

	# E. Sidewalk/Curb Newspaper Boxes & Utility Clutter (strictly |x| >= 13.0m, driving lane x = -8..+8m clear,
	#    and skipping east wall-sprint approach z in [-8, +4])
	var news_mat := StandardMaterial3D.new()
	news_mat.albedo_color = Color(0.16, 0.22, 0.28, 1.0)
	news_mat.roughness = 0.62
	news_mat.metallic = 0.30
	var box_xforms: Array[Transform3D] = []
	for nz: float in [-74.0, -34.0, -14.0, 8.0, 34.0, 70.0]:
		for sx: float in [-1.0, 1.0]:
			if sx > 0.0 and nz > -9.0 and nz < 5.0:
				continue
			_append_box_xform(box_xforms, Vector3(0.46, 0.96, 0.44), Vector3(sx * 13.25, 0.48, nz))
			_append_box_xform(box_xforms, Vector3(0.46, 0.96, 0.44), Vector3(sx * 13.25, 0.48, nz + 0.56))
	_make_box_multimesh(street_root, "StreetCurbNewsboxesMM", box_xforms, news_mat, false, 95.0)


func _build_zone_dressing(bldg_specs: Array[Dictionary]) -> void:
	var zone_root := Node3D.new()
	zone_root.name = "ZoneDressing"
	add_child(zone_root)

	var facade_line: float = config.avenue_half_width + config.sidewalk_width
	var p_wall_growth: String = "res://assets/remodeled/props/hive_wall_growth.glb"
	var p_ground_patch: String = "res://assets/remodeled/props/biomass_ground_patch.glb"
	var p_barricade: String = "res://assets/remodeled/props/checkpoint_barricade.glb"
	var p_sandbags: String = "res://assets/remodeled/props/checkpoint_sandbags.glb"
	var p_wrecked_car: String = "res://assets/remodeled/props/wrecked_car.glb"
	var p_debris: String = "res://assets/remodeled/props/nyc_street_debris.glb"

	# 1. Red Zone (north, z < -54m): One massive flush-hugging grounded 11.4m arterial web-sheet per
	# Red Zone building face (matching docs/references/street_wallrun.jpg — zero overhanging corner bushes!).
	var growth_idx: int = 0
	for spec: Dictionary in bldg_specs:
		var zc: float = float(spec["z"])
		if zc >= -54.0:
			continue
		var side: float = float(spec["side"])
		var uses_kit: bool = bool(spec["uses_kit"])
		# Remodeled 20m kits fit awnings inside 22m lot so outer masonry sits ~0.96m inward of facade_line.
		var wall_x: float = side * (facade_line + 0.96) if uses_kit else side * (facade_line - 0.02)
		var yaw: float = 90.0 if side < 0.0 else -90.0
		_spawn_remodeled_glb(
			zone_root,
			p_wall_growth,
			"RedZoneWallGrowth_%d" % growth_idx,
			Vector3(wall_x, 0.0, zc),
			yaw,
			1.0,
			11.4,
			false,
			185.0
		)
		growth_idx += 1

	# Flat jagged arterial street-creep webs snaking out from Red Zone building bases across tarmac
	var patch_positions: Array[Vector3] = [
		Vector3(-13.2, 0.01, -74.0),
		Vector3(12.6, 0.01, -84.0),
		Vector3(-11.4, 0.01, -94.0),
		Vector3(11.8, 0.01, -104.0),
		Vector3(-12.2, 0.01, -116.0),
		Vector3(10.8, 0.01, -126.0),
	]
	for pi: int in range(patch_positions.size()):
		_spawn_remodeled_glb(zone_root, p_ground_patch, "RedZoneGroundBiomass_%d" % pi, patch_positions[pi], float(pi) * 64.0, 1.0, 0.44, false, 155.0)

	# 2. Charred Wrecked / Abandoned NYC Car Hulks in Yellow Quarantine & Red Zone
	# (Exact world coords synced with vfx-lighting burning_wreck_smoke.tscn columns!)
	var wreck_specs: Array[Dictionary] = [
		{"pos": Vector3(-9.4, 0.0, -58.0), "yaw": 32.0},
		{"pos": Vector3(9.8, 0.0, -66.0), "yaw": -142.0},
		{"pos": Vector3(9.4, 0.0, -96.0), "yaw": -155.0},
		{"pos": Vector3(-10.2, 0.0, -120.0), "yaw": 46.0},
		{"pos": Vector3(8.8, 0.0, -118.0), "yaw": -118.0},
	]
	for wi: int in range(wreck_specs.size()):
		var w_pos: Vector3 = wreck_specs[wi]["pos"] as Vector3
		var w_yaw: float = float(wreck_specs[wi]["yaw"])
		_spawn_remodeled_glb(
			zone_root,
			p_wrecked_car,
			"WreckedCar_%d" % wi,
			w_pos,
			w_yaw,
			1.0,
			1.44,
			true,
			185.0
		)
		_static_vehicle_shadows.append({"pos": w_pos, "yaw": w_yaw, "size": Vector2(2.45, 4.75)})

	# 3. Gritty Street-Level Concrete Rubble, Rebar & Overturned Trash Chaos along gutters/sidewalks
	var debris_specs: Array[Dictionary] = [
		{"pos": Vector3(-12.9, 0.0, -49.5), "yaw": 24.0, "h": 0.92},
		{"pos": Vector3(13.1, 0.0, -62.0), "yaw": -65.0, "h": 0.88},
		{"pos": Vector3(-13.4, 0.0, -82.0), "yaw": 112.0, "h": 0.96},
		{"pos": Vector3(12.8, 0.0, -91.5), "yaw": -28.0, "h": 0.90},
		{"pos": Vector3(-12.6, 0.0, -104.0), "yaw": 48.0, "h": 0.95},
		{"pos": Vector3(13.2, 0.0, -113.0), "yaw": -135.0, "h": 0.88},
		{"pos": Vector3(-13.6, 0.0, -22.0), "yaw": 15.0, "h": 0.82},
		{"pos": Vector3(13.4, 0.0, 18.5), "yaw": -80.0, "h": 0.80},
	]
	for di: int in range(debris_specs.size()):
		_spawn_remodeled_glb(
			zone_root,
			p_debris,
			"StreetDebris_%d" % di,
			debris_specs[di]["pos"] as Vector3,
			float(debris_specs[di]["yaw"]),
			1.0,
			float(debris_specs[di]["h"]),
			false,
			95.0
		)

	# 4. Yellow Quarantine Checkpoint Perimeter (leaving central x in [-6, +6] sprint lane open!).
	var bar_specs: Array[Dictionary] = [
		{"pos": Vector3(-10.2, 0.0, -44.0), "yaw": 12.0},
		{"pos": Vector3(-7.4, 0.0, -45.2), "yaw": 5.0},
		{"pos": Vector3(10.2, 0.0, -35.0), "yaw": -10.0},
		{"pos": Vector3(-10.2, 0.0, 42.0), "yaw": -8.0},
		{"pos": Vector3(10.2, 0.0, 42.0), "yaw": 8.0},
	]
	for bi: int in range(bar_specs.size()):
		_spawn_remodeled_glb(
			zone_root,
			p_barricade,
			"CheckpointBarricade_%d" % bi,
			bar_specs[bi]["pos"] as Vector3,
			float(bar_specs[bi]["yaw"]),
			1.0,
			1.58
		)

	var sb_specs: Array[Dictionary] = [
		{"pos": Vector3(-13.8, 0.0, -41.0), "yaw": 15.0},
		{"pos": Vector3(13.8, 0.0, -37.0), "yaw": -15.0},
	]
	for si: int in range(sb_specs.size()):
		_spawn_remodeled_glb(
			zone_root,
			p_sandbags,
			"CheckpointSandbags_%d" % si,
			sb_specs[si]["pos"] as Vector3,
			float(sb_specs[si]["yaw"]),
			1.0,
			1.08,
			false,
			85.0
		)


func _build_curbside_vehicles() -> void:
	var cabs_root := Node3D.new()
	cabs_root.name = "YellowCabs"
	add_child(cabs_root)

	# 8 remodeled NYC curbside vehicles strictly on outer curb lanes x = +/-9.6m (never blocking center lane!).
	var slots: Array[Dictionary] = [
		{"pos": Vector3(-9.6, 0.0, -6.0), "yaw": 0.0, "glb": "res://assets/remodeled/vehicles/nyc_taxi.glb", "h": 1.65},
		{"pos": Vector3(9.6, 0.0, -16.0), "yaw": 180.0, "glb": "res://assets/remodeled/vehicles/nyc_taxi.glb", "h": 1.65},
		{"pos": Vector3(-9.6, 0.0, -28.0), "yaw": 0.0, "glb": "res://assets/remodeled/vehicles/nypd_cruiser.glb", "h": 1.62},
		{"pos": Vector3(9.6, 0.0, 26.0), "yaw": 180.0, "glb": "res://assets/remodeled/vehicles/nyc_taxi.glb", "h": 1.65},
		{"pos": Vector3(-9.6, 0.0, 32.0), "yaw": 0.0, "glb": "res://assets/remodeled/vehicles/nyc_suv.glb", "h": 1.85},
		{"pos": Vector3(9.6, 0.0, 72.0), "yaw": 180.0, "glb": "res://assets/remodeled/vehicles/nyc_van.glb", "h": 2.22},
		{"pos": Vector3(-9.6, 0.0, -78.0), "yaw": 14.0, "glb": "res://assets/remodeled/vehicles/nyc_taxi.glb", "h": 1.65},
		{"pos": Vector3(9.6, 0.0, -86.0), "yaw": 168.0, "glb": "res://assets/remodeled/vehicles/nyc_sedan.glb", "h": 1.45},
	]

	var count: int = mini(config.taxi_count, slots.size())
	for i: int in range(count):
		var slot: Dictionary = slots[i]
		var s_pos: Vector3 = slot["pos"] as Vector3
		var s_yaw: float = float(slot["yaw"])
		var s_glb: String = str(slot["glb"])
		var inst: Node3D = _spawn_remodeled_glb(
			cabs_root,
			s_glb,
			"YellowCab_%d" % i,
			s_pos,
			s_yaw,
			1.0,
			float(slot["h"])
		)
		if inst == null:
			var fallback: Node3D = DropinAssetLoader.load_taxi_instance(1.65)
			if fallback != null:
				fallback.name = "YellowCab_%d" % i
				fallback.position = s_pos
				fallback.rotation.y = deg_to_rad(s_yaw)
				cabs_root.add_child(fallback)
		var footprint: Vector2 = Vector2(2.55, 5.45) if (s_glb.contains("_van") or s_glb.contains("_suv")) else Vector2(2.30, 4.90)
		_static_vehicle_shadows.append({"pos": s_pos, "yaw": s_yaw, "size": footprint})


func _build_static_vehicle_contact_shadows() -> void:
	if _static_vehicle_shadows.is_empty():
		return
	var shadow_mat := StandardMaterial3D.new()
	shadow_mat.albedo_texture = _make_contact_shadow_texture()
	shadow_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	shadow_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	shadow_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	shadow_mat.cull_mode = BaseMaterial3D.CULL_BACK

	var xforms: Array[Transform3D] = []
	for item: Dictionary in _static_vehicle_shadows:
		var pos: Vector3 = item["pos"] as Vector3
		var yaw: float = float(item["yaw"])
		var sz: Vector2 = item["size"] as Vector2
		var b: Basis = Basis(Vector3.UP, deg_to_rad(yaw)).scaled_local(Vector3(sz.x, 1.0, sz.y))
		xforms.append(Transform3D(b, Vector3(pos.x, 0.015, pos.z)))

	_build_plane_multimesh(self, "VehicleContactShadows", xforms, shadow_mat, Vector2.ONE)


func _build_horizon_closure(rng: RandomNumberGenerator) -> void:
	var horizon_root := Node3D.new()
	horizon_root.name = "HorizonClosure"
	add_child(horizon_root)

	# 1. Vast 1800m x 1800m dark misty Manhattan urban basin / East River floor below playable y=0 plane
	# so the camera NEVER sees a floating road ending into empty sky void!
	var basin_mat := StandardMaterial3D.new()
	basin_mat.albedo_color = Color(0.14, 0.15, 0.16, 1.0)
	basin_mat.roughness = 0.88
	basin_mat.metallic = 0.08
	var a_alb: Texture2D = _load_tex("res://assets/textures/pbr/asphalt_nyc_albedo.png")
	if a_alb != null:
		basin_mat.albedo_texture = a_alb
		basin_mat.uv1_triplanar = true
		basin_mat.uv1_scale = Vector3(0.06, 0.06, 0.06)
	var basin_mi: MeshInstance3D = _add_box_visual(horizon_root, "HorizonGroundBasin", Vector3(1800.0, 0.2, 1800.0), Vector3(0.0, -0.35, 0.0), basin_mat)
	basin_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 2. Continuous Avenue & Cross-Street Asphalt Horizon Extensions (beyond 400m FloorMesh bounds)
	var road_ext_mat := StandardMaterial3D.new()
	road_ext_mat.albedo_color = Color(0.20, 0.205, 0.215, 1.0)
	road_ext_mat.roughness = 0.84
	if a_alb != null:
		road_ext_mat.albedo_texture = a_alb
		road_ext_mat.uv1_triplanar = true
		road_ext_mat.uv1_scale = Vector3(0.14, 0.14, 0.14)

	var ext_strips: Array[Dictionary] = [
		{"name": "AvenueExt_North", "size": Vector3(26.0, 0.12, 240.0), "pos": Vector3(0.0, -0.07, -315.0)},
		{"name": "AvenueExt_South", "size": Vector3(26.0, 0.12, 220.0), "pos": Vector3(0.0, -0.07, 305.0)},
		{"name": "CrossExt_NW", "size": Vector3(200.0, 0.12, 20.0), "pos": Vector3(-295.0, -0.07, -config.cross_street_z)},
		{"name": "CrossExt_NE", "size": Vector3(200.0, 0.12, 20.0), "pos": Vector3(295.0, -0.07, -config.cross_street_z)},
		{"name": "CrossExt_SW", "size": Vector3(200.0, 0.12, 20.0), "pos": Vector3(-295.0, -0.07, config.cross_street_z)},
		{"name": "CrossExt_SE", "size": Vector3(200.0, 0.12, 20.0), "pos": Vector3(295.0, -0.07, config.cross_street_z)},
	]
	for st: Dictionary in ext_strips:
		var mi: MeshInstance3D = _add_box_visual(horizon_root, str(st["name"]), st["size"] as Vector3, st["pos"] as Vector3, road_ext_mat)
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	# 3. Remodeled Riveted Steel-Truss Elevated NYC Highway Viaduct framing both far avenue ends
	# (Replaces plain BoxMesh overpass with nyc_elevated_viaduct.glb — I-beams, Warren trusses, portal piers & lamps!)
	var p_viaduct: String = "res://assets/remodeled/props/nyc_elevated_viaduct.glb"
	_spawn_remodeled_glb(horizon_root, p_viaduct, "ElevatedViaduct_North", Vector3(0.0, 0.0, -176.0), 0.0, 1.0, 19.2, false, 0.0)
	_spawn_remodeled_glb(horizon_root, p_viaduct, "ElevatedViaduct_South", Vector3(0.0, 0.0, 166.0), 180.0, 1.0, 19.2, false, 0.0)

	# 4. Mid-Ground Continuity Manhattan Building Blocks (visual-only, zero colliders):
	# - 6 close avenue-continuation GLB hero blocks (lightweight Art Deco / Industrial kits, capped visibility)
	# - 20 lateral/far second-row Manhattan backing towers batched into ONE single FACADE_SHADER MultiMesh (1 draw call!)
	var close_mid_blocks: Array[Dictionary] = [
		{"pos": Vector3(-31.0, 0.0, -162.0), "yaw": 90.0, "style": 1, "h": 54.0},
		{"pos": Vector3(31.0, 0.0, -162.0),  "yaw": -90.0, "style": 3, "h": 34.0},
		{"pos": Vector3(-33.0, 0.0, -198.0), "yaw": 90.0, "style": 3, "h": 38.0},
		{"pos": Vector3(33.0, 0.0, -198.0),  "yaw": -90.0, "style": 1, "h": 64.0},
		{"pos": Vector3(-31.0, 0.0, 148.0),  "yaw": 90.0, "style": 1, "h": 52.0},
		{"pos": Vector3(31.0, 0.0, 148.0),   "yaw": -90.0, "style": 3, "h": 36.0},
	]
	for mi_i: int in range(close_mid_blocks.size()):
		var mb: Dictionary = close_mid_blocks[mi_i]
		var kit_p: String = str(BUILDING_KIT_BY_STYLE.get(int(mb["style"]), BUILDING_KIT_BY_STYLE[1]))
		_spawn_remodeled_glb(
			horizon_root,
			kit_p,
			"MidgroundBlock_%d" % mi_i,
			mb["pos"] as Vector3,
			float(mb["yaw"]),
			1.0,
			float(mb["h"]) + rng.randf_range(-2.0, 4.0),
			false,
			340.0
		)

	var brick_alb: Texture2D = _load_tex("res://assets/textures/pbr/facade_brick_nyc_albedo.png")
	var brick_nrm: Texture2D = _load_tex("res://assets/textures/pbr/facade_brick_nyc_normal.png")
	var brick_rgh: Texture2D = _load_tex("res://assets/textures/pbr/facade_brick_nyc_roughness.png")
	var conc_alb: Texture2D = _load_tex("res://assets/textures/pbr/facade_limestone_nyc_albedo.png")
	var conc_nrm: Texture2D = _load_tex("res://assets/textures/pbr/facade_limestone_nyc_normal.png")
	var conc_rgh: Texture2D = _load_tex("res://assets/textures/pbr/facade_limestone_nyc_roughness.png")
	var roof_alb: Texture2D = _load_tex("res://assets/textures/pbr/rooftop_tar_albedo.png")
	var roof_nrm: Texture2D = _load_tex("res://assets/textures/pbr/rooftop_tar_normal.png")
	var roof_rgh: Texture2D = _load_tex("res://assets/textures/pbr/rooftop_tar_roughness.png")
	var atlas: Texture2D = _load_tex("res://assets/textures/custom/office_interior_atlas.png")
	var mid_facade_mat: ShaderMaterial = _make_facade_material(
		2, 41.3, -40.0,
		brick_alb, brick_nrm, brick_rgh,
		conc_alb, conc_nrm, conc_rgh,
		roof_alb, roof_nrm, roof_rgh,
		atlas
	)

	var back_xforms: Array[Transform3D] = []
	var back_blocks: Array[Dictionary] = [
		# Far avenue continuation beyond close GLB blocks
		{"pos": Vector3(-32.0, 0.0, -234.0), "size": Vector3(24.0, 56.0, 24.0)},
		{"pos": Vector3(32.0, 0.0, -234.0),  "size": Vector3(26.0, 72.0, 24.0)},
		{"pos": Vector3(-33.0, 0.0, 190.0),  "size": Vector3(24.0, 44.0, 24.0)},
		{"pos": Vector3(33.0, 0.0, 190.0),   "size": Vector3(24.0, 52.0, 24.0)},
		# Second-row lateral city blocks backing the playable corridor (1 draw call for all 20!)
		{"pos": Vector3(-68.0, 0.0, -150.0), "size": Vector3(26.0, 62.0, 26.0)},
		{"pos": Vector3(-68.0, 0.0, -116.0), "size": Vector3(26.0, 70.0, 26.0)},
		{"pos": Vector3(-68.0, 0.0, -82.0),  "size": Vector3(24.0, 48.0, 24.0)},
		{"pos": Vector3(-68.0, 0.0, -24.0),  "size": Vector3(26.0, 42.0, 26.0)},
		{"pos": Vector3(-68.0, 0.0, 18.0),   "size": Vector3(24.0, 54.0, 24.0)},
		{"pos": Vector3(-68.0, 0.0, 84.0),   "size": Vector3(26.0, 62.0, 26.0)},
		{"pos": Vector3(-68.0, 0.0, 124.0),  "size": Vector3(26.0, 50.0, 26.0)},
		{"pos": Vector3(68.0, 0.0, -150.0),  "size": Vector3(26.0, 58.0, 26.0)},
		{"pos": Vector3(68.0, 0.0, -116.0),  "size": Vector3(26.0, 52.0, 26.0)},
		{"pos": Vector3(68.0, 0.0, -82.0),   "size": Vector3(26.0, 74.0, 26.0)},
		{"pos": Vector3(68.0, 0.0, -24.0),   "size": Vector3(24.0, 44.0, 24.0)},
		{"pos": Vector3(68.0, 0.0, 18.0),    "size": Vector3(26.0, 48.0, 26.0)},
		{"pos": Vector3(68.0, 0.0, 84.0),    "size": Vector3(26.0, 56.0, 26.0)},
		{"pos": Vector3(68.0, 0.0, 124.0),   "size": Vector3(24.0, 46.0, 24.0)},
		{"pos": Vector3(-108.0, 0.0, -96.0), "size": Vector3(28.0, 68.0, 28.0)},
		{"pos": Vector3(108.0, 0.0, -96.0),  "size": Vector3(28.0, 76.0, 28.0)},
	]
	for bb: Dictionary in back_blocks:
		var b_pos: Vector3 = bb["pos"] as Vector3
		var b_sz: Vector3 = bb["size"] as Vector3
		_append_box_xform(back_xforms, b_sz, Vector3(b_pos.x, b_sz.y * 0.5, b_pos.z))
	_make_box_multimesh(horizon_root, "MidgroundBackBlocksMM", back_xforms, mid_facade_mat, false, 0.0)

	# 5. Iconic Gothic-Arched Manhattan Suspension Bridge soaring across the northwest river skyline
	# Framed directly in rooftop & glide sightlines (tower peaks at y~130m), cleanly clear of default road center!
	var p_bridge: String = "res://assets/remodeled/props/manhattan_bridge_silhouette.glb"
	_spawn_remodeled_glb(
		horizon_root,
		p_bridge,
		"ManhattanBridgeLandmark",
		Vector3(-195.0, 4.0, -315.0),
		-22.0,
		1.0,
		126.0,
		false,
		0.0
	)


func _build_distant_skyline() -> void:
	if _skyline_shader == null:
		_skyline_shader = _load_shader(SKYLINE_SHADER_PATH)
	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = _skyline_shader
	_shader_materials.append(sky_mat)
	# Rich moody overcast Manhattan silhouettes with strong tonal variety (zero featureless grey slabs!)
	sky_mat.set_shader_parameter("base_cool_dark", Color(0.14, 0.17, 0.21))
	sky_mat.set_shader_parameter("base_cool_light", Color(0.38, 0.42, 0.48))
	sky_mat.set_shader_parameter("horizon_mist", Color(0.50, 0.52, 0.52))
	sky_mat.set_shader_parameter("mist_start", 195.0)
	sky_mat.set_shader_parameter("mist_end", 580.0)

	var mm_node := MultiMeshInstance3D.new()
	mm_node.name = "DistantSkyline"
	mm_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mm_node.material_override = sky_mat
	add_child(mm_node)

	var box := BoxMesh.new()
	box.size = Vector3(1.0, 1.0, 1.0)

	# Dense 360-degree 3-ring Manhattan skyscraper forest + stepped Art Deco crowns merged into ONE MultiMesh!
	var base_count: int = maxi(config.skyline_count, 0)
	var all_xforms: Array[Transform3D] = []
	var all_seeds: Array[float] = []

	var rng := RandomNumberGenerator.new()
	rng.seed = config.seed + 77

	for i: int in range(base_count):
		var ring_band: int = i % 3
		var ring_t: float = float(i) / float(maxi(base_count, 1))
		var base_angle: float = ring_t * TAU + rng.randf_range(-0.025, 0.025)
		var radius: float = 210.0
		if ring_band == 0:
			radius = rng.randf_range(178.0, 245.0)
		elif ring_band == 1:
			radius = rng.randf_range(245.0, 380.0)
		else:
			radius = rng.randf_range(380.0, 580.0)

		var cx: float = cos(base_angle) * radius
		var cz: float = sin(base_angle) * radius
		# Keep playable avenue corridor & immediate sides clear (no giant looming grey slab beside rooftop!)
		if absf(cx) < 52.0 and cz > -255.0 and cz < 215.0:
			radius = rng.randf_range(268.0, 460.0)
			cx = cos(base_angle) * radius
			cz = sin(base_angle) * radius
		if absf(cz) < 120.0 and absf(cx) < 165.0:
			radius = maxf(radius, 185.0)
			cx = cos(base_angle) * radius
			cz = sin(base_angle) * radius
		# Keep northwest Manhattan Bridge sightline corridor crisp so both Gothic towers & cables read cleanly!
		if cx > -310.0 and cx < -60.0 and cz > -365.0 and cz < -185.0:
			cz -= 135.0

		var w: float = rng.randf_range(18.0, 34.0)
		var d: float = rng.randf_range(18.0, 34.0)
		var h: float = rng.randf_range(config.skyline_min_height * 1.15, config.skyline_max_height * 1.32)
		if ring_band == 1:
			h *= rng.randf_range(1.08, 1.42)
		elif ring_band == 2:
			h *= rng.randf_range(1.15, 1.52)
		var pos := Vector3(cx, h * 0.5 - 1.0, cz)
		var yaw: float = rng.randf_range(-0.18, 0.18)
		var basis: Basis = Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled_local(Vector3(w, h, d))
		var seed_v: float = rng.randf() * 100.0
		all_xforms.append(Transform3D(basis, pos))
		all_seeds.append(seed_v)

		# Add stepped Art Deco setback crown shaft on ~65% of skyscrapers inside the SAME MultiMesh (0 extra draw calls!)
		if i % 3 != 0:
			var cw: float = w * rng.randf_range(0.50, 0.68)
			var cd: float = d * rng.randf_range(0.50, 0.68)
			var ch: float = h * rng.randf_range(0.22, 0.40)
			var cpos := Vector3(cx, h - 1.0 + ch * 0.5, cz)
			var cbasis: Basis = Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled_local(Vector3(cw, ch, cd))
			all_xforms.append(Transform3D(cbasis, cpos))
			all_seeds.append(seed_v + 1.3)

	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = box
	mm.instance_count = all_xforms.size()
	for idx: int in range(all_xforms.size()):
		mm.set_instance_transform(idx, all_xforms[idx])
		mm.set_instance_custom_data(idx, Color(all_seeds[idx], 0.0, 0.0, 1.0))
	mm_node.multimesh = mm
