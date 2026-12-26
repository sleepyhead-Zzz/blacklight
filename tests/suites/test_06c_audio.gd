extends TestSuiteBase

## Track 6C & Wave 1 AudioDirector, 6-Bus Layout & Single-Trigger Purity Suite:
## Verifies 6 audio buses + Master HardLimiter, all 40 mastered 44.1kHz stereo WAV files load
## non-null, AudioDirector pools 2D/3D voices across buses, ignores vehicle/unknown attack_performed
## (zero claw_slash bug), enforces single-trigger audio purity across upgrades/web/missions/vehicles,
## drives continuous speed-driven wind, vehicle RPM pitch modulation, adaptive Music crossfade,
## and tears down with zero leaked AudioStreamWAV references.


func suite_name() -> String:
	return "audio_director"


func run_suite() -> void:
	await _test_six_audio_buses_and_master_limiter()
	await _test_sound_bank_loads_all_40_wavs()
	await _test_event_bus_signal_routing_and_variants()
	await _test_vehicle_fire_zero_claw_slash_and_single_trigger_purity()
	await _test_ambience_crossfade_music_wind_and_vehicle_rpm()
	await _test_clean_teardown_zero_leaks()


func _test_six_audio_buses_and_master_limiter() -> void:
	var missing_buses: Array[String] = []
	for bus_name: StringName in AudioDirector.REQUIRED_BUS_NAMES:
		if AudioServer.get_bus_index(bus_name) == -1:
			missing_buses.append(String(bus_name))

	var master_idx: int = AudioServer.get_bus_index(AudioDirector.BUS_MASTER)
	var has_hard_limiter: bool = false
	var limiter_ceiling_ok: bool = false
	if master_idx != -1:
		for i: int in range(AudioServer.get_bus_effect_count(master_idx)):
			var fx: AudioEffect = AudioServer.get_bus_effect(master_idx, i)
			if fx is AudioEffectHardLimiter and AudioServer.is_bus_effect_enabled(master_idx, i):
				has_hard_limiter = true
				var hl: AudioEffectHardLimiter = fx as AudioEffectHardLimiter
				limiter_ceiling_ok = is_equal_approx(hl.ceiling_db, -0.5)

	assert_true(
		AudioServer.bus_count >= 6 and missing_buses.is_empty() and has_hard_limiter and limiter_ceiling_ok,
		"Wave 1: default_bus_layout.tres registers all 6 audio buses with Master AudioEffectHardLimiter (-0.5dB)",
		"bus_count=%d missing=%s limiter=%s ceiling_ok=%s" % [
			AudioServer.bus_count, str(missing_buses), str(has_hard_limiter), str(limiter_ceiling_ok)
		]
	)

	var director := AudioDirector.new()
	add_child(director)
	var amb_green: AudioStreamPlayer = director.get_node_or_null("AmbienceGreenPlayer") as AudioStreamPlayer
	var amb_red: AudioStreamPlayer = director.get_node_or_null("AmbienceRedPlayer") as AudioStreamPlayer
	var music_exp: AudioStreamPlayer = director.get_node_or_null("MusicExplorePlayer") as AudioStreamPlayer
	var music_cbt: AudioStreamPlayer = director.get_node_or_null("CombatTensionPlayer") as AudioStreamPlayer
	var glide_p: AudioStreamPlayer = director.get_node_or_null("GlideLoopPlayer") as AudioStreamPlayer
	var veh_p: AudioStreamPlayer = director.get_node_or_null("VehicleLoopPlayer") as AudioStreamPlayer

	director.play_sfx_2d(&"morph_shift", 1.0)
	var player_bus: StringName = director.last_played_bus
	director.play_sfx_3d(&"explosion_heavy", Vector3(4.0, 0.0, -4.0), 1.0)
	var world_bus: StringName = director.last_played_bus
	director.play_sfx_2d(&"ui_wheel_tick", 1.0)
	var ui_bus: StringName = director.last_played_bus

	var routing_ok: bool = (
		amb_green != null and amb_green.bus == AudioDirector.BUS_AMBIENCE
		and amb_red != null and amb_red.bus == AudioDirector.BUS_AMBIENCE
		and glide_p != null and glide_p.bus == AudioDirector.BUS_AMBIENCE
		and music_exp != null and music_exp.bus == AudioDirector.BUS_MUSIC
		and music_cbt != null and music_cbt.bus == AudioDirector.BUS_MUSIC
		and veh_p != null and veh_p.bus == AudioDirector.BUS_SFX_WORLD
		and player_bus == AudioDirector.BUS_SFX_PLAYER
		and world_bus == AudioDirector.BUS_SFX_WORLD
		and ui_bus == AudioDirector.BUS_UI_RADIO
	)
	assert_true(
		routing_ok,
		"Wave 1: AudioDirector routes player, world, ambience, music, and UI voices to their dedicated buses",
		"player=%s world=%s ui=%s" % [String(player_bus), String(world_bus), String(ui_bus)]
	)

	remove_child(director)
	director.free()
	await get_tree().process_frame


func _test_sound_bank_loads_all_40_wavs() -> void:
	var director := AudioDirector.new()
	add_child(director)

	var expected_total: int = AudioDirector.SOUND_BANK_PATHS.size()
	var missing_ids: Array[String] = []
	var bad_loops: Array[String] = []
	for key_v: Variant in AudioDirector.SOUND_BANK_PATHS.keys():
		var sfx_id: StringName = StringName(key_v)
		var stream: AudioStream = director.get_stream(sfx_id)
		if stream == null:
			missing_ids.append(String(sfx_id))
		elif sfx_id in AudioDirector.LOOPING_SFX_IDS and stream is AudioStreamWAV:
			var wav: AudioStreamWAV = stream as AudioStreamWAV
			if wav.loop_mode != AudioStreamWAV.LOOP_FORWARD:
				bad_loops.append(String(sfx_id))

	assert_true(
		expected_total == 40 and director.is_initialized and director.loaded_stream_count == 40 and missing_ids.is_empty(),
		"Track 6C: All 40 mastered Prototype WAV assets load non-null into AudioDirector",
		"expected=%d loaded=%d missing=%s" % [expected_total, director.loaded_stream_count, str(missing_ids)]
	)
	assert_true(
		bad_loops.is_empty() and director.get_voice_pool_size() == director.max_sfx_voices,
		"Track 6C: All 6 looping WAVs configure LOOP_FORWARD and voice pool matches max_sfx_voices (16)",
		"bad_loops=%s pool=%d" % [str(bad_loops), director.get_voice_pool_size()]
	)

	remove_child(director)
	director.free()
	await get_tree().process_frame


func _test_event_bus_signal_routing_and_variants() -> void:
	var bus: GameEventBus = GameEventBus.instance
	var gs: BlacklightGameState = BlacklightGameState.instance
	assert_true(bus != null, "Track 6C: GameEventBus.instance is available for AudioDirector routing tests")
	if bus == null:
		return
	if gs != null:
		gs.reset_to_defaults()

	var director := AudioDirector.new()
	add_child(director)

	# 1. Power morph & armor equip
	bus.power_changed.emit(&"offensive", &"claws")
	var morph_ok: bool = director.last_played_sfx_id == &"morph_shift"
	bus.power_changed.emit(&"defensive", &"armor")
	var armor_ok: bool = director.last_played_sfx_id == &"armor_equip"
	bus.power_wheel_toggled.emit(true)
	var wheel_ok: bool = director.last_played_sfx_id == &"ui_wheel_tick"
	assert_true(
		morph_ok and armor_ok and wheel_ok,
		"Track 6C: Power morph, Armor equip, and Power Wheel toggle trigger exact SFX clips"
	)

	# 2. Combat attacks & claw slash variant rotation
	bus.attack_performed.emit(self, &"light", &"claws")
	var c1: StringName = director.last_played_sfx_id
	bus.attack_performed.emit(self, &"light", &"claws")
	var c2: StringName = director.last_played_sfx_id
	bus.attack_performed.emit(self, &"light", &"claws")
	var c3: StringName = director.last_played_sfx_id
	bus.attack_performed.emit(self, &"heavy", &"blade")
	var blade_ok: bool = String(director.last_played_sfx_id).begins_with("blade_cleave_")
	bus.attack_performed.emit(self, &"heavy", &"hammerfist")
	var hammer_ok: bool = director.last_played_sfx_id == &"hammer_slam"
	bus.attack_performed.emit(self, &"light", &"whipfist")
	var whip_ok: bool = director.last_played_sfx_id == &"whip_lash"
	assert_true(
		c1 == &"claw_slash_1" and c2 == &"claw_slash_2" and c3 == &"claw_slash_3" and blade_ok and hammer_ok and whip_ok,
		"Track 6C: Attack signals route across Claws (3 variants), Blade, Hammerfist, and Whipfist",
		"claws=[%s,%s,%s] blade=%s hammer=%s whip=%s" % [String(c1), String(c2), String(c3), str(blade_ok), str(hammer_ok), str(whip_ok)]
	)

	# 3. Consume, Disguise, Devastator, Locomotion, Alert, Vehicles, Missions & Direct sfx_requested
	bus.entity_consumed.emit(self, &"aegis_commander", &"aegis_commander", 35.0, true, &"mem_01")
	var consume_ok: bool = director.last_played_sfx_id == &"consume_absorb"
	bus.disguise_changed.emit(&"aegis_commander", true)
	var disguise_ok: bool = director.last_played_sfx_id == &"disguise_shift"
	bus.devastator_triggered.emit(&"groundspike_graveyard", Vector3(4.0, 0.0, -6.0), 14.0)
	var dev_ok: bool = director.last_played_sfx_id == &"devastator_groundspike"
	bus.player_heavy_landed.emit(Vector3(0.0, 0.0, 2.0), 0.9)
	var land_ok: bool = director.last_played_sfx_id == &"heavy_land_impact"
	bus.player_state_changed.emit(&"ChargeJumpState", &"JumpState")
	var jump_ok: bool = director.last_played_sfx_id == &"super_jump_launch"
	bus.player_state_changed.emit(&"FallState", &"AirDashState")
	var dash_ok: bool = director.last_played_sfx_id == &"air_dash_burst"
	bus.object_thrown.emit(self, null, Vector3(0.0, 5.0, -25.0))
	var throw_ok: bool = director.last_played_sfx_id == &"throw_whoosh"
	bus.alert_level_changed.emit(2, 0.0, Vector3.ZERO)
	var siren_ok: bool = director.last_played_sfx_id == &"alert_siren"
	bus.alert_level_changed.emit(4, 15.0, Vector3(10.0, 0.0, -10.0))
	var klaxon_ok: bool = director.last_played_sfx_id == &"strike_team_klaxon"
	bus.upgrade_purchased.emit(&"claws_lv2")
	var upg_ok: bool = director.last_played_sfx_id == &"ui_upgrade_unlock"
	bus.mission_completed.emit(&"m01_outbreak_awakening", 1500)
	var miss_ok: bool = director.last_played_sfx_id == &"mission_complete"
	bus.sfx_requested.emit(&"hunter_roar", Vector3(12.0, 0.0, -8.0), 1.0)
	var direct_ok: bool = director.last_played_sfx_id == &"hunter_roar"

	assert_true(
		consume_ok and disguise_ok and dev_ok and land_ok and jump_ok and dash_ok and throw_ok
		and siren_ok and klaxon_ok and upg_ok and miss_ok and direct_ok and director.total_sfx_played >= 20,
		"Track 6C: Consume, Disguise, Devastator, Locomotion, Alert, Upgrade, Mission, and sfx_requested route cleanly",
		"played=%d last=%s" % [director.total_sfx_played, String(director.last_played_sfx_id)]
	)

	remove_child(director)
	director.free()
	await get_tree().process_frame


func _test_vehicle_fire_zero_claw_slash_and_single_trigger_purity() -> void:
	var bus: GameEventBus = GameEventBus.instance
	var gs: BlacklightGameState = BlacklightGameState.instance
	if bus == null or gs == null:
		return
	gs.reset_to_defaults()

	var director := AudioDirector.new()
	add_child(director)

	# 1. Vehicle / non-melee / unknown attack_performed must trigger ZERO claw_slash!
	bus.attack_performed.emit(self, &"explosive", &"tank")
	bus.attack_performed.emit(self, &"ballistic", &"apc")
	bus.attack_performed.emit(self, &"explosive", &"helicopter")
	bus.attack_performed.emit(self, &"ranged", &"aegis_trooper")
	bus.attack_performed.emit(self, &"light", &"unknown_non_melee_id")

	var dummy_veh := VehicleBase.new()
	dummy_veh.vehicle_type = &"tank"
	dummy_veh.enable_contact_shadow = false
	add_child(dummy_veh)
	var attack_signals_from_vehicle: int = 0
	var on_attack: Callable = func(attacker: Node, _atk_type: StringName, _pid: StringName) -> void:
		if attacker == dummy_veh:
			attack_signals_from_vehicle += 1
	bus.attack_performed.connect(on_attack)

	var bolt: VehicleBase.OrdnanceProjectile = dummy_veh._spawn_ordnance(
		Vector3(0.0, 2.0, 0.0),
		Vector3(0.0, 0.0, -1.0),
		50.0,
		80.0,
		4.0,
		0.5,
		10.0,
		&"explosive",
		&"tank_cannon"
	)
	if bolt != null and is_instance_valid(bolt):
		bolt.queue_free()
	bus.attack_performed.disconnect(on_attack)

	var claw_total: int = (
		int(director.sfx_play_counts.get(&"claw_slash_1", 0))
		+ int(director.sfx_play_counts.get(&"claw_slash_2", 0))
		+ int(director.sfx_play_counts.get(&"claw_slash_3", 0))
	)
	var cannon_count: int = int(director.sfx_play_counts.get(&"tank_cannon", 0))
	assert_true(
		claw_total == 0 and attack_signals_from_vehicle == 0 and cannon_count == 1,
		"Wave 1: Vehicle ordnance fire triggers ZERO claw_slash, emits ZERO attack_performed, and plays tank_cannon once",
		"claw_total=%d veh_atk_sigs=%d cannon=%d total=%d" % [
			claw_total, attack_signals_from_vehicle, cannon_count, director.total_sfx_played
		]
	)

	# 2. Single-trigger purity for vehicle_destroyed (no duplicate explosion_heavy).
	var expl_before: int = int(director.sfx_play_counts.get(&"explosion_heavy", 0))
	dummy_veh.apply_damage(DamageInfo.create(9999.0, self, &"player", Vector3.ZERO, Vector3.ZERO, &"impact", 1.0))
	var expl_after: int = int(director.sfx_play_counts.get(&"explosion_heavy", 0))
	assert_true(
		(expl_after - expl_before) == 1,
		"Wave 1: Vehicle destruction plays explosion_heavy strictly ONCE (zero double-SFX spam)",
		"delta=%d" % (expl_after - expl_before)
	)
	remove_child(dummy_veh)
	dummy_veh.free()

	# 3. Single-trigger purity for UpgradeManager.purchase_upgrade().
	var um := UpgradeManager.new()
	add_child(um)
	gs.add_ep(5000)
	var upg_sfx_before: int = int(director.sfx_play_counts.get(&"ui_upgrade_unlock", 0))
	var purchased: bool = um.purchase_upgrade(&"upg_pow_claws_rend")
	var upg_sfx_after: int = int(director.sfx_play_counts.get(&"ui_upgrade_unlock", 0))
	assert_true(
		purchased and (upg_sfx_after - upg_sfx_before) == 1 and um.get_all_upgrades().size() >= 18,
		"Wave 1: UpgradeManager loads export-safe upgrades and purchase_upgrade plays ui_upgrade_unlock strictly ONCE",
		"purchased=%s delta=%d loaded=%d" % [str(purchased), upg_sfx_after - upg_sfx_before, um.get_all_upgrades().size()]
	)
	remove_child(um)
	um.free()

	# 4. Single-trigger purity for MemoryWebManager.unlock_node().
	var wm := MemoryWebManager.new()
	add_child(wm)
	var all_web: Array[WebNodeDefinition] = wm.get_all_nodes()
	var web_sfx_before: int = int(director.sfx_play_counts.get(&"ui_upgrade_unlock", 0))
	var web_unlocked: bool = (not all_web.is_empty()) and wm.unlock_node(all_web[0].node_id)
	var web_sfx_after: int = int(director.sfx_play_counts.get(&"ui_upgrade_unlock", 0))
	assert_true(
		web_unlocked and (web_sfx_after - web_sfx_before) == 1 and all_web.size() == 12,
		"Wave 1: MemoryWebManager loads export-safe 12 nodes and unlock_node plays ui_upgrade_unlock strictly ONCE",
		"unlocked=%s delta=%d count=%d" % [str(web_unlocked), web_sfx_after - web_sfx_before, all_web.size()]
	)
	remove_child(wm)
	wm.free()

	# 5. Single-trigger purity for mission_completed + legacy trailing sfx_requested dedupe.
	var miss_before: int = int(director.sfx_play_counts.get(&"mission_complete", 0))
	bus.mission_completed.emit(&"m01_outbreak_awakening", 1000)
	bus.sfx_requested.emit(&"mission_complete", Vector3.ZERO, 1.0)
	var miss_after: int = int(director.sfx_play_counts.get(&"mission_complete", 0))
	assert_true(
		(miss_after - miss_before) == 1,
		"Wave 1: mission_completed + trailing sfx_requested deduplicates to strictly ONE mission_complete play",
		"delta=%d" % (miss_after - miss_before)
	)

	gs.reset_to_defaults()
	remove_child(director)
	director.free()
	await get_tree().process_frame


func _test_ambience_crossfade_music_wind_and_vehicle_rpm() -> void:
	var bus: GameEventBus = GameEventBus.instance
	var gs: BlacklightGameState = BlacklightGameState.instance
	if bus == null:
		return
	if gs != null:
		gs.reset_to_defaults()

	var director := AudioDirector.new()
	director.crossfade_speed = 8.0
	add_child(director)

	# Crossfade Green -> Red zone ambience using canonical DistrictConfig zone IDs.
	bus.zone_entered.emit(&"green_midtown", &"green_civilian", "Green Midtown")
	var green_target: float = director.target_infection_blend
	for _i: int in range(20):
		director._process(0.05)
	var green_settled: float = director.current_infection_blend

	bus.zone_entered.emit(&"red_infected_core", &"red_infected", "Red Infected Core")
	var red_target: float = director.target_infection_blend
	for _i: int in range(25):
		director._process(0.05)
	var red_settled: float = director.current_infection_blend

	var amb_green: AudioStreamPlayer = director.get_node_or_null("AmbienceGreenPlayer") as AudioStreamPlayer
	var amb_red: AudioStreamPlayer = director.get_node_or_null("AmbienceRedPlayer") as AudioStreamPlayer
	assert_true(
		green_target < 0.2 and red_target > 0.8 and red_settled > green_settled + 0.5
		and amb_green != null and amb_red != null and amb_red.volume_db > amb_green.volume_db,
		"Track 6C: Manhattan Green/Red ambience smoothly crossfades on zone_entered",
		"green=%.2f->%.2f red=%.2f->%.2f db=%.1f/%.1f" % [
			green_target, green_settled, red_target, red_settled,
			amb_green.volume_db if amb_green != null else -99.0,
			amb_red.volume_db if amb_red != null else -99.0,
		]
	)

	# Adaptive Music crossfade rises with alert level & combat tension.
	var music_exp: AudioStreamPlayer = director.get_node_or_null("MusicExplorePlayer") as AudioStreamPlayer
	var music_cbt: AudioStreamPlayer = director.get_node_or_null("CombatTensionPlayer") as AudioStreamPlayer
	var calm_explore_db: float = music_exp.volume_db if music_exp != null else -99.0
	bus.alert_level_changed.emit(4, 10.0, Vector3.ZERO)
	for _i: int in range(20):
		director._process(0.05)
	var tension_high: float = director.current_combat_intensity
	var combat_layer_loud: bool = (
		music_cbt != null and music_exp != null
		and music_cbt.volume_db > music_exp.volume_db
		and calm_explore_db > -35.0
	)

	# Vehicle hijack switches engine/rotor loop & modulates pitch dynamically with RPM/speed.
	var veh_player: AudioStreamPlayer = director.get_node_or_null("VehicleLoopPlayer") as AudioStreamPlayer
	bus.vehicle_hijacked.emit(self, null, &"helicopter")
	var heli_stream_ok: bool = (
		director.active_vehicle_type == &"helicopter"
		and veh_player != null
		and veh_player.stream == director.get_stream(&"heli_rotor_loop")
	)
	bus.vehicle_hijacked.emit(self, null, &"tank")
	var tank_stream_ok: bool = (
		director.active_vehicle_type == &"tank"
		and veh_player != null
		and veh_player.stream == director.get_stream(&"tank_engine_loop")
	)
	director.set_vehicle_speed(0.0)
	for _i: int in range(15):
		director._process(0.05)
	var idle_pitch: float = veh_player.pitch_scale if veh_player != null else 1.0
	director.set_vehicle_speed(20.0)
	for _i: int in range(25):
		director._process(0.05)
	var fast_pitch: float = veh_player.pitch_scale if veh_player != null else 1.0
	var rpm_pitch_ok: bool = fast_pitch > idle_pitch + 0.30

	bus.vehicle_exited.emit(self, null)
	var veh_exit_ok: bool = director.active_vehicle_type == &"" and veh_player != null and veh_player.stream == null

	# Continuous speed-driven wind loop (absorbed from ProceduralAudio) + Glide wind loop.
	var glide_p: AudioStreamPlayer = director.get_node_or_null("GlideLoopPlayer") as AudioStreamPlayer
	bus.player_telemetry_updated.emit({"horizontal_speed": 24.0, "vertical_speed": -4.0})
	for _i: int in range(20):
		director._process(0.05)
	var sprint_wind_on: bool = (not director.is_gliding) and glide_p != null and glide_p.volume_db > -35.0
	bus.player_telemetry_updated.emit({"horizontal_speed": 0.0, "vertical_speed": 0.0})
	for _i: int in range(30):
		director._process(0.05)
	var wind_settled_off: bool = glide_p != null and glide_p.volume_db <= -75.0

	bus.player_state_changed.emit(&"FallState", &"GlideState")
	director._process(0.05)
	var glide_on: bool = director.is_gliding and glide_p != null and glide_p.volume_db > -30.0
	bus.player_state_changed.emit(&"GlideState", &"FallState")
	director._process(0.05)
	var glide_off: bool = (not director.is_gliding) and glide_p != null and glide_p.volume_db <= -75.0

	assert_true(
		tension_high > 0.7 and combat_layer_loud and heli_stream_ok and tank_stream_ok
		and rpm_pitch_ok and veh_exit_ok and sprint_wind_on and wind_settled_off and glide_on and glide_off,
		"Wave 1: Adaptive Music crossfade, vehicle RPM pitch modulation, continuous speed wind, and Glide loop respond dynamically",
		"tension=%.2f music=%s heli=%s tank=%s rpm=%.2f->%.2f exit=%s wind=%s/%s glide=%s/%s" % [
			tension_high, str(combat_layer_loud), str(heli_stream_ok), str(tank_stream_ok),
			idle_pitch, fast_pitch, str(veh_exit_ok), str(sprint_wind_on), str(wind_settled_off),
			str(glide_on), str(glide_off),
		]
	)

	if gs != null:
		gs.reset_to_defaults()
	remove_child(director)
	director.free()
	await get_tree().process_frame


func _test_clean_teardown_zero_leaks() -> void:
	var director := AudioDirector.new()
	add_child(director)
	var init_ok: bool = director.is_initialized and director.loaded_stream_count == 40
	director.play_sfx_2d(&"morph_shift", 1.0)
	director.play_sfx_3d(&"explosion_heavy", Vector3(5.0, 1.0, -5.0), 1.0)

	var players: Array[Node] = director.get_children()
	remove_child(director)

	var all_cleared: bool = not director.is_initialized and director.loaded_stream_count == 0
	for n: Node in players:
		if n is AudioStreamPlayer:
			var p2: AudioStreamPlayer = n as AudioStreamPlayer
			if p2.playing or p2.stream != null:
				all_cleared = false
		elif n is AudioStreamPlayer3D:
			var p3: AudioStreamPlayer3D = n as AudioStreamPlayer3D
			if p3.playing or p3.stream != null:
				all_cleared = false

	director.free()
	await get_tree().process_frame
	assert_true(
		init_ok and all_cleared,
		"Track 6C: AudioDirector stops and nulls all pooled/loop AudioStream players and clears stream cache on _exit_tree() for zero ObjectDB leaks",
		"init=%s cleared=%s" % [str(init_ok), str(all_cleared)]
	)
