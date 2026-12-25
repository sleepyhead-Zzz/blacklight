extends TestSuiteBase

## Regression tests for confirmed empirical failures from Gate 2 challenge:
##   1. GrabState.throw_held_object() 3-arg call vs CivilianTrafficCar.throw_with_velocity(launch_vel) 1-arg signature
##   2. GrabState.enter(auto_consume=true) at dist <= 2.5m triggering synchronous StateMachine.transition_to()
##      inside enter(), emitting out-of-order/duplicate player_state_changed signals.


class MockAutoConsumeVictim extends CharacterBody3D:
	var consumed: bool = false

	func _ready() -> void:
		collision_layer = 4
		collision_mask = 1
		add_to_group(&"consumable")
		var col := CollisionShape3D.new()
		var cap := CapsuleShape3D.new()
		cap.radius = 0.4
		cap.height = 1.8
		col.shape = cap
		col.position = Vector3(0.0, 0.9, 0.0)
		add_child(col)

	func can_be_consumed() -> bool:
		return not consumed

	func is_dead() -> bool:
		return consumed

	func get_consume_data() -> Dictionary:
		return {
			"archetype_id": &"blackwatch_trooper",
			"disguise_id": &"blackwatch_trooper",
			"faction": &"blackwatch",
			"heal_amount": 25.0,
			"critical_mass_gain": 0.2,
			"ep_reward": 100,
			"web_node_id": &"",
		}

	func begin_consume_grapple(_consumer: Node3D) -> void:
		pass

	func cancel_consume_grapple() -> void:
		pass

	func finish_consumed() -> void:
		consumed = true


var _arena: Node3D = null
var _player: Player = null


func suite_name() -> String:
	return "prototype_parity_regressions"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	_setup_arena()
	if _player == null:
		assert_true(false, "Regressions: Instantiate Player in test arena")
		return

	await step_physics(6)

	await _test_grab_throw_civilian_traffic_car()
	await _test_grab_auto_consume_close_range_transition_order()

	await _teardown_arena()
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _setup_arena() -> void:
	_arena = Node3D.new()
	_arena.name = "ParityRegressionsArena"
	add_child(_arena)

	var floor_body := StaticBody3D.new()
	floor_body.name = "TestFloor"
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var floor_col := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(120.0, 2.0, 120.0)
	floor_col.shape = floor_box
	floor_col.position = Vector3(0.0, -1.0, 0.0)
	floor_body.add_child(floor_col)
	_arena.add_child(floor_body)

	var player_scene: PackedScene = ResourceLoader.load("res://scenes/player.tscn") as PackedScene
	if player_scene != null:
		_player = player_scene.instantiate() as Player
		_player.capture_mouse_on_ready = false
		_player.position = Vector3(0.0, 0.05, 0.0)
		_arena.add_child(_player)


func _teardown_arena() -> void:
	release_all_inputs()
	if _arena != null and is_instance_valid(_arena):
		_arena.queue_free()
		_arena = null
		_player = null
	await get_tree().process_frame
	await get_tree().physics_frame


func _reset_player(pos: Vector3, yaw: float = 0.0) -> void:
	release_all_inputs()
	_player.velocity = Vector3.ZERO
	_player.global_position = pos
	_player.body_pivot.rotation = Vector3(0.0, yaw, 0.0)
	_player.camera_pivot.rotation = Vector3(deg_to_rad(_player.config.camera_initial_pitch_deg), yaw, 0.0)
	_player._camera_pitch = _player.camera_pivot.rotation.x
	_player.reset_visual_pose()
	_player.reset_camera_offset()
	_player.set_comfort_mode(false)
	_player.health_component.reset_vitals()
	_player.power_component.unlock_all_powers()
	_player.power_component.equip_power(&"defensive", &"none")
	_player.power_component.select_power(&"fists")
	_player.state_machine.transition_to(&"IdleState")
	await step_physics(3)


func _test_grab_throw_civilian_traffic_car() -> void:
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)

	var car_scene: PackedScene = ResourceLoader.load("res://scenes/vehicles/nyc_traffic_car.tscn") as PackedScene
	assert_true(car_scene != null, "Regressions: Load nyc_traffic_car.tscn")
	if car_scene == null:
		return

	var car: CivilianTrafficCar = car_scene.instantiate() as CivilianTrafficCar
	car.traffic_enabled = false
	car.position = Vector3(0.0, 0.05, -2.0)
	_arena.add_child(car)
	await step_physics(3)

	var found: Node3D = _player.find_nearest_grabbable()
	_player.state_machine.transition_to(&"GrabState", {"target": car})
	await step_physics(2)

	var grab_st: GrabState = _player.state_machine.current_state as GrabState
	var was_grabbed: bool = grab_st != null and car.is_grabbed()
	var launch_vel: Vector3 = grab_st.throw_held_object() if grab_st != null else Vector3.ZERO
	await step_physics(3)

	var post_state: StringName = _player.state_machine.get_current_state_name()
	var still_grabbed: bool = car.is_grabbed()
	var in_flight: bool = car.is_thrown_in_flight()
	var car_layer: int = car.collision_layer
	var car_mask: int = car.collision_mask
	var layer_restored: bool = car_layer == 32 and car_mask == 1

	car.queue_free()
	await step_physics(2)

	assert_true(
		found == car
		and was_grabbed
		and launch_vel.length() > 10.0
		and post_state != &"GrabState"
		and not still_grabbed
		and in_flight
		and layer_restored,
		"Regressions: GrabState throws CivilianTrafficCar cleanly, exits GrabState, and restores Layer 6 collision",
		"found=%s grabbed=%s vel=%s state=%s still_grabbed=%s in_flight=%s layer=%d/%d" % [
			str(found == car), str(was_grabbed), str(launch_vel), String(post_state),
			str(still_grabbed), str(in_flight), car_layer, car_mask
		]
	)


func _test_grab_auto_consume_close_range_transition_order() -> void:
	await _reset_player(Vector3(0.0, 0.05, 0.0), 0.0)

	var victim := MockAutoConsumeVictim.new()
	victim.position = Vector3(0.0, 0.05, -1.8)
	_arena.add_child(victim)
	await step_physics(2)

	var transitions: Array[Dictionary] = []
	var on_state_changed: Callable = func(prev_st: StringName, curr_st: StringName) -> void:
		transitions.append({"prev": prev_st, "curr": curr_st})

	var bus: GameEventBus = GameEventBus.instance
	bus.player_state_changed.connect(on_state_changed)
	_player.state_machine.transition_to(&"GrabState", {"target": victim, "auto_consume": true})
	await step_physics(1)
	bus.player_state_changed.disconnect(on_state_changed)

	var actual_state: StringName = _player.state_machine.get_current_state_name()
	var exact_sequence_ok: bool = (
		transitions.size() == 2
		and transitions[0]["prev"] == &"IdleState"
		and transitions[0]["curr"] == &"GrabState"
		and transitions[1]["prev"] == &"GrabState"
		and transitions[1]["curr"] == &"ConsumeState"
	)

	# Reset back to IdleState and clean up victim
	_player.state_machine.transition_to(&"IdleState")
	victim.queue_free()
	await step_physics(2)

	assert_true(
		actual_state == &"ConsumeState"
		and exact_sequence_ok,
		"Regressions: GrabState.enter(auto_consume=true) <=2.5m emits exact causal sequence [IdleState->GrabState, GrabState->ConsumeState]",
		"actual=%s exact=%s transitions=%s" % [
			String(actual_state), str(exact_sequence_ok), str(transitions)
		]
	)
