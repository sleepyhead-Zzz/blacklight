class_name ViralDetector
extends StaticBody3D

## Aegis Division quarantine Viral Detector bio-scanner arch.
## Scans the Player inside its detection radius (piercing human disguises by detecting the
## Blacklight virus!), ramping suspicion until cover blows and Alert spikes.
## Destructible via the canonical "damageable" interface so Alex can smash it before infiltrating.

signal scan_progress_changed(progress: float)
signal detector_triggered(player_pos: Vector3)
signal detector_destroyed(world_pos: Vector3)

@export var detector_id: StringName = &"viral_detector_01"
@export var max_hp: float = 120.0
@export var scan_detect_time: float = 2.0
@export var scan_decay_rate: float = 0.65
@export var ep_reward: int = 350
@export var trigger_cooldown: float = 4.0

@onready var visual_root: Node3D = get_node_or_null("VisualRoot") as Node3D
@onready var scan_laser_plane: MeshInstance3D = get_node_or_null("VisualRoot/ScanLaserPlane") as MeshInstance3D
@onready var alarm_beacon: MeshInstance3D = get_node_or_null("VisualRoot/AlarmBeacon") as MeshInstance3D
@onready var alarm_beacon_light: OmniLight3D = get_node_or_null("VisualRoot/AlarmBeacon/AlarmBeaconLight") as OmniLight3D
@onready var scan_area: Area3D = get_node_or_null("ScanArea") as Area3D

var current_hp: float = 120.0
var is_destroyed: bool = false
var scan_progress: float = 0.0

var _scanned_player: Node3D = null
var _trigger_cooldown_timer: float = 0.0
var _pulse_time: float = 0.0
var _scan_plane_mat: StandardMaterial3D = null
var _beacon_mat: StandardMaterial3D = null


func _ready() -> void:
	current_hp = max_hp
	add_to_group("damageable")
	add_to_group("viral_detector")

	if visual_root != null:
		_strip_visual_colliders(visual_root)

	if scan_laser_plane != null:
		var mat_v: Material = scan_laser_plane.get_surface_override_material(0)
		if mat_v is StandardMaterial3D:
			_scan_plane_mat = mat_v as StandardMaterial3D
	if alarm_beacon != null:
		var bmat_v: Material = alarm_beacon.get_surface_override_material(0)
		if bmat_v is StandardMaterial3D:
			_beacon_mat = bmat_v as StandardMaterial3D

	if scan_area != null:
		if not scan_area.body_entered.is_connected(_on_scan_body_entered):
			scan_area.body_entered.connect(_on_scan_body_entered)
		if not scan_area.body_exited.is_connected(_on_scan_body_exited):
			scan_area.body_exited.connect(_on_scan_body_exited)


func _exit_tree() -> void:
	if scan_area != null:
		if scan_area.body_entered.is_connected(_on_scan_body_entered):
			scan_area.body_entered.disconnect(_on_scan_body_entered)
		if scan_area.body_exited.is_connected(_on_scan_body_exited):
			scan_area.body_exited.disconnect(_on_scan_body_exited)


func _physics_process(delta: float) -> void:
	if is_destroyed:
		return

	_trigger_cooldown_timer = maxf(_trigger_cooldown_timer - delta, 0.0)

	if _scanned_player != null and is_instance_valid(_scanned_player):
		var rate: float = 1.0 / maxf(scan_detect_time, 0.1)
		scan_progress = clampf(scan_progress + rate * delta, 0.0, 1.0)
		scan_progress_changed.emit(scan_progress)

		var stealth_comp: DisguiseStealthComponent = _find_player_stealth(_scanned_player)
		if stealth_comp != null:
			stealth_comp.add_suspicion(rate * delta, &"viral_detector")

		if scan_progress >= 1.0 and _trigger_cooldown_timer <= 0.0:
			_fire_alarm(_scanned_player)
	elif scan_progress > 0.0:
		scan_progress = maxf(scan_progress - scan_decay_rate * delta, 0.0)
		scan_progress_changed.emit(scan_progress)

	_update_scanner_visuals(delta)


func set_scanned_player_manual(p: Node3D) -> void:
	## Deterministic helper for tests or external triggers without relying solely on broadphase tick.
	if is_destroyed:
		_scanned_player = null
		return
	_scanned_player = p


func apply_damage(info: DamageInfo) -> void:
	if is_destroyed or info == null:
		return
	var dmg: float = maxf(info.amount, 0.0)
	if dmg <= 0.0:
		return
	current_hp = maxf(current_hp - dmg, 0.0)
	if GameEventBus.instance != null:
		GameEventBus.instance.damage_dealt.emit(self, info.to_dict())
	if current_hp <= 0.0:
		_destroy_detector(info.source)


func get_health_ratio() -> float:
	if max_hp <= 0.0:
		return 0.0
	return clampf(current_hp / max_hp, 0.0, 1.0)


func is_dead() -> bool:
	return is_destroyed


func get_faction() -> StringName:
	return &"aegis"


func _fire_alarm(target_player: Node3D) -> void:
	_trigger_cooldown_timer = trigger_cooldown
	var p_pos: Vector3 = target_player.global_position if target_player != null else global_position

	var stealth_comp: DisguiseStealthComponent = _find_player_stealth(target_player)
	if stealth_comp != null:
		stealth_comp.blow_cover(&"viral_detector")

	if AlertDirector.instance != null:
		AlertDirector.instance.report_viral_detector_trigger(global_position, p_pos)
	elif BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_alert_level(maxi(BlacklightGameState.instance.alert_level, 2), 0.0, p_pos)

	detector_triggered.emit(p_pos)


func _destroy_detector(killer: Node) -> void:
	if is_destroyed:
		return
	is_destroyed = true
	scan_progress = 0.0
	_scanned_player = null
	scan_progress_changed.emit(0.0)

	if scan_area != null:
		scan_area.set_deferred("monitoring", false)
		scan_area.monitoring = false

	# Disable solid pillar collision cleanly once smashed.
	collision_layer = 0
	if scan_laser_plane != null:
		scan_laser_plane.visible = false
	if alarm_beacon != null:
		alarm_beacon.visible = false
	if alarm_beacon_light != null:
		alarm_beacon_light.visible = false
		alarm_beacon_light.light_energy = 0.0
	if visual_root != null:
		visual_root.visible = false

	if BlacklightGameState.instance != null:
		if ep_reward > 0:
			BlacklightGameState.instance.add_ep(ep_reward)
		BlacklightGameState.instance.mark_landmark_destroyed(detector_id, &"viral_detector", global_position)
	elif GameEventBus.instance != null:
		GameEventBus.instance.landmark_destroyed.emit(detector_id, &"viral_detector", global_position)

	if GameEventBus.instance != null:
		GameEventBus.instance.entity_killed.emit(self, killer, &"viral_detector", ep_reward, global_position)
		GameEventBus.instance.sfx_requested.emit(&"explosion_heavy", global_position, 0.75)

	detector_destroyed.emit(global_position)


func _on_scan_body_entered(body: Node3D) -> void:
	if is_destroyed or body == null:
		return
	if body is Player or body.is_in_group("player") or body.collision_layer == 2:
		_scanned_player = body


func _on_scan_body_exited(body: Node3D) -> void:
	if body == _scanned_player:
		_scanned_player = null


func _find_player_stealth(p: Node) -> DisguiseStealthComponent:
	if p == null:
		return null
	var child: Node = p.get_node_or_null("DisguiseStealthComponent")
	if child is DisguiseStealthComponent:
		return child as DisguiseStealthComponent
	if is_inside_tree():
		for n: Node in get_tree().get_nodes_in_group("disguise_stealth_component"):
			if n is DisguiseStealthComponent:
				return n as DisguiseStealthComponent
	return null


func _update_scanner_visuals(delta: float) -> void:
	var pulse_speed: float = lerpf(2.4, 12.0, scan_progress)
	_pulse_time += delta * pulse_speed
	var wave: float = 0.5 + 0.5 * sin(_pulse_time)
	if _scan_plane_mat != null:
		var base_alpha: float = lerpf(0.12, 0.28, scan_progress)
		_scan_plane_mat.albedo_color.a = base_alpha + wave * lerpf(0.05, 0.10, scan_progress)
		_scan_plane_mat.emission_energy_multiplier = lerpf(0.35, 0.95, scan_progress) + wave * 0.20
	if _beacon_mat != null:
		_beacon_mat.emission_energy_multiplier = lerpf(0.22, 1.35, scan_progress) + wave * lerpf(0.22, 0.85, scan_progress)
	if alarm_beacon_light != null:
		alarm_beacon_light.light_energy = lerpf(0.12, 0.85, scan_progress) + wave * lerpf(0.14, 0.50, scan_progress)


func _strip_visual_colliders(node: Node) -> void:
	var children: Array[Node] = node.get_children()
	for child: Node in children:
		if child is CollisionShape3D or child is CollisionObject3D:
			_strip_visual_colliders(child)
			var survivors: Array[Node] = child.get_children()
			for s: Node in survivors:
				child.remove_child(s)
				node.add_child(s)
			node.remove_child(child)
			child.queue_free()
		else:
			_strip_visual_colliders(child)
