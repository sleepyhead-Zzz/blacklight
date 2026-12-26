class_name DisguiseStealthComponent
extends Node

## Blacklight Disguise & Stealth Suspicion component attached to Player.
## Manages Subject Zero's true form vs acquired human disguises (Civilian, Aegis Trooper,
## Aegis Commander, Aegis Heavy), monitors suspicious actions when witnessed by
## Aegis Division units, blows cover when suspicion reaches 1.0 or on overt biomass exposure,
## and supports quick `disguise_toggle` when out of enemy line of sight.

signal cover_blown(reason: StringName, world_pos: Vector3)
signal disguise_applied(disguise_id: StringName, model_path: String)

const DISGUISE_MODEL_FALLBACKS: Dictionary = {
	&"zero": "res://assets/remodeled/hero/subject_zero.glb",
	&"civilian": "res://assets/remodeled/characters/civilian/civilian_m1.glb",
	&"civilian_m1": "res://assets/remodeled/characters/civilian/civilian_m1.glb",
	&"civilian_m2": "res://assets/remodeled/characters/civilian/civilian_m2.glb",
	&"civilian_f1": "res://assets/remodeled/characters/civilian/civilian_f1.glb",
	&"civilian_f2": "res://assets/remodeled/characters/civilian/civilian_f2.glb",
	&"aegis_trooper": "res://assets/remodeled/characters/aegis/aegis_trooper.glb",
	&"aegis_commander": "res://assets/remodeled/characters/aegis/aegis_commander.glb",
	&"aegis_heavy": "res://assets/remodeled/characters/aegis/aegis_heavy.glb",
}

const SUSPICIOUS_PARKOUR_STATES: Array[StringName] = [
	&"WallSprintState",
	&"GlideState",
	&"AirDashState",
	&"GroundPoundState",
	&"DevastatorState",
	&"GrabState",
	&"VehicleHijackState",
]

const OVERT_COMBAT_STATES: Array[StringName] = [
	&"AttackState",
	&"DevastatorState",
	&"GroundPoundState",
]

@export_group("Witness & Suspicion Rates")
@export var witness_range: float = 32.0
@export var witness_fov_deg: float = 135.0
@export var peripheral_awareness_range: float = 4.5
@export var los_scan_interval: float = 0.10
@export var suspicion_decay_rate: float = 0.28
@export var suspicion_sprint_rate: float = 0.35
@export var suspicion_parkour_rate: float = 0.85
@export var suspicion_power_rate: float = 1.60
@export var suspicion_threshold: float = 0.20
@export var los_world_mask: int = 1

@export_group("Patsy Framing")
@export var patsy_range: float = 22.0
@export var patsy_cooldown: float = 18.0
@export var patsy_duration: float = 12.0
@export var patsy_max_alert_level: int = 2
@export var patsy_suspicion_reduction: float = 0.50
@export var patsy_evasion_grace_sec: float = 2.5
@export var patsy_evasion_boost: float = 0.15

var player: Player = null

var active_disguise_id: StringName = &"zero"
var is_disguised: bool = false
var stored_disguise_id: StringName = &"zero"
var stored_disguise_faction: StringName = &"player"
var stored_disguise_model_path: String = ""

var suspicion_ratio: float = 0.0
var stealth_state: StringName = &"clear"
var disguise_compromised: bool = false
var is_witnessed_by_aegis: bool = false
var patsy_cooldown_remaining: float = 0.0
var last_patsy_target: Node3D = null

var _current_player_state: StringName = &"IdleState"
var _active_offensive_power: StringName = &"fists"
var _active_defensive_power: StringName = &"none"
var _forced_witness_override: int = -1 # -1=auto, 0=unseen, 1=witnessed (for deterministic testing)
var _last_emitted_state: StringName = &"clear"
var _last_emitted_suspicion: float = -1.0
var _los_scan_accum: float = 0.0
var _los_scan_count: int = 0
var _witness_cache_dirty: bool = true
var _cached_witness_state: Dictionary = {
	"witnessed": false,
	"witness_count": 0,
	"primary_witness": null,
	"witness_pos": Vector3.ZERO,
	"scan_count": 0,
	"scan_hz": 10.0,
}
var _patsy_grace_timer: float = 0.0


func _ready() -> void:
	add_to_group("disguise_stealth_component")
	_resolve_player()
	_sync_from_game_state()
	_connect_events()


func _exit_tree() -> void:
	_disconnect_events()


func _resolve_player() -> void:
	if player != null:
		return
	var parent_node: Node = get_parent()
	if parent_node is Player:
		player = parent_node as Player
	elif owner is Player:
		player = owner as Player


func _sync_from_game_state() -> void:
	if BlacklightGameState.instance == null:
		return
	var gs: BlacklightGameState = BlacklightGameState.instance
	_active_offensive_power = gs.active_offensive_power
	_active_defensive_power = gs.active_defensive_power
	active_disguise_id = gs.active_disguise_id
	is_disguised = gs.is_disguised
	if is_disguised:
		stored_disguise_id = active_disguise_id
		stored_disguise_faction = _infer_faction_from_disguise(active_disguise_id)
		stored_disguise_model_path = resolve_disguise_model_path(active_disguise_id, "")


func _connect_events() -> void:
	if GameEventBus.instance == null:
		return
	var bus: GameEventBus = GameEventBus.instance
	if not bus.player_state_changed.is_connected(_on_player_state_changed):
		bus.player_state_changed.connect(_on_player_state_changed)
	if not bus.power_changed.is_connected(_on_power_changed):
		bus.power_changed.connect(_on_power_changed)
	if not bus.attack_performed.is_connected(_on_attack_performed):
		bus.attack_performed.connect(_on_attack_performed)
	if not bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.connect(_on_devastator_triggered)
	if not bus.alert_level_changed.is_connected(_on_alert_level_changed):
		bus.alert_level_changed.connect(_on_alert_level_changed)


func _disconnect_events() -> void:
	if GameEventBus.instance == null:
		return
	var bus: GameEventBus = GameEventBus.instance
	if bus.player_state_changed.is_connected(_on_player_state_changed):
		bus.player_state_changed.disconnect(_on_player_state_changed)
	if bus.power_changed.is_connected(_on_power_changed):
		bus.power_changed.disconnect(_on_power_changed)
	if bus.attack_performed.is_connected(_on_attack_performed):
		bus.attack_performed.disconnect(_on_attack_performed)
	if bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.disconnect(_on_devastator_triggered)
	if bus.alert_level_changed.is_connected(_on_alert_level_changed):
		bus.alert_level_changed.disconnect(_on_alert_level_changed)


func _unhandled_input(event: InputEvent) -> void:
	if InputMap.has_action(&"disguise_toggle") and event.is_action_pressed(&"disguise_toggle") and not event.is_echo():
		toggle_disguise()


func _physics_process(delta: float) -> void:
	_resolve_player()
	patsy_cooldown_remaining = maxf(patsy_cooldown_remaining - delta, 0.0)
	_patsy_grace_timer = maxf(_patsy_grace_timer - delta, 0.0)

	# Authoritative 10Hz witness LoS scan shared with AlertDirector (replaces duplicate 60Hz full-roster raycasts).
	var interval: float = maxf(los_scan_interval, 0.02)
	_los_scan_accum += delta
	if _witness_cache_dirty or _los_scan_accum >= interval:
		_los_scan_accum = fmod(_los_scan_accum, interval)
		_refresh_witness_cache()

	var suspicious_rate: float = _evaluate_suspicious_activity_rate()
	if is_witnessed_by_aegis and suspicious_rate > 0.0 and _patsy_grace_timer <= 0.0:
		add_suspicion(suspicious_rate * delta, &"suspicious_behavior")
	elif suspicion_ratio > 0.0 and not disguise_compromised:
		suspicion_ratio = maxf(suspicion_ratio - suspicion_decay_rate * delta, 0.0)
		_refresh_stealth_state()


func set_witness_override(mode: int) -> void:
	## Test/debug helper: -1 = automatic LoS scan, 0 = force unseen, 1 = force witnessed.
	_forced_witness_override = mode
	if mode == 0:
		is_witnessed_by_aegis = false
		_cached_witness_state["witnessed"] = false
		_cached_witness_state["witness_count"] = 0
		_cached_witness_state["primary_witness"] = null
		_witness_cache_dirty = false
	elif mode == 1:
		is_witnessed_by_aegis = true
		_cached_witness_state["witnessed"] = true
		_cached_witness_state["witness_count"] = 1
		_cached_witness_state["primary_witness"] = null
		_witness_cache_dirty = false
	else:
		_witness_cache_dirty = true


func get_los_scan_count() -> int:
	return _los_scan_count


func get_witness_state(force_refresh: bool = false, ignore_node: Node = null) -> Dictionary:
	## Authoritative 10Hz witness LoS state exposed to AlertDirector, ConsumeState, and UI.
	var scan_hz: float = 1.0 / maxf(los_scan_interval, 0.02)
	if _forced_witness_override == 0:
		return {
			"witnessed": false,
			"witness_count": 0,
			"primary_witness": null,
			"witness_pos": Vector3.ZERO,
			"scan_count": _los_scan_count,
			"scan_hz": scan_hz,
		}
	if _forced_witness_override == 1:
		return {
			"witnessed": true,
			"witness_count": 1,
			"primary_witness": null,
			"witness_pos": Vector3.ZERO,
			"scan_count": _los_scan_count,
			"scan_hz": scan_hz,
		}
	if ignore_node != null:
		return _evaluate_witness_scan(ignore_node)
	if force_refresh or _witness_cache_dirty:
		_refresh_witness_cache()
	return _cached_witness_state.duplicate()


func is_player_witnessed(ignore_node: Node = null) -> bool:
	if _forced_witness_override == 0:
		return false
	if _forced_witness_override == 1:
		return true
	if ignore_node != null:
		return bool(_evaluate_witness_scan(ignore_node).get("witnessed", false))
	var state: Dictionary = get_witness_state(true)
	return bool(state.get("witnessed", false))


func _refresh_witness_cache() -> void:
	_witness_cache_dirty = false
	if _forced_witness_override == 0:
		is_witnessed_by_aegis = false
		_cached_witness_state["witnessed"] = false
		_cached_witness_state["witness_count"] = 0
		_cached_witness_state["primary_witness"] = null
		return
	if _forced_witness_override == 1:
		is_witnessed_by_aegis = true
		_cached_witness_state["witnessed"] = true
		_cached_witness_state["witness_count"] = 1
		_cached_witness_state["primary_witness"] = null
		return
	_los_scan_count += 1
	_cached_witness_state = _evaluate_witness_scan(null)
	is_witnessed_by_aegis = bool(_cached_witness_state.get("witnessed", false))


func _evaluate_witness_scan(ignore_node: Node = null) -> Dictionary:
	var scan_hz: float = 1.0 / maxf(los_scan_interval, 0.02)
	var out: Dictionary = {
		"witnessed": false,
		"witness_count": 0,
		"primary_witness": null,
		"witness_pos": Vector3.ZERO,
		"scan_count": _los_scan_count,
		"scan_hz": scan_hz,
	}
	if player == null or not is_inside_tree():
		return out

	var witnesses: Array[Node] = _collect_aegis_witnesses()
	if witnesses.is_empty():
		return out

	var player_eye: Vector3 = player.global_position + Vector3(0.0, 1.4, 0.0)
	var cos_half_fov: float = cos(deg_to_rad(witness_fov_deg * 0.5))
	var max_dist_sq: float = witness_range * witness_range
	var peripheral_dist_sq: float = peripheral_awareness_range * peripheral_awareness_range
	var space_state: PhysicsDirectSpaceState3D = null
	var world: World3D = player.get_world_3d()
	if world != null:
		space_state = world.direct_space_state

	var count: int = 0
	var primary: Node3D = null
	var primary_dist_sq: float = INF

	for w: Node in witnesses:
		if w == ignore_node or w == player or not (w is Node3D):
			continue
		if w.has_method("is_dead") and bool(w.call("is_dead")):
			continue
		if w.has_method("is_patsy_framed") and bool(w.call("is_patsy_framed")):
			continue
		if w.has_method("is_patsy") and bool(w.call("is_patsy")):
			continue
		var w3d: Node3D = w as Node3D
		var w_eye: Vector3 = w3d.global_position + Vector3(0.0, 1.5, 0.0)
		var to_player: Vector3 = player_eye - w_eye
		var dist_sq: float = to_player.length_squared()
		if dist_sq > max_dist_sq:
			continue
		if dist_sq > 0.01:
			var forward: Vector3 = Vector3.ZERO
			if w3d.has_method("get_body_forward"):
				var fwd_v: Variant = w3d.call("get_body_forward")
				if fwd_v is Vector3:
					forward = fwd_v as Vector3
			if forward.length_squared() < 0.001:
				forward = -w3d.global_transform.basis.z
			forward.y = 0.0
			var horiz: Vector3 = Vector3(to_player.x, 0.0, to_player.z)
			if forward.length_squared() > 0.001 and horiz.length_squared() > 0.001:
				if forward.normalized().dot(horiz.normalized()) < cos_half_fov:
					# Close-quarters 360-degree peripheral awareness (< 4.5m) still detects overt actions.
					if dist_sq > peripheral_dist_sq:
						continue
		if space_state != null:
			var exclude_rids: Array[RID] = [player.get_rid()]
			if w is CollisionObject3D:
				exclude_rids.append((w as CollisionObject3D).get_rid())
			var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
				w_eye,
				player_eye,
				los_world_mask,
				exclude_rids
			)
			var hit: Dictionary = space_state.intersect_ray(query)
			if not hit.is_empty():
				continue
		count += 1
		if dist_sq < primary_dist_sq:
			primary_dist_sq = dist_sq
			primary = w3d

	out["witnessed"] = count > 0
	out["witness_count"] = count
	out["primary_witness"] = primary
	out["witness_pos"] = primary.global_position if primary != null else Vector3.ZERO
	return out


func can_use_patsy_disguise() -> bool:
	if not is_disguised:
		return false
	if active_disguise_id == &"aegis_commander":
		return true
	if _infer_faction_from_disguise(active_disguise_id) == &"aegis":
		if BlacklightGameState.instance != null and BlacklightGameState.instance.has_upgrade(&"upg_stl_patsy_evasion"):
			return true
	return false


func find_patsy_target(explicit_target: Node3D = null) -> Node3D:
	_resolve_player()
	if explicit_target != null:
		return explicit_target if _is_valid_patsy_target(explicit_target) else null

	# Prefer currently locked-on military trooper if within patsy_range.
	if player != null and player.targeting_component != null:
		var locked: Node3D = player.targeting_component.get_locked_target()
		if locked != null and _is_valid_patsy_target(locked):
			return locked

	if player == null or not is_inside_tree():
		return null

	var origin: Vector3 = player.global_position
	var view_fwd: Vector3 = player.get_camera_forward()
	var best_in_view: Node3D = null
	var best_in_view_score: float = INF
	var best_fallback: Node3D = null
	var best_fallback_dist: float = INF

	for w: Node in _collect_aegis_witnesses():
		if not (w is Node3D):
			continue
		var candidate: Node3D = w as Node3D
		if not _is_valid_patsy_target(candidate):
			continue
		var to_cand: Vector3 = candidate.global_position - origin
		var dist: float = to_cand.length()
		var horiz: Vector3 = Vector3(to_cand.x, 0.0, to_cand.z)
		var dot_val: float = 1.0
		if horiz.length_squared() > 0.001:
			dot_val = view_fwd.dot(horiz.normalized())
		if dot_val >= 0.15:
			var score: float = dist + (1.0 - dot_val) * 10.0
			if score < best_in_view_score:
				best_in_view_score = score
				best_in_view = candidate
		if dist < best_fallback_dist:
			best_fallback_dist = dist
			best_fallback = candidate

	return best_in_view if best_in_view != null else best_fallback


func try_trigger_patsy(explicit_target: Node3D = null) -> bool:
	## Patsy Framing Mechanic: while disguised as a military commander (or military trooper with
	## upg_stl_patsy_evasion) at Alert <= 2, point out a nearby military trooper within 22m
	## so squadmates turn on the framed soldier, halving player suspicion and granting evasion grace.
	_resolve_player()
	if not can_use_patsy_disguise():
		return false
	if patsy_cooldown_remaining > 0.0:
		return false

	var cur_alert: int = 0
	if AlertDirector.instance != null:
		cur_alert = AlertDirector.instance.alert_level
	elif BlacklightGameState.instance != null:
		cur_alert = BlacklightGameState.instance.alert_level
	if cur_alert > patsy_max_alert_level:
		return false

	var target: Node3D = find_patsy_target(explicit_target)
	if target == null:
		return false

	patsy_cooldown_remaining = patsy_cooldown
	_patsy_grace_timer = patsy_evasion_grace_sec
	last_patsy_target = target

	if target.has_method("mark_as_patsy"):
		target.call("mark_as_patsy", patsy_duration)

	suspicion_ratio = clampf(suspicion_ratio * (1.0 - clampf(patsy_suspicion_reduction, 0.0, 1.0)), 0.0, 1.0)
	if suspicion_ratio < 1.0 and cur_alert <= 1:
		disguise_compromised = false
	_refresh_stealth_state()

	if AlertDirector.instance != null and AlertDirector.instance.has_method("grant_patsy_evasion_buffer"):
		AlertDirector.instance.call("grant_patsy_evasion_buffer", patsy_evasion_grace_sec, patsy_evasion_boost)

	var framer: Node = player if player != null else self
	var pos: Vector3 = player.global_position if player != null else Vector3.ZERO
	if GameEventBus.instance != null:
		GameEventBus.instance.patsy_triggered.emit(framer, target, patsy_duration)
		GameEventBus.instance.sfx_requested.emit(&"strike_team_klaxon", pos, 0.6)

	_witness_cache_dirty = true
	return true


func _is_valid_patsy_target(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target) or target == player:
		return false
	if target is ViralDetector or target.is_in_group("viral_detector") or target.is_in_group("military_base") or target.is_in_group("vehicle"):
		return false
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		return false
	if target.has_method("is_patsy_framed") and bool(target.call("is_patsy_framed")):
		return false
	if target.has_method("is_patsy") and bool(target.call("is_patsy")):
		return false
	var is_aegis: bool = target.is_in_group("aegis") or target.is_in_group("faction_aegis")
	if not is_aegis and target.has_method("get_faction"):
		is_aegis = StringName(str(target.call("get_faction"))) == &"aegis"
	if not is_aegis:
		return false
	if player != null and player.global_position.distance_to(target.global_position) > patsy_range:
		return false
	return true


func acquire_and_apply_disguise(
	disguise_id: StringName,
	faction: StringName = &"civilian",
	model_path: String = "",
	was_stealth: bool = true
) -> void:
	if disguise_id == &"" or disguise_id == &"zero":
		return
	stored_disguise_id = disguise_id
	stored_disguise_faction = faction if faction != &"" else _infer_faction_from_disguise(disguise_id)
	stored_disguise_model_path = resolve_disguise_model_path(disguise_id, model_path)

	active_disguise_id = stored_disguise_id
	is_disguised = true

	if was_stealth:
		disguise_compromised = false
		suspicion_ratio = 0.0
		_set_stealth_state(&"clear", 0.0)
	else:
		blow_cover(&"overt_consume")

	_apply_visual_swap(stored_disguise_model_path)
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_disguise(active_disguise_id)
	elif GameEventBus.instance != null:
		GameEventBus.instance.disguise_changed.emit(active_disguise_id, true)
	disguise_applied.emit(active_disguise_id, stored_disguise_model_path)


func toggle_disguise() -> bool:
	var witnessed: bool = is_player_witnessed()
	is_witnessed_by_aegis = witnessed

	if is_disguised:
		drop_disguise(witnessed)
		return true

	if stored_disguise_id == &"" or stored_disguise_id == &"zero":
		return false

	# If player tries to shapeshift into a disguise while directly watched by Aegis Division, cover blows immediately.
	if witnessed:
		active_disguise_id = stored_disguise_id
		is_disguised = true
		_apply_visual_swap(stored_disguise_model_path)
		if BlacklightGameState.instance != null:
			BlacklightGameState.instance.set_disguise(active_disguise_id)
		blow_cover(&"witnessed_shapeshift")
		return false

	# Clean unseen disguise shift: restores cover and notifies AlertDirector for Evasion clear!
	active_disguise_id = stored_disguise_id
	is_disguised = true
	disguise_compromised = false
	suspicion_ratio = 0.0
	_apply_visual_swap(stored_disguise_model_path)

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_disguise(active_disguise_id)
	elif GameEventBus.instance != null:
		GameEventBus.instance.disguise_changed.emit(active_disguise_id, true)

	if GameEventBus.instance != null:
		var pos: Vector3 = player.global_position if player != null else Vector3.ZERO
		GameEventBus.instance.sfx_requested.emit(&"disguise_shift", pos, 0.9)

	_set_stealth_state(&"clear", 0.0)
	disguise_applied.emit(active_disguise_id, stored_disguise_model_path)

	if AlertDirector.instance != null:
		AlertDirector.instance.notify_unseen_disguise_swap(active_disguise_id)
	return true


func drop_disguise(was_witnessed: bool = false) -> void:
	if not is_disguised and active_disguise_id == &"zero":
		return
	active_disguise_id = &"zero"
	is_disguised = false
	var hero_path: String = resolve_disguise_model_path(&"zero", "")
	# Empty path instructs PlayerVisualController.swap_disguise_model("") to restore Subject Zero (DropinHero).
	_apply_visual_swap("")

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_disguise(&"zero")
	elif GameEventBus.instance != null:
		GameEventBus.instance.disguise_changed.emit(&"zero", false)

	if GameEventBus.instance != null:
		var pos: Vector3 = player.global_position if player != null else Vector3.ZERO
		GameEventBus.instance.sfx_requested.emit(&"disguise_shift", pos, 0.85)

	disguise_applied.emit(&"zero", hero_path)
	if was_witnessed:
		blow_cover(&"witnessed_unmask")


func add_suspicion(delta_suspicion: float, reason: StringName = &"suspicious_behavior") -> void:
	if delta_suspicion <= 0.0:
		return
	var rate_mult: float = maxf(UpgradeManager.get_modifier_value(&"suspicion_rate_mult", 1.0), 0.05)
	suspicion_ratio = clampf(suspicion_ratio + delta_suspicion * rate_mult, 0.0, 1.0)
	if suspicion_ratio >= 1.0:
		blow_cover(reason)
	else:
		_refresh_stealth_state()


func blow_cover(reason: StringName = &"compromised") -> void:
	disguise_compromised = true
	suspicion_ratio = 1.0
	_set_stealth_state(&"compromised", 1.0)
	var pos: Vector3 = player.global_position if player != null else Vector3.ZERO
	cover_blown.emit(reason, pos)
	if AlertDirector.instance != null:
		AlertDirector.instance.report_cover_blown(pos, reason)


func clear_compromise() -> void:
	disguise_compromised = false
	suspicion_ratio = 0.0
	_set_stealth_state(&"clear", 0.0)


func get_apparent_faction() -> StringName:
	if is_disguised and not disguise_compromised:
		return stored_disguise_faction
	return &"player"


func has_active_biomass_power() -> bool:
	var offensive_exposed: bool = _active_offensive_power != &"fists" and _active_offensive_power != &"none" and _active_offensive_power != &""
	var defensive_exposed: bool = _active_defensive_power != &"none" and _active_defensive_power != &""
	return offensive_exposed or defensive_exposed


func resolve_disguise_model_path(disguise_id: StringName, explicit_path: String) -> String:
	if not explicit_path.is_empty():
		return explicit_path
	if DISGUISE_MODEL_FALLBACKS.has(disguise_id):
		return str(DISGUISE_MODEL_FALLBACKS[disguise_id])
	return str(DISGUISE_MODEL_FALLBACKS[&"zero"])


func _evaluate_suspicious_activity_rate() -> float:
	if has_active_biomass_power():
		return suspicion_power_rate
	if _current_player_state in OVERT_COMBAT_STATES:
		return suspicion_power_rate
	if _current_player_state == &"VehicleHijackState" and _is_player_disguise_boarded_vehicle():
		return 0.0
	if _current_player_state in SUSPICIOUS_PARKOUR_STATES:
		return suspicion_parkour_rate
	if _current_player_state == &"SprintState":
		return suspicion_sprint_rate
	if _current_player_state == &"ChargeJumpState" and player != null and player.jump_charge_ratio > 0.35:
		return suspicion_parkour_rate
	return 0.0


func _is_player_disguise_boarded_vehicle() -> bool:
	if player == null or player.state_machine == null:
		return false
	var cur_state: State = player.state_machine.current_state
	if cur_state != null and cur_state.has_method("is_disguise_boarded"):
		return bool(cur_state.call("is_disguise_boarded"))
	var hijack_state: Node = player.state_machine.get_node_or_null("VehicleHijackState")
	if hijack_state != null and hijack_state.has_method("is_disguise_boarded"):
		return bool(hijack_state.call("is_disguise_boarded"))
	return false


func _refresh_stealth_state() -> void:
	if disguise_compromised:
		if AlertDirector.instance != null and AlertDirector.instance.is_evading:
			_set_stealth_state(&"evading", suspicion_ratio)
		else:
			_set_stealth_state(&"compromised", suspicion_ratio)
	elif suspicion_ratio >= suspicion_threshold:
		_set_stealth_state(&"suspicious", suspicion_ratio)
	else:
		_set_stealth_state(&"clear", suspicion_ratio)


func _set_stealth_state(new_state: StringName, new_suspicion: float) -> void:
	stealth_state = new_state
	suspicion_ratio = clampf(new_suspicion, 0.0, 1.0)
	var changed_sig: bool = (
		stealth_state != _last_emitted_state
		or absf(suspicion_ratio - _last_emitted_suspicion) >= 0.02
	)
	if not changed_sig:
		return
	_last_emitted_state = stealth_state
	_last_emitted_suspicion = suspicion_ratio
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_stealth_state(stealth_state, suspicion_ratio)
	elif GameEventBus.instance != null:
		GameEventBus.instance.stealth_state_changed.emit(stealth_state, suspicion_ratio)


func _apply_visual_swap(model_path: String) -> void:
	if player == null:
		return
	if player.has_method("set_disguise_visual"):
		player.call("set_disguise_visual", model_path)
	elif player.visual_root != null and player.visual_root.has_method("swap_disguise_model"):
		player.visual_root.call("swap_disguise_model", model_path)


func _collect_aegis_witnesses() -> Array[Node]:
	var result: Array[Node] = []
	if not is_inside_tree():
		return result
	var seen: Dictionary = {}
	for grp: String in ["aegis", "faction_aegis", "ai_actor"]:
		for n: Node in get_tree().get_nodes_in_group(grp):
			var nid: int = n.get_instance_id()
			if seen.has(nid):
				continue
			if grp == "ai_actor":
				if not n.has_method("get_faction"):
					continue
				if StringName(str(n.call("get_faction"))) != &"aegis":
					continue
			seen[nid] = true
			result.append(n)
	return result


func _infer_faction_from_disguise(disguise_id: StringName) -> StringName:
	var s: String = String(disguise_id).to_lower()
	if s.begins_with("aegis") or s.contains("trooper") or s.contains("commander") or s.contains("marine"):
		return &"aegis"
	if s == "zero" or s.is_empty():
		return &"player"
	return &"civilian"


func _on_player_state_changed(_previous_state: StringName, current_state: StringName) -> void:
	_current_player_state = current_state


func _on_power_changed(slot: StringName, power_id: StringName) -> void:
	if slot == &"offensive":
		_active_offensive_power = power_id
	elif slot == &"defensive":
		_active_defensive_power = power_id
	if has_active_biomass_power() and is_player_witnessed():
		blow_cover(&"witnessed_biomass_power")


func _on_attack_performed(attacker: Node, _attack_type: StringName, _power_id: StringName) -> void:
	if attacker == player and is_player_witnessed():
		blow_cover(&"witnessed_attack")


func _on_devastator_triggered(_devastator_id: StringName, _world_pos: Vector3, _radius: float) -> void:
	if is_player_witnessed():
		blow_cover(&"witnessed_devastator")


func _on_alert_level_changed(level: int, _eta: float, _last_known_pos: Vector3) -> void:
	if level == 0:
		disguise_compromised = false
		suspicion_ratio = 0.0
		_set_stealth_state(&"clear", 0.0)
	elif level >= 2 and AlertDirector.instance != null and AlertDirector.instance.is_evading:
		_set_stealth_state(&"evading", suspicion_ratio)
