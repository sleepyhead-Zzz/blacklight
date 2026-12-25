class_name TrainingDummy
extends CharacterBody3D

## Layer 3 (Enemy) combat & consume validation actor implementing all frozen duck-typed interfaces:
## "damageable" (apply_damage, get_health_ratio, is_dead, get_faction) and
## "consumable" (can_be_consumed, get_consume_data, begin_consume_grapple, finish_consumed).

@export var max_hp: float = 100.0
@export var armor_mitigation: float = 0.0
@export var faction: StringName = &"blackwatch"
@export var archetype_id: StringName = &"training_dummy"
@export var disguise_id: StringName = &"blackwatch_trooper"
@export var ep_reward: int = 150
@export var consume_heal: float = 40.0
@export var stun_hp_ratio: float = 0.35
@export var gravity: float = 24.0

var current_hp: float = 100.0
var total_hits_received: int = 0
var last_damage_info: Dictionary = {}
var _is_dead: bool = false
var _is_grappled: bool = false
var _knockback_vel: Vector3 = Vector3.ZERO


func _ready() -> void:
	current_hp = max_hp
	collision_layer = 4 # Layer 3: Enemy
	collision_mask = 1 # Layer 1: World
	add_to_group(&"damageable")
	add_to_group(&"consumable")
	add_to_group(&"enemy")


func _physics_process(delta: float) -> void:
	if _is_grappled or _is_dead:
		return
	if not is_on_floor():
		velocity.y = maxf(velocity.y - gravity * delta, -40.0)
	else:
		velocity.y = 0.0
	velocity.x = _knockback_vel.x
	velocity.z = _knockback_vel.z
	_knockback_vel = _knockback_vel.move_toward(Vector3.ZERO, 24.0 * delta)
	move_and_slide()


func apply_damage(info: DamageInfo) -> void:
	if info == null or _is_dead:
		return
	var eff_mitigation: float = clampf(armor_mitigation * (1.0 - info.armor_pierce), 0.0, 0.9)
	var final_amount: float = maxf(info.amount * (1.0 - eff_mitigation), 0.0)
	current_hp = maxf(current_hp - final_amount, 0.0)
	total_hits_received += 1
	last_damage_info = info.to_dict()
	last_damage_info["final_amount"] = final_amount

	if info.knockback_impulse.length_squared() > 0.001:
		_knockback_vel = Vector3(info.knockback_impulse.x, 0.0, info.knockback_impulse.z)
		if info.knockback_impulse.y > 0.1 and is_on_floor():
			velocity.y = minf(info.knockback_impulse.y, 12.0)

	if GameEventBus.instance != null:
		GameEventBus.instance.damage_dealt.emit(self, last_damage_info)

	if current_hp <= 0.0:
		_die(info.source)


func _die(killer: Node) -> void:
	if _is_dead:
		return
	_is_dead = true
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.add_ep(ep_reward)
		BlacklightGameState.instance.increment_stat("kills", 1)
	if GameEventBus.instance != null:
		GameEventBus.instance.entity_killed.emit(self, killer, archetype_id, ep_reward, global_position)


func get_health_ratio() -> float:
	return clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)


func is_dead() -> bool:
	return _is_dead


func get_faction() -> StringName:
	return faction


func can_be_consumed() -> bool:
	return not _is_dead and not _is_grappled


func get_consume_data() -> Dictionary:
	return {
		"display_name": "Training Target",
		"archetype_id": archetype_id,
		"faction": faction,
		"disguise_id": disguise_id,
		"model_path": "res://assets/remodeled/characters/blackwatch/blackwatch_trooper.glb",
		"heal_amount": consume_heal,
		"ep_reward": ep_reward,
		"web_node_id": &"",
		"is_commander": false,
	}


func begin_consume_grapple(_consumer: Node3D) -> void:
	_is_grappled = true
	velocity = Vector3.ZERO
	_knockback_vel = Vector3.ZERO


func finish_consumed() -> void:
	_is_grappled = false
	_is_dead = true
	current_hp = 0.0
	queue_free()
