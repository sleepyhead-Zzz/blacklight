class_name CityVisualBuilder
extends Node3D

## Builds zero-collider Slice 1.5 Manhattan dusk environment dressing:
## - Wet rain-slicked PBR asphalt & puddle road material
## - 8 skyscraper parallax interior facades, cornices, water towers, masts & Blackwatch billboards
## - Street-level quarantine checkpoints (Poly Haven CC0 props), cobra-head sodium streetlamps
## - Manhole steam vents, dusk rain particles (Comfort-Mode aware), and 68-tower distant skyline ring

const ASPHALT_SHADER: Shader = preload("res://shaders/asphalt_road.gdshader")
const SKYSCRAPER_SHADER: Shader = preload("res://shaders/skyscraper_facade.gdshader")
const SKYLINE_SHADER: Shader = preload("res://shaders/skyline_tower.gdshader")

@export var config: CityVisualConfig = preload("res://resources/city_visual_config.tres")

var _beacon_meshes: Array[MeshInstance3D] = []
var _beacon_lights: Array[OmniLight3D] = []
var _rain_particles: GPUParticles3D
var _player_ref: Node3D
var _beacon_time: float = 0.0
var _comfort_mode: bool = false
var _is_built: bool = false


func _ready() -> void:
	if config == null:
		config = CityVisualConfig.new()
	if GameEventBus.instance != null and not GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		GameEventBus.instance.comfort_mode_toggled.connect(_on_comfort_mode_toggled)


func _exit_tree() -> void:
	if GameEventBus.instance != null and GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		GameEventBus.instance.comfort_mode_toggled.disconnect(_on_comfort_mode_toggled)


func _on_comfort_mode_toggled(enabled: bool) -> void:
	_comfort_mode = enabled
	_apply_rain_comfort_scale()


func _apply_rain_comfort_scale() -> void:
	if _rain_particles == null or config == null:
		return
	var target_ratio := config.rain_comfort_ratio if _comfort_mode else 1.0
	_rain_particles.amount_ratio = target_ratio


func build_all(floor_mesh: MeshInstance3D, buildings_root: Node3D, player_node: Node3D) -> void:
	if _is_built:
		return
	_is_built = true
	if config == null:
		config = CityVisualConfig.new()
	_player_ref = player_node

	_apply_asphalt_material(floor_mesh)
	_apply_building_facades_and_architecture(buildings_root)
	_build_street_props_and_lights()
	_build_distant_skyline()
	_build_atmosphere_particles()


func _process(delta: float) -> void:
	_beacon_time += delta
	if _beacon_meshes.size() > 0 or _beacon_lights.size() > 0:
		var pulse := 0.5 + 0.5 * sin(_beacon_time * (config.beacon_blink_speed if config != null else 3.4))
		var sharp := pow(pulse, 3.0)
		var base_e := config.beacon_emission_energy if config != null else 3.8
		var base_l := config.beacon_omni_energy if config != null else 2.6
		for i in range(_beacon_meshes.size()):
			var mat := _beacon_meshes[i].material_override as StandardMaterial3D
			if mat != null:
				mat.emission_energy_multiplier = lerpf(0.25, base_e, sharp)
		for i in range(_beacon_lights.size()):
			_beacon_lights[i].light_energy = lerpf(0.15, base_l, sharp)

	if _rain_particles != null and _player_ref != null and is_instance_valid(_player_ref):
		var p := _player_ref.global_position
		_rain_particles.global_position = Vector3(p.x, maxf(p.y, 0.0) + config.rain_fall_height * 0.5, p.z)


func _load_tex(res_path: String) -> Texture2D:
	if not ResourceLoader.exists(res_path):
		return null
	return load(res_path) as Texture2D


func _strip_colliders(node: Node) -> void:
	var to_remove: Array[Node] = []
	for child in node.get_children():
		if child is CollisionShape3D or child is CollisionObject3D:
			to_remove.append(child)
		else:
			_strip_colliders(child)
	for n in to_remove:
		if n.get_parent() != null:
			n.get_parent().remove_child(n)
		n.queue_free()


func _apply_asphalt_material(floor_mesh: MeshInstance3D) -> void:
	if floor_mesh == null:
		return
	var mat := ShaderMaterial.new()
	mat.shader = ASPHALT_SHADER
	var a_alb := _load_tex("res://assets/textures/pbr/asphalt/albedo.jpg")
	var a_nrm := _load_tex("res://assets/textures/pbr/asphalt/normal.jpg")
	var a_rgh := _load_tex("res://assets/textures/pbr/asphalt/roughness.jpg")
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


func _apply_building_facades_and_architecture(buildings_root: Node3D) -> void:
	if buildings_root == null:
		return

	var c_alb := _load_tex("res://assets/textures/pbr/concrete/albedo.jpg")
	var c_nrm := _load_tex("res://assets/textures/pbr/concrete/normal.jpg")
	var c_rgh := _load_tex("res://assets/textures/pbr/concrete/roughness.jpg")
	var atlas := _load_tex("res://assets/textures/custom/office_interior_atlas.png")
	var bb_01 := _load_tex("res://assets/textures/custom/billboard_quarantine_01.png")
	var bb_02 := _load_tex("res://assets/textures/custom/billboard_quarantine_02.png")

	# 4 distinct Manhattan architectural palettes (Steel-Glass, Limestone Art Deco, Brutalist, Brick-Loft).
	var styles: Array[Dictionary] = [
		{"style": 0.0, "conc": Color(0.28, 0.31, 0.36), "dark": Color(0.14, 0.16, 0.19), "glass": Color(0.06, 0.10, 0.14), "lit": 0.28, "bay": 2.8, "fh": 3.5},
		{"style": 1.0, "conc": Color(0.42, 0.39, 0.35), "dark": Color(0.21, 0.195, 0.175), "glass": Color(0.07, 0.09, 0.11), "lit": 0.24, "bay": 2.6, "fh": 3.4},
		{"style": 2.0, "conc": Color(0.34, 0.35, 0.37), "dark": Color(0.17, 0.18, 0.195), "glass": Color(0.06, 0.08, 0.105), "lit": 0.23, "bay": 3.2, "fh": 3.7},
		{"style": 3.0, "conc": Color(0.38, 0.24, 0.20), "dark": Color(0.18, 0.12, 0.105), "glass": Color(0.065, 0.085, 0.11), "lit": 0.26, "bay": 2.5, "fh": 3.3},
	]

	var trim_mat := StandardMaterial3D.new()
	trim_mat.albedo_color = Color(0.13, 0.135, 0.15, 1.0)
	trim_mat.roughness = 0.82
	trim_mat.metallic = 0.14

	var dark_steel_mat := StandardMaterial3D.new()
	dark_steel_mat.albedo_color = Color(0.09, 0.095, 0.105, 1.0)
	dark_steel_mat.roughness = 0.52
	dark_steel_mat.metallic = 0.68

	var wood_tank_mat := StandardMaterial3D.new()
	wood_tank_mat.albedo_color = Color(0.24, 0.17, 0.12, 1.0)
	wood_tank_mat.roughness = 0.92

	var hvac_mat := StandardMaterial3D.new()
	hvac_mat.albedo_color = Color(0.20, 0.21, 0.23, 1.0)
	hvac_mat.roughness = 0.72
	hvac_mat.metallic = 0.35

	var idx := 0
	for child in buildings_root.get_children():
		if not (child is StaticBody3D):
			continue
		var body := child as StaticBody3D
		var mesh_node := body.get_node_or_null("MeshInstance3D") as MeshInstance3D
		var col_node := body.get_node_or_null("CollisionShape3D") as CollisionShape3D
		if mesh_node == null:
			idx += 1
			continue

		var st := styles[idx % styles.size()]
		var facade_mat := ShaderMaterial.new()
		facade_mat.shader = SKYSCRAPER_SHADER
		if c_alb != null:
			facade_mat.set_shader_parameter("concrete_albedo", c_alb)
		if c_nrm != null:
			facade_mat.set_shader_parameter("concrete_normal", c_nrm)
		if c_rgh != null:
			facade_mat.set_shader_parameter("concrete_roughness", c_rgh)
		if atlas != null:
			facade_mat.set_shader_parameter("interior_atlas", atlas)
		facade_mat.set_shader_parameter("facade_style", float(st["style"]))
		facade_mat.set_shader_parameter("concrete_color", st["conc"])
		facade_mat.set_shader_parameter("concrete_dark", st["dark"])
		facade_mat.set_shader_parameter("glass_color", st["glass"])
		facade_mat.set_shader_parameter("floor_height", float(st["fh"]))
		facade_mat.set_shader_parameter("bay_width", float(st["bay"]))
		facade_mat.set_shader_parameter("building_seed", float(idx + 1) * 4.3)
		facade_mat.set_shader_parameter("lit_probability", float(st["lit"]))
		facade_mat.set_shader_parameter("emission_strength", 0.96)
		mesh_node.material_override = facade_mat

		if col_node != null and col_node.shape is BoxShape3D:
			var box_size := (col_node.shape as BoxShape3D).size
			_build_building_architecture(
				mesh_node,
				body.name,
				box_size,
				idx,
				trim_mat,
				dark_steel_mat,
				wood_tank_mat,
				hvac_mat,
				bb_01,
				bb_02
			)
		idx += 1


func _add_box_visual(parent: Node3D, node_name: String, size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.name = node_name
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	mi.position = pos
	parent.add_child(mi)
	return mi


func _build_building_architecture(
	parent_mesh: MeshInstance3D,
	bldg_name: String,
	box_size: Vector3,
	seed_idx: int,
	trim_mat: Material,
	steel_mat: Material,
	wood_mat: Material,
	hvac_mat: Material,
	bb_01: Texture2D,
	bb_02: Texture2D
) -> void:
	var arch := Node3D.new()
	arch.name = "ArchitecturalVisuals"
	parent_mesh.add_child(arch)

	var top_y := box_size.y * 0.5
	var bot_y := -box_size.y * 0.5
	# Keep wall-sprint test faces (+Z on Building_01 and Building_07) flush with zero protruding trim.
	var keep_plus_z_clean := (bldg_name == "Building_01_15m" or bldg_name == "Building_07_60m")

	# Parapet walls with coping capstone lip.
	var ph := 0.95
	var pt := 0.48
	_add_box_visual(arch, "Parapet_N", Vector3(box_size.x + 0.16, ph, pt), Vector3(0.0, top_y + ph * 0.5, -box_size.z * 0.5 + pt * 0.5), trim_mat)
	_add_box_visual(arch, "Parapet_S", Vector3(box_size.x + 0.16, ph, pt), Vector3(0.0, top_y + ph * 0.5, box_size.z * 0.5 - pt * 0.5), trim_mat)
	_add_box_visual(arch, "Parapet_E", Vector3(pt, ph, maxf(box_size.z - pt * 2.0, 1.0)), Vector3(box_size.x * 0.5 - pt * 0.5, top_y + ph * 0.5, 0.0), trim_mat)
	_add_box_visual(arch, "Parapet_W", Vector3(pt, ph, maxf(box_size.z - pt * 2.0, 1.0)), Vector3(-box_size.x * 0.5 + pt * 0.5, top_y + ph * 0.5, 0.0), trim_mat)

	# Upper roofline cornice ring (flush on clean wall-sprint faces).
	var cornice_pad_z := 0.04 if keep_plus_z_clean else 0.42
	_add_box_visual(arch, "CorniceTop", Vector3(box_size.x + 0.55, 0.58, box_size.z + cornice_pad_z), Vector3(0.0, top_y - 0.12, -cornice_pad_z * 0.5 if keep_plus_z_clean else 0.0), trim_mat)

	# Lobby band trim at y = 4.2m above ground (skip protruding on +Z if clean test face).
	if not keep_plus_z_clean:
		_add_box_visual(arch, "LobbyBand", Vector3(box_size.x + 0.42, 0.44, box_size.z + 0.42), Vector3(0.0, bot_y + 4.3, 0.0), trim_mat)

	# Corner vertical architectural pilasters.
	var pilaster_offsets: Array[Vector3] = [
		Vector3(box_size.x * 0.5 - 0.12, 0.0, -box_size.z * 0.5 + 0.12),
		Vector3(-box_size.x * 0.5 + 0.12, 0.0, -box_size.z * 0.5 + 0.12),
	]
	if not keep_plus_z_clean:
		pilaster_offsets.append(Vector3(box_size.x * 0.5 - 0.12, 0.0, box_size.z * 0.5 - 0.12))
		pilaster_offsets.append(Vector3(-box_size.x * 0.5 + 0.12, 0.0, box_size.z * 0.5 - 0.12))
	for i in range(pilaster_offsets.size()):
		_add_box_visual(arch, "Pilaster_%d" % i, Vector3(0.56, box_size.y, 0.56), pilaster_offsets[i], trim_mat)

	# Mechanical penthouse + twin HVAC units.
	var sign_x := -1.0 if (seed_idx % 2 == 0) else 1.0
	var pent_w := clampf(box_size.x * 0.28, 3.0, 5.6)
	var pent_d := clampf(box_size.z * 0.25, 2.8, 5.0)
	var pent_h := 2.8 + float(seed_idx % 3) * 0.75
	_add_box_visual(arch, "RooftopPenthouse", Vector3(pent_w, pent_h, pent_d), Vector3(sign_x * box_size.x * 0.16, top_y + pent_h * 0.5, -box_size.z * 0.14), trim_mat)
	_add_box_visual(arch, "RooftopHVAC_A", Vector3(2.3, 1.25, 1.6), Vector3(-sign_x * box_size.x * 0.18, top_y + 0.625, box_size.z * 0.14), hvac_mat)
	_add_box_visual(arch, "RooftopHVAC_B", Vector3(1.8, 0.95, 1.4), Vector3(-sign_x * box_size.x * 0.18 + 2.5 * sign_x, top_y + 0.475, box_size.z * 0.14), hvac_mat)

	# Iconic NYC slatted wooden water tower on steel legs (every other building).
	if seed_idx % 2 == 0:
		_build_water_tower(arch, Vector3(-sign_x * box_size.x * 0.22, top_y, -box_size.z * 0.16), steel_mat, wood_mat)

	# Tall lattice radio mast with blinking crimson HDR aviation beacon.
	if seed_idx % 2 == 1 or box_size.y >= 44.0:
		_build_rooftop_mast(arch, Vector3(sign_x * box_size.x * 0.16, top_y + pent_h, -box_size.z * 0.14), box_size.y, steel_mat)

	# Glowing Blackwatch quarantine billboards mounted facing central avenue (avoiding +Z test faces).
	if bldg_name == "Building_02_22m" and bb_01 != null:
		# Mount on -X face (facing central avenue intersection x=0).
		_build_billboard(arch, bb_01, Vector3(8.2, 4.6, 0.25), Vector3(-box_size.x * 0.5 - 0.18, bot_y + 9.2, 0.0), -PI * 0.5, Color(0.95, 0.14, 0.14))
	elif bldg_name == "Building_01_15m" and bb_02 != null:
		# Mount on +X face (facing central avenue intersection x=0, leaving +Z wall-sprint face 100% clean!).
		_build_billboard(arch, bb_02, Vector3(7.6, 4.3, 0.25), Vector3(box_size.x * 0.5 + 0.18, bot_y + 8.6, 0.0), PI * 0.5, Color(1.0, 0.58, 0.20))
	elif bldg_name == "Building_04_36m" and bb_01 != null:
		# Facing +Z directly down the central north avenue vista!
		_build_billboard(arch, bb_01, Vector3(11.0, 6.2, 0.28), Vector3(0.0, bot_y + 13.5, box_size.z * 0.5 + 0.22), 0.0, Color(0.95, 0.14, 0.14))
	elif bldg_name == "Building_05_44m" and bb_02 != null:
		# Facing -X toward intersection from east skyline.
		_build_billboard(arch, bb_02, Vector3(9.0, 5.0, 0.26), Vector3(-box_size.x * 0.5 - 0.2, bot_y + 11.2, 0.0), -PI * 0.5, Color(1.0, 0.58, 0.20))


func _build_water_tower(parent: Node3D, base_pos: Vector3, steel_mat: Material, wood_mat: Material) -> void:
	var wt := Node3D.new()
	wt.name = "NYCWaterTower"
	wt.position = base_pos
	parent.add_child(wt)

	var leg_h := 3.6
	for lx in [-0.95, 0.95]:
		for lz in [-0.95, 0.95]:
			_add_box_visual(wt, "Leg", Vector3(0.14, leg_h, 0.14), Vector3(lx, leg_h * 0.5, lz), steel_mat)
	# Platform deck.
	_add_box_visual(wt, "Deck", Vector3(2.8, 0.22, 2.8), Vector3(0.0, leg_h, 0.0), steel_mat)
	# Barrel.
	var tank := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 1.25
	cyl.bottom_radius = 1.32
	cyl.height = 2.9
	cyl.radial_segments = 16
	tank.mesh = cyl
	tank.material_override = wood_mat
	tank.position = Vector3(0.0, leg_h + 1.56, 0.0)
	wt.add_child(tank)
	# Conical roof cap.
	var roof := MeshInstance3D.new()
	var cone := CylinderMesh.new()
	cone.top_radius = 0.06
	cone.bottom_radius = 1.52
	cone.height = 1.35
	cone.radial_segments = 16
	roof.mesh = cone
	roof.material_override = steel_mat
	roof.position = Vector3(0.0, leg_h + 3.65, 0.0)
	wt.add_child(roof)


func _build_rooftop_mast(parent: Node3D, base_pos: Vector3, bldg_height: float, steel_mat: Material) -> void:
	var mast_h := clampf(bldg_height * 0.18, 4.8, 10.5)
	var mast := MeshInstance3D.new()
	mast.name = "RadioMast"
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.06
	cyl.bottom_radius = 0.24
	cyl.height = mast_h
	cyl.radial_segments = 8
	mast.mesh = cyl
	mast.material_override = steel_mat
	mast.position = base_pos + Vector3(0.0, mast_h * 0.5, 0.0)
	parent.add_child(mast)

	var beacon := MeshInstance3D.new()
	beacon.name = "AviationBeacon"
	var sp := SphereMesh.new()
	sp.radius = 0.22
	sp.height = 0.44
	beacon.mesh = sp
	var bm := StandardMaterial3D.new()
	bm.albedo_color = config.beacon_color
	bm.emission_enabled = true
	bm.emission = config.beacon_color
	bm.emission_energy_multiplier = config.beacon_emission_energy
	beacon.material_override = bm
	beacon.position = base_pos + Vector3(0.0, mast_h + 0.14, 0.0)
	parent.add_child(beacon)
	_beacon_meshes.append(beacon)


func _build_billboard(parent: Node3D, tex: Texture2D, size: Vector3, pos: Vector3, yaw: float, glow_tint: Color) -> void:
	var holder := Node3D.new()
	holder.name = "QuarantineBillboard"
	holder.position = pos
	holder.rotation.y = yaw
	parent.add_child(holder)

	var frame_mat := StandardMaterial3D.new()
	frame_mat.albedo_color = Color(0.08, 0.085, 0.095)
	frame_mat.roughness = 0.65
	frame_mat.metallic = 0.6
	_add_box_visual(holder, "Frame", Vector3(size.x + 0.45, size.y + 0.45, 0.22), Vector3(0.0, 0.0, -0.06), frame_mat)

	var face := MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = Vector2(size.x, size.y)
	face.mesh = quad
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.emission_enabled = true
	mat.emission_texture = tex
	mat.emission_energy_multiplier = config.billboard_emission_energy
	mat.roughness = 0.35
	face.material_override = mat
	face.position = Vector3(0.0, 0.0, 0.09)
	holder.add_child(face)

	# Subtle shadowless wash light onto nearby facade/street rain puddles.
	var wash := OmniLight3D.new()
	wash.light_color = glow_tint
	wash.light_energy = 1.65
	wash.omni_range = 13.0
	wash.omni_attenuation = 1.5
	wash.shadow_enabled = false
	wash.distance_fade_enabled = true
	wash.distance_fade_begin = 55.0
	wash.distance_fade_length = 25.0
	wash.position = Vector3(0.0, 0.0, 1.4)
	holder.add_child(wash)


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

	# Compute local visual AABB to normalize scale & ground bottom cleanly at y = pos.y.
	var aabb := _compute_mesh_aabb(inst)
	if aabb.size.y > 0.001 and target_height > 0.0:
		var s := target_height / aabb.size.y
		inst.scale = Vector3.ONE * s
		inst.position = Vector3(pos.x, pos.y - aabb.position.y * s, pos.z)
	else:
		inst.position = pos
	inst.rotation.y = deg_to_rad(yaw_deg)
	return inst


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


func _build_street_props_and_lights() -> void:
	var props_root := Node3D.new()
	props_root.name = "StreetProps"
	add_child(props_root)

	# 1. Raised 3D sidewalk curbs along central avenues (visual only, flush at |x|=8.0 or |z|=8.0).
	var curb_mat := StandardMaterial3D.new()
	curb_mat.albedo_color = Color(0.18, 0.19, 0.21, 1.0)
	curb_mat.roughness = 0.85
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			# NS curb segment beyond intersection corner.
			_add_box_visual(props_root, "CurbNS", Vector3(0.36, 0.14, 48.0), Vector3(sx * 7.98, 0.07, sz * 34.5), curb_mat)
			# EW curb segment beyond intersection corner.
			_add_box_visual(props_root, "CurbEW", Vector3(48.0, 0.14, 0.36), Vector3(sx * 34.5, 0.07, sz * 7.98), curb_mat)

	# 2. NYC Cobra-head streetlamps lining the intersection & avenue.
	var lamp_metal := StandardMaterial3D.new()
	lamp_metal.albedo_color = Color(0.085, 0.092, 0.105, 1.0)
	lamp_metal.roughness = 0.45
	lamp_metal.metallic = 0.78

	var bulb_mat := StandardMaterial3D.new()
	bulb_mat.albedo_color = config.lamp_bulb_color
	bulb_mat.emission_enabled = true
	bulb_mat.emission = config.lamp_bulb_color
	bulb_mat.emission_energy_multiplier = config.lamp_emission_energy

	var lamp_specs: Array[Dictionary] = [
		# 4 hero intersection corners (all cast shadowless warm sodium SpotLight3D pools).
		{"pos": Vector3(-8.6, 0.0, -8.6), "yaw": 90.0, "light": true},
		{"pos": Vector3(8.6, 0.0, -8.6), "yaw": -90.0, "light": true},
		{"pos": Vector3(-8.6, 0.0, 8.6), "yaw": 90.0, "light": true},
		{"pos": Vector3(8.6, 0.0, 8.6), "yaw": -90.0, "light": true},
		# Mid-avenue north corridor.
		{"pos": Vector3(-8.6, 0.0, -24.0), "yaw": 90.0, "light": true},
		{"pos": Vector3(8.6, 0.0, -24.0), "yaw": -90.0, "light": true},
		# Outer avenue lamps (emissive heads without dynamic light for 60fps headroom).
		{"pos": Vector3(-8.6, 0.0, -39.0), "yaw": 90.0, "light": false},
		{"pos": Vector3(8.6, 0.0, -39.0), "yaw": -90.0, "light": false},
		{"pos": Vector3(-8.6, 0.0, 22.0), "yaw": 90.0, "light": false},
		{"pos": Vector3(8.6, 0.0, 22.0), "yaw": -90.0, "light": false},
		{"pos": Vector3(-22.0, 0.0, -8.6), "yaw": 180.0, "light": false},
		{"pos": Vector3(22.0, 0.0, -8.6), "yaw": 180.0, "light": false},
	]
	for i in range(lamp_specs.size()):
		var spec := lamp_specs[i]
		_build_streetlamp(props_root, spec["pos"], float(spec["yaw"]), bool(spec["light"]), lamp_metal, bulb_mat, i)

	# 3. Quarantine checkpoint props from Poly Haven CC0 glTFs (strictly off central test lane & wall-run faces!).
	var p_bar1 := "res://assets/models/props/concrete_road_barrier/concrete_road_barrier_1k.gltf"
	var p_bar2 := "res://assets/models/props/concrete_road_barrier_02/concrete_road_barrier_02_1k.gltf"
	var p_car := "res://assets/models/props/covered_car/covered_car_1k.gltf"
	var p_hyd := "res://assets/models/props/fire_hydrant/fire_hydrant_1k.gltf"
	var p_flood := "res://assets/models/props/flood_lights/flood_lights_1k.gltf"
	var p_trash := "res://assets/models/props/metal_trash_can/metal_trash_can_1k.gltf"
	var p_crate := "res://assets/models/props/old_military_crate/old_military_crate_1k.gltf"
	var p_barrel := "res://assets/models/props/Barrel_01/Barrel_01_1k.gltf"

	# Corner concrete barriers + pulsing crimson quarantine blinkers.
	var barrier_coords: Array[Dictionary] = [
		{"path": p_bar1, "pos": Vector3(-10.2, 0.0, -10.8), "yaw": 28.0, "beacon": true},
		{"path": p_bar2, "pos": Vector3(-12.4, 0.0, -9.8), "yaw": 12.0, "beacon": false},
		{"path": p_bar1, "pos": Vector3(10.0, 0.0, -11.2), "yaw": -32.0, "beacon": true},
		{"path": p_bar2, "pos": Vector3(12.2, 0.0, -9.8), "yaw": -14.0, "beacon": false},
		{"path": p_bar1, "pos": Vector3(-10.4, 0.0, 10.6), "yaw": -24.0, "beacon": false},
		{"path": p_bar2, "pos": Vector3(10.4, 0.0, 10.4), "yaw": 26.0, "beacon": true},
	]
	for b in barrier_coords:
		_load_prop_normalized(props_root, b["path"], 1.05, b["pos"], float(b["yaw"]))
		if bool(b["beacon"]):
			_build_hazard_beacon(props_root, (b["pos"] as Vector3) + Vector3(0.0, 1.18, 0.0), lamp_metal)

	# 3 abandoned covered vehicles parked tightly along outer curb lanes (clear of central x in [-3,3]).
	_load_prop_normalized(props_root, p_car, 1.55, Vector3(-5.8, 0.0, -17.5), 11.0)
	_load_prop_normalized(props_root, p_car, 1.55, Vector3(5.9, 0.0, -25.0), -172.0)
	_load_prop_normalized(props_root, p_car, 1.55, Vector3(18.5, 0.0, 5.8), 96.0)

	# 2 military quarantine tripod floodlights angled across the wet intersection.
	_load_prop_normalized(props_root, p_flood, 2.35, Vector3(-9.4, 0.0, -12.6), 42.0)
	_load_prop_normalized(props_root, p_flood, 2.35, Vector3(9.4, 0.0, -12.8), -38.0)
	_add_flood_wash(props_root, Vector3(-9.0, 2.2, -12.2), Vector3(-2.0, 0.0, -2.0))
	_add_flood_wash(props_root, Vector3(9.0, 2.2, -12.4), Vector3(2.0, 0.0, -2.0))

	# Street storytelling micro-props: fire hydrants, trash cans, military crates, barrels.
	for hp in [Vector3(-8.5, 0.0, -11.4), Vector3(8.5, 0.0, -11.4), Vector3(-8.5, 0.0, 11.4), Vector3(8.5, 0.0, 11.4)]:
		_load_prop_normalized(props_root, p_hyd, 0.85, hp, 0.0)
	for tp in [
		Vector3(-9.8, 0.0, -16.2), Vector3(9.8, 0.0, -16.0),
		Vector3(-12.6, 0.0, 9.8), Vector3(12.8, 0.0, 9.6),
		Vector3(-9.6, 0.0, -27.5), Vector3(9.6, 0.0, -27.5),
	]:
		_load_prop_normalized(props_root, p_trash, 0.96, tp, 24.0)
	for cp in [
		Vector3(-11.4, 0.0, -13.6), Vector3(-12.5, 0.0, -14.2),
		Vector3(11.3, 0.0, -13.4), Vector3(12.2, 0.0, -14.1),
	]:
		_load_prop_normalized(props_root, p_crate, 0.72, cp, randf_range(-18.0, 18.0))
	for bp in [
		Vector3(-11.2, 0.0, -12.2), Vector3(11.2, 0.0, -12.3),
		Vector3(-11.4, 0.0, 12.2), Vector3(11.4, 0.0, 12.4),
	]:
		_load_prop_normalized(props_root, p_barrel, 0.92, bp, 15.0)


func _build_streetlamp(
	parent: Node3D,
	pos: Vector3,
	yaw_deg: float,
	with_light: bool,
	metal_mat: Material,
	bulb_mat: Material,
	idx: int
) -> void:
	var lamp := Node3D.new()
	lamp.name = "StreetLamp_%d" % idx
	lamp.position = pos
	lamp.rotation.y = deg_to_rad(yaw_deg)
	parent.add_child(lamp)

	var h := config.lamp_height
	var arm := config.lamp_arm_length

	# Octagonal base + tapered pole.
	var base := MeshInstance3D.new()
	var b_cyl := CylinderMesh.new()
	b_cyl.top_radius = 0.14
	b_cyl.bottom_radius = 0.20
	b_cyl.height = 0.65
	b_cyl.radial_segments = 8
	base.mesh = b_cyl
	base.material_override = metal_mat
	base.position = Vector3(0.0, 0.325, 0.0)
	lamp.add_child(base)

	var pole := MeshInstance3D.new()
	var p_cyl := CylinderMesh.new()
	p_cyl.top_radius = 0.065
	p_cyl.bottom_radius = 0.11
	p_cyl.height = h
	p_cyl.radial_segments = 8
	pole.mesh = p_cyl
	pole.material_override = metal_mat
	pole.position = Vector3(0.0, h * 0.5, 0.0)
	lamp.add_child(pole)

	# Outstretched cobra arm facing -Z in lamp local space.
	var arm_mesh := _add_box_visual(lamp, "Arm", Vector3(0.08, 0.08, arm), Vector3(0.0, h - 0.10, -arm * 0.5), metal_mat)
	arm_mesh.rotation.x = deg_to_rad(10.0)

	# Fixture housing + emissive sodium bulb.
	var head_pos := Vector3(0.0, h + 0.05, -arm)
	_add_box_visual(lamp, "Head", Vector3(0.42, 0.12, 0.68), head_pos, metal_mat)
	var bulb := _add_box_visual(lamp, "Bulb", Vector3(0.30, 0.05, 0.50), head_pos + Vector3(0.0, -0.07, 0.0), bulb_mat)
	bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	if with_light:
		var spot := SpotLight3D.new()
		spot.light_color = config.lamp_bulb_color
		spot.light_energy = config.lamp_spot_energy
		spot.spot_range = config.lamp_spot_range
		spot.spot_angle = config.lamp_spot_angle
		spot.spot_attenuation = 1.3
		spot.light_volumetric_fog_energy = config.lamp_volumetric_energy
		spot.shadow_enabled = false
		spot.distance_fade_enabled = true
		spot.distance_fade_begin = 58.0
		spot.distance_fade_length = 28.0
		spot.position = head_pos + Vector3(0.0, -0.18, 0.0)
		spot.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
		lamp.add_child(spot)


func _build_hazard_beacon(parent: Node3D, pos: Vector3, metal_mat: Material) -> void:
	_add_box_visual(parent, "BeaconStem", Vector3(0.10, 0.24, 0.10), pos + Vector3(0.0, -0.10, 0.0), metal_mat)
	var sp := MeshInstance3D.new()
	var sm := SphereMesh.new()
	sm.radius = 0.095
	sm.height = 0.19
	sp.mesh = sm
	var bm := StandardMaterial3D.new()
	bm.albedo_color = config.beacon_color
	bm.emission_enabled = true
	bm.emission = config.beacon_color
	bm.emission_energy_multiplier = config.beacon_emission_energy
	sp.material_override = bm
	sp.position = pos + Vector3(0.0, 0.06, 0.0)
	parent.add_child(sp)
	_beacon_meshes.append(sp)

	var light := OmniLight3D.new()
	light.light_color = config.beacon_color
	light.light_energy = config.beacon_omni_energy
	light.omni_range = config.beacon_omni_range
	light.omni_attenuation = 1.6
	light.shadow_enabled = false
	light.distance_fade_enabled = true
	light.distance_fade_begin = 42.0
	light.distance_fade_length = 18.0
	light.position = pos + Vector3(0.0, 0.25, 0.0)
	parent.add_child(light)
	_beacon_lights.append(light)


func _add_flood_wash(parent: Node3D, origin: Vector3, target: Vector3) -> void:
	var spot := SpotLight3D.new()
	spot.light_color = Color(0.86, 0.91, 1.0, 1.0)
	spot.light_energy = 2.6
	spot.spot_range = 20.0
	spot.spot_angle = 44.0
	spot.spot_attenuation = 1.6
	spot.light_volumetric_fog_energy = 1.2
	spot.shadow_enabled = false
	spot.position = origin
	parent.add_child(spot)
	spot.look_at(target, Vector3.UP)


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
	rng.seed = config.skyline_seed

	for i in range(count):
		var ring_t := float(i) / float(maxi(count, 1))
		var is_outer := (i % 2 == 1)
		var base_angle := ring_t * TAU + rng.randf_range(-0.045, 0.045)
		var radius := rng.randf_range(config.skyline_mid_radius, config.skyline_outer_radius) if is_outer else rng.randf_range(config.skyline_inner_radius, config.skyline_mid_radius)
		var w := rng.randf_range(16.0, 38.0)
		var d := rng.randf_range(16.0, 38.0)
		var h := rng.randf_range(config.skyline_min_height, config.skyline_max_height)
		if is_outer:
			h *= rng.randf_range(1.05, 1.38)
		var pos := Vector3(cos(base_angle) * radius, h * 0.5 - 0.5, sin(base_angle) * radius)
		var yaw := rng.randf_range(-0.35, 0.35)
		var basis := Basis.from_euler(Vector3(0.0, yaw, 0.0)).scaled(Vector3(w, h, d))
		mm.set_instance_transform(i, Transform3D(basis, pos))
		mm.set_instance_custom_data(i, Color(rng.randf() * 100.0, 0.0, 0.0, 1.0))

	mm_node.multimesh = mm


func _make_soft_radial_tex() -> GradientTexture2D:
	var g := Gradient.new()
	g.set_color(0, Color(1.0, 1.0, 1.0, 0.9))
	g.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	g.add_point(0.32, Color(1.0, 1.0, 1.0, 0.42))
	var tex := GradientTexture2D.new()
	tex.gradient = g
	tex.fill = GradientTexture2D.FILL_RADIAL
	tex.fill_from = Vector2(0.5, 0.5)
	tex.fill_to = Vector2(0.5, 0.0)
	tex.width = 64
	tex.height = 64
	return tex


func _build_atmosphere_particles() -> void:
	var fx_root := Node3D.new()
	fx_root.name = "AtmosphereFX"
	add_child(fx_root)

	var soft_disc := _make_soft_radial_tex()

	# 1. Four NYC manhole steam plumes catching sodium streetlamps (soft radial alpha, zero square edges!).
	var steam_positions: Array[Vector3] = [
		Vector3(-3.2, 0.12, -5.0),
		Vector3(4.4, 0.12, -14.5),
		Vector3(-4.8, 0.12, 12.6),
		Vector3(14.0, 0.12, 2.8),
	]
	var steam_quad := QuadMesh.new()
	steam_quad.size = Vector2(1.8, 1.8)
	var steam_mat := StandardMaterial3D.new()
	steam_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	steam_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	steam_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	steam_mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	steam_mat.albedo_texture = soft_disc
	steam_mat.albedo_color = Color(0.68, 0.72, 0.80, 0.16)
	steam_mat.vertex_color_use_as_albedo = true
	steam_quad.material = steam_mat

	var steam_proc := ParticleProcessMaterial.new()
	steam_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	steam_proc.emission_sphere_radius = 0.42
	steam_proc.direction = Vector3(0.18, 1.0, 0.08)
	steam_proc.spread = 22.0
	steam_proc.initial_velocity_min = 0.9
	steam_proc.initial_velocity_max = 1.9
	steam_proc.gravity = Vector3(0.08, 0.25, 0.0)
	steam_proc.scale_min = 0.85
	steam_proc.scale_max = 2.4
	var grad := Gradient.new()
	grad.set_color(0, Color(1.0, 1.0, 1.0, 0.0))
	grad.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	grad.add_point(0.24, Color(1.0, 1.0, 1.0, 0.58))
	var grad_tex := GradientTexture1D.new()
	grad_tex.gradient = grad
	steam_proc.color_ramp = grad_tex

	for i in range(steam_positions.size()):
		var p := GPUParticles3D.new()
		p.name = "SteamVent_%d" % i
		p.position = steam_positions[i]
		p.amount = config.steam_particle_count
		p.lifetime = 3.2
		p.preprocess = 1.6
		p.process_material = steam_proc
		p.draw_pass_1 = steam_quad
		p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		fx_root.add_child(p)

	# 2. Fine slanted dusk rain streaks following player area.
	var rain_box := BoxMesh.new()
	rain_box.size = Vector3(0.006, 0.78, 0.006)
	var rain_mat := StandardMaterial3D.new()
	rain_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	rain_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	rain_mat.albedo_color = Color(0.76, 0.84, 0.96, 0.17)
	rain_box.material = rain_mat

	var rain_proc := ParticleProcessMaterial.new()
	rain_proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	rain_proc.emission_box_extents = Vector3(config.rain_area_half_extent, config.rain_fall_height * 0.45, config.rain_area_half_extent)
	rain_proc.direction = Vector3(0.08, -1.0, 0.04)
	rain_proc.spread = 3.0
	rain_proc.initial_velocity_min = 19.0
	rain_proc.initial_velocity_max = 26.0
	rain_proc.gravity = Vector3.ZERO

	_rain_particles = GPUParticles3D.new()
	_rain_particles.name = "DuskRain"
	_rain_particles.amount = config.rain_particle_count
	_rain_particles.lifetime = 1.2
	_rain_particles.preprocess = 0.8
	_rain_particles.visibility_aabb = AABB(Vector3(-42.0, -24.0, -42.0), Vector3(84.0, 48.0, 84.0))
	_rain_particles.process_material = rain_proc
	_rain_particles.draw_pass_1 = rain_box
	_rain_particles.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_rain_particles.position = Vector3(0.0, config.rain_fall_height * 0.5, 0.0)
	fx_root.add_child(_rain_particles)
	_apply_rain_comfort_scale()
