extends TestSuiteBase

## Milestone M3 Black-Box Acceptance Suite:
## Verifies Hero Weapon, VFX & Silhouette Fidelity:
##   - LandingShockwave: normal pavement heavy_land suppresses fireburst_particles (emitting=false & visible=false)
##     and offsets ObsidianSpikeCluster so hero silhouette is unoccluded; Devastator keeps fireburst active
##   - PlayerVisualController: multi-actor filtered whipfist_segment.glb extension (>= 6 segments, 0 colliders,
##     retracted on weapon swap, _weapon_instances untouched)
##   - Blade & Armor obsidian contrast with 0.0 idle emission
##   - BiomassTrail: dual symmetrical wingtip ribbons preserving top_level==true, IDENTITY transform, and _points
##   - CombatVfxSpawner: Shield deflect sparks on damage_dealt["blocked"]==true and WallSprintState-only dust
##   - CaptureHarness: vision_mode telemetry & new scenarios (power_whipfist, vision_infected, vision_thermal)


func suite_name() -> String:
	return "prototype_parity_m3_visuals"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	await _test_landing_shockwave_normal_vs_devastator()
	await _test_whipfist_segmented_lash_and_blade_armor_contrast()
	await _test_biomass_trail_dual_ribbons()
	await _test_combat_vfx_spawner_deflect_and_wall_dust()
	_test_capture_harness_telemetry_and_scenarios()

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _collect_visible_meshes(root: Node, out: Array[MeshInstance3D]) -> void:
	if root == null:
		return
	if root is MeshInstance3D:
		var mi: MeshInstance3D = root as MeshInstance3D
		if mi.is_visible_in_tree():
			out.append(mi)
	for child: Node in root.get_children():
		_collect_visible_meshes(child, out)


func _test_landing_shockwave_normal_vs_devastator() -> void:
	var shock_scene: PackedScene = ResourceLoader.load("res://scenes/vfx/landing_shockwave.tscn") as PackedScene
	assert_true(shock_scene != null, "M3: Load landing_shockwave.tscn")
	if shock_scene == null:
		return

	# 1. Normal heavy landing: NO fireball, offset ObsidianSpikeCluster, ground-only Decal, 0 colliders
	var normal_inst: LandingShockwave = shock_scene.instantiate() as LandingShockwave
	add_child(normal_inst)
	normal_inst.setup(10.0, 0.42, 0.85, 1.0)
	await get_tree().process_frame
	await get_tree().process_frame

	var fire_norm: GPUParticles3D = normal_inst.fireburst_particles
	var fire_suppressed: bool = (
		fire_norm != null
		and not fire_norm.visible
		and not fire_norm.emitting
	)
	var spikes_node: Node3D = normal_inst.get_node_or_null("BiomassSpikes") as Node3D
	var cluster: Node3D = spikes_node.get_node_or_null("ObsidianSpikeCluster") as Node3D if spikes_node != null else null
	var cluster_offset_ok: bool = cluster != null and absf(cluster.position.z) >= 0.75
	var decal_ok: bool = normal_inst.crater_decal != null and normal_inst.crater_decal.cull_mask == 2
	var normal_clean: bool = not subtree_has_collider(normal_inst)

	remove_child(normal_inst)
	normal_inst.free()

	# 2. Devastator mode: fireburst_particles remains visible & active
	var dev_inst: LandingShockwave = shock_scene.instantiate() as LandingShockwave
	add_child(dev_inst)
	dev_inst.setup_devastator(12.0, 0.65, 1.0)
	await get_tree().process_frame

	var fire_dev: GPUParticles3D = dev_inst.fireburst_particles
	var dev_fire_active: bool = fire_dev != null and fire_dev.visible
	var dev_clean: bool = not subtree_has_collider(dev_inst)

	remove_child(dev_inst)
	dev_inst.free()
	await get_tree().process_frame

	assert_true(
		fire_suppressed and cluster_offset_ok and decal_ok and normal_clean and dev_fire_active and dev_clean,
		"M3: LandingShockwave disables fireburst & offsets spikes on normal heavy_land, keeps fireburst for Devastator",
		"fire_sup=%s offset=%s decal=%s clean=%s dev_fire=%s" % [
			str(fire_suppressed), str(cluster_offset_ok), str(decal_ok), str(normal_clean), str(dev_fire_active)
		]
	)


func _test_whipfist_segmented_lash_and_blade_armor_contrast() -> void:
	var arena := Node3D.new()
	arena.name = "M3VisualsArena"
	add_child(arena)

	var player_scene: PackedScene = ResourceLoader.load("res://scenes/player.tscn") as PackedScene
	var player: Player = player_scene.instantiate() as Player
	player.capture_mouse_on_ready = false
	arena.add_child(player)

	var decoy_actor := Node3D.new()
	decoy_actor.name = "OtherActorDecoy"
	arena.add_child(decoy_actor)

	await step_physics(4)
	player.power_component.unlock_all_powers()
	player.power_component.select_power(&"whipfist")
	await step_physics(2)

	var vc: PlayerVisualController = player.visual_root as PlayerVisualController
	var active_before: Array[Node3D] = vc.get_active_weapon_nodes()
	var meshes_before: Array[MeshInstance3D] = []
	_collect_visible_meshes(vc, meshes_before)

	# 1. Multi-actor isolation: another actor's Whipfist attack MUST NOT extend player's whip
	var bus: GameEventBus = GameEventBus.instance
	bus.attack_performed.emit(decoy_actor, &"heavy", &"whipfist")
	await get_tree().process_frame
	await get_tree().process_frame

	var meshes_after_decoy: Array[MeshInstance3D] = []
	_collect_visible_meshes(vc, meshes_after_decoy)
	var decoy_ignored: bool = meshes_after_decoy.size() == meshes_before.size()

	# 2. Owner Whipfist attack extends >= 6 whipfist_segment meshes, 0 colliders, _weapon_instances untouched
	bus.attack_performed.emit(player, &"heavy", &"whipfist")
	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame

	var meshes_during_whip: Array[MeshInstance3D] = []
	_collect_visible_meshes(vc, meshes_during_whip)
	var new_whip_meshes: int = meshes_during_whip.size() - meshes_before.size()
	var active_during: Array[Node3D] = vc.get_active_weapon_nodes()
	var whip_clean: bool = not subtree_has_collider(player.visual_root)

	# 3. Retract immediately on weapon swap
	player.power_component.select_power(&"claws")
	await get_tree().process_frame
	var meshes_after_swap: Array[MeshInstance3D] = []
	_collect_visible_meshes(vc, meshes_after_swap)
	var retracted_on_swap: bool = meshes_after_swap.size() < meshes_during_whip.size()

	assert_true(
		decoy_ignored and new_whip_meshes >= 6 and active_during.size() == active_before.size() and whip_clean and retracted_on_swap,
		"M3: PlayerVisualController extends >=6 filtered whipfist_segment meshes, keeps _weapon_instances clean, retracts on swap",
		"decoy_ign=%s new_meshes=%d active_b=%d active_d=%d clean=%s retracted=%s" % [
			str(decoy_ignored), new_whip_meshes, active_before.size(), active_during.size(), str(whip_clean), str(retracted_on_swap)
		]
	)

	# 4. Blade & Armor obsidian contrast with 0.0 idle emission
	player.power_component.select_power(&"blade")
	player.power_component.select_power(&"armor")
	await step_physics(3)
	var equipped_nodes: Array[Node3D] = vc.get_active_weapon_nodes()
	var zero_idle_emission: bool = equipped_nodes.size() >= 2 and not subtree_has_collider(player.visual_root)
	for mat: ShaderMaterial in vc._weapon_materials:
		if mat != null:
			var surge_val: float = float(mat.get_shader_parameter("surge_intensity"))
			if surge_val > 0.05:
				zero_idle_emission = false
	assert_true(
		zero_idle_emission,
		"M3: Blade & Armor mount cleanly with 0 colliders and zero idle surge/emission",
		"equipped=%d mats=%d" % [equipped_nodes.size(), vc._weapon_materials.size()]
	)

	arena.queue_free()
	await get_tree().process_frame
	await get_tree().physics_frame


func _test_biomass_trail_dual_ribbons() -> void:
	var emitter := Node3D.new()
	emitter.name = "M3TrailEmitter"
	emitter.position = Vector3(0.0, 2.0, 0.0)
	add_child(emitter)

	var trail := BiomassTrail.new()
	trail.name = "BiomassTrail"
	emitter.add_child(trail)
	await get_tree().process_frame

	var bus: GameEventBus = GameEventBus.instance
	bus.player_state_changed.emit(&"FallState", &"GlideState")
	bus.player_telemetry_updated.emit({"horizontal_speed": 20.0, "total_speed": 20.5})

	for i: int in range(8):
		emitter.position = Vector3(0.0, 2.0, -float(i + 1) * 0.45)
		await get_tree().process_frame

	var top_level_ok: bool = trail.top_level
	var identity_ok: bool = trail.global_transform.is_equal_approx(Transform3D.IDENTITY)
	var pts_count: int = trail._points.size()
	var points_ok: bool = pts_count >= 3
	var surface_count: int = trail._immediate_mesh.get_surface_count() if trail._immediate_mesh != null else 0

	bus.player_state_changed.emit(&"GlideState", &"IdleState")
	remove_child(emitter)
	emitter.free()
	await get_tree().process_frame

	assert_true(
		top_level_ok and identity_ok and points_ok and surface_count >= 2,
		"M3: BiomassTrail renders dual wingtip ribbons while preserving top_level, IDENTITY transform, and _points",
		"top=%s id=%s pts=%d surfs=%d" % [str(top_level_ok), str(identity_ok), pts_count, surface_count]
	)


func _test_combat_vfx_spawner_deflect_and_wall_dust() -> void:
	var spawner := CombatVfxSpawner.new()
	spawner.max_active_vfx = 16
	add_child(spawner)

	var dummy := Node3D.new()
	dummy.position = Vector3(0.0, 1.0, -2.0)
	add_child(dummy)

	var bus: GameEventBus = GameEventBus.instance
	# 1. Shield deflect sparks on damage_dealt["blocked"] == true
	bus.damage_dealt.emit(dummy, {
		"hit_position": Vector3(0.0, 1.2, -1.5),
		"damage_type": "bullet",
		"blocked": true,
	})
	await get_tree().process_frame
	var deflect_count: int = spawner.get_active_vfx_count()
	var deflect_clean: bool = not subtree_has_collider(spawner)

	spawner.clear_active_vfx()
	await get_tree().process_frame

	# 2. Ground SprintState must NOT emit wall-sprint dust
	bus.player_state_changed.emit(&"IdleState", &"SprintState")
	for i: int in range(5):
		bus.player_telemetry_updated.emit({
			"state": "SprintState",
			"position": Vector3(0.0, 0.0, -float(i) * 0.5),
			"horizontal_speed": 15.0,
			"total_speed": 15.0,
		})
		await get_tree().process_frame
	var sprint_dust_count: int = spawner.get_active_vfx_count()

	# 3. WallSprintState emits throttled masonry dust puffs with 0 colliders
	bus.player_state_changed.emit(&"SprintState", &"WallSprintState")
	for j: int in range(8):
		bus.player_telemetry_updated.emit({
			"state": "WallSprintState",
			"position": Vector3(0.0, 2.0 + float(j) * 0.6, -4.0),
			"horizontal_speed": 0.0,
			"total_speed": 15.5,
		})
		await get_tree().process_frame
	var wall_dust_count: int = spawner.get_active_vfx_count()
	var wall_dust_clean: bool = not subtree_has_collider(spawner)

	bus.player_state_changed.emit(&"WallSprintState", &"IdleState")
	spawner.clear_active_vfx()
	remove_child(dummy)
	dummy.free()
	remove_child(spawner)
	spawner.free()
	await get_tree().process_frame

	assert_true(
		deflect_count >= 1 and deflect_clean and sprint_dust_count == 0 and wall_dust_count >= 1 and wall_dust_clean,
		"M3: CombatVfxSpawner emits Shield deflect sparks and WallSprintState-only dust with 0 colliders",
		"deflect=%d sprint_dust=%d wall_dust=%d clean=%s" % [deflect_count, sprint_dust_count, wall_dust_count, str(deflect_clean and wall_dust_clean)]
	)


func _test_capture_harness_telemetry_and_scenarios() -> void:
	# Verify ALL_SCENARIOS preserves all 11 baseline scenarios
	var baseline_expected: PackedStringArray = [
		"default", "rooftop", "wall_sprint", "glide", "heavy_land",
		"power_claws", "power_blade", "street_infected", "military_base", "vehicle_heli", "hud_wheel"
	]
	var baseline_preserved: bool = true
	for sc: String in baseline_expected:
		if not (sc in CaptureHarness.ALL_SCENARIOS):
			baseline_preserved = false
			break

	# Verify new scenarios exist in CaptureHarness script & vision_mode telemetry works
	var harness := CaptureHarness.new()
	add_child(harness)
	BlacklightGameState.instance.active_vision_mode = &"infected"
	var payload: Dictionary = harness._build_telemetry_payload()
	var has_vision_key: bool = payload.has("vision_mode") and str(payload["vision_mode"]) == "infected"

	var harness_script: GDScript = harness.get_script() as GDScript
	var src: String = harness_script.source_code if harness_script != null else ""
	var has_new_scenarios: bool = (
		src.contains("power_whipfist")
		and src.contains("vision_infected")
		and src.contains("vision_thermal")
	)

	remove_child(harness)
	harness.free()
	BlacklightGameState.instance.active_vision_mode = &"normal"

	assert_true(
		baseline_preserved and has_vision_key and has_new_scenarios,
		"M3: CaptureHarness preserves all 11 baseline scenarios, adds vision_mode telemetry, and supports whipfist/vision scenarios",
		"base=%s key=%s scenarios=%s" % [str(baseline_preserved), str(has_vision_key), str(has_new_scenarios)]
	)
