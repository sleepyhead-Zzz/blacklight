class_name DamageInfo
extends RefCounted

## Typed payload describing a single damage instance across Player, AI, Vehicles, and Landmarks.

var amount: float = 0.0
var source: Node = null
var source_faction: StringName = &"neutral"
var hit_position: Vector3 = Vector3.ZERO
var knockback_impulse: Vector3 = Vector3.ZERO
var damage_type: StringName = &"blunt"
var armor_pierce: float = 0.0
var hitstop_duration: float = 0.0


static func create(
	p_amount: float,
	p_source: Node = null,
	p_source_faction: StringName = &"neutral",
	p_hit_position: Vector3 = Vector3.ZERO,
	p_knockback_impulse: Vector3 = Vector3.ZERO,
	p_damage_type: StringName = &"blunt",
	p_armor_pierce: float = 0.0,
	p_hitstop_duration: float = 0.0
) -> DamageInfo:
	var info := DamageInfo.new()
	info.amount = maxf(p_amount, 0.0)
	info.source = p_source
	info.source_faction = p_source_faction
	info.hit_position = p_hit_position
	info.knockback_impulse = p_knockback_impulse
	info.damage_type = p_damage_type
	info.armor_pierce = clampf(p_armor_pierce, 0.0, 1.0)
	info.hitstop_duration = maxf(p_hitstop_duration, 0.0)
	return info


func to_dict() -> Dictionary:
	return {
		"amount": amount,
		"source": source,
		"source_faction": source_faction,
		"hit_position": hit_position,
		"knockback_impulse": knockback_impulse,
		"damage_type": damage_type,
		"armor_pierce": armor_pierce,
		"hitstop_duration": hitstop_duration,
	}


static func from_dict(data: Dictionary) -> DamageInfo:
	var info := DamageInfo.new()
	info.amount = maxf(float(data.get("amount", 0.0)), 0.0)
	var src_v: Variant = data.get("source", null)
	if src_v is Node:
		info.source = src_v as Node
	info.source_faction = StringName(str(data.get("source_faction", "neutral")))
	var hp_v: Variant = data.get("hit_position", Vector3.ZERO)
	if hp_v is Vector3:
		info.hit_position = hp_v as Vector3
	var kb_v: Variant = data.get("knockback_impulse", Vector3.ZERO)
	if kb_v is Vector3:
		info.knockback_impulse = kb_v as Vector3
	info.damage_type = StringName(str(data.get("damage_type", "blunt")))
	info.armor_pierce = clampf(float(data.get("armor_pierce", 0.0)), 0.0, 1.0)
	info.hitstop_duration = maxf(float(data.get("hitstop_duration", 0.0)), 0.0)
	return info
