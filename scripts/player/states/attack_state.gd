class_name AttackState
extends PlayerState

## Data-driven melee combat FSM state implementing distinct movesets across all 6 offensive
## biomass powers:
## - Differentiated light combo chains (Claws 4-hit fast rend + bleed, Blade 3-hit wide arc,
##   Hammerfist 2-hit shockwave slam, Whipfist wide 11m sweep, Musclemass high-KB power punches,
##   Fists 3-hit martial combo)
## - Hold-RMB signature Charge Moves (charge_time >= 0.35s): Claws Groundspike line AoE,
##   Hammerfist Hammertoss frontal shockwave, Whipfist 360° Street Sweeper, Blade Spinning
##   Armor-Piercing Cleave, Fists/Musclemass Heavy Punt launcher
## - Dedicated Air Attacks when triggered airborne: Blade Air Slice (1.8x armored/tank/hunter crit),
##   Hammerfist Elbow Drop dive slam, Claws Diving Twin Rend, and aerial tracking drop-kick/slash
## - Strict Layer 4 active-window gating, attack_speed_mult scaling, dodge-cancel, and local hitstop.

const CHARGE_THRESHOLD_SEC: float = 0.35
const MAX_CHARGE_HOLD_SEC: float = 0.85

@export var combo_buffer_start_ratio: float = 0.40
@export var lunge_speed_light: float = 6.5
@export var lunge_speed_heavy: float = 8.5

var _attack_type: StringName = &"light"
var _combo_step: int = 1
var _max_combo_steps: int = 3
var _power_cfg: PowerConfig = null
var _elapsed: float = 0.0
var _duration: float = 0.36
var _queued_attack: StringName = &""
var _queued_dodge: bool = false
var _lunge_dir: Vector3 = Vector3.FORWARD

# Charge-move & air-attack runtime state
var _is_charging: bool = false
var _charge_elapsed: float = 0.0
var _is_air_attack: bool = false
var _air_dive_vy: float = 0.0
var _special_fired: bool = false
var _air_land_burst_fired: bool = false
var _active_move_id: StringName = &""
var _active_move_spec: Dictionary = {}
var _last_anim_name: StringName = &""


func get_active_move_id() -> StringName:
	return _active_move_id


func get_active_attack_type() -> StringName:
	return _attack_type


func get_combo_step() -> int:
	return _combo_step


func get_max_combo_steps(power_id: StringName) -> int:
	match power_id:
		&"claws":
			return 4
		&"hammerfist":
			return 2
		_:
			return 3


func is_charging() -> bool:
	return _is_charging


func get_charge_elapsed() -> float:
	return _charge_elapsed


func is_air_attack() -> bool:
	return _is_air_attack


func get_last_animation_name() -> StringName:
	return _last_anim_name


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_attack_type = StringName(str(data.get("attack_type", "light")))
	_power_cfg = _resolve_power_config()
	_max_combo_steps = get_max_combo_steps(_power_cfg.power_id)
	_combo_step = clampi(int(data.get("combo_step", 1)), 1, _max_combo_steps)
	_queued_dodge = false
	_queued_attack = &""
	_is_charging = false
	_charge_elapsed = 0.0
	_special_fired = false
	_air_land_burst_fired = false
	_air_dive_vy = 0.0

	var force_air: bool = (_attack_type == &"air") or bool(data.get("airborne", false))
	_is_air_attack = force_air or (not player.is_on_floor())

	var passed_charge_time: float = float(data.get("charge_time", 0.0))
	if _is_air_attack:
		_attack_type = &"air"
		_start_swing()
		return

	if _attack_type == &"charge" or passed_charge_time >= CHARGE_THRESHOLD_SEC:
		_attack_type = &"charge"
		_charge_elapsed = maxf(passed_charge_time, CHARGE_THRESHOLD_SEC)
		_start_swing()
		return

	# Support live hold-RMB charging when entering heavy attack while attack_heavy is held.
	var skip_charge: bool = bool(data.get("skip_charge", false))
	if _attack_type == &"heavy" and not skip_charge and Input.is_action_pressed(&"attack_heavy"):
		_begin_charge()
		return

	_start_swing()


func exit() -> void:
	if player.combat_component != null:
		player.combat_component.end_attack()
	if player.visual_root != null and player.visual_root.has_method("clear_action_animation"):
		player.visual_root.call("clear_action_animation")
	_queued_attack = &""
	_queued_dodge = false
	_is_charging = false
	_charge_elapsed = 0.0
	_is_air_attack = false
	_special_fired = false
	_air_land_burst_fired = false


func handle_input(event: InputEvent) -> void:
	if _is_charging:
		if event.is_action_pressed(&"sprint") and not event.is_echo():
			_queued_dodge = true
			return
		if event.is_action_released(&"attack_heavy"):
			_release_charge()
		return

	if _duration <= 0.01:
		return
	var ratio: float = _elapsed / _duration
	if event.is_action_pressed(&"sprint") and not event.is_echo():
		var min_ratio: float = get_config().dodge_cancel_min_ratio if get_config() != null else 0.25
		if ratio >= min_ratio:
			_queued_dodge = true
			return
	if _is_air_attack or _attack_type == &"charge":
		return
	if ratio < combo_buffer_start_ratio:
		return
	if event.is_action_pressed(&"attack_light") and not event.is_echo():
		_queued_attack = &"light"
	elif event.is_action_pressed(&"attack_heavy") and not event.is_echo():
		_queued_attack = &"heavy"


func physics_update(delta: float) -> void:
	if _queued_dodge:
		_execute_dodge_cancel()
		return

	if player.hitstop_controller != null and player.hitstop_controller.is_actor_frozen(player):
		return

	if _is_charging:
		_update_charge(delta)
		return

	_elapsed += delta
	var t: float = clampf(_elapsed / maxf(_duration, 0.01), 0.0, 1.0)

	# Strictly gate Layer 4 PlayerHitbox monitoring to the configured active window.
	var win_start: float = float(_active_move_spec.get("window_start", _power_cfg.active_window_start))
	var win_end: float = float(_active_move_spec.get("window_end", _power_cfg.active_window_end))
	var in_window: bool = _power_cfg != null and t >= win_start and t <= win_end
	var uses_special_only: bool = bool(_active_move_spec.get("special_only", false))
	if player.combat_component != null:
		player.combat_component.set_hitbox_active(in_window and not uses_special_only)

	# Fire signature AoE / line / shockwave effect once when entering the active window.
	if not _special_fired and t >= win_start:
		_trigger_move_special()

	# Forward combat lunge decays smoothly after active swing begins.
	var lunge_factor: float = clampf(1.0 - t * 1.55, 0.0, 1.0)
	var base_lunge: float = float(_active_move_spec.get("lunge_speed", lunge_speed_heavy if _attack_type == &"heavy" else lunge_speed_light))
	var target_horiz: Vector3 = _lunge_dir * (base_lunge * lunge_factor)
	player.apply_horizontal_velocity(target_horiz, get_config().ground_acceleration * 1.4, delta)
	player.rotate_body_toward(_lunge_dir, delta, get_config().turn_speed * 2.0)

	var pre_slide_vy: float = player.velocity.y
	if _is_air_attack:
		if _air_dive_vy < -0.1 and t >= 0.14:
			player.velocity.y = minf(player.velocity.y, _air_dive_vy)
		else:
			player.apply_gravity(delta, 0.65)
	else:
		player.apply_gravity(delta, 1.0)

	player.move_and_slide()

	if player.is_on_floor():
		if _is_air_attack and not _air_land_burst_fired:
			_trigger_air_landing_impact()
		if pre_slide_vy < -get_config().heavy_land_speed_threshold:
			player.notify_landing(pre_slide_vy)

	if t >= 1.0:
		if player.combat_component != null:
			player.combat_component.end_attack()

		if not _is_air_attack and _queued_attack != &"" and _combo_step < _max_combo_steps:
			_attack_type = _queued_attack
			_combo_step += 1
			_queued_attack = &""
			_start_swing()
			return

		_exit_to_locomotion()


func _resolve_power_config() -> PowerConfig:
	var cfg: PowerConfig = player.power_component.get_active_offensive_config() if player.power_component != null else null
	if cfg == null:
		cfg = PowerConfig.new()
	return cfg


func _begin_charge() -> void:
	_is_charging = true
	_charge_elapsed = 0.0
	_elapsed = 0.0
	_lunge_dir = _compute_attack_direction()
	player.rotate_body_toward(_lunge_dir, 1.0, 60.0)
	if player.visual_root != null:
		if player.visual_root.has_method("play_action_animation"):
			player.visual_root.call("play_action_animation", "Crouch_Idle", 0.85)
		if player.visual_root.has_method("trigger_weapon_surge"):
			player.visual_root.call("trigger_weapon_surge", 0.45)


func _update_charge(delta: float) -> void:
	_charge_elapsed += delta
	_lunge_dir = _compute_attack_direction()
	player.rotate_body_toward(_lunge_dir, delta, get_config().turn_speed * 1.6)
	player.apply_horizontal_velocity(Vector3.ZERO, get_config().ground_deceleration * 1.4, delta)
	player.apply_gravity(delta, 1.0)
	player.move_and_slide()

	if player.visual_root != null and player.visual_root.has_method("trigger_weapon_surge"):
		var ratio: float = clampf(_charge_elapsed / CHARGE_THRESHOLD_SEC, 0.0, 1.0)
		player.visual_root.call("trigger_weapon_surge", lerpf(0.35, 0.92, ratio))

	if not Input.is_action_pressed(&"attack_heavy") or _charge_elapsed >= MAX_CHARGE_HOLD_SEC:
		_release_charge()


func _release_charge() -> void:
	_is_charging = false
	if _charge_elapsed >= CHARGE_THRESHOLD_SEC:
		_attack_type = &"charge"
	else:
		_attack_type = &"heavy"
	_start_swing()


func _start_swing() -> void:
	_elapsed = 0.0
	_queued_attack = &""
	_queued_dodge = false
	_special_fired = false
	_air_land_burst_fired = false
	_power_cfg = _resolve_power_config()
	_max_combo_steps = get_max_combo_steps(_power_cfg.power_id)
	_active_move_spec = _build_move_spec(_power_cfg, _attack_type, _combo_step, _is_air_attack)
	_active_move_id = _active_move_spec.get("move_id", &"basic_attack") as StringName
	_air_dive_vy = float(_active_move_spec.get("air_dive_vy", 0.0))

	var speed_mult: float = player.power_component.get_attack_speed_multiplier() if player.power_component != null else 1.0
	var base_dur: float = float(_active_move_spec.get("duration", _power_cfg.attack_duration))
	_duration = maxf(base_dur / maxf(speed_mult, 0.25), 0.15)

	_lunge_dir = _compute_attack_direction()
	player.rotate_body_toward(_lunge_dir, 1.0, 60.0)

	if player.combat_component != null:
		player.combat_component.begin_attack(_attack_type, _power_cfg, _combo_step, _active_move_spec)

	var anim_name: StringName = _active_move_spec.get("anim", _pick_default_animation(_power_cfg, _attack_type, _combo_step)) as StringName
	_last_anim_name = anim_name
	var anim_speed: float = float(_active_move_spec.get("anim_speed", 1.15 if _attack_type == &"light" else 0.95)) * speed_mult
	var flare: float = clampf(_power_cfg.tendril_flare + (0.45 if (_attack_type == &"heavy" or _attack_type == &"charge") else 0.22), 0.20, 1.0)
	if player.visual_root != null:
		if player.visual_root.has_method("play_action_animation"):
			player.visual_root.call("play_action_animation", String(anim_name), anim_speed)
		if player.visual_root.has_method("trigger_weapon_surge"):
			player.visual_root.call("trigger_weapon_surge", flare)


func _build_move_spec(cfg: PowerConfig, attack_type: StringName, step: int, airborne: bool) -> Dictionary:
	var pid: StringName = cfg.power_id
	if airborne or attack_type == &"air":
		return _build_air_move_spec(cfg, pid)
	if attack_type == &"charge":
		return _build_charge_move_spec(cfg, pid)
	if attack_type == &"heavy":
		return _build_heavy_move_spec(cfg, pid)
	return _build_light_combo_spec(cfg, pid, step)


func _build_light_combo_spec(cfg: PowerConfig, pid: StringName, step: int) -> Dictionary:
	match pid:
		&"claws":
			# 4-hit fast rend + bleed
			var claw_anims: Array[StringName] = [cfg.anim_light_1, cfg.anim_light_2, cfg.anim_light_1, cfg.anim_heavy]
			var claw_durs: Array[float] = [0.85, 0.82, 0.80, 1.05]
			var claw_lunges: Array[float] = [8.5, 9.0, 9.5, 11.0]
			var claw_speeds: Array[float] = [1.30, 1.35, 1.42, 1.15]
			var i: int = clampi(step - 1, 0, 3)
			return {
				"move_id": StringName("claws_rend_%d" % step),
				"duration": cfg.attack_duration * claw_durs[i],
				"lunge_speed": claw_lunges[i],
				"anim": claw_anims[i],
				"anim_speed": claw_speeds[i],
				"applies_bleed": true,
				"hitbox_scale": Vector3(1.05, 1.0, 1.05),
				"knockback_mult": 1.30 if step == 4 else 0.90,
			}
		&"blade":
			# 3-hit wide heavy arc
			var blade_anims: Array[StringName] = [cfg.anim_light_1, cfg.anim_light_2, cfg.anim_heavy]
			var blade_durs: Array[float] = [1.00, 1.05, 1.20]
			var blade_lunges: Array[float] = [7.5, 8.2, 9.5]
			var blade_widths: Array[float] = [1.25, 1.38, 1.55]
			var i: int = clampi(step - 1, 0, 2)
			return {
				"move_id": StringName("blade_arc_%d" % step),
				"duration": cfg.attack_duration * blade_durs[i],
				"lunge_speed": blade_lunges[i],
				"anim": blade_anims[i],
				"anim_speed": 1.02 if step < 3 else 0.92,
				"hitbox_scale": Vector3(blade_widths[i], 1.05, 1.10),
				"knockback_mult": 1.40 if step == 3 else 1.05,
			}
		&"hammerfist":
			# 2-hit shockwave slam
			var is_finisher: bool = step >= 2
			return {
				"move_id": &"hammerfist_shockwave_slam" if is_finisher else &"hammerfist_maul_swing",
				"duration": cfg.attack_duration * (1.22 if is_finisher else 1.04),
				"lunge_speed": 6.0 if is_finisher else 5.2,
				"anim": cfg.anim_light_2 if is_finisher else cfg.anim_light_1,
				"anim_speed": 0.92 if is_finisher else 1.0,
				"hitbox_scale": Vector3(1.35 if is_finisher else 1.15, 1.05, 1.10),
				"knockback_mult": 1.65 if is_finisher else 1.30,
				"special_type": &"hammer_slam_aoe" if is_finisher else &"",
			}
		&"whipfist":
			# Wide 11m sweep
			var whip_anims: Array[StringName] = [cfg.anim_light_1, cfg.anim_light_2, cfg.anim_heavy]
			var whip_widths: Array[float] = [1.30, 1.65, 2.00]
			var i: int = clampi(step - 1, 0, 2)
			return {
				"move_id": StringName("whipfist_sweep_%d" % step),
				"duration": cfg.attack_duration * (1.12 if step == 3 else 0.98),
				"lunge_speed": 3.8 + float(i) * 0.4,
				"anim": whip_anims[i],
				"anim_speed": 1.12,
				"hitbox_scale": Vector3(whip_widths[i], 1.0, 1.0),
				"knockback_mult": 1.35 if step == 3 else 1.0,
			}
		&"musclemass":
			# High-knockback power punches
			var mm_anims: Array[StringName] = [cfg.anim_light_1, cfg.anim_light_2, cfg.anim_heavy]
			var mm_kb: Array[float] = [1.45, 1.65, 2.15]
			var i: int = clampi(step - 1, 0, 2)
			return {
				"move_id": StringName("musclemass_power_punch_%d" % step),
				"duration": cfg.attack_duration * (1.15 if step == 3 else 0.98),
				"lunge_speed": 7.8 + float(i) * 0.9,
				"anim": mm_anims[i],
				"anim_speed": 1.08,
				"hitbox_scale": Vector3(1.15, 1.05, 1.05),
				"knockback_mult": mm_kb[i],
				"upward_launch": 4.2 if step == 3 else 2.2,
			}
		_:
			# Fists: agile 3-hit martial combo (jab -> cross -> spinning kick)
			var fist_anims: Array[StringName] = [cfg.anim_light_1, cfg.anim_light_2, &"Roll"]
			var i: int = clampi(step - 1, 0, 2)
			return {
				"move_id": StringName("fists_combo_%d" % step),
				"duration": cfg.attack_duration * (1.08 if step == 3 else 0.94),
				"lunge_speed": 6.5 + float(i) * 0.85,
				"anim": fist_anims[i],
				"anim_speed": 1.22,
				"hitbox_scale": Vector3.ONE,
				"knockback_mult": 1.40 if step == 3 else 1.0,
			}


func _build_heavy_move_spec(cfg: PowerConfig, pid: StringName) -> Dictionary:
	return {
		"move_id": StringName("%s_heavy" % String(pid)),
		"duration": cfg.attack_duration * 1.25,
		"lunge_speed": lunge_speed_heavy + (1.5 if pid == &"blade" or pid == &"musclemass" else 0.0),
		"anim": cfg.anim_heavy if cfg.anim_heavy != &"" else &"Punch_Cross",
		"anim_speed": 0.95,
		"hitbox_scale": Vector3(1.25, 1.05, 1.05),
		"knockback_mult": 1.85 if pid == &"musclemass" else 1.45,
		"applies_bleed": pid == &"claws",
		"hitstop_mult": 1.35,
	}


func _build_charge_move_spec(cfg: PowerConfig, pid: StringName) -> Dictionary:
	match pid:
		&"claws":
			return {
				"move_id": &"claws_groundspike",
				"duration": 0.56,
				"lunge_speed": 3.0,
				"anim": &"Devastator_Groundspike",
				"anim_speed": 1.15,
				"special_type": &"claws_groundspike",
				"special_only": true,
				"window_start": 0.28,
				"window_end": 0.72,
				"applies_bleed": true,
				"hitstop_mult": 1.40,
			}
		&"hammerfist":
			return {
				"move_id": &"hammerfist_hammertoss",
				"duration": 0.64,
				"lunge_speed": 4.8,
				"anim": &"HeavyLand_3Pt",
				"anim_speed": 1.0,
				"special_type": &"hammerfist_hammertoss",
				"special_only": true,
				"window_start": 0.32,
				"window_end": 0.75,
				"hitstop_mult": 1.50,
			}
		&"whipfist":
			return {
				"move_id": &"whipfist_street_sweeper",
				"duration": 0.58,
				"lunge_speed": 1.8,
				"anim": &"Whip_Lash",
				"anim_speed": 0.92,
				"special_type": &"whipfist_street_sweeper",
				"special_only": true,
				"window_start": 0.24,
				"window_end": 0.74,
				"hitstop_mult": 1.35,
			}
		&"blade":
			return {
				"move_id": &"blade_spin_cleave",
				"duration": 0.58,
				"lunge_speed": 8.8,
				"anim": &"Sword_Attack_RM",
				"anim_speed": 1.05,
				"special_type": &"blade_spin_cleave",
				"special_only": true,
				"window_start": 0.24,
				"window_end": 0.72,
				"armor_pierce_bonus": 0.16,
				"hitstop_mult": 1.45,
			}
		_:
			# Fists & Musclemass: Heavy Punt high-knockback launcher
			return {
				"move_id": StringName("%s_heavy_punt" % String(pid)),
				"duration": 0.50,
				"lunge_speed": 10.5,
				"anim": &"Hammer_Slam" if pid == &"musclemass" else &"Punch_Cross",
				"anim_speed": 0.95,
				"damage_mult": 1.45,
				"knockback_mult": 2.60 if pid == &"musclemass" else 2.25,
				"upward_launch": 8.5,
				"armor_pierce_bonus": 0.25,
				"hitbox_scale": Vector3(1.35, 1.15, 1.25),
				"hitstop_mult": 1.50,
			}


func _build_air_move_spec(cfg: PowerConfig, pid: StringName) -> Dictionary:
	match pid:
		&"blade":
			return {
				"move_id": &"blade_air_slice",
				"duration": 0.56,
				"lunge_speed": 10.5,
				"air_dive_vy": -22.0,
				"anim": &"Blade_Combo_3",
				"anim_speed": 1.12,
				"damage_mult": 1.25,
				"armored_crit_mult": 1.80,
				"armor_pierce_bonus": 0.14,
				"hitbox_scale": Vector3(1.55, 1.45, 1.25),
				"window_start": 0.16,
				"window_end": 0.85,
				"air_land_aoe": &"blade_air_slice",
				"hitstop_mult": 1.50,
			}
		&"hammerfist":
			return {
				"move_id": &"hammerfist_elbow_drop",
				"duration": 0.62,
				"lunge_speed": 7.5,
				"air_dive_vy": -30.0,
				"anim": &"HeavyLand_3Pt",
				"anim_speed": 1.05,
				"damage_mult": 1.35,
				"knockback_mult": 1.85,
				"armor_pierce_bonus": 0.08,
				"hitbox_scale": Vector3(1.50, 1.40, 1.25),
				"window_start": 0.18,
				"window_end": 0.88,
				"air_land_aoe": &"hammerfist_elbow_drop",
				"hitstop_mult": 1.55,
			}
		&"claws":
			return {
				"move_id": &"claws_diving_twin_rend",
				"duration": 0.48,
				"lunge_speed": 12.5,
				"air_dive_vy": -18.0,
				"anim": &"Hunter_Pounce",
				"anim_speed": 1.20,
				"damage_mult": 1.15,
				"applies_bleed": true,
				"hitbox_scale": Vector3(1.30, 1.30, 1.20),
				"window_start": 0.16,
				"window_end": 0.82,
				"air_land_aoe": &"claws_diving_twin_rend",
				"hitstop_mult": 1.25,
			}
		&"whipfist":
			return {
				"move_id": &"whipfist_air_lash",
				"duration": 0.48,
				"lunge_speed": 6.5,
				"air_dive_vy": -12.0,
				"anim": &"Whip_Lash",
				"anim_speed": 1.12,
				"damage_mult": 1.05,
				"hitbox_scale": Vector3(1.65, 1.35, 1.05),
				"window_start": 0.18,
				"window_end": 0.80,
				"hitstop_mult": 1.15,
			}
		&"musclemass":
			return {
				"move_id": &"musclemass_air_smash",
				"duration": 0.50,
				"lunge_speed": 10.0,
				"air_dive_vy": -22.0,
				"anim": &"Hammer_Slam",
				"anim_speed": 1.08,
				"damage_mult": 1.20,
				"knockback_mult": 2.00,
				"hitbox_scale": Vector3(1.30, 1.30, 1.15),
				"window_start": 0.16,
				"window_end": 0.84,
				"air_land_aoe": &"musclemass_air_smash",
				"hitstop_mult": 1.35,
			}
		_:
			return {
				"move_id": &"fists_air_dropkick",
				"duration": 0.44,
				"lunge_speed": 11.0,
				"air_dive_vy": -16.0,
				"anim": &"Jump_Land",
				"anim_speed": 1.15,
				"damage_mult": 1.10,
				"knockback_mult": 1.55,
				"hitbox_scale": Vector3(1.20, 1.25, 1.20),
				"window_start": 0.16,
				"window_end": 0.80,
				"hitstop_mult": 1.15,
			}


func _trigger_move_special() -> void:
	_special_fired = true
	var spec_type: StringName = _active_move_spec.get("special_type", &"") as StringName
	if spec_type == &"" or player.combat_component == null:
		return

	var base_heavy: float = player.combat_component.compute_scaled_damage(_power_cfg.damage_heavy, _power_cfg)
	match spec_type:
		&"hammer_slam_aoe":
			var slam_dmg: float = player.combat_component.compute_scaled_damage(_power_cfg.damage_light * 1.15, _power_cfg)
			player.combat_component.perform_radial_aoe(
				player.global_position + _lunge_dir * 1.8,
				5.0,
				slam_dmg,
				20.0,
				&"blunt",
				0.90,
				0.065
			)
			if GameEventBus.instance != null:
				GameEventBus.instance.camera_shake_requested.emit(0.32)
				GameEventBus.instance.sfx_requested.emit(&"hammer_slam", player.global_position, 0.90)
		&"claws_groundspike":
			# Ranged forward line AoE groundspike!
			player.combat_component.perform_line_aoe(
				player.global_position,
				_lunge_dir,
				14.0,
				1.85,
				base_heavy * 1.45,
				18.0,
				&"pierce",
				0.65,
				0.065,
				true
			)
			if GameEventBus.instance != null:
				GameEventBus.instance.camera_shake_requested.emit(0.42)
				GameEventBus.instance.sfx_requested.emit(&"devastator_groundspike", player.global_position, 0.82)
		&"hammerfist_hammertoss":
			# Frontal shockwave AoE flipping vehicles & armored targets!
			player.combat_component.perform_line_aoe(
				player.global_position,
				_lunge_dir,
				11.0,
				3.2,
				base_heavy * 1.40,
				28.0,
				&"blunt",
				0.95,
				0.08
			)
			if GameEventBus.instance != null:
				GameEventBus.instance.player_heavy_landed.emit(player.global_position + _lunge_dir * 2.2, 0.65)
				GameEventBus.instance.camera_shake_requested.emit(0.55)
				GameEventBus.instance.sfx_requested.emit(&"hammer_slam", player.global_position, 1.0)
		&"whipfist_street_sweeper":
			# 360° wide radial whip slash around player (scaled by whipfist_range_mult)!
			var r_mult: float = maxf(BiomassPowerComponent.read_upgrade_modifier("whipfist_range_mult", 1.0), 0.5)
			player.combat_component.perform_radial_aoe(
				player.global_position,
				9.5 * r_mult,
				base_heavy * 1.35,
				16.0,
				&"slash",
				0.55,
				0.055
			)
			if GameEventBus.instance != null:
				GameEventBus.instance.camera_shake_requested.emit(0.32)
				GameEventBus.instance.sfx_requested.emit(&"whip_lash", player.global_position, 1.0)
		&"blade_spin_cleave":
			# Spinning heavy armor-piercing cleave!
			player.combat_component.perform_radial_aoe(
				player.global_position + _lunge_dir * 1.1,
				4.8,
				base_heavy * 1.50,
				18.0,
				&"slash",
				0.92,
				0.08
			)
			if GameEventBus.instance != null:
				GameEventBus.instance.camera_shake_requested.emit(0.40)
				GameEventBus.instance.sfx_requested.emit(&"blade_cleave", player.global_position, 1.0)


func _trigger_air_landing_impact() -> void:
	_air_land_burst_fired = true
	var aoe_type: StringName = _active_move_spec.get("air_land_aoe", &"") as StringName
	if aoe_type == &"" or player.combat_component == null:
		return

	var base_heavy: float = player.combat_component.compute_scaled_damage(_power_cfg.damage_heavy, _power_cfg)
	match aoe_type:
		&"blade_air_slice":
			player.combat_component.perform_radial_aoe(
				player.global_position + _lunge_dir * 0.8,
				4.5,
				base_heavy * 1.25,
				16.0,
				&"slash",
				0.90,
				0.08,
				1.80,
				false,
				true
			)
			if GameEventBus.instance != null:
				GameEventBus.instance.camera_shake_requested.emit(0.45)
				GameEventBus.instance.sfx_requested.emit(&"blade_cleave", player.global_position, 1.0)
		&"hammerfist_elbow_drop":
			player.combat_component.perform_radial_aoe(
				player.global_position,
				7.0,
				base_heavy * 1.35,
				26.0,
				&"blunt",
				0.95,
				0.085,
				1.0,
				false,
				true
			)
			if GameEventBus.instance != null:
				GameEventBus.instance.player_heavy_landed.emit(player.global_position, 0.80)
				GameEventBus.instance.camera_shake_requested.emit(0.65)
				GameEventBus.instance.sfx_requested.emit(&"hammer_slam", player.global_position, 1.0)
		&"claws_diving_twin_rend":
			var claw_dmg: float = player.combat_component.compute_scaled_damage(_power_cfg.damage_light * 1.65, _power_cfg)
			player.combat_component.perform_radial_aoe(
				player.global_position + _lunge_dir * 0.7,
				3.8,
				claw_dmg,
				11.0,
				&"slash",
				0.40,
				0.055,
				1.0,
				true,
				true
			)
			if GameEventBus.instance != null:
				GameEventBus.instance.sfx_requested.emit(&"claw_slash", player.global_position, 0.95)
		&"musclemass_air_smash":
			player.combat_component.perform_radial_aoe(
				player.global_position,
				5.2,
				base_heavy * 1.15,
				26.0,
				&"blunt",
				0.70,
				0.07,
				1.0,
				false,
				true
			)
			if GameEventBus.instance != null:
				GameEventBus.instance.camera_shake_requested.emit(0.45)
				GameEventBus.instance.sfx_requested.emit(&"hammer_slam", player.global_position, 0.92)


func _compute_attack_direction() -> Vector3:
	if player.targeting_component != null:
		var search_range: float = maxf(
			(player.power_component.get_effective_range(_power_cfg) if player.power_component != null else _power_cfg.range_m) + 3.5,
			14.0 if _is_air_attack else 8.0
		)
		var target: Node3D = player.targeting_component.get_soft_target(search_range)
		if target != null and is_instance_valid(target):
			var to_t: Vector3 = target.global_position - player.global_position
			to_t.y = 0.0
			if to_t.length_squared() > 0.01:
				return to_t.normalized()
	var input_dir: Vector3 = player.get_camera_relative_direction()
	if not input_dir.is_zero_approx():
		return input_dir
	return player.get_camera_forward()


func _pick_default_animation(cfg: PowerConfig, attack_type: StringName, step: int) -> StringName:
	if attack_type == &"heavy" or attack_type == &"charge" or step >= 3:
		return cfg.anim_heavy if cfg.anim_heavy != &"" else &"Punch_Cross"
	if step == 2:
		return cfg.anim_light_2 if cfg.anim_light_2 != &"" else &"Punch_Cross"
	return cfg.anim_light_1 if cfg.anim_light_1 != &"" else &"Punch_Jab"


func _execute_dodge_cancel() -> void:
	_queued_dodge = false
	_is_charging = false
	var cfg: PlayerMovementConfig = get_config()
	if player.hitstop_controller != null:
		player.hitstop_controller.unfreeze_actor(player)
	if player.combat_component != null:
		player.combat_component.end_attack()
	if player.health_component != null:
		player.health_component.set_invulnerable(cfg.dodge_iframe_duration)

	var input_dir: Vector3 = player.get_camera_relative_direction()
	var dodge_dir: Vector3 = input_dir if not input_dir.is_zero_approx() else -player.get_body_forward()
	dodge_dir.y = 0.0
	if dodge_dir.length_squared() > 0.0001:
		dodge_dir = dodge_dir.normalized()
	else:
		dodge_dir = Vector3.BACK

	player.velocity.x = dodge_dir.x * cfg.dodge_burst_speed
	player.velocity.z = dodge_dir.z * cfg.dodge_burst_speed
	player.rotate_body_toward(dodge_dir, 1.0, 60.0)
	player.air_horizontal_speed_cap = maxf(cfg.move_speed, cfg.dodge_burst_speed)

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"air_dash", player.global_position, 0.7)

	if not player.is_on_floor():
		if player.can_air_dash() and state_machine.has_state(&"AirDashState"):
			state_machine.transition_to(&"AirDashState")
		else:
			state_machine.transition_to(&"FallState")
		return

	if player.is_sprint_pressed() and not input_dir.is_zero_approx():
		state_machine.transition_to(&"SprintState")
	elif not input_dir.is_zero_approx():
		state_machine.transition_to(&"MoveState")
	else:
		state_machine.transition_to(&"IdleState")


func _exit_to_locomotion() -> void:
	if not player.is_on_floor():
		state_machine.transition_to(&"FallState")
		return
	var move_dir: Vector3 = player.get_camera_relative_direction()
	if not move_dir.is_zero_approx():
		var next_st: StringName = &"SprintState" if player.is_sprint_pressed() else &"MoveState"
		state_machine.transition_to(next_st)
	else:
		state_machine.transition_to(&"IdleState")
