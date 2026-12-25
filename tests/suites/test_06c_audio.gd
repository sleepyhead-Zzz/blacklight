extends TestSuiteBase

## Track 6C AudioDirector & 40-Asset Sound Bank Suite:
## Verifies all 40 mastered 44.1kHz stereo WAV files load non-null, AudioDirector pools
## 2D/3D voices cleanly, responds accurately to all EventBus gameplay/combat/alert/vehicle/
## mission/UI signals, smoothly crossfades Manhattan Green/Red ambience + combat tension,
## and tears down with zero leaked AudioStreamWAV references.


func suite_name() -> String:
	return "audio_director"


func run_suite() -> void:
	await _test_sound_bank_loads_all_40_wavs()
	await _test_event_bus_signal_routing_and_variants()
	await _test_ambience_crossfade_and_vehicle_loops()
	await _test_clean_teardown_zero_leaks()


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
	bus.entity_consumed.emit(self, &"blackwatch_commander", &"blackwatch_commander", 35.0, true, &"web_01")
	var consume_ok: bool = director.last_played_sfx_id == &"consume_absorb"
	bus.disguise_changed.emit(&"blackwatch_commander", true)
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


func _test_ambience_crossfade_and_vehicle_loops() -> void:
	var bus: GameEventBus = GameEventBus.instance
	var gs: BlacklightGameState = BlacklightGameState.instance
	if bus == null:
		return
	if gs != null:
		gs.reset_to_defaults()

	var director := AudioDirector.new()
	director.crossfade_speed = 8.0
	add_child(director)

	# Crossfade Green -> Red zone ambience
	bus.zone_entered.emit(&"midtown_green", &"green", "Midtown Green")
	var green_target: float = director.target_infection_blend
	for _i: int in range(20):
		director._process(0.05)
	var green_settled: float = director.current_infection_blend

	bus.zone_entered.emit(&"harlem_red", &"red", "Harlem Red Zone")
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

	# Combat tension rises with alert level & vehicle hijack switches engine/rotor loop
	bus.alert_level_changed.emit(4, 10.0, Vector3.ZERO)
	for _i: int in range(20):
		director._process(0.05)
	var tension_high: float = director.current_combat_intensity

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
	bus.vehicle_exited.emit(self, null)
	var veh_exit_ok: bool = director.active_vehicle_type == &"" and veh_player != null and veh_player.stream == null

	# Glide state activates glide loop
	bus.player_state_changed.emit(&"FallState", &"GlideState")
	director._process(0.05)
	var glide_p: AudioStreamPlayer = director.get_node_or_null("GlideLoopPlayer") as AudioStreamPlayer
	var glide_on: bool = director.is_gliding and glide_p != null and glide_p.volume_db > -30.0
	bus.player_state_changed.emit(&"GlideState", &"FallState")
	director._process(0.05)
	var glide_off: bool = (not director.is_gliding) and glide_p != null and glide_p.volume_db <= -75.0

	assert_true(
		tension_high > 0.7 and heli_stream_ok and tank_stream_ok and veh_exit_ok and glide_on and glide_off,
		"Track 6C: Combat tension, Helicopter/Tank vehicle loops, and Glide wind loop respond dynamically",
		"tension=%.2f heli=%s tank=%s exit=%s glide=%s/%s" % [
			tension_high, str(heli_stream_ok), str(tank_stream_ok), str(veh_exit_ok), str(glide_on), str(glide_off)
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
