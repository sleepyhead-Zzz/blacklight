class_name ConsumeState
extends PlayerState

## Prototype Consume FSM state:
## Grabs the nearest valid target in group "consumable" (or a passed target in `data["target"]`),
## pulls them into biomass absorption, restores HP & Critical Mass, grants EP, steals their
## Disguise identity via DisguiseStealthComponent, unlocks any Memory Web node,
## and emits EventBus.entity_consumed / disguise_changed cleanly.

@export var consume_search_radius: float = 3.2
@export var consume_duration: float = 0.65
@export var stealth_consume_duration: float = 0.45
@export var stealth_behind_arc_deg: float = 140.0
@export var stealth_critical_mass_bonus_mult: float = 1.25
@export var grapple_hold_distance: float = 0.85
@export var default_heal_amount: float = 35.0
@export var default_critical_mass_gain: float = 0.25
@export var default_ep_reward: int = 150
@export var trauma_on_finish: float = 0.28
@export var consume_vortex_vfx_scene: PackedScene = preload("res://scenes/vfx/consume_vortex_vfx.tscn")

var active_target: Node3D = null
var is_stealth_consume: bool = false
var last_vortex_vfx: Node3D = null

var _elapsed: float = 0.0
var _duration: float = 0.65
var _cached_data: Dictionary = {}
var _completed: bool = false


func enter(_previous_state: StringName, data: Dictionary = {}) -> void:
	_elapsed = 0.0
	_completed = false
	_cached_data = {}
	active_target = null

	var passed_v: Variant = data.get("target", null)
	if passed_v is Node3D and _is_valid_consumable(passed_v as Node3D):
		active_target = passed_v as Node3D
	else:
		active_target = find_nearest_consumable(consume_search_radius)

	if active_target == null:
		call_deferred("_abort_to_locomotion")
		return

	_cached_data = _extract_consume_data(active_target)
	is_stealth_consume = _determine_stealth_consume()
	var base_duration: float = stealth_consume_duration if is_stealth_consume else consume_duration
	var speed_mult: float = maxf(UpgradeManager.get_modifier_value(&"consume_speed_mult", 1.0), 0.1)
	_duration = base_duration / speed_mult

	if player != null:
		player.velocity = Vector3(0.0, minf(player.velocity.y, 0.0), 0.0)
		var to_target: Vector3 = active_target.global_position - player.global_position
		to_target.y = 0.0
		if to_target.length_squared() > 0.0001:
			player.rotate_body_toward(to_target.normalized(), 1.0, 24.0)

	if active_target.has_method("begin_consume_grapple"):
		active_target.call("begin_consume_grapple", player)

	_trigger_consume_animation()

	if GameEventBus.instance != null:
		var pos: Vector3 = player.global_position if player != null else Vector3.ZERO
		GameEventBus.instance.sfx_requested.emit(&"consume_grab", pos, 1.0)


func exit() -> void:
	if not _completed and active_target != null and is_instance_valid(active_target):
		if active_target.has_method("cancel_consume_grapple"):
			active_target.call("cancel_consume_grapple")
	if player != null and player.visual_root != null and player.visual_root.has_method("clear_action_animation"):
		player.visual_root.call("clear_action_animation")
	active_target = null
	_cached_data = {}
	_elapsed = 0.0
	_completed = false


func abort_consume() -> void:
	## Explicit external abort helper (e.g., stagger/explosion interrupt) guaranteeing grapple release.
	if not _completed and active_target != null and is_instance_valid(active_target):
		if active_target.has_method("cancel_consume_grapple"):
			active_target.call("cancel_consume_grapple")
	_abort_to_locomotion()


func physics_update(delta: float) -> void:
	if player == null:
		return
	if active_target == null or not is_instance_valid(active_target):
		if not _completed:
			_abort_to_locomotion()
		return

	# Keep Alex planted while pulling target closely in front of him during absorption.
	player.apply_horizontal_velocity(Vector3.ZERO, get_config().ground_deceleration * 1.4, delta)
	player.apply_gravity(delta, 1.0)
	player.move_and_slide()

	var hold_pos: Vector3 = player.global_position + player.get_body_forward() * grapple_hold_distance
	hold_pos.y = player.global_position.y
	active_target.global_position = active_target.global_position.lerp(hold_pos, clampf(16.0 * delta, 0.0, 1.0))

	_elapsed += delta
	if _elapsed >= _duration and not _completed:
		_finish_consume()


func can_start_consume(max_range: float = -1.0) -> bool:
	return find_nearest_consumable(max_range) != null


func find_nearest_consumable(max_range: float = -1.0) -> Node3D:
	if player == null or not is_inside_tree():
		return null
	var search_r: float = consume_search_radius if max_range <= 0.0 else max_range
	var max_dist_sq: float = search_r * search_r
	var best: Node3D = null
	var best_dist_sq: float = max_dist_sq

	var candidates: Array[Node] = get_tree().get_nodes_in_group("consumable")
	for node: Node in candidates:
		if not (node is Node3D) or node == player:
			continue
		var candidate: Node3D = node as Node3D
		if not _is_valid_consumable(candidate):
			continue
		var d_sq: float = player.global_position.distance_squared_to(candidate.global_position)
		if d_sq <= best_dist_sq:
			best_dist_sq = d_sq
			best = candidate
	return best


func _is_valid_consumable(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		return false
	if target.has_method("can_be_consumed"):
		return bool(target.call("can_be_consumed"))
	return target.is_in_group("consumable")


func _extract_consume_data(target: Node3D) -> Dictionary:
	var raw: Dictionary = {}
	if target != null and target.has_method("get_consume_data"):
		var res_v: Variant = target.call("get_consume_data")
		if res_v is Dictionary:
			raw = res_v as Dictionary

	var faction: StringName = StringName(str(raw.get("faction", "civilian")))
	if faction == &"" and target != null and target.has_method("get_faction"):
		faction = StringName(str(target.call("get_faction")))

	var archetype_id: StringName = StringName(str(raw.get("archetype_id", raw.get("disguise_id", faction))))
	var disguise_id: StringName = StringName(str(raw.get("disguise_id", archetype_id)))
	if faction == &"infected":
		# Infected walkers/hunters grant biomass & EP without replacing human disguise.
		disguise_id = &""

	return {
		"display_name": str(raw.get("display_name", str(archetype_id))),
		"faction": faction,
		"archetype_id": archetype_id,
		"disguise_id": disguise_id,
		"model_path": str(raw.get("model_path", "")),
		"heal_amount": float(raw.get("heal_amount", default_heal_amount)),
		"critical_mass_gain": float(raw.get("critical_mass_gain", default_critical_mass_gain)),
		"ep_reward": int(raw.get("ep_reward", default_ep_reward)),
		"web_node_id": StringName(str(raw.get("web_node_id", ""))),
		"is_commander": bool(raw.get("is_commander", false)),
	}


func is_stealth_consume_ready(target: Node3D) -> bool:
	if not _is_valid_consumable(target):
		return false
	if player != null and player.has_method("is_in_behind_arc"):
		if not bool(player.call("is_in_behind_arc", target, stealth_behind_arc_deg)):
			return false
	elif player != null:
		var victim_fwd: Vector3 = Vector3.ZERO
		if target.has_method("get_body_forward"):
			var fwd_v: Variant = target.call("get_body_forward")
			if fwd_v is Vector3:
				victim_fwd = fwd_v as Vector3
		if victim_fwd.length_squared() < 0.0001:
			victim_fwd = -target.global_transform.basis.z
		victim_fwd.y = 0.0
		victim_fwd = victim_fwd.normalized() if victim_fwd.length_squared() > 0.0001 else Vector3.FORWARD
		var to_player: Vector3 = player.global_position - target.global_position
		to_player.y = 0.0
		if to_player.length_squared() > 0.0001:
			var half_arc_rad: float = deg_to_rad(clampf(stealth_behind_arc_deg * 0.5, 1.0, 180.0))
			if (-victim_fwd).dot(to_player.normalized()) < cos(half_arc_rad):
				return false
	var stealth_comp: DisguiseStealthComponent = _get_stealth_component()
	if stealth_comp != null:
		return not stealth_comp.is_player_witnessed(target)
	if AlertDirector.instance != null:
		return not AlertDirector.instance.check_player_witnessed(player, target)
	return true


func _determine_stealth_consume() -> bool:
	return is_stealth_consume_ready(active_target)


func _finish_consume() -> void:
	_completed = true

	var target_ref: Node3D = active_target
	var target_pos: Vector3 = target_ref.global_position if (target_ref != null and is_instance_valid(target_ref)) else player.global_position
	var archetype_id: StringName = _cached_data.get("archetype_id", &"civilian") as StringName
	var disguise_id: StringName = _cached_data.get("disguise_id", &"") as StringName
	var faction: StringName = _cached_data.get("faction", &"civilian") as StringName
	var model_path: String = str(_cached_data.get("model_path", ""))
	var heal_mult: float = maxf(UpgradeManager.get_modifier_value(&"consume_heal_mult", 1.0), 0.1)
	var heal_amount: float = float(_cached_data.get("heal_amount", default_heal_amount)) * heal_mult
	var cm_gain: float = float(_cached_data.get("critical_mass_gain", default_critical_mass_gain))
	if is_stealth_consume:
		cm_gain *= stealth_critical_mass_bonus_mult
	var ep_reward: int = int(_cached_data.get("ep_reward", default_ep_reward))
	var web_node_id: StringName = _cached_data.get("web_node_id", &"") as StringName

	# 0. Spawn/attach biomass dissolve vortex VFX at victim chest position.
	last_vortex_vfx = _spawn_consume_vortex_vfx(target_pos + Vector3(0.0, 1.05, 0.0))

	# 1. Finalize victim consumption.
	if target_ref != null and is_instance_valid(target_ref):
		if target_ref.has_method("finish_consumed"):
			target_ref.call("finish_consumed")

	# 2. Restore HP & Critical Mass (prefer PlayerHealthComponent, fallback to GameState).
	_apply_consume_vitals(heal_amount, cm_gain)

	# 3. Award EP and lifetime consume stats.
	if BlacklightGameState.instance != null:
		if ep_reward > 0:
			BlacklightGameState.instance.add_ep(ep_reward)
		BlacklightGameState.instance.increment_stat("consumes", 1)
		if is_stealth_consume:
			BlacklightGameState.instance.increment_stat("stealth_consumes", 1)

	# 4. Acquire & apply Disguise identity via DisguiseStealthComponent (or GameState fallback).
	if disguise_id != &"":
		var stealth_comp: DisguiseStealthComponent = _get_stealth_component()
		if stealth_comp != null:
			stealth_comp.acquire_and_apply_disguise(disguise_id, faction, model_path, is_stealth_consume)
		elif BlacklightGameState.instance != null:
			BlacklightGameState.instance.set_disguise(disguise_id)

	# 5. Unlock Memory Web node if target carried conspiracy intel.
	if web_node_id != &"":
		var web_mgr: MemoryWebManager = _get_web_manager()
		if web_mgr != null:
			web_mgr.unlock_node(web_node_id)
		elif BlacklightGameState.instance != null:
			BlacklightGameState.instance.unlock_web_node(web_node_id, str(_cached_data.get("display_name", "")))

	# 6. Broadcast canonical EventBus events + audio/camera/visual surge feedback.
	if player != null and player.visual_root != null and player.visual_root.has_method("trigger_weapon_surge"):
		player.visual_root.call("trigger_weapon_surge", 0.75)
	if GameEventBus.instance != null:
		GameEventBus.instance.entity_consumed.emit(
			player,
			archetype_id,
			disguise_id,
			heal_amount,
			is_stealth_consume,
			web_node_id
		)
		GameEventBus.instance.sfx_requested.emit(&"consume_absorb", target_pos, 1.0)
		GameEventBus.instance.camera_shake_requested.emit(trauma_on_finish)
	elif is_stealth_consume and disguise_id != &"" and AlertDirector.instance != null:
		# Fallback when EventBus is absent in isolated unit tests.
		AlertDirector.instance.notify_unseen_disguise_swap(disguise_id)

	active_target = null
	_transition_to_locomotion()


func _apply_consume_vitals(heal_amount: float, cm_gain: float) -> void:
	var healed_via_comp: bool = false
	var cm_via_comp: bool = false
	if player != null:
		var health_comp: Node = player.get_node_or_null("PlayerHealthComponent")
		if health_comp != null:
			if health_comp.has_method("heal"):
				health_comp.call("heal", heal_amount)
				healed_via_comp = true
			if health_comp.has_method("add_critical_mass"):
				health_comp.call("add_critical_mass", cm_gain)
				cm_via_comp = true

	if BlacklightGameState.instance != null:
		var gs: BlacklightGameState = BlacklightGameState.instance
		if not healed_via_comp and not cm_via_comp:
			gs.set_health(gs.player_hp + heal_amount, -1.0, gs.critical_mass + cm_gain)
		elif not healed_via_comp:
			gs.set_health(gs.player_hp + heal_amount)
		elif not cm_via_comp:
			gs.add_critical_mass(cm_gain)


func get_active_duration() -> float:
	return _duration


func _spawn_consume_vortex_vfx(world_pos: Vector3) -> Node3D:
	if player == null or not is_inside_tree():
		return null
	var host: Node = player.get_parent()
	if host == null:
		host = get_tree().current_scene
	if host == null:
		return null

	var vfx_root: Node3D = null
	if consume_vortex_vfx_scene != null:
		vfx_root = consume_vortex_vfx_scene.instantiate() as Node3D
	if vfx_root == null:
		vfx_root = Node3D.new()
		vfx_root.name = "ConsumeVortexVfx"
	host.add_child(vfx_root)
	vfx_root.global_position = world_pos

	for child: Node in vfx_root.get_children():
		if child is GPUParticles3D:
			var gp: GPUParticles3D = child as GPUParticles3D
			if gp.process_material == null:
				var pmat := ParticleProcessMaterial.new()
				pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
				pmat.emission_sphere_radius = 0.45
				pmat.radial_velocity_min = -2.2
				pmat.radial_velocity_max = -0.8
				pmat.gravity = Vector3(0.0, 0.8, 0.0)
				pmat.scale_min = 0.06
				pmat.scale_max = 0.16
				pmat.color = Color(0.28, 0.03, 0.03, 0.85) if gp.name == "CrimsonMist" else Color(0.08, 0.03, 0.04, 0.92)
				gp.process_material = pmat
			if gp.draw_pass_1 == null:
				var sm := SphereMesh.new()
				sm.radius = 0.12
				sm.height = 0.24
				sm.radial_segments = 6
				sm.rings = 4
				var mat := StandardMaterial3D.new()
				mat.albedo_color = Color(0.26, 0.03, 0.03, 0.85)
				mat.roughness = 0.28
				mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
				mat.emission_enabled = true
				mat.emission = Color(0.32, 0.03, 0.03)
				mat.emission_energy_multiplier = 0.25
				sm.material = mat
				gp.draw_pass_1 = sm
			gp.amount = 24
			gp.lifetime = 0.65
			gp.one_shot = true
			gp.explosiveness = 0.65
			gp.emitting = true

	var tw: Tween = vfx_root.create_tween()
	tw.tween_interval(0.85)
	tw.tween_callback(vfx_root.queue_free)
	return vfx_root


func _trigger_consume_animation() -> void:
	if player == null or player.visual_root == null:
		return
	var speed_mult: float = maxf(UpgradeManager.get_modifier_value(&"consume_speed_mult", 1.0), 0.1)
	if player.visual_root.has_method("play_action_animation"):
		player.visual_root.call("play_action_animation", "Consume_Grab", 1.15 * speed_mult)
		return
	var ap: AnimationPlayer = _find_animation_player(player.visual_root)
	if ap == null:
		return
	for candidate: StringName in [&"Consume_Grab", &"Consume", &"Interact"]:
		if ap.has_animation(candidate):
			ap.play(candidate, 0.08)
			return


func _find_animation_player(root: Node) -> AnimationPlayer:
	if root == null:
		return null
	if root is AnimationPlayer:
		return root as AnimationPlayer
	for child: Node in root.get_children():
		var found: AnimationPlayer = _find_animation_player(child)
		if found != null:
			return found
	return null


func _get_stealth_component() -> DisguiseStealthComponent:
	if player != null:
		var direct: Node = player.get_node_or_null("DisguiseStealthComponent")
		if direct is DisguiseStealthComponent:
			return direct as DisguiseStealthComponent
	if is_inside_tree():
		var nodes: Array[Node] = get_tree().get_nodes_in_group("disguise_stealth_component")
		for n: Node in nodes:
			if n is DisguiseStealthComponent:
				return n as DisguiseStealthComponent
	return null


func _get_web_manager() -> MemoryWebManager:
	if MemoryWebManager.instance != null:
		return MemoryWebManager.instance
	if is_inside_tree():
		var nodes: Array[Node] = get_tree().get_nodes_in_group("memory_web_manager")
		for n: Node in nodes:
			if n is MemoryWebManager:
				return n as MemoryWebManager
	return null


func _abort_to_locomotion() -> void:
	if state_machine != null and state_machine.current_state == self:
		_transition_to_locomotion()


func _transition_to_locomotion() -> void:
	if state_machine == null or player == null:
		return
	if not player.is_on_floor():
		state_machine.transition_to(&"FallState")
		return
	var move_dir: Vector3 = player.get_camera_relative_direction()
	if move_dir.is_zero_approx():
		state_machine.transition_to(&"IdleState")
	elif player.is_sprint_pressed():
		state_machine.transition_to(&"SprintState")
	else:
		state_machine.transition_to(&"MoveState")
