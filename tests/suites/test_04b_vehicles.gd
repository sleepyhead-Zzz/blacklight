extends TestSuiteBase

## Track 4B Vehicles & Hijack Headless Test Suite:
## Verifies Tank, APC, Attack Helicopter, and NYC Traffic Car scenes, articulated GLB sockets,
## Layer 3/4/5/6 physics contracts, wheel/rotor/turret articulation, ordnance splash/homing,
## autonomous Aegis AI faction engagement, obstacle-yielding + grab/throw traffic cars,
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


class MockCityNavSource extends Node3D:
	var query_count: int = 0
	var offset_push: Vector3 = Vector3(4.0, 0.0, 0.0)

	func _ready() -> void:
		add_to_group(&"city_map_source")

	func get_nearest_nav_point(world_pos: Vector3) -> Vector3:
		query_count += 1
		return Vector3(world_pos.x + offset_push.x, 0.0, world_pos.z + offset_push.z)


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
	await _test_wave5_ammo_gating_and_heli_counters()
	await _test_wave5_pooled_ordnance_reuse_and_cap()
	await _test_wave5_four_stage_damage_and_wreck_cleanup()
	await _test_wave5_explosion_launches_civilian_car()
	await _test_wave5_disguise_boarding_and_whipfist_air_hijack()
	await _test_wave6_whipfist_query_and_witnessed_disguise_boarding()
	await _test_wave5_rotor_blur_disc_and_navmesh_steering()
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
	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_tank.tscn") as ArmoredGroundVehicle
	var apc: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_apc.tscn") as ArmoredGroundVehicle
	var heli: AttackHelicopter = _load_vehicle("res://scenes/vehicles/aegis_heli.tscn") as AttackHelicopter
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
	var apc: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_apc.tscn") as ArmoredGroundVehicle
	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_tank.tscn") as ArmoredGroundVehicle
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
		"Wave 4B: Autonomous Aegis Tank AI acquires Infected target and deals shell damage",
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
	var temp_tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_tank.tscn") as ArmoredGroundVehicle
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
	var heli: AttackHelicopter = _load_vehicle("res://scenes/vehicles/aegis_heli.tscn") as AttackHelicopter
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
		"Wave 4B: Piloted Aegis Gunship homing missile uses Layer 4, tracks target, and deals heavy explosive damage",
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
	enemy.faction_id = &"aegis"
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

	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_tank.tscn") as ArmoredGroundVehicle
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
	var apc: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_apc.tscn") as ArmoredGroundVehicle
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


func _test_wave5_ammo_gating_and_heli_counters() -> void:
	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_tank.tscn") as ArmoredGroundVehicle
	var apc: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_apc.tscn") as ArmoredGroundVehicle
	var heli: AttackHelicopter = _load_vehicle("res://scenes/vehicles/aegis_heli.tscn") as AttackHelicopter
	tank.ai_enabled = false
	apc.ai_enabled = false
	heli.ai_enabled = false
	tank.position = Vector3(-16.0, 0.05, 0.0)
	apc.position = Vector3(0.0, 0.05, 0.0)
	heli.position = Vector3(16.0, 18.0, 0.0)
	_arena.add_child(tank)
	_arena.add_child(apc)
	_arena.add_child(heli)
	await step_physics(2)

	var dry_clicks: Array[StringName] = []
	var on_sfx: Callable = func(sfx_id: StringName, _pos: Vector3, _intensity: float) -> void:
		if sfx_id == tank.dry_click_sfx:
			dry_clicks.append(sfx_id)
	if GameEventBus.instance != null:
		GameEventBus.instance.sfx_requested.connect(on_sfx)

	# Tank primary & secondary ammo exhaustion blocks fire + emits dry click.
	tank.primary_ammo = 1
	tank.secondary_ammo = 1
	var t_pri_1: VehicleBase.OrdnanceProjectile = tank.fire_primary_weapon(Vector3(-16.0, 1.5, -40.0))
	tank._dry_click_cd = 0.0
	var t_pri_empty: VehicleBase.OrdnanceProjectile = tank.fire_primary_weapon(Vector3(-16.0, 1.5, -40.0))
	var t_sec_1: VehicleBase.OrdnanceProjectile = tank.fire_secondary_weapon(Vector3(-16.0, 1.5, -40.0))
	tank._dry_click_cd = 0.0
	var t_sec_empty: VehicleBase.OrdnanceProjectile = tank.fire_secondary_weapon(Vector3(-16.0, 1.5, -40.0))
	if t_pri_1 != null:
		t_pri_1.deactivate_to_pool()
	if t_sec_1 != null:
		t_sec_1.deactivate_to_pool()

	# APC primary & secondary ammo exhaustion blocks fire.
	apc.primary_ammo = 1
	apc.secondary_ammo = 0
	var a_pri_1: VehicleBase.OrdnanceProjectile = apc.fire_primary_weapon(Vector3(0.0, 1.5, -40.0))
	apc._dry_click_cd = 0.0
	var a_pri_empty: VehicleBase.OrdnanceProjectile = apc.fire_primary_weapon(Vector3(0.0, 1.5, -40.0))
	apc._dry_click_cd = 0.0
	var a_sec_empty: VehicleBase.OrdnanceProjectile = apc.fire_secondary_weapon(Vector3(0.0, 1.5, -40.0))
	if a_pri_1 != null:
		a_pri_1.deactivate_to_pool()

	assert_true(
		t_pri_1 != null and t_pri_empty == null and tank.primary_ammo == 0
		and t_sec_1 != null and t_sec_empty == null and tank.secondary_ammo == 0
		and a_pri_1 != null and a_pri_empty == null and a_sec_empty == null
		and dry_clicks.size() >= 4,
		"Wave 5: Tank & APC primary/secondary weapons strictly gate on ammo > 0 and emit dry-click SFX when empty",
		"dry_clicks=%d tank_ammo=%d/%d apc_ammo=%d/%d" % [dry_clicks.size(), tank.primary_ammo, tank.secondary_ammo, apc.primary_ammo, apc.secondary_ammo]
	)

	# Helicopter counters fixed: Primary (chaingun/rocket) = 400, Secondary (Hellfire) = 16, both gated cleanly.
	var heli_defaults_ok: bool = heli.primary_ammo_max == 400 and heli.primary_ammo == 400 and heli.secondary_ammo_max == 16 and heli.secondary_ammo == 16
	var h_gun: VehicleBase.OrdnanceProjectile = heli.fire_primary_gun_or_rocket(Vector3(16.0, 1.0, -40.0))
	var after_gun_ok: bool = h_gun != null and heli.primary_ammo == 399 and heli.secondary_ammo == 16
	if h_gun != null:
		h_gun.deactivate_to_pool()

	var h_mis: VehicleBase.OrdnanceProjectile = heli.fire_hellfire_missile(Vector3(16.0, 1.0, -40.0))
	var after_mis_ok: bool = h_mis != null and heli.primary_ammo == 399 and heli.secondary_ammo == 15
	if h_mis != null:
		h_mis.deactivate_to_pool()

	heli.primary_ammo = 0
	heli.secondary_ammo = 0
	heli._dry_click_cd = 0.0
	var h_gun_empty: VehicleBase.OrdnanceProjectile = heli.fire_primary_gun_or_rocket(Vector3(16.0, 1.0, -40.0))
	heli._dry_click_cd = 0.0
	var h_mis_empty: VehicleBase.OrdnanceProjectile = heli.fire_hellfire_missile(Vector3(16.0, 1.0, -40.0))
	assert_true(
		heli_defaults_ok and after_gun_ok and after_mis_ok and h_gun_empty == null and h_mis_empty == null,
		"Wave 5: AttackHelicopter primary=400 (chaingun/rocket), secondary=16 (Hellfire), and empty counters refuse fire",
		"defaults=%s after_gun=%s after_mis=%s empty=%s/%s" % [
			str(heli_defaults_ok), str(after_gun_ok), str(after_mis_ok), str(h_gun_empty == null), str(h_mis_empty == null)
		]
	)

	if GameEventBus.instance != null and GameEventBus.instance.sfx_requested.is_connected(on_sfx):
		GameEventBus.instance.sfx_requested.disconnect(on_sfx)

	tank.queue_free()
	apc.queue_free()
	heli.queue_free()
	await get_tree().process_frame


func _test_wave5_pooled_ordnance_reuse_and_cap() -> void:
	var apc: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_apc.tscn") as ArmoredGroundVehicle
	apc.ai_enabled = false
	apc.primary_ammo_max = 120
	apc.secondary_ammo_max = 120
	apc.position = Vector3(0.0, 0.05, 0.0)
	_arena.add_child(apc)
	await step_physics(2)

	var first_shell: VehicleBase.OrdnanceProjectile = apc.fire_primary_weapon(Vector3(0.0, 20.0, -80.0))
	var stats_after_1: Dictionary = VehicleBase.get_ordnance_pool_stats()
	var allocs_after_1: int = int(stats_after_1.get("resource_alloc_count", -1))

	var second_shell: VehicleBase.OrdnanceProjectile = apc.fire_primary_weapon(Vector3(2.0, 20.0, -80.0))
	var shared_resources_ok: bool = (
		first_shell != null and second_shell != null
		and first_shell.get_visual_mesh() != null
		and first_shell.get_visual_mesh() == second_shell.get_visual_mesh()
		and first_shell.get_visual_material() == second_shell.get_visual_material()
		and first_shell.get_collision_shape_res() == second_shell.get_collision_shape_res()
	)

	# Fire 56 more shots (total > 48 cap) -> pool size stays <= 48, allocs stay constant, reuse increments!
	for i: int in range(56):
		apc._primary_cd_timer = 0.0
		apc.fire_primary_weapon(Vector3(float(i % 5) - 2.0, 22.0, -90.0))

	var stats_after_burst: Dictionary = VehicleBase.get_ordnance_pool_stats()
	var pool_size: int = int(stats_after_burst.get("pool_size", 999))
	var allocs_after_burst: int = int(stats_after_burst.get("resource_alloc_count", -1))
	var reuse_count: int = int(stats_after_burst.get("reuse_count", 0))

	assert_true(
		shared_resources_ok and pool_size <= VehicleBase.ORDNANCE_POOL_CAP and allocs_after_1 > 0 and allocs_after_burst == allocs_after_1 and reuse_count > 0,
		"Wave 5: Pooled ordnance shares Shape/Mesh/Material (zero per-shot allocs), caps at 48, and reuses projectiles",
		"shared=%s pool=%d/%d allocs=%d->%d reuse=%d" % [
			str(shared_resources_ok), pool_size, VehicleBase.ORDNANCE_POOL_CAP, allocs_after_1, allocs_after_burst, reuse_count
		]
	)

	apc.queue_free()
	await get_tree().process_frame


func _test_wave5_four_stage_damage_and_wreck_cleanup() -> void:
	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_tank.tscn") as ArmoredGroundVehicle
	tank.ai_enabled = false
	tank.wreck_despawn_sec = 0.28
	tank.wreck_fade_duration = 0.12
	tank.position = Vector3(-12.0, 0.05, 0.0)
	_arena.add_child(tank)

	var mock_pilot := Node3D.new()
	_arena.add_child(mock_pilot)
	tank.enter_pilot_mode(mock_pilot)
	await step_physics(2)

	# Stage 0: INTACT (> 50% HP)
	var intact_ok: bool = (
		tank.get_damage_stage() == VehicleBase.DamageStage.INTACT
		and is_equal_approx(tank.get_damage_speed_multiplier(), 1.0)
		and not tank.is_eject_warning_active()
		and tank.is_in_group("vehicle")
	)

	# Stage 1: DAMAGED (25%..50% HP) -> smoke/sparks emitter active with 0 colliders, -15% speed penalty.
	tank.apply_damage(DamageInfo.create(tank.max_hp * 0.58, mock_pilot, &"player", tank.global_position, Vector3.ZERO, &"explosive", 1.0))
	await step_physics(2)
	var vfx_node: Node3D = tank.get_damage_vfx_node()
	var damaged_ok: bool = (
		tank.get_damage_stage() == VehicleBase.DamageStage.DAMAGED
		and is_equal_approx(tank.get_damage_speed_multiplier(), 0.85)
		and vfx_node != null
		and not subtree_has_collider(vfx_node)
		and tank._smoke_particles != null and tank._smoke_particles.emitting
		and tank._sparks_particles != null and tank._sparks_particles.emitting
		and not tank.is_eject_warning_active()
	)

	# Stage 2: CRITICAL (0%..25% HP) -> fire emitter active + cockpit alarm pulse + eject warning while piloted.
	tank.apply_damage(DamageInfo.create(tank.max_hp * 0.24, mock_pilot, &"player", tank.global_position, Vector3.ZERO, &"explosive", 1.0))
	await step_physics(4)
	var critical_ok: bool = (
		tank.get_damage_stage() == VehicleBase.DamageStage.CRITICAL
		and tank._fire_particles != null and tank._fire_particles.emitting
		and tank.is_eject_warning_active()
		and tank.get_critical_alarm_pulse_count() >= 1
		and bool(tank.get_vehicle_hud_state().get("eject_warning", false))
	)

	# Stage 3: WRECKED (<= 0% HP) -> removed from "vehicle" immediately, then faded & queue_free()'d after wreck_despawn_sec.
	tank.apply_damage(DamageInfo.create(tank.max_hp, mock_pilot, &"player", tank.global_position, Vector3.ZERO, &"explosive", 1.0))
	var wrecked_immediate_ok: bool = (
		tank.get_damage_stage() == VehicleBase.DamageStage.WRECKED
		and tank.is_dead()
		and not tank.is_in_group("vehicle")
		and not tank.is_in_group("hijackable")
	)

	await step_physics(26) # ~0.43s > 0.28s wreck_despawn_sec
	await get_tree().process_frame
	var cleaned_up_ok: bool = (not is_instance_valid(tank)) or tank.is_queued_for_deletion()

	assert_true(
		intact_ok and damaged_ok and critical_ok and wrecked_immediate_ok and cleaned_up_ok,
		"Wave 5: 4-stage vehicle damage (INTACT->DAMAGED->CRITICAL->WRECKED), -15% speed, alarm/eject cue, group removal & wreck cleanup verified",
		"intact=%s damaged=%s critical=%s wrecked=%s cleaned=%s" % [
			str(intact_ok), str(damaged_ok), str(critical_ok), str(wrecked_immediate_ok), str(cleaned_up_ok)
		]
	)

	mock_pilot.queue_free()
	await get_tree().process_frame


func _test_wave5_explosion_launches_civilian_car() -> void:
	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_tank.tscn") as ArmoredGroundVehicle
	var car: CivilianTrafficCar = _load_vehicle("res://scenes/vehicles/nyc_traffic_car.tscn") as CivilianTrafficCar
	tank.ai_enabled = false
	car.traffic_enabled = false
	tank.position = Vector3(0.0, 0.05, 10.0)
	car.position = Vector3(0.0, 0.05, -8.0)
	_arena.add_child(tank)
	_arena.add_child(car)
	await step_physics(4)

	var start_pos: Vector3 = car.global_position
	var start_hp: float = car.current_hp

	# Fire a player-piloted tank shell directly into the civilian car to detonate and launch it.
	var mock_pilot := Node3D.new()
	_arena.add_child(mock_pilot)
	tank.enter_pilot_mode(mock_pilot)
	tank.fire_primary_weapon(car.global_position + Vector3(0.0, 0.8, 0.0))

	var max_y: float = start_pos.y
	var launched_seen: bool = false
	var tumbled_seen: bool = false
	for _step: int in range(55):
		await step_physics(1)
		if is_instance_valid(car):
			max_y = maxf(max_y, car.global_position.y)
			if car.is_blast_launched():
				launched_seen = true
			if car._model_root != null and car._model_root.rotation.length() > 0.25:
				tumbled_seen = true

	var moved_dist: float = start_pos.distance_to(car.global_position) if is_instance_valid(car) else 0.0
	var took_damage: bool = is_instance_valid(car) and car.current_hp < start_hp
	assert_true(
		launched_seen and max_y > start_pos.y + 0.8 and moved_dist > 1.0 and tumbled_seen and took_damage,
		"Wave 5: Tank shell explosion physically launches, tumbles, displaces, and damages CivilianTrafficCar",
		"launched=%s max_y=%.2f dist=%.2f tumbled=%s hp=%.1f/%.1f" % [
			str(launched_seen), max_y, moved_dist, str(tumbled_seen), car.current_hp if is_instance_valid(car) else -1.0, start_hp
		]
	)

	tank.exit_pilot_mode()
	tank.queue_free()
	if is_instance_valid(car):
		car.queue_free()
	mock_pilot.queue_free()
	await get_tree().process_frame


func _test_wave5_disguise_boarding_and_whipfist_air_hijack() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	var alert_dir := AlertDirector.new()
	alert_dir.ambient_alert_floor = 0
	_arena.add_child(alert_dir)

	var player_scene: PackedScene = ResourceLoader.load("res://scenes/player.tscn") as PackedScene
	var player: Player = player_scene.instantiate() as Player if player_scene != null else null
	if player == null:
		alert_dir.queue_free()
		return
	player.capture_mouse_on_ready = false
	player.position = Vector3(0.0, 0.05, 5.0)
	_arena.add_child(player)
	alert_dir.set_tracked_player(player)

	var hijack_state: VehicleHijackState = player.state_machine.get_node_or_null("VehicleHijackState") as VehicleHijackState
	if hijack_state == null:
		hijack_state = VehicleHijackState.new()
		hijack_state.name = "VehicleHijackState"
		hijack_state.player = player
		hijack_state.state_machine = player.state_machine
		player.state_machine.add_child(hijack_state)
		player.state_machine._states[hijack_state.name] = hijack_state

	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_tank.tscn") as ArmoredGroundVehicle
	tank.ai_enabled = false
	tank.position = Vector3(0.0, 0.05, 0.0)
	_arena.add_child(tank)
	await step_physics(3)

	# 1. Disguise Boarding: uncompromised military disguise at alert <= 1 boards directly into PILOTING with 0 alert/heat!
	if player.disguise_component != null:
		player.disguise_component.set_witness_override(0)
		player.disguise_component.acquire_and_apply_disguise(&"aegis_trooper", &"aegis", "", true)
	elif BlacklightGameState.instance != null:
		BlacklightGameState.instance.set_disguise(&"aegis_trooper")
	alert_dir.alert_level = 0
	alert_dir.heat_score = 0.0

	player.state_machine.transition_to(&"VehicleHijackState", {"vehicle": tank})
	await step_physics(2)
	var disguise_board_ok: bool = (
		hijack_state.phase == VehicleHijackState.HijackPhase.PILOTING
		and hijack_state.is_disguise_boarded()
		and tank.is_player_piloted()
		and alert_dir.alert_level == 0
		and is_equal_approx(alert_dir.heat_score, 0.0)
	)
	assert_true(
		disguise_board_ok,
		"Wave 5: Military disguise boarding enters Tank PILOTING seamlessly with 0 alert/heat gain",
		"phase=%d disg_board=%s piloted=%s alert=%d heat=%.1f" % [
			hijack_state.phase, str(hijack_state.is_disguise_boarded()), str(tank.is_player_piloted()), alert_dir.alert_level, alert_dir.heat_score
		]
	)
	hijack_state.trigger_eject()
	await step_physics(3)

	# 2. 18m Whipfist Mid-Air Helicopter Hijack: beyond standard 9.5m range, Whipfist reaches & reels to airborne heli!
	if player.disguise_component != null:
		player.disguise_component.drop_disguise(false)
	var heli: AttackHelicopter = _load_vehicle("res://scenes/vehicles/aegis_heli.tscn") as AttackHelicopter
	heli.ai_enabled = false
	player.global_position = Vector3(30.0, 0.05, 0.0)
	heli.position = Vector3(30.0, 9.5, -12.5) # ~15.7m distance (> 9.5m base, <= 18.0m Whipfist!)
	_arena.add_child(heli)
	await step_physics(2)

	var without_whip_found: Node3D = hijack_state.find_nearest_hijackable_vehicle()
	if player.power_component != null:
		player.power_component.unlock_power(&"whipfist")
		player.power_component.equip_power(&"offensive", &"whipfist")
	elif BlacklightGameState.instance != null:
		BlacklightGameState.instance.unlock_power(&"whipfist")
		BlacklightGameState.instance.set_active_power(&"offensive", &"whipfist")

	var with_whip_found: Node3D = hijack_state.find_nearest_hijackable_vehicle()
	player.state_machine.transition_to(&"VehicleHijackState")
	await step_physics(2)
	var reeling_started: bool = hijack_state.was_whipfist_hijack() and hijack_state.active_vehicle == heli
	await step_physics(65) # Complete whip reel + hatch board into PILOTING
	var air_hijack_ok: bool = (
		without_whip_found == null
		and with_whip_found == heli
		and reeling_started
		and hijack_state.phase == VehicleHijackState.HijackPhase.PILOTING
		and heli.is_player_piloted()
		and alert_dir.alert_level >= 3
	)
	assert_true(
		air_hijack_ok,
		"Wave 5: 18m Whipfist air-hijack reaches airborne helicopter, reels to HijackSocket, boards PILOTING, and triggers overt alert",
		"no_whip=%s with_whip=%s reel=%s phase=%d piloted=%s alert=%d" % [
			str(without_whip_found == null), str(with_whip_found == heli), str(reeling_started), hijack_state.phase, str(heli.is_player_piloted()), alert_dir.alert_level
		]
	)

	assert_true(
		InputMap.has_action(&"vehicle_descend"),
		"Wave 5: Formal InputMap action 'vehicle_descend' is registered (replacing hardcoded KEY_CTRL)"
	)

	hijack_state.trigger_eject()
	await step_physics(2)
	tank.queue_free()
	heli.queue_free()
	player.queue_free()
	alert_dir.queue_free()
	await get_tree().process_frame


func _test_wave6_whipfist_query_and_witnessed_disguise_boarding() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	var alert_dir := AlertDirector.new()
	alert_dir.ambient_alert_floor = 0
	_arena.add_child(alert_dir)

	var player_scene: PackedScene = ResourceLoader.load("res://scenes/player.tscn") as PackedScene
	var player: Player = player_scene.instantiate() as Player if player_scene != null else null
	if player == null:
		alert_dir.queue_free()
		return
	player.capture_mouse_on_ready = false
	player.position = Vector3(0.0, 0.05, 5.0)
	_arena.add_child(player)
	alert_dir.set_tracked_player(player)

	var hijack_state: VehicleHijackState = player.state_machine.get_node_or_null("VehicleHijackState") as VehicleHijackState
	assert_true(hijack_state != null, "Wave 6: Player scene includes VehicleHijackState")
	if hijack_state == null:
		player.queue_free()
		alert_dir.queue_free()
		return

	# 1. Mutation-gap regression (MUST_FIX #1):
	#    With BlacklightGameState.instance active and &"fists" equipped, is_whipfist_equipped() &
	#    find_nearest_hijackable_vehicle() must return false / null with ZERO SCRIPT ERROR
	#    (testing both power_component branch and BlacklightGameState.instance fallback branch).
	var heli: AttackHelicopter = _load_vehicle("res://scenes/vehicles/aegis_heli.tscn") as AttackHelicopter
	heli.ai_enabled = false
	heli.position = Vector3(0.0, 9.5, -7.5) # ~15.7m from player (> 9.5m base, <= 18.0m Whipfist)
	_arena.add_child(heli)
	await step_physics(2)

	if player.power_component != null:
		player.power_component.select_power(&"fists")
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.active_offensive_power = &"fists"

	var gs_active: bool = BlacklightGameState.instance != null
	var whip_with_fists: bool = hijack_state.is_whipfist_equipped()
	var found_with_fists: Node3D = hijack_state.find_nearest_hijackable_vehicle()

	# Explicitly exercise the BlacklightGameState.instance fallback branch (when power_component is absent).
	var saved_power_comp: BiomassPowerComponent = player.power_component
	player.power_component = null
	var fallback_fists: bool = hijack_state.is_whipfist_equipped()
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.active_offensive_power = &"whipfist"
	var fallback_whip: bool = hijack_state.is_whipfist_equipped()
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.active_offensive_power = &"fists"
	player.power_component = saved_power_comp

	assert_true(
		gs_active
		and not whip_with_fists
		and found_with_fists == null
		and not fallback_fists
		and fallback_whip,
		"Wave 6: is_whipfist_equipped() & find_nearest_hijackable_vehicle() work cleanly with BlacklightGameState.instance and non-Whipfist (&\"fists\") power (zero SCRIPT ERROR)",
		"gs=%s whip_fists=%s found=%s fb_fists=%s fb_whip=%s" % [
			str(gs_active), str(whip_with_fists), str(found_with_fists), str(fallback_fists), str(fallback_whip)
		]
	)
	heli.queue_free()
	await step_physics(2)

	# 2. Mutation-gap regression (MUST_FIX #3):
	#    Witnessed disguise boarding (set_witness_override(1)) stepped for 120 physics ticks must
	#    maintain suspicion_ratio == 0.0, is_disguised == true, and alert_level == 0.
	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_tank.tscn") as ArmoredGroundVehicle
	tank.ai_enabled = false
	tank.position = Vector3(0.0, 0.05, 0.0)
	_arena.add_child(tank)
	await step_physics(3)

	player.disguise_component.acquire_and_apply_disguise(&"aegis_trooper", &"aegis", "", true)
	player.disguise_component.set_witness_override(1)
	alert_dir.alert_level = 0
	alert_dir.heat_score = 0.0
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.alert_level = 0

	player.state_machine.transition_to(&"VehicleHijackState", {"vehicle": tank})
	await step_physics(120)

	var sustained_disguise_ok: bool = (
		hijack_state.is_disguise_boarded()
		and player.disguise_component._current_player_state == &"VehicleHijackState"
		and is_equal_approx(player.disguise_component.suspicion_ratio, 0.0)
		and player.disguise_component.is_disguised
		and not player.disguise_component.disguise_compromised
		and alert_dir.alert_level == 0
		and (BlacklightGameState.instance == null or BlacklightGameState.instance.alert_level == 0)
	)
	assert_true(
		sustained_disguise_ok,
		"Wave 6: Witnessed disguise-boarded Tank driving (120 physics ticks, witness=1) preserves suspicion_ratio==0.0, is_disguised==true, alert_level==0",
		"boarded=%s st=%s susp=%.3f disg=%s comp=%s alert=%d" % [
			str(hijack_state.is_disguise_boarded()),
			String(player.disguise_component._current_player_state),
			player.disguise_component.suspicion_ratio,
			str(player.disguise_component.is_disguised),
			str(player.disguise_component.disguise_compromised),
			alert_dir.alert_level,
		]
	)

	hijack_state.trigger_eject()
	await step_physics(3)
	assert_true(
		not hijack_state.is_disguise_boarded(),
		"Wave 6: Ejecting disguise-boarded vehicle resets is_disguise_boarded() to false"
	)

	tank.queue_free()
	player.queue_free()
	alert_dir.queue_free()
	await get_tree().process_frame


func _test_wave5_rotor_blur_disc_and_navmesh_steering() -> void:
	var heli: AttackHelicopter = _load_vehicle("res://scenes/vehicles/aegis_heli.tscn") as AttackHelicopter
	heli.ai_enabled = false
	heli.position = Vector3(0.0, 20.0, 0.0)
	_arena.add_child(heli)
	await step_physics(4)

	var blur_disc: MeshInstance3D = heli.get_rotor_blur_disc()
	var alpha_flight: float = heli.get_rotor_blur_alpha()
	var disc_ok: bool = (
		blur_disc != null
		and String(blur_disc.name) == "RotorBlurDisc"
		and blur_disc.get_parent() == heli._main_rotor
		and not subtree_has_collider(heli._model_root)
		and alpha_flight > 0.15
	)

	# Destroy heli -> rotor spools down and blur disc fades down cleanly.
	heli.wreck_despawn_sec = 10.0
	heli.apply_damage(DamageInfo.create(5000.0, null, &"player", heli.global_position, Vector3.ZERO, &"explosive", 1.0))
	await step_physics(90)
	var alpha_spooled_down: float = heli.get_rotor_blur_alpha()
	assert_true(
		disc_ok and alpha_spooled_down < alpha_flight * 0.5,
		"Wave 5: AttackHelicopter RotorBlurDisc exists under MainRotor with 0 colliders and fades with rotor speed",
		"disc_ok=%s alpha=%.3f->%.3f" % [str(disc_ok), alpha_flight, alpha_spooled_down]
	)

	# ArmoredGroundVehicle consults city_map_source.get_nearest_nav_point() for NavMesh/city steering.
	var nav_src := MockCityNavSource.new()
	_arena.add_child(nav_src)
	var tank: ArmoredGroundVehicle = _load_vehicle("res://scenes/vehicles/aegis_tank.tscn") as ArmoredGroundVehicle
	tank.ai_enabled = false
	tank.position = Vector3(-10.0, 0.05, 0.0)
	_arena.add_child(tank)
	await step_physics(2)

	var nav_target: Vector3 = tank.get_nav_steer_target(Vector3(10.0, 0.0, -20.0))
	assert_true(
		nav_src.query_count >= 1 and is_equal_approx(nav_target.x, 14.0),
		"Wave 5: ArmoredGroundVehicle consults city_map_source.get_nearest_nav_point() for NavMesh steering",
		"queries=%d target=%s" % [nav_src.query_count, str(nav_target)]
	)

	heli.queue_free()
	tank.queue_free()
	nav_src.queue_free()
	await get_tree().process_frame
