extends TestSuiteBase

## WS5 (Wave 5C) Headless Verification Suite for Prototype Shaders, Soft-Feathered VFX Sprites,
## Upgraded Obsidian-Spike LandingShockwave, and EventBus-Driven CombatVfxSpawner.


func suite_name() -> String:
	return "test_05c_vfx_shaders"


func run_suite() -> void:
	_test_shaders_valid_and_art_bible_clean()
	_test_vfx_textures_soft_feathered()
	_test_upgraded_landing_shockwave_contract()
	await _test_combat_vfx_spawner_signals_and_cleanup()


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

	# Verify biomass_tendril.gdshader is de-neonized (no bright neon 1.55 red glow) and groundspike_obsidian has zero emission.
	var tendril_sh: Shader = ResourceLoader.load("res://shaders/biomass_tendril.gdshader") as Shader
	var spike_sh: Shader = ResourceLoader.load("res://shaders/groundspike_obsidian.gdshader") as Shader
	var tendril_clean: bool = tendril_sh != null and not tendril_sh.code.contains("vec3(1.55")
	var spike_zero_em: bool = spike_sh != null and spike_sh.code.contains("EMISSION = vec3(0.0);")
	assert_true(
		tendril_clean and spike_zero_em,
		"WS5: biomass_tendril de-neonized and groundspike_obsidian enforces strictly zero emission",
		"tendril_clean=%s spike_zero_em=%s" % [str(tendril_clean), str(spike_zero_em)]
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

	assert_true(
		mask_ok and obsidian_ok and not has_col and inst._burst_count == 1,
		"WS5: Upgraded LandingShockwave mounts ObsidianSpikeCluster GLB, keeps CraterDecal cull_mask=2, 0 colliders, single burst",
		"mask_ok=%s obsidian_ok=%s has_col=%s bursts=%d" % [str(mask_ok), str(obsidian_ok), str(has_col), inst._burst_count]
	)
	remove_child(inst)
	inst.free()


func _test_combat_vfx_spawner_signals_and_cleanup() -> void:
	var spawner: CombatVfxSpawner = CombatVfxSpawner.new()
	spawner.max_active_vfx = 12
	add_child(spawner)

	var dummy_actor: Node3D = Node3D.new()
	dummy_actor.position = Vector3(2.0, 0.0, -4.0)
	add_child(dummy_actor)

	var bus: GameEventBus = GameEventBus.instance
	if bus != null:
		bus.comfort_mode_toggled.emit(true)
		bus.attack_performed.emit(dummy_actor, &"heavy", &"blade")
		bus.damage_dealt.emit(dummy_actor, {"hit_position": Vector3(2.0, 1.2, -5.0), "damage_type": "slash"})
		bus.entity_consumed.emit(dummy_actor, &"blackwatch_trooper", &"blackwatch", 35.0, true, &"")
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

	# Verify Comfort Mode & clean zero-leak teardown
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
