class_name ProceduralAudio
extends Node

## Zero-dependency procedural audio synthesizer using in-memory AudioStreamWAV buffers.
## Subscribes to EventBus for speed-driven wind, heavy landing boom, and air-dash whoosh.
## Safe under --headless (Dummy audio driver) with zero external audio assets.

@export var mix_rate: int = 22050
@export var wind_min_speed: float = 3.5
@export var wind_max_speed: float = 34.0
@export var wind_min_db: float = -46.0
@export var wind_max_db: float = -9.0
@export var wind_min_pitch: float = 0.78
@export var wind_max_pitch: float = 1.55
@export var wind_lerp_speed: float = 6.5

var is_initialized: bool = false
var heavy_land_play_count: int = 0
var air_dash_play_count: int = 0

var _wind_player: AudioStreamPlayer
var _land_player: AudioStreamPlayer
var _dash_player: AudioStreamPlayer
var _target_speed: float = 0.0
var _smoothed_speed: float = 0.0
var _is_dummy_driver: bool = false


func _ready() -> void:
	_is_dummy_driver = AudioServer.get_driver_name() == "Dummy"
	_setup_players()
	_connect_events()
	if not tree_exiting.is_connected(_cleanup_players):
		tree_exiting.connect(_cleanup_players)
	is_initialized = _wind_player != null and _land_player != null and _dash_player != null


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			GameEventBus.instance.player_telemetry_updated.disconnect(_on_player_telemetry_updated)
		if GameEventBus.instance.player_heavy_landed.is_connected(_on_player_heavy_landed):
			GameEventBus.instance.player_heavy_landed.disconnect(_on_player_heavy_landed)
		if GameEventBus.instance.player_state_changed.is_connected(_on_player_state_changed):
			GameEventBus.instance.player_state_changed.disconnect(_on_player_state_changed)
	_cleanup_players()


func _cleanup_players() -> void:
	for player_node: AudioStreamPlayer in [_wind_player, _land_player, _dash_player]:
		if player_node != null and is_instance_valid(player_node):
			player_node.stop()
			player_node.stream = null
	is_initialized = false


func _connect_events() -> void:
	if GameEventBus.instance == null:
		return
	if not GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		GameEventBus.instance.player_telemetry_updated.connect(_on_player_telemetry_updated)
	if not GameEventBus.instance.player_heavy_landed.is_connected(_on_player_heavy_landed):
		GameEventBus.instance.player_heavy_landed.connect(_on_player_heavy_landed)
	if not GameEventBus.instance.player_state_changed.is_connected(_on_player_state_changed):
		GameEventBus.instance.player_state_changed.connect(_on_player_state_changed)


func _setup_players() -> void:
	_wind_player = AudioStreamPlayer.new()
	_wind_player.name = "WindLoopPlayer"
	_wind_player.stream = _generate_wind_loop_wav(1.6)
	_wind_player.volume_db = -80.0
	_wind_player.pitch_scale = wind_min_pitch
	add_child(_wind_player)

	_land_player = AudioStreamPlayer.new()
	_land_player.name = "HeavyLandPlayer"
	_land_player.stream = _generate_heavy_land_wav(0.55)
	_land_player.volume_db = -6.0
	add_child(_land_player)

	_dash_player = AudioStreamPlayer.new()
	_dash_player.name = "AirDashPlayer"
	_dash_player.stream = _generate_air_dash_wav(0.24)
	_dash_player.volume_db = -7.0
	add_child(_dash_player)


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	var h_speed := float(telemetry.get("horizontal_speed", 0.0))
	var v_speed := float(telemetry.get("vertical_speed", 0.0))
	_target_speed = float(telemetry.get("total_speed", sqrt(h_speed * h_speed + v_speed * v_speed)))


func _on_player_heavy_landed(_world_position: Vector3, impact_ratio: float) -> void:
	if _land_player == null:
		return
	var ratio := clampf(impact_ratio, 0.05, 1.0)
	_land_player.volume_db = lerpf(-11.0, -1.5, ratio)
	_land_player.pitch_scale = lerpf(1.06, 0.82, ratio)
	if not _is_dummy_driver:
		_land_player.play()
	heavy_land_play_count += 1


func _on_player_state_changed(_previous_state: StringName, current_state: StringName) -> void:
	if current_state == &"AirDashState" and _dash_player != null:
		_dash_player.pitch_scale = 0.96
		if not _is_dummy_driver:
			_dash_player.play()
		air_dash_play_count += 1


func _process(delta: float) -> void:
	if _wind_player == null:
		return
	var weight := 1.0 - exp(-wind_lerp_speed * delta)
	_smoothed_speed = lerpf(_smoothed_speed, _target_speed, weight)

	if _smoothed_speed <= wind_min_speed:
		_wind_player.volume_db = -80.0
		_wind_player.pitch_scale = wind_min_pitch
		if _wind_player.playing:
			_wind_player.stop()
		return

	if not _is_dummy_driver and not _wind_player.playing:
		_wind_player.play()

	var denom := maxf(wind_max_speed - wind_min_speed, 1.0)
	var ratio := clampf((_smoothed_speed - wind_min_speed) / denom, 0.0, 1.0)
	var curved := pow(ratio, 0.72)
	_wind_player.volume_db = lerpf(wind_min_db, wind_max_db, curved)
	_wind_player.pitch_scale = lerpf(wind_min_pitch, wind_max_pitch, ratio)


func _generate_wind_loop_wav(duration_sec: float) -> AudioStreamWAV:
	var sample_count := maxi(int(round(duration_sec * float(mix_rate))), 256)
	var rng := RandomNumberGenerator.new()
	rng.seed = 4096

	# Generate two-pole low-pass filtered noise for smooth dark wind rush.
	var raw := PackedFloat32Array()
	raw.resize(sample_count)
	var lp1 := 0.0
	var lp2 := 0.0
	var alpha := 0.065
	for i in range(sample_count):
		var white := rng.randf_range(-1.0, 1.0)
		lp1 += alpha * (white - lp1)
		lp2 += alpha * (lp1 - lp2)
		# Gentle slow modulation so loop breathes naturally.
		var mod := 0.84 + 0.16 * sin(TAU * float(i) / float(sample_count))
		raw[i] = clampf(lp2 * 4.2 * mod, -0.95, 0.95)

	# Crossfade tail into head and trim tail so loop_end wraps continuously into sample 0.
	var fade_len := mini(sample_count / 8, 2048)
	var loop_len := sample_count - fade_len
	for i in range(fade_len):
		var t := float(i) / float(fade_len)
		raw[i] = lerpf(raw[loop_len + i], raw[i], t)
	raw.resize(loop_len)

	var wav := _pack_pcm16_wav(raw)
	wav.loop_mode = AudioStreamWAV.LOOP_FORWARD
	wav.loop_begin = 0
	wav.loop_end = loop_len
	return wav


func _generate_heavy_land_wav(duration_sec: float) -> AudioStreamWAV:
	var sample_count := maxi(int(round(duration_sec * float(mix_rate))), 256)
	var rng := RandomNumberGenerator.new()
	rng.seed = 1337

	var raw := PackedFloat32Array()
	raw.resize(sample_count)
	var phase := 0.0
	var rumble_lp := 0.0
	for i in range(sample_count):
		var t := float(i) / float(mix_rate)
		var progress := float(i) / float(sample_count)
		# Sub-bass thump dropping from 118 Hz to 32 Hz.
		var freq := lerpf(118.0, 32.0, pow(progress, 0.45))
		phase += TAU * freq / float(mix_rate)
		var sub_env := exp(-t * 6.5)
		var sub := sin(phase) * sub_env * 0.78

		# Low-passed concrete crunch transient.
		var noise := rng.randf_range(-1.0, 1.0)
		rumble_lp += 0.11 * (noise - rumble_lp)
		var crunch_env := exp(-t * 11.5)
		var impact_click := exp(-t * 48.0) * rng.randf_range(-0.35, 0.35)

		var sample := (sub + rumble_lp * 2.4 * crunch_env + impact_click) * minf(t * 160.0, 1.0)
		raw[i] = clampf(tanh(sample * 1.25), -0.98, 0.98)

	return _pack_pcm16_wav(raw)


func _generate_air_dash_wav(duration_sec: float) -> AudioStreamWAV:
	var sample_count := maxi(int(round(duration_sec * float(mix_rate))), 256)
	var rng := RandomNumberGenerator.new()
	rng.seed = 9001

	var raw := PackedFloat32Array()
	raw.resize(sample_count)
	var lp := 0.0
	var hp_prev := 0.0
	var phase := 0.0
	for i in range(sample_count):
		var t := float(i) / float(mix_rate)
		var progress := float(i) / float(sample_count)
		var attack := clampf(progress / 0.12, 0.0, 1.0)
		var decay := exp(-t * 12.5)
		var env := attack * decay

		# Sweeping dark bandpass air slice + subtle low punch.
		var white := rng.randf_range(-1.0, 1.0)
		var cutoff := lerpf(0.32, 0.07, progress)
		lp += cutoff * (white - lp)
		var bp := lp - hp_prev * 0.65
		hp_prev = lp

		var freq := lerpf(210.0, 68.0, progress)
		phase += TAU * freq / float(mix_rate)
		var punch := sin(phase) * exp(-t * 20.0) * 0.35

		raw[i] = clampf((bp * 2.8 * env) + punch, -0.95, 0.95)

	return _pack_pcm16_wav(raw)


func _pack_pcm16_wav(samples: PackedFloat32Array) -> AudioStreamWAV:
	var count := samples.size()
	var bytes := PackedByteArray()
	bytes.resize(count * 2)
	for i in range(count):
		var pcm := clampi(int(round(samples[i] * 32767.0)), -32768, 32767)
		var u16 := pcm & 0xFFFF
		bytes[i * 2] = u16 & 0xFF
		bytes[i * 2 + 1] = (u16 >> 8) & 0xFF

	var wav := AudioStreamWAV.new()
	wav.format = AudioStreamWAV.FORMAT_16_BITS
	wav.mix_rate = mix_rate
	wav.stereo = false
	wav.data = bytes
	return wav
