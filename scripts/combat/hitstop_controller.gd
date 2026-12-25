class_name HitstopController
extends Node

## Local non-blocking combat hitstop controller.
## Tracks per-hit freeze timers for combat states/animations without mutating global Engine.time_scale,
## keeping third-person camera orbit and anti-motion-sickness smoothing silky at all times.

@export var max_hitstop_sec: float = 0.14

var _remaining_sec: float = 0.0
var _frozen_actors: Dictionary = {}
var hitstop_trigger_count: int = 0


func _ready() -> void:
	if GameEventBus.instance != null and not GameEventBus.instance.hitstop_requested.is_connected(_on_hitstop_requested):
		GameEventBus.instance.hitstop_requested.connect(_on_hitstop_requested)


func _exit_tree() -> void:
	if GameEventBus.instance != null and GameEventBus.instance.hitstop_requested.is_connected(_on_hitstop_requested):
		GameEventBus.instance.hitstop_requested.disconnect(_on_hitstop_requested)


func _on_hitstop_requested(duration: float, actors: Array) -> void:
	trigger(duration, actors)


func trigger(duration: float, actors: Array = []) -> void:
	var clamped: float = clampf(duration, 0.0, max_hitstop_sec)
	if clamped <= 0.0001:
		return
	_remaining_sec = maxf(_remaining_sec, clamped)
	hitstop_trigger_count += 1
	for actor: Variant in actors:
		if actor is Object and is_instance_valid(actor):
			var aid: int = (actor as Object).get_instance_id()
			var prev: float = float(_frozen_actors.get(aid, 0.0))
			_frozen_actors[aid] = maxf(prev, clamped)


func _physics_process(delta: float) -> void:
	if _remaining_sec > 0.0:
		_remaining_sec = maxf(_remaining_sec - delta, 0.0)
	if not _frozen_actors.is_empty():
		var expired: Array[int] = []
		for aid_v: Variant in _frozen_actors.keys():
			var aid: int = int(aid_v)
			var next_t: float = float(_frozen_actors[aid]) - delta
			if next_t <= 0.0:
				expired.append(aid)
			else:
				_frozen_actors[aid] = next_t
		for aid: int in expired:
			_frozen_actors.erase(aid)


func is_active() -> bool:
	return _remaining_sec > 0.0


func is_actor_frozen(actor: Object) -> bool:
	if actor == null or not is_instance_valid(actor):
		return false
	return _frozen_actors.has(actor.get_instance_id())


func get_remaining() -> float:
	return _remaining_sec


func clear() -> void:
	_remaining_sec = 0.0
	_frozen_actors.clear()
