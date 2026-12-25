extends TestSuiteBase

## Milestone M4 Black-Box Acceptance Suite:
## Verifies Proximity Contextual Prompts & HUD Polish:
##   - GameplayHUD player_state_changed GrabState prompt priority above critical_mass >= 0.99
##   - GrabState held consumable includes [R] CONSUME
##   - Proximity [E] HIJACK / [R] CONSUME / [E] GRAB without hard lock-on
##   - Vision Mode INFECTED / THERMAL indicator tinting on ActivePowerLabel
##   - --hide-hud contract & clean EventBus teardown


class MockHudPlayer extends Node3D:
	var near_hijack: Node3D = null
	var near_consume: Node3D = null
	var near_grab: Node3D = null

	func _ready() -> void:
		add_to_group(&"player")

	func find_nearest_hijackable() -> Node3D:
		return near_hijack

	func find_nearest_consumable() -> Node3D:
		return near_consume

	func find_nearest_grabbable() -> Node3D:
		return near_grab


class MockHijackTarget extends Node3D:
	var hijackable: bool = true

	func _ready() -> void:
		add_to_group(&"hijackable")

	func can_be_hijacked() -> bool:
		return hijackable


class MockConsumeTarget extends Node3D:
	var consumable: bool = true

	func _ready() -> void:
		add_to_group(&"consumable")

	func can_be_consumed() -> bool:
		return consumable


class MockGrabTarget extends Node3D:
	var grabbable: bool = true

	func _ready() -> void:
		add_to_group(&"throwable")

	func can_be_grabbed() -> bool:
		return grabbable


func suite_name() -> String:
	return "prototype_parity_m4_hud"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	await _test_grab_state_priority_and_prompt_hierarchy()
	await _test_proximity_prompts_without_lock_on()
	await _test_vision_mode_tinting_and_hide_hud_contract()

	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()


func _wait_for_hud_poll() -> void:
	var start_ms: int = Time.get_ticks_msec()
	var frames: int = 0
	while Time.get_ticks_msec() - start_ms < 160 or frames < 3:
		await get_tree().process_frame
		frames += 1
		if frames >= 120:
			break


func _get_prompt_nodes(hud: GameplayHUD) -> Dictionary:
	var lbl: Label = hud.find_child("ActionPromptLabel", true, false) as Label
	var panel: Control = lbl.get_parent().get_parent() as Control if (lbl != null and lbl.get_parent() != null) else null
	return {"label": lbl, "panel": panel}


func _test_grab_state_priority_and_prompt_hierarchy() -> void:
	var packed: PackedScene = ResourceLoader.load("res://scenes/ui/gameplay_hud.tscn") as PackedScene
	assert_true(packed != null, "M4: Load gameplay_hud.tscn")
	if packed == null:
		return

	var hud: GameplayHUD = packed.instantiate() as GameplayHUD
	hud.respect_hide_hud_cli = false
	add_child(hud)
	await get_tree().process_frame

	var p_nodes: Dictionary = _get_prompt_nodes(hud)
	var prompt_lbl: Label = p_nodes["label"] as Label
	var prompt_panel: Control = p_nodes["panel"] as Control
	var bus: GameEventBus = GameEventBus.instance

	# 1. Critical Mass >= 0.99 shows [F] DEVASTATOR READY
	bus.player_health_changed.emit(100.0, 100.0, 1.0)
	var dev_text: String = prompt_lbl.text if prompt_lbl != null else ""
	var dev_vis: bool = prompt_panel != null and prompt_panel.visible

	# 2. Entering GrabState overrides critical_mass >= 0.99!
	bus.player_state_changed.emit(&"IdleState", &"GrabState")
	var grab_text: String = prompt_lbl.text if prompt_lbl != null else ""
	var grab_vis: bool = prompt_panel != null and prompt_panel.visible

	# 3. Grabbing a consumable target appends [R] CONSUME
	var cons_target := MockConsumeTarget.new()
	add_child(cons_target)
	bus.object_grabbed.emit(null, cons_target)
	var grab_cons_text: String = prompt_lbl.text if prompt_lbl != null else ""

	# 4. Active vehicle overrides GrabState
	var veh_target := Node3D.new()
	add_child(veh_target)
	bus.vehicle_hijacked.emit(null, veh_target, &"blackwatch_tank")
	var veh_text: String = prompt_lbl.text if prompt_lbl != null else ""

	# 5. Custom override overrides vehicle; Power Wheel hides prompt completely
	hud.set_contextual_prompt("CUSTOM OVERRIDE PROMPT")
	var custom_text: String = prompt_lbl.text if prompt_lbl != null else ""
	bus.power_wheel_toggled.emit(true)
	var hidden_in_wheel: bool = prompt_panel != null and not prompt_panel.visible

	# Restore clean state
	bus.power_wheel_toggled.emit(false)
	hud.set_contextual_prompt("")
	bus.vehicle_exited.emit(null, veh_target)
	bus.player_state_changed.emit(&"GrabState", &"IdleState")
	await get_tree().process_frame
	var back_to_dev: String = prompt_lbl.text if prompt_lbl != null else ""

	remove_child(cons_target)
	cons_target.free()
	remove_child(veh_target)
	veh_target.free()
	remove_child(hud)
	hud.free()
	await get_tree().process_frame

	assert_true(
		dev_vis and dev_text.contains("DEVASTATOR READY")
		and grab_vis and grab_text.contains("[LMB] THROW") and grab_text.contains("[E] DROP") and not grab_text.contains("CONSUME")
		and grab_cons_text.contains("[LMB] THROW") and grab_cons_text.contains("[R] CONSUME")
		and veh_text.contains("[E] EJECT")
		and custom_text == "CUSTOM OVERRIDE PROMPT"
		and hidden_in_wheel
		and back_to_dev.contains("DEVASTATOR READY"),
		"M4: GameplayHUD enforces prompt hierarchy (PowerWheel > Custom > Vehicle > GrabState > CriticalMass)",
		"dev='%s' grab='%s' grab_cons='%s' veh='%s' wheel_hidden=%s back='%s'" % [
			dev_text, grab_text, grab_cons_text, veh_text, str(hidden_in_wheel), back_to_dev
		]
	)


func _test_proximity_prompts_without_lock_on() -> void:
	var packed: PackedScene = ResourceLoader.load("res://scenes/ui/gameplay_hud.tscn") as PackedScene
	if packed == null:
		return

	var player := MockHudPlayer.new()
	add_child(player)

	var hijack_target := MockHijackTarget.new()
	var consume_target := MockConsumeTarget.new()
	var grab_target := MockGrabTarget.new()
	add_child(hijack_target)
	add_child(consume_target)
	add_child(grab_target)

	var hud: GameplayHUD = packed.instantiate() as GameplayHUD
	hud.respect_hide_hud_cli = false
	add_child(hud)
	await get_tree().process_frame

	var p_nodes: Dictionary = _get_prompt_nodes(hud)
	var prompt_lbl: Label = p_nodes["label"] as Label
	var prompt_panel: Control = p_nodes["panel"] as Control

	assert_true(hud.locked_target == null, "M4: Precondition locked_target == null for proximity prompt test")

	# 1. Hijackable priority over consumable & grabbable
	player.near_hijack = hijack_target
	player.near_consume = consume_target
	player.near_grab = grab_target
	await _wait_for_hud_poll()
	var hijack_vis: bool = prompt_panel != null and prompt_panel.visible
	var hijack_txt: String = prompt_lbl.text if prompt_lbl != null else ""

	# 2. Consumable priority over grabbable
	player.near_hijack = null
	await _wait_for_hud_poll()
	var consume_vis: bool = prompt_panel != null and prompt_panel.visible
	var consume_txt: String = prompt_lbl.text if prompt_lbl != null else ""

	# 3. Grabbable fallback
	player.near_consume = null
	await _wait_for_hud_poll()
	var grab_vis: bool = prompt_panel != null and prompt_panel.visible
	var grab_txt: String = prompt_lbl.text if prompt_lbl != null else ""

	# 4. Out of range hides prompt
	player.near_grab = null
	await _wait_for_hud_poll()
	var clear_hidden: bool = prompt_panel != null and not prompt_panel.visible

	remove_child(hud)
	hud.free()
	remove_child(hijack_target)
	hijack_target.free()
	remove_child(consume_target)
	consume_target.free()
	remove_child(grab_target)
	grab_target.free()
	remove_child(player)
	player.free()
	await get_tree().process_frame

	assert_true(
		hijack_vis and hijack_txt == "[E] HIJACK"
		and consume_vis and consume_txt == "[R] CONSUME"
		and grab_vis and grab_txt == "[E] GRAB"
		and clear_hidden,
		"M4: GameplayHUD shows proximity [E] HIJACK / [R] CONSUME / [E] GRAB without lock-on and hides when clear",
		"hijack='%s'(%s) consume='%s'(%s) grab='%s'(%s) hidden=%s" % [
			hijack_txt, str(hijack_vis), consume_txt, str(consume_vis), grab_txt, str(grab_vis), str(clear_hidden)
		]
	)


func _test_vision_mode_tinting_and_hide_hud_contract() -> void:
	var packed: PackedScene = ResourceLoader.load("res://scenes/ui/gameplay_hud.tscn") as PackedScene
	if packed == null:
		return

	var hud: GameplayHUD = packed.instantiate() as GameplayHUD
	hud.respect_hide_hud_cli = true
	add_child(hud)
	await get_tree().process_frame

	# Without --hide-hud in test_runner, GameplayHUD stays visible by default
	var default_visible: bool = hud.visible
	var power_lbl: Label = hud.find_child("PowerFlashLabel", true, false) as Label
	var bus: GameEventBus = GameEventBus.instance

	# 1. INFECTED vision indicator + warm amber-crimson tint
	bus.vision_mode_changed.emit(&"infected")
	var inf_txt: String = power_lbl.text if power_lbl != null else ""
	var inf_col: Color = power_lbl.get_theme_color(&"font_color") if power_lbl != null else Color.BLACK
	var inf_alpha: float = hud.get_power_hud_alpha()

	# 2. THERMAL vision indicator + cool steel-cyan tint
	bus.vision_mode_changed.emit(&"thermal")
	var thm_txt: String = power_lbl.text if power_lbl != null else ""
	var thm_col: Color = power_lbl.get_theme_color(&"font_color") if power_lbl != null else Color.BLACK

	# 3. NORMAL vision removes indicator
	bus.vision_mode_changed.emit(&"normal")
	var norm_txt: String = power_lbl.text if power_lbl != null else ""

	# 4. --hide-hud contract present in script
	var hud_script: GDScript = hud.get_script() as GDScript
	var has_hide_hud_contract: bool = hud_script != null and hud_script.source_code.contains("--hide-hud")

	# 5. Clean teardown: emitting vision_mode_changed / player_state_changed after free must not crash
	remove_child(hud)
	hud.free()
	bus.vision_mode_changed.emit(&"infected")
	bus.player_state_changed.emit(&"IdleState", &"GrabState")
	bus.vision_mode_changed.emit(&"normal")
	bus.player_state_changed.emit(&"GrabState", &"IdleState")
	await get_tree().process_frame

	assert_true(
		default_visible
		and has_hide_hud_contract
		and inf_alpha >= 0.90
		and inf_txt.contains("INFECTED") and inf_col.r > inf_col.b
		and thm_txt.contains("THERMAL") and thm_col.b > thm_col.r
		and not norm_txt.contains("INFECTED") and not norm_txt.contains("THERMAL"),
		"M4: GameplayHUD tints INFECTED/THERMAL vision flash labels distinctly, brightens power emblem, preserves --hide-hud, and disconnects cleanly",
		"vis=%s hide_hud=%s inf_a=%.2f inf='%s'(%s) thm='%s'(%s) norm='%s'" % [
			str(default_visible), str(has_hide_hud_contract), inf_alpha, inf_txt, str(inf_col), thm_txt, str(thm_col), norm_txt
		]
	)
