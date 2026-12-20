class_name ManhattanCityBuilder
extends Node3D

## Builds Slice 1.6 daylight 400m x 400m Manhattan avenue:
## - Dry weathered daylight asphalt & concrete sidewalks on Floor/FloorMesh
## - 16 three-tier setback NYC buildings under $Buildings (BoxShape3D physics, zero extra colliders)
## - All architectural & street dressing strictly under $EnvironmentDress (ZERO colliders!):
##   storefront awnings, wrought-iron fire escapes, cornices, parapets, wooden water towers,
##   rooftop bulkheads/HVAC, street trees, traffic gantries, daytime lamps, hydrants/cans/bollards,
##   8 parked NYC Yellow Cabs (outer lanes x = +/-9.6m only), and 88-tower distant skyline rings.

const ASPHALT_SHADER: Shader = preload("res://shaders/manhattan_day_asphalt.gdshader")
const FACADE_SHADER: Shader = preload("res://shaders/manhattan_day_facade.gdshader")
const SKYLINE_SHADER: Shader = preload("res://shaders/manhattan_day_skyline.gdshader")

@export var config: ManhattanCityConfig = preload("res://resources/manhattan_city_config.tres")

var _is_built: bool = false
var _rooftop_spot: Vector3 = Vector3(26.0, 44.0, -2.0)
var _rooftop_look_target: Vector3 = Vector3(-4.0, 12.0, -90.0)
var _wall_sprint_face_pos: Vector3 = Vector3(17.5, 0.0, -2.0)
var _wall_sprint_normal: Vector3 = Vector3(-1.0, 0.0, 0.0)


func build_all(floor_mesh: MeshInstance3D, buildings_root: Node3D, _player_node: Node3D = null) -> void:
	if _is_built:
		return
	_is_built = true
	if config == null:
		config = ManhattanCityConfig.new()

	var rng := RandomNumberGenerator.new()
	rng.seed = config.seed

	_apply_asphalt_material(floor_mesh)
	var bldg_specs: Array[Dictionary] = _build_manhattan_buildings(buildings_root, rng)
	_build_architectural_dressing(bldg_specs)
	_build_street_dressing(rng)
	_build_yellow_cabs(rng)
	_build_distant_skyline()


func get_rooftop_capture_spot() -> Vector3:
	return _rooftop_spot


func get_rooftop_look_target() -> Vector3:
	return _rooftop_look_target


func get_wall_sprint_spawn() -> Vector3:
	return _wall_sprint_face_pos + _wall_sprint_normal * 4.0 + Vector3(0.0, 0.05, 0.0)


func get_wall_sprint_normal() -> Vector3:
	return _wall_sprint_normal


func _load_tex(res_path: String) -> Texture2D:
	if not ResourceLoader.exists(res_path):
		return null
	return load(res_path) as Texture2D


func _strip_colliders(node: Node) -> void:
	var to_remove: Array[Node] = []
	for child in node.get_children():
		if child is CollisionShape3D:
			to_remove.append(child)
		elif child is CollisionObject3D:
			_strip_colliders(child)
			var preserved: Array[Node] = child.get_children()
			for grand in preserved:
				child.remove_child(grand)
				node.add_child(grand)
				if child is Node3D and grand is Node3D:
					var c3 := child as Node3D
					var g3 := grand as Node3D
					g3.transform = c3.transform * g3.transform
			to_remove.append(child)
		else:
			_strip_colliders(child)
	for n in to_remove:
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.queue_free()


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


func _add_cyl_visual(parent: Node3D, node_name: String, top_r: float, bot_r: float, h: float, segs: int, pos: Vector3, mat: Material, rot_deg: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var cm := CylinderMesh.new()
	cm.top_radius = top_r
	cm.bottom_radius = bot_r
	cm.height = h
	cm.radial_segments = segs
	mi.mesh = cm
	mi.material_override = mat
	mi.position = pos
	if rot_deg != Vector3.ZERO:
		mi.rotation_degrees = rot_deg
	parent.add_child(mi)
	return mi


func _compute_mesh_aabb(root_node: Node3D) -> AABB:
	var has_bounds := false
	var combined := AABB()
	var stack: Array[Dictionary] = [{"node": root_node, "xform": Transform3D.IDENTITY}]
	while not stack.is_empty():
		var item: Dictionary = stack.pop_back()
		var n: Node = item["node"]
		var xform: Transform3D = item["xform"]
		if n is MeshInstance3D:
			var mi := n as MeshInstance3D
			if mi.mesh != null:
				var local_aabb := mi.mesh.get_aabb()
				for corner_i in range(8):
					var p := xform * local_aabb.get_endpoint(corner_i)
					if not has_bounds:
						combined = AABB(p, Vector3.ZERO)
						has_bounds = true
					else:
						combined = combined.expand(p)
		for child in n.get_children():
			if child is Node3D:
				stack.append({"node": child, "xform": xform * (child as Node3D).transform})
	return combined


func _load_prop_normalized(parent: Node3D, gltf_path: String, target_height: float, pos: Vector3, yaw_deg: float) -> Node3D:
	if not ResourceLoader.exists(gltf_path):
		return null
	var packed := load(gltf_path) as PackedScene
	if packed == null:
		return null
	var inst := packed.instantiate() as Node3D
	if inst == null:
		return null
	_strip_colliders(inst)
	parent.add_child(inst)

	var aabb := _compute_mesh_aabb(inst)
	if aabb.size.y > 0.001 and target_height > 0.0:
		var s := target_height / aabb.size.y
		inst.scale = Vector3.ONE * s
		inst.position = Vector3(pos.x, pos.y - aabb.position.y * s, pos.z)
	else:
		inst.position = pos
	inst.rotation.y = deg_to_rad(yaw_deg)
	return inst


func _apply_asphalt_material(floor_mesh: MeshInstance3D) -> void:
	if floor_mesh == null:
		return
	var mat := ShaderMaterial.new()
	mat.shader = ASPHALT_SHADER
	mat.set_shader_parameter("road_half_width", config.avenue_half_width)
	mat.set_shader_parameter("cross_street_z", config.cross_street_z)
	mat.set_shader_parameter("cross_road_half_width", config.cross_road_half_width)

	# Prefer Slice 1.6 day_asphalt PBR; safely fall back to Slice 1.5 asphalt if unavailable.
	var a_alb := _load_tex("res://assets/textures/pbr/day_asphalt/albedo.jpg")
	var a_nrm := _load_tex("res://assets/textures/pbr/day_asphalt/normal.jpg")
	var a_rgh := _load_tex("res://assets/textures/pbr/day_asphalt/roughness.jpg")
	if a_alb == null:
		a_alb = _load_tex("res://assets/textures/pbr/asphalt/albedo.jpg")
	if a_nrm == null:
		a_nrm = _load_tex("res://assets/textures/pbr/asphalt/normal.jpg")
	if a_rgh == null:
		a_rgh = _load_tex("res://assets/textures/pbr/asphalt/roughness.jpg")

	var s_alb := _load_tex("res://assets/textures/pbr/sidewalk/albedo.jpg")
	var s_nrm := _load_tex("res://assets/textures/pbr/sidewalk/normal.jpg")
	var s_rgh := _load_tex("res://assets/textures/pbr/sidewalk/roughness.jpg")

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
	brick_alb: Texture2D,
	brick_nrm: Texture2D,
	brick_rgh: Texture2D,
	conc_alb: Texture2D,
	conc_nrm: Texture2D,
	conc_rgh: Texture2D,
	atlas: Texture2D
) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = FACADE_SHADER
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
	if atlas != null:
		mat.set_shader_parameter("interior_atlas", atlas)

	mat.set_shader_parameter("facade_style", float(style_idx))
	mat.set_shader_parameter("building_seed", seed_val)

	if style_idx == 0:
		# Classic pre-war NYC brick apartment.
		mat.set_shader_parameter("bay_width", 2.6)
		mat.set_shader_parameter("floor_height", 3.2)
		mat.set_shader_parameter("stone_trim_color", Color(0.73, 0.70, 0.65))
		mat.set_shader_parameter("glass_sky_reflect", Color(0.50, 0.60, 0.72))
	elif style_idx == 1:
		# Warm limestone Art Deco setback tower.
		mat.set_shader_parameter("bay_width", 2.8)
		mat.set_shader_parameter("floor_height", 3.5)
		mat.set_shader_parameter("stone_trim_color", Color(0.80, 0.77, 0.70))
		mat.set_shader_parameter("glass_sky_reflect", Color(0.55, 0.66, 0.78))
	elif style_idx == 2:
		# Cool gray modern concrete office.
		mat.set_shader_parameter("bay_width", 3.1)
		mat.set_shader_parameter("floor_height", 3.6)
		mat.set_shader_parameter("stone_trim_color", Color(0.64, 0.66, 0.68))
		mat.set_shader_parameter("glass_sky_reflect", Color(0.56, 0.67, 0.80))
	else:
		# Blue-gray curtain-wall financial glass tower.
		mat.set_shader_parameter("bay_width", 2.7)
		mat.set_shader_parameter("floor_height", 3.8)
		mat.set_shader_parameter("glass_sky_reflect", Color(0.60, 0.73, 0.88))
		mat.set_shader_parameter("glass_deep_tint", Color(0.08, 0.13, 0.19))

	return mat


func _build_manhattan_buildings(buildings_root: Node3D, _rng: RandomNumberGenerator) -> Array[Dictionary]:
	var built_specs: Array[Dictionary] = []
	if buildings_root == null:
		return built_specs

	var brick_alb := _load_tex("res://assets/textures/pbr/nyc_brick/albedo.jpg")
	var brick_nrm := _load_tex("res://assets/textures/pbr/nyc_brick/normal.jpg")
	var brick_rgh := _load_tex("res://assets/textures/pbr/nyc_brick/roughness.jpg")
	var conc_alb := _load_tex("res://assets/textures/pbr/concrete/albedo.jpg")
	var conc_nrm := _load_tex("res://assets/textures/pbr/concrete/normal.jpg")
	var conc_rgh := _load_tex("res://assets/textures/pbr/concrete/roughness.jpg")
	var atlas := _load_tex("res://assets/textures/custom/office_interior_atlas.png")

	var dropin_list: PackedStringArray = DropinAssetLoader.list_dropin_buildings()

	var facade_line := config.avenue_half_width + config.sidewalk_width # 17.5m

	# 8 West slots + 8 East slots along z in [-145, +125] leaving clean cross-street openings at z = +/-54m.
	# style: 0=Brick(18-28m), 1=Art Deco Limestone(44-86m), 2=Modern Concrete(32-58m), 3=Curtain Glass(54-78m)
	var lot_defs: Array[Dictionary] = [
		# --- West Side (side = -1.0, east face flush at x = -17.5) ---
		{"side": -1.0, "z": -134.0, "w": 26.0, "d": 22.0, "h": 68.0, "style": 3, "tiers": 2},
		{"side": -1.0, "z": -105.0, "w": 28.0, "d": 28.0, "h": 82.0, "style": 1, "tiers": 3},
		{"side": -1.0, "z": -78.0,  "w": 24.0, "d": 20.0, "h": 24.0, "style": 0, "tiers": 1},
		{"side": -1.0, "z": -28.0,  "w": 26.0, "d": 22.0, "h": 48.0, "style": 2, "tiers": 2},
		{"side": -1.0, "z": -2.0,   "w": 24.0, "d": 24.0, "h": 26.0, "style": 0, "tiers": 1},
		{"side": -1.0, "z": 26.0,   "w": 26.0, "d": 22.0, "h": 58.0, "style": 3, "tiers": 2},
		{"side": -1.0, "z": 82.0,   "w": 26.0, "d": 24.0, "h": 44.0, "style": 2, "tiers": 2},
		{"side": -1.0, "z": 112.0,  "w": 28.0, "d": 24.0, "h": 72.0, "style": 1, "tiers": 3},
		# --- East Side (side = +1.0, west face flush at x = +17.5) ---
		{"side": 1.0, "z": -134.0, "w": 28.0, "d": 22.0, "h": 84.0, "style": 1, "tiers": 3},
		{"side": 1.0, "z": -105.0, "w": 26.0, "d": 28.0, "h": 56.0, "style": 2, "tiers": 2},
		{"side": 1.0, "z": -78.0,  "w": 26.0, "d": 20.0, "h": 74.0, "style": 3, "tiers": 2},
		{"side": 1.0, "z": -28.0,  "w": 24.0, "d": 22.0, "h": 22.0, "style": 0, "tiers": 1},
		{"side": 1.0, "z": -2.0,   "w": 26.0, "d": 24.0, "h": 46.0, "style": 1, "tiers": 2}, # Hero rooftop + wall_sprint target
		{"side": 1.0, "z": 26.0,   "w": 26.0, "d": 22.0, "h": 62.0, "style": 3, "tiers": 2},
		{"side": 1.0, "z": 82.0,   "w": 24.0, "d": 24.0, "h": 28.0, "style": 0, "tiers": 1},
		{"side": 1.0, "z": 112.0,  "w": 26.0, "d": 24.0, "h": 38.0, "style": 2, "tiers": 2},
	]

	var dropin_slot_idx: int = 0
	for i in range(lot_defs.size()):
		var lot: Dictionary = lot_defs[i]
		var side: float = float(lot["side"])
		var z_center: float = float(lot["z"])
		var base_w: float = float(lot["w"])
		var base_d: float = float(lot["d"])
		var total_h: float = float(lot["h"])
		var style_idx: int = int(lot["style"])
		var tier_count: int = int(lot["tiers"])
		var x_center: float = side * (facade_line + base_w * 0.5)
		var side_tag: String = "W" if side < 0.0 else "E"
		var bldg_name: String = "Bldg_%s_%02d_S%d" % [side_tag, i, style_idx]

		var facade_mat := _make_facade_material(
			style_idx, float(i + 1) * 3.7,
			brick_alb, brick_nrm, brick_rgh,
			conc_alb, conc_nrm, conc_rgh,
			atlas
		)

		var tiers_data: Array[Dictionary] = []
		var podium_top_y: float = 0.0

		if tier_count == 1:
			tiers_data.append({"name": "%s_T0" % bldg_name, "pos": Vector3(x_center, total_h * 0.5, z_center), "size": Vector3(base_w, total_h, base_d)})
			podium_top_y = total_h
		elif tier_count == 2:
			var h0: float = roundf(total_h * 0.52)
			var h1: float = total_h - h0
			var w1: float = base_w * 0.78
			var d1: float = base_d * 0.76
			# Set upper shaft slightly back from street line for authentic NYC setback daylighting.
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

		# Record hero rooftop & wall-sprint targets (East z=-2, total_h=46m, flat upper terrace).
		if side > 0.0 and is_equal_approx(z_center, -2.0):
			var top_tier: Dictionary = tiers_data[tiers_data.size() - 1]
			var top_pos: Vector3 = top_tier["pos"]
			var top_size: Vector3 = top_tier["size"]
			# Position near NW front street-facing corner overlooking the 35m canyon, water towers & skyline.
			_rooftop_spot = Vector3(top_pos.x - top_size.x * 0.40, top_pos.y + top_size.y * 0.5 + 0.05, top_pos.z - top_size.z * 0.26)
			_rooftop_look_target = Vector3(-8.0, 22.0, -96.0)
			_wall_sprint_face_pos = Vector3(facade_line, 0.0, z_center)
			_wall_sprint_normal = Vector3(-1.0, 0.0, 0.0)

		var use_dropin := (dropin_list.size() > 0 and absf(z_center) < 60.0 and tier_count == 1)
		var dropin_path: String = ""
		if use_dropin:
			dropin_path = dropin_list[dropin_slot_idx % dropin_list.size()]
			dropin_slot_idx += 1

		for ti in range(tiers_data.size()):
			var td: Dictionary = tiers_data[ti]
			var t_name: String = str(td["name"])
			var t_pos: Vector3 = td["pos"]
			var t_size: Vector3 = td["size"]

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

			if use_dropin and ti == 0:
				var drop_node := DropinAssetLoader.load_normalized_scene(dropin_path, t_size.y)
				if drop_node != null:
					_strip_colliders(drop_node)
					drop_node.name = "DropinVisual"
					# Ensure drop-in building footprint never protrudes beyond lot bounds onto sidewalks/avenue.
					var d_aabb := _compute_mesh_aabb(drop_node)
					var scaled_sx: float = d_aabb.size.x * drop_node.scale.x
					var scaled_sz: float = d_aabb.size.z * drop_node.scale.z
					var fit_scale: float = 1.0
					if scaled_sx > t_size.x and scaled_sx > 0.001:
						fit_scale = minf(fit_scale, t_size.x / scaled_sx)
					if scaled_sz > t_size.z and scaled_sz > 0.001:
						fit_scale = minf(fit_scale, t_size.z / scaled_sz)
					if fit_scale < 1.0:
						drop_node.scale *= fit_scale
					drop_node.position = Vector3(0.0, -t_size.y * 0.5 - d_aabb.position.y * drop_node.scale.y, 0.0)
					body.add_child(drop_node)
				else:
					var mi_fb := MeshInstance3D.new()
					mi_fb.name = "MeshInstance3D"
					var bm_fb := BoxMesh.new()
					bm_fb.size = t_size
					mi_fb.mesh = bm_fb
					mi_fb.material_override = facade_mat
					body.add_child(mi_fb)
			else:
				var mi := MeshInstance3D.new()
				mi.name = "MeshInstance3D"
				var bm := BoxMesh.new()
				bm.size = t_size
				mi.mesh = bm
				mi.material_override = facade_mat
				body.add_child(mi)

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
			"is_hero_rooftop": (side > 0.0 and is_equal_approx(z_center, -2.0)),
		})

	return built_specs


func _build_architectural_dressing(bldg_specs: Array[Dictionary]) -> void:
	var arch_root := Node3D.new()
	arch_root.name = "BuildingDress"
	add_child(arch_root)

	var stone_mat := StandardMaterial3D.new()
	stone_mat.albedo_color = Color(0.36, 0.37, 0.39, 1.0)
	stone_mat.roughness = 0.88
	var c_alb := _load_tex("res://assets/textures/pbr/concrete/albedo.jpg")
	var c_nrm := _load_tex("res://assets/textures/pbr/concrete/normal.jpg")
	var c_rgh := _load_tex("res://assets/textures/pbr/concrete/roughness.jpg")
	if c_alb != null:
		stone_mat.albedo_texture = c_alb
	if c_nrm != null:
		stone_mat.normal_enabled = true
		stone_mat.normal_texture = c_nrm
		stone_mat.normal_scale = 0.85
	if c_rgh != null:
		stone_mat.roughness_texture = c_rgh
	stone_mat.uv1_triplanar = true
	stone_mat.uv1_scale = Vector3(0.24, 0.24, 0.24)

	var dark_trim_mat := StandardMaterial3D.new()
	dark_trim_mat.albedo_color = Color(0.26, 0.28, 0.31, 1.0)
	dark_trim_mat.roughness = 0.72
	dark_trim_mat.metallic = 0.18

	var iron_mat := StandardMaterial3D.new()
	iron_mat.albedo_color = Color(0.09, 0.095, 0.105, 1.0)
	iron_mat.roughness = 0.50
	iron_mat.metallic = 0.75

	var wood_mat := StandardMaterial3D.new()
	wood_mat.albedo_color = Color(0.42, 0.31, 0.22, 1.0)
	wood_mat.roughness = 0.90

	var hvac_mat := StandardMaterial3D.new()
	hvac_mat.albedo_color = Color(0.32, 0.34, 0.37, 1.0)
	hvac_mat.roughness = 0.72
	hvac_mat.metallic = 0.35

	var awning_green := StandardMaterial3D.new()
	awning_green.albedo_color = Color(0.09, 0.27, 0.17, 1.0)
	awning_green.roughness = 0.86

	var awning_burgundy := StandardMaterial3D.new()
	awning_burgundy.albedo_color = Color(0.40, 0.10, 0.12, 1.0)
	awning_burgundy.roughness = 0.86

	var facade_line := config.avenue_half_width + config.sidewalk_width

	for bi in range(bldg_specs.size()):
		var spec: Dictionary = bldg_specs[bi]
		var side: float = float(spec["side"])
		var style_idx: int = int(spec["style"])
		var tiers: Array = spec["tiers"]
		var is_hero_rooftop: bool = bool(spec["is_hero_rooftop"])
		var street_dir: float = -side # +1 for West side facing east, -1 for East side facing west.
		var trim_mat: Material = dark_trim_mat if style_idx == 3 else stone_mat

		for ti in range(tiers.size()):
			var td: Dictionary = tiers[ti]
			var t_pos: Vector3 = td["pos"]
			var t_size: Vector3 = td["size"]
			var top_y: float = t_pos.y + t_size.y * 0.5

			# Parapet walls around every tier roofline.
			var ph: float = 0.85 if ti < tiers.size() - 1 else 1.05
			var pt: float = 0.42
			_add_box_visual(arch_root, "Parapet_N", Vector3(t_size.x + 0.14, ph, pt), Vector3(t_pos.x, top_y + ph * 0.5, t_pos.z - t_size.z * 0.5 + pt * 0.5), trim_mat)
			_add_box_visual(arch_root, "Parapet_S", Vector3(t_size.x + 0.14, ph, pt), Vector3(t_pos.x, top_y + ph * 0.5, t_pos.z + t_size.z * 0.5 - pt * 0.5), trim_mat)
			_add_box_visual(arch_root, "Parapet_E", Vector3(pt, ph, maxf(t_size.z - pt * 2.0, 1.0)), Vector3(t_pos.x + t_size.x * 0.5 - pt * 0.5, top_y + ph * 0.5, t_pos.z), trim_mat)
			_add_box_visual(arch_root, "Parapet_W", Vector3(pt, ph, maxf(t_size.z - pt * 2.0, 1.0)), Vector3(t_pos.x - t_size.x * 0.5 + pt * 0.5, top_y + ph * 0.5, t_pos.z), trim_mat)

			# Belt course / cornice molding (keep hero wall-sprint street face clean of deep snagging ledges).
			var c_pad_x: float = 0.06 if (is_hero_rooftop and ti == 0) else 0.48
			_add_box_visual(arch_root, "Cornice", Vector3(t_size.x + c_pad_x, 0.52, t_size.z + 0.48), Vector3(t_pos.x + (side * c_pad_x * 0.5 if is_hero_rooftop and ti == 0 else 0.0), top_y - 0.18, t_pos.z), trim_mat)

			# Ground tier storefront fabric awnings along street-facing facade.
			if ti == 0 and not is_hero_rooftop:
				var awning_mat: Material = awning_green if (bi % 2 == 0) else awning_burgundy
				var seg_count := maxi(int(floor(t_size.z / 7.5)), 2)
				var seg_span := (t_size.z - 2.4) / float(seg_count)
				var face_x := side * facade_line
				for si in range(seg_count):
					var az := t_pos.z - (t_size.z - 2.4) * 0.5 + (float(si) + 0.5) * seg_span
					var aw_w := seg_span * 0.72
					# Sloped canopy + vertical front valance.
					_add_box_visual(
						arch_root, "AwningSlope",
						Vector3(1.55, 0.08, aw_w),
						Vector3(face_x + street_dir * 0.72, 3.65, az),
						awning_mat,
						Vector3(0.0, 0.0, -street_dir * 20.0)
					)
					_add_box_visual(
						arch_root, "AwningValance",
						Vector3(0.06, 0.34, aw_w),
						Vector3(face_x + street_dir * 1.44, 3.24, az),
						awning_mat
					)

			# Wrought-iron zigzag fire escapes on brick buildings (street-facing facade).
			if ti == 0 and style_idx == 0:
				_build_fire_escape(arch_root, side * facade_line, t_pos.z, t_size.y, street_dir, iron_mat)

			# Top-tier rooftop bulkheads, HVAC units, and iconic wooden barrel water towers.
			if ti == tiers.size() - 1:
				var back_x := t_pos.x + side * t_size.x * 0.16
				var pent_w := clampf(t_size.x * 0.28, 3.0, 5.4)
				var pent_d := clampf(t_size.z * 0.24, 2.8, 4.8)
				var pent_h := 2.8 + float(bi % 3) * 0.65
				_add_box_visual(arch_root, "StairBulkhead", Vector3(pent_w, pent_h, pent_d), Vector3(back_x, top_y + pent_h * 0.5, t_pos.z - t_size.z * 0.18), trim_mat)
				_add_box_visual(arch_root, "HVAC_A", Vector3(2.2, 1.2, 1.5), Vector3(back_x, top_y + 0.6, t_pos.z + t_size.z * 0.16), hvac_mat)
				_add_box_visual(arch_root, "HVAC_B", Vector3(1.6, 0.9, 1.3), Vector3(back_x - side * 2.3, top_y + 0.45, t_pos.z + t_size.z * 0.18), hvac_mat)
				if style_idx <= 1 or bi % 3 == 0:
					_build_water_tower(arch_root, Vector3(back_x, top_y, t_pos.z + t_size.z * 0.02), iron_mat, wood_mat)


func _build_fire_escape(parent: Node3D, face_x: float, center_z: float, bldg_h: float, out_dir: float, iron_mat: Material) -> void:
	var fe := Node3D.new()
	fe.name = "FireEscape"
	parent.add_child(fe)

	var platform_depth := 1.15
	var platform_w := 5.2
	var px := face_x + out_dir * (platform_depth * 0.5)
	var floor_step := 3.2
	var num_levels := maxi(int(floor((bldg_h - 4.8) / floor_step)), 2)

	for lv in range(num_levels):
		var ly := 4.8 + float(lv) * floor_step
		# Balcony landing deck + outer railing + side rails.
		_add_box_visual(fe, "Deck", Vector3(platform_depth, 0.08, platform_w), Vector3(px, ly, center_z), iron_mat)
		_add_box_visual(fe, "RailTop", Vector3(0.06, 0.06, platform_w), Vector3(face_x + out_dir * platform_depth, ly + 0.95, center_z), iron_mat)
		_add_box_visual(fe, "RailMid", Vector3(0.05, 0.05, platform_w), Vector3(face_x + out_dir * platform_depth, ly + 0.48, center_z), iron_mat)
		for pz in [-platform_w * 0.48, 0.0, platform_w * 0.48]:
			_add_box_visual(fe, "Post", Vector3(0.06, 1.0, 0.06), Vector3(face_x + out_dir * platform_depth, ly + 0.5, center_z + pz), iron_mat)
		# Diagonal zigzag stair flight connecting up to next balcony.
		if lv < num_levels - 1:
			var stair_dir := 1.0 if (lv % 2 == 0) else -1.0
			var stair_len := sqrt(floor_step * floor_step + 3.0 * 3.0)
			var tilt_deg := rad_to_deg(atan2(floor_step, 3.0)) * stair_dir
			_add_box_visual(
				fe, "StairStringer",
				Vector3(0.45, 0.10, stair_len),
				Vector3(px, ly + floor_step * 0.5, center_z),
				iron_mat,
				Vector3(tilt_deg, 0.0, 0.0)
			)


func _build_water_tower(parent: Node3D, base_pos: Vector3, steel_mat: Material, wood_mat: Material) -> void:
	var wt := Node3D.new()
	wt.name = "NYCWaterTower"
	wt.position = base_pos
	parent.add_child(wt)

	var leg_h := 3.4
	for lx in [-0.95, 0.95]:
		for lz in [-0.95, 0.95]:
			_add_box_visual(wt, "Leg", Vector3(0.14, leg_h, 0.14), Vector3(lx, leg_h * 0.5, lz), steel_mat)
	_add_box_visual(wt, "Deck", Vector3(2.8, 0.22, 2.8), Vector3(0.0, leg_h, 0.0), steel_mat)
	_add_cyl_visual(wt, "Barrel", 1.24, 1.32, 2.9, 14, Vector3(0.0, leg_h + 1.56, 0.0), wood_mat)
	_add_cyl_visual(wt, "ConicalCap", 0.08, 1.50, 1.35, 14, Vector3(0.0, leg_h + 3.65, 0.0), steel_mat)


func _is_in_cross_street(z: float, margin: float) -> bool:
	return absf(absf(z) - config.cross_street_z) < (config.cross_road_half_width + margin)


func _build_street_dressing(rng: RandomNumberGenerator) -> void:
	var street_root := Node3D.new()
	street_root.name = "StreetProps"
	add_child(street_root)

	# Sidewalk raised stone curbs along both sides of avenue, cleanly broken at z = +/-54m cross-streets.
	var curb_mat := StandardMaterial3D.new()
	curb_mat.albedo_color = Color(0.54, 0.535, 0.52, 1.0)
	curb_mat.roughness = 0.86

	var curb_spans: Array[Vector2] = [
		Vector2(-150.0, -(config.cross_street_z + config.cross_road_half_width)),
		Vector2(-(config.cross_street_z - config.cross_road_half_width), (config.cross_street_z - config.cross_road_half_width)),
		Vector2((config.cross_street_z + config.cross_road_half_width), 130.0),
	]
	for sx in [-1.0, 1.0]:
		for sp in curb_spans:
			var len_z := sp.y - sp.x
			var mid_z := (sp.x + sp.y) * 0.5
			_add_box_visual(street_root, "CurbNS", Vector3(0.32, 0.14, len_z), Vector3(sx * (config.avenue_half_width + 0.06), 0.07, mid_z), curb_mat)

	# NYC street trees lining both 5.5m sidewalks (x = +/-14.2m), grounded cleanly at y = 0.0.
	var tree_pit_mat := StandardMaterial3D.new()
	tree_pit_mat.albedo_color = Color(0.45, 0.44, 0.42, 1.0)
	tree_pit_mat.roughness = 0.88

	var soil_mat := StandardMaterial3D.new()
	soil_mat.albedo_color = Color(0.20, 0.16, 0.12, 1.0)
	soil_mat.roughness = 0.96

	var bark_mat := StandardMaterial3D.new()
	bark_mat.albedo_color = Color(0.25, 0.19, 0.14, 1.0)
	bark_mat.roughness = 0.94

	var leaf_mats: Array[StandardMaterial3D] = []
	for col in [
		Color(0.22, 0.34, 0.17, 1.0),
		Color(0.26, 0.37, 0.18, 1.0),
		Color(0.19, 0.30, 0.15, 1.0),
	]:
		var lm := StandardMaterial3D.new()
		lm.albedo_color = col
		lm.roughness = 0.84
		leaf_mats.append(lm)

	var z_tree := -132.0
	while z_tree <= 120.0:
		if not _is_in_cross_street(z_tree, 6.2):
			for sx: float in [-1.0, 1.0]:
				var tx: float = sx * 14.2
				var lm: Material = leaf_mats[rng.randi() % leaf_mats.size()]
				_build_street_tree(street_root, Vector3(tx, 0.0, z_tree), rng.randf_range(0.88, 1.18), tree_pit_mat, soil_mat, bark_mat, lm)
		z_tree += config.tree_spacing

	# Unlit daytime cobra-head metal streetlamps (x = +/-12.8m) & intersection traffic gantries.
	var lamp_metal := StandardMaterial3D.new()
	lamp_metal.albedo_color = Color(0.22, 0.25, 0.24, 1.0) # Classic NYC olive-slate steel
	lamp_metal.roughness = 0.48
	lamp_metal.metallic = 0.72

	var fixture_glass := StandardMaterial3D.new()
	fixture_glass.albedo_color = Color(0.76, 0.78, 0.80, 1.0)
	fixture_glass.roughness = 0.22
	fixture_glass.metallic = 0.25

	var z_lamp := -128.0
	while z_lamp <= 118.0:
		if not _is_in_cross_street(z_lamp, 4.5):
			for sx in [-1.0, 1.0]:
				_build_daytime_lamp(street_root, Vector3(sx * 12.8, 0.0, z_lamp), 90.0 if sx < 0.0 else -90.0, lamp_metal, fixture_glass)
		z_lamp += config.lamp_spacing

	# Traffic light gantries at both intersections (z = +/-54.0).
	var gantry_mat := StandardMaterial3D.new()
	gantry_mat.albedo_color = Color(0.26, 0.29, 0.27, 1.0)
	gantry_mat.roughness = 0.50
	gantry_mat.metallic = 0.68

	var yellow_housing := StandardMaterial3D.new()
	yellow_housing.albedo_color = Color(0.82, 0.64, 0.14, 1.0)
	yellow_housing.roughness = 0.52

	for cz: float in [-config.cross_street_z, config.cross_street_z]:
		_build_traffic_gantry(street_root, Vector3(-12.9, 0.0, cz - config.cross_road_half_width - 0.8), 1.0, gantry_mat, yellow_housing)
		_build_traffic_gantry(street_root, Vector3(12.9, 0.0, cz + config.cross_road_half_width + 0.8), -1.0, gantry_mat, yellow_housing)

		# Sidewalk bollards near all four corners of each intersection.
		for sx: float in [-1.0, 1.0]:
			for sz: float in [-1.0, 1.0]:
				var corner_z: float = cz + sz * (config.cross_road_half_width + 0.6)
				for bx_off: float in [0.6, 2.2]:
					_add_cyl_visual(street_root, "Bollard", 0.09, 0.11, 0.88, 10, Vector3(sx * (config.avenue_half_width + bx_off), 0.44, corner_z), lamp_metal)

	# Grounded CC0 fire hydrants & metal trash cans along sidewalks (all colliders stripped).
	var p_hyd := "res://assets/models/props/fire_hydrant/fire_hydrant_1k.gltf"
	var p_trash := "res://assets/models/props/metal_trash_can/metal_trash_can_1k.gltf"
	var z_prop := -92.0
	while z_prop <= 96.0:
		if not _is_in_cross_street(z_prop, 4.5):
			_load_prop_normalized(street_root, p_hyd, 0.85, Vector3(-12.70, 0.0, z_prop), 90.0)
		if not _is_in_cross_street(z_prop + 6.0, 4.5):
			_load_prop_normalized(street_root, p_trash, 0.86, Vector3(13.25, 0.0, z_prop + 6.0), 0.0)
		if not _is_in_cross_street(z_prop + 12.0, 4.5):
			_load_prop_normalized(street_root, p_hyd, 0.85, Vector3(12.70, 0.0, z_prop + 12.0), -90.0)
		if not _is_in_cross_street(z_prop + 18.0, 4.5):
			_load_prop_normalized(street_root, p_trash, 0.86, Vector3(-13.25, 0.0, z_prop + 18.0), 0.0)
		z_prop += 38.0


func _build_street_tree(
	parent: Node3D,
	base_pos: Vector3,
	scale_mul: float,
	pit_mat: Material,
	soil_mat: Material,
	bark_mat: Material,
	leaf_mat: Material
) -> void:
	var tree := Node3D.new()
	tree.name = "StreetTree"
	tree.position = base_pos
	parent.add_child(tree)

	# Tree-pit curb + dark soil bed resting at y = 0.0.
	_add_box_visual(tree, "PitCurb", Vector3(1.9, 0.14, 1.9), Vector3(0.0, 0.07, 0.0), pit_mat)
	_add_box_visual(tree, "Soil", Vector3(1.55, 0.11, 1.55), Vector3(0.0, 0.055, 0.0), soil_mat)

	var trunk_h := 3.1 * scale_mul
	_add_cyl_visual(tree, "Trunk", 0.14 * scale_mul, 0.22 * scale_mul, trunk_h, 8, Vector3(0.0, trunk_h * 0.5, 0.0), bark_mat)

	# Multi-lobe organic crown canopy.
	var lobes: Array[Dictionary] = [
		{"off": Vector3(0.0, trunk_h + 1.15 * scale_mul, 0.0), "r": 1.65 * scale_mul},
		{"off": Vector3(0.75 * scale_mul, trunk_h + 0.65 * scale_mul, 0.45 * scale_mul), "r": 1.15 * scale_mul},
		{"off": Vector3(-0.72 * scale_mul, trunk_h + 0.72 * scale_mul, -0.35 * scale_mul), "r": 1.20 * scale_mul},
		{"off": Vector3(0.15 * scale_mul, trunk_h + 0.85 * scale_mul, -0.78 * scale_mul), "r": 1.05 * scale_mul},
		{"off": Vector3(-0.22 * scale_mul, trunk_h + 1.95 * scale_mul, 0.18 * scale_mul), "r": 1.08 * scale_mul},
	]
	for l in lobes:
		var sp := MeshInstance3D.new()
		var sm := SphereMesh.new()
		sm.radius = float(l["r"])
		sm.height = float(l["r"]) * 1.72
		sm.radial_segments = 10
		sm.rings = 6
		sp.mesh = sm
		sp.material_override = leaf_mat
		sp.position = l["off"]
		tree.add_child(sp)


func _build_daytime_lamp(parent: Node3D, pos: Vector3, yaw_deg: float, metal_mat: Material, glass_mat: Material) -> void:
	var lamp := Node3D.new()
	lamp.name = "DayStreetLamp"
	lamp.position = pos
	lamp.rotation.y = deg_to_rad(yaw_deg)
	parent.add_child(lamp)

	var h := 7.6
	var arm := 2.2
	_add_cyl_visual(lamp, "Base", 0.13, 0.20, 0.7, 8, Vector3(0.0, 0.35, 0.0), metal_mat)
	_add_cyl_visual(lamp, "Pole", 0.065, 0.11, h, 8, Vector3(0.0, h * 0.5, 0.0), metal_mat)
	_add_box_visual(lamp, "Arm", Vector3(0.08, 0.08, arm), Vector3(0.0, h - 0.1, -arm * 0.5), metal_mat, Vector3(8.0, 0.0, 0.0))
	_add_box_visual(lamp, "Head", Vector3(0.42, 0.12, 0.68), Vector3(0.0, h + 0.05, -arm), metal_mat)
	_add_box_visual(lamp, "Lens", Vector3(0.30, 0.05, 0.48), Vector3(0.0, h - 0.02, -arm), glass_mat)


func _build_traffic_gantry(parent: Node3D, base_pos: Vector3, arm_dir_x: float, gantry_mat: Material, housing_mat: Material) -> void:
	var g := Node3D.new()
	g.name = "TrafficGantry"
	g.position = base_pos
	parent.add_child(g)

	var pole_h := 6.6
	var arm_len := 7.8
	_add_cyl_visual(g, "Pole", 0.10, 0.16, pole_h, 10, Vector3(0.0, pole_h * 0.5, 0.0), gantry_mat)
	_add_box_visual(g, "MastArm", Vector3(arm_len, 0.14, 0.14), Vector3(arm_dir_x * arm_len * 0.5, pole_h - 0.35, 0.0), gantry_mat)
	for dist_x: float in [3.2, 6.6]:
		var sig_x: float = arm_dir_x * dist_x
		_add_box_visual(g, "SignalBox", Vector3(0.34, 0.96, 0.30), Vector3(sig_x, pole_h - 0.95, 0.0), housing_mat)
		_add_cyl_visual(g, "VisorR", 0.10, 0.10, 0.12, 8, Vector3(sig_x, pole_h - 0.68, 0.16), gantry_mat, Vector3(90.0, 0.0, 0.0))
		_add_cyl_visual(g, "VisorY", 0.10, 0.10, 0.12, 8, Vector3(sig_x, pole_h - 0.95, 0.16), gantry_mat, Vector3(90.0, 0.0, 0.0))
		_add_cyl_visual(g, "VisorG", 0.10, 0.10, 0.12, 8, Vector3(sig_x, pole_h - 1.22, 0.16), gantry_mat, Vector3(90.0, 0.0, 0.0))


func _build_yellow_cabs(_rng: RandomNumberGenerator) -> void:
	var cabs_root := Node3D.new()
	cabs_root.name = "YellowCabs"
	add_child(cabs_root)

	# 8 taxis strictly parked along outer curbside lanes x = +/-9.6m (NEVER in central [-6, +6] lane!).
	var cab_slots: Array[Dictionary] = [
		{"pos": Vector3(-9.6, 0.0, -4.0), "yaw": 0.0},
		{"pos": Vector3(9.6, 0.0, -14.0), "yaw": 180.0},
		{"pos": Vector3(-9.6, 0.0, -28.0), "yaw": 0.0},
		{"pos": Vector3(9.6, 0.0, -34.0), "yaw": 180.0},
		{"pos": Vector3(-9.6, 0.0, 26.0), "yaw": 0.0},
		{"pos": Vector3(9.6, 0.0, 18.0), "yaw": 180.0},
		{"pos": Vector3(-9.6, 0.0, -78.0), "yaw": 0.0},
		{"pos": Vector3(9.6, 0.0, -86.0), "yaw": 180.0},
	]

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.95, 0.72, 0.08, 1.0) # Classic NYC Taxi Yellow
	body_mat.roughness = 0.28
	body_mat.metallic = 0.35

	var glass_mat := StandardMaterial3D.new()
	glass_mat.albedo_color = Color(0.08, 0.12, 0.16, 1.0)
	glass_mat.roughness = 0.08
	glass_mat.metallic = 0.65

	var tire_mat := StandardMaterial3D.new()
	tire_mat.albedo_color = Color(0.07, 0.07, 0.075, 1.0)
	tire_mat.roughness = 0.88

	var rim_mat := StandardMaterial3D.new()
	rim_mat.albedo_color = Color(0.72, 0.74, 0.77, 1.0)
	rim_mat.roughness = 0.26
	rim_mat.metallic = 0.82

	var trim_dark := StandardMaterial3D.new()
	trim_dark.albedo_color = Color(0.11, 0.115, 0.125, 1.0)
	trim_dark.roughness = 0.60
	trim_dark.metallic = 0.25

	var head_mat := StandardMaterial3D.new()
	head_mat.albedo_color = Color(0.92, 0.94, 0.98, 1.0)
	head_mat.roughness = 0.15

	var tail_mat := StandardMaterial3D.new()
	tail_mat.albedo_color = Color(0.72, 0.08, 0.08, 1.0)
	tail_mat.roughness = 0.24

	var sign_mat := StandardMaterial3D.new()
	sign_mat.albedo_color = Color(0.98, 0.95, 0.78, 1.0)
	sign_mat.roughness = 0.35

	var count := mini(config.taxi_count, cab_slots.size())
	for i in range(count):
		var slot: Dictionary = cab_slots[i]
		var pos: Vector3 = slot["pos"]
		var yaw: float = float(slot["yaw"])

		var inst := DropinAssetLoader.load_taxi_instance(1.50)
		if inst != null:
			_strip_colliders(inst)
			inst.name = "YellowCab_%d" % i
			inst.position = pos
			inst.rotation.y = deg_to_rad(yaw)
			cabs_root.add_child(inst)
		else:
			var cab := _build_procedural_taxi(body_mat, glass_mat, tire_mat, rim_mat, trim_dark, head_mat, tail_mat, sign_mat)
			cab.name = "YellowCab_%d" % i
			cab.position = pos
			cab.rotation.y = deg_to_rad(yaw)
			cabs_root.add_child(cab)


func _build_procedural_taxi(
	body_mat: Material,
	glass_mat: Material,
	tire_mat: Material,
	rim_mat: Material,
	trim_dark: Material,
	head_mat: Material,
	tail_mat: Material,
	sign_mat: Material
) -> Node3D:
	var cab := Node3D.new()
	# Exact dimensions: width=1.82m, length=4.55m, height~1.50m, facing -Z.
	var wheel_r := 0.33
	var wheel_w := 0.24

	# Lower body chassis + front hood + rear trunk deck.
	_add_box_visual(cab, "Chassis", Vector3(1.80, 0.54, 4.48), Vector3(0.0, 0.58, 0.0), body_mat)
	_add_box_visual(cab, "FrontBumper", Vector3(1.84, 0.20, 0.24), Vector3(0.0, 0.40, -2.28), trim_dark)
	_add_box_visual(cab, "RearBumper", Vector3(1.84, 0.20, 0.24), Vector3(0.0, 0.40, 2.28), trim_dark)
	_add_box_visual(cab, "Grille", Vector3(1.06, 0.22, 0.08), Vector3(0.0, 0.62, -2.25), trim_dark)

	# Upper passenger cabin (dark glass core + yellow roof cap + subtle side pillars).
	_add_box_visual(cab, "CabinGlass", Vector3(1.56, 0.50, 2.15), Vector3(0.0, 1.09, 0.14), glass_mat)
	_add_box_visual(cab, "RoofCap", Vector3(1.54, 0.10, 2.02), Vector3(0.0, 1.37, 0.16), body_mat)
	# Windshield & rear window slope trim.
	_add_box_visual(cab, "Windshield", Vector3(1.50, 0.08, 0.62), Vector3(0.0, 1.12, -1.04), glass_mat, Vector3(-38.0, 0.0, 0.0))
	_add_box_visual(cab, "RearWindow", Vector3(1.50, 0.08, 0.58), Vector3(0.0, 1.12, 1.30), glass_mat, Vector3(36.0, 0.0, 0.0))

	# Classic NYC roof TAXI sign box.
	_add_box_visual(cab, "TaxiSignBase", Vector3(0.56, 0.06, 0.26), Vector3(0.0, 1.44, 0.08), trim_dark)
	_add_box_visual(cab, "TaxiSign", Vector3(0.50, 0.14, 0.20), Vector3(0.0, 1.50, 0.08), sign_mat)

	# Headlights (-Z front) & taillights (+Z rear).
	for lx in [-0.66, 0.66]:
		_add_box_visual(cab, "Headlight", Vector3(0.32, 0.16, 0.06), Vector3(lx, 0.66, -2.25), head_mat)
		_add_box_visual(cab, "Taillight", Vector3(0.36, 0.16, 0.06), Vector3(lx, 0.68, 2.25), tail_mat)
		_add_box_visual(cab, "Mirror", Vector3(0.18, 0.10, 0.14), Vector3(lx * 1.46, 0.94, -0.78), body_mat)

	# 4 rubber tires with silver rims resting EXACTLY at y = 0.0.
	for wx in [-0.88, 0.88]:
		for wz in [-1.36, 1.36]:
			_add_cyl_visual(cab, "Tire", wheel_r, wheel_r, wheel_w, 14, Vector3(wx, wheel_r, wz), tire_mat, Vector3(0.0, 0.0, 90.0))
			_add_cyl_visual(cab, "Rim", wheel_r * 0.60, wheel_r * 0.60, wheel_w + 0.02, 10, Vector3(wx, wheel_r, wz), rim_mat, Vector3(0.0, 0.0, 90.0))

	return cab


func _build_distant_skyline() -> void:
	var mm_node := MultiMeshInstance3D.new()
	mm_node.name = "DistantSkyline"
	mm_node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(mm_node)

	var box := BoxMesh.new()
	box.size = Vector3(1.0, 1.0, 1.0)

	var sky_mat := ShaderMaterial.new()
	sky_mat.shader = SKYLINE_SHADER
	mm_node.material_override = sky_mat

	var count := config.skyline_count
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.use_custom_data = true
	mm.mesh = box
	mm.instance_count = count

	var rng := RandomNumberGenerator.new()
	rng.seed = config.seed + 77

	for i in range(count):
		var ring_t := float(i) / float(maxi(count, 1))
		var is_outer := (i % 2 == 1)
		var base_angle := ring_t * TAU + rng.randf_range(-0.04, 0.04)
		var radius := rng.randf_range(config.skyline_mid_radius, config.skyline_outer_radius) if is_outer else rng.randf_range(config.skyline_inner_radius, config.skyline_mid_radius)
		# Keep immediate north/south avenue vista open for deep canyon framing.
		if absf(cos(base_angle)) < 0.14 and radius < 215.0:
			radius = rng.randf_range(220.0, config.skyline_mid_radius + 40.0)
		var w := rng.randf_range(20.0, 44.0)
		var d := rng.randf_range(20.0, 44.0)
		var h := rng.randf_range(config.skyline_min_height, config.skyline_max_height)
		if is_outer:
			h *= rng.randf_range(1.06, 1.32)
		var pos := Vector3(cos(base_angle) * radius, h * 0.5 - 0.5, sin(base_angle) * radius)
		var yaw := rng.randf_range(-0.28, 0.28)
		var basis := Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled(Vector3(w, h, d))
		mm.set_instance_transform(i, Transform3D(basis, pos))
		mm.set_instance_custom_data(i, Color(rng.randf() * 100.0, 0.0, 0.0, 1.0))

	mm_node.multimesh = mm
