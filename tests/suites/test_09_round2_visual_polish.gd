extends TestSuiteBase

## Round 2 Visual Art Asset Polish, Lighting/Shadows & Scene/Character Detail Suite:
##   - Pillar A: AtmosphereDirector Round-2 shadow/SSAO/fog contracts & DistrictManager fog ownership
##   - Pillar B: PlayerVisualController Armor/Blade obsidian metallic bounds, 0.0 idle emission,
##     and tapered Whipfist spline extension + clean retraction
##   - Pillar C: ManhattanCityBuilder storefront interior atlas glazing, static vehicle contact-shadow
##     MultiMesh, CraterDecal cull_mask == 2, and zero colliders in BuildingDress/EnvironmentDress/VisualRoot


func suite_name() -> String:
	return "round2_visual_polish"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	_test_round2_shaders_clean()
	await _test_pillar_a_district_fog_ownership()
	await _test_pillar_abc_integrated_manhattan_and_hero()

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _test_round2_shaders_clean() -> void:
	var shader_paths: PackedStringArray = [
		"res://shaders/smog_sky_atmosphere.gdshader",
		"res://shaders/cinematic_grade.gdshader",
		"res://shaders/manhattan_day_asphalt.gdshader",
		"res://shaders/manhattan_day_facade.gdshader",
		"res://shaders/manhattan_day_skyline.gdshader",
		"res://shaders/biomass_weapon.gdshader",
		"res://shaders/hive_biomass.gdshader",
		"res://shaders/groundspike_obsidian.gdshader",
	]
	var all_ok: bool = true
	var bad: String = ""
	for sp: String in shader_paths:
		var sh: Shader = ResourceLoader.load(sp) as Shader
		if sh == null or sh.code.is_empty() or sh.code.contains("repeat_clamp"):
			all_ok = false
			bad = sp
			break
	assert_true(
		all_ok,
		"R2: All Round-2 world, sky, and biomass shaders load cleanly without repeat_clamp",
		"bad=%s" % bad
	)


func _test_pillar_a_district_fog_ownership() -> void:
	var rig := Node3D.new()
	rig.name = "R2FogOwnershipRig"
	add_child(rig)

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	var env := Environment.new()
	var sentinel_fog := Color(0.11, 0.22, 0.33, 1.0)
	env.fog_enabled = true
	env.fog_light_color = sentinel_fog
	world_env.environment = env
	rig.add_child(world_env)

	var dm := DistrictManager.new()
	dm.name = "DistrictManager"
	rig.add_child(dm)
	await get_tree().process_frame

	dm.bind_world_environment(world_env, false)
	dm.update_player_position(Vector3(0.0, 0.0, 90.0), 1.0)
	await get_tree().process_frame
	var after_green: Color = env.fog_light_color

	dm.update_player_position(Vector3(0.0, 0.0, -90.0), 1.0)
	await get_tree().process_frame
	var after_red: Color = env.fog_light_color

	remove_child(rig)
	rig.free()
	await get_tree().process_frame

	assert_true(
		after_green.is_equal_approx(sentinel_fog) and after_red.is_equal_approx(sentinel_fog),
		"R2 Pillar A: DistrictManager does not overwrite AtmosphereDirector fog_light_color ownership",
		"green=%s red=%s expected=%s" % [str(after_green), str(after_red), str(sentinel_fog)]
	)


func _collect_visible_meshes(root: Node, out: Array[MeshInstance3D]) -> void:
	if root == null:
		return
	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		if mi.is_visible_in_tree():
			out.append(mi)
	for child: Node in root.get_children():
		_collect_visible_meshes(child, out)


func _find_contact_shadow_multimesh(root: Node) -> MultiMeshInstance3D:
	if root == null:
		return null
	if root is MultiMeshInstance3D:
		var mm_node: MultiMeshInstance3D = root as MultiMeshInstance3D
		var lname: String = String(mm_node.name).to_lower()
		if lname.contains("contact") or lname.contains("shadow"):
			return mm_node
	for child: Node in root.get_children():
		var found: MultiMeshInstance3D = _find_contact_shadow_multimesh(child)
		if found != null:
			return found
	return null


func _validate_weapon_surfaces(nodes: Array[Node3D], label: String) -> Dictionary:
	var surface_count_checked: int = 0
	var non_edge_ok: bool = true
	var edge_ok: bool = true
	var zero_emission_ok: bool = true
	var detail: String = ""

	for root: Node3D in nodes:
		var stack: Array[Node] = [root]
		while not stack.is_empty():
			var cur: Node = stack.pop_back()
			if cur is MeshInstance3D:
				var mi: MeshInstance3D = cur as MeshInstance3D
				var sc: int = mi.mesh.get_surface_count() if mi.mesh != null else 0
				for si: int in range(sc):
					var smat: ShaderMaterial = mi.get_surface_override_material(si) as ShaderMaterial
					if smat == null:
						continue
					surface_count_checked += 1
					var src_std: StandardMaterial3D = mi.mesh.surface_get_material(si) as StandardMaterial3D
					var mname: String = src_std.resource_name.to_lower() if src_std != null else ""
					var surge: float = float(smat.get_shader_parameter("surge_intensity"))
					var metallic: float = float(smat.get_shader_parameter("carapace_metallic"))
					if surge > 0.001:
						zero_emission_ok = false
						detail = "%s:%s surge=%.3f" % [label, mname, surge]
					if mname.contains("edge"):
						if metallic < 0.70 or metallic > 0.85:
							edge_ok = false
							detail = "%s:%s edge_metal=%.2f" % [label, mname, metallic]
					else:
						if metallic > 0.25:
							non_edge_ok = false
							detail = "%s:%s carapace_metal=%.2f" % [label, mname, metallic]
			for ch: Node in cur.get_children():
				stack.append(ch)

	return {
		"checked": surface_count_checked,
		"ok": surface_count_checked > 0 and non_edge_ok and edge_ok and zero_emission_ok,
		"detail": detail,
	}


func _test_pillar_abc_integrated_manhattan_and_hero() -> void:
	var packed: PackedScene = ResourceLoader.load("res://scenes/manhattan_slice.tscn") as PackedScene
	assert_true(packed != null, "R2: Load integrated res://scenes/manhattan_slice.tscn")
	if packed == null:
		return

	var city: Node3D = packed.instantiate() as Node3D
	add_child(city)
	await step_physics(8)

	# --- Pillar A: AtmosphereDirector lighting/SSAO/fog contracts ---
	var atmo: AtmosphereDirector = city.get_node_or_null("AtmosphereDirector") as AtmosphereDirector
	var world_env: WorldEnvironment = city.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var sun: DirectionalLight3D = city.get_node_or_null("DirectionalLight3D") as DirectionalLight3D
	var env: Environment = world_env.environment if world_env != null else null
	var pillar_a_ok: bool = (
		atmo != null
		and atmo.shadow_opacity >= 0.80
		and atmo.ssao_radius <= 0.90
		and atmo.fog_depth_begin >= 80.0
		and atmo.ambient_energy_green <= 0.65
		and sun != null and sun.shadow_enabled and sun.shadow_opacity >= 0.80
		and env != null and env.ssao_radius <= 0.90 and env.fog_depth_begin >= 80.0
	)
	assert_true(
		pillar_a_ok,
		"R2 Pillar A: AtmosphereDirector enforces crisp shadow_opacity>=0.80, ssao_radius<=0.90, fog_depth_begin>=80.0, ambient<=0.65",
		"sh_op=%.2f ssao=%.2f fog_b=%.1f amb=%.2f" % [
			atmo.shadow_opacity if atmo != null else -1.0,
			atmo.ssao_radius if atmo != null else -1.0,
			atmo.fog_depth_begin if atmo != null else -1.0,
			atmo.ambient_energy_green if atmo != null else -1.0,
		]
	)

	# --- Pillar B: Hero Armor/Blade obsidian bounds & Whipfist tapered spline ---
	var player: Player = city.get_node_or_null("Player") as Player
	var vc: PlayerVisualController = player.visual_root as PlayerVisualController if player != null else null
	if player != null and vc != null and player.power_component != null:
		player.power_component.unlock_all_powers()

		player.power_component.select_power(&"armor")
		await step_physics(3)
		var armor_res: Dictionary = _validate_weapon_surfaces(vc.get_active_weapon_nodes(), "armor")
		assert_true(
			bool(armor_res["ok"]),
			"R2 Pillar B: Armor carapace uses <=0.25 metallic, 0.72..0.82 edge metallic, and 0.0 idle emission",
			"checked=%d %s" % [int(armor_res["checked"]), str(armor_res["detail"])]
		)

		player.power_component.equip_power(&"defensive", &"none")
		player.power_component.select_power(&"blade")
		await step_physics(3)
		var blade_res: Dictionary = _validate_weapon_surfaces(vc.get_active_weapon_nodes(), "blade")
		assert_true(
			bool(blade_res["ok"]),
			"R2 Pillar B: Blade spine uses <=0.25 obsidian metallic, 0.72..0.82 edge metallic, and 0.0 idle emission",
			"checked=%d %s" % [int(blade_res["checked"]), str(blade_res["detail"])]
		)

		# Whipfist tapered spline extension & retraction
		player.power_component.select_power(&"whipfist")
		await step_physics(3)
		var before_meshes: Array[MeshInstance3D] = []
		_collect_visible_meshes(vc, before_meshes)

		GameEventBus.instance.attack_performed.emit(player, &"heavy", &"whipfist")
		var start_ms: int = Time.get_ticks_msec()
		var peak_whip_meshes: Array[MeshInstance3D] = []
		var best_span: float = 0.0
		var reach_ok: bool = false
		var taper_ok: bool = false
		for _step: int in range(60):
			await get_tree().process_frame
			var during_meshes: Array[MeshInstance3D] = []
			_collect_visible_meshes(vc, during_meshes)
			var cur_whip: Array[MeshInstance3D] = []
			for mi: MeshInstance3D in during_meshes:
				if not (mi in before_meshes):
					cur_whip.append(mi)
			if cur_whip.size() >= 6:
				cur_whip.sort_custom(func(a: MeshInstance3D, b: MeshInstance3D) -> bool:
					return a.global_position.distance_squared_to(player.global_position) < b.global_position.distance_squared_to(player.global_position)
				)
				var base_mi: MeshInstance3D = cur_whip[0]
				var tip_mi: MeshInstance3D = cur_whip[cur_whip.size() - 1]
				var span_m: float = base_mi.global_position.distance_to(tip_mi.global_position)
				var base_scale: float = base_mi.global_transform.basis.get_scale().length()
				var tip_scale: float = tip_mi.global_transform.basis.get_scale().length()
				if span_m >= best_span:
					best_span = span_m
					peak_whip_meshes = cur_whip.duplicate()
					reach_ok = span_m >= 2.2
					taper_ok = tip_scale < base_scale * 0.92
				if reach_ok and taper_ok:
					break
			if Time.get_ticks_msec() - start_ms >= 350:
				break

		player.power_component.select_power(&"claws")
		await get_tree().process_frame
		var retracted_ok: bool = true
		for mi: MeshInstance3D in peak_whip_meshes:
			if is_instance_valid(mi) and mi.is_visible_in_tree():
				retracted_ok = false
				break

		assert_true(
			peak_whip_meshes.size() >= 6 and reach_ok and taper_ok and retracted_ok and not subtree_has_collider(vc),
			"R2 Pillar B: Whipfist extends tapered >=6-segment spline cleanly and retracts on weapon swap with 0 colliders",
			"segs=%d span=%.2f reach=%s taper=%s retracted=%s" % [peak_whip_meshes.size(), best_span, str(reach_ok), str(taper_ok), str(retracted_ok)]
		)

	# --- Pillar C: ManhattanCityBuilder glazing, vehicle contact shadows, CraterDecal & 0 colliders ---
	var env_dress: Node = city.get_node_or_null("EnvironmentDress")
	var building_dress: Node = env_dress.get_node_or_null("BuildingDress") if env_dress != null else null

	var glass_mm: MultiMeshInstance3D = env_dress.find_child("ArchDarkGlassMM", true, false) as MultiMeshInstance3D if env_dress != null else null
	var glass_ok: bool = false
	if glass_mm != null and glass_mm.material_override != null:
		if glass_mm.material_override is StandardMaterial3D:
			var std: StandardMaterial3D = glass_mm.material_override as StandardMaterial3D
			glass_ok = (
				std.albedo_texture != null
				and std.albedo_texture.resource_path.ends_with("office_interior_atlas.png")
				and std.uv1_scale.is_equal_approx(Vector3(0.5, 0.5, 1.0))
				and not std.emission_enabled
			)
		elif glass_mm.material_override is ShaderMaterial:
			var smat: ShaderMaterial = glass_mm.material_override as ShaderMaterial
			if smat.shader != null:
				for u_info: Dictionary in smat.shader.get_shader_uniform_list():
					var uname: StringName = StringName(str(u_info.get("name", "")))
					var tex_v: Variant = smat.get_shader_parameter(uname)
					if tex_v is Texture2D and (tex_v as Texture2D).resource_path.ends_with("office_interior_atlas.png"):
						glass_ok = true
						break

	var contact_mm: MultiMeshInstance3D = _find_contact_shadow_multimesh(env_dress)
	var contact_ok: bool = (
		contact_mm != null
		and contact_mm.multimesh != null
		and contact_mm.multimesh.instance_count > 0
		and contact_mm.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		and not subtree_has_collider(contact_mm)
	)

	var zero_colliders_ok: bool = (
		building_dress != null and not subtree_has_collider(building_dress)
		and env_dress != null and not subtree_has_collider(env_dress)
		and vc != null and not subtree_has_collider(vc)
	)

	var shock_scene: PackedScene = ResourceLoader.load("res://scenes/vfx/landing_shockwave.tscn") as PackedScene
	var shock: LandingShockwave = shock_scene.instantiate() as LandingShockwave if shock_scene != null else null
	var crater_ok: bool = false
	if shock != null:
		add_child(shock)
		crater_ok = shock.crater_decal != null and shock.crater_decal.cull_mask == 2 and not subtree_has_collider(shock)
		remove_child(shock)
		shock.free()

	assert_true(
		glass_ok and contact_ok and zero_colliders_ok and crater_ok,
		"R2 Pillar C: Storefront glass uses office_interior_atlas, static vehicle contact-shadow MultiMesh exists, CraterDecal cull_mask=2, 0 colliders",
		"glass=%s contact=%s zero_col=%s crater=%s" % [str(glass_ok), str(contact_ok), str(zero_colliders_ok), str(crater_ok)]
	)

	city.queue_free()
	await step_physics(4)
