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


class MockTrooperTarget extends Node3D:
	func _ready() -> void:
		add_to_group(&"aegis")

	func get_faction() -> StringName:
		return &"aegis"

	func is_dead() -> bool:
		return false

	func is_patsy_framed() -> bool:
		return false


class MockSideEventBeacon extends Node3D:
	var interact_radius: float = 6.0
	var event_title: String = "Rooftop Race"

	func _ready() -> void:
		add_to_group(&"side_event_beacon")

	func can_interact() -> bool:
		return true


func suite_name() -> String:
	return "blacklight_parity_m4_hud"


func run_suite() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()

	await _test_grab_state_priority_and_prompt_hierarchy()
	await _test_proximity_prompts_without_lock_on()
	await _test_vision_mode_tinting_and_hide_hud_contract()
	await _test_memory_flashback_pulse_and_comfort_attenuation()
	await _test_patsy_devastator_shield_and_event_beacon_cues()
	await _test_hud_clean_layout_at_1920x1080()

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
	bus.vehicle_hijacked.emit(null, veh_target, &"aegis_tank")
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


func _test_memory_flashback_pulse_and_comfort_attenuation() -> void:
	var packed: PackedScene = ResourceLoader.load("res://scenes/ui/gameplay_hud.tscn") as PackedScene
	if packed == null:
		return

	var hud: GameplayHUD = packed.instantiate() as GameplayHUD
	hud.respect_hide_hud_cli = false
	add_child(hud)
	await get_tree().process_frame

	var bus: GameEventBus = GameEventBus.instance
	var overlay: Control = hud.find_child("MemoryFlashOverlay", true, false) as Control
	var idle_inactive: bool = overlay != null and not hud.is_memory_flash_active()

	# 1. Normal mode 0.8s neural memory flash pulse on web_node_unlocked.
	bus.web_node_unlocked.emit(&"mem_01_morgue_orderly", "MORGUE BREACH")
	var normal_active: bool = hud.is_memory_flash_active() and overlay != null and overlay.visible
	var normal_alpha: float = hud.get_memory_flash_alpha()
	var toast_snapshot: String = hud.last_toast_text
	var toast_has_title: bool = toast_snapshot.contains("MORGUE BREACH")

	# 2. Comfort Mode (F4) attenuates flash peak alpha cleanly.
	bus.comfort_mode_toggled.emit(true)
	bus.web_node_unlocked.emit(&"mem_02_terminal_intercept", "TERMINAL RELEASE")
	var comfort_alpha: float = hud.get_memory_flash_alpha()
	var comfort_attenuated: bool = comfort_alpha > 0.0 and comfort_alpha < normal_alpha * 0.55

	# 3. Stepping >= 0.8s completes and hides MemoryFlashOverlay.
	for _i: int in range(20):
		hud._process(0.05)
	var expired_cleanly: bool = not hud.is_memory_flash_active() and (overlay == null or not overlay.visible)

	bus.comfort_mode_toggled.emit(false)
	remove_child(hud)
	hud.free()
	await get_tree().process_frame

	assert_true(
		idle_inactive and normal_active and normal_alpha >= 0.60 and toast_has_title and comfort_attenuated and expired_cleanly,
		"M4: GameplayHUD triggers 0.8s MemoryFlashOverlay neural pulse + dossier banner on web_node_unlocked and attenuates in Comfort Mode",
		"idle=%s active=%s norm_a=%.2f comf_a=%.2f toast='%s' expired=%s" % [
			str(idle_inactive), str(normal_active), normal_alpha, comfort_alpha, toast_snapshot, str(expired_cleanly)
		]
	)


func _test_patsy_devastator_shield_and_event_beacon_cues() -> void:
	var packed: PackedScene = ResourceLoader.load("res://scenes/ui/gameplay_hud.tscn") as PackedScene
	if packed == null:
		return

	var player := MockHudPlayer.new()
	player.position = Vector3.ZERO
	add_child(player)

	var trooper := MockTrooperTarget.new()
	trooper.position = Vector3(0.0, 0.0, -5.0)
	add_child(trooper)

	var beacon := MockSideEventBeacon.new()
	beacon.position = Vector3(2.0, 0.0, 0.0)
	add_child(beacon)

	var hud: GameplayHUD = packed.instantiate() as GameplayHUD
	hud.respect_hide_hud_cli = false
	add_child(hud)
	await get_tree().process_frame

	var bus: GameEventBus = GameEventBus.instance
	var p_nodes: Dictionary = _get_prompt_nodes(hud)
	var prompt_lbl: Label = p_nodes["label"] as Label
	var prompt_panel: Control = p_nodes["panel"] as Control

	# 1. Active Devastator indicator near Critical Mass gauge (ready & cycled).
	bus.player_health_changed.emit(100.0, 100.0, 1.0)
	var dev_vis_ready: bool = hud.is_devastator_indicator_visible()
	var dev_gs_text: String = hud.get_active_devastator_text()
	hud.set_active_devastator(&"tendril_barrage", true)
	var dev_tb_text: String = hud.get_active_devastator_text()
	hud.set_active_devastator(&"critical_pain", true)
	var dev_cp_text: String = hud.get_active_devastator_text()
	bus.player_health_changed.emit(100.0, 100.0, 0.0)

	# 2. Shield active cue ([ALT] BLOCK) toggles cleanly with Shield defensive power.
	var shield_off_hidden: bool = not hud.is_shield_block_cue_visible()
	bus.power_changed.emit(&"defensive", &"shield")
	var shield_lbl: Label = hud.find_child("ShieldBlockCueLabel", true, false) as Label
	var shield_on_ok: bool = hud.is_shield_block_cue_visible() and shield_lbl != null and shield_lbl.text.contains("[ALT] BLOCK")
	bus.power_changed.emit(&"defensive", &"none")
	var shield_cleared: bool = not hud.is_shield_block_cue_visible()

	# 3. Patsy contextual prompt ([T] PATSY) when disguised as military & locked on trooper at Alert <= 2.
	bus.disguise_changed.emit(&"aegis_trooper", true)
	bus.alert_level_changed.emit(2, 0.0, Vector3.ZERO)
	bus.target_lock_changed.emit(trooper)
	var patsy_prompt_shown: bool = prompt_lbl != null and prompt_lbl.text.contains("[T] PATSY")
	bus.alert_level_changed.emit(3, 0.0, Vector3.ZERO)
	var patsy_hidden_high_alert: bool = prompt_lbl != null and not prompt_lbl.text.contains("[T] PATSY")
	bus.target_lock_changed.emit(null)
	bus.alert_level_changed.emit(0, 0.0, Vector3.ZERO)
	bus.disguise_changed.emit(&"zero", false)

	# 4. EventBus.patsy_triggered flashes tactical radio toast.
	bus.patsy_triggered.emit(player, trooper, 12.0)
	var patsy_toast_ok: bool = hud.last_toast_text.contains("PATSY FRAMED — FRIENDLY FIRE ACTIVE")

	# 5. Proximity [E] START EVENT prompt when player is near a side_event_beacon node.
	await _wait_for_hud_poll()
	var beacon_prompt_ok: bool = prompt_panel != null and prompt_panel.visible and prompt_lbl != null and prompt_lbl.text.contains("[E] START EVENT")
	beacon.position = Vector3(60.0, 0.0, 0.0)
	await _wait_for_hud_poll()
	var beacon_cleared: bool = prompt_panel != null and not prompt_panel.visible

	remove_child(hud)
	hud.free()
	remove_child(beacon)
	beacon.free()
	remove_child(trooper)
	trooper.free()
	remove_child(player)
	player.free()
	await get_tree().process_frame

	assert_true(
		dev_vis_ready and dev_gs_text.contains("GROUNDSPIKE") and dev_gs_text.contains("[F]") and dev_gs_text.contains("[X]")
		and dev_tb_text.contains("TENDRIL BARRAGE") and dev_cp_text.contains("CRITICAL PAIN")
		and shield_off_hidden and shield_on_ok and shield_cleared
		and patsy_prompt_shown and patsy_hidden_high_alert and patsy_toast_ok
		and beacon_prompt_ok and beacon_cleared,
		"M4: GameplayHUD displays active devastator indicator, [ALT] BLOCK cue, [T] PATSY prompt & radio toast, and proximity [E] START EVENT",
		"dev=(%s,'%s','%s','%s') shield=(%s,%s,%s) patsy=(%s,%s,%s) beacon=(%s,%s)" % [
			str(dev_vis_ready), dev_gs_text, dev_tb_text, dev_cp_text,
			str(shield_off_hidden), str(shield_on_ok), str(shield_cleared),
			str(patsy_prompt_shown), str(patsy_hidden_high_alert), str(patsy_toast_ok),
			str(beacon_prompt_ok), str(beacon_cleared),
		]
	)


func _test_hud_clean_layout_at_1920x1080() -> void:
	var packed: PackedScene = ResourceLoader.load("res://scenes/ui/gameplay_hud.tscn") as PackedScene
	if packed == null:
		return

	var sv := SubViewport.new()
	sv.size = Vector2i(1920, 1080)
	sv.render_target_update_mode = SubViewport.UPDATE_ONCE
	add_child(sv)

	var hud: GameplayHUD = packed.instantiate() as GameplayHUD
	hud.respect_hide_hud_cli = false
	sv.add_child(hud)
	await get_tree().process_frame
	await get_tree().process_frame

	var bus: GameEventBus = GameEventBus.instance
	bus.player_health_changed.emit(100.0, 100.0, 1.0)
	bus.power_changed.emit(&"defensive", &"shield")
	bus.alert_level_changed.emit(4, 15.0, Vector3.ZERO)
	bus.mission_started.emit(&"m01_outbreak_awakening", "M01: Outbreak Awakening — Sector Lockdown Protocol")
	bus.mission_objective_updated.emit(
		&"m01_outbreak_awakening",
		"[RADIO] ELENA: Aegis gunships are locking down Midtown Avenue — scale the high-rise rooftop beacon to survey the outbreak perimeter and evade patrol sweeps.",
		0.5,
		Vector3(0.0, 20.0, -40.0)
	)
	await get_tree().process_frame

	var mission_lbl: Label = hud.find_child("MissionObjectiveLabel", true, false) as Label
	var top_center_ctrl: Control = hud.find_child("TopCenterCluster", true, false) as Control
	var wrap_ok: bool = (
		mission_lbl != null
		and mission_lbl.autowrap_mode == TextServer.AUTOWRAP_WORD_SMART
		and top_center_ctrl != null
		and top_center_ctrl.size.x <= 445.0
	)

	var bounds := Rect2(Vector2.ZERO, Vector2(1920.0, 1080.0))
	var root_ctrl: Control = hud.find_child("HudRoot", true, false) as Control
	var root_ok: bool = root_ctrl != null and root_ctrl.size == Vector2(1920.0, 1080.0)

	var cluster_names: PackedStringArray = [
		"TopLeftCluster",
		"TopCenterCluster",
		"AlertIndicatorUI",
		"BottomLeftCluster",
		"BottomRightPowerCluster",
		"ActionPromptPanel",
	]
	var rects: Array[Rect2] = []
	var all_inside: bool = true
	var bad_clusters: Array[String] = []
	for cname: String in cluster_names:
		var c: Control = hud.find_child(cname, true, false) as Control
		if c == null:
			all_inside = false
			bad_clusters.append("%s:missing" % cname)
			continue
		var r: Rect2 = c.get_global_rect()
		if r.size.x <= 0.0 or r.size.y <= 0.0 or not bounds.encloses(r):
			all_inside = false
			bad_clusters.append("%s:%s" % [cname, str(r)])
		rects.append(r)

	var no_overlap: bool = true
	for i: int in range(rects.size()):
		for j: int in range(i + 1, rects.size()):
			if rects[i].intersects(rects[j]):
				no_overlap = false
				bad_clusters.append("overlap(%s,%s)" % [cluster_names[i], cluster_names[j]])

	# Also verify 1280x720 with the same long [RADIO] objective stays bounded & never collides with AlertIndicatorUI!
	sv.size = Vector2i(1280, 720)
	await get_tree().process_frame
	await get_tree().process_frame
	var bounds_720 := Rect2(Vector2.ZERO, Vector2(1280.0, 720.0))
	var tc_720: Rect2 = top_center_ctrl.get_global_rect() if top_center_ctrl != null else Rect2()
	var alert_ctrl: Control = hud.find_child("AlertIndicatorUI", true, false) as Control
	var al_720: Rect2 = alert_ctrl.get_global_rect() if alert_ctrl != null else Rect2()
	var tl_ctrl: Control = hud.find_child("TopLeftCluster", true, false) as Control
	var tl_720: Rect2 = tl_ctrl.get_global_rect() if tl_ctrl != null else Rect2()
	var layout_720_ok: bool = (
		tc_720.size.x <= 445.0
		and bounds_720.encloses(tc_720)
		and not tc_720.intersects(al_720)
		and not tc_720.intersects(tl_720)
	)

	sv.remove_child(hud)
	hud.free()
	remove_child(sv)
	sv.free()
	await get_tree().process_frame

	assert_true(
		root_ok and wrap_ok and all_inside and no_overlap and layout_720_ok,
		"M4: GameplayHUD wraps long [RADIO] objectives cleanly inside 440px and stays collision-free at 1920x1080 and 1280x720",
		"root_ok=%s wrap=%s inside=%s no_overlap=%s 720p=%s tc720=%s al720=%s issues=%s" % [
			str(root_ok), str(wrap_ok), str(all_inside), str(no_overlap), str(layout_720_ok), str(tc_720), str(al_720), str(bad_clusters)
		]
	)
