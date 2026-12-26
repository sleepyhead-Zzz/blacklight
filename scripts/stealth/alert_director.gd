class_name AlertDirector
extends Node

## Blacklight Aegis Division Alert Escalation, Line-of-Sight Tracking, Evasion, and Strike Team Director.
## Alert Levels:
##   0 = Clear
##   1 = Suspicious (local investigation)
##   2 = Alert (Aegis foot patrols hostile)
##   3 = Hunted (IFVs + reinforcements)
##   4 = Strike Team (Gunships + Commanders)
##   5 = Full Lockdown (MBTs + Aegis Gunships)

static var instance: AlertDirector

signal evasion_progress_changed(progress: float, is_evading: bool)

@export_group("Escalation Thresholds (Heat)")
@export var heat_level_1: float = 15.0
@export var heat_level_2: float = 35.0
@export var heat_level_3: float = 75.0
@export var heat_level_4: float = 130.0
@export var heat_level_5: float = 200.0
@export var max_heat: float = 260.0

@export_group("Heat Awards")
@export var heat_cover_blown: float = 40.0
@export var heat_overt_consume: float = 45.0
@export var heat_viral_detector: float = 55.0
@export var heat_aegis_kill: float = 24.0
@export var heat_civilian_kill_witnessed: float = 14.0
@export var heat_vehicle_hijack: float = 50.0
@export var heat_vehicle_destroyed: float = 45.0
@export var heat_devastator: float = 65.0
@export var heat_military_base_destroyed: float = 90.0

@export_group("LoS, Evasion & Strike Team Timers")
@export var los_sight_range: float = 32.0
@export var los_fov_deg: float = 135.0
@export var los_peripheral_range: float = 4.5
@export var los_scan_interval: float = 0.10
@export var los_world_mask: int = 1
@export var los_break_grace_sec: float = 1.4
@export var base_evasion_duration: float = 6.0
@export var evasion_duration_per_level: float = 2.0
@export var disguised_evasion_speed_mult: float = 1.65
@export var unseen_disguise_clear_bonus: float = 0.45 ## Accelerates remaining evasion bar by 45% once per evasion cycle
@export var search_investigation_duration: float = 8.0
@export var search_notify_radius: float = 55.0
@export var strike_team_interval_l3: float = 22.0
@export var strike_team_interval_l4: float = 16.0
@export var strike_team_interval_l5: float = 11.0
@export var suspicion_passive_decay_per_sec: float = 6.0

var alert_level: int = 0
var ambient_alert_floor: int = 0
var heat_score: float = 0.0
var player_in_los: bool = false
var time_since_last_seen: float = 0.0
var last_known_position: Vector3 = Vector3.ZERO
var is_evading: bool = false
var evasion_progress: float = 0.0
var strike_team_eta: float = 0.0
var strike_team_dispatch_count: int = 0
var last_search_dispatch_count: int = 0

var _forced_los_override: int = -1 # -1=auto, 0=unseen, 1=seen
var _tracked_player: Node3D = null
var _evasion_swap_bonus_used: bool = false
var _compromised_disguise_id: StringName = &""
var _patsy_grace_timer: float = 0.0
var _search_dispatched_for_break: bool = false
var _was_in_los: bool = false
var _standalone_los_accum: float = 0.0
var _standalone_los_cached: bool = false
var _standalone_los_dirty: bool = true


func _enter_tree() -> void:
	instance = self
	add_to_group("alert_director")


func _ready() -> void:
	_connect_events()
	_sync_initial_district_floor()
	_sync_to_game_state(false)


func _exit_tree() -> void:
	_disconnect_events()
	if instance == self:
		instance = null


func _connect_events() -> void:
	if GameEventBus.instance == null:
		return
	var bus: GameEventBus = GameEventBus.instance
	if not bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.connect(_on_entity_consumed)
	if not bus.entity_killed.is_connected(_on_entity_killed):
		bus.entity_killed.connect(_on_entity_killed)
	if not bus.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		bus.vehicle_hijacked.connect(_on_vehicle_hijacked)
	if not bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.connect(_on_vehicle_destroyed)
	if not bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.connect(_on_devastator_triggered)
	if not bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.connect(_on_landmark_destroyed)
	if not bus.zone_entered.is_connected(_on_zone_entered):
		bus.zone_entered.connect(_on_zone_entered)
	if not bus.player_died.is_connected(_on_player_died):
		bus.player_died.connect(_on_player_died)


func _disconnect_events() -> void:
	if GameEventBus.instance == null:
		return
	var bus: GameEventBus = GameEventBus.instance
	if bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.disconnect(_on_entity_consumed)
	if bus.entity_killed.is_connected(_on_entity_killed):
		bus.entity_killed.disconnect(_on_entity_killed)
	if bus.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		bus.vehicle_hijacked.disconnect(_on_vehicle_hijacked)
	if bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.disconnect(_on_vehicle_destroyed)
	if bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.disconnect(_on_devastator_triggered)
	if bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.disconnect(_on_landmark_destroyed)
	if bus.zone_entered.is_connected(_on_zone_entered):
		bus.zone_entered.disconnect(_on_zone_entered)
	if bus.player_died.is_connected(_on_player_died):
		bus.player_died.disconnect(_on_player_died)


func set_tracked_player(p: Node3D) -> void:
	_tracked_player = p


func set_los_override(mode: int) -> void:
	## Deterministic override for headless tests: -1=auto, 0=out of LoS, 1=in LoS.
	_forced_los_override = mode
	if mode == 0:
		player_in_los = false
		_standalone_los_cached = false
		_standalone_los_dirty = false
	elif mode == 1:
		player_in_los = true
		_standalone_los_cached = true
		_standalone_los_dirty = false
	else:
		_standalone_los_dirty = true


func set_ambient_alert_floor(floor_level: int) -> void:
	ambient_alert_floor = clampi(floor_level, 0, 5)
	if alert_level < ambient_alert_floor:
		alert_level = ambient_alert_floor
		heat_score = maxf(heat_score, _min_heat_for_level(ambient_alert_floor))
		_sync_to_game_state(true)


func grant_patsy_evasion_buffer(grace_sec: float = 2.5, evasion_boost: float = 0.15) -> void:
	_patsy_grace_timer = maxf(_patsy_grace_timer, maxf(grace_sec, 0.0))
	if alert_level >= 1 and alert_level <= 2 and evasion_boost > 0.0:
		time_since_last_seen = maxf(time_since_last_seen, los_break_grace_sec)
		if alert_level == 2:
			is_evading = true
			var rem: float = maxf(1.0 - evasion_progress, 0.0)
			evasion_progress = clampf(evasion_progress + rem * clampf(evasion_boost, 0.0, 0.5), 0.0, 0.99)
			evasion_progress_changed.emit(evasion_progress, true)


func reset_alert() -> void:
	ambient_alert_floor = 0
	alert_level = 0
	heat_score = 0.0
	player_in_los = false
	_was_in_los = false
	time_since_last_seen = 0.0
	is_evading = false
	evasion_progress = 0.0
	strike_team_eta = 0.0
	_evasion_swap_bonus_used = false
	_compromised_disguise_id = &""
	_patsy_grace_timer = 0.0
	_search_dispatched_for_break = false
	_sync_to_game_state(true)
	if GameEventBus.instance != null:
		GameEventBus.instance.stealth_state_changed.emit(&"clear", 0.0)
	evasion_progress_changed.emit(0.0, false)


func _drop_to_ambient_floor() -> void:
	alert_level = ambient_alert_floor
	heat_score = _min_heat_for_level(ambient_alert_floor)
	player_in_los = false
	time_since_last_seen = 0.0
	is_evading = false
	evasion_progress = 0.0
	strike_team_eta = 0.0
	_evasion_swap_bonus_used = false
	_compromised_disguise_id = &""
	_search_dispatched_for_break = false
	_sync_to_game_state(true)
	if GameEventBus.instance != null:
		GameEventBus.instance.stealth_state_changed.emit(&"clear", 0.0)
	evasion_progress_changed.emit(0.0, false)


func _physics_process(delta: float) -> void:
	var player_node: Node3D = _resolve_player()
	_patsy_grace_timer = maxf(_patsy_grace_timer - delta, 0.0)

	# Enforce active district ambient_alert_floor so alert never decays below the zone baseline.
	if alert_level < ambient_alert_floor:
		set_ambient_alert_floor(ambient_alert_floor)

	var prev_in_los: bool = _was_in_los
	player_in_los = _query_authoritative_los(player_node, delta)
	_was_in_los = player_in_los

	if alert_level <= 0:
		if heat_score > 0.0 and not player_in_los:
			heat_score = maxf(heat_score - suspicion_passive_decay_per_sec * delta, 0.0)
		return

	var effective_in_los: bool = player_in_los and _patsy_grace_timer <= 0.0
	if effective_in_los:
		time_since_last_seen = 0.0
		_search_dispatched_for_break = false
		_record_compromised_disguise(player_node)
		if player_node != null:
			last_known_position = player_node.global_position
		if is_evading:
			is_evading = false
			evasion_progress = 0.0
			_evasion_swap_bonus_used = false
			evasion_progress_changed.emit(0.0, false)
			if BlacklightGameState.instance != null:
				BlacklightGameState.instance.set_stealth_state(&"compromised", 1.0)
		_tick_strike_team(delta)
	else:
		time_since_last_seen += delta
		if prev_in_los and alert_level >= 1 and not _search_dispatched_for_break:
			_dispatch_search_investigation(last_known_position, search_investigation_duration)
		if alert_level == 1:
			if ambient_alert_floor >= 1:
				# Inside a hostile floor>=1 district (e.g. red_infected_core): hold at floor level.
				heat_score = maxf(heat_score - suspicion_passive_decay_per_sec * 1.5 * delta, _min_heat_for_level(ambient_alert_floor))
				return
			# Level 1 (Suspicious) cools down naturally when unseen in floor-0 districts.
			heat_score = maxf(heat_score - suspicion_passive_decay_per_sec * 1.5 * delta, 0.0)
			if heat_score < heat_level_1:
				_drop_to_ambient_floor()
				return
		elif time_since_last_seen >= los_break_grace_sec:
			if not is_evading:
				is_evading = true
				_evasion_swap_bonus_used = false
				if not _search_dispatched_for_break:
					_dispatch_search_investigation(last_known_position, search_investigation_duration)
				if BlacklightGameState.instance != null:
					BlacklightGameState.instance.set_stealth_state(&"evading", 0.5)
			var duration: float = maxf(base_evasion_duration + float(alert_level - 2) * evasion_duration_per_level, 0.05)
			var speed_mult: float = 1.0
			if BlacklightGameState.instance != null and BlacklightGameState.instance.is_disguised:
				speed_mult = disguised_evasion_speed_mult
			speed_mult *= maxf(UpgradeManager.get_modifier_value(&"evasion_speed_mult", 1.0), 0.1)
			evasion_progress = clampf(evasion_progress + (delta * speed_mult) / duration, 0.0, 1.0)
			evasion_progress_changed.emit(evasion_progress, true)
			if evasion_progress >= 1.0:
				complete_evasion()
				return


func _tick_strike_team(delta: float) -> void:
	if alert_level < 3:
		strike_team_eta = 0.0
		return
	if strike_team_eta <= 0.0:
		strike_team_eta = _get_strike_team_interval(alert_level)
	strike_team_eta = maxf(strike_team_eta - delta, 0.0)
	if strike_team_eta <= 0.0:
		dispatch_strike_team()
		strike_team_eta = _get_strike_team_interval(alert_level)


func dispatch_strike_team() -> void:
	if alert_level < 3:
		return
	strike_team_dispatch_count += 1
	if GameEventBus.instance != null:
		GameEventBus.instance.strike_team_dispatched.emit(alert_level, last_known_position)
		GameEventBus.instance.sfx_requested.emit(&"strike_team_klaxon", last_known_position, 1.0)


func complete_evasion() -> void:
	var prev_level: int = alert_level
	_drop_to_ambient_floor()
	if prev_level >= 2 and is_inside_tree():
		for n: Node in get_tree().get_nodes_in_group("disguise_stealth_component"):
			if n.has_method("clear_compromise"):
				n.call("clear_compromise")


func notify_unseen_disguise_swap(disguise_id: StringName) -> bool:
	## Realistic Alert Evasion: swapping to a DIFFERENT disguise while unseen during Evading
	## accelerates the remaining evasion bar by unseen_disguise_clear_bonus (45%) once per
	## evasion cycle, and NEVER 1-frame clears Alert 5 to 0.
	if alert_level < 2 or not is_evading or _evasion_swap_bonus_used:
		return false
	if disguise_id == &"" or disguise_id == &"zero":
		return false
	if _compromised_disguise_id != &"" and disguise_id == _compromised_disguise_id:
		return false
	var player_node: Node3D = _resolve_player()
	if check_player_witnessed(player_node):
		return false

	var bonus_ratio: float = clampf(unseen_disguise_clear_bonus, 0.0, 0.95)
	var remaining: float = maxf(1.0 - evasion_progress, 0.0)
	evasion_progress = clampf(evasion_progress + remaining * bonus_ratio, 0.0, 0.99)
	_evasion_swap_bonus_used = true
	evasion_progress_changed.emit(evasion_progress, true)
	return true


func report_cover_blown(world_pos: Vector3, _reason: StringName = &"compromised") -> void:
	last_known_position = world_pos
	time_since_last_seen = 0.0
	is_evading = false
	evasion_progress = 0.0
	_evasion_swap_bonus_used = false
	_search_dispatched_for_break = false
	_record_compromised_disguise(_resolve_player())
	add_heat(heat_cover_blown, world_pos, 2)


func report_viral_detector_trigger(detector_pos: Vector3, player_pos: Vector3) -> void:
	last_known_position = player_pos
	time_since_last_seen = 0.0
	is_evading = false
	evasion_progress = 0.0
	_evasion_swap_bonus_used = false
	_search_dispatched_for_break = false
	_record_compromised_disguise(_resolve_player())
	add_heat(heat_viral_detector, player_pos, 2)
	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"strike_team_klaxon", detector_pos, 1.0)


func report_player_spotted(player_pos: Vector3, heat_delta: float = 15.0) -> void:
	player_in_los = true
	time_since_last_seen = 0.0
	last_known_position = player_pos
	is_evading = false
	evasion_progress = 0.0
	_evasion_swap_bonus_used = false
	_search_dispatched_for_break = false
	_record_compromised_disguise(_resolve_player())
	add_heat(heat_delta, player_pos, 1)


func add_heat(amount: float, world_pos: Vector3 = Vector3.ZERO, min_level: int = 0) -> void:
	if amount > 0.0:
		heat_score = clampf(heat_score + amount, 0.0, max_heat)
	if world_pos != Vector3.ZERO:
		last_known_position = world_pos

	var computed_level: int = _compute_level_from_heat(heat_score)
	var target_level: int = maxi(maxi(computed_level, clampi(min_level, 0, 5)), ambient_alert_floor)
	if target_level > alert_level:
		var prev_level: int = alert_level
		alert_level = target_level
		heat_score = maxf(heat_score, _min_heat_for_level(alert_level))
		time_since_last_seen = 0.0
		is_evading = false
		evasion_progress = 0.0
		_evasion_swap_bonus_used = false
		_search_dispatched_for_break = false
		_record_compromised_disguise(_resolve_player())
		if alert_level >= 3 and prev_level < 3:
			strike_team_eta = _get_strike_team_interval(alert_level)
			dispatch_strike_team()
		elif alert_level >= 4 and prev_level < alert_level:
			strike_team_eta = _get_strike_team_interval(alert_level)
			dispatch_strike_team()
		_sync_to_game_state(true)
		if GameEventBus.instance != null and alert_level >= 2:
			GameEventBus.instance.sfx_requested.emit(&"alert_siren", last_known_position, clampf(float(alert_level) / 5.0, 0.4, 1.0))
	elif target_level == alert_level and alert_level >= 1:
		_sync_to_game_state(false)


func get_alert_label() -> String:
	match alert_level:
		0:
			return "CLEAR"
		1:
			return "SUSPICIOUS"
		2:
			return "ALERT"
		3:
			return "HUNTED"
		4:
			return "STRIKE TEAM"
		_:
			return "LOCKDOWN"


func check_player_witnessed(player_node: Node3D = null, ignore_node: Node = null) -> bool:
	if _forced_los_override == 0:
		return false
	if _forced_los_override == 1:
		return true
	var p: Node3D = player_node if player_node != null else _resolve_player()
	var stealth_comp: DisguiseStealthComponent = _resolve_stealth_component(p)
	if stealth_comp != null:
		return bool(stealth_comp.get_witness_state(ignore_node != null, ignore_node).get("witnessed", false))
	return _direct_check_player_witnessed(p, ignore_node)


func _query_authoritative_los(player_node: Node3D, delta: float) -> bool:
	if _forced_los_override == 0:
		return false
	if _forced_los_override == 1:
		return true
	# Reuse DisguiseStealthComponent's authoritative 10Hz witness cache (zero duplicate raycasts).
	var stealth_comp: DisguiseStealthComponent = _resolve_stealth_component(player_node)
	if stealth_comp != null:
		return bool(stealth_comp.get_witness_state(false).get("witnessed", false))
	# Standalone fallback (e.g. unit tests without DisguiseStealthComponent) also throttled to 10Hz.
	var interval: float = maxf(los_scan_interval, 0.02)
	_standalone_los_accum += delta
	if _standalone_los_dirty or _standalone_los_accum >= interval:
		_standalone_los_accum = fmod(_standalone_los_accum, interval)
		_standalone_los_dirty = false
		_standalone_los_cached = _direct_check_player_witnessed(player_node, null)
	return _standalone_los_cached


func _direct_check_player_witnessed(p: Node3D, ignore_node: Node = null) -> bool:
	if p == null or not is_inside_tree():
		return false

	var max_dist_sq: float = los_sight_range * los_sight_range
	var peripheral_dist_sq: float = los_peripheral_range * los_peripheral_range
	var cos_half_fov: float = cos(deg_to_rad(los_fov_deg * 0.5))
	var p_eye: Vector3 = p.global_position + Vector3(0.0, 1.4, 0.0)
	var space_state: PhysicsDirectSpaceState3D = null
	var world: World3D = p.get_world_3d()
	if world != null:
		space_state = world.direct_space_state

	var seen: Dictionary = {}
	for grp: String in ["aegis", "faction_aegis", "ai_actor"]:
		for n: Node in get_tree().get_nodes_in_group(grp):
			if n == ignore_node or n == p or not (n is Node3D):
				continue
			var nid: int = n.get_instance_id()
			if seen.has(nid):
				continue
			seen[nid] = true
			if grp == "ai_actor":
				if not n.has_method("get_faction"):
					continue
				if StringName(str(n.call("get_faction"))) != &"aegis":
					continue
			if n.has_method("is_dead") and bool(n.call("is_dead")):
				continue
			if n.has_method("is_patsy_framed") and bool(n.call("is_patsy_framed")):
				continue
			if n.has_method("is_patsy") and bool(n.call("is_patsy")):
				continue
			var n3d: Node3D = n as Node3D
			var n_eye: Vector3 = n3d.global_position + Vector3(0.0, 1.5, 0.0)
			var to_player: Vector3 = p_eye - n_eye
			var dist_sq: float = to_player.length_squared()
			if dist_sq > max_dist_sq:
				continue
			if dist_sq > 0.01:
				var forward: Vector3 = Vector3.ZERO
				if n3d.has_method("get_body_forward"):
					var fwd_v: Variant = n3d.call("get_body_forward")
					if fwd_v is Vector3:
						forward = fwd_v as Vector3
				if forward.length_squared() < 0.001:
					forward = -n3d.global_transform.basis.z
				forward.y = 0.0
				var horiz: Vector3 = Vector3(to_player.x, 0.0, to_player.z)
				if forward.length_squared() > 0.001 and horiz.length_squared() > 0.001:
					if forward.normalized().dot(horiz.normalized()) < cos_half_fov:
						if dist_sq > peripheral_dist_sq:
							continue
			if space_state != null:
				var exclude_rids: Array[RID] = []
				if p is CollisionObject3D:
					exclude_rids.append((p as CollisionObject3D).get_rid())
				if n is CollisionObject3D:
					exclude_rids.append((n as CollisionObject3D).get_rid())
				var q: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(n_eye, p_eye, los_world_mask, exclude_rids)
				var hit: Dictionary = space_state.intersect_ray(q)
				if not hit.is_empty():
					continue
			return true
	return false


func _dispatch_search_investigation(search_pos: Vector3, duration: float) -> void:
	_search_dispatched_for_break = true
	last_search_dispatch_count = 0
	if not is_inside_tree():
		return
	var max_dist_sq: float = search_notify_radius * search_notify_radius
	var seen: Dictionary = {}
	for grp: String in ["aegis", "faction_aegis", "ai_actor"]:
		for n: Node in get_tree().get_nodes_in_group(grp):
			if not (n is Node3D):
				continue
			var nid: int = n.get_instance_id()
			if seen.has(nid):
				continue
			seen[nid] = true
			if grp == "ai_actor":
				if not n.has_method("get_faction"):
					continue
				if StringName(str(n.call("get_faction"))) != &"aegis":
					continue
			if n.has_method("is_dead") and bool(n.call("is_dead")):
				continue
			var u3d: Node3D = n as Node3D
			if u3d.global_position.distance_squared_to(search_pos) > max_dist_sq:
				continue
			if u3d.has_method("set_search_investigation"):
				u3d.call("set_search_investigation", search_pos, duration)
				last_search_dispatch_count += 1


func _record_compromised_disguise(player_node: Node3D) -> void:
	var stealth_comp: DisguiseStealthComponent = _resolve_stealth_component(player_node)
	if stealth_comp != null:
		_compromised_disguise_id = stealth_comp.active_disguise_id
	elif BlacklightGameState.instance != null:
		_compromised_disguise_id = BlacklightGameState.instance.active_disguise_id


func _resolve_stealth_component(player_node: Node3D = null) -> DisguiseStealthComponent:
	if player_node != null and is_instance_valid(player_node):
		var direct: Node = player_node.get_node_or_null("DisguiseStealthComponent")
		if direct is DisguiseStealthComponent:
			return direct as DisguiseStealthComponent
	if is_inside_tree():
		for n: Node in get_tree().get_nodes_in_group("disguise_stealth_component"):
			if n is DisguiseStealthComponent:
				return n as DisguiseStealthComponent
	return null


func _sync_initial_district_floor() -> void:
	if DistrictManager.instance != null and DistrictManager.instance.current_district != null:
		set_ambient_alert_floor(DistrictManager.instance.current_district.ambient_alert_floor)


func _on_zone_entered(zone_id: StringName, _zone_type: StringName, _display_name: String) -> void:
	var resolved_floor: int = 0
	var cfg: DistrictConfig = null
	if DistrictManager.instance != null:
		cfg = DistrictManager.instance.get_district_by_id(zone_id)
		if cfg == null and DistrictManager.instance.current_district != null and DistrictManager.instance.current_district.zone_id == zone_id:
			cfg = DistrictManager.instance.current_district
	if cfg == null and zone_id != &"":
		var res_path: String = "res://resources/world/districts/%s.tres" % String(zone_id)
		if ResourceLoader.exists(res_path):
			cfg = ResourceLoader.load(res_path) as DistrictConfig
	if cfg != null:
		resolved_floor = cfg.ambient_alert_floor
	set_ambient_alert_floor(resolved_floor)


func _compute_level_from_heat(heat: float) -> int:
	if heat >= heat_level_5:
		return 5
	if heat >= heat_level_4:
		return 4
	if heat >= heat_level_3:
		return 3
	if heat >= heat_level_2:
		return 2
	if heat >= heat_level_1:
		return 1
	return 0


func _min_heat_for_level(level: int) -> float:
	match level:
		1:
			return heat_level_1
		2:
			return heat_level_2
		3:
			return heat_level_3
		4:
			return heat_level_4
		5:
			return heat_level_5
		_:
			return 0.0


func _get_strike_team_interval(level: int) -> float:
	if level >= 5:
		return strike_team_interval_l5
	if level == 4:
		return strike_team_interval_l4
	return strike_team_interval_l3


func _sync_to_game_state(force_emit: bool) -> void:
	if BlacklightGameState.instance != null:
		if force_emit or BlacklightGameState.instance.alert_level != alert_level:
			BlacklightGameState.instance.set_alert_level(alert_level, strike_team_eta, last_known_position)
		else:
			BlacklightGameState.instance.strike_team_eta = strike_team_eta
			BlacklightGameState.instance.last_known_pos = last_known_position
	elif force_emit and GameEventBus.instance != null:
		GameEventBus.instance.alert_level_changed.emit(alert_level, strike_team_eta, last_known_position)


func _resolve_player() -> Node3D:
	if _tracked_player != null and is_instance_valid(_tracked_player):
		return _tracked_player
	if not is_inside_tree():
		return null
	var players: Array[Node] = get_tree().get_nodes_in_group("player")
	for p: Node in players:
		if p is Node3D:
			_tracked_player = p as Node3D
			return _tracked_player
	var root: Node = get_tree().current_scene
	if root != null:
		var found: Node = root.get_node_or_null("Player")
		if found is Node3D:
			_tracked_player = found as Node3D
			return _tracked_player
	return null


func _on_entity_consumed(
	consumer: Node,
	_victim_archetype: StringName,
	disguise_id: StringName,
	_heal_amount: float,
	was_stealth: bool,
	_web_node_id: StringName
) -> void:
	var pos: Vector3 = (consumer as Node3D).global_position if consumer is Node3D else last_known_position
	if not was_stealth:
		add_heat(heat_overt_consume, pos, 2)
	elif disguise_id != &"" and alert_level >= 1:
		notify_unseen_disguise_swap(disguise_id)


func _on_entity_killed(
	entity: Node,
	killer: Node,
	archetype_id: StringName,
	_ep_reward: int,
	world_pos: Vector3
) -> void:
	var player_node: Node3D = _resolve_player()
	if player_node != null and killer != null and killer != player_node:
		return
	var arch_str: String = String(archetype_id).to_lower()
	var is_aegis: bool = arch_str.contains("aegis") or (entity != null and (entity.is_in_group("aegis") or entity.is_in_group("faction_aegis")))
	if is_aegis:
		add_heat(heat_aegis_kill, world_pos, 2)
	elif arch_str.contains("civilian") and check_player_witnessed(player_node):
		add_heat(heat_civilian_kill_witnessed, world_pos, 1)


func _on_vehicle_hijacked(_driver: Node, vehicle: Node3D, _vehicle_type: StringName) -> void:
	var pos: Vector3 = vehicle.global_position if vehicle != null else last_known_position
	add_heat(heat_vehicle_hijack, pos, 3)


func _on_vehicle_destroyed(_vehicle: Node3D, world_pos: Vector3) -> void:
	add_heat(heat_vehicle_destroyed, world_pos, 3)


func _on_devastator_triggered(_devastator_id: StringName, world_pos: Vector3, _radius: float) -> void:
	add_heat(heat_devastator, world_pos, 3)


func _on_landmark_destroyed(_landmark_id: StringName, landmark_type: StringName, world_pos: Vector3) -> void:
	if landmark_type == &"military_base":
		add_heat(heat_military_base_destroyed, world_pos, 4)
	elif landmark_type == &"viral_detector" and check_player_witnessed():
		add_heat(heat_cover_blown, world_pos, 2)


func _on_player_died() -> void:
	_drop_to_ambient_floor()
