class_name AiProjectile
extends Area3D

## Layer 5 (EnemyHitbox, bit 16) ballistic projectile fired by Blackwatch & hostile AI units.
## Masks World | Player | Enemy (1 | 2 | 4 = 7) so Blackwatch & Infected engage in real crossfire!
## Uses swept raycast per physics frame + Area3D overlap to prevent high-speed tunneling.

const LAYER_ENEMY_HITBOX: int = 16
const MASK_WORLD_PLAYER_ENEMY: int = 1 | 2 | 4

@export var speed: float = 42.0
@export var damage: float = 8.0
@export var armor_pierce: float = 0.15
@export var knockback_strength: float = 3.5
@export var max_lifetime: float = 2.4
@export var damage_type: StringName = &"bullet"

var direction: Vector3 = Vector3.FORWARD
var source_actor: Node = null
var source_faction: StringName = FactionComponent.FACTION_BLACKWATCH

var _elapsed: float = 0.0
var _consumed: bool = false


func _ready() -> void:
	collision_layer = LAYER_ENEMY_HITBOX
	collision_mask = MASK_WORLD_PLAYER_ENEMY
	monitoring = true
	monitorable = false
	_ensure_collision_and_visual()
	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	if not area_entered.is_connected(_on_area_entered):
		area_entered.connect(_on_area_entered)


func launch(
	origin: Vector3,
	dir: Vector3,
	p_source: Node,
	p_faction: StringName,
	p_damage: float,
	p_speed: float = 42.0,
	p_armor_pierce: float = 0.15,
	p_knockback: float = 3.5,
	p_damage_type: StringName = &"bullet"
) -> void:
	source_actor = p_source
	source_faction = p_faction
	damage = maxf(p_damage, 0.0)
	speed = maxf(p_speed, 5.0)
	armor_pierce = clampf(p_armor_pierce, 0.0, 1.0)
	knockback_strength = maxf(p_knockback, 0.0)
	damage_type = p_damage_type
	direction = dir.normalized() if dir.length_squared() > 0.0001 else Vector3.FORWARD
	global_position = origin
	if direction.length_squared() > 0.0001 and absf(direction.dot(Vector3.UP)) < 0.99:
		look_at(origin + direction, Vector3.UP)


func _ensure_collision_and_visual() -> void:
	if get_node_or_null("CollisionShape3D") == null:
		var col := CollisionShape3D.new()
		col.name = "CollisionShape3D"
		var sphere := SphereShape3D.new()
		sphere.radius = 0.12
		col.shape = sphere
		add_child(col)

	if get_node_or_null("TracerVisual") == null:
		var mi := MeshInstance3D.new()
		mi.name = "TracerVisual"
		var mesh_box := BoxMesh.new()
		mesh_box.size = Vector3(0.035, 0.035, 0.45)
		mi.mesh = mesh_box
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color(0.95, 0.80, 0.48, 1.0)
		mat.emission_enabled = true
		mat.emission = Color(0.96, 0.72, 0.34, 1.0)
		mat.emission_energy_multiplier = 1.15
		mat.roughness = 0.35
		mi.material_override = mat
		add_child(mi)


func _physics_process(delta: float) -> void:
	if _consumed:
		return
	_elapsed += delta
	if _elapsed >= max_lifetime:
		_consumed = true
		queue_free()
		return

	var start_pos: Vector3 = global_position
	var step_vec: Vector3 = direction * speed * delta
	var end_pos: Vector3 = start_pos + step_vec

	var world: World3D = get_world_3d()
	if world != null and world.direct_space_state != null:
		var query := PhysicsRayQueryParameters3D.create(start_pos, end_pos, MASK_WORLD_PLAYER_ENEMY)
		var exclude_rids: Array[RID] = [get_rid()]
		if source_actor is CollisionObject3D and is_instance_valid(source_actor):
			exclude_rids.append((source_actor as CollisionObject3D).get_rid())
		query.exclude = exclude_rids
		var hit: Dictionary = world.direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			var collider_v: Variant = hit.get("collider", null)
			var hit_pos: Vector3 = hit.get("position", end_pos) as Vector3
			global_position = hit_pos
			if collider_v is Node:
				if _try_handle_impact(collider_v as Node, hit_pos):
					return

	global_position = end_pos


func _on_body_entered(body: Node3D) -> void:
	if _consumed or body == null:
		return
	_try_handle_impact(body, global_position)


func _on_area_entered(area: Area3D) -> void:
	if _consumed or area == null:
		return
	var owner_target: Node = _resolve_damageable_node(area)
	if owner_target != null:
		_try_handle_impact(owner_target, global_position)


func _try_handle_impact(hit_node: Node, hit_pos: Vector3) -> bool:
	if _consumed or hit_node == null or not is_instance_valid(hit_node):
		return false
	if hit_node == source_actor:
		return false

	var damageable: Node = _resolve_damageable_node(hit_node)
	if damageable != null:
		if damageable == source_actor:
			return false
		# Prevent same-faction friendly fire between squadmates.
		var target_faction: StringName = FactionComponent.get_entity_faction(damageable)
		if target_faction == source_faction and source_faction != FactionComponent.FACTION_NEUTRAL:
			return false
		var kb: Vector3 = direction * knockback_strength
		var info: DamageInfo = DamageInfo.create(
			damage,
			source_actor,
			source_faction,
			hit_pos,
			kb,
			damage_type,
			armor_pierce,
			0.0
		)
		damageable.call("apply_damage", info)
		_consumed = true
		queue_free()
		return true

	# Static World geometry absorbs the round.
	if hit_node is StaticBody3D:
		_consumed = true
		queue_free()
		return true

	return false


static func _resolve_damageable_node(node: Node) -> Node:
	var cur: Node = node
	var depth: int = 0
	while cur != null and depth < 4:
		if cur.has_method("apply_damage"):
			return cur
		cur = cur.get_parent()
		depth += 1
	return null
