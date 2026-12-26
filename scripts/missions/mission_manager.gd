class_name MissionManager
extends Node

## Manages the 5-mission story campaign (M01 Outbreak Awakening -> M05 Apex Showdown).
## - Enforces strict killer filtering (player or player-piloted vehicle ONLY; ignores AI-vs-AI skirmish kills).
## - Maintains a collider-free 3D ObjectiveBeacon3D tracking the active objective marker.
## - Emits concise IP-clean radio briefing updates via EventBus.mission_objective_updated.
## - Stages road-safe live encounters for M01-M05 (skipped during capture freeze), culminating in
##   the M05 ApexStrainBoss 3-phase encounter (Phase 1 >60% -> Phase 2 <=60% -> Phase 3 <=25%).

signal campaign_completed()
signal boss_phase_changed(boss: Node, new_phase: int)

static var instance: MissionManager

const STORY_MISSION_PATHS: PackedStringArray = [
	"res://resources/missions/m01_outbreak_awakening.tres",
	"res://resources/missions/m02_aegis_infiltration.tres",
	"res://resources/missions/m03_hive_assault.tres",
	"res://resources/missions/m04_strike_team_hunt.tres",
	"res://resources/missions/m05_apex_showdown.tres",
]

const WALKER_SCENE_PATH: String = "res://scenes/entities/walker_civilian.tscn"
const HUNTER_SCENE_PATH: String = "res://scenes/entities/hunter_brawler.tscn"
const TROOPER_SCENE_PATH: String = "res://scenes/entities/aegis_trooper.tscn"
const COMMANDER_SCENE_PATH: String = "res://scenes/entities/aegis_commander.tscn"
const TANK_SCENE_PATH: String = "res://scenes/vehicles/aegis_tank.tscn"
const APC_SCENE_PATH: String = "res://scenes/vehicles/aegis_apc.tscn"
const HELI_SCENE_PATH: String = "res://scenes/vehicles/aegis_heli.tscn"

const BOSS_SCALE: float = 1.32
const BOSS_MAX_HP: float = 1200.0
const BOSS_PHASE_2_THRESHOLD: float = 0.60
const BOSS_PHASE_3_THRESHOLD: float = 0.25


class ApexStrainBossController extends Node:
	## 3-Phase Boss state machine attached to the M05 ApexStrainBoss AiActor.
	## Phase 1 (>60% HP): Aggressive hunter pursuit & pounces.
	## Phase 2 (<=60% HP): Roar + radial shockwave slam + summons 2 hunter/walker reinforcements.
	## Phase 3 (<=25% HP): Enraged radial groundspike burst + heightened attack cadence + consume-vulnerable.

	var boss_actor: AiActor = null
	var owner_manager: MissionManager = null
	var boss_phase: int = 1
	var phase_history: Array[int] = [1]
	var summoned_reinforcements: Array[Node3D] = []
	var shockwave_count: int = 0
	var groundspike_count: int = 0

	var _base_run_speed: float = 11.5
	var _base_attack_cooldown: float = 0.9
	var _base_leap_range: float = 12.0
	var _base_attack_damage: float = 28.0
	var _phase3_burst_timer: float = 0.0
	var _temp_vfx_nodes: Array[Dictionary] = []


	func configure(actor: AiActor, manager: MissionManager) -> void:
		boss_actor = actor
		owner_manager = manager
		boss_phase = 1
		phase_history = [1]
		if boss_actor != null and boss_actor.stats != null:
			_base_run_speed = boss_actor.stats.run_speed
			_base_attack_cooldown = boss_actor.stats.attack_cooldown
			_base_leap_range = maxf(boss_actor.stats.leap_range, 10.0)
			_base_attack_damage = boss_actor.stats.attack_damage
			boss_actor.set_meta(&"boss_phase", 1)
			boss_actor.set_meta(&"is_apex_boss", true)
			# Phase 1 aggressive pursuit & pounce tuning
			boss_actor.stats.run_speed = _base_run_speed * 1.08
			boss_actor.stats.leap_range = _base_leap_range * 1.15


	func _ready() -> void:
		if GameEventBus.instance != null:
			if not GameEventBus.instance.damage_dealt.is_connected(_on_damage_dealt):
				GameEventBus.instance.damage_dealt.connect(_on_damage_dealt)


	func _exit_tree() -> void:
		if GameEventBus.instance != null:
			if GameEventBus.instance.damage_dealt.is_connected(_on_damage_dealt):
				GameEventBus.instance.damage_dealt.disconnect(_on_damage_dealt)
		for entry: Dictionary in _temp_vfx_nodes:
			var n: Node = entry.get("node", null) as Node
			if n != null and is_instance_valid(n):
				n.queue_free()
		_temp_vfx_nodes.clear()


	func _physics_process(delta: float) -> void:
		var dt: float = minf(maxf(delta, 0.0), 0.05)
		_tick_temp_vfx(dt)

		if boss_actor == null or not is_instance_valid(boss_actor) or boss_actor.is_dead():
			return

		evaluate_phase()

		if boss_phase == 3:
			_phase3_burst_timer -= dt
			if _phase3_burst_timer <= 0.0:
				_phase3_burst_timer = 7.5
				_execute_radial_groundspike_burst()


	func _on_damage_dealt(target: Node, _damage_info: Dictionary) -> void:
		if target == boss_actor:
			evaluate_phase()


	func evaluate_phase() -> int:
		if boss_actor == null or not is_instance_valid(boss_actor):
			return boss_phase
		var ratio: float = boss_actor.get_health_ratio()
		if boss_phase < 2 and ratio <= BOSS_PHASE_2_THRESHOLD:
			_enter_phase_2()
		if boss_phase < 3 and ratio <= BOSS_PHASE_3_THRESHOLD:
			_enter_phase_3()
		return boss_phase


	func _enter_phase_2() -> void:
		boss_phase = 2
		phase_history.append(2)
		if boss_actor != null and is_instance_valid(boss_actor):
			boss_actor.set_meta(&"boss_phase", 2)
			boss_actor.has_roared = true
			boss_actor.play_animation(PackedStringArray(["Roar", "Attack_Heavy", "Idle"]), 1.15, 0.08)
			if boss_actor.stats != null:
				boss_actor.stats.run_speed = _base_run_speed * 1.14
				boss_actor.stats.attack_cooldown = maxf(_base_attack_cooldown * 0.85, 0.45)

		_execute_radial_shockwave_slam()
		_summon_phase_2_reinforcements()

		if owner_manager != null and is_instance_valid(owner_manager):
			owner_manager.notify_boss_phase_transition(boss_actor, 2)


	func _enter_phase_3() -> void:
		boss_phase = 3
		phase_history.append(3)
		_phase3_burst_timer = 7.5
		if boss_actor != null and is_instance_valid(boss_actor):
			boss_actor.set_meta(&"boss_phase", 3)
			boss_actor.set_consume_vulnerable(true)
			boss_actor.play_animation(PackedStringArray(["Roar", "Attack_Heavy", "Idle"]), 1.28, 0.08)
			if boss_actor.stats != null:
				boss_actor.stats.run_speed = _base_run_speed * 1.25
				boss_actor.stats.attack_cooldown = maxf(_base_attack_cooldown * 0.62, 0.35)
				boss_actor.stats.leap_range = _base_leap_range * 1.35
				boss_actor.stats.attack_damage = maxf(_base_attack_damage * 1.25, 32.0)

		_execute_radial_groundspike_burst()

		if owner_manager != null and is_instance_valid(owner_manager):
			owner_manager.notify_boss_phase_transition(boss_actor, 3)


	func _execute_radial_shockwave_slam() -> void:
		shockwave_count += 1
		if boss_actor == null or not is_instance_valid(boss_actor):
			return
		var origin: Vector3 = boss_actor.global_position
		_apply_boss_aoe(origin, 10.5, 28.0, 14.0, &"blunt")
		_spawn_radial_pulse_vfx(origin, 10.0, Color(0.88, 0.24, 0.14, 0.55), 0.75)
		if GameEventBus.instance != null:
			GameEventBus.instance.camera_shake_requested.emit(0.48)
			GameEventBus.instance.sfx_requested.emit(&"heavy_land", origin, 1.0)


	func _execute_radial_groundspike_burst() -> void:
		groundspike_count += 1
		if boss_actor == null or not is_instance_valid(boss_actor):
			return
		var origin: Vector3 = boss_actor.global_position
		_apply_boss_aoe(origin, 13.0, 40.0, 17.5, &"pierce")
		_spawn_groundspike_burst_vfx(origin, 12.0, 1.15)
		if GameEventBus.instance != null:
			GameEventBus.instance.camera_shake_requested.emit(0.65)
			GameEventBus.instance.sfx_requested.emit(&"heavy_land", origin, 1.0)


	func _apply_boss_aoe(origin: Vector3, radius: float, base_dmg: float, knockback: float, dmg_type: StringName) -> void:
		var tree: SceneTree = get_tree()
		if tree == null or boss_actor == null:
			return
		var targets: Array[Node] = []
		for n: Node in tree.get_nodes_in_group(&"player"):
			if n != null and is_instance_valid(n) and not (n in targets):
				targets.append(n)
		for n: Node in tree.get_nodes_in_group(&"damageable"):
			if n != null and is_instance_valid(n) and n != boss_actor and not (n in targets):
				targets.append(n)

		for node: Node in targets:
			if not (node is Node3D) or not node.has_method("apply_damage"):
				continue
			if node.has_method("get_faction"):
				var fac: StringName = StringName(str(node.call("get_faction")))
				if fac == &"infected":
					continue
			var n3d: Node3D = node as Node3D
			var delta_v: Vector3 = n3d.global_position - origin
			var dist: float = delta_v.length()
			if dist > radius:
				continue
			var falloff: float = clampf(1.0 - (dist / maxf(radius, 0.1)) * 0.65, 0.35, 1.0)
			var dir: Vector3 = delta_v.normalized() if dist > 0.05 else Vector3.FORWARD
			var kb: Vector3 = (dir + Vector3.UP * 0.45).normalized() * knockback * falloff
			var info: DamageInfo = DamageInfo.create(
				base_dmg * falloff,
				boss_actor,
				&"infected",
				n3d.global_position + Vector3(0.0, 1.0, 0.0),
				kb,
				dmg_type,
				0.35,
				0.04
			)
			node.call("apply_damage", info)


	func _summon_phase_2_reinforcements() -> void:
		if owner_manager == null or not is_instance_valid(owner_manager):
			return
		if boss_actor == null or not is_instance_valid(boss_actor):
			return
		var origin: Vector3 = boss_actor.global_position
		var specs: Array[Dictionary] = [
			{"path": HUNTER_SCENE_PATH, "offset": Vector3(-5.5, 0.0, 4.5)},
			{"path": WALKER_SCENE_PATH, "offset": Vector3(5.5, 0.0, 4.5)},
		]
		for spec: Dictionary in specs:
			var sp_path: String = str(spec["path"])
			var sp_off: Vector3 = spec["offset"] as Vector3
			var spawned: Node3D = owner_manager._spawn_staged_scene(sp_path, origin, sp_off)
			if spawned != null:
				summoned_reinforcements.append(spawned)


	func _spawn_radial_pulse_vfx(origin: Vector3, radius: float, col: Color, duration: float) -> void:
		if owner_manager == null or owner_manager._encounter_root == null:
			return
		var ring := MeshInstance3D.new()
		ring.name = "BossShockwaveRing"
		var torus := TorusMesh.new()
		torus.inner_radius = 0.85
		torus.outer_radius = 1.0
		ring.mesh = torus
		var mat := StandardMaterial3D.new()
		mat.albedo_color = col
		mat.emission_enabled = true
		mat.emission = Color(col.r, col.g, col.b, 1.0)
		mat.emission_energy_multiplier = 0.55
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		ring.material_override = mat
		ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		owner_manager._encounter_root.add_child(ring)
		ring.global_position = Vector3(origin.x, origin.y + 0.12, origin.z)
		_temp_vfx_nodes.append({
			"node": ring,
			"age": 0.0,
			"duration": duration,
			"max_radius": radius,
			"kind": "ring",
		})


	func _spawn_groundspike_burst_vfx(origin: Vector3, radius: float, duration: float) -> void:
		if owner_manager == null or owner_manager._encounter_root == null:
			return
		var holder := Node3D.new()
		holder.name = "BossGroundspikeBurst"
		owner_manager._encounter_root.add_child(holder)
		holder.global_position = origin

		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.14, 0.05, 0.06, 0.94)
		mat.emission_enabled = true
		mat.emission = Color(0.55, 0.08, 0.08, 1.0)
		mat.emission_energy_multiplier = 0.35
		mat.roughness = 0.24
		mat.metallic = 0.20

		var spike_mesh := CylinderMesh.new()
		spike_mesh.top_radius = 0.04
		spike_mesh.bottom_radius = 0.32
		spike_mesh.height = 3.2
		spike_mesh.radial_segments = 6

		for i: int in range(8):
			var angle: float = TAU * float(i) / 8.0
			var dist: float = radius * (0.45 if i % 2 == 0 else 0.78)
			var spike := MeshInstance3D.new()
			spike.mesh = spike_mesh
			spike.material_override = mat
			spike.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
			spike.position = Vector3(cos(angle) * dist, 1.2, sin(angle) * dist)
			spike.rotation = Vector3(sin(angle) * 0.28, -angle, -cos(angle) * 0.28)
			holder.add_child(spike)

		_temp_vfx_nodes.append({
			"node": holder,
			"age": 0.0,
			"duration": duration,
			"max_radius": radius,
			"kind": "spikes",
		})


	func _tick_temp_vfx(dt: float) -> void:
		var idx: int = _temp_vfx_nodes.size() - 1
		while idx >= 0:
			var entry: Dictionary = _temp_vfx_nodes[idx]
			var node: Node3D = entry.get("node", null) as Node3D
			var age: float = float(entry.get("age", 0.0)) + dt
			var dur: float = maxf(float(entry.get("duration", 0.5)), 0.1)
			entry["age"] = age
			if node == null or not is_instance_valid(node) or age >= dur:
				if node != null and is_instance_valid(node):
					node.queue_free()
				_temp_vfx_nodes.remove_at(idx)
			else:
				var t: float = clampf(age / dur, 0.0, 1.0)
				var kind: String = str(entry.get("kind", "ring"))
				if kind == "ring":
					var max_r: float = float(entry.get("max_radius", 8.0))
					var s: float = lerpf(1.0, max_r, t)
					node.scale = Vector3(s, 1.0, s)
				elif kind == "spikes":
					var sy: float = sin(t * PI)
					node.scale = Vector3(1.0, maxf(sy, 0.05), 1.0)
			idx -= 1


@export var auto_start_first_mission: bool = false
@export var auto_chain_next_mission: bool = true
@export var stage_encounters_enabled: bool = true

var story_missions: Array[MissionDefinition] = []
var active_mission: MissionDefinition = null
var current_objective_index: int = 0
var current_objective_count: int = 0
var is_campaign_finished: bool = false
var last_radio_briefing: String = ""

var _missions_by_id: Dictionary = {}
var _elapsed_time: float = 0.0
var _saw_alert_during_mission: bool = false
var _player_piloted_vehicle: Node3D = null
var _objective_beacon: Node3D = null
var _beacon_ring: MeshInstance3D = null
var _beacon_anim_time: float = 0.0
var _encounter_root: Node3D = null
var _staged_actors: Array[Node] = []
var _active_boss: AiActor = null
var _active_boss_controller: ApexStrainBossController = null


func _enter_tree() -> void:
	instance = self
	add_to_group(&"mission_manager")


func _exit_tree() -> void:
	if instance == self:
		instance = null
	_disconnect_events()
	_cleanup_staged_encounters()


func _ready() -> void:
	_load_story_missions()
	_ensure_objective_beacon()
	_ensure_encounter_root()
	_connect_events()
	_sync_from_game_state()
	if auto_start_first_mission and active_mission == null and not is_campaign_finished:
		start_next_story_mission()
	_update_objective_beacon()


func _load_story_missions() -> void:
	story_missions.clear()
	_missions_by_id.clear()
	for path: String in STORY_MISSION_PATHS:
		if not ResourceLoader.exists(path):
			continue
		var res: Resource = ResourceLoader.load(path)
		var def: MissionDefinition = res as MissionDefinition
		if def != null and def.mission_id != &"":
			story_missions.append(def)
			_missions_by_id[def.mission_id] = def
	story_missions.sort_custom(func(a: MissionDefinition, b: MissionDefinition) -> bool:
		return a.order_index < b.order_index
	)


func _ensure_encounter_root() -> void:
	if _encounter_root != null and is_instance_valid(_encounter_root):
		return
	_encounter_root = get_node_or_null("MissionEncounters") as Node3D
	if _encounter_root == null:
		_encounter_root = Node3D.new()
		_encounter_root.name = "MissionEncounters"
		add_child(_encounter_root)


func _ensure_objective_beacon() -> void:
	if _objective_beacon != null and is_instance_valid(_objective_beacon):
		return
	_objective_beacon = get_node_or_null("ObjectiveBeacon3D") as Node3D
	if _objective_beacon != null:
		return

	_objective_beacon = Node3D.new()
	_objective_beacon.name = "ObjectiveBeacon3D"
	_objective_beacon.visible = false
	add_child(_objective_beacon)

	# Outer translucent crimson-gold tactical pillar (strictly zero colliders, subtle daylight value)
	var outer_mat := StandardMaterial3D.new()
	outer_mat.albedo_color = Color(0.88, 0.24, 0.14, 0.14)
	outer_mat.emission_enabled = true
	outer_mat.emission = Color(0.92, 0.34, 0.16, 1.0)
	outer_mat.emission_energy_multiplier = 0.35
	outer_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	outer_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	outer_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	var outer_beam := MeshInstance3D.new()
	outer_beam.name = "OuterBeam"
	var outer_cyl := CylinderMesh.new()
	outer_cyl.top_radius = 0.22
	outer_cyl.bottom_radius = 0.48
	outer_cyl.height = 38.0
	outer_cyl.radial_segments = 16
	outer_beam.mesh = outer_cyl
	outer_beam.position = Vector3(0.0, 19.0, 0.0)
	outer_beam.material_override = outer_mat
	outer_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_objective_beacon.add_child(outer_beam)

	# Inner warm-gold filament
	var inner_mat := StandardMaterial3D.new()
	inner_mat.albedo_color = Color(0.96, 0.74, 0.26, 0.24)
	inner_mat.emission_enabled = true
	inner_mat.emission = Color(0.98, 0.76, 0.28, 1.0)
	inner_mat.emission_energy_multiplier = 0.45
	inner_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	inner_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	inner_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	var inner_beam := MeshInstance3D.new()
	inner_beam.name = "InnerFilament"
	var inner_cyl := CylinderMesh.new()
	inner_cyl.top_radius = 0.06
	inner_cyl.bottom_radius = 0.12
	inner_cyl.height = 38.0
	inner_cyl.radial_segments = 12
	inner_beam.mesh = inner_cyl
	inner_beam.position = Vector3(0.0, 19.0, 0.0)
	inner_beam.material_override = inner_mat
	inner_beam.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_objective_beacon.add_child(inner_beam)

	# Ground tactical halo ring
	var ring_mat := StandardMaterial3D.new()
	ring_mat.albedo_color = Color(0.95, 0.64, 0.18, 0.50)
	ring_mat.emission_enabled = true
	ring_mat.emission = Color(0.96, 0.52, 0.18, 1.0)
	ring_mat.emission_energy_multiplier = 0.48
	ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED

	_beacon_ring = MeshInstance3D.new()
	_beacon_ring.name = "GroundHalo"
	var torus := TorusMesh.new()
	torus.inner_radius = 1.55
	torus.outer_radius = 1.85
	torus.rings = 24
	torus.ring_segments = 12
	_beacon_ring.mesh = torus
	_beacon_ring.position = Vector3(0.0, 0.10, 0.0)
	_beacon_ring.material_override = ring_mat
	_beacon_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_objective_beacon.add_child(_beacon_ring)


func _sync_from_game_state() -> void:
	if BlacklightGameState.instance == null:
		return
	var gs: BlacklightGameState = BlacklightGameState.instance
	is_campaign_finished = _check_all_story_completed()
	if gs.active_mission_id != &"" and _missions_by_id.has(gs.active_mission_id):
		if not (gs.active_mission_id in gs.completed_missions):
			start_mission(gs.active_mission_id)


func _connect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if not bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		bus.player_telemetry_updated.connect(_on_player_telemetry_updated)
	if not bus.power_changed.is_connected(_on_power_changed):
		bus.power_changed.connect(_on_power_changed)
	if not bus.entity_killed.is_connected(_on_entity_killed):
		bus.entity_killed.connect(_on_entity_killed)
	if not bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.connect(_on_entity_consumed)
	if not bus.disguise_changed.is_connected(_on_disguise_changed):
		bus.disguise_changed.connect(_on_disguise_changed)
	if not bus.zone_entered.is_connected(_on_zone_entered):
		bus.zone_entered.connect(_on_zone_entered)
	if not bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.connect(_on_landmark_destroyed)
	if not bus.alert_level_changed.is_connected(_on_alert_level_changed):
		bus.alert_level_changed.connect(_on_alert_level_changed)
	if not bus.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		bus.vehicle_hijacked.connect(_on_vehicle_hijacked)
	if not bus.vehicle_exited.is_connected(_on_vehicle_exited):
		bus.vehicle_exited.connect(_on_vehicle_exited)
	if not bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.connect(_on_vehicle_destroyed)
	if not bus.player_died.is_connected(_on_player_died):
		bus.player_died.connect(_on_player_died)


func _disconnect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		bus.player_telemetry_updated.disconnect(_on_player_telemetry_updated)
	if bus.power_changed.is_connected(_on_power_changed):
		bus.power_changed.disconnect(_on_power_changed)
	if bus.entity_killed.is_connected(_on_entity_killed):
		bus.entity_killed.disconnect(_on_entity_killed)
	if bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.disconnect(_on_entity_consumed)
	if bus.disguise_changed.is_connected(_on_disguise_changed):
		bus.disguise_changed.disconnect(_on_disguise_changed)
	if bus.zone_entered.is_connected(_on_zone_entered):
		bus.zone_entered.disconnect(_on_zone_entered)
	if bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.disconnect(_on_landmark_destroyed)
	if bus.alert_level_changed.is_connected(_on_alert_level_changed):
		bus.alert_level_changed.disconnect(_on_alert_level_changed)
	if bus.vehicle_hijacked.is_connected(_on_vehicle_hijacked):
		bus.vehicle_hijacked.disconnect(_on_vehicle_hijacked)
	if bus.vehicle_exited.is_connected(_on_vehicle_exited):
		bus.vehicle_exited.disconnect(_on_vehicle_exited)
	if bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.disconnect(_on_vehicle_destroyed)
	if bus.player_died.is_connected(_on_player_died):
		bus.player_died.disconnect(_on_player_died)


func _process(delta: float) -> void:
	var dt: float = minf(maxf(delta, 0.0), 0.05)
	if _objective_beacon != null and is_instance_valid(_objective_beacon):
		if _is_capture_frozen() or active_mission == null:
			_objective_beacon.visible = false
		elif _objective_beacon.visible:
			_beacon_anim_time += dt
			if _beacon_ring != null and is_instance_valid(_beacon_ring):
				var pulse: float = 1.0 + sin(_beacon_anim_time * 2.6) * 0.08
				_beacon_ring.scale = Vector3(pulse, 1.0, pulse)
			if _active_boss != null and is_instance_valid(_active_boss) and not _active_boss.is_dead():
				_objective_beacon.global_position = _active_boss.global_position

	if active_mission == null:
		return
	if active_mission.time_limit_sec > 0.0:
		_elapsed_time += delta
		if _elapsed_time >= active_mission.time_limit_sec:
			fail_active_mission("Time limit expired.")


func get_story_missions() -> Array[MissionDefinition]:
	return story_missions


func get_mission_by_id(mission_id: StringName) -> MissionDefinition:
	if _missions_by_id.has(mission_id):
		return _missions_by_id[mission_id] as MissionDefinition
	return null


func get_objective_beacon() -> Node3D:
	return _objective_beacon if (_objective_beacon != null and is_instance_valid(_objective_beacon)) else null


func get_active_boss() -> AiActor:
	return _active_boss if (_active_boss != null and is_instance_valid(_active_boss)) else null


func get_active_boss_controller() -> ApexStrainBossController:
	return _active_boss_controller if (_active_boss_controller != null and is_instance_valid(_active_boss_controller)) else null


func get_boss_phase() -> int:
	if _active_boss_controller != null and is_instance_valid(_active_boss_controller):
		return _active_boss_controller.boss_phase
	return 0


func start_next_story_mission() -> bool:
	for def: MissionDefinition in story_missions:
		if BlacklightGameState.instance == null or not (def.mission_id in BlacklightGameState.instance.completed_missions):
			return start_mission(def.mission_id)
	is_campaign_finished = true
	return false


func start_mission(mission_id: StringName) -> bool:
	var def: MissionDefinition = get_mission_by_id(mission_id)
	if def == null:
		return false
	_cleanup_staged_encounters()
	active_mission = def
	current_objective_index = 0
	current_objective_count = 0
	_elapsed_time = 0.0
	_saw_alert_during_mission = false

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.active_mission_id = def.mission_id

	if GameEventBus.instance != null:
		GameEventBus.instance.mission_started.emit(def.mission_id, def.title)

	_stage_mission_encounter(def.mission_id)
	_emit_current_objective_update(true)
	return true


func restart_active_mission() -> bool:
	if active_mission == null:
		return false
	return start_mission(active_mission.mission_id)


func fail_active_mission(reason: String) -> void:
	if active_mission == null:
		return
	var failed_id: StringName = active_mission.mission_id
	active_mission = null
	current_objective_index = 0
	current_objective_count = 0
	_cleanup_staged_encounters()
	_update_objective_beacon()
	if BlacklightGameState.instance != null and BlacklightGameState.instance.active_mission_id == failed_id:
		BlacklightGameState.instance.active_mission_id = &""
	if GameEventBus.instance != null:
		GameEventBus.instance.mission_failed.emit(failed_id, reason)


func get_active_mission() -> MissionDefinition:
	return active_mission


func get_current_objective() -> Dictionary:
	if active_mission == null:
		return {}
	if current_objective_index < 0 or current_objective_index >= active_mission.objectives.size():
		return {}
	return active_mission.objectives[current_objective_index]


func is_campaign_complete() -> bool:
	return is_campaign_finished or _check_all_story_completed()


func _check_all_story_completed() -> bool:
	if story_missions.is_empty() or BlacklightGameState.instance == null:
		return false
	for def: MissionDefinition in story_missions:
		if not (def.mission_id in BlacklightGameState.instance.completed_missions):
			return false
	return true


func _advance_objective(delta_count: int = 1) -> void:
	if active_mission == null:
		return
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var required: int = maxi(int(obj.get("required_count", 1)), 1)
	current_objective_count = mini(current_objective_count + maxi(delta_count, 1), required)
	_emit_current_objective_update(false)

	if current_objective_count >= required:
		current_objective_index += 1
		current_objective_count = 0
		if current_objective_index >= active_mission.objectives.size():
			_complete_active_mission()
		else:
			_emit_current_objective_update(true)


func _emit_current_objective_update(include_radio_callout: bool = false) -> void:
	if active_mission == null:
		_update_objective_beacon()
		return
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		_update_objective_beacon()
		return
	var required: int = maxi(int(obj.get("required_count", 1)), 1)
	var label: String = str(obj.get("label", active_mission.title))
	if required > 1:
		label = "%s (%d/%d)" % [label, current_objective_count, required]
	if include_radio_callout:
		var radio_line: String = _get_radio_briefing_for_step(active_mission.mission_id, current_objective_index)
		if not radio_line.is_empty():
			last_radio_briefing = radio_line
			label = "[RADIO] %s — %s" % [radio_line, label]
	var progress: float = clampf(float(current_objective_count) / float(required), 0.0, 1.0)
	var marker_pos: Vector3 = _get_active_marker_position()
	_update_objective_beacon(marker_pos)
	if GameEventBus.instance != null:
		GameEventBus.instance.mission_objective_updated.emit(active_mission.mission_id, label, progress, marker_pos)


func _get_active_marker_position() -> Vector3:
	if active_mission == null:
		return Vector3.ZERO
	if _active_boss != null and is_instance_valid(_active_boss) and not _active_boss.is_dead():
		return _active_boss.global_position
	var obj: Dictionary = get_current_objective()
	var marker_v: Variant = obj.get("target_pos", active_mission.start_marker_pos)
	return marker_v as Vector3 if marker_v is Vector3 else active_mission.start_marker_pos


func _update_objective_beacon(marker_pos: Vector3 = Vector3.ZERO) -> void:
	_ensure_objective_beacon()
	if _objective_beacon == null or not is_instance_valid(_objective_beacon):
		return
	if active_mission == null or _is_capture_frozen():
		_objective_beacon.visible = false
		return
	var resolved_pos: Vector3 = marker_pos if marker_pos != Vector3.ZERO else _get_active_marker_position()
	if resolved_pos == Vector3.ZERO:
		_objective_beacon.visible = false
		return
	_objective_beacon.global_position = resolved_pos
	_objective_beacon.visible = true


func _get_radio_briefing_for_step(mission_id: StringName, step_idx: int) -> String:
	match mission_id:
		&"m01_outbreak_awakening":
			match step_idx:
				0: return "Quarantine grid failing. Take high ground to assess outbreak spread."
				1: return "Biomass cellular shift stable. Manifest Claws and engage hostiles."
				2: return "Infected vanguard detected on the avenue. Clear all hostiles."
				3: return "Cellular integrity low. Consume a target to stabilize biomass."
		&"m02_aegis_infiltration":
			match step_idx:
				0: return "Aegis perimeter sealed. Acquire a trooper uniform to bypass patrols."
				1: return "Viral detectors online at the Midtown outpost. Bypass or destroy the gate."
				2: return "Outpost commander sighted. Consume HVT to extract Memory Web intel."
		&"m03_hive_assault":
			match step_idx:
				0: return "Pathogen readings spiking north. Push into the Red Zone core."
				1: return "Predator Hunter pack emerging from the hive. Neutralize guardians."
				2: return "Hive core exposed. Shatter the biomass spire to drop zone infection."
		&"m04_strike_team_hunt":
			match step_idx:
				0: return "Aegis Command authorizing Strike Team deployment. Draw full alert."
				1: return "Heavy armor rolling onto the avenue. Hijack a military vehicle."
				2: return "Turn their heavy ordnance against the pursuit convoy."
				3: return "Convoy crippled. Break line of sight and vanish into the city."
		&"m05_apex_showdown":
			match step_idx:
				0: return "CRITICAL ALERT: Apex Strain predator active in Red Zone plaza. Engage!"
				1: return "Aegis gunship moving in to sterilize the sector. Bring it down."
				2: return "Final command HVT exposed. Consume target to uncover Project origins."
	return ""


func notify_boss_phase_transition(boss: AiActor, new_phase: int) -> void:
	boss_phase_changed.emit(boss, new_phase)
	if active_mission == null or active_mission.mission_id != &"m05_apex_showdown":
		return
	var msg: String = ""
	var progress: float = 0.35
	if new_phase == 2:
		msg = "[RADIO] APEX STRAIN PHASE 2: SHOCKWAVE SLAM — REINFORCEMENTS INBOUND"
		progress = 0.45
	elif new_phase == 3:
		msg = "[RADIO] APEX STRAIN PHASE 3: ENRAGED GROUNDSPIKE BURST — TERMINATE OR CONSUME"
		progress = 0.80
	if not msg.is_empty():
		last_radio_briefing = msg
		var pos: Vector3 = boss.global_position if (boss != null and is_instance_valid(boss)) else _get_active_marker_position()
		_update_objective_beacon(pos)
		if GameEventBus.instance != null:
			GameEventBus.instance.mission_objective_updated.emit(active_mission.mission_id, msg, progress, pos)


func _complete_active_mission() -> void:
	if active_mission == null:
		return
	var finished: MissionDefinition = active_mission
	active_mission = null
	current_objective_index = 0
	current_objective_count = 0
	_cleanup_staged_encounters()
	_update_objective_beacon()

	if BlacklightGameState.instance != null:
		if finished.unlocks_power_id != &"":
			BlacklightGameState.instance.unlock_power(finished.unlocks_power_id)
		BlacklightGameState.instance.complete_mission(finished.mission_id, finished.ep_reward)
	elif GameEventBus.instance != null:
		GameEventBus.instance.mission_completed.emit(finished.mission_id, finished.ep_reward)

	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.emit(&"mission_complete", Vector3.ZERO, 1.0)

	if finished.next_mission_id == &"" or _check_all_story_completed():
		is_campaign_finished = true
		campaign_completed.emit()
	elif auto_chain_next_mission and _missions_by_id.has(finished.next_mission_id):
		start_mission(finished.next_mission_id)


# --- Staged Live Encounters & M05 Apex Strain 3-Phase Boss ---

func _stage_mission_encounter(mission_id: StringName) -> void:
	if not stage_encounters_enabled or _is_capture_frozen():
		return
	_ensure_encounter_root()
	match mission_id:
		&"m01_outbreak_awakening":
			var offsets: Array[Vector3] = [
				Vector3(-4.5, 0.0, -2.0),
				Vector3(0.0, 0.0, 0.0),
				Vector3(4.5, 0.0, -2.0),
				Vector3(2.0, 0.0, 3.0),
			]
			for off: Vector3 in offsets:
				_spawn_staged_scene(WALKER_SCENE_PATH, Vector3(0.0, 0.05, -24.0), off)
		&"m02_aegis_infiltration":
			_spawn_staged_scene(TROOPER_SCENE_PATH, Vector3(8.0, 0.05, -18.0), Vector3(-2.5, 0.0, 0.0))
			_spawn_staged_scene(TROOPER_SCENE_PATH, Vector3(8.0, 0.05, -18.0), Vector3(2.5, 0.0, 2.0))
			var cmdr: Node3D = _spawn_staged_scene(COMMANDER_SCENE_PATH, Vector3(8.5, 0.05, -36.0), Vector3.ZERO)
			if cmdr != null and "web_node_id" in cmdr:
				cmdr.set("web_node_id", &"mem_04_aegis_checkpoint_capt")
		&"m03_hive_assault":
			_spawn_staged_scene(HUNTER_SCENE_PATH, Vector3(0.0, 0.05, -100.0), Vector3(-5.0, 0.0, 2.0))
			_spawn_staged_scene(HUNTER_SCENE_PATH, Vector3(0.0, 0.05, -100.0), Vector3(5.0, 0.0, -2.0))
		&"m04_strike_team_hunt":
			_spawn_staged_scene(TANK_SCENE_PATH, Vector3(-5.0, 0.05, -22.0), Vector3.ZERO)
			_spawn_staged_scene(APC_SCENE_PATH, Vector3(5.5, 0.05, -42.0), Vector3.ZERO)
			_spawn_staged_scene(APC_SCENE_PATH, Vector3(-5.5, 0.05, -50.0), Vector3.ZERO)
		&"m05_apex_showdown":
			spawn_m05_apex_boss(Vector3(0.0, 0.05, -96.0))
			_spawn_staged_scene(HELI_SCENE_PATH, Vector3(0.0, 30.0, -96.0), Vector3(8.0, 0.0, 0.0), true)


func spawn_m05_apex_boss(spawn_pos: Vector3 = Vector3(0.0, 0.05, -96.0)) -> AiActor:
	_ensure_encounter_root()
	if _active_boss != null and is_instance_valid(_active_boss):
		_active_boss.queue_free()
		_active_boss = null
		_active_boss_controller = null

	if not ResourceLoader.exists(HUNTER_SCENE_PATH):
		return null
	var packed: PackedScene = ResourceLoader.load(HUNTER_SCENE_PATH) as PackedScene
	if packed == null:
		return null

	var inst: Node = packed.instantiate()
	var boss: AiActor = inst as AiActor
	if boss == null:
		inst.free()
		return null

	boss.name = "ApexStrainBoss"
	var base_stats: EntityStatsConfig = boss.stats if boss.stats != null else EntityStatsConfig.new()
	var boss_stats: EntityStatsConfig = base_stats.duplicate() as EntityStatsConfig
	boss_stats.archetype_id = &"hunter_brawler"
	boss_stats.display_name = "Apex Strain"
	boss_stats.max_hp = BOSS_MAX_HP
	boss_stats.ep_reward = 4500
	boss_stats.stun_hp_ratio = BOSS_PHASE_3_THRESHOLD
	boss_stats.is_armored = false
	boss_stats.can_be_consumed = true
	boss.stats = boss_stats

	var safe_pos: Vector3 = _resolve_road_safe_pos(spawn_pos, Vector3.ZERO)
	_encounter_root.add_child(boss)
	boss.global_position = safe_pos
	boss.current_hp = BOSS_MAX_HP
	boss.scale = Vector3(BOSS_SCALE, BOSS_SCALE, BOSS_SCALE)
	boss.add_to_group(&"apex_strain_boss")
	boss.add_to_group(&"mission_boss")

	var ctrl := ApexStrainBossController.new()
	ctrl.name = "BossPhaseController"
	ctrl.configure(boss, self)
	boss.add_child(ctrl)

	_active_boss = boss
	_active_boss_controller = ctrl
	_staged_actors.append(boss)
	_update_objective_beacon(boss.global_position)
	return boss


func _spawn_staged_scene(
	scene_path: String,
	anchor: Vector3,
	offset: Vector3,
	is_airborne: bool = false
) -> Node3D:
	if not ResourceLoader.exists(scene_path):
		return null
	var packed: PackedScene = ResourceLoader.load(scene_path) as PackedScene
	if packed == null:
		return null
	var node: Node3D = packed.instantiate() as Node3D
	if node == null:
		return null
	_ensure_encounter_root()
	var safe_pos: Vector3 = anchor + offset if is_airborne else _resolve_road_safe_pos(anchor, offset)
	_encounter_root.add_child(node)
	node.global_position = safe_pos
	_staged_actors.append(node)
	return node


func _resolve_road_safe_pos(anchor: Vector3, offset: Vector3) -> Vector3:
	var candidate: Vector3 = Vector3(anchor.x + offset.x, 0.05, anchor.z + offset.z)
	var tree: SceneTree = get_tree()
	if tree != null:
		for src: Node in tree.get_nodes_in_group(&"city_map_source"):
			if src != null and is_instance_valid(src):
				if src.has_method(&"is_point_clear_of_buildings") and bool(src.call(&"is_point_clear_of_buildings", candidate, 2.2)):
					return candidate
				if src.has_method(&"get_nearest_nav_point"):
					var nav_v: Variant = src.call(&"get_nearest_nav_point", candidate)
					if nav_v is Vector3:
						var nv: Vector3 = nav_v as Vector3
						return Vector3(clampf(nv.x, -11.5, 11.5), 0.05, clampf(nv.z, -160.0, 140.0))
	return Vector3(clampf(candidate.x, -10.5, 10.5), 0.05, clampf(candidate.z, -160.0, 140.0))


func _cleanup_staged_encounters() -> void:
	for node: Node in _staged_actors:
		if node != null and is_instance_valid(node):
			if node is VehicleBase and (node as VehicleBase).is_player_piloted():
				continue
			node.queue_free()
	_staged_actors.clear()
	_active_boss = null
	_active_boss_controller = null


func _is_capture_frozen() -> bool:
	var tree: SceneTree = get_tree()
	if tree == null or tree.current_scene == null:
		return false
	var harness: Node = tree.current_scene.get_node_or_null("CaptureHarness")
	if harness != null and "is_active" in harness and bool(harness.get("is_active")):
		return true
	return false


# --- Strict Killer Filtering ---

func _is_player_or_player_vehicle(killer: Node) -> bool:
	if killer == null or not is_instance_valid(killer):
		return false
	if killer is Player or killer.is_in_group(&"player") or killer.is_in_group("player"):
		return true
	if _player_piloted_vehicle != null and is_instance_valid(_player_piloted_vehicle) and killer == _player_piloted_vehicle:
		return true
	if killer is VehicleBase:
		var veh: VehicleBase = killer as VehicleBase
		if veh.is_player_piloted():
			var pilot: Node3D = veh.get_pilot()
			if pilot == null or (is_instance_valid(pilot) and (pilot is Player or pilot.is_in_group(&"player") or pilot.is_in_group("player"))):
				return true
		return false
	if killer.has_method("is_player_piloted") and bool(killer.call("is_player_piloted")):
		if killer.has_method("get_pilot"):
			var p_v: Variant = killer.call("get_pilot")
			if p_v is Node and is_instance_valid(p_v as Node):
				var p_node: Node = p_v as Node
				return p_node is Player or p_node.is_in_group(&"player") or p_node.is_in_group("player")
		return true
	return false


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var obj_type: String = str(obj.get("type", ""))
	if obj_type != "reach_zone" and obj_type != "infiltrate_or_destroy":
		return
	var pos_v: Variant = telemetry.get("position", null)
	if not (pos_v is Vector3):
		return
	var player_pos: Vector3 = pos_v as Vector3
	var target_v: Variant = obj.get("target_pos", Vector3.ZERO)
	if not (target_v is Vector3):
		return
	var target_pos: Vector3 = target_v as Vector3
	var radius: float = float(obj.get("radius", 16.0))
	if obj_type == "reach_zone":
		if player_pos.distance_to(target_pos) <= radius:
			_advance_objective(1)
	elif obj_type == "infiltrate_or_destroy":
		var disguised_ok: bool = (
			BlacklightGameState.instance != null
			and BlacklightGameState.instance.is_disguised
			and String(BlacklightGameState.instance.active_disguise_id).to_lower().contains("aegis")
			and BlacklightGameState.instance.alert_level <= 1
		)
		if disguised_ok and player_pos.distance_to(target_pos) <= radius:
			_advance_objective(1)


func _on_power_changed(_slot: StringName, power_id: StringName) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "equip_power":
		return
	var wanted: String = str(obj.get("power_id", "")).to_lower()
	if wanted.is_empty() or String(power_id).to_lower() == wanted:
		_advance_objective(1)


func _on_entity_killed(
	entity: Node,
	killer: Node,
	archetype_id: StringName,
	_ep_reward: int,
	_world_pos: Vector3
) -> void:
	if active_mission == null:
		return

	# Strict killer filtering: AI-vs-AI skirmish kills NEVER credit the player!
	if not _is_player_or_player_vehicle(killer):
		return

	# Defeating the M05 Apex Strain Boss immediately completes M05!
	if active_mission.mission_id == &"m05_apex_showdown":
		var is_boss: bool = (
			(entity != null and is_instance_valid(entity) and (entity == _active_boss or entity.is_in_group(&"apex_strain_boss")))
			or archetype_id == &"apex_strain_boss"
		)
		if is_boss:
			_complete_active_mission()
			return

	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "kill_count":
		return
	var arch_low: String = String(archetype_id).to_lower()
	var wanted_arch: String = str(obj.get("target_archetype", "")).to_lower()
	if not wanted_arch.is_empty():
		if arch_low == wanted_arch or arch_low.contains(wanted_arch):
			_advance_objective(1)
		return
	var wanted_fac: String = str(obj.get("target_faction", "")).to_lower()
	if wanted_fac.is_empty():
		_advance_objective(1)
		return
	if _matches_faction(entity, arch_low, wanted_fac):
		_advance_objective(1)


func _matches_faction(entity: Node, arch_low: String, wanted_fac: String) -> bool:
	if entity != null and is_instance_valid(entity):
		if entity.has_method("get_faction"):
			var fac_str: String = String(entity.call("get_faction")).to_lower()
			if fac_str == wanted_fac:
				return true
		if entity.is_in_group(StringName(wanted_fac)):
			return true
	if wanted_fac == "infected":
		return arch_low.contains("walker") or arch_low.contains("hunter") or arch_low.contains("infected")
	if wanted_fac == "aegis":
		return arch_low.contains("aegis") or arch_low.contains("trooper") or arch_low.contains("commander") or arch_low.contains("heavy")
	return arch_low.contains(wanted_fac)


func _on_entity_consumed(
	_consumer: Node,
	victim_archetype: StringName,
	disguise_id: StringName,
	_heal_amount: float,
	_was_stealth: bool,
	_web_node_id: StringName
) -> void:
	if active_mission == null:
		return

	# Consuming the M05 Apex Strain Boss completes M05 cleanly!
	if active_mission.mission_id == &"m05_apex_showdown":
		var boss_gone_or_consuming: bool = (
			_active_boss != null
			and (not is_instance_valid(_active_boss) or _active_boss.is_dead() or _active_boss.is_being_consumed())
		)
		if victim_archetype == &"apex_strain_boss" or (boss_gone_or_consuming and victim_archetype == &"hunter_brawler"):
			_complete_active_mission()
			return

	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var obj_type: String = str(obj.get("type", ""))
	if obj_type == "consume_target":
		var wanted: String = str(obj.get("target_archetype", "")).to_lower()
		var v_low: String = String(victim_archetype).to_lower()
		var d_low: String = String(disguise_id).to_lower()
		if wanted.is_empty() or v_low == wanted or v_low.contains(wanted) or d_low.contains(wanted):
			_advance_objective(1)
	elif obj_type == "acquire_disguise":
		var prefix: String = str(obj.get("disguise_prefix", "")).to_lower()
		if prefix.is_empty() or String(disguise_id).to_lower().contains(prefix):
			_advance_objective(1)


func _on_disguise_changed(disguise_id: StringName, is_disguised: bool) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "acquire_disguise":
		return
	if not is_disguised:
		return
	var prefix: String = str(obj.get("disguise_prefix", "")).to_lower()
	if prefix.is_empty() or String(disguise_id).to_lower().contains(prefix):
		_advance_objective(1)


func _on_zone_entered(zone_id: StringName, _zone_type: StringName, _display_name: String) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "enter_district":
		return
	var wanted_zone: String = str(obj.get("target_zone", "")).to_lower()
	if wanted_zone.is_empty() or String(zone_id).to_lower() == wanted_zone:
		_advance_objective(1)


func _on_landmark_destroyed(_landmark_id: StringName, landmark_type: StringName, _world_pos: Vector3) -> void:
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var obj_type: String = str(obj.get("type", ""))
	if obj_type != "destroy_landmark" and obj_type != "infiltrate_or_destroy":
		return
	var wanted: String = str(obj.get("landmark_type", "")).to_lower()
	var got_low: String = String(landmark_type).to_lower()
	if wanted.is_empty() or got_low == wanted or (obj_type == "infiltrate_or_destroy" and got_low == "military_base"):
		_advance_objective(1)


func _on_alert_level_changed(level: int, _strike_team_eta: float, _last_known_pos: Vector3) -> void:
	if level > 0:
		_saw_alert_during_mission = true
	var obj: Dictionary = get_current_objective()
	if obj.is_empty():
		return
	var obj_type: String = str(obj.get("type", ""))
	if obj_type == "reach_alert":
		var min_lvl: int = int(obj.get("min_alert_level", 3))
		if level >= min_lvl:
			_advance_objective(1)
	elif obj_type == "evade_alert":
		if level == 0:
			_advance_objective(1)


func _on_vehicle_hijacked(driver: Node, vehicle: Node3D, vehicle_type: StringName) -> void:
	if driver != null and is_instance_valid(driver) and (driver is Player or driver.is_in_group(&"player") or driver.is_in_group("player")):
		_player_piloted_vehicle = vehicle
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "hijack_vehicle":
		return
	var allowed_v: Variant = obj.get("vehicle_types", [])
	var got_low: String = String(vehicle_type).to_lower()
	if allowed_v is Array and not (allowed_v as Array).is_empty():
		var allowed: Array = allowed_v as Array
		for entry: Variant in allowed:
			var s: String = str(entry).to_lower()
			if got_low == s or got_low.contains(s):
				_advance_objective(1)
				return
		return
	_advance_objective(1)


func _on_vehicle_exited(driver: Node, vehicle: Node3D) -> void:
	if vehicle == _player_piloted_vehicle or (driver != null and (driver is Player or driver.is_in_group(&"player") or driver.is_in_group("player"))):
		_player_piloted_vehicle = null


func _on_vehicle_destroyed(vehicle: Node3D, _world_pos: Vector3) -> void:
	if vehicle == _player_piloted_vehicle:
		_player_piloted_vehicle = null
	var obj: Dictionary = get_current_objective()
	if obj.is_empty() or str(obj.get("type", "")) != "destroy_vehicle":
		return
	var wanted_type: String = str(obj.get("vehicle_type", "")).to_lower()
	if wanted_type.is_empty():
		_advance_objective(1)
		return
	if _vehicle_matches_type(vehicle, wanted_type):
		_advance_objective(1)


func _vehicle_matches_type(vehicle: Node3D, wanted_type: String) -> bool:
	if vehicle == null or not is_instance_valid(vehicle):
		return false
	var v_name: String = String(vehicle.name).to_lower()
	if v_name.contains(wanted_type) or (wanted_type == "helicopter" and v_name.contains("heli")):
		return true
	if vehicle.is_in_group(StringName(wanted_type)):
		return true
	if vehicle.has_meta("vehicle_type"):
		var meta_t: String = str(vehicle.get_meta("vehicle_type")).to_lower()
		if meta_t.contains(wanted_type) or (wanted_type == "helicopter" and meta_t.contains("heli")):
			return true
	if "vehicle_type" in vehicle:
		var prop_t: String = str(vehicle.get("vehicle_type")).to_lower()
		if prop_t.contains(wanted_type) or (wanted_type == "helicopter" and prop_t.contains("heli")):
			return true
	return false


func _on_player_died() -> void:
	if active_mission != null:
		fail_active_mission("Subject Zero incapacitated.")
