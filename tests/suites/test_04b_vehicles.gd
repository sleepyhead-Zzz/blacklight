extends TestSuiteBase

## Track 4B Vehicles & Hijack Headless Test Suite:
## Verifies Tank, APC, Attack Helicopter, and NYC Traffic Car scenes, articulated GLB sockets,
## Layer 3/4/5/6 physics contracts, wheel/rotor/turret articulation, ordnance splash/homing,
## autonomous Blackwatch AI faction engagement, obstacle-yielding + grab/throw traffic cars,
## and full VehicleHijackState (approach -> pilot -> eject & hijack-destroy) flow.


class MockDamageableTarget extends CharacterBody3D:
	var hp: float = 200.0
	var max_hp: float = 200.0
	var faction_id: StringName = &"infected"
	var damage_events: Array[Dictionary] = []

	func _ready() -> void:
		collision_layer = 4
		collision_mask = 1
		add_to_group("damageable")
		add_to_group("faction_%s" % String(faction_id))
		var col := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(1.6, 2.2, 1.6)
		col.shape = box
		col.position = Vector3(0.0, 1.1, 0.0)
		add_child(col)

	func apply_damage(info: DamageInfo) -> void:
		if info == null:
			return
		hp = maxf(hp - info.amount, 0.0)
		damage_events.append(info.to_dict())

	func get_health_ratio() -> float:
		return clampf(hp / maxf(max_hp, 1.0), 0.0, 1.0)

	func is_dead() -> bool:
		return hp <= 0.0

	func get_faction() -> StringName:
		return faction_id


var _arena: Node3D = null


func suite_name() -> String:
	return "vehicles_hijack"


func run_suite() -> void:
	_build_test_arena()
	await _test_vehicle_scenes_layers_and_articulation()
	await _test_armored_ground_drive_turret_and_ordnance()
	await _test_attack_helicopter_flight_rotors_and_missiles()
	await _test_civilian_traffic_cruise_yield_variant_and_throw()
	await _test_vehicle_hijack_state_pilot_eject_and_destroy()
	await _cleanup_arena()


func _build_test_arena() -> void:
	_arena = Node3D.new()
	_arena.name = "VehicleTestArena"
	add_child(_arena)

	var floor_body := StaticBody3D.new()
	floor_body.name = "TestFloor"
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var col := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(300.0, 2.0, 300.0)
	col.shape = box
	col.position = Vector3(0.0, -1.0, 0.0)
	floor_body.add_child(col)
	_arena.add_child(floor_body)


func _cleanup_arena() -> void:
	if _arena != null and is_instance_valid(_arena):
		_arena.queue_free()
		_arena = null
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()
	await get_tree().process_frame
	await get_tree().physics_frame


func _load_vehicle(res_path: String) -> VehicleBase:
	var packed: PackedScene = ResourceLoader.load(res_path) as PackedScene
	if packed == null:
		return null
	return packed.instantiate() as VehicleBase


func _test_vehicle_scenes_layers_and_articulation() -> void:
	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/blackwatch_tank.tscn") as ArmoredGroundVehicle
	var apc: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/blackwatch_apc.tscn") as ArmoredGroundVehicle
	var heli: AttackHelicopter = _load_vehicle("res://scenes/vehicles/blackwatch_heli.tscn") as AttackHelicopter
	var car: CivilianTrafficCar = _load_vehicle("res://scenes/vehicles/nyc_traffic_car.tscn") as CivilianTrafficCar

	assert_true(
		tank != null and apc != null and heli != null and car != null,
		"Wave 4B: All 4 vehicle scenes (Tank, APC, Heli, TrafficCar) load and instantiate cleanly"
	)
	if tank == null or apc == null or heli == null or car == null:
		return

	tank.ai_enabled = false
	apc.ai_enabled = false
	heli.ai_enabled = false
	car.traffic_enabled = false
	tank.position = Vector3(-20.0, 0.05, 0.0)
	apc.position = Vector3(0.0, 0.05, 0.0)
	heli.position = Vector3(25.0, 20.0, 0.0)
	car.position = Vector3(-40.0, 0.05, 0.0)

	_arena.add_child(tank)
	_arena.add_child(apc)
	_arena.add_child(heli)
	_arena.add_child(car)
	await step_physics(2)

	var mil_layers_ok: bool = (
		tank.collision_layer == 4 and tank.collision_mask == 1
		and apc.collision_layer == 4 and apc.collision_mask == 1
		and heli.collision_layer == 4 and heli.collision_mask == 1
	)
	var car_layer_ok: bool = (car.collision_layer == 32 and car.collision_mask == 1)
	assert_true(
		mil_layers_ok and car_layer_ok,
		"Wave 4B: Military vehicles use Layer 3 (4) / Mask 1 and TrafficCar uses Layer 6 (32) / Mask 1"
	)

	var groups_ok: bool = (
		tank.is_in_group("hijackable") and tank.is_in_group("damageable")
		and apc.is_in_group("hijackable") and apc.is_in_group("damageable")
		and heli.is_in_group("hijackable") and heli.is_in_group("damageable")
		and car.is_in_group("throwable") and car.is_in_group("damageable") and not car.is_in_group("hijackable")
	)
	assert_true(groups_ok, "Wave 4B: Vehicle group contracts (hijackable/damageable/throwable) verified")

	var visuals_clean: bool = (
		not subtree_has_collider(tank._model_root)
		and not subtree_has_collider(apc._model_root)
		and not subtree_has_collider(heli._model_root)
		and not subtree_has_collider(car._model_root)
	)
	assert_true(visuals_clean, "Wave 4B: All 4 vehicle ModelRoot visual subtrees contain zero physics colliders")

	var tank_nodes_ok: bool = (
		tank._turret_yaw != null and tank._gun_pitch != null
		and tank._muzzle_point != null and tank._hijack_socket != null
	)
	var apc_nodes_ok: bool = (
		apc._turret_yaw != null and apc._gun_pitch != null
		and apc._muzzle_point != null and apc._hijack_socket != null
		and apc._wheels.size() == 8 and apc._front_wheels.size() == 4
	)
	var heli_nodes_ok: bool = (
		heli._main_rotor != null and heli._tail_rotor != null
		and heli._gun_pitch != null and heli._muzzle_point != null and heli._hijack_socket != null
	)
	var car_nodes_ok: bool = (car._wheels.size() == 4)
	assert_true(
		tank_nodes_ok and apc_nodes_ok and heli_nodes_ok and car_nodes_ok,
		"Wave 4B: All articulated GLB sub-nodes (TurretYaw/GunPitch/Muzzle/HijackSocket/Rotors/Wheels) resolved",
		"tank=%s apc=%s(w=%d) heli=%s car=%s(w=%d)" % [
			str(tank_nodes_ok),
			str(apc_nodes_ok),
			apc._wheels.size(),
			str(heli_nodes_ok),
			str(car_nodes_ok),
			car._wheels.size(),
		]
	)

	tank.queue_free()
	apc.queue_free()
	heli.queue_free()
	car.queue_free()
	await get_tree().process_frame


func _test_armored_ground_drive_turret_and_ordnance() -> void:
	var apc: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/blackwatch_apc.tscn") as ArmoredGroundVehicle
	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/blackwatch_tank.tscn") as ArmoredGroundVehicle
	apc.ai_enabled = false
	tank.ai_enabled = false
	apc.position = Vector3(0.0, 0.05, 0.0)
	tank.position = Vector3(20.0, 0.05, 0.0)
	_arena.add_child(apc)
	_arena.add_child(tank)
	await step_physics(4)

	# 1. AI-fired ordnance must use Layer 5 (bit 16 = EnemyHitbox).
	var ai_bolt: VehicleBase.OrdnanceProjectile = tank.fire_primary_weapon(Vector3(20.0, 1.5, -50.0))
	var ai_layer_ok: bool = ai_bolt != null and ai_bolt.collision_layer == 16
	if ai_bolt != null and is_instance_valid(ai_bolt):
		ai_bolt.queue_free()
	assert_true(ai_layer_ok, "Wave 4B: AI-fired tank shell uses Layer 5 (bit 16 EnemyHitbox)")

	# 2. Player-piloted APC drives forward, spins wheels, tracks TurretYaw + GunPitch, fires Layer 4 ordnance.
	var mock_pilot := Node3D.new()
	_arena.add_child(mock_pilot)
	var entered: bool = apc.enter_pilot_mode(mock_pilot)
	var start_z: float = apc.global_position.z
	var start_wheel_x: float = apc._wheels[0].rotation.x
	var aim_pt: Vector3 = Vector3(-18.0, 10.0, -24.0)
	apc.set_pilot_inputs(Vector2(0.0, -1.0), 0.0, aim_pt, false, false, true)
	await step_physics(36)

	var moved_fwd: bool = apc.global_position.z < start_z - 3.0
	var wheels_spun: bool = absf(apc._wheels[0].rotation.x - start_wheel_x) > 0.5
	var turret_tracked: bool = apc.get_turret_yaw_rad() > 0.25 and apc.get_gun_pitch_rad() > 0.08
	assert_true(
		entered and moved_fwd and wheels_spun and turret_tracked,
		"Wave 4B: Piloted APC drives forward, spins all 8 wheels, and tracks TurretYaw + GunPitch toward aim point",
		"dz=%.2f yaw=%.2f pitch=%.2f" % [apc.global_position.z - start_z, apc.get_turret_yaw_rad(), apc.get_gun_pitch_rad()]
	)

	var player_bolt: VehicleBase.OrdnanceProjectile = apc.fire_primary_weapon(aim_pt)
	var player_layer_ok: bool = player_bolt != null and player_bolt.collision_layer == 8
	if player_bolt != null and is_instance_valid(player_bolt):
		player_bolt.queue_free()
	assert_true(player_layer_ok, "Wave 4B: Player-piloted ordnance uses Layer 4 (bit 8 PlayerHitbox)")

	# 3. Tank 120mm explosive shell damages direct + nearby splash targets & autonomous AI engages Infected.
	var infected := MockDamageableTarget.new()
	infected.faction_id = &"infected"
	infected.position = Vector3(20.0, 0.05, -24.0)
	_arena.add_child(infected)

	tank._primary_cd_timer = 0.0
	tank.ai_enabled = true
	await step_physics(45)

	assert_true(
		tank._shots_fired_primary >= 1 and infected.hp < infected.max_hp,
		"Wave 4B: Autonomous Blackwatch Tank AI acquires Infected target and deals shell damage",
		"shots=%d infected_hp=%.1f/%.1f" % [tank._shots_fired_primary, infected.hp, infected.max_hp]
	)

	# 4. Armor mitigation + vehicle_destroyed signal at 0 HP.
	var destroyed_events: Array[Node3D] = []
	var on_destroyed: Callable = func(v: Node3D, _pos: Vector3) -> void:
		destroyed_events.append(v)
	if GameEventBus.instance != null:
		GameEventBus.instance.vehicle_destroyed.connect(on_destroyed)

	var hp_before: float = tank.current_hp
	tank.apply_damage(DamageInfo.create(100.0, mock_pilot, &"player", tank.global_position, Vector3.ZERO, &"blunt", 0.0))
	var expected_after_armor: float = hp_before - 100.0 * (1.0 - tank.armor_mitigation)
	var armor_ok: bool = absf(tank.current_hp - expected_after_armor) < 0.5

	tank.apply_damage(DamageInfo.create(5000.0, mock_pilot, &"player", tank.global_position, Vector3.ZERO, &"explosive", 1.0))
	assert_true(
		armor_ok and tank.is_dead() and not tank.can_be_hijacked() and (tank in destroyed_events),
		"Wave 4B: Tank armor mitigation scales damage and 0 HP emits EventBus.vehicle_destroyed"
	)

	if GameEventBus.instance != null and GameEventBus.instance.vehicle_destroyed.is_connected(on_destroyed):
		GameEventBus.instance.vehicle_destroyed.disconnect(on_destroyed)

	# 5. Regression: Freeing a firing vehicle while its OrdnanceProjectile is still mid-flight must not raise freed-instance errors.
	var temp_tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/blackwatch_tank.tscn") as ArmoredGroundVehicle
	temp_tank.ai_enabled = false
	temp_tank.position = Vector3(-28.0, 0.05, 10.0)
	_arena.add_child(temp_tank)
	await step_physics(2)
	var orphan_shell: VehicleBase.OrdnanceProjectile = temp_tank.fire_primary_weapon(Vector3(-28.0, 20.0, -90.0))
	temp_tank.queue_free()
	await step_physics(12)
	var orphan_flight_ok: bool = orphan_shell != null and is_instance_valid(orphan_shell) and orphan_shell._valid_source() == null
	if orphan_shell != null and is_instance_valid(orphan_shell):
		orphan_shell.queue_free()
	assert_true(
		orphan_flight_ok,
		"Wave 4B: OrdnanceProjectile continues flying safely after firing vehicle is freed (zero freed-instance errors)"
	)

	apc.exit_pilot_mode()
	apc.queue_free()
	tank.queue_free()
	infected.queue_free()
	mock_pilot.queue_free()
	await get_tree().process_frame


func _test_attack_helicopter_flight_rotors_and_missiles() -> void:
	var heli: AttackHelicopter = _load_vehicle("res://scenes/vehicles/blackwatch_heli.tscn") as AttackHelicopter
	heli.ai_enabled = false
	heli.position = Vector3(0.0, 22.0, 0.0)
	_arena.add_child(heli)

	var mock_pilot := Node3D.new()
	_arena.add_child(mock_pilot)
	heli.enter_pilot_mode(mock_pilot)

	var init_main_spin: float = heli.get_main_rotor_spin_rad()
	var init_tail_spin: float = heli.get_tail_rotor_spin_rad()
	var start_pos: Vector3 = heli.global_position

	# Pilot forward (-Y move), strafe right (+X), ascend (+1.0 vertical).
	heli.set_pilot_inputs(Vector2(0.5, -1.0), 1.0, Vector3(0.0, 22.0, -80.0), false, false, true)
	await step_physics(35)

	var rotors_ok: bool = (
		(heli.get_main_rotor_spin_rad() - init_main_spin) > 5.0
		and (heli.get_tail_rotor_spin_rad() - init_tail_spin) > 15.0
	)
	var flight_ok: bool = (
		heli.global_position.z < start_pos.z - 4.0
		and heli.global_position.y > start_pos.y + 2.0
		and absf(heli._model_root.rotation.z) > 0.02
	)
	assert_true(
		rotors_ok and flight_ok,
		"Wave 4B: AttackHelicopter spins MainRotor/TailRotor and executes 3D forward+ascend+bank flight",
		"pos=%s roll=%.3f" % [str(heli.global_position), heli._model_root.rotation.z]
	)

	# Fire Hellfire lock-on homing missile against an Infected target and verify hit & damage.
	var infected := MockDamageableTarget.new()
	infected.faction_id = &"infected"
	infected.position = Vector3(6.0, 0.05, heli.global_position.z - 28.0)
	_arena.add_child(infected)

	var missile: VehicleBase.OrdnanceProjectile = heli.fire_hellfire_missile(infected.global_position, infected)
	var missile_setup_ok: bool = missile != null and missile.collision_layer == 8 and missile.homing_target == infected
	await step_physics(70)

	assert_true(
		missile_setup_ok and infected.hp < infected.max_hp,
		"Wave 4B: Piloted Apache Hellfire homing missile uses Layer 4, tracks target, and deals heavy explosive damage",
		"setup=%s infected_hp=%.1f/%.1f" % [str(missile_setup_ok), infected.hp, infected.max_hp]
	)

	# Destroy helicopter in air -> falls cleanly under crash gravity.
	var y_before_crash: float = heli.global_position.y
	heli.apply_damage(DamageInfo.create(2000.0, mock_pilot, &"player", heli.global_position, Vector3.ZERO, &"explosive", 1.0))
	await step_physics(25)
	assert_true(
		heli.is_dead() and heli.global_position.y < y_before_crash - 1.5,
		"Wave 4B: Destroyed AttackHelicopter enters crash descent cleanly"
	)

	heli.queue_free()
	infected.queue_free()
	mock_pilot.queue_free()
	await get_tree().process_frame


func _test_civilian_traffic_cruise_yield_variant_and_throw() -> void:
	var car: CivilianTrafficCar = _load_vehicle("res://scenes/vehicles/nyc_traffic_car.tscn") as CivilianTrafficCar
	car.position = Vector3(-8.0, 0.05, 20.0)
	car.traffic_enabled = true
	_arena.add_child(car)

	var start_z: float = car.global_position.z
	await step_physics(32)
	var cruised_ok: bool = car.global_position.z < start_z - 1.5 and not car.is_yielding()
	assert_true(cruised_ok, "Wave 4B: CivilianTrafficCar cruises smoothly along street lane", "dz=%.2f" % (car.global_position.z - start_z))

	# Place a static barricade ahead -> car yields and stops.
	var blocker := StaticBody3D.new()
	blocker.collision_layer = 1
	blocker.collision_mask = 0
	var b_col := CollisionShape3D.new()
	var b_box := BoxShape3D.new()
	b_box.size = Vector3(4.0, 2.0, 1.5)
	b_col.shape = b_box
	blocker.add_child(b_col)
	blocker.position = Vector3(car.global_position.x, 1.0, car.global_position.z - 5.0)
	_arena.add_child(blocker)
	await step_physics(35)
	var yielded_ok: bool = car.is_yielding() and car._current_speed < 0.25
	assert_true(yielded_ok, "Wave 4B: CivilianTrafficCar yields and brakes cleanly for forward obstacle", "yielding=%s spd=%.2f" % [str(car.is_yielding()), car._current_speed])
	blocker.queue_free()

	# Variant swap to NYPD cruiser retains 4 wheels and zero visual colliders.
	var swapped: bool = car.set_variant("nypd_cruiser")
	assert_true(
		swapped and car._wheels.size() == 4 and not subtree_has_collider(car._model_root),
		"Wave 4B: CivilianTrafficCar swaps cleanly to nypd_cruiser.glb with 4 wheels and zero visual colliders"
	)

	# Grab & Throw car into an enemy target -> deals crushing impact damage.
	var holder := Node3D.new()
	holder.position = Vector3(-8.0, 0.05, 0.0)
	_arena.add_child(holder)

	var enemy := MockDamageableTarget.new()
	enemy.faction_id = &"blackwatch"
	enemy.position = Vector3(-8.0, 0.05, -14.0)
	_arena.add_child(enemy)

	var can_grab: bool = car.can_be_grabbed()
	car.grab(holder)
	await step_physics(2)
	var grabbed_ok: bool = car.is_grabbed() and car.collision_layer == 0
	car.throw_with_velocity(Vector3(0.0, 3.5, -26.0))
	await step_physics(40)

	assert_true(
		can_grab and grabbed_ok and enemy.hp < enemy.max_hp,
		"Wave 4B: CivilianTrafficCar implements grab/throw duck-type contract and crushes Enemy targets on impact",
		"can_grab=%s grabbed=%s enemy_hp=%.1f/%.1f" % [str(can_grab), str(grabbed_ok), enemy.hp, enemy.max_hp]
	)

	car.queue_free()
	holder.queue_free()
	enemy.queue_free()
	await get_tree().process_frame


func _test_vehicle_hijack_state_pilot_eject_and_destroy() -> void:
	var player_scene: PackedScene = ResourceLoader.load("res://scenes/player.tscn") as PackedScene
	var player: Player = player_scene.instantiate() as Player if player_scene != null else null
	assert_true(player != null, "Wave 4B: Instantiate Player for VehicleHijackState integration test")
	if player == null:
		return
	player.capture_mouse_on_ready = false
	player.position = Vector3(0.0, 0.05, 5.0)
	_arena.add_child(player)

	# Ensure VehicleHijackState is attached under Player/StateMachine (whether auto-attached by Player or mounted here).
	var hijack_state: VehicleHijackState = player.state_machine.get_node_or_null("VehicleHijackState") as VehicleHijackState
	if hijack_state == null:
		hijack_state = VehicleHijackState.new()
		hijack_state.name = "VehicleHijackState"
		hijack_state.player = player
		hijack_state.state_machine = player.state_machine
		player.state_machine.add_child(hijack_state)
		player.state_machine._states[hijack_state.name] = hijack_state

	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/blackwatch_tank.tscn") as ArmoredGroundVehicle
	tank.ai_enabled = false
	tank.position = Vector3(0.0, 0.05, 0.0)
	_arena.add_child(tank)
	await step_physics(5)

	var hijack_events: Array[StringName] = []
	var exit_events: Array[Node3D] = []
	var on_hijack: Callable = func(_drv: Node, _v: Node3D, vtype: StringName) -> void:
		hijack_events.append(vtype)
	var on_exit: Callable = func(_drv: Node, v: Node3D) -> void:
		exit_events.append(v)
	if GameEventBus.instance != null:
		GameEventBus.instance.vehicle_hijacked.connect(on_hijack)
		GameEventBus.instance.vehicle_exited.connect(on_exit)

	# Path A: Approach -> OnHatch -> Auto-Board Pilot -> Eject cleanly.
	player.state_machine.transition_to(&"VehicleHijackState", {"vehicle": tank})
	await step_physics(50) # Covers 0.22s leap + 0.45s hatch window -> PILOTING

	var piloting_ok: bool = (
		player.state_machine.get_current_state_name() == &"VehicleHijackState"
		and hijack_state.phase == VehicleHijackState.HijackPhase.PILOTING
		and tank.is_player_piloted()
		and not player.visual_root.visible
		and hijack_events == [&"tank"]
	)
	assert_true(
		piloting_ok,
		"Wave 4B: VehicleHijackState leaps to HijackSocket, enters PILOTING mode, hides hero rig, and emits vehicle_hijacked",
		"state=%s phase=%d piloted=%s" % [String(player.state_machine.get_current_state_name()), hijack_state.phase, str(tank.is_player_piloted())]
	)

	hijack_state.trigger_eject()
	await step_physics(4)
	var ejected_ok: bool = (
		not tank.is_player_piloted()
		and player.visual_root.visible
		and player.collision_layer == 2
		and player.collision_mask == 1
		and (tank in exit_events)
		and player.state_machine.get_current_state_name() in [&"IdleState", &"FallState"]
	)
	assert_true(
		ejected_ok,
		"Wave 4B: Ejecting vehicle emits vehicle_exited, restores Player Layer 2/Mask 1 + visibility, and exits to locomotion"
	)

	# Path B: Approach -> OnHatch -> Destroy From Hijack!
	var apc: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/blackwatch_apc.tscn") as ArmoredGroundVehicle
	apc.ai_enabled = false
	apc.position = Vector3(12.0, 0.05, 0.0)
	_arena.add_child(apc)
	player.global_position = Vector3(12.0, 0.05, 4.0)
	await step_physics(2)

	player.state_machine.transition_to(&"VehicleHijackState", {"vehicle": apc, "auto_board": false})
	await step_physics(20) # Reaches ON_HATCH
	var on_hatch_ok: bool = hijack_state.phase == VehicleHijackState.HijackPhase.ON_HATCH
	hijack_state.trigger_hijack_destroy()
	await step_physics(2)

	var destroy_hijack_ok: bool = (
		on_hatch_ok
		and apc.is_dead()
		and player.state_machine.get_current_state_name() == &"FallState"
		and player.velocity.y > 8.0
		and player.collision_layer == 2
		and player.collision_mask == 1
		and player.visual_root.visible
	)
	assert_true(
		destroy_hijack_ok,
		"Wave 4B: Hijack Destroy rips hatch, detonates APC, launches Alex upward into FallState, and restores Player collision"
	)

	if GameEventBus.instance != null:
		if GameEventBus.instance.vehicle_hijacked.is_connected(on_hijack):
			GameEventBus.instance.vehicle_hijacked.disconnect(on_hijack)
		if GameEventBus.instance.vehicle_exited.is_connected(on_exit):
			GameEventBus.instance.vehicle_exited.disconnect(on_exit)

	tank.queue_free()
	apc.queue_free()
	player.queue_free()
	await get_tree().process_frame
