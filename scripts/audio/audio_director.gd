class_name AudioDirector
extends Node

## Full Prototype 6-Bus Audio Director:
## - Preloads all 40 mastered 44.1kHz stereo PCM WAV assets from res://assets/audio/
## - Routes voices across the 6 standard buses (Master, SFX_Player, SFX_World, Ambience, Music, UI_Radio)
## - Pooled 2D & 3D voice engine (max_sfx_voices = 16 total: 8 2D + 8 3D spatial)
## - Smoothly crossfades Manhattan Green/Red ambience + adaptive Music exploration/combat tension layers
## - Absorbs continuous speed-driven wind + glide whoosh on Ambience bus (single source of truth)
## - Drives hijacked vehicle (MBT/IFV/Gunship) engine/rotor loops with dynamic RPM/speed pitch modulation
## - Single-source semantic EventBus routing with anti-spam deduplication & strict melee-only attack_performed
## - Safe under Dummy audio driver with zero ObjectDB leaks

const BUS_MASTER: StringName = &"Master"
const BUS_SFX_PLAYER: StringName = &"SFX_Player"
const BUS_SFX_WORLD: StringName = &"SFX_World"
const BUS_AMBIENCE: StringName = &"Ambience"
const BUS_MUSIC: StringName = &"Music"
const BUS_UI_RADIO: StringName = &"UI_Radio"

const REQUIRED_BUS_NAMES: Array[StringName] = [
	BUS_MASTER,
	BUS_SFX_PLAYER,
	BUS_SFX_WORLD,
	BUS_AMBIENCE,
	BUS_MUSIC,
	BUS_UI_RADIO,
]

const SOUND_BANK_PATHS: Dictionary = {
	# Biomass & Powers (15)
	&"morph_shift": "res://assets/audio/sfx/powers/morph_shift.wav",
	&"claw_slash_1": "res://assets/audio/sfx/powers/claw_slash_1.wav",
	&"claw_slash_2": "res://assets/audio/sfx/powers/claw_slash_2.wav",
	&"claw_slash_3": "res://assets/audio/sfx/powers/claw_slash_3.wav",
	&"blade_cleave_1": "res://assets/audio/sfx/powers/blade_cleave_1.wav",
	&"blade_cleave_2": "res://assets/audio/sfx/powers/blade_cleave_2.wav",
	&"hammer_slam": "res://assets/audio/sfx/powers/hammer_slam.wav",
	&"whip_lash": "res://assets/audio/sfx/powers/whip_lash.wav",
	&"devastator_charge": "res://assets/audio/sfx/powers/devastator_charge.wav",
	&"devastator_groundspike": "res://assets/audio/sfx/powers/devastator_groundspike.wav",
	&"consume_grab": "res://assets/audio/sfx/powers/consume_grab.wav",
	&"consume_absorb": "res://assets/audio/sfx/powers/consume_absorb.wav",
	&"disguise_shift": "res://assets/audio/sfx/powers/disguise_shift.wav",
	&"shield_block": "res://assets/audio/sfx/powers/shield_block.wav",
	&"armor_equip": "res://assets/audio/sfx/powers/armor_equip.wav",
	# Locomotion & Impacts (8)
	&"heavy_land_impact": "res://assets/audio/sfx/locomotion/heavy_land_impact.wav",
	&"super_jump_launch": "res://assets/audio/sfx/locomotion/super_jump_launch.wav",
	&"air_dash_burst": "res://assets/audio/sfx/locomotion/air_dash_burst.wav",
	&"glide_whoosh_loop": "res://assets/audio/sfx/locomotion/glide_whoosh_loop.wav",
	&"wall_run_step_1": "res://assets/audio/sfx/locomotion/wall_run_step_1.wav",
	&"wall_run_step_2": "res://assets/audio/sfx/locomotion/wall_run_step_2.wav",
	&"throw_whoosh": "res://assets/audio/sfx/locomotion/throw_whoosh.wav",
	&"car_crash_impact": "res://assets/audio/sfx/locomotion/car_crash_impact.wav",
	# Combat, Factions, Vehicles & UI (14)
	&"rifle_burst": "res://assets/audio/sfx/combat/rifle_burst.wav",
	&"tank_cannon": "res://assets/audio/sfx/combat/tank_cannon.wav",
	&"heli_rocket": "res://assets/audio/sfx/combat/heli_rocket.wav",
	&"heli_rotor_loop": "res://assets/audio/sfx/combat/heli_rotor_loop.wav",
	&"tank_engine_loop": "res://assets/audio/sfx/combat/tank_engine_loop.wav",
	&"explosion_heavy": "res://assets/audio/sfx/combat/explosion_heavy.wav",
	&"explosion_distant": "res://assets/audio/sfx/combat/explosion_distant.wav",
	&"hunter_roar": "res://assets/audio/sfx/combat/hunter_roar.wav",
	&"walker_groan": "res://assets/audio/sfx/combat/walker_groan.wav",
	&"alert_siren": "res://assets/audio/sfx/combat/alert_siren.wav",
	&"strike_team_klaxon": "res://assets/audio/sfx/combat/strike_team_klaxon.wav",
	&"ui_wheel_tick": "res://assets/audio/sfx/combat/ui_wheel_tick.wav",
	&"ui_upgrade_unlock": "res://assets/audio/sfx/combat/ui_upgrade_unlock.wav",
	&"mission_complete": "res://assets/audio/sfx/combat/mission_complete.wav",
	# Manhattan Zone & Combat Ambience Loops (3)
	&"manhattan_green_city_loop": "res://assets/audio/ambience/manhattan_green_city_loop.wav",
	&"manhattan_red_infected_loop": "res://assets/audio/ambience/manhattan_red_infected_loop.wav",
	&"combat_tension_loop": "res://assets/audio/ambience/combat_tension_loop.wav",
}

const LOOPING_SFX_IDS: Array[StringName] = [
	&"glide_whoosh_loop",
	&"heli_rotor_loop",
	&"tank_engine_loop",
	&"manhattan_green_city_loop",
	&"manhattan_red_infected_loop",
	&"combat_tension_loop",
]

const VARIANT_GROUPS: Dictionary = {
	&"claw_slash": [&"claw_slash_1", &"claw_slash_2", &"claw_slash_3"],
	&"blade_cleave": [&"blade_cleave_1", &"blade_cleave_2"],
	&"wall_run_step": [&"wall_run_step_1", &"wall_run_step_2"],
}

const SFX_ALIASES: Dictionary = {
	&"fists": &"claw_slash",
	&"claws": &"claw_slash",
	&"claw": &"claw_slash",
	&"blade": &"blade_cleave",
	&"hammer": &"hammer_slam",
	&"hammerfist": &"hammer_slam",
	&"ground_pound": &"hammer_slam",
	&"whip": &"whip_lash",
	&"whipfist": &"whip_lash",
	&"musclemass": &"morph_shift",
	&"shield": &"shield_block",
	&"armor": &"armor_equip",
	&"consume": &"consume_absorb",
	&"disguise": &"disguise_shift",
	&"explosion": &"explosion_heavy",
	&"gunshot": &"rifle_burst",
	&"rifle": &"rifle_burst",
	&"cannon": &"tank_cannon",
	&"rocket": &"heli_rocket",
	&"missile": &"heli_rocket",
	&"roar": &"hunter_roar",
	&"groan": &"walker_groan",
	&"siren": &"alert_siren",
	&"klaxon": &"strike_team_klaxon",
	&"tick": &"ui_wheel_tick",
	&"wheel_tick": &"ui_wheel_tick",
	&"upgrade": &"ui_upgrade_unlock",
	&"hijack": &"car_crash_impact",
	&"block": &"shield_block",
	&"heavy_land": &"heavy_land_impact",
	&"air_dash": &"air_dash_burst",
	&"super_jump": &"super_jump_launch",
	&"throw": &"throw_whoosh",
}

const UI_RADIO_SFX_IDS: Array[StringName] = [
	&"ui_wheel_tick",
	&"ui_upgrade_unlock",
	&"mission_complete",
	&"alert_siren",
	&"strike_team_klaxon",
]

const PLAYER_SFX_IDS: Array[StringName] = [
	&"morph_shift",
	&"claw_slash_1",
	&"claw_slash_2",
	&"claw_slash_3",
	&"blade_cleave_1",
	&"blade_cleave_2",
	&"hammer_slam",
	&"whip_lash",
	&"devastator_charge",
	&"devastator_groundspike",
	&"consume_grab",
	&"consume_absorb",
	&"disguise_shift",
	&"shield_block",
	&"armor_equip",
	&"heavy_land_impact",
	&"super_jump_launch",
	&"air_dash_burst",
	&"wall_run_step_1",
	&"wall_run_step_2",
	&"throw_whoosh",
]

const NON_MELEE_ATTACK_POWER_IDS: Array[StringName] = [
	&"tank",
	&"apc",
	&"helicopter",
	&"traffic_car",
	&"vehicle",
	&"tank_cannon",
	&"heli_rocket",
	&"missile",
	&"rifle",
	&"explosive",
	&"ballistic",
]

const DOMAIN_SFX_DEDUPE_WINDOW_MS: int = 150

@export var max_sfx_voices: int = 16
@export var master_sfx_db: float = -3.0
@export var ambience_base_db: float = -16.0
@export var ambience_alert_duck_db: float = -4.0
@export var music_explore_db: float = -24.0
@export var combat_tension_max_db: float = -12.0
@export var glide_loop_max_db: float = -10.0
@export var wind_min_speed: float = 4.5
@export var wind_max_speed: float = 34.0
@export var wind_min_db: float = -42.0
@export var wind_max_db: float = -14.0
@export var wind_min_pitch: float = 0.80
@export var wind_max_pitch: float = 1.42
@export var wind_lerp_speed: float = 6.5
@export var vehicle_loop_db: float = -11.0
@export var vehicle_rpm_lerp_speed: float = 6.0
@export var silent_db: float = -80.0
@export var pitch_jitter_range: float = 0.06
@export var crossfade_speed: float = 2.0
@export var combat_decay_seconds: float = 6.5
@export var wall_step_interval: float = 0.24
@export var spatial_max_distance: float = 95.0
@export var spatial_unit_size: float = 12.0

var is_initialized: bool = false
var loaded_stream_count: int = 0
var target_infection_blend: float = 0.40
var current_infection_blend: float = 0.40
var target_combat_intensity: float = 0.0
var current_combat_intensity: float = 0.0
var active_vehicle_type: StringName = &""
var is_gliding: bool = false
var is_wall_running: bool = false
var total_sfx_played: int = 0
var last_played_sfx_id: StringName = &""
var last_played_bus: StringName = BUS_MASTER
var sfx_play_counts: Dictionary = {}

var _streams: Dictionary = {}
var _pool_2d: Array[AudioStreamPlayer] = []
var _pool_3d: Array[AudioStreamPlayer3D] = []
var _next_2d_idx: int = 0
var _next_3d_idx: int = 0
var _variant_cursor: Dictionary = {}
var _domain_sfx_last_ms: Dictionary = {}

var _amb_green_player: AudioStreamPlayer
var _amb_red_player: AudioStreamPlayer
var _music_explore_player: AudioStreamPlayer
var _combat_tension_player: AudioStreamPlayer
var _glide_loop_player: AudioStreamPlayer
var _vehicle_loop_player: AudioStreamPlayer

var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _is_dummy_driver: bool = false
var _alert_level: int = 0
var _combat_timer: float = 0.0
var _wall_step_timer: float = 0.0
var _horizontal_speed: float = 0.0
var _target_speed: float = 0.0
var _smoothed_speed: float = 0.0
var _active_vehicle: Node3D = null
var _smoothed_vehicle_speed: float = 0.0
var _manual_vehicle_speed: float = -1.0
var _is_cleaned_up: bool = false


func _ready() -> void:
	_rng.seed = 20090609
	_is_dummy_driver = AudioServer.get_driver_name() == "Dummy"
	_load_sound_bank()
	_setup_voice_pools()
	_setup_loop_players()
	_sync_initial_game_state()
	_connect_events()
	if not tree_exiting.is_connected(_cleanup_all_audio):
		tree_exiting.connect(_cleanup_all_audio)
	is_initialized = loaded_stream_count > 0 and _amb_green_player != null and _amb_red_player != null


func _exit_tree() -> void:
	_disconnect_events()
	_cleanup_all_audio()


func _load_sound_bank() -> void:
	_streams.clear()
	loaded_stream_count = 0
	for key_v: Variant in SOUND_BANK_PATHS.keys():
		var sfx_id: StringName = StringName(key_v)
		var path: String = str(SOUND_BANK_PATHS[key_v])
		if not ResourceLoader.exists(path):
			continue
		var res: Resource = ResourceLoader.load(path)
		var stream: AudioStream = res as AudioStream
		if stream == null:
			continue
		if sfx_id in LOOPING_SFX_IDS and stream is AudioStreamWAV:
			var wav: AudioStreamWAV = stream as AudioStreamWAV
			wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
			wav.loop_begin = 0
			var bytes_per_frame: int = (2 if wav.format == AudioStreamWAV.FORMAT_16_BITS else 1) * (2 if wav.stereo else 1)
			if bytes_per_frame > 0 and wav.data.size() >= bytes_per_frame:
				wav.loop_end = int(floor(float(wav.data.size()) / float(bytes_per_frame)))
		_streams[sfx_id] = stream
		loaded_stream_count += 1


func _resolve_bus(preferred_bus: StringName) -> StringName:
	if preferred_bus != &"" and AudioServer.get_bus_index(preferred_bus) != -1:
		return preferred_bus
	return BUS_MASTER


func _infer_default_bus(resolved_sfx_id: StringName, is_spatial: bool) -> StringName:
	if resolved_sfx_id in UI_RADIO_SFX_IDS:
		return BUS_UI_RADIO
	if not is_spatial and resolved_sfx_id in PLAYER_SFX_IDS:
		return BUS_SFX_PLAYER
	if resolved_sfx_id == &"heavy_land_impact" or resolved_sfx_id == &"devastator_groundspike":
		return BUS_SFX_PLAYER
	return BUS_SFX_WORLD if is_spatial else BUS_SFX_PLAYER


func _setup_voice_pools() -> void:
	var total_voices: int = maxi(max_sfx_voices, 2)
	var count_2d: int = maxi(total_voices >> 1, 1)
	var count_3d: int = maxi(total_voices - count_2d, 1)

	for i: int in range(count_2d):
		var p2d := AudioStreamPlayer.new()
		p2d.name = "SfxVoice2D_%02d" % i
		p2d.bus = _resolve_bus(BUS_SFX_PLAYER)
		p2d.volume_db = master_sfx_db
		add_child(p2d)
		_pool_2d.append(p2d)

	for i: int in range(count_3d):
		var p3d := AudioStreamPlayer3D.new()
		p3d.name = "SfxVoice3D_%02d" % i
		p3d.bus = _resolve_bus(BUS_SFX_WORLD)
		p3d.volume_db = master_sfx_db
		p3d.max_distance = spatial_max_distance
		p3d.unit_size = spatial_unit_size
		add_child(p3d)
		_pool_3d.append(p3d)


func _setup_loop_players() -> void:
	_amb_green_player = _make_loop_player("AmbienceGreenPlayer", &"manhattan_green_city_loop", silent_db, BUS_AMBIENCE)
	_amb_red_player = _make_loop_player("AmbienceRedPlayer", &"manhattan_red_infected_loop", silent_db, BUS_AMBIENCE)
	_music_explore_player = _make_loop_player("MusicExplorePlayer", &"combat_tension_loop", silent_db, BUS_MUSIC)
	if _music_explore_player != null:
		_music_explore_player.pitch_scale = 0.78
	_combat_tension_player = _make_loop_player("CombatTensionPlayer", &"combat_tension_loop", silent_db, BUS_MUSIC)
	_glide_loop_player = _make_loop_player("GlideLoopPlayer", &"glide_whoosh_loop", silent_db, BUS_AMBIENCE)
	_vehicle_loop_player = _make_loop_player("VehicleLoopPlayer", &"", silent_db, BUS_SFX_WORLD)


func _make_loop_player(node_name: String, stream_id: StringName, initial_db: float, bus_name: StringName) -> AudioStreamPlayer:
	var p := AudioStreamPlayer.new()
	p.name = node_name
	p.bus = _resolve_bus(bus_name)
	p.volume_db = initial_db
	if stream_id != &"" and _streams.has(stream_id):
		p.stream = _streams[stream_id] as AudioStream
	add_child(p)
	return p


func _sync_initial_game_state() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		return
	_alert_level = clampi(gs.alert_level, 0, 5)
	if gs.district_infection.has(gs.current_zone_id):
		target_infection_blend = clampf(float(gs.district_infection[gs.current_zone_id]), 0.0, 1.0)
		current_infection_blend = target_infection_blend
	target_combat_intensity = clampf(float(_alert_level) / 5.0, 0.0, 1.0)
	current_combat_intensity = target_combat_intensity


func _cleanup_all_audio() -> void:
	if _is_cleaned_up:
		return
	_is_cleaned_up = true

	for p2d: AudioStreamPlayer in _pool_2d:
		if p2d != null and is_instance_valid(p2d):
			p2d.stop()
			p2d.stream = null
	for p3d: AudioStreamPlayer3D in _pool_3d:
		if p3d != null and is_instance_valid(p3d):
			p3d.stop()
			p3d.stream = null
	for lp: AudioStreamPlayer in [
		_amb_green_player,
		_amb_red_player,
		_music_explore_player,
		_combat_tension_player,
		_glide_loop_player,
		_vehicle_loop_player,
	]:
		if lp != null and is_instance_valid(lp):
			lp.stop()
			lp.stream = null

	_active_vehicle = null
	_domain_sfx_last_ms.clear()
	_streams.clear()
	loaded_stream_count = 0
	is_initialized = false


func _connect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	_safe_connect(bus.player_state_changed, _on_player_state_changed)
	_safe_connect(bus.player_telemetry_updated, _on_player_telemetry_updated)
	_safe_connect(bus.player_heavy_landed, _on_player_heavy_landed)
	_safe_connect(bus.power_changed, _on_power_changed)
	_safe_connect(bus.power_wheel_toggled, _on_power_wheel_toggled)
	_safe_connect(bus.attack_performed, _on_attack_performed)
	_safe_connect(bus.damage_dealt, _on_damage_dealt)
	_safe_connect(bus.object_grabbed, _on_object_grabbed)
	_safe_connect(bus.object_thrown, _on_object_thrown)
	_safe_connect(bus.devastator_triggered, _on_devastator_triggered)
	_safe_connect(bus.entity_consumed, _on_entity_consumed)
	_safe_connect(bus.disguise_changed, _on_disguise_changed)
	_safe_connect(bus.alert_level_changed, _on_alert_level_changed)
	_safe_connect(bus.strike_team_dispatched, _on_strike_team_dispatched)
	_safe_connect(bus.faction_skirmish_started, _on_faction_skirmish_started)
	_safe_connect(bus.vehicle_hijacked, _on_vehicle_hijacked)
	_safe_connect(bus.vehicle_exited, _on_vehicle_exited)
	_safe_connect(bus.vehicle_destroyed, _on_vehicle_destroyed)
	_safe_connect(bus.zone_entered, _on_zone_entered)
	_safe_connect(bus.landmark_destroyed, _on_landmark_destroyed)
	_safe_connect(bus.upgrade_purchased, _on_upgrade_purchased)
	_safe_connect(bus.web_node_unlocked, _on_web_node_unlocked)
	_safe_connect(bus.mission_started, _on_mission_started)
	_safe_connect(bus.mission_completed, _on_mission_completed)
	_safe_connect(bus.side_event_started, _on_side_event_started)
	_safe_connect(bus.side_event_completed, _on_side_event_completed)
	_safe_connect(bus.sfx_requested, _on_sfx_requested)


func _disconnect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	_safe_disconnect(bus.player_state_changed, _on_player_state_changed)
	_safe_disconnect(bus.player_telemetry_updated, _on_player_telemetry_updated)
	_safe_disconnect(bus.player_heavy_landed, _on_player_heavy_landed)
	_safe_disconnect(bus.power_changed, _on_power_changed)
	_safe_disconnect(bus.power_wheel_toggled, _on_power_wheel_toggled)
	_safe_disconnect(bus.attack_performed, _on_attack_performed)
	_safe_disconnect(bus.damage_dealt, _on_damage_dealt)
	_safe_disconnect(bus.object_grabbed, _on_object_grabbed)
	_safe_disconnect(bus.object_thrown, _on_object_thrown)
	_safe_disconnect(bus.devastator_triggered, _on_devastator_triggered)
	_safe_disconnect(bus.entity_consumed, _on_entity_consumed)
	_safe_disconnect(bus.disguise_changed, _on_disguise_changed)
	_safe_disconnect(bus.alert_level_changed, _on_alert_level_changed)
	_safe_disconnect(bus.strike_team_dispatched, _on_strike_team_dispatched)
	_safe_disconnect(bus.faction_skirmish_started, _on_faction_skirmish_started)
	_safe_disconnect(bus.vehicle_hijacked, _on_vehicle_hijacked)
	_safe_disconnect(bus.vehicle_exited, _on_vehicle_exited)
	_safe_disconnect(bus.vehicle_destroyed, _on_vehicle_destroyed)
	_safe_disconnect(bus.zone_entered, _on_zone_entered)
	_safe_disconnect(bus.landmark_destroyed, _on_landmark_destroyed)
	_safe_disconnect(bus.upgrade_purchased, _on_upgrade_purchased)
	_safe_disconnect(bus.web_node_unlocked, _on_web_node_unlocked)
	_safe_disconnect(bus.mission_started, _on_mission_started)
	_safe_disconnect(bus.mission_completed, _on_mission_completed)
	_safe_disconnect(bus.side_event_started, _on_side_event_started)
	_safe_disconnect(bus.side_event_completed, _on_side_event_completed)
	_safe_disconnect(bus.sfx_requested, _on_sfx_requested)


func _safe_connect(sig: Signal, cb: Callable) -> void:
	if not sig.is_connected(cb):
		sig.connect(cb)


func _safe_disconnect(sig: Signal, cb: Callable) -> void:
	if sig.is_connected(cb):
		sig.disconnect(cb)


# ---------------------------------------------------------------------------
# Public Playback & Query API
# ---------------------------------------------------------------------------
func has_sfx(sfx_id: StringName) -> bool:
	var resolved: StringName = resolve_sfx_id(sfx_id, false)
	return _streams.has(resolved)


func get_stream(sfx_id: StringName) -> AudioStream:
	var resolved: StringName = resolve_sfx_id(sfx_id, false)
	if _streams.has(resolved):
		return _streams[resolved] as AudioStream
	return null


func get_voice_pool_size() -> int:
	return _pool_2d.size() + _pool_3d.size()


func set_vehicle_speed(speed_mps: float) -> void:
	_manual_vehicle_speed = maxf(speed_mps, 0.0)


func resolve_sfx_id(raw_id: StringName, advance_variant: bool = true) -> StringName:
	if _streams.has(raw_id):
		return raw_id
	var key: StringName = raw_id
	if SFX_ALIASES.has(key):
		key = StringName(SFX_ALIASES[key])
	if VARIANT_GROUPS.has(key):
		var variants: Array = VARIANT_GROUPS[key] as Array
		if not variants.is_empty():
			var idx: int = int(_variant_cursor.get(key, 0)) % variants.size()
			if advance_variant:
				_variant_cursor[key] = (idx + 1) % variants.size()
			return StringName(variants[idx])
	return key


func play_sfx_2d(
	sfx_id: StringName,
	intensity: float = 1.0,
	jitter_pitch: bool = true,
	bus_override: StringName = &""
) -> bool:
	if not is_initialized or _pool_2d.is_empty():
		return false
	var resolved: StringName = resolve_sfx_id(sfx_id, true)
	if not _streams.has(resolved):
		return false
	var stream: AudioStream = _streams[resolved] as AudioStream
	var voice: AudioStreamPlayer = _acquire_2d_voice()
	var target_bus: StringName = _resolve_bus(
		bus_override if bus_override != &"" else _infer_default_bus(resolved, false)
	)
	var clamped: float = clampf(intensity, 0.05, 1.5)
	voice.bus = target_bus
	voice.stream = stream
	voice.volume_db = master_sfx_db + linear_to_db(clamped)
	voice.pitch_scale = _pick_pitch(jitter_pitch)
	if not _is_dummy_driver:
		voice.play()
	_record_play(resolved, target_bus)
	return true


func play_sfx_3d(
	sfx_id: StringName,
	world_pos: Vector3,
	intensity: float = 1.0,
	jitter_pitch: bool = true,
	bus_override: StringName = &""
) -> bool:
	if not is_initialized or _pool_3d.is_empty():
		return false
	var resolved: StringName = resolve_sfx_id(sfx_id, true)
	if not _streams.has(resolved):
		return false
	var stream: AudioStream = _streams[resolved] as AudioStream
	var voice: AudioStreamPlayer3D = _acquire_3d_voice()
	var target_bus: StringName = _resolve_bus(
		bus_override if bus_override != &"" else _infer_default_bus(resolved, true)
	)
	var clamped: float = clampf(intensity, 0.05, 1.5)
	voice.bus = target_bus
	voice.stream = stream
	if voice.is_inside_tree():
		voice.global_position = world_pos
	else:
		voice.position = world_pos
	voice.volume_db = master_sfx_db + linear_to_db(clamped)
	voice.pitch_scale = _pick_pitch(jitter_pitch)
	if not _is_dummy_driver:
		voice.play()
	_record_play(resolved, target_bus)
	return true


func set_infection_blend(blend: float) -> void:
	target_infection_blend = clampf(blend, 0.0, 1.0)


func _acquire_2d_voice() -> AudioStreamPlayer:
	for i: int in range(_pool_2d.size()):
		var idx: int = (_next_2d_idx + i) % _pool_2d.size()
		var candidate: AudioStreamPlayer = _pool_2d[idx]
		if not candidate.playing:
			_next_2d_idx = (idx + 1) % _pool_2d.size()
			return candidate
	var stolen: AudioStreamPlayer = _pool_2d[_next_2d_idx]
	_next_2d_idx = (_next_2d_idx + 1) % _pool_2d.size()
	return stolen


func _acquire_3d_voice() -> AudioStreamPlayer3D:
	for i: int in range(_pool_3d.size()):
		var idx: int = (_next_3d_idx + i) % _pool_3d.size()
		var candidate: AudioStreamPlayer3D = _pool_3d[idx]
		if not candidate.playing:
			_next_3d_idx = (idx + 1) % _pool_3d.size()
			return candidate
	var stolen: AudioStreamPlayer3D = _pool_3d[_next_3d_idx]
	_next_3d_idx = (_next_3d_idx + 1) % _pool_3d.size()
	return stolen


func _pick_pitch(jitter: bool) -> float:
	if not jitter or pitch_jitter_range <= 0.0:
		return 1.0
	return 1.0 + _rng.randf_range(-pitch_jitter_range, pitch_jitter_range)


func _record_play(resolved_id: StringName, bus_name: StringName) -> void:
	total_sfx_played += 1
	last_played_sfx_id = resolved_id
	last_played_bus = bus_name
	var prev: int = int(sfx_play_counts.get(resolved_id, 0))
	sfx_play_counts[resolved_id] = prev + 1


func _mark_domain_sfx_played(sfx_id: StringName) -> void:
	var resolved: StringName = resolve_sfx_id(sfx_id, false)
	_domain_sfx_last_ms[resolved] = Time.get_ticks_msec()


func _is_duplicate_of_recent_domain_sfx(sfx_id: StringName) -> bool:
	var resolved: StringName = resolve_sfx_id(sfx_id, false)
	if not _domain_sfx_last_ms.has(resolved):
		return false
	var last_ms: int = int(_domain_sfx_last_ms[resolved])
	return (Time.get_ticks_msec() - last_ms) < DOMAIN_SFX_DEDUPE_WINDOW_MS


# ---------------------------------------------------------------------------
# Continuous Ambience, Adaptive Music, Speed/Glide Wind & Vehicle RPM Loops
# ---------------------------------------------------------------------------
func _process(delta: float) -> void:
	if not is_initialized:
		return
	var dt: float = minf(delta, 0.05)

	if _combat_timer > 0.0:
		_combat_timer = maxf(_combat_timer - dt, 0.0)

	var alert_drive: float = clampf(float(_alert_level) / 4.0, 0.0, 1.0)
	var active_combat_drive: float = 0.65 if _combat_timer > 0.0 else 0.0
	target_combat_intensity = maxf(alert_drive, active_combat_drive)

	var w: float = 1.0 - exp(-crossfade_speed * dt)
	current_infection_blend = lerpf(current_infection_blend, target_infection_blend, w)
	current_combat_intensity = lerpf(current_combat_intensity, target_combat_intensity, w)

	# Equal-power Manhattan Green <-> Red ambience crossfade (Ambience bus, slight duck under high alert).
	var amb_duck: float = ambience_alert_duck_db * current_combat_intensity
	var green_gain: float = cos(current_infection_blend * PI * 0.5)
	var red_gain: float = sin(current_infection_blend * PI * 0.5)
	_update_loop_volume(_amb_green_player, ambience_base_db + amb_duck + linear_to_db(maxf(green_gain, 0.0001)), green_gain > 0.02)
	_update_loop_volume(_amb_red_player, ambience_base_db + amb_duck + linear_to_db(maxf(red_gain, 0.0001)), red_gain > 0.02)

	# Smooth adaptive Music bus crossfade: brooding exploration pulse <-> high-tension combat pursuit.
	var explore_gain: float = cos(current_combat_intensity * PI * 0.5)
	var combat_gain: float = sin(current_combat_intensity * PI * 0.5)
	var explore_active: bool = explore_gain > 0.05
	var explore_db: float = (music_explore_db + linear_to_db(maxf(explore_gain, 0.0001))) if explore_active else silent_db
	_update_loop_volume(_music_explore_player, explore_db, explore_active)

	var tension_active: bool = current_combat_intensity > 0.03
	var tension_db: float = lerpf(-38.0, combat_tension_max_db, combat_gain) if tension_active else silent_db
	_update_loop_volume(_combat_tension_player, tension_db, tension_active)
	if _combat_tension_player != null and is_instance_valid(_combat_tension_player):
		_combat_tension_player.pitch_scale = lerpf(0.96, 1.12, current_combat_intensity)

	# Unified continuous speed-driven wind + glide whoosh loop on Ambience bus.
	var wind_w: float = 1.0 - exp(-wind_lerp_speed * dt)
	_smoothed_speed = lerpf(_smoothed_speed, _target_speed, wind_w)
	if is_gliding:
		var effective_glide_spd: float = maxf(maxf(_horizontal_speed, _smoothed_speed), 7.0)
		var glide_ratio: float = clampf(effective_glide_spd / 28.0, 0.25, 1.0)
		_update_loop_volume(_glide_loop_player, lerpf(-24.0, glide_loop_max_db, glide_ratio), true)
		if _glide_loop_player != null and is_instance_valid(_glide_loop_player):
			_glide_loop_player.pitch_scale = lerpf(0.90, 1.28, glide_ratio)
	elif _smoothed_speed > wind_min_speed:
		var denom: float = maxf(wind_max_speed - wind_min_speed, 1.0)
		var speed_ratio: float = clampf((_smoothed_speed - wind_min_speed) / denom, 0.0, 1.0)
		var curved: float = pow(speed_ratio, 0.72)
		_update_loop_volume(_glide_loop_player, lerpf(wind_min_db, wind_max_db, curved), true)
		if _glide_loop_player != null and is_instance_valid(_glide_loop_player):
			_glide_loop_player.pitch_scale = lerpf(wind_min_pitch, wind_max_pitch, speed_ratio)
	else:
		_update_loop_volume(_glide_loop_player, silent_db, false)
		if _glide_loop_player != null and is_instance_valid(_glide_loop_player):
			_glide_loop_player.pitch_scale = wind_min_pitch

	# Hijacked vehicle continuous engine/rotor loop with dynamic RPM/speed pitch modulation.
	if active_vehicle_type != &"":
		var raw_veh_speed: float = _resolve_active_vehicle_speed()
		var rpm_w: float = 1.0 - exp(-vehicle_rpm_lerp_speed * dt)
		_smoothed_vehicle_speed = lerpf(_smoothed_vehicle_speed, raw_veh_speed, rpm_w)
		var is_heli: bool = String(active_vehicle_type).to_lower().contains("heli")
		var max_ref_speed: float = 28.0 if is_heli else 22.0
		var rpm_ratio: float = clampf(_smoothed_vehicle_speed / max_ref_speed, 0.0, 1.0)
		var target_pitch: float = lerpf(0.88, 1.28, rpm_ratio) if is_heli else lerpf(0.78, 1.42, rpm_ratio)
		var target_db: float = lerpf(vehicle_loop_db - 3.5, vehicle_loop_db + 2.0, rpm_ratio)
		_update_loop_volume(_vehicle_loop_player, target_db, true)
		if _vehicle_loop_player != null and is_instance_valid(_vehicle_loop_player):
			_vehicle_loop_player.pitch_scale = target_pitch
	else:
		_smoothed_vehicle_speed = 0.0
		_update_loop_volume(_vehicle_loop_player, silent_db, false)

	# Wall-run rhythmic masonry footsteps.
	if is_wall_running:
		_wall_step_timer -= dt
		if _wall_step_timer <= 0.0:
			play_sfx_2d(&"wall_run_step", 0.72, true, BUS_SFX_PLAYER)
			_wall_step_timer = wall_step_interval


func _resolve_active_vehicle_speed() -> float:
	if _manual_vehicle_speed >= 0.0:
		return _manual_vehicle_speed
	if _active_vehicle != null and is_instance_valid(_active_vehicle):
		if _active_vehicle is CharacterBody3D:
			return (_active_vehicle as CharacterBody3D).velocity.length()
		if _active_vehicle is RigidBody3D:
			return (_active_vehicle as RigidBody3D).linear_velocity.length()
	return _target_speed


func _update_loop_volume(player: AudioStreamPlayer, target_db: float, should_play: bool) -> void:
	if player == null or not is_instance_valid(player):
		return
	if should_play and player.stream != null:
		player.volume_db = target_db
		if not _is_dummy_driver and not player.playing:
			player.play()
	else:
		player.volume_db = silent_db
		if player.playing:
			player.stop()


# ---------------------------------------------------------------------------
# EventBus Handlers (Single Source of Truth)
# ---------------------------------------------------------------------------
func _on_player_state_changed(previous_state: StringName, current_state: StringName) -> void:
	is_gliding = (current_state == &"GlideState")
	is_wall_running = (current_state == &"WallSprintState")
	if is_wall_running:
		_wall_step_timer = 0.06

	if current_state == &"AirDashState":
		play_sfx_2d(&"air_dash_burst", 0.92, true, BUS_SFX_PLAYER)
		_mark_domain_sfx_played(&"air_dash_burst")
	elif current_state == &"JumpState" and previous_state == &"ChargeJumpState":
		play_sfx_2d(&"super_jump_launch", 0.95, true, BUS_SFX_PLAYER)
	elif current_state == &"ConsumeState":
		play_sfx_2d(&"consume_grab", 0.90, true, BUS_SFX_PLAYER)
	elif current_state == &"DevastatorState":
		_combat_timer = combat_decay_seconds
		play_sfx_2d(&"devastator_charge", 1.0, false, BUS_SFX_PLAYER)


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	_horizontal_speed = float(telemetry.get("horizontal_speed", 0.0))
	var v_speed: float = float(telemetry.get("vertical_speed", 0.0))
	_target_speed = float(telemetry.get("total_speed", sqrt(_horizontal_speed * _horizontal_speed + v_speed * v_speed)))


func _on_player_heavy_landed(world_position: Vector3, impact_ratio: float) -> void:
	var intensity: float = lerpf(0.45, 1.15, clampf(impact_ratio, 0.0, 1.0))
	if world_position != Vector3.ZERO:
		play_sfx_3d(&"heavy_land_impact", world_position, intensity, true, BUS_SFX_PLAYER)
	else:
		play_sfx_2d(&"heavy_land_impact", intensity, true, BUS_SFX_PLAYER)
	_mark_domain_sfx_played(&"heavy_land_impact")


func _on_power_changed(_slot: StringName, power_id: StringName) -> void:
	if power_id == &"" or power_id == &"none":
		return
	if power_id == &"armor":
		play_sfx_2d(&"armor_equip", 0.95, false, BUS_SFX_PLAYER)
	elif power_id == &"shield":
		play_sfx_2d(&"shield_block", 0.80, true, BUS_SFX_PLAYER)
	else:
		play_sfx_2d(&"morph_shift", 0.88, true, BUS_SFX_PLAYER)


func _on_power_wheel_toggled(_is_open: bool) -> void:
	play_sfx_2d(&"ui_wheel_tick", 0.72, false, BUS_UI_RADIO)


func _on_attack_performed(attacker: Node, attack_type: StringName, power_id: StringName) -> void:
	_combat_timer = combat_decay_seconds
	# Strictly ignore vehicle ordnance and ranged fire; never fallback unknown IDs to claw_slash.
	if attacker != null and (attacker is VehicleBase or attacker.is_in_group("vehicle")):
		return
	if attack_type == &"ranged" or attack_type == &"explosive" or attack_type == &"ballistic":
		return
	if power_id in NON_MELEE_ATTACK_POWER_IDS:
		return

	var sfx_id: StringName = &""
	if power_id == &"blade":
		sfx_id = &"blade_cleave"
	elif power_id == &"hammerfist" or attack_type == &"ground_pound":
		sfx_id = &"hammer_slam"
	elif power_id == &"whipfist":
		sfx_id = &"whip_lash"
	elif power_id == &"claws" or power_id == &"fists":
		sfx_id = &"claw_slash"
	elif power_id == &"musclemass":
		sfx_id = &"hammer_slam" if attack_type == &"heavy" else &"claw_slash"
	elif power_id == &"hunter_roar" or attack_type == &"roar":
		sfx_id = &"hunter_roar"
	else:
		return

	if attacker is Node3D and not attacker.is_in_group("player"):
		var a3d: Node3D = attacker as Node3D
		var pos: Vector3 = a3d.global_position if a3d.is_inside_tree() else a3d.position
		play_sfx_3d(sfx_id, pos, 0.88, true, BUS_SFX_WORLD)
	else:
		play_sfx_2d(sfx_id, 0.92, true, BUS_SFX_PLAYER)


func _on_damage_dealt(target: Node, damage_info: Dictionary) -> void:
	_combat_timer = combat_decay_seconds
	var pos: Vector3 = Vector3.ZERO
	if damage_info.has("hit_position") and damage_info["hit_position"] is Vector3:
		pos = damage_info["hit_position"] as Vector3
	elif target is Node3D:
		var t3d: Node3D = target as Node3D
		pos = t3d.global_position if t3d.is_inside_tree() else t3d.position

	if bool(damage_info.get("blocked", false)):
		play_sfx_2d(&"shield_block", 0.90, true, BUS_SFX_PLAYER)
		return

	var dmg_type: StringName = StringName(str(damage_info.get("damage_type", "")))
	if dmg_type == &"explosive":
		play_sfx_3d(&"explosion_heavy", pos, 1.0, true, BUS_SFX_WORLD)
		_mark_domain_sfx_played(&"explosion_heavy")
	elif dmg_type == &"impact" and float(damage_info.get("amount", 0.0)) >= 30.0:
		play_sfx_3d(&"car_crash_impact", pos, 0.85, true, BUS_SFX_WORLD)


func _on_object_grabbed(_grabber: Node, _target: Node3D) -> void:
	play_sfx_2d(&"consume_grab", 0.72, true, BUS_SFX_PLAYER)


func _on_object_thrown(_grabber: Node, _target: Node3D, _launch_velocity: Vector3) -> void:
	play_sfx_2d(&"throw_whoosh", 0.90, true, BUS_SFX_PLAYER)


func _on_devastator_triggered(_devastator_id: StringName, world_pos: Vector3, _radius: float) -> void:
	_combat_timer = combat_decay_seconds
	if world_pos != Vector3.ZERO:
		play_sfx_3d(&"devastator_groundspike", world_pos, 1.20, false, BUS_SFX_PLAYER)
	else:
		play_sfx_2d(&"devastator_groundspike", 1.20, false, BUS_SFX_PLAYER)


func _on_entity_consumed(
	_consumer: Node,
	_victim_archetype: StringName,
	_disguise_id: StringName,
	_heal_amount: float,
	_was_stealth: bool,
	_web_node_id: StringName
) -> void:
	play_sfx_2d(&"consume_absorb", 1.0, false, BUS_SFX_PLAYER)


func _on_disguise_changed(_disguise_id: StringName, _is_disguised: bool) -> void:
	play_sfx_2d(&"disguise_shift", 0.85, true, BUS_SFX_PLAYER)


func _on_alert_level_changed(level: int, _strike_team_eta: float, _last_known_pos: Vector3) -> void:
	var prev_level: int = _alert_level
	_alert_level = clampi(level, 0, 5)
	if _alert_level > prev_level:
		if _alert_level >= 4:
			play_sfx_2d(&"strike_team_klaxon", 0.95, false, BUS_UI_RADIO)
			_mark_domain_sfx_played(&"strike_team_klaxon")
		elif _alert_level >= 2:
			play_sfx_2d(&"alert_siren", 0.82, false, BUS_UI_RADIO)
			_mark_domain_sfx_played(&"alert_siren")


func _on_strike_team_dispatched(_alert_level_in: int, target_pos: Vector3) -> void:
	_combat_timer = combat_decay_seconds
	if target_pos != Vector3.ZERO:
		play_sfx_3d(&"strike_team_klaxon", target_pos, 0.95, false, BUS_SFX_WORLD)
	else:
		play_sfx_2d(&"strike_team_klaxon", 0.95, false, BUS_UI_RADIO)
	_mark_domain_sfx_played(&"strike_team_klaxon")


func _on_faction_skirmish_started(world_pos: Vector3, _faction_a: StringName, _faction_b: StringName) -> void:
	play_sfx_3d(&"explosion_distant", world_pos, 0.78, true, BUS_SFX_WORLD)


func _on_vehicle_hijacked(_driver: Node, vehicle: Node3D, vehicle_type: StringName) -> void:
	active_vehicle_type = vehicle_type
	_active_vehicle = vehicle
	_manual_vehicle_speed = -1.0
	_smoothed_vehicle_speed = 0.0
	var type_low: String = String(vehicle_type).to_lower()
	var loop_id: StringName = &"heli_rotor_loop" if type_low.contains("heli") else &"tank_engine_loop"
	if _vehicle_loop_player != null and _streams.has(loop_id):
		_vehicle_loop_player.stream = _streams[loop_id] as AudioStream
		_vehicle_loop_player.pitch_scale = 0.88 if type_low.contains("heli") else 0.78
		_update_loop_volume(_vehicle_loop_player, vehicle_loop_db, true)
	play_sfx_2d(&"armor_equip", 0.82, true, BUS_SFX_PLAYER)


func _on_vehicle_exited(_driver: Node, _vehicle: Node3D) -> void:
	active_vehicle_type = &""
	_active_vehicle = null
	_manual_vehicle_speed = -1.0
	_smoothed_vehicle_speed = 0.0
	_update_loop_volume(_vehicle_loop_player, silent_db, false)
	if _vehicle_loop_player != null:
		_vehicle_loop_player.stream = null


func _on_vehicle_destroyed(vehicle: Node3D, world_pos: Vector3) -> void:
	_combat_timer = combat_decay_seconds
	if vehicle != null and vehicle == _active_vehicle:
		_on_vehicle_exited(null, vehicle)
	play_sfx_3d(&"explosion_heavy", world_pos, 1.15, true, BUS_SFX_WORLD)
	_mark_domain_sfx_played(&"explosion_heavy")


func _on_zone_entered(zone_id: StringName, zone_type: StringName, _display_name: String) -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs != null and gs.district_infection.has(zone_id):
		target_infection_blend = clampf(float(gs.district_infection[zone_id]), 0.0, 1.0)
		return
	var zt: String = (String(zone_type) + " " + String(zone_id)).to_lower()
	if zt.contains("red") or zt.contains("infected"):
		target_infection_blend = 0.92
	elif zt.contains("yellow") or zt.contains("quarantine"):
		target_infection_blend = 0.40
	else:
		target_infection_blend = 0.08


func _on_landmark_destroyed(_landmark_id: StringName, _landmark_type: StringName, world_pos: Vector3) -> void:
	_combat_timer = combat_decay_seconds
	play_sfx_3d(&"explosion_heavy", world_pos, 1.20, false, BUS_SFX_WORLD)
	_mark_domain_sfx_played(&"explosion_heavy")
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs != null and gs.district_infection.has(gs.current_zone_id):
		target_infection_blend = clampf(float(gs.district_infection[gs.current_zone_id]), 0.0, 1.0)


func _on_upgrade_purchased(_upgrade_id: StringName) -> void:
	play_sfx_2d(&"ui_upgrade_unlock", 0.92, false, BUS_UI_RADIO)
	_mark_domain_sfx_played(&"ui_upgrade_unlock")


func _on_web_node_unlocked(_node_id: StringName, _memory_title: String) -> void:
	play_sfx_2d(&"ui_upgrade_unlock", 0.95, false, BUS_UI_RADIO)
	_mark_domain_sfx_played(&"ui_upgrade_unlock")


func _on_mission_started(_mission_id: StringName, _title: String) -> void:
	play_sfx_2d(&"ui_wheel_tick", 0.80, false, BUS_UI_RADIO)


func _on_mission_completed(_mission_id: StringName, _ep_reward: int) -> void:
	play_sfx_2d(&"mission_complete", 1.0, false, BUS_UI_RADIO)
	_mark_domain_sfx_played(&"mission_complete")


func _on_side_event_started(_event_id: StringName, _event_type: StringName, _duration: float) -> void:
	play_sfx_2d(&"ui_wheel_tick", 0.78, false, BUS_UI_RADIO)


func _on_side_event_completed(_event_id: StringName, _medal: StringName, _ep_reward: int) -> void:
	play_sfx_2d(&"mission_complete", 0.95, false, BUS_UI_RADIO)
	_mark_domain_sfx_played(&"mission_complete")


func _on_sfx_requested(sfx_id: StringName, world_pos: Vector3, intensity: float) -> void:
	# Deduplicate redundant sfx_requested calls emitted immediately after a domain signal.
	if _is_duplicate_of_recent_domain_sfx(sfx_id):
		return
	if world_pos != Vector3.ZERO:
		play_sfx_3d(sfx_id, world_pos, intensity, true)
	else:
		play_sfx_2d(sfx_id, intensity, true)
