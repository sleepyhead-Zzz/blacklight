extends TestSuiteBase

## WS5 (Wave 5C + Wave 1 Render/VFX Calibration) Headless Verification Suite:
##   - Shaders: physical asphalt albedo (0.06-0.11), slimmed smog sky (<=10 octaves, no TIME),
##     branch-sampled facade textures, de-neonized tendril, zero-emission obsidian spikes
##   - Soft-feathered VFX sprites & upgraded turbulent charcoal+fire burning_wreck_smoke.tscn
##   - LandingShockwave: zero screenshot-hack offsets (<=0.15m), low-profile flat asphalt chips,
##     zero-leak _exit_tree() teardown
##   - BiomassTendrils: 8/8 binding on BOTH Rigify DEF-* and Mixamo rigs, 0.0 idle/move/sprint/wall/glide,
##     clean flare (>0.5) on AirDash/Consume/Devastator/extreme heavy land, zero-leak teardown
##   - CombatVfxSpawner: cached/pooled shared materials/gradients/quad meshes (0 per-hit allocs) + max_active_vfx cap


func suite_name() -> String:
	return "test_05c_vfx_shaders"


func run_suite() -> void:
	_test_shaders_valid_and_art_bible_clean()
	_test_vfx_textures_soft_feathered()
	_test_burning_wreck_smoke_scene_contract()
	_test_upgraded_landing_shockwave_contract()
	await _test_biomass_tendrils_dual_rig_and_flares()
	await _test_combat_vfx_spawner_signals_pooling_and_cleanup()


func _test_shaders_valid_and_art_bible_clean() -> void:
	var shader_paths: PackedStringArray = [
		"res://shaders/biomass_weapon.gdshader",
		"res://shaders/groundspike_obsidian.gdshader",
		"res://shaders/hive_biomass.gdshader",
		"res://shaders/smog_sky_atmosphere.gdshader",
		"res://shaders/biomass_tendril.gdshader",
		"res://shaders/biomass_trail.gdshader",
		"res://shaders/manhattan_day_asphalt.gdshader",
		"res://shaders/manhattan_day_facade.gdshader",
	]
	var all_loaded: bool = true
	var no_repeat_clamp: bool = true
	var bad_shader: String = ""
	for sp: String in shader_paths:
		var sh: Shader = ResourceLoader.load(sp) as Shader
		if sh == null or sh.code.is_empty():
			all_loaded = false
			bad_shader = sp
			break
		if sh.code.contains("repeat_clamp"):
			no_repeat_clamp = false
			bad_shader = sp
			break
	assert_true(
		all_loaded and no_repeat_clamp,
		"WS5: All 8 Prototype biomass/Manhattan/sky shaders load cleanly with zero repeat_clamp pitfalls",
		"failed=%s" % bad_shader
	)

	var tendril_sh: Shader = ResourceLoader.load("res://shaders/biomass_tendril.gdshader") as Shader
	var spike_sh: Shader = ResourceLoader.load("res://shaders/groundspike_obsidian.gdshader") as Shader
	var tendril_clean: bool = tendril_sh != null and not tendril_sh.code.contains("vec3(1.55")
	var spike_zero_em: bool = spike_sh != null and spike_sh.code.contains("EMISSION = vec3(0.0);")
	assert_true(
		tendril_clean and spike_zero_em,
		"WS5: biomass_tendril de-neonized and groundspike_obsidian enforces strictly zero emission",
		"tendril_clean=%s spike_zero_em=%s" % [str(tendril_clean), str(spike_zero_em)]
	)

	# Wave 1 shader calibration & perf contracts:
	var asphalt_sh: Shader = ResourceLoader.load("res://shaders/manhattan_day_asphalt.gdshader") as Shader
	var asphalt_calibrated: bool = (
		asphalt_sh != null
		and not asphalt_sh.code.contains("vec3(1.12, 1.13, 1.16)")
		and not asphalt_sh.code.contains("road_alb * 1.48")
		and asphalt_sh.code.contains("vec3(0.060)")
		and asphalt_sh.code.contains("vec3(0.110)")
	)
	var sky_sh: Shader = ResourceLoader.load("res://shaders/smog_sky_atmosphere.gdshader") as Shader
	var sky_slimmed: bool = (
		sky_sh != null
		and not sky_sh.code.contains("fbm5(")
		and not sky_sh.code.contains("TIME")
		and sky_sh.code.contains("fbm3(")
		and sky_sh.code.contains("infection_blend")
	)
	var facade_sh: Shader = ResourceLoader.load("res://shaders/manhattan_day_facade.gdshader") as Shader
	var facade_branched: bool = (
		facade_sh != null
		and facade_sh.code.contains("if (is_brick)")
		and facade_sh.code.contains("if (is_roof > 0.01)")
		and facade_sh.code.contains("EMISSION = vec3(0.0);")
	)
	assert_true(
		asphalt_calibrated and sky_slimmed and facade_branched,
		"WS5: Asphalt calibrated to 0.06-0.11 linear albedo, sky slimmed to <=10 octaves with no TIME thrash, facade branch-samples by style",
		"asphalt=%s sky=%s facade=%s" % [str(asphalt_calibrated), str(sky_slimmed), str(facade_branched)]
	)


func _test_vfx_textures_soft_feathered() -> void:
	var tex_paths: PackedStringArray = [
		"res://assets/textures/custom/vfx_smoke_puff.png",
		"res://assets/textures/custom/vfx_dust_cloud.png",
		"res://assets/textures/custom/vfx_fire_puff.png",
		"res://assets/textures/custom/vfx_slash_arc.png",
		"res://assets/textures/custom/vfx_blood_mist.png",
		"res://assets/textures/custom/vfx_chitin_fleck.png",
		"res://assets/textures/custom/vfx_muzzle_flash.png",
	]
	var all_soft: bool = true
	var detail: String = ""
	for tp: String in tex_paths:
		if not ResourceLoader.exists(tp):
			all_soft = false
			detail = "missing:%s" % tp
			break
		var tex: Texture2D = ResourceLoader.load(tp) as Texture2D
		if tex == null:
			all_soft = false
			detail = "unloadable:%s" % tp
			break
		var img: Image = tex.get_image()
		if img == null or img.get_width() < 64 or img.get_height() < 64:
			all_soft = false
			detail = "bad_img:%s" % tp
			break
		var c0: float = img.get_pixel(0, 0).a
		var c1: float = img.get_pixel(img.get_width() - 1, img.get_height() - 1).a
		if c0 > 0.05 or c1 > 0.05:
			all_soft = false
			detail = "hard_border:%s(a=%.3f,%.3f)" % [tp, c0, c1]
			break
	assert_true(
		all_soft,
		"WS5: All 7 custom VFX sprites load and enforce transparent soft-feathered borders (no square particles)",
		detail
	)


func _test_burning_wreck_smoke_scene_contract() -> void:
	var packed: PackedScene = ResourceLoader.load("res://scenes/vfx/burning_wreck_smoke.tscn") as PackedScene
	var inst: Node3D = packed.instantiate() as Node3D if packed != null else null
	if inst == null:
		assert_true(false, "WS5: Failed to instantiate burning_wreck_smoke.tscn")
		return

	var smoke_gp: GPUParticles3D = inst.get_node_or_null("SmokeColumn") as GPUParticles3D
	var fire_gp: GPUParticles3D = inst.get_node_or_null("BaseFlames") as GPUParticles3D
	var fire_glow: OmniLight3D = inst.get_node_or_null("FireGlow") as OmniLight3D

	var smoke_proc: ParticleProcessMaterial = smoke_gp.process_material as ParticleProcessMaterial if smoke_gp != null else null
	var smoke_ramp: GradientTexture1D = smoke_proc.color_ramp as GradientTexture1D if smoke_proc != null else null
	var smoke_grad: Gradient = smoke_ramp.gradient if smoke_ramp != null else null

	var not_pitch_black: bool = false
	var soft_faded_alpha: bool = false
	if smoke_grad != null and smoke_grad.get_point_count() >= 3:
		var mid_col: Color = smoke_grad.get_color(1)
		var end_a0: float = smoke_grad.get_color(0).a
		var end_a1: float = smoke_grad.get_color(smoke_grad.get_point_count() - 1).a
		not_pitch_black = mid_col.r >= 0.08 and mid_col.g >= 0.08 and mid_col.b >= 0.08 and mid_col.a <= 0.60
		soft_faded_alpha = end_a0 <= 0.01 and end_a1 <= 0.01

	var fire_ok: bool = (
		fire_gp != null
		and fire_gp.amount >= 20
		and fire_glow != null
		and not fire_glow.shadow_enabled
		and fire_glow.light_energy >= 1.2
		and not subtree_has_collider(inst)
	)
	assert_true(
		smoke_proc != null and smoke_proc.turbulence_enabled and not_pitch_black and soft_faded_alpha and fire_ok,
		"WS5: burning_wreck_smoke.tscn uses turbulent translucent charcoal-grey plume + warm orange fire core (no pitch-black opaque blob)",
		"not_black=%s soft_a=%s fire_ok=%s" % [str(not_pitch_black), str(soft_faded_alpha), str(fire_ok)]
	)
	inst.free()


func _test_upgraded_landing_shockwave_contract() -> void:
	var shock_scene: PackedScene = ResourceLoader.load("res://scenes/vfx/landing_shockwave.tscn") as PackedScene
	var inst: LandingShockwave = shock_scene.instantiate() as LandingShockwave if shock_scene != null else null
	if inst == null:
		assert_true(false, "WS5: Failed to instantiate landing_shockwave.tscn")
		return

	add_child(inst)
	inst.setup(10.0, 0.4, 1.0, 0.3)
	var decal: Decal = inst.get_node_or_null("CraterDecal") as Decal
	var spikes: Node3D = inst.get_node_or_null("BiomassSpikes") as Node3D
	var obsidian_cluster: Node3D = spikes.get_node_or_null("ObsidianSpikeCluster") as Node3D if spikes != null else null
	var has_col: bool = subtree_has_collider(inst)
	var mask_ok: bool = decal != null and decal.cull_mask == 2
	var obsidian_ok: bool = obsidian_cluster != null and obsidian_cluster.get_child_count() > 0

	# Zero hardcoded screenshot-hack offsets (all layers <= 0.15m horizontal from origin)
	var max_xz_off: float = 0.0
	for n3d: Node3D in [decal, obsidian_cluster, inst.debris_particles, inst.dust_particles, inst.fireburst_particles, inst.smoke_plume_particles]:
		if n3d != null:
			max_xz_off = maxf(max_xz_off, Vector2(n3d.position.x, n3d.position.z).length())
	var zero_offset_ok: bool = max_xz_off <= 0.15

	# Low-profile flat asphalt chips (no oversized tall grey boulders: chip AABB height <= 0.15m)
	var chips_low_profile: bool = inst._chunk_nodes.size() >= 8
	for chip: MeshInstance3D in inst._chunk_nodes:
		if chip == null or chip.mesh == null or chip.mesh.get_aabb().size.y > 0.15:
			chips_low_profile = false
			break

	# Hold refs to verify zero-leak teardown on _exit_tree()
	var outer_mat_ref: ShaderMaterial = inst._outer_mat
	var inner_mat_ref: ShaderMaterial = inst._inner_mat
	var obsidian_mat_ref: ShaderMaterial = inst._obsidian_mat

	assert_true(
		mask_ok and obsidian_ok and not has_col and inst._burst_count == 1 and zero_offset_ok and chips_low_profile,
		"WS5: LandingShockwave centers all layers at origin (<=0.15m), uses low-profile asphalt chips, ObsidianSpikeCluster GLB, cull_mask=2, 0 colliders",
		"mask=%s obs=%s col=%s bursts=%d max_xz=%.3f low_prof=%s" % [
			str(mask_ok), str(obsidian_ok), str(has_col), inst._burst_count, max_xz_off, str(chips_low_profile)
		]
	)

	remove_child(inst)
	var leak_free: bool = (
		inst._outer_mat == null
		and inst._inner_mat == null
		and inst._obsidian_mat == null
		and (outer_mat_ref == null or outer_mat_ref.shader == null)
		and (inner_mat_ref == null or inner_mat_ref.shader == null)
		and (obsidian_mat_ref == null or obsidian_mat_ref.shader == null)
	)
	assert_true(
		leak_free,
		"WS5: LandingShockwave._exit_tree() nulls all ShaderMaterial and shader references (zero RID leaks)",
		"leak_free=%s" % str(leak_free)
	)
	inst.free()


func _build_mock_skeleton(bone_names: PackedStringArray) -> Skeleton3D:
	var skel: Skeleton3D = Skeleton3D.new()
	for bname: String in bone_names:
		skel.add_bone(bname)
	return skel


func _test_biomass_tendrils_dual_rig_and_flares() -> void:
	# 1. Rigify DEF-* skeleton -> 8/8 tendrils bound
	var def_skel: Skeleton3D = _build_mock_skeleton(PackedStringArray([
		"DEF-hips", "DEF-spine.001", "DEF-spine.002", "DEF-spine.003",
		"DEF-shoulder.L", "DEF-shoulder.R",
		"DEF-upper_arm.L", "DEF-upper_arm.R",
		"DEF-forearm.L", "DEF-forearm.R",
	]))
	add_child(def_skel)
	var def_tendrils: BiomassTendrils = BiomassTendrils.new()
	add_child(def_tendrils)
	def_tendrils.bind_skeleton(def_skel)
	var def_bound: int = def_tendrils.get_bound_tendril_count()

	# 2. Mixamo skeleton -> 8/8 tendrils bound
	var mix_skel: Skeleton3D = _build_mock_skeleton(PackedStringArray([
		"mixamorig_Hips", "mixamorig_Spine2",
		"mixamorig_LeftShoulder", "mixamorig_RightShoulder",
		"mixamorig_LeftArm", "mixamorig_RightArm",
		"mixamorig_LeftForeArm", "mixamorig_RightForeArm",
	]))
	add_child(mix_skel)
	var mix_tendrils: BiomassTendrils = BiomassTendrils.new()
	add_child(mix_tendrils)
	mix_tendrils.bind_skeleton(mix_skel)
	var mix_bound: int = mix_tendrils.get_bound_tendril_count()

	# 3. Verify 0.0 during idle/move/sprint/wall/glide, and clean flare (>0.5) on AirDash / Devastator / Consume / Extreme Heavy Land
	var bus: GameEventBus = GameEventBus.instance
	var daily_zero_ok: bool = true
	for st: StringName in [&"IdleState", &"MoveState", &"SprintState", &"WallSprintState", &"GlideState"]:
		if bus != null:
			bus.player_state_changed.emit(&"IdleState", st)
		def_tendrils._process(0.05)
		if def_tendrils.get_erupt_value() > 0.005:
			daily_zero_ok = false
			break

	var air_dash_peak: float = 0.0
	if bus != null:
		bus.player_state_changed.emit(&"GlideState", &"AirDashState")
		for _f: int in range(6):
			def_tendrils._process(0.04)
			air_dash_peak = maxf(air_dash_peak, def_tendrils.get_erupt_value())
		bus.player_state_changed.emit(&"AirDashState", &"IdleState")
		for _d: int in range(25):
			def_tendrils._process(0.04)
	var decayed_to_zero: bool = def_tendrils.get_erupt_value() < 0.05

	var devastator_peak: float = 0.0
	if bus != null:
		bus.devastator_triggered.emit(&"groundspike", Vector3.ZERO, 10.0)
		for _k: int in range(6):
			def_tendrils._process(0.04)
			devastator_peak = maxf(devastator_peak, def_tendrils.get_erupt_value())

	assert_true(
		def_bound == 8 and mix_bound == 8 and daily_zero_ok and air_dash_peak > 0.5 and decayed_to_zero and devastator_peak > 0.5,
		"WS5: BiomassTendrils binds 8/8 on both DEF-* and Mixamo rigs, stays 0.0 in normal traversal, flares >0.5 on AirDash/Devastator, and decays cleanly",
		"def=%d mix=%d daily0=%s dash=%.2f decay0=%s dev=%.2f" % [
			def_bound, mix_bound, str(daily_zero_ok), air_dash_peak, str(decayed_to_zero), devastator_peak
		]
	)

	var mat_ref: ShaderMaterial = def_tendrils._materials[0] if not def_tendrils._materials.is_empty() else null
	remove_child(def_tendrils)
	def_tendrils.free()
	remove_child(mix_tendrils)
	mix_tendrils.free()
	remove_child(def_skel)
	def_skel.free()
	remove_child(mix_skel)
	mix_skel.free()
	await get_tree().process_frame

	assert_true(
		mat_ref == null or mat_ref.shader == null,
		"WS5: BiomassTendrils._exit_tree() clears ShaderMaterial shader references cleanly"
	)


func _test_combat_vfx_spawner_signals_pooling_and_cleanup() -> void:
	var spawner: CombatVfxSpawner = CombatVfxSpawner.new()
	spawner.max_active_vfx = 12
	add_child(spawner)

	var dummy_actor: Node3D = Node3D.new()
	dummy_actor.position = Vector3(2.0, 0.0, -4.0)
	add_child(dummy_actor)

	var stats_before: Dictionary = spawner.get_cached_resource_stats()
	var allocs_before: int = int(stats_before.get("alloc_count", -1))

	var bus: GameEventBus = GameEventBus.instance
	if bus != null:
		bus.comfort_mode_toggled.emit(true)
		bus.attack_performed.emit(dummy_actor, &"heavy", &"blade")
		bus.damage_dealt.emit(dummy_actor, {"hit_position": Vector3(2.0, 1.2, -5.0), "damage_type": "slash"})
		bus.entity_consumed.emit(dummy_actor, &"aegis_trooper", &"aegis", 35.0, true, &"")
		bus.devastator_triggered.emit(&"groundspike", Vector3(0.0, 0.0, -8.0), 10.0)
		bus.vehicle_destroyed.emit(dummy_actor, Vector3(6.0, 0.0, -10.0))

	await step_physics(2)

	var counts_ok: bool = (
		int(spawner.spawn_counts.get("slash", 0)) >= 1
		and int(spawner.spawn_counts.get("hit", 0)) >= 1
		and int(spawner.spawn_counts.get("consume", 0)) >= 1
		and int(spawner.spawn_counts.get("devastator", 0)) >= 1
		and int(spawner.spawn_counts.get("explosion", 0)) >= 1
	)
	var no_colliders: bool = not subtree_has_collider(spawner)
	var active_before: int = spawner.get_active_vfx_count()
	assert_true(
		counts_ok and no_colliders and active_before == 5,
		"WS5: CombatVfxSpawner spawns slash/hit/consume/devastator/explosion VFX from EventBus with 0 colliders",
		"counts=%s no_col=%s active=%d" % [str(spawner.spawn_counts), str(no_colliders), active_before]
	)

	# Burst 20 consecutive hits/slashes/deflects -> 0 new material/mesh/gradient allocations & cap enforced!
	for idx: int in range(20):
		spawner.spawn_hit_impact(Vector3(float(idx) * 0.2, 1.0, -3.0), idx % 2 == 0)
		spawner.spawn_biomass_slash(Vector3(float(idx) * 0.2, 1.2, -3.0), Vector3.FORWARD, &"claws", &"light")
		spawner.spawn_shield_deflect(Vector3(float(idx) * 0.2, 1.1, -3.0))

	var stats_after: Dictionary = spawner.get_cached_resource_stats()
	var allocs_after: int = int(stats_after.get("alloc_count", -1))
	var cap_enforced: bool = spawner.get_active_vfx_count() <= spawner.max_active_vfx
	assert_true(
		allocs_after == allocs_before and allocs_before > 0 and cap_enforced,
		"WS5: CombatVfxSpawner caches/pools shared materials/gradients/quad meshes (0 per-hit allocs across 60 spawns) while enforcing max_active_vfx",
		"allocs_before=%d allocs_after=%d active=%d cap=%d" % [allocs_before, allocs_after, spawner.get_active_vfx_count(), spawner.max_active_vfx]
	)

	if bus != null:
		bus.comfort_mode_toggled.emit(false)
	spawner.clear_active_vfx()
	var active_after: int = spawner.get_active_vfx_count()
	assert_true(
		active_after == 0,
		"WS5: CombatVfxSpawner.clear_active_vfx() frees all active VFX cleanly",
		"active_after=%d" % active_after
	)

	remove_child(dummy_actor)
	dummy_actor.free()
	remove_child(spawner)
	spawner.free()
