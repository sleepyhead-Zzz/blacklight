extends TestSuiteBase

## Milestone M1 Black-Box Acceptance Suite:
## Verifies Viral (&"infected") and Thermal (&"thermal") Vision Modes:
##   - vision_highlight.gdshader & cinematic_grade.gdshader compile/load cleanly without repeat_clamp
##   - AtmosphereDirector initializes _grade_mat headlessly and updates vision_mode (0/1/2)
##   - &"infected" highlights &"faction_infected" / &"hive" (and muted &"player"), excluding
##     BiomassTrail, GPUParticles3D, Decal, and untagged/Aegis/Civilian geometry
##   - &"thermal" highlights ONLY living entities (Aegis, civilian, infected, hive, player)
##     and hot vehicle bodies/engines obeying §3.4 precedence, while STRICTLY EXCLUDING cold static
##     structures (military_base watchtowers/barriers, viral_detector gates, military_structure, buildings)
##   - vision_highlight.gdshader supports smoke/thin-occlusion readability (elevated render_priority & rim)
##   - &"normal" and _exit_tree() clear all material_overlay & shader refs safely
##   - comfort_mode_toggled(true) attenuates vision pulse/grain by comfort_attenuation


func suite_name() -> String:
	return "blacklight_parity_m1_vision"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	_test_vision_shaders_load_cleanly()
	await _test_atmosphere_director_vision_modes_and_cleanup()

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _test_vision_shaders_load_cleanly() -> void:
	var grade_sh: Shader = ResourceLoader.load("res://shaders/cinematic_grade.gdshader") as Shader
	var hl_sh: Shader = ResourceLoader.load("res://shaders/vision_highlight.gdshader") as Shader

	var grade_ok: bool = (
		grade_sh != null
		and not grade_sh.code.is_empty()
		and not grade_sh.code.contains("repeat_clamp")
		and grade_sh.code.contains("vision_mode")
	)
	var hl_ok: bool = (
		hl_sh != null
		and not hl_sh.code.is_empty()
		and not hl_sh.code.contains("repeat_clamp")
		and hl_sh.code.contains("highlight_color")
		and hl_sh.code.contains("comfort_scale")
		and hl_sh.code.contains("smoke_pierce_rim")
	)
	assert_true(
		grade_ok and hl_ok,
		"M1: cinematic_grade.gdshader and vision_highlight.gdshader load cleanly without repeat_clamp",
		"grade_ok=%s hl_ok=%s" % [str(grade_ok), str(hl_ok)]
	)


func _make_tagged_actor(root: Node, actor_name: String, groups: Array[StringName]) -> Dictionary:
	var actor := Node3D.new()
	actor.name = actor_name
	for grp: StringName in groups:
		actor.add_to_group(grp)
	var mesh_inst := MeshInstance3D.new()
	mesh_inst.name = actor_name + "_Mesh"
	mesh_inst.mesh = BoxMesh.new()
	actor.add_child(mesh_inst)
	root.add_child(actor)
	return {"actor": actor, "mesh": mesh_inst}


func _get_overlay_color(mesh_inst: MeshInstance3D) -> Color:
	if mesh_inst == null or mesh_inst.material_overlay == null:
		return Color(-1.0, -1.0, -1.0, -1.0)
	var smat: ShaderMaterial = mesh_inst.material_overlay as ShaderMaterial
	if smat == null:
		return Color(-1.0, -1.0, -1.0, -1.0)
	var col_v: Variant = smat.get_shader_parameter("highlight_color")
	if col_v is Color:
		return col_v as Color
	if col_v is Vector3:
		var v3: Vector3 = col_v as Vector3
		return Color(v3.x, v3.y, v3.z, 1.0)
	return Color(-1.0, -1.0, -1.0, -1.0)


func _get_overlay_comfort(mesh_inst: MeshInstance3D) -> float:
	if mesh_inst == null or mesh_inst.material_overlay == null:
		return -1.0
	var smat: ShaderMaterial = mesh_inst.material_overlay as ShaderMaterial
	if smat == null:
		return -1.0
	return float(smat.get_shader_parameter("comfort_scale"))


func _test_atmosphere_director_vision_modes_and_cleanup() -> void:
	var rig := Node3D.new()
	rig.name = "M1VisionTestRig"
	add_child(rig)

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = Environment.new()
	rig.add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.name = "DirectionalLight3D"
	rig.add_child(sun)

	# Create tagged domain actors + exclusions BEFORE AtmosphereDirector _ready/sync.
	var player_pair: Dictionary = _make_tagged_actor(rig, "PlayerActor", [&"player", &"faction_player"])
	var player_node: Node3D = player_pair["actor"] as Node3D
	var player_mesh: MeshInstance3D = player_pair["mesh"] as MeshInstance3D

	var infected_pair: Dictionary = _make_tagged_actor(rig, "InfectedActor", [&"faction_infected"])
	var infected_node: Node3D = infected_pair["actor"] as Node3D
	var infected_mesh: MeshInstance3D = infected_pair["mesh"] as MeshInstance3D

	# Excluded node types inside player & infected subtrees:
	var trail := BiomassTrail.new()
	trail.name = "ExcludedBiomassTrail"
	player_node.add_child(trail)

	var particles := GPUParticles3D.new()
	particles.name = "ExcludedParticles"
	infected_node.add_child(particles)

	var decal := Decal.new()
	decal.name = "ExcludedDecal"
	infected_node.add_child(decal)

	var hive_pair: Dictionary = _make_tagged_actor(rig, "HiveLandmark", [&"hive"])
	var hive_mesh: MeshInstance3D = hive_pair["mesh"] as MeshInstance3D

	var bw_pair: Dictionary = _make_tagged_actor(rig, "AegisActor", [&"faction_aegis"])
	var bw_mesh: MeshInstance3D = bw_pair["mesh"] as MeshInstance3D

	var base_pair: Dictionary = _make_tagged_actor(rig, "MilitaryBaseLandmark", [&"military_base"])
	var base_mesh: MeshInstance3D = base_pair["mesh"] as MeshInstance3D

	var detector_pair: Dictionary = _make_tagged_actor(rig, "ViralDetectorProp", [&"viral_detector"])
	var detector_mesh: MeshInstance3D = detector_pair["mesh"] as MeshInstance3D

	var barrier_pair: Dictionary = _make_tagged_actor(rig, "ConcreteBarrierProp", [&"military_structure", &"faction_aegis"])
	var barrier_mesh: MeshInstance3D = barrier_pair["mesh"] as MeshInstance3D

	var carrier_pair: Dictionary = _make_tagged_actor(rig, "ViralCarrierActor", [&"viral_carrier"])
	var carrier_mesh: MeshInstance3D = carrier_pair["mesh"] as MeshInstance3D

	var veh_pair: Dictionary = _make_tagged_actor(rig, "TankVehicle", [&"vehicle"])
	var veh_mesh: MeshInstance3D = veh_pair["mesh"] as MeshInstance3D

	var hijacked_veh_pair: Dictionary = _make_tagged_actor(rig, "HijackedVehicle", [&"vehicle", &"faction_player"])
	var hijacked_veh_mesh: MeshInstance3D = hijacked_veh_pair["mesh"] as MeshInstance3D

	var civ_pair: Dictionary = _make_tagged_actor(rig, "CivilianActor", [&"faction_civilian"])
	var civ_mesh: MeshInstance3D = civ_pair["mesh"] as MeshInstance3D

	var building_pair: Dictionary = _make_tagged_actor(rig, "UntaggedBuilding", [])
	var building_mesh: MeshInstance3D = building_pair["mesh"] as MeshInstance3D

	var director := AtmosphereDirector.new()
	director.name = "AtmosphereDirector"
	director.world_environment_path = NodePath("../WorldEnvironment")
	director.sun_light_path = NodePath("../DirectionalLight3D")
	director.enable_post_grade = true
	rig.add_child(director)

	await get_tree().process_frame

	# 1. Headless _grade_mat initialization & normal mode = 0
	var grade_mat_init: bool = director._grade_mat != null and director._grade_mat.shader != null
	var mode_0: int = int(director._grade_mat.get_shader_parameter("vision_mode")) if grade_mat_init else -1
	assert_true(
		grade_mat_init and mode_0 == 0,
		"M1: AtmosphereDirector initializes _grade_mat in headless mode with vision_mode == 0",
		"init=%s mode=%d" % [str(grade_mat_init), mode_0]
	)

	# 2. Switch to &"infected"
	var bus: GameEventBus = GameEventBus.instance
	bus.vision_mode_changed.emit(&"infected")
	await get_tree().process_frame

	var mode_1: int = int(director._grade_mat.get_shader_parameter("vision_mode")) if director._grade_mat != null else -1
	var inf_overlay_ok: bool = (
		infected_mesh.material_overlay is ShaderMaterial
		and hive_mesh.material_overlay is ShaderMaterial
		and carrier_mesh.material_overlay is ShaderMaterial
		and player_mesh.material_overlay is ShaderMaterial
	)
	var inf_non_targets_clean: bool = (
		bw_mesh.material_overlay == null
		and base_mesh.material_overlay == null
		and detector_mesh.material_overlay == null
		and barrier_mesh.material_overlay == null
		and veh_mesh.material_overlay == null
		and civ_mesh.material_overlay == null
		and building_mesh.material_overlay == null
	)
	var inf_exclusions_clean: bool = (
		trail.material_overlay == null
		and particles.material_overlay == null
	)
	var inf_color: Color = _get_overlay_color(infected_mesh)
	var player_inf_color: Color = _get_overlay_color(player_mesh)
	assert_true(
		mode_1 == 1 and inf_overlay_ok and inf_non_targets_clean and inf_exclusions_clean
		and inf_color.r > 1.0 and inf_color.r > player_inf_color.r,
		"M1: &'infected' updates vision_mode=1, highlights infected/hive/player, excludes trails/particles/non-infected",
		"mode=%d hl=%s clean=%s excl=%s inf_col=%s p_col=%s" % [
			mode_1, str(inf_overlay_ok), str(inf_non_targets_clean), str(inf_exclusions_clean),
			str(inf_color), str(player_inf_color)
		]
	)

	# 3. Switch to &"thermal" + verify living/hot-vehicle whitelist, precedence & STRICT cold-structure exclusion
	bus.vision_mode_changed.emit(&"thermal")
	await get_tree().process_frame

	var mode_2: int = int(director._grade_mat.get_shader_parameter("vision_mode")) if director._grade_mat != null else -1
	var thermal_living_and_vehicles_ok: bool = (
		bw_mesh.material_overlay is ShaderMaterial
		and veh_mesh.material_overlay is ShaderMaterial
		and civ_mesh.material_overlay is ShaderMaterial
		and infected_mesh.material_overlay is ShaderMaterial
		and hive_mesh.material_overlay is ShaderMaterial
		and player_mesh.material_overlay is ShaderMaterial
		and hijacked_veh_mesh.material_overlay is ShaderMaterial
	)
	var thermal_cold_structures_excluded: bool = (
		base_mesh.material_overlay == null
		and detector_mesh.material_overlay == null
		and barrier_mesh.material_overlay == null
		and building_mesh.material_overlay == null
		and trail.material_overlay == null
		and particles.material_overlay == null
	)
	var smoke_pierce_priority_ok: bool = (
		bw_mesh.material_overlay is ShaderMaterial
		and (bw_mesh.material_overlay as ShaderMaterial).render_priority > 0
	)
	var col_player: Color = _get_overlay_color(player_mesh)
	var col_hijacked: Color = _get_overlay_color(hijacked_veh_mesh)
	var col_veh: Color = _get_overlay_color(veh_mesh)
	var col_bw: Color = _get_overlay_color(bw_mesh)
	var col_civ: Color = _get_overlay_color(civ_mesh)
	var precedence_ok: bool = (
		col_hijacked.is_equal_approx(col_player)
		and not col_hijacked.is_equal_approx(col_veh)
		and col_bw.r > col_civ.r
	)
	assert_true(
		mode_2 == 2 and thermal_living_and_vehicles_ok and thermal_cold_structures_excluded and smoke_pierce_priority_ok and precedence_ok,
		"M1: &'thermal' highlights living entities & hot vehicles with smoke-pierce priority while strictly excluding cold military structures/detectors/buildings",
		"mode=%d hot=%s cold_excl=%s smoke_prio=%s prec=%s base=%s det=%s bar=%s" % [
			mode_2, str(thermal_living_and_vehicles_ok), str(thermal_cold_structures_excluded),
			str(smoke_pierce_priority_ok), str(precedence_ok),
			str(base_mesh.material_overlay == null), str(detector_mesh.material_overlay == null), str(barrier_mesh.material_overlay == null)
		]
	)

	# 4. Comfort Mode attenuation
	bus.comfort_mode_toggled.emit(true)
	await get_tree().process_frame
	var grade_comfort: float = float(director._grade_mat.get_shader_parameter("comfort_scale")) if director._grade_mat != null else -1.0
	var mesh_comfort: float = _get_overlay_comfort(bw_mesh)
	bus.comfort_mode_toggled.emit(false)
	await get_tree().process_frame
	var grade_restored: float = float(director._grade_mat.get_shader_parameter("comfort_scale")) if director._grade_mat != null else -1.0
	assert_true(
		is_equal_approx(grade_comfort, director.comfort_attenuation)
		and is_equal_approx(mesh_comfort, director.comfort_attenuation)
		and is_equal_approx(grade_restored, 1.0),
		"M1: comfort_mode_toggled attenuates _grade_mat & vision overlays by comfort_attenuation",
		"grade_comfort=%.2f mesh_comfort=%.2f restored=%.2f" % [grade_comfort, mesh_comfort, grade_restored]
	)

	# 5. &"normal" restores all material_overlay to null
	bus.vision_mode_changed.emit(&"normal")
	await get_tree().process_frame
	var normal_mode: int = int(director._grade_mat.get_shader_parameter("vision_mode")) if director._grade_mat != null else -1
	var cleared_normal: bool = (
		player_mesh.material_overlay == null
		and infected_mesh.material_overlay == null
		and hive_mesh.material_overlay == null
		and bw_mesh.material_overlay == null
		and veh_mesh.material_overlay == null
		and civ_mesh.material_overlay == null
	)
	assert_true(
		normal_mode == 0 and cleared_normal,
		"M1: &'normal' clears all material_overlay assignments and resets vision_mode=0",
		"mode=%d cleared=%s" % [normal_mode, str(cleared_normal)]
	)

	# 6. _exit_tree() safety even if a tracked node was freed while active
	bus.vision_mode_changed.emit(&"thermal")
	await get_tree().process_frame
	var grade_mat_ref: ShaderMaterial = director._grade_mat
	var civ_node: Node = civ_pair["actor"] as Node
	rig.remove_child(civ_node)
	civ_node.free()
	rig.remove_child(director)
	director.free()
	await get_tree().process_frame

	var cleaned_on_exit: bool = (
		grade_mat_ref != null
		and grade_mat_ref.shader == null
		and bw_mesh.material_overlay == null
		and infected_mesh.material_overlay == null
		and player_mesh.material_overlay == null
	)
	assert_true(
		cleaned_on_exit,
		"M1: AtmosphereDirector._exit_tree() safely clears material_overlay and shader refs with zero leaks",
		"cleaned=%s" % str(cleaned_on_exit)
	)

	rig.queue_free()
	await get_tree().process_frame
