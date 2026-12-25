class_name CombatVfxSpawner
extends Node3D

## Decoupled Prototype Daylight Combat, Consume, Devastator & Explosion VFX Spawner.
## Subscribes to EventBus signals, spawns pooled non-colliding VFX scenes under scenes/vfx/,
## enforces M1 Pro particle/light budgets (zero extra shadow casters, max_active_vfx cap),
## honors F4 Comfort Mode attenuation, and cleans up cleanly on _exit_tree() (zero leaks).

const SLASH_SCENE_PATH: String = "res://scenes/vfx/biomass_slash_vfx.tscn"
const CONSUME_SCENE_PATH: String = "res://scenes/vfx/consume_vortex_vfx.tscn"
const EXPLOSION_SCENE_PATH: String = "res://scenes/vfx/vehicle_explosion_vfx.tscn"
const DEVASTATOR_SCENE_PATH: String = "res://scenes/vfx/devastator_groundspike_vfx.tscn"
const MUZZLE_HIT_SCENE_PATH: String = "res://scenes/vfx/muzzle_hit_vfx.tscn"
const GROUNDSPIKE_GLB_PATH: String = "res://assets/remodeled/weapons/groundspike_cluster.glb"
const SPIKE_OBSIDIAN_SHADER: Shader = preload("res://shaders/groundspike_obsidian.gdshader")

@export var max_active_vfx: int = 24
@export var comfort_flash_scale: float = 0.3
@export var wall_dust_interval_sec: float = 0.14

var _comfort_mode_enabled: bool = false
var _current_player_state: StringName = &"IdleState"
var _player_pos: Vector3 = Vector3.ZERO
var _wall_normal: Vector3 = Vector3.ZERO
var _wall_dust_timer: float = 0.0
var _active_entries: Array[Dictionary] = []
var spawn_counts: Dictionary = {
	"slash": 0,
	"hit": 0,
	"shield_deflect": 0,
	"wall_dust": 0,
	"consume": 0,
	"devastator": 0,
	"explosion": 0,
}

var _tex_smoke: Texture2D
var _tex_dust: Texture2D
var _tex_fire: Texture2D
var _tex_ember: Texture2D
var _tex_slash: Texture2D
var _tex_blood: Texture2D
var _tex_chitin: Texture2D
var _tex_muzzle: Texture2D


func _ready() -> void:
	_load_vfx_textures()
	_connect_events()


func _exit_tree() -> void:
	_disconnect_events()
	clear_active_vfx()


func _load_vfx_textures() -> void:
	_tex_smoke = _safe_load_tex("res://assets/textures/custom/vfx_smoke_puff.png")
	_tex_dust = _safe_load_tex("res://assets/textures/custom/vfx_dust_cloud.png")
	_tex_fire = _safe_load_tex("res://assets/textures/custom/vfx_fire_puff.png")
	_tex_ember = _safe_load_tex("res://assets/textures/custom/vfx_ember_spark.png")
	_tex_slash = _safe_load_tex("res://assets/textures/custom/vfx_slash_arc.png")
	_tex_blood = _safe_load_tex("res://assets/textures/custom/vfx_blood_mist.png")
	_tex_chitin = _safe_load_tex("res://assets/textures/custom/vfx_chitin_fleck.png")
	_tex_muzzle = _safe_load_tex("res://assets/textures/custom/vfx_muzzle_flash.png")


func _safe_load_tex(path: String) -> Texture2D:
	if ResourceLoader.exists(path):
		return ResourceLoader.load(path) as Texture2D
	return null


func _connect_events() -> void:
	if GameEventBus.instance == null:
		return
	var bus: GameEventBus = GameEventBus.instance
	if not bus.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		bus.comfort_mode_toggled.connect(_on_comfort_mode_toggled)
	if not bus.attack_performed.is_connected(_on_attack_performed):
		bus.attack_performed.connect(_on_attack_performed)
	if not bus.damage_dealt.is_connected(_on_damage_dealt):
		bus.damage_dealt.connect(_on_damage_dealt)
	if not bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.connect(_on_entity_consumed)
	if not bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.connect(_on_devastator_triggered)
	if not bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.connect(_on_vehicle_destroyed)
	if not bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.connect(_on_landmark_destroyed)
	if not bus.player_state_changed.is_connected(_on_player_state_changed):
		bus.player_state_changed.connect(_on_player_state_changed)
	if not bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		bus.player_telemetry_updated.connect(_on_player_telemetry_updated)


func _disconnect_events() -> void:
	if GameEventBus.instance == null:
		return
	var bus: GameEventBus = GameEventBus.instance
	if bus.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		bus.comfort_mode_toggled.disconnect(_on_comfort_mode_toggled)
	if bus.attack_performed.is_connected(_on_attack_performed):
		bus.attack_performed.disconnect(_on_attack_performed)
	if bus.damage_dealt.is_connected(_on_damage_dealt):
		bus.damage_dealt.disconnect(_on_damage_dealt)
	if bus.entity_consumed.is_connected(_on_entity_consumed):
		bus.entity_consumed.disconnect(_on_entity_consumed)
	if bus.devastator_triggered.is_connected(_on_devastator_triggered):
		bus.devastator_triggered.disconnect(_on_devastator_triggered)
	if bus.vehicle_destroyed.is_connected(_on_vehicle_destroyed):
		bus.vehicle_destroyed.disconnect(_on_vehicle_destroyed)
	if bus.landmark_destroyed.is_connected(_on_landmark_destroyed):
		bus.landmark_destroyed.disconnect(_on_landmark_destroyed)
	if bus.player_state_changed.is_connected(_on_player_state_changed):
		bus.player_state_changed.disconnect(_on_player_state_changed)
	if bus.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
		bus.player_telemetry_updated.disconnect(_on_player_telemetry_updated)


func clear_active_vfx() -> void:
	for entry: Dictionary in _active_entries:
		var n: Node = entry.get("node", null) as Node
		if is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			n.free()
	_active_entries.clear()


func get_active_vfx_count() -> int:
	return _active_entries.size()


func _enforce_pool_cap() -> void:
	while _active_entries.size() >= maxi(max_active_vfx, 1):
		var oldest: Dictionary = _active_entries.pop_front()
		var n: Node = oldest.get("node", null) as Node
		if is_instance_valid(n):
			n.queue_free()


func _instantiate_vfx_scene(path: String) -> Node3D:
	if not ResourceLoader.exists(path):
		return Node3D.new()
	var packed: PackedScene = ResourceLoader.load(path) as PackedScene
	if packed == null:
		return Node3D.new()
	var inst: Node3D = packed.instantiate() as Node3D
	return inst if inst != null else Node3D.new()


func _on_comfort_mode_toggled(enabled: bool) -> void:
	_comfort_mode_enabled = enabled


func _on_attack_performed(attacker: Node, attack_type: StringName, power_id: StringName) -> void:
	var a3d: Node3D = attacker as Node3D
	if a3d == null or not is_instance_valid(a3d):
		return
	var forward: Vector3 = -a3d.global_transform.basis.z.normalized()
	if forward.length_squared() < 0.01:
		forward = Vector3.FORWARD
	var pos: Vector3 = a3d.global_position + Vector3(0.0, 1.25, 0.0) + forward * 1.15
	spawn_biomass_slash(pos, forward, power_id, attack_type)


func _on_player_state_changed(_previous_state: StringName, current_state: StringName) -> void:
	_current_player_state = current_state
	if current_state != &"WallSprintState":
		_wall_dust_timer = 0.0


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	if telemetry.has("position") and telemetry["position"] is Vector3:
		_player_pos = telemetry["position"] as Vector3
	if telemetry.has("wall_normal") and telemetry["wall_normal"] is Vector3:
		_wall_normal = telemetry["wall_normal"] as Vector3
	if telemetry.has("state"):
		_current_player_state = StringName(str(telemetry["state"]))


func _on_damage_dealt(target: Node, damage_info: Dictionary) -> void:
	var hit_pos: Vector3 = Vector3.ZERO
	if damage_info.has("hit_position") and damage_info["hit_position"] is Vector3:
		var hp_v: Vector3 = damage_info["hit_position"] as Vector3
		if not hp_v.is_zero_approx():
			hit_pos = hp_v
	if hit_pos.is_zero_approx() and target is Node3D and is_instance_valid(target):
		hit_pos = (target as Node3D).global_position + Vector3(0.0, 1.15, 0.0)
	if bool(damage_info.get("blocked", false)):
		spawn_shield_deflect(hit_pos)
		return
	var is_ballistic: bool = String(damage_info.get("damage_type", "")).to_lower().contains("bullet")
	spawn_hit_impact(hit_pos, is_ballistic)


func _on_entity_consumed(
	consumer: Node,
	_victim_archetype: StringName,
	_disguise_id: StringName,
	_heal_amount: float,
	_was_stealth: bool,
	_web_node_id: StringName
) -> void:
	var pos: Vector3 = Vector3.ZERO
	if consumer is Node3D and is_instance_valid(consumer):
		pos = (consumer as Node3D).global_position + Vector3(0.0, 1.0, 0.0)
	spawn_consume_vortex(pos)


func _on_devastator_triggered(devastator_id: StringName, world_pos: Vector3, radius: float) -> void:
	spawn_devastator_groundspike(world_pos, maxf(radius, 8.0), devastator_id)


func _on_vehicle_destroyed(_vehicle: Node3D, world_pos: Vector3) -> void:
	spawn_vehicle_explosion(world_pos, 1.0)


func _on_landmark_destroyed(_landmark_id: StringName, _landmark_type: StringName, world_pos: Vector3) -> void:
	spawn_vehicle_explosion(world_pos, 1.45)


# --- Public Spawn APIs ---
func spawn_biomass_slash(world_pos: Vector3, forward_dir: Vector3, power_id: StringName, attack_type: StringName = &"light") -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(SLASH_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos
	var yaw: float = atan2(forward_dir.x, forward_dir.z)
	var is_heavy: bool = String(attack_type).to_lower().contains("heavy") or power_id == &"blade" or power_id == &"hammerfist"
	var tilt: float = deg_to_rad(-28.0 if is_heavy else 18.0)
	root.rotation = Vector3(tilt, yaw, deg_to_rad(12.0 if power_id == &"claws" else -16.0))

	var arc_mi: MeshInstance3D = root.get_node_or_null("SlashArc") as MeshInstance3D
	var arc_mat: StandardMaterial3D = StandardMaterial3D.new()
	arc_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	arc_mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	arc_mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	arc_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	arc_mat.albedo_texture = _tex_slash
	arc_mat.albedo_color = Color(0.95, 0.88, 0.86, 0.88)
	if arc_mi != null:
		arc_mi.material_override = arc_mat
		var arc_scale: float = 1.85 if power_id == &"blade" else (1.55 if power_id == &"whipfist" else 1.15)
		arc_mi.scale = Vector3(arc_scale, arc_scale * 0.72, 1.0)

	var flecks: GPUParticles3D = root.get_node_or_null("ChitinFlecks") as GPUParticles3D
	if flecks != null:
		_configure_sprite_particles(flecks, _tex_chitin, 20, 0.36, 0.26, 3.2, 8.2, Color(0.28, 0.04, 0.04, 0.94), Color(0.06, 0.04, 0.04, 0.0))

	spawn_counts["slash"] = int(spawn_counts["slash"]) + 1
	_active_entries.append({
		"type": "slash",
		"node": root,
		"elapsed": 0.0,
		"duration": 0.36,
		"mat": arc_mat,
	})
	return root


func spawn_hit_impact(world_pos: Vector3, is_ballistic: bool = false) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(MUZZLE_HIT_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos

	var mist: GPUParticles3D = root.get_node_or_null("ImpactBurst") as GPUParticles3D
	if mist != null:
		if is_ballistic:
			var spark_tex: Texture2D = _tex_ember if _tex_ember != null else _tex_muzzle
			_configure_sprite_particles(mist, spark_tex, 10, 0.14, 0.12, 4.5, 9.8, Color(1.25, 0.82, 0.36, 0.92), Color(0.55, 0.22, 0.06, 0.0), false, true)
			var b_proc: ParticleProcessMaterial = mist.process_material as ParticleProcessMaterial
			if b_proc != null:
				b_proc.emission_sphere_radius = 0.12
				b_proc.scale_min = 0.55
				b_proc.scale_max = 1.10
				b_proc.gravity = Vector3(0.0, -14.0, 0.0)
		else:
			_configure_sprite_particles(mist, _tex_blood, 18, 0.46, 0.72, 2.4, 6.4, Color(0.42, 0.04, 0.04, 0.88), Color(0.18, 0.02, 0.02, 0.0))

	var flash: OmniLight3D = root.get_node_or_null("HitFlash") as OmniLight3D
	if flash != null:
		flash.shadow_enabled = false
		flash.light_color = Color(1.0, 0.72, 0.36) if is_ballistic else Color(0.55, 0.12, 0.10)
		flash.light_energy = (1.8 if is_ballistic else 0.45) * (comfort_flash_scale if _comfort_mode_enabled else 1.0)

	spawn_counts["hit"] = int(spawn_counts["hit"]) + 1
	_active_entries.append({
		"type": "hit",
		"node": root,
		"elapsed": 0.0,
		"duration": 0.48,
		"flash": flash,
		"flash_base": flash.light_energy if flash != null else 0.0,
	})
	return root


func _get_soft_radial_fallback() -> Texture2D:
	# Strictly set_color(0) & set_color(1) BEFORE add_point per GODOT_PITFALLS #2
	var g: Gradient = Gradient.new()
	g.set_color(0, Color(1.0, 1.0, 1.0, 0.90))
	g.set_color(1, Color(1.0, 1.0, 1.0, 0.0))
	g.add_point(0.35, Color(1.0, 1.0, 1.0, 0.38))
	var gt: GradientTexture2D = GradientTexture2D.new()
	gt.gradient = g
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(0.5, 0.0)
	gt.width = 64
	gt.height = 64
	return gt


func spawn_shield_deflect(world_pos: Vector3) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(MUZZLE_HIT_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos

	var sparks: GPUParticles3D = root.get_node_or_null("ImpactBurst") as GPUParticles3D
	if sparks != null:
		var spark_tex: Texture2D = _tex_ember if _tex_ember != null else (_tex_muzzle if _tex_muzzle != null else _get_soft_radial_fallback())
		_configure_sprite_particles(sparks, spark_tex, 14, 0.22, 0.16, 6.2, 13.5, Color(1.50, 1.04, 0.42, 0.96), Color(0.65, 0.24, 0.04, 0.0), false, true)
		var s_proc: ParticleProcessMaterial = sparks.process_material as ParticleProcessMaterial
		if s_proc != null:
			s_proc.emission_sphere_radius = 0.16
			s_proc.scale_min = 0.50
			s_proc.scale_max = 1.15
			s_proc.gravity = Vector3(0.0, -14.0, 0.0)

	var flash: OmniLight3D = root.get_node_or_null("HitFlash") as OmniLight3D
	if flash != null:
		flash.shadow_enabled = false
		flash.light_color = Color(1.0, 0.78, 0.36)
		flash.light_energy = 2.2 * (comfort_flash_scale if _comfort_mode_enabled else 1.0)

	spawn_counts["shield_deflect"] = int(spawn_counts.get("shield_deflect", 0)) + 1
	_active_entries.append({
		"type": "hit",
		"node": root,
		"elapsed": 0.0,
		"duration": 0.38,
		"flash": flash,
		"flash_base": flash.light_energy if flash != null else 0.0,
	})
	return root


func spawn_wall_dust_puff(world_pos: Vector3, wall_normal: Vector3 = Vector3.ZERO) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = Node3D.new()
	root.name = "WallDustPuff"
	add_child(root)
	root.global_position = world_pos

	var puff: GPUParticles3D = GPUParticles3D.new()
	puff.name = "MasonryDustParticles"
	puff.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(puff)

	var dtex: Texture2D = _tex_dust if _tex_dust != null else _get_soft_radial_fallback()
	_configure_sprite_particles(puff, dtex, 8, 0.55, 0.76, 1.2, 3.0, Color(0.56, 0.54, 0.50, 0.38), Color(0.48, 0.46, 0.44, 0.0))
	var d_proc: ParticleProcessMaterial = puff.process_material as ParticleProcessMaterial
	if d_proc != null:
		d_proc.emission_sphere_radius = 0.22
		if wall_normal.length_squared() > 0.01:
			d_proc.direction = (wall_normal.normalized() * 0.75 + Vector3.UP * 0.65).normalized()
		else:
			d_proc.direction = Vector3(0.0, 0.85, 0.0)
		d_proc.spread = 58.0
		d_proc.gravity = Vector3(0.0, 0.65, 0.0)
		d_proc.scale_min = 0.65
		d_proc.scale_max = 1.25

	spawn_counts["wall_dust"] = int(spawn_counts.get("wall_dust", 0)) + 1
	_active_entries.append({
		"type": "wall_dust",
		"node": root,
		"elapsed": 0.0,
		"duration": 0.62,
	})
	return root


func spawn_consume_vortex(world_pos: Vector3) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(CONSUME_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos

	var tendrils: GPUParticles3D = root.get_node_or_null("BiomassSwirl") as GPUParticles3D
	if tendrils != null:
		_configure_sprite_particles(tendrils, _tex_chitin, 36, 0.72, 0.52, 2.2, 5.4, Color(0.32, 0.035, 0.035, 0.92), Color(0.05, 0.02, 0.02, 0.0), true)

	var mist: GPUParticles3D = root.get_node_or_null("CrimsonMist") as GPUParticles3D
	if mist != null:
		_configure_sprite_particles(mist, _tex_blood, 24, 0.80, 1.25, 1.2, 3.2, Color(0.38, 0.035, 0.035, 0.78), Color(0.14, 0.025, 0.025, 0.0))

	spawn_counts["consume"] = int(spawn_counts["consume"]) + 1
	_active_entries.append({
		"type": "consume",
		"node": root,
		"elapsed": 0.0,
		"duration": 0.92,
	})
	return root


func spawn_vehicle_explosion(world_pos: Vector3, scale_mul: float = 1.0) -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(EXPLOSION_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos

	var s: float = clampf(scale_mul, 0.5, 2.2)
	var fire: GPUParticles3D = root.get_node_or_null("FireballParticles") as GPUParticles3D
	if fire != null:
		_configure_sprite_particles(fire, _tex_fire, 32, 0.96, 3.2 * s, 3.8 * s, 10.2 * s, Color(1.45, 0.92, 0.44, 0.96), Color(0.24, 0.06, 0.02, 0.0), false, true)
		var f_proc: ParticleProcessMaterial = fire.process_material as ParticleProcessMaterial
		if f_proc != null:
			f_proc.gravity = Vector3(0.0, 3.4, 0.0)

	var smoke: GPUParticles3D = root.get_node_or_null("SmokePlumeParticles") as GPUParticles3D
	if smoke != null:
		_configure_sprite_particles(smoke, _tex_smoke, 44, 2.9, 4.4 * s, 2.4 * s, 8.0 * s, Color(0.10, 0.095, 0.09, 0.88), Color(0.22, 0.21, 0.20, 0.0))
		var sm_proc: ParticleProcessMaterial = smoke.process_material as ParticleProcessMaterial
		if sm_proc != null:
			sm_proc.gravity = Vector3(0.35, 3.8, -0.25)

	var embers: GPUParticles3D = root.get_node_or_null("EmberParticles") as GPUParticles3D
	if embers != null and _tex_ember != null:
		_configure_sprite_particles(embers, _tex_ember, 28, 1.65, 0.34 * s, 5.5 * s, 14.5 * s, Color(1.4, 0.78, 0.24, 0.95), Color(0.45, 0.12, 0.02, 0.0), false, true)
		var e_proc: ParticleProcessMaterial = embers.process_material as ParticleProcessMaterial
		if e_proc != null:
			e_proc.gravity = Vector3(0.0, -7.5, 0.0)

	var scorch: Decal = root.get_node_or_null("ScorchDecal") as Decal
	if scorch != null:
		scorch.cull_mask = 2
		scorch.size = Vector3(8.5 * s, 2.4, 8.5 * s)
		if ResourceLoader.exists("res://assets/textures/custom/crater_decal_albedo.png"):
			scorch.texture_albedo = load("res://assets/textures/custom/crater_decal_albedo.png")

	var flash: OmniLight3D = root.get_node_or_null("ExplosionFlash") as OmniLight3D
	if flash != null:
		flash.shadow_enabled = false
		flash.light_color = Color(1.0, 0.62, 0.24)
		flash.light_energy = 4.6 * s * (comfort_flash_scale if _comfort_mode_enabled else 1.0)
		flash.omni_range = 20.0 * s

	spawn_counts["explosion"] = int(spawn_counts["explosion"]) + 1
	_active_entries.append({
		"type": "explosion",
		"node": root,
		"elapsed": 0.0,
		"duration": 3.6,
		"flash": flash,
		"flash_base": flash.light_energy if flash != null else 0.0,
		"scorch": scorch,
	})
	return root


func spawn_devastator_groundspike(world_pos: Vector3, radius: float = 10.0, _devastator_id: StringName = &"groundspike") -> Node3D:
	_enforce_pool_cap()
	var root: Node3D = _instantiate_vfx_scene(DEVASTATOR_SCENE_PATH)
	add_child(root)
	root.global_position = world_pos

	var spike_holder: Node3D = root.get_node_or_null("SpikeRings") as Node3D
	var obsidian_mat: ShaderMaterial = ShaderMaterial.new()
	obsidian_mat.shader = SPIKE_OBSIDIAN_SHADER
	obsidian_mat.set_shader_parameter("erupt_progress", 0.001)
	obsidian_mat.set_shader_parameter("wetness", 0.94)

	if spike_holder != null and ResourceLoader.exists(GROUNDSPIKE_GLB_PATH):
		var packed: PackedScene = ResourceLoader.load(GROUNDSPIKE_GLB_PATH) as PackedScene
		if packed != null:
			# Mount central spire cluster + 4 radial satellite clusters (heavy_land_spikes.jpg!)
			var ring_offsets: Array[Vector3] = [
				Vector3.ZERO,
				Vector3(radius * 0.42, 0.0, 0.0),
				Vector3(-radius * 0.42, 0.0, 0.0),
				Vector3(0.0, 0.0, radius * 0.42),
				Vector3(0.0, 0.0, -radius * 0.42),
			]
			for i: int in range(ring_offsets.size()):
				var raw: Node = packed.instantiate()
				var cleaned: Node = DropinAssetLoader.strip_colliders_safe(raw)
				var c3: Node3D = cleaned as Node3D
				if c3 != null:
					c3.position = ring_offsets[i]
					c3.rotation.y = float(i) * 1.25
					var s_f: float = 1.32 if i == 0 else 0.92
					c3.scale = Vector3(s_f, s_f, s_f)
					_apply_shader_recursive(c3, obsidian_mat)
					spike_holder.add_child(c3)

	var dust: GPUParticles3D = root.get_node_or_null("DevastatorDust") as GPUParticles3D
	if dust != null:
		_configure_sprite_particles(dust, _tex_dust, 50, 2.2, 3.4, 4.5, 11.2, Color(0.32, 0.31, 0.29, 0.40), Color(0.38, 0.37, 0.35, 0.0))

	var fireball: GPUParticles3D = root.get_node_or_null("DevastatorFireball") as GPUParticles3D
	if fireball != null:
		_configure_sprite_particles(fireball, _tex_fire, 30, 1.0, 4.0, 5.2, 13.0, Color(1.5, 1.05, 0.56, 0.94), Color(0.26, 0.06, 0.02, 0.0), false, true)
		var df_proc: ParticleProcessMaterial = fireball.process_material as ParticleProcessMaterial
		if df_proc != null:
			df_proc.direction = Vector3(0.0, 1.0, 0.0)
			df_proc.spread = 32.0
			df_proc.gravity = Vector3(0.0, 3.2, 0.0)

	var smoke_plume: GPUParticles3D = root.get_node_or_null("DevastatorSmokePlume") as GPUParticles3D
	if smoke_plume != null:
		_configure_sprite_particles(smoke_plume, _tex_smoke, 36, 2.8, 4.4, 4.8, 12.2, Color(0.14, 0.135, 0.13, 0.46), Color(0.26, 0.25, 0.23, 0.0))
		var ds_proc: ParticleProcessMaterial = smoke_plume.process_material as ParticleProcessMaterial
		if ds_proc != null:
			ds_proc.direction = Vector3(0.0, 1.0, 0.0)
			ds_proc.spread = 40.0
			ds_proc.gravity = Vector3(0.35, 3.0, -0.25)

	var flash: OmniLight3D = root.get_node_or_null("DevastatorFlash") as OmniLight3D
	if flash != null:
		flash.shadow_enabled = false
		flash.light_color = Color(1.0, 0.64, 0.24)
		flash.light_energy = 5.2 * (comfort_flash_scale if _comfort_mode_enabled else 1.0)
		flash.omni_range = maxf(radius * 2.2, 20.0)

	var crater: Decal = root.get_node_or_null("DevastatorCrater") as Decal
	if crater != null:
		crater.cull_mask = 2
		crater.size = Vector3(radius * 1.9, 2.6, radius * 1.9)
		if ResourceLoader.exists("res://assets/textures/custom/crater_decal_albedo.png"):
			crater.texture_albedo = load("res://assets/textures/custom/crater_decal_albedo.png")
		if ResourceLoader.exists("res://assets/textures/custom/crater_decal_normal.png"):
			crater.texture_normal = load("res://assets/textures/custom/crater_decal_normal.png")

	spawn_counts["devastator"] = int(spawn_counts["devastator"]) + 1
	_active_entries.append({
		"type": "devastator",
		"node": root,
		"elapsed": 0.0,
		"duration": 4.2,
		"obsidian_mat": obsidian_mat,
		"spike_holder": spike_holder,
		"crater": crater,
		"flash": flash,
		"flash_base": flash.light_energy if flash != null else 0.0,
	})
	return root


func _apply_shader_recursive(node: Node, mat: ShaderMaterial) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node as MeshInstance3D
		mi.material_override = mat
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	for child: Node in node.get_children():
		_apply_shader_recursive(child, mat)


func _configure_sprite_particles(
	gp: GPUParticles3D,
	tex: Texture2D,
	amount: int,
	lifetime: float,
	quad_size: float,
	vel_min: float,
	vel_max: float,
	col_start: Color,
	col_end: Color,
	orbit_inward: bool = false,
	additive: bool = false
) -> void:
	var quad: QuadMesh = QuadMesh.new()
	quad.size = Vector2(quad_size, quad_size)
	var mat: StandardMaterial3D = StandardMaterial3D.new()
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	if additive:
		mat.blend_mode = BaseMaterial3D.BLEND_MODE_ADD
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.billboard_keep_scale = true
	mat.proximity_fade_enabled = true
	mat.proximity_fade_distance = 1.4
	mat.albedo_texture = tex
	mat.albedo_color = Color.WHITE
	mat.vertex_color_use_as_albedo = true
	quad.material = mat

	var proc: ParticleProcessMaterial = ParticleProcessMaterial.new()
	proc.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	proc.emission_sphere_radius = 1.15 if orbit_inward else 0.55
	proc.direction = Vector3(0.0, 0.78, 0.0)
	proc.spread = 82.0
	proc.initial_velocity_min = vel_min
	proc.initial_velocity_max = vel_max
	proc.damping_min = 2.0
	proc.damping_max = 3.8
	proc.gravity = Vector3(0.0, -4.5 if not orbit_inward else 0.5, 0.0)
	proc.angle_min = -180.0
	proc.angle_max = 180.0
	proc.angular_velocity_min = -55.0
	proc.angular_velocity_max = 55.0
	if orbit_inward:
		proc.radial_accel_min = -14.0
		proc.radial_accel_max = -8.0
		proc.tangential_accel_min = 6.0
		proc.tangential_accel_max = 12.0
	proc.scale_min = 0.72
	proc.scale_max = 1.65

	# Strictly set_color(0) & set_color(1) BEFORE add_point per GODOT_PITFALLS #2
	var grad: Gradient = Gradient.new()
	grad.set_color(0, col_start)
	grad.set_color(1, col_end)
	grad.add_point(0.35, col_start.lerp(col_end, 0.25))
	var gtex: GradientTexture1D = GradientTexture1D.new()
	gtex.gradient = grad
	proc.color_ramp = gtex

	gp.amount = amount
	gp.lifetime = lifetime
	gp.one_shot = true
	gp.explosiveness = 0.88 if not orbit_inward else 0.55
	gp.process_material = proc
	gp.draw_pass_1 = quad
	gp.restart()
	gp.emitting = true


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	if _current_player_state == &"WallSprintState":
		_wall_dust_timer -= dt
		if _wall_dust_timer <= 0.0:
			_wall_dust_timer = maxf(wall_dust_interval_sec, 0.05)
			var n_off: Vector3 = -_wall_normal.normalized() * 0.32 if _wall_normal.length_squared() > 0.01 else Vector3.ZERO
			spawn_wall_dust_puff(_player_pos + Vector3(0.0, 0.25, 0.0) + n_off, _wall_normal)

	var i: int = _active_entries.size() - 1
	while i >= 0:
		var entry: Dictionary = _active_entries[i]
		var n: Node3D = entry.get("node", null) as Node3D
		if not is_instance_valid(n):
			_active_entries.remove_at(i)
			i -= 1
			continue

		var elapsed: float = float(entry["elapsed"]) + dt
		var duration: float = maxf(float(entry["duration"]), 0.05)
		entry["elapsed"] = elapsed
		var t: float = clampf(elapsed / duration, 0.0, 1.0)
		var vtype: String = String(entry["type"])

		if vtype == "slash":
			var mat: StandardMaterial3D = entry.get("mat", null) as StandardMaterial3D
			if mat != null:
				mat.albedo_color.a = (1.0 - t * t) * 0.88
			n.scale = Vector3.ONE * lerpf(0.82, 1.24, ease(t, 0.35))
		elif vtype == "hit" or vtype == "explosion":
			var flash: OmniLight3D = entry.get("flash", null) as OmniLight3D
			if flash != null and is_instance_valid(flash):
				var ft: float = clampf(1.0 - elapsed / (0.34 if vtype == "explosion" else 0.14), 0.0, 1.0)
				flash.light_energy = float(entry.get("flash_base", 0.0)) * ft * ft
			var scorch: Decal = entry.get("scorch", null) as Decal
			if scorch != null and is_instance_valid(scorch):
				var sf: float = clampf((elapsed - (duration - 1.2)) / 1.2, 0.0, 1.0)
				scorch.modulate = Color(1.0, 1.0, 1.0, 1.0 - sf)
		elif vtype == "devastator":
			var pop: float = 0.0
			if elapsed < 0.14:
				pop = ease(clampf(elapsed / 0.14, 0.0, 1.0), 0.28)
			elif elapsed < duration - 1.2:
				pop = 1.0
			else:
				var rt: float = clampf((elapsed - (duration - 1.2)) / 1.2, 0.0, 1.0)
				pop = 1.0 - rt * rt
			var omat: ShaderMaterial = entry.get("obsidian_mat", null) as ShaderMaterial
			if omat != null:
				omat.set_shader_parameter("erupt_progress", maxf(pop, 0.001))
			var holder: Node3D = entry.get("spike_holder", null) as Node3D
			if holder != null and is_instance_valid(holder):
				holder.visible = pop > 0.01
			var dflash: OmniLight3D = entry.get("flash", null) as OmniLight3D
			if dflash != null and is_instance_valid(dflash):
				var dft: float = clampf(1.0 - elapsed / 0.45, 0.0, 1.0)
				dflash.light_energy = float(entry.get("flash_base", 0.0)) * dft * dft
			var crater: Decal = entry.get("crater", null) as Decal
			if crater != null and is_instance_valid(crater):
				var cf: float = clampf((elapsed - (duration - 1.4)) / 1.4, 0.0, 1.0)
				crater.modulate = Color(1.0, 1.0, 1.0, 1.0 - cf)

		if elapsed >= duration:
			n.queue_free()
			_active_entries.remove_at(i)
		i -= 1
