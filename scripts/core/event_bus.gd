class_name GameEventBus
extends Node

## Global event bus Autoload for decoupled cross-module communication.
## Registered in project.godot as Autoload "EventBus" and exposed via GameEventBus.instance
## so both runtime and `godot --check-only --script` stay strictly typed.

static var instance: GameEventBus

# --- Slices 1.1–1.6 Baseline Signals (IMMUTABLE) ---
signal player_state_changed(previous_state: StringName, current_state: StringName)
signal player_telemetry_updated(telemetry: Dictionary)
signal debug_hud_toggled(is_visible: bool)
signal comfort_mode_toggled(enabled: bool)
signal player_heavy_landed(world_position: Vector3, impact_ratio: float)
signal camera_shake_requested(trauma: float)

# --- Combat, Biomass Powers, Targeting & Grab/Throw ---
signal power_changed(slot: StringName, power_id: StringName)
signal power_wheel_toggled(is_open: bool)
signal vision_mode_changed(vision_id: StringName)
signal attack_performed(attacker: Node, attack_type: StringName, power_id: StringName)
signal damage_dealt(target: Node, damage_info: Dictionary)
signal entity_killed(entity: Node, killer: Node, archetype_id: StringName, ep_reward: int, world_pos: Vector3)
signal hitstop_requested(duration: float, actors: Array)
signal target_lock_changed(target: Node3D)
signal player_health_changed(current_hp: float, max_hp: float, critical_mass: float)
signal player_died()
signal object_grabbed(grabber: Node, target: Node3D)
signal object_thrown(grabber: Node, target: Node3D, launch_velocity: Vector3)
signal devastator_triggered(devastator_id: StringName, world_pos: Vector3, radius: float)

# --- Consume, Disguise, Stealth, Alert Escalation & Memory Web ---
signal entity_consumed(
	consumer: Node,
	victim_archetype: StringName,
	disguise_id: StringName,
	heal_amount: float,
	was_stealth: bool,
	web_node_id: StringName
)
signal disguise_changed(disguise_id: StringName, is_disguised: bool)
signal stealth_state_changed(state: StringName, suspicion_ratio: float)
signal alert_level_changed(level: int, strike_team_eta: float, last_known_pos: Vector3)
signal web_node_unlocked(node_id: StringName, memory_title: String)
signal patsy_triggered(framer: Node, target: Node3D, duration: float)

# --- AI Factions, Vehicles & Open-World Manhattan Zones ---
signal faction_skirmish_started(world_pos: Vector3, faction_a: StringName, faction_b: StringName)
signal vehicle_hijacked(driver: Node, vehicle: Node3D, vehicle_type: StringName)
signal vehicle_exited(driver: Node, vehicle: Node3D)
signal vehicle_destroyed(vehicle: Node3D, world_pos: Vector3)
signal zone_entered(zone_id: StringName, zone_type: StringName, display_name: String)
signal landmark_destroyed(landmark_id: StringName, landmark_type: StringName, world_pos: Vector3)
signal strike_team_dispatched(alert_level: int, target_pos: Vector3)

# --- Missions, Side Events, Progression, UI, Save/Load & Audio ---
signal ep_changed(current_ep: int, delta_ep: int)
signal upgrade_purchased(upgrade_id: StringName)
signal mission_started(mission_id: StringName, title: String)
signal mission_objective_updated(mission_id: StringName, objective_text: String, progress: float, marker_pos: Vector3)
signal mission_completed(mission_id: StringName, ep_reward: int)
signal mission_failed(mission_id: StringName, reason: String)
signal side_event_started(event_id: StringName, event_type: StringName, duration: float)
signal side_event_completed(event_id: StringName, medal: StringName, ep_reward: int)
signal game_paused_changed(is_paused: bool)
signal save_completed(success: bool, slot_path: String)
signal load_completed(success: bool, slot_path: String)
signal sfx_requested(sfx_id: StringName, world_pos: Vector3, intensity: float)


func _enter_tree() -> void:
	instance = self


func _exit_tree() -> void:
	if instance == self:
		instance = null
