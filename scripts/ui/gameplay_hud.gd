class_name GameplayHUD
extends CanvasLayer

## Authentic Prototype (2009) Minimalist Cinematic Gameplay HUD:
## - Top-Left: Numberless unified crimson Health bar seamlessly extending into an electric-blue
##   Critical Mass overcharge tip + transient +EP gain popup.
## - Bottom-Left: Real Manhattan circular street MinimapRadar with welded upper-right Disguise/Alert
##   Shutter Eye dial (no permanent district badge; brief district whisper banner on zone crossing).
## - Top-Right: High-alert/Strike-Team-only AlertIndicatorUI (suspicion handled by Minimap Shutter).
## - Bottom-Right: Auto-dimming pure vector Power & Vision medallion cluster (fades low when unarmed).
## - Bottom-Center: Context-only interaction prompt (PowerWheel > Custom > Vehicle > Grab > Devastator > Proximity).

const COLOR_CRIMSON := Color(0.70, 0.09, 0.10, 1.0)
const COLOR_CRIMSON_BRIGHT := Color(0.88, 0.14, 0.15, 1.0)
const COLOR_CRIT_BLUE := Color(0.18, 0.72, 1.0, 1.0)
const COLOR_CRIT_BLUE_HOT := Color(0.72, 0.94, 1.0, 1.0)
const COLOR_AMBER := Color(0.92, 0.68, 0.20, 1.0)
const COLOR_STEEL_BLUE := Color(0.38, 0.68, 0.94, 1.0)
const COLOR_TEXT := Color(0.94, 0.95, 0.97, 0.97)
const COLOR_SUBTEXT := Color(0.76, 0.80, 0.86, 0.88)
const COLOR_VISION_INFECTED := Color(0.96, 0.44, 0.22, 0.98)
const COLOR_VISION_THERMAL := Color(0.34, 0.84, 0.98, 0.98)

const PROXIMITY_POLL_INTERVAL: float = 0.12
const EP_POPUP_DURATION: float = 3.2
const POWER_FLASH_DURATION: float = 2.2
const DISTRICT_BANNER_DURATION: float = 2.8
const MEMORY_FLASH_DURATION: float = 0.8
const DEVASTATOR_CYCLE_FLASH_DURATION: float = 3.2
const SIDE_EVENT_BEACON_DEFAULT_RADIUS: float = 5.5
const UNARMED_POWER_EMBLEM_ALPHA: float = 0.22
const ACTIVE_POWER_EMBLEM_ALPHA: float = 0.96

@export var respect_hide_hud_cli: bool = true

var current_hp: float = 100.0
var max_hp: float = 100.0
var critical_mass: float = 0.0
var max_critical_mass: float = 1.0
var active_ep: int = 0
var active_offensive_power: StringName = &"fists"
var active_defensive_power: StringName = &"none"
var active_devastator_id: StringName = &"groundspike_graveyard"
var active_vision_mode: StringName = &"normal"
var active_disguise_id: StringName = &"zero"
var is_disguised: bool = false
var stealth_state: StringName = &"clear"
var suspicion_ratio: float = 0.0
var evasion_progress: float = 0.0
var alert_level: int = 0
var comfort_mode: bool = false
var active_vehicle: Node3D = null
var active_vehicle_type: StringName = &""
var locked_target: Node3D = null
var active_mission_title: String = ""
var active_objective_text: String = ""
var active_objective_progress: float = 0.0
var active_objective_pos: Vector3 = Vector3.ZERO
var current_district_name: String = "YELLOW QUARANTINE"
var current_zone_type: StringName = &"yellow_quarantine"
var side_event_active: bool = false
var side_event_remaining: float = 0.0
var last_toast_text: String = ""

var _root: Control
var _vitals_gauge: _VitalsGaugeCanvas
var _devastator_panel: PanelContainer
var _devastator_ribbon: _SmokedRibbonBg
var _devastator_label: Label
var _ep_popup_label: Label
var _vehicle_panel: PanelContainer
var _vehicle_title_label: Label
var _vehicle_hp_bar: ProgressBar
var _vehicle_ammo_label: Label

var _mission_panel: PanelContainer
var _mission_ribbon: _SmokedRibbonBg
var _mission_title_label: Label
var _mission_obj_label: Label
var _mission_dist_label: Label
var _mission_progress_bar: ProgressBar
var _side_event_panel: PanelContainer
var _side_event_label: Label
var _toast_panel: PanelContainer
var _toast_ribbon: _SmokedRibbonBg
var _toast_title_label: Label
var _toast_body_label: Label
var _district_banner_panel: PanelContainer
var _district_banner_ribbon: _SmokedRibbonBg
var _district_banner_label: Label

var _disguise_tag_label: Label
var _power_emblem_canvas: _ActivePowerEmblemCanvas
var _power_flash_label: Label
var _shield_block_cue_label: Label

var _prompt_panel: PanelContainer
var _prompt_ribbon: _SmokedRibbonBg
var _prompt_label: Label
var _vignette_overlay: ColorRect
var _consume_flash_overlay: ColorRect
var _memory_flash_overlay: _MemoryFlashOverlay
var _lock_reticle: Control

var minimap_radar: MinimapRadar
var alert_indicator: AlertIndicatorUI

var _toast_timer: float = 0.0
var _ep_popup_timer: float = 0.0
var _power_flash_timer: float = 0.0
var _devastator_cycle_flash_timer: float = 0.0
var _district_banner_timer: float = 0.0
var _memory_flash_timer: float = 0.0
var _memory_flash_title: String = ""
var _has_seen_initial_zone: bool = false
var _power_emblem_alpha: float = UNARMED_POWER_EMBLEM_ALPHA
var _consume_flash_alpha: float = 0.0
var _is_shield_blocking: bool = false
var _player_world_pos: Vector3 = Vector3.ZERO
var _custom_prompt_override: String = ""
var _power_wheel_open: bool = false
var _hp_lag_ratio: float = 1.0
var _pulse_time: float = 0.0
var _font_bold: FontVariation = null
var _font_reg: FontVariation = null
var _current_player_state: StringName = &""
var _held_grab_target: Node3D = null
var _near_hijackable: Node3D = null
var _near_consumable: Node3D = null
var _near_grabbable: Node3D = null
var _near_patsy_target: Node3D = null
var _near_event_beacon: Node3D = null
var _proximity_poll_timer: float = 0.0


func _ready() -> void:
	layer = 5
	_init_fonts()
	_build_ui()
	_sync_from_game_state()
	_connect_events()
	_refresh_all()
	_power_emblem_alpha = _get_target_power_emblem_alpha()
	if _power_emblem_canvas != null:
		_power_emblem_canvas.modulate.a = _power_emblem_alpha
	if respect_hide_hud_cli and _has_hide_hud_arg():
		visible = false


func _exit_tree() -> void:
	_disconnect_events()
	_held_grab_target = null
	_near_hijackable = null
	_near_consumable = null
	_near_grabbable = null
	_near_patsy_target = null
	_near_event_beacon = null
	active_vehicle = null
	locked_target = null


func _init_fonts() -> void:
	if ThemeDB.fallback_font == null:
		return
	_font_bold = FontVariation.new()
	_font_bold.base_font = ThemeDB.fallback_font
	_font_bold.variation_embolden = 0.30
	_font_bold.spacing_glyph = 1

	_font_reg = FontVariation.new()
	_font_reg.base_font = ThemeDB.fallback_font
	_font_reg.variation_embolden = 0.08
	_font_reg.spacing_glyph = 1


func _style_label(lbl: Label, size_px: int, col: Color, bold: bool = false) -> void:
	var f: Font = (_font_bold if bold else _font_reg)
	if f != null:
		lbl.add_theme_font_override(&"font", f)
	lbl.add_theme_font_size_override(&"font_size", size_px)
	lbl.add_theme_color_override(&"font_color", col)
	lbl.add_theme_color_override(&"font_shadow_color", Color(0.0, 0.0, 0.0, 0.90))
	lbl.add_theme_constant_override(&"shadow_offset_x", 1)
	lbl.add_theme_constant_override(&"shadow_offset_y", 1)
	lbl.add_theme_constant_override(&"shadow_outline_size", 2)
	lbl.add_theme_color_override(&"font_outline_color", Color(0.02, 0.024, 0.032, 0.78))
	lbl.add_theme_constant_override(&"outline_size", 1)


func _has_hide_hud_arg() -> bool:
	var all_args: PackedStringArray = OS.get_cmdline_args()
	all_args.append_array(OS.get_cmdline_user_args())
	for arg: String in all_args:
		if arg == "--hide-hud":
			return true
	return false


func _connect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	_safe_connect(bus.player_health_changed, _on_player_health_changed)
	_safe_connect(bus.player_state_changed, _on_player_state_changed)
	_safe_connect(bus.player_telemetry_updated, _on_player_telemetry_updated)
	_safe_connect(bus.object_grabbed, _on_object_grabbed)
	_safe_connect(bus.object_thrown, _on_object_thrown)
	_safe_connect(bus.power_changed, _on_power_changed)
	_safe_connect(bus.power_wheel_toggled, _on_power_wheel_toggled)
	_safe_connect(bus.vision_mode_changed, _on_vision_mode_changed)
	_safe_connect(bus.disguise_changed, _on_disguise_changed)
	_safe_connect(bus.stealth_state_changed, _on_stealth_state_changed)
	_safe_connect(bus.alert_level_changed, _on_alert_level_changed)
	_safe_connect(bus.ep_changed, _on_ep_changed)
	_safe_connect(bus.vehicle_hijacked, _on_vehicle_hijacked)
	_safe_connect(bus.vehicle_exited, _on_vehicle_exited)
	_safe_connect(bus.vehicle_destroyed, _on_vehicle_destroyed)
	_safe_connect(bus.target_lock_changed, _on_target_lock_changed)
	_safe_connect(bus.zone_entered, _on_zone_entered)
	_safe_connect(bus.mission_started, _on_mission_started)
	_safe_connect(bus.mission_objective_updated, _on_mission_objective_updated)
	_safe_connect(bus.mission_completed, _on_mission_completed)
	_safe_connect(bus.mission_failed, _on_mission_failed)
	_safe_connect(bus.side_event_started, _on_side_event_started)
	_safe_connect(bus.side_event_completed, _on_side_event_completed)
	_safe_connect(bus.web_node_unlocked, _on_web_node_unlocked)
	_safe_connect(bus.patsy_triggered, _on_patsy_triggered)
	_safe_connect(bus.devastator_triggered, _on_devastator_triggered)
	_safe_connect(bus.entity_consumed, _on_entity_consumed)
	_safe_connect(bus.upgrade_purchased, _on_upgrade_purchased)
	_safe_connect(bus.comfort_mode_toggled, _on_comfort_mode_toggled)
	if bus.has_signal(&"district_changed"):
		if not bus.is_connected(&"district_changed", _on_district_changed_dynamic):
			bus.connect(&"district_changed", _on_district_changed_dynamic)
	if bus.has_signal(&"devastator_changed"):
		if not bus.is_connected(&"devastator_changed", _on_devastator_changed_dynamic):
			bus.connect(&"devastator_changed", _on_devastator_changed_dynamic)


func _disconnect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	_safe_disconnect(bus.player_health_changed, _on_player_health_changed)
	_safe_disconnect(bus.player_state_changed, _on_player_state_changed)
	_safe_disconnect(bus.player_telemetry_updated, _on_player_telemetry_updated)
	_safe_disconnect(bus.object_grabbed, _on_object_grabbed)
	_safe_disconnect(bus.object_thrown, _on_object_thrown)
	_safe_disconnect(bus.power_changed, _on_power_changed)
	_safe_disconnect(bus.power_wheel_toggled, _on_power_wheel_toggled)
	_safe_disconnect(bus.vision_mode_changed, _on_vision_mode_changed)
	_safe_disconnect(bus.disguise_changed, _on_disguise_changed)
	_safe_disconnect(bus.stealth_state_changed, _on_stealth_state_changed)
	_safe_disconnect(bus.alert_level_changed, _on_alert_level_changed)
	_safe_disconnect(bus.ep_changed, _on_ep_changed)
	_safe_disconnect(bus.vehicle_hijacked, _on_vehicle_hijacked)
	_safe_disconnect(bus.vehicle_exited, _on_vehicle_exited)
	_safe_disconnect(bus.vehicle_destroyed, _on_vehicle_destroyed)
	_safe_disconnect(bus.target_lock_changed, _on_target_lock_changed)
	_safe_disconnect(bus.zone_entered, _on_zone_entered)
	_safe_disconnect(bus.mission_started, _on_mission_started)
	_safe_disconnect(bus.mission_objective_updated, _on_mission_objective_updated)
	_safe_disconnect(bus.mission_completed, _on_mission_completed)
	_safe_disconnect(bus.mission_failed, _on_mission_failed)
	_safe_disconnect(bus.side_event_started, _on_side_event_started)
	_safe_disconnect(bus.side_event_completed, _on_side_event_completed)
	_safe_disconnect(bus.web_node_unlocked, _on_web_node_unlocked)
	_safe_disconnect(bus.patsy_triggered, _on_patsy_triggered)
	_safe_disconnect(bus.devastator_triggered, _on_devastator_triggered)
	_safe_disconnect(bus.entity_consumed, _on_entity_consumed)
	_safe_disconnect(bus.upgrade_purchased, _on_upgrade_purchased)
	_safe_disconnect(bus.comfort_mode_toggled, _on_comfort_mode_toggled)
	if bus.has_signal(&"district_changed") and bus.is_connected(&"district_changed", _on_district_changed_dynamic):
		bus.disconnect(&"district_changed", _on_district_changed_dynamic)
	if bus.has_signal(&"devastator_changed") and bus.is_connected(&"devastator_changed", _on_devastator_changed_dynamic):
		bus.disconnect(&"devastator_changed", _on_devastator_changed_dynamic)


func _safe_connect(sig: Signal, cb: Callable) -> void:
	if not sig.is_connected(cb):
		sig.connect(cb)


func _safe_disconnect(sig: Signal, cb: Callable) -> void:
	if sig.is_connected(cb):
		sig.disconnect(cb)


func _sync_from_game_state() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		return
	current_hp = gs.player_hp
	max_hp = maxf(gs.player_max_hp, 1.0)
	_hp_lag_ratio = clampf(current_hp / max_hp, 0.0, 1.0)
	critical_mass = gs.critical_mass
	max_critical_mass = maxf(gs.max_critical_mass, 1.0)
	active_ep = gs.ep
	active_offensive_power = gs.active_offensive_power
	active_defensive_power = gs.active_defensive_power
	active_vision_mode = gs.active_vision_mode
	active_disguise_id = gs.active_disguise_id
	is_disguised = gs.is_disguised
	stealth_state = gs.stealth_state
	suspicion_ratio = gs.suspicion_ratio
	alert_level = gs.alert_level
	if is_inside_tree():
		var player_node: Node = _find_active_player_node()
		if player_node != null:
			var sm_v: Variant = player_node.get(&"state_machine")
			if sm_v is Node:
				var sm_node: Node = sm_v as Node
				if sm_node.has_method(&"get_current_state_name"):
					var st_v: Variant = sm_node.call(&"get_current_state_name")
					if st_v is StringName:
						_current_player_state = st_v as StringName
					elif st_v is String:
						_current_player_state = StringName(st_v as String)


func _make_empty_style() -> StyleBoxEmpty:
	return StyleBoxEmpty.new()


func _make_slim_bar(fill_color: Color, height_px: float) -> ProgressBar:
	var bar := ProgressBar.new()
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bar.custom_minimum_size = Vector2(0.0, height_px)
	bar.max_value = 1.0
	bar.value = 0.0
	bar.show_percentage = false
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0.03, 0.036, 0.046, 0.65)
	var fill := StyleBoxFlat.new()
	fill.bg_color = fill_color
	bar.add_theme_stylebox_override(&"background", bg)
	bar.add_theme_stylebox_override(&"fill", fill)
	return bar


func _build_ui() -> void:
	_root = Control.new()
	_root.name = "HudRoot"
	_root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_root)

	# Full-screen subtle low-health border vignette & consume flash (always mouse-transparent).
	_vignette_overlay = ColorRect.new()
	_vignette_overlay.name = "LowHealthOverlay"
	_vignette_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vignette_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_vignette_overlay.color = Color(0.55, 0.04, 0.05, 0.0)
	_root.add_child(_vignette_overlay)

	_consume_flash_overlay = ColorRect.new()
	_consume_flash_overlay.name = "ConsumeFlashOverlay"
	_consume_flash_overlay.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_consume_flash_overlay.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_consume_flash_overlay.color = Color(0.62, 0.06, 0.07, 0.0)
	_root.add_child(_consume_flash_overlay)

	_memory_flash_overlay = _MemoryFlashOverlay.new()
	_memory_flash_overlay.name = "MemoryFlashOverlay"
	_memory_flash_overlay.visible = false
	_root.add_child(_memory_flash_overlay)

	# --- TOP-LEFT: Authentic Prototype 1 Numberless Unified Health + Blue Critical Mass Bar ---
	var top_left_box := VBoxContainer.new()
	top_left_box.name = "TopLeftCluster"
	top_left_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_left_box.position = Vector2(22.0, 18.0)
	top_left_box.custom_minimum_size = Vector2(336.0, 0.0)
	top_left_box.add_theme_constant_override(&"separation", 4)
	_root.add_child(top_left_box)

	_vitals_gauge = _VitalsGaugeCanvas.new()
	_vitals_gauge.name = "VitalsGaugeCanvas"
	_vitals_gauge.owner_hud = self
	_vitals_gauge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vitals_gauge.custom_minimum_size = Vector2(336.0, 32.0)
	top_left_box.add_child(_vitals_gauge)

	# Active Devastator Indicator directly below Critical Mass gauge (visible when ready or cycled).
	_devastator_panel = PanelContainer.new()
	_devastator_panel.name = "DevastatorIndicatorPanel"
	_devastator_panel.visible = false
	_devastator_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_devastator_panel.add_theme_stylebox_override(&"panel", _make_empty_style())
	top_left_box.add_child(_devastator_panel)

	_devastator_ribbon = _SmokedRibbonBg.new()
	_devastator_ribbon.accent_color = COLOR_CRIT_BLUE
	_devastator_ribbon.fade_mode = 1
	_devastator_panel.add_child(_devastator_ribbon)

	var dev_m := MarginContainer.new()
	dev_m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dev_m.add_theme_constant_override(&"margin_left", 10)
	dev_m.add_theme_constant_override(&"margin_top", 3)
	dev_m.add_theme_constant_override(&"margin_right", 14)
	dev_m.add_theme_constant_override(&"margin_bottom", 4)
	_devastator_panel.add_child(dev_m)

	_devastator_label = Label.new()
	_devastator_label.name = "DevastatorIndicatorLabel"
	_devastator_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style_label(_devastator_label, 10, COLOR_CRIT_BLUE_HOT, true)
	dev_m.add_child(_devastator_label)

	# Transient +EP gain popup directly below health bar (hidden at rest!).
	_ep_popup_label = Label.new()
	_ep_popup_label.name = "EpPopupLabel"
	_ep_popup_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ep_popup_label.visible = false
	_style_label(_ep_popup_label, 11, COLOR_AMBER, true)
	top_left_box.add_child(_ep_popup_label)

	# Vehicle Telemetry Panel (visible ONLY while piloting MBT/IFV/Gunship — sleek smoked ribbon).
	_vehicle_panel = PanelContainer.new()
	_vehicle_panel.name = "VehiclePanel"
	_vehicle_panel.visible = false
	_vehicle_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vehicle_panel.add_theme_stylebox_override(&"panel", _make_empty_style())
	top_left_box.add_child(_vehicle_panel)

	var veh_bg := _SmokedRibbonBg.new()
	veh_bg.accent_color = COLOR_STEEL_BLUE
	veh_bg.fade_mode = 1
	_vehicle_panel.add_child(veh_bg)

	var veh_m := MarginContainer.new()
	veh_m.mouse_filter = Control.MOUSE_FILTER_IGNORE
	veh_m.add_theme_constant_override(&"margin_left", 10)
	veh_m.add_theme_constant_override(&"margin_top", 5)
	veh_m.add_theme_constant_override(&"margin_right", 14)
	veh_m.add_theme_constant_override(&"margin_bottom", 6)
	_vehicle_panel.add_child(veh_m)

	var veh_v := VBoxContainer.new()
	veh_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	veh_v.add_theme_constant_override(&"separation", 4)
	veh_m.add_child(veh_v)

	_vehicle_title_label = Label.new()
	_vehicle_title_label.name = "VehicleTitleLabel"
	_style_label(_vehicle_title_label, 10, COLOR_STEEL_BLUE, true)
	veh_v.add_child(_vehicle_title_label)

	_vehicle_hp_bar = _make_slim_bar(COLOR_STEEL_BLUE, 5.0)
	_vehicle_hp_bar.name = "VehicleHullBar"
	veh_v.add_child(_vehicle_hp_bar)

	_vehicle_ammo_label = Label.new()
	_vehicle_ammo_label.name = "VehicleAmmoLabel"
	_style_label(_vehicle_ammo_label, 9, COLOR_TEXT, false)
	veh_v.add_child(_vehicle_ammo_label)

	# --- TOP-CENTER: Sleek Borderless Mission Objective, Side Event, District Whisper & Toast ---
	var top_center := VBoxContainer.new()
	top_center.name = "TopCenterCluster"
	top_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_center.anchor_left = 0.5
	top_center.anchor_right = 0.5
	top_center.offset_left = -220.0
	top_center.offset_right = 220.0
	top_center.offset_top = 14.0
	top_center.add_theme_constant_override(&"separation", 6)
	_root.add_child(top_center)

	_mission_panel = PanelContainer.new()
	_mission_panel.name = "MissionPanel"
	_mission_panel.visible = false
	_mission_panel.clip_contents = true
	_mission_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mission_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_mission_panel.add_theme_stylebox_override(&"panel", _make_empty_style())
	top_center.add_child(_mission_panel)

	_mission_ribbon = _SmokedRibbonBg.new()
	_mission_ribbon.accent_color = COLOR_AMBER
	_mission_ribbon.fade_mode = 0
	_mission_panel.add_child(_mission_ribbon)

	var mm := MarginContainer.new()
	mm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mm.add_theme_constant_override(&"margin_left", 18)
	mm.add_theme_constant_override(&"margin_top", 5)
	mm.add_theme_constant_override(&"margin_right", 18)
	mm.add_theme_constant_override(&"margin_bottom", 6)
	_mission_panel.add_child(mm)

	var mv := VBoxContainer.new()
	mv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	mv.add_theme_constant_override(&"separation", 2)
	mm.add_child(mv)

	var m_hdr := HBoxContainer.new()
	m_hdr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	m_hdr.add_theme_constant_override(&"separation", 8)
	mv.add_child(m_hdr)

	_mission_title_label = Label.new()
	_mission_title_label.name = "MissionTitleLabel"
	_mission_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mission_title_label.clip_text = true
	_mission_title_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_style_label(_mission_title_label, 10, Color(0.96, 0.72, 0.24, 1.0), true)
	_mission_title_label.add_theme_constant_override(&"outline_size", 2)
	_mission_title_label.add_theme_color_override(&"font_outline_color", Color(0.01, 0.014, 0.020, 0.90))
	_mission_title_label.add_theme_constant_override(&"shadow_outline_size", 3)
	m_hdr.add_child(_mission_title_label)

	_mission_dist_label = Label.new()
	_mission_dist_label.name = "MissionDistLabel"
	_mission_dist_label.size_flags_horizontal = Control.SIZE_SHRINK_END
	_mission_dist_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_mission_dist_label, 10, Color(0.92, 0.95, 0.98, 0.96), true)
	_mission_dist_label.add_theme_constant_override(&"outline_size", 2)
	_mission_dist_label.add_theme_color_override(&"font_outline_color", Color(0.01, 0.014, 0.020, 0.88))
	m_hdr.add_child(_mission_dist_label)

	_mission_obj_label = Label.new()
	_mission_obj_label.name = "MissionObjectiveLabel"
	_mission_obj_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mission_obj_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_mission_obj_label, 12, Color(0.97, 0.98, 1.0, 0.99), false)
	_mission_obj_label.add_theme_constant_override(&"outline_size", 2)
	_mission_obj_label.add_theme_color_override(&"font_outline_color", Color(0.01, 0.014, 0.020, 0.92))
	_mission_obj_label.add_theme_constant_override(&"shadow_outline_size", 3)
	mv.add_child(_mission_obj_label)

	_mission_progress_bar = _make_slim_bar(COLOR_AMBER, 3.0)
	_mission_progress_bar.name = "MissionProgressBar"
	_mission_progress_bar.visible = false
	mv.add_child(_mission_progress_bar)

	_side_event_panel = PanelContainer.new()
	_side_event_panel.name = "SideEventPanel"
	_side_event_panel.visible = false
	_side_event_panel.clip_contents = true
	_side_event_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_side_event_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_side_event_panel.add_theme_stylebox_override(&"panel", _make_empty_style())
	top_center.add_child(_side_event_panel)

	var se_bg := _SmokedRibbonBg.new()
	se_bg.accent_color = COLOR_AMBER
	se_bg.fade_mode = 0
	_side_event_panel.add_child(se_bg)

	var sm := MarginContainer.new()
	sm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sm.add_theme_constant_override(&"margin_left", 16)
	sm.add_theme_constant_override(&"margin_top", 4)
	sm.add_theme_constant_override(&"margin_right", 16)
	sm.add_theme_constant_override(&"margin_bottom", 5)
	_side_event_panel.add_child(sm)

	_side_event_label = Label.new()
	_side_event_label.name = "SideEventLabel"
	_side_event_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_side_event_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_side_event_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_style_label(_side_event_label, 10, COLOR_AMBER, true)
	sm.add_child(_side_event_label)

	# Transient District Entry Whisper (replaces permanent bottom-left YELLOW QUARANTINE label).
	_district_banner_panel = PanelContainer.new()
	_district_banner_panel.name = "DistrictBannerPanel"
	_district_banner_panel.visible = false
	_district_banner_panel.clip_contents = true
	_district_banner_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_district_banner_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_district_banner_panel.add_theme_stylebox_override(&"panel", _make_empty_style())
	top_center.add_child(_district_banner_panel)

	_district_banner_ribbon = _SmokedRibbonBg.new()
	_district_banner_ribbon.accent_color = COLOR_AMBER
	_district_banner_ribbon.fade_mode = 0
	_district_banner_panel.add_child(_district_banner_ribbon)

	var dm := MarginContainer.new()
	dm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dm.add_theme_constant_override(&"margin_left", 20)
	dm.add_theme_constant_override(&"margin_top", 4)
	dm.add_theme_constant_override(&"margin_right", 20)
	dm.add_theme_constant_override(&"margin_bottom", 5)
	_district_banner_panel.add_child(dm)

	_district_banner_label = Label.new()
	_district_banner_label.name = "DistrictBannerLabel"
	_district_banner_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_district_banner_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_district_banner_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_style_label(_district_banner_label, 11, COLOR_TEXT, true)
	dm.add_child(_district_banner_label)

	# Memory Web / Mission Completion / Upgrade Toast Banner.
	_toast_panel = PanelContainer.new()
	_toast_panel.name = "ToastBanner"
	_toast_panel.visible = false
	_toast_panel.clip_contents = true
	_toast_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_toast_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toast_panel.add_theme_stylebox_override(&"panel", _make_empty_style())
	top_center.add_child(_toast_panel)

	_toast_ribbon = _SmokedRibbonBg.new()
	_toast_ribbon.accent_color = COLOR_CRIMSON_BRIGHT
	_toast_ribbon.fade_mode = 0
	_toast_panel.add_child(_toast_ribbon)

	var tm := MarginContainer.new()
	tm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tm.add_theme_constant_override(&"margin_left", 18)
	tm.add_theme_constant_override(&"margin_top", 6)
	tm.add_theme_constant_override(&"margin_right", 18)
	tm.add_theme_constant_override(&"margin_bottom", 7)
	_toast_panel.add_child(tm)

	var tv := VBoxContainer.new()
	tv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tv.add_theme_constant_override(&"separation", 2)
	tm.add_child(tv)

	_toast_title_label = Label.new()
	_toast_title_label.name = "ToastTitleLabel"
	_toast_title_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_toast_title_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_toast_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_style_label(_toast_title_label, 10, COLOR_CRIMSON_BRIGHT, true)
	tv.add_child(_toast_title_label)

	_toast_body_label = Label.new()
	_toast_body_label.name = "ToastBodyLabel"
	_toast_body_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_toast_body_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_toast_body_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_style_label(_toast_body_label, 12, COLOR_TEXT, false)
	tv.add_child(_toast_body_label)

	# --- TOP-RIGHT: High-Alert / Strike Team Indicator (hidden during clear & suspicion!) ---
	alert_indicator = AlertIndicatorUI.new()
	alert_indicator.name = "AlertIndicatorUI"
	alert_indicator.anchor_left = 1.0
	alert_indicator.anchor_right = 1.0
	alert_indicator.offset_left = -294.0
	alert_indicator.offset_right = -18.0
	alert_indicator.offset_top = 16.0
	alert_indicator.offset_bottom = 104.0
	_root.add_child(alert_indicator)

	# --- BOTTOM-LEFT: Real Manhattan Street Minimap + Welded Disguise/Alert Shutter Eye ---
	var bottom_left := Control.new()
	bottom_left.name = "BottomLeftCluster"
	bottom_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_left.anchor_top = 1.0
	bottom_left.anchor_bottom = 1.0
	bottom_left.offset_left = 16.0
	bottom_left.offset_right = 276.0
	bottom_left.offset_top = -202.0
	bottom_left.offset_bottom = -12.0
	_root.add_child(bottom_left)

	minimap_radar = MinimapRadar.new()
	minimap_radar.name = "MinimapRadar"
	minimap_radar.position = Vector2(0.0, 2.0)
	bottom_left.add_child(minimap_radar)

	# Subtle disguise identity tag perched right beside the shutter dial ONLY while disguised.
	_disguise_tag_label = Label.new()
	_disguise_tag_label.name = "DisguiseTagLabel"
	_disguise_tag_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_disguise_tag_label.visible = false
	_disguise_tag_label.position = Vector2(182.0, 36.0)
	_disguise_tag_label.size = Vector2(160.0, 18.0)
	_style_label(_disguise_tag_label, 9, COLOR_STEEL_BLUE, true)
	bottom_left.add_child(_disguise_tag_label)

	# --- BOTTOM-RIGHT: Auto-Dimming Pure Power & Vision Medallion Cluster ---
	var bottom_right := Control.new()
	bottom_right.name = "BottomRightPowerCluster"
	bottom_right.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_right.anchor_left = 1.0
	bottom_right.anchor_right = 1.0
	bottom_right.anchor_top = 1.0
	bottom_right.anchor_bottom = 1.0
	bottom_right.offset_left = -280.0
	bottom_right.offset_right = -20.0
	bottom_right.offset_top = -92.0
	bottom_right.offset_bottom = -16.0
	_root.add_child(bottom_right)

	_power_flash_label = Label.new()
	_power_flash_label.name = "PowerFlashLabel"
	_power_flash_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power_flash_label.visible = false
	_power_flash_label.position = Vector2(0.0, 42.0)
	_power_flash_label.size = Vector2(164.0, 20.0)
	_power_flash_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_power_flash_label, 10, COLOR_TEXT, true)
	bottom_right.add_child(_power_flash_label)

	_shield_block_cue_label = Label.new()
	_shield_block_cue_label.name = "ShieldBlockCueLabel"
	_shield_block_cue_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_shield_block_cue_label.visible = false
	_shield_block_cue_label.position = Vector2(0.0, 16.0)
	_shield_block_cue_label.size = Vector2(164.0, 18.0)
	_shield_block_cue_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_shield_block_cue_label.text = "[ALT] BLOCK"
	_style_label(_shield_block_cue_label, 10, Color(0.56, 0.86, 1.0, 0.90), true)
	bottom_right.add_child(_shield_block_cue_label)

	_power_emblem_canvas = _ActivePowerEmblemCanvas.new()
	_power_emblem_canvas.name = "ActivePowerEmblem"
	_power_emblem_canvas.owner_hud = self
	_power_emblem_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_power_emblem_canvas.position = Vector2(168.0, 0.0)
	_power_emblem_canvas.size = Vector2(92.0, 76.0)
	bottom_right.add_child(_power_emblem_canvas)

	# --- BOTTOM-CENTER: Contextual-Only Borderless Prompt ---
	_prompt_panel = PanelContainer.new()
	_prompt_panel.name = "ActionPromptPanel"
	_prompt_panel.visible = false
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.anchor_left = 0.5
	_prompt_panel.anchor_right = 0.5
	_prompt_panel.anchor_top = 1.0
	_prompt_panel.anchor_bottom = 1.0
	_prompt_panel.offset_left = -240.0
	_prompt_panel.offset_right = 240.0
	_prompt_panel.offset_top = -46.0
	_prompt_panel.offset_bottom = -18.0
	_prompt_panel.add_theme_stylebox_override(&"panel", _make_empty_style())
	_root.add_child(_prompt_panel)

	_prompt_ribbon = _SmokedRibbonBg.new()
	_prompt_ribbon.accent_color = Color(0.76, 0.80, 0.86, 0.45)
	_prompt_ribbon.fade_mode = 0
	_prompt_panel.add_child(_prompt_ribbon)

	var pm := MarginContainer.new()
	pm.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pm.add_theme_constant_override(&"margin_left", 16)
	pm.add_theme_constant_override(&"margin_top", 4)
	pm.add_theme_constant_override(&"margin_right", 16)
	pm.add_theme_constant_override(&"margin_bottom", 5)
	_prompt_panel.add_child(pm)

	_prompt_label = Label.new()
	_prompt_label.name = "ActionPromptLabel"
	_prompt_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_style_label(_prompt_label, 11, COLOR_TEXT, true)
	pm.add_child(_prompt_label)

	# --- TARGET LOCK-ON BRACKET ---
	_lock_reticle = _TargetLockBracket.new()
	_lock_reticle.name = "TargetLockBracket"
	_lock_reticle.visible = false
	_root.add_child(_lock_reticle)


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	_pulse_time += dt

	# Smooth damage-drain trailing bar animation.
	var hp_ratio: float = clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)
	if _hp_lag_ratio > hp_ratio:
		_hp_lag_ratio = maxf(hp_ratio, _hp_lag_ratio - dt * 0.55)
		if _vitals_gauge != null:
			_vitals_gauge.queue_redraw()
	elif _hp_lag_ratio < hp_ratio:
		_hp_lag_ratio = hp_ratio

	# Pulse redraw for Critical Mass Devastator ready OR low-HP Adrenaline Surge.
	var should_pulse_vitals: bool = (
		not comfort_mode
		and (critical_mass >= 0.99 or (hp_ratio <= 0.25 and hp_ratio > 0.0))
	)
	if should_pulse_vitals and _vitals_gauge != null:
		_vitals_gauge.queue_redraw()

	# Transient +EP gain popup fade.
	if _ep_popup_timer > 0.0:
		_ep_popup_timer = maxf(_ep_popup_timer - dt, 0.0)
		if _ep_popup_label != null:
			_ep_popup_label.modulate.a = clampf(_ep_popup_timer / 0.55, 0.0, 1.0)
			if _ep_popup_timer <= 0.0:
				_ep_popup_label.visible = false

	# Transient bottom-right power name flash fade.
	if _power_flash_timer > 0.0:
		_power_flash_timer = maxf(_power_flash_timer - dt, 0.0)
		if _power_flash_label != null:
			_power_flash_label.modulate.a = clampf(_power_flash_timer / 0.45, 0.0, 1.0)
			if _power_flash_timer <= 0.0:
				_power_flash_label.visible = false

	# Smooth auto-dimming of bottom-right Power Medallion.
	var target_emblem_a: float = _get_target_power_emblem_alpha()
	if not is_equal_approx(_power_emblem_alpha, target_emblem_a):
		var spd: float = 6.0 if target_emblem_a > _power_emblem_alpha else 1.8
		_power_emblem_alpha = move_toward(_power_emblem_alpha, target_emblem_a, dt * spd)
		if _power_emblem_canvas != null:
			_power_emblem_canvas.modulate.a = _power_emblem_alpha

	# Transient District Entry Whisper fade.
	if _district_banner_timer > 0.0:
		_district_banner_timer = maxf(_district_banner_timer - dt, 0.0)
		if _district_banner_panel != null:
			_district_banner_panel.modulate.a = clampf(_district_banner_timer / 0.55, 0.0, 1.0)
			if _district_banner_timer <= 0.0:
				_district_banner_panel.visible = false

	if _toast_timer > 0.0:
		_toast_timer = maxf(_toast_timer - dt, 0.0)
		if _toast_panel != null:
			_toast_panel.modulate.a = clampf(_toast_timer / 0.45, 0.0, 1.0)
			if _toast_timer <= 0.0:
				_toast_panel.visible = false

	if _consume_flash_alpha > 0.0:
		_consume_flash_alpha = maxf(_consume_flash_alpha - dt * 1.8, 0.0)
		_consume_flash_overlay.color = Color(0.62, 0.06, 0.07, _consume_flash_alpha)

	# 0.8s stylized monochrome + crimson neural memory flashback pulse.
	if _memory_flash_timer > 0.0:
		_memory_flash_timer = maxf(_memory_flash_timer - dt, 0.0)
		_update_memory_flash_overlay()

	# Active Devastator cycle preview fade & live sync with player power component.
	_sync_live_player_cues()
	if _devastator_cycle_flash_timer > 0.0:
		_devastator_cycle_flash_timer = maxf(_devastator_cycle_flash_timer - dt, 0.0)
		_refresh_devastator_indicator()

	if side_event_active and side_event_remaining > 0.0:
		side_event_remaining = maxf(side_event_remaining - dt, 0.0)
		_side_event_label.text = "EVENT ACTIVE  //  %.1fs" % side_event_remaining

	if active_vehicle != null and is_instance_valid(active_vehicle):
		_update_vehicle_live()
	elif active_vehicle != null:
		active_vehicle = null
		_vehicle_panel.visible = false
		_refresh_prompt()

	if locked_target != null and not is_instance_valid(locked_target):
		locked_target = null
		_refresh_prompt()

	_proximity_poll_timer += maxf(delta, 0.0)
	if _proximity_poll_timer >= PROXIMITY_POLL_INTERVAL:
		_proximity_poll_timer = 0.0
		_poll_proximity_targets()

	_update_target_lock_bracket()


func get_vitals_summary() -> Dictionary:
	return {
		"hp": current_hp,
		"max_hp": max_hp,
		"critical_mass": critical_mass,
		"max_critical_mass": max_critical_mass,
		"devastator_ready": critical_mass >= 0.99 or (current_hp / maxf(max_hp, 1.0) <= 0.25 and current_hp > 0.0),
	}


func get_power_hud_alpha() -> float:
	return _power_emblem_canvas.modulate.a if _power_emblem_canvas != null else 0.0


func get_current_district_name() -> String:
	return current_district_name


func is_ep_popup_visible() -> bool:
	return _ep_popup_label != null and _ep_popup_label.visible


func is_memory_flash_active() -> bool:
	return _memory_flash_timer > 0.0 and _memory_flash_overlay != null and _memory_flash_overlay.visible


func get_memory_flash_alpha() -> float:
	return _memory_flash_overlay.intensity if (_memory_flash_overlay != null and _memory_flash_overlay.visible) else 0.0


func is_devastator_indicator_visible() -> bool:
	return _devastator_panel != null and _devastator_panel.visible


func get_active_devastator_text() -> String:
	return _devastator_label.text if _devastator_label != null else ""


func is_shield_block_cue_visible() -> bool:
	return _shield_block_cue_label != null and _shield_block_cue_label.visible


static func format_devastator_name(dev_id: StringName) -> String:
	match dev_id:
		&"tendril_barrage":
			return "TENDRIL BARRAGE"
		&"critical_pain":
			return "CRITICAL PAIN"
		_:
			return "GROUNDSPIKE"


func set_active_devastator(dev_id: StringName, flash_cue: bool = true) -> void:
	if dev_id == &"":
		return
	active_devastator_id = dev_id
	if flash_cue:
		_devastator_cycle_flash_timer = DEVASTATOR_CYCLE_FLASH_DURATION
	_refresh_devastator_indicator()
	_refresh_prompt()


func _get_target_power_emblem_alpha() -> float:
	var any_active: bool = (
		active_offensive_power != &"fists"
		or (active_defensive_power != &"none" and active_defensive_power != &"")
		or (active_vision_mode != &"normal" and active_vision_mode != &"")
		or _power_flash_timer > 0.0
	)
	return ACTIVE_POWER_EMBLEM_ALPHA if any_active else UNARMED_POWER_EMBLEM_ALPHA


func set_contextual_prompt(prompt_text: String) -> void:
	_custom_prompt_override = prompt_text
	_refresh_prompt()


func show_toast(title: String, body: String, duration: float = 4.2, accent: Color = COLOR_CRIMSON_BRIGHT) -> void:
	last_toast_text = "%s: %s" % [title, body]
	_toast_title_label.text = title
	_toast_title_label.add_theme_color_override(&"font_color", accent)
	_toast_body_label.text = body
	if _toast_ribbon != null:
		_toast_ribbon.accent_color = accent
		_toast_ribbon.queue_redraw()
	_toast_panel.modulate.a = 1.0
	_toast_panel.visible = true
	_toast_timer = maxf(duration, 0.5)


func _refresh_all() -> void:
	_refresh_vitals()
	_refresh_devastator_indicator()
	_refresh_disguise()
	_refresh_power_emblem(false)
	_refresh_shield_block_cue()
	_refresh_prompt()


func _is_devastator_ready() -> bool:
	var hp_ratio: float = clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)
	return critical_mass >= 0.99 or (hp_ratio <= 0.25 and current_hp > 0.0)


func _refresh_devastator_indicator() -> void:
	if _devastator_panel == null or _devastator_label == null:
		return
	var ready: bool = _is_devastator_ready()
	var show_ind: bool = ready or _devastator_cycle_flash_timer > 0.0
	if not show_ind:
		_devastator_panel.visible = false
		return
	var dev_name: String = format_devastator_name(active_devastator_id)
	_devastator_panel.visible = true
	if ready:
		_devastator_label.text = "[F] %s   ·   [X] CYCLE" % dev_name
		_devastator_label.add_theme_color_override(&"font_color", COLOR_CRIT_BLUE_HOT)
		if _devastator_ribbon != null:
			_devastator_ribbon.accent_color = COLOR_CRIT_BLUE
			_devastator_ribbon.queue_redraw()
		_devastator_panel.modulate.a = 1.0
	else:
		_devastator_label.text = "DEVASTATOR: %s   [F] / [X]" % dev_name
		_devastator_label.add_theme_color_override(&"font_color", COLOR_STEEL_BLUE)
		if _devastator_ribbon != null:
			_devastator_ribbon.accent_color = COLOR_STEEL_BLUE
			_devastator_ribbon.queue_redraw()
		_devastator_panel.modulate.a = clampf(_devastator_cycle_flash_timer / 0.55, 0.0, 1.0)


func _refresh_shield_block_cue() -> void:
	if _shield_block_cue_label == null:
		return
	var should_show: bool = (
		active_defensive_power == &"shield"
		and not _power_wheel_open
		and active_vehicle == null
	)
	_shield_block_cue_label.visible = should_show
	if not should_show:
		return
	_shield_block_cue_label.text = "[ALT] BLOCKING" if _is_shield_blocking else "[ALT] BLOCK"
	_shield_block_cue_label.add_theme_color_override(
		&"font_color",
		COLOR_CRIT_BLUE_HOT if _is_shield_blocking else Color(0.56, 0.86, 1.0, 0.90)
	)


func _update_memory_flash_overlay() -> void:
	if _memory_flash_overlay == null:
		return
	if _memory_flash_timer <= 0.0:
		_memory_flash_overlay.intensity = 0.0
		_memory_flash_overlay.visible = false
		return
	var norm_t: float = clampf(_memory_flash_timer / MEMORY_FLASH_DURATION, 0.0, 1.0)
	# Sharp punch-in neural spike followed by smooth decay across 0.8s.
	var env: float = pow(norm_t, 0.65)
	var peak_alpha: float = 0.24 if comfort_mode else 0.78
	_memory_flash_overlay.comfort_mode = comfort_mode
	_memory_flash_overlay.flash_title = _memory_flash_title
	_memory_flash_overlay.pulse_phase = 1.0 - norm_t
	_memory_flash_overlay.intensity = env * peak_alpha
	_memory_flash_overlay.visible = true
	_memory_flash_overlay.queue_redraw()


func _sync_live_player_cues() -> void:
	var player_node: Node = _find_active_player_node()
	if player_node == null:
		return
	var pc_v: Variant = player_node.get(&"power_component")
	if pc_v is Node:
		var pc: Node = pc_v as Node
		if pc.has_method(&"get_active_devastator_id"):
			var dev_v: Variant = pc.call(&"get_active_devastator_id")
			if dev_v is StringName:
				var dev_sn: StringName = dev_v as StringName
				if dev_sn != &"" and dev_sn != active_devastator_id:
					set_active_devastator(dev_sn, true)
		if pc.has_method(&"is_shield_blocking"):
			var blk: bool = bool(pc.call(&"is_shield_blocking"))
			if blk != _is_shield_blocking:
				_is_shield_blocking = blk
				_refresh_shield_block_cue()


func _refresh_vitals() -> void:
	var hp_ratio: float = clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)
	if hp_ratio > _hp_lag_ratio:
		_hp_lag_ratio = hp_ratio

	# Low-health crimson edge tint (attenuated in Comfort Mode).
	var low_t: float = clampf((0.30 - hp_ratio) / 0.30, 0.0, 1.0)
	var max_alpha: float = 0.08 if comfort_mode else 0.22
	_vignette_overlay.color = Color(0.55, 0.04, 0.05, low_t * max_alpha)

	if _vitals_gauge != null:
		_vitals_gauge.queue_redraw()


func _refresh_disguise() -> void:
	var nice_id: String = String(active_disguise_id).replace("_", " ").to_upper()
	if _disguise_tag_label != null:
		if not is_disguised or active_disguise_id == &"zero":
			_disguise_tag_label.text = ""
			_disguise_tag_label.visible = false
		else:
			_disguise_tag_label.text = nice_id
			_disguise_tag_label.visible = true
			if stealth_state == &"compromised":
				_disguise_tag_label.add_theme_color_override(&"font_color", COLOR_CRIMSON_BRIGHT)
			elif stealth_state == &"suspicious":
				_disguise_tag_label.add_theme_color_override(&"font_color", COLOR_AMBER)
			else:
				_disguise_tag_label.add_theme_color_override(&"font_color", COLOR_STEEL_BLUE)

	if minimap_radar != null:
		minimap_radar.set_alert_level(alert_level)
		minimap_radar.set_disguise_state(is_disguised, stealth_state, suspicion_ratio, evasion_progress)


func _refresh_power_emblem(flash_name: bool) -> void:
	if _power_emblem_canvas != null:
		_power_emblem_canvas.queue_redraw()

	if _power_flash_label != null:
		var parts: Array[String] = []
		if active_offensive_power != &"fists" or (active_defensive_power == &"none" and active_vision_mode == &"normal"):
			parts.append(String(active_offensive_power).to_upper())
		if active_defensive_power != &"none" and active_defensive_power != &"":
			parts.append(String(active_defensive_power).to_upper())
		if active_vision_mode != &"normal" and active_vision_mode != &"":
			parts.append(String(active_vision_mode).to_upper() + " VISION")
		_power_flash_label.text = " · ".join(parts)

		if active_vision_mode == &"infected":
			_power_flash_label.add_theme_color_override(&"font_color", COLOR_VISION_INFECTED)
		elif active_vision_mode == &"thermal":
			_power_flash_label.add_theme_color_override(&"font_color", COLOR_VISION_THERMAL)
		elif active_offensive_power != &"fists":
			_power_flash_label.add_theme_color_override(&"font_color", COLOR_TEXT)
		else:
			_power_flash_label.add_theme_color_override(&"font_color", COLOR_SUBTEXT)

		if flash_name:
			_power_flash_timer = POWER_FLASH_DURATION
			_power_flash_label.modulate.a = 1.0
			_power_flash_label.visible = true

	var target_a: float = _get_target_power_emblem_alpha()
	if target_a > _power_emblem_alpha:
		_power_emblem_alpha = target_a
		if _power_emblem_canvas != null:
			_power_emblem_canvas.modulate.a = _power_emblem_alpha


func _refresh_prompt() -> void:
	# Keep bottom of screen 100% clean while Power Wheel is open or during standard traversal!
	if _power_wheel_open:
		_prompt_panel.visible = false
		return
	if not _custom_prompt_override.is_empty():
		_prompt_label.text = _custom_prompt_override
		_prompt_label.add_theme_color_override(&"font_color", COLOR_TEXT)
		_prompt_ribbon.accent_color = Color(0.84, 0.88, 0.94, 0.50)
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	if active_vehicle != null and is_instance_valid(active_vehicle):
		_prompt_label.text = "[LMB] FIRE   ·   [RMB] ORDNANCE   ·   [E] EJECT"
		_prompt_label.add_theme_color_override(&"font_color", COLOR_TEXT)
		_prompt_ribbon.accent_color = COLOR_STEEL_BLUE
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	if _current_player_state == &"GrabState":
		var hold_consumable: bool = _is_held_target_consumable()
		var grab_text: String = "[LMB] THROW   ·   [E] DROP"
		if hold_consumable:
			grab_text += "   ·   [R] CONSUME"
		_prompt_label.text = grab_text
		_prompt_label.add_theme_color_override(&"font_color", COLOR_TEXT)
		_prompt_ribbon.accent_color = COLOR_CRIMSON_BRIGHT if hold_consumable else COLOR_AMBER
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	if critical_mass >= 0.99:
		_prompt_label.text = "[F] DEVASTATOR READY · %s · [X]" % format_devastator_name(active_devastator_id)
		_prompt_label.add_theme_color_override(&"font_color", COLOR_CRIT_BLUE_HOT)
		_prompt_ribbon.accent_color = COLOR_CRIT_BLUE
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	if locked_target != null and is_instance_valid(locked_target):
		var lock_prompt: String = "[R] CONSUME   ·   [E] GRAB"
		if _can_surface_patsy_prompt(locked_target):
			lock_prompt += "   ·   [T] PATSY"
		_prompt_label.text = lock_prompt
		_prompt_label.add_theme_color_override(&"font_color", COLOR_TEXT)
		_prompt_ribbon.accent_color = COLOR_AMBER if _can_surface_patsy_prompt(locked_target) else Color(0.82, 0.18, 0.18, 0.65)
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	if _near_event_beacon != null and is_instance_valid(_near_event_beacon) and _near_event_beacon.is_inside_tree() and not side_event_active:
		var ev_prompt: String = "[E] START EVENT"
		var title_v: Variant = _near_event_beacon.get(&"event_title")
		if title_v is String and not (title_v as String).strip_edges().is_empty():
			ev_prompt = "[E] START EVENT · %s" % (title_v as String).strip_edges().to_upper()
		_prompt_label.text = ev_prompt
		_prompt_label.add_theme_color_override(&"font_color", COLOR_AMBER)
		_prompt_ribbon.accent_color = COLOR_AMBER
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	if _near_hijackable != null and is_instance_valid(_near_hijackable) and _near_hijackable.is_inside_tree():
		_prompt_label.text = "[E] HIJACK"
		_prompt_label.add_theme_color_override(&"font_color", COLOR_TEXT)
		_prompt_ribbon.accent_color = COLOR_STEEL_BLUE
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	if _near_consumable != null and is_instance_valid(_near_consumable) and _near_consumable.is_inside_tree():
		_prompt_label.text = "[R] CONSUME"
		_prompt_label.add_theme_color_override(&"font_color", COLOR_TEXT)
		_prompt_ribbon.accent_color = COLOR_CRIMSON_BRIGHT
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	if _near_grabbable != null and is_instance_valid(_near_grabbable) and _near_grabbable.is_inside_tree():
		_prompt_label.text = "[E] GRAB"
		_prompt_label.add_theme_color_override(&"font_color", COLOR_TEXT)
		_prompt_ribbon.accent_color = COLOR_AMBER
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	if _near_patsy_target != null and is_instance_valid(_near_patsy_target) and _can_surface_patsy_prompt(_near_patsy_target):
		_prompt_label.text = "[T] PATSY"
		_prompt_label.add_theme_color_override(&"font_color", COLOR_AMBER)
		_prompt_ribbon.accent_color = COLOR_AMBER
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	_prompt_panel.visible = false


func _update_vehicle_live() -> void:
	if active_vehicle.has_method("get_vehicle_hud_state"):
		var st_v: Variant = active_vehicle.call("get_vehicle_hud_state")
		if st_v is Dictionary:
			var st: Dictionary = st_v as Dictionary
			var d_name: String = str(st.get("display_name", String(active_vehicle_type))).to_upper()
			_vehicle_title_label.text = d_name
			_vehicle_hp_bar.value = clampf(float(st.get("health_ratio", 1.0)), 0.0, 1.0)
			var p_ammo: int = int(st.get("primary_ammo", 0))
			var p_max: int = int(st.get("primary_ammo_max", 0))
			var s_ammo: int = int(st.get("secondary_ammo", 0))
			var s_max: int = int(st.get("secondary_ammo_max", 0))
			_vehicle_ammo_label.text = "PRI %d/%d   ·   SEC %d/%d" % [p_ammo, p_max, s_ammo, s_max]
			return
	if active_vehicle.has_method("get_health_ratio"):
		_vehicle_hp_bar.value = clampf(float(active_vehicle.call("get_health_ratio")), 0.0, 1.0)
	var v_type_str: String = String(active_vehicle_type).replace("_", " ").to_upper()
	_vehicle_title_label.text = v_type_str
	if active_vehicle_type == &"aegis_heli" or v_type_str.contains("HELI"):
		_vehicle_ammo_label.text = "M230 CHAINGUN · HYDRA · HELLFIRE"
	elif active_vehicle_type == &"aegis_tank" or v_type_str.contains("TANK"):
		_vehicle_ammo_label.text = "120MM CANNON · COAXIAL MG"
	else:
		_vehicle_ammo_label.text = "30MM AUTOCANNON · ARMORED HULL"


func _update_target_lock_bracket() -> void:
	if locked_target == null or not is_instance_valid(locked_target):
		_lock_reticle.visible = false
		return
	var vp: Viewport = get_viewport()
	if vp == null:
		_lock_reticle.visible = false
		return
	var cam: Camera3D = vp.get_camera_3d()
	if cam == null:
		_lock_reticle.visible = false
		return
	var target_world: Vector3 = locked_target.global_position + Vector3(0.0, 1.1, 0.0)
	if cam.is_position_behind(target_world):
		_lock_reticle.visible = false
		return
	var screen_pos: Vector2 = cam.unproject_position(target_world)
	_lock_reticle.visible = true
	_lock_reticle.position = screen_pos - Vector2(22.0, 22.0)


func _find_active_player_node() -> Node:
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	var players: Array[Node] = tree.get_nodes_in_group(&"player")
	for p: Node in players:
		if p != null and is_instance_valid(p) and p.is_inside_tree():
			return p
	return null


func _is_held_target_consumable() -> bool:
	if _held_grab_target != null and is_instance_valid(_held_grab_target):
		return _held_grab_target.is_in_group(&"consumable")
	var player_node: Node = _find_active_player_node()
	if player_node == null:
		return false
	var sm_v: Variant = player_node.get(&"state_machine")
	var sm_node: Node = sm_v as Node if sm_v is Node else player_node.get_node_or_null("StateMachine")
	if sm_node == null:
		return false
	var grab_node: Node = sm_node.get_node_or_null("GrabState")
	if grab_node == null:
		return false
	var held_v: Variant = grab_node.get(&"held_target")
	if held_v is Node3D and is_instance_valid(held_v as Node3D):
		return (held_v as Node3D).is_in_group(&"consumable")
	return false


static func _is_military_disguise(disguise_id: StringName) -> bool:
	var s: String = String(disguise_id).to_lower()
	return (
		s.begins_with("aegis")
		or s.contains("trooper")
		or s.contains("commander")
		or s.contains("heavy")
		or s.contains("marine")
	)


static func _is_military_trooper_target(target: Node3D) -> bool:
	if target == null or not is_instance_valid(target):
		return false
	if target.is_in_group("viral_detector") or target.is_in_group("military_base") or target.is_in_group("vehicle"):
		return false
	if target.has_method("is_dead") and bool(target.call("is_dead")):
		return false
	if target.has_method("is_patsy_framed") and bool(target.call("is_patsy_framed")):
		return false
	if target.has_method("is_patsy") and bool(target.call("is_patsy")):
		return false
	if target.is_in_group("aegis") or target.is_in_group("faction_aegis"):
		return true
	if target.has_method("get_faction"):
		var fac: StringName = StringName(str(target.call("get_faction")))
		return fac == &"aegis"
	return false


func _can_surface_patsy_prompt(target: Node3D) -> bool:
	if not is_disguised or not _is_military_disguise(active_disguise_id):
		return false
	if alert_level > 2:
		return false
	return _is_military_trooper_target(target)


func _find_nearest_side_event_beacon(player_node: Node) -> Node3D:
	if side_event_active or player_node == null or not (player_node is Node3D):
		return null
	if player_node.has_method(&"find_nearest_side_event_beacon"):
		var found_v: Variant = player_node.call(&"find_nearest_side_event_beacon")
		if found_v is Node3D and is_instance_valid(found_v as Node3D):
			return found_v as Node3D
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	var p_pos: Vector3 = (player_node as Node3D).global_position
	var best: Node3D = null
	var best_dist: float = INF
	for node: Node in tree.get_nodes_in_group(&"side_event_beacon"):
		if not (node is Node3D) or not is_instance_valid(node) or not node.is_inside_tree():
			continue
		var beacon: Node3D = node as Node3D
		if not beacon.visible:
			continue
		if beacon.has_method(&"can_interact") and not bool(beacon.call(&"can_interact")):
			continue
		if beacon.has_method(&"is_available") and not bool(beacon.call(&"is_available")):
			continue
		var radius: float = SIDE_EVENT_BEACON_DEFAULT_RADIUS
		var r_v: Variant = beacon.get(&"interact_radius")
		if r_v is float or r_v is int:
			radius = maxf(float(r_v), 1.0)
		else:
			var tr_v: Variant = beacon.get(&"trigger_radius")
			if tr_v is float or tr_v is int:
				radius = maxf(float(tr_v), 1.0)
		var dist: float = p_pos.distance_to(beacon.global_position)
		if dist <= radius and dist < best_dist:
			best_dist = dist
			best = beacon
	return best


func _poll_proximity_targets() -> void:
	var prev_hijack: Node3D = _near_hijackable if (_near_hijackable != null and is_instance_valid(_near_hijackable)) else null
	var prev_consume: Node3D = _near_consumable if (_near_consumable != null and is_instance_valid(_near_consumable)) else null
	var prev_grab: Node3D = _near_grabbable if (_near_grabbable != null and is_instance_valid(_near_grabbable)) else null
	var prev_patsy: Node3D = _near_patsy_target if (_near_patsy_target != null and is_instance_valid(_near_patsy_target)) else null
	var prev_beacon: Node3D = _near_event_beacon if (_near_event_beacon != null and is_instance_valid(_near_event_beacon)) else null
	var had_stale: bool = (
		(_near_hijackable != null and prev_hijack == null)
		or (_near_consumable != null and prev_consume == null)
		or (_near_grabbable != null and prev_grab == null)
		or (_near_patsy_target != null and prev_patsy == null)
		or (_near_event_beacon != null and prev_beacon == null)
	)

	var next_hijack: Node3D = null
	var next_consume: Node3D = null
	var next_grab: Node3D = null
	var next_patsy: Node3D = null
	var next_beacon: Node3D = null
	var player_node: Node = _find_active_player_node()
	if player_node != null:
		if player_node.has_method(&"find_nearest_hijackable"):
			var h_v: Variant = player_node.call(&"find_nearest_hijackable")
			if h_v is Node3D and is_instance_valid(h_v as Node3D):
				next_hijack = h_v as Node3D
		if player_node.has_method(&"find_nearest_consumable"):
			var c_v: Variant = player_node.call(&"find_nearest_consumable")
			if c_v is Node3D and is_instance_valid(c_v as Node3D):
				next_consume = c_v as Node3D
		if player_node.has_method(&"find_nearest_grabbable"):
			var g_v: Variant = player_node.call(&"find_nearest_grabbable")
			if g_v is Node3D and is_instance_valid(g_v as Node3D):
				next_grab = g_v as Node3D
		if is_disguised and _is_military_disguise(active_disguise_id) and alert_level <= 2:
			var dc_v: Variant = player_node.get(&"disguise_component")
			var dc: Node = dc_v as Node if dc_v is Node else player_node.get_node_or_null("DisguiseStealthComponent")
			if dc != null and dc.has_method(&"find_patsy_target"):
				var cd_v: Variant = dc.get(&"patsy_cooldown_remaining")
				var cd: float = float(cd_v) if (cd_v is float or cd_v is int) else 0.0
				if cd <= 0.0:
					var p_v: Variant = dc.call(&"find_patsy_target")
					if p_v is Node3D and is_instance_valid(p_v as Node3D):
						next_patsy = p_v as Node3D
		next_beacon = _find_nearest_side_event_beacon(player_node)

	var changed: bool = (
		had_stale
		or next_hijack != prev_hijack
		or next_consume != prev_consume
		or next_grab != prev_grab
		or next_patsy != prev_patsy
		or next_beacon != prev_beacon
	)
	_near_hijackable = next_hijack
	_near_consumable = next_consume
	_near_grabbable = next_grab
	_near_patsy_target = next_patsy
	_near_event_beacon = next_beacon
	if changed:
		_refresh_prompt()


func _on_player_health_changed(hp: float, p_max_hp: float, crit_mass: float) -> void:
	current_hp = hp
	max_hp = maxf(p_max_hp, 1.0)
	critical_mass = maxf(crit_mass, 0.0)
	if BlacklightGameState.instance != null:
		max_critical_mass = maxf(BlacklightGameState.instance.max_critical_mass, 1.0)
	_refresh_vitals()
	_refresh_devastator_indicator()
	_refresh_prompt()


func _on_player_state_changed(_previous_state: StringName, current_state: StringName) -> void:
	_current_player_state = current_state
	if current_state != &"GrabState":
		_held_grab_target = null
	_refresh_prompt()


func _on_object_grabbed(grabber: Node, target: Node3D) -> void:
	if grabber == null or grabber.is_in_group(&"player"):
		_held_grab_target = target if (target != null and is_instance_valid(target)) else null
		if _current_player_state == &"GrabState":
			_refresh_prompt()


func _on_object_thrown(grabber: Node, target: Node3D, _launch_velocity: Vector3) -> void:
	if grabber == null or grabber.is_in_group(&"player"):
		if _held_grab_target != null and (not is_instance_valid(_held_grab_target) or _held_grab_target == target):
			_held_grab_target = null
			if _current_player_state == &"GrabState":
				_refresh_prompt()


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	var pos_v: Variant = telemetry.get("position", _player_world_pos)
	if pos_v is Vector3:
		_player_world_pos = pos_v as Vector3
		if minimap_radar != null:
			minimap_radar.set_player_pose(_player_world_pos, minimap_radar.player_yaw_rad)
		if _mission_panel != null and _mission_panel.visible and active_objective_pos != Vector3.ZERO:
			var dist_m: float = _player_world_pos.distance_to(active_objective_pos)
			_mission_dist_label.text = "%dm" % int(round(dist_m))


func _on_power_changed(slot: StringName, power_id: StringName) -> void:
	var changed: bool = false
	if slot == &"offensive":
		changed = (power_id != active_offensive_power)
		active_offensive_power = power_id
	elif slot == &"defensive":
		changed = (power_id != active_defensive_power)
		active_defensive_power = power_id
		if active_defensive_power != &"shield":
			_is_shield_blocking = false
	var should_flash: bool = changed and not (slot == &"offensive" and power_id == &"fists" and active_defensive_power == &"none" and active_vision_mode == &"normal")
	_refresh_power_emblem(should_flash)
	_refresh_shield_block_cue()


func _on_power_wheel_toggled(is_open: bool) -> void:
	_power_wheel_open = is_open
	_refresh_shield_block_cue()
	_refresh_prompt()


func _on_vision_mode_changed(vision_id: StringName) -> void:
	var changed: bool = (vision_id != active_vision_mode)
	active_vision_mode = vision_id
	_refresh_power_emblem(changed)


func _on_disguise_changed(disguise_id: StringName, disguised: bool) -> void:
	active_disguise_id = disguise_id
	is_disguised = disguised
	if not is_disguised or not _is_military_disguise(active_disguise_id):
		_near_patsy_target = null
	_refresh_disguise()
	_refresh_prompt()


func _on_stealth_state_changed(state: StringName, ratio: float) -> void:
	stealth_state = state
	if state == &"evading":
		evasion_progress = clampf(ratio, 0.0, 1.0)
	else:
		suspicion_ratio = clampf(ratio, 0.0, 1.0)
		if state == &"clear":
			evasion_progress = 0.0
	_refresh_disguise()


func _on_alert_level_changed(level: int, _eta: float, _last_pos: Vector3) -> void:
	alert_level = clampi(level, 0, 5)
	if alert_level > 2:
		_near_patsy_target = null
	if minimap_radar != null:
		minimap_radar.set_alert_level(alert_level)
		minimap_radar.set_disguise_state(is_disguised, stealth_state, suspicion_ratio, evasion_progress)
	_refresh_prompt()


func _on_ep_changed(current_ep: int, delta_ep: int) -> void:
	active_ep = current_ep
	if delta_ep > 0 and _ep_popup_label != null:
		_ep_popup_label.text = "+%d EP   //   %d EP" % [delta_ep, active_ep]
		_ep_popup_label.modulate.a = 1.0
		_ep_popup_label.visible = true
		_ep_popup_timer = EP_POPUP_DURATION


func _on_vehicle_hijacked(_driver: Node, vehicle: Node3D, vehicle_type: StringName) -> void:
	active_vehicle = vehicle
	active_vehicle_type = vehicle_type
	_vehicle_panel.visible = true
	_vehicle_hp_bar.value = 1.0
	_update_vehicle_live()
	_refresh_shield_block_cue()
	_refresh_prompt()


func _on_vehicle_exited(_driver: Node, _vehicle: Node3D) -> void:
	active_vehicle = null
	active_vehicle_type = &""
	_vehicle_panel.visible = false
	_refresh_shield_block_cue()
	_refresh_prompt()


func _on_vehicle_destroyed(vehicle: Node3D, _world_pos: Vector3) -> void:
	if active_vehicle == vehicle:
		active_vehicle = null
		active_vehicle_type = &""
		_vehicle_panel.visible = false
		_refresh_shield_block_cue()
		_refresh_prompt()


func _on_target_lock_changed(target: Node3D) -> void:
	locked_target = target
	_update_target_lock_bracket()
	_refresh_prompt()


func _on_zone_entered(_zone_id: StringName, zone_type: StringName, display_name: String) -> void:
	var name_upper: String = display_name.strip_edges().to_upper()
	var fallback_name: String = ""
	var accent_col: Color = COLOR_AMBER
	match zone_type:
		&"green_civilian":
			fallback_name = "GREEN MIDTOWN"
			accent_col = Color(0.38, 0.74, 0.50, 0.95)
		&"yellow_quarantine":
			fallback_name = "YELLOW QUARANTINE"
			accent_col = COLOR_AMBER
		&"red_infected":
			fallback_name = "RED INFECTED ZONE"
			accent_col = COLOR_CRIMSON_BRIGHT
		&"aegis_base":
			fallback_name = "AEGIS BASE"
			accent_col = COLOR_STEEL_BLUE
		_:
			fallback_name = String(zone_type).replace("_", " ").to_upper()
	var resolved_name: String = fallback_name if name_upper.is_empty() else name_upper
	var zone_changed: bool = (resolved_name != current_district_name) or (zone_type != current_zone_type)
	current_district_name = resolved_name
	current_zone_type = zone_type

	if minimap_radar != null:
		minimap_radar.set_zone_type(zone_type)

	# Show a brief top-center district whisper when crossing zones (never permanently glued under minimap!).
	if _has_seen_initial_zone or zone_changed:
		_district_banner_label.text = resolved_name
		_district_banner_label.add_theme_color_override(&"font_color", Color(0.95, 0.96, 0.98, 0.96))
		if _district_banner_ribbon != null:
			_district_banner_ribbon.accent_color = accent_col
			_district_banner_ribbon.queue_redraw()
		_district_banner_panel.modulate.a = 1.0
		_district_banner_panel.visible = true
		_district_banner_timer = DISTRICT_BANNER_DURATION
	_has_seen_initial_zone = true


func _on_district_changed_dynamic(zone_id: StringName, zone_type: StringName, display_name: String) -> void:
	_on_zone_entered(zone_id, zone_type, display_name)


func _on_mission_started(_mission_id: StringName, title: String) -> void:
	active_mission_title = title
	_mission_title_label.text = title.to_upper()
	_mission_panel.visible = true


func _on_mission_objective_updated(_mission_id: StringName, objective_text: String, progress: float, marker_pos: Vector3) -> void:
	active_objective_text = objective_text
	active_objective_progress = clampf(progress, 0.0, 1.0)
	active_objective_pos = marker_pos
	_mission_obj_label.text = objective_text
	_mission_progress_bar.value = active_objective_progress
	_mission_progress_bar.visible = active_objective_progress > 0.005
	_mission_panel.visible = true
	if marker_pos != Vector3.ZERO:
		var dist_m: float = _player_world_pos.distance_to(marker_pos)
		_mission_dist_label.text = "%dm" % int(round(dist_m))
		if minimap_radar != null:
			minimap_radar.set_mission_marker(marker_pos, true)
	else:
		_mission_dist_label.text = ""
		if minimap_radar != null:
			minimap_radar.set_mission_marker(Vector3.ZERO, false)


func _on_mission_completed(_mission_id: StringName, ep_reward: int) -> void:
	show_toast("MISSION COMPLETE", "%s  (+%d EP)" % [active_mission_title.to_upper(), ep_reward], 4.5, COLOR_AMBER)
	_mission_panel.visible = false
	if minimap_radar != null:
		minimap_radar.set_mission_marker(Vector3.ZERO, false)


func _on_mission_failed(_mission_id: StringName, reason: String) -> void:
	show_toast("MISSION FAILED", reason, 4.5, COLOR_CRIMSON_BRIGHT)


func _on_side_event_started(event_id: StringName, event_type: StringName, duration: float) -> void:
	side_event_active = true
	side_event_remaining = maxf(duration, 0.0)
	_side_event_panel.visible = true
	_side_event_label.text = "%s (%s)  //  %.1fs" % [String(event_id).to_upper(), String(event_type).to_upper(), side_event_remaining]


func _on_side_event_completed(event_id: StringName, medal: StringName, ep_reward: int) -> void:
	side_event_active = false
	_side_event_panel.visible = false
	show_toast("EVENT COMPLETE // %s" % String(medal).to_upper(), "%s  (+%d EP)" % [String(event_id).to_upper(), ep_reward], 4.0, COLOR_AMBER)


func _on_web_node_unlocked(node_id: StringName, memory_title: String) -> void:
	_memory_flash_timer = MEMORY_FLASH_DURATION
	_memory_flash_title = memory_title.strip_edges().to_upper()
	_update_memory_flash_overlay()
	var banner_body: String = memory_title
	if MemoryWebManager.instance != null and is_instance_valid(MemoryWebManager.instance):
		var def: WebNodeDefinition = MemoryWebManager.instance.get_node_def(node_id)
		if def != null and not def.target_name.is_empty():
			banner_body = "%s  //  %s" % [memory_title, def.target_name.to_upper()]
	show_toast("MEMORY WEB // NEURAL FLASHBACK", banner_body, 4.8, COLOR_CRIMSON_BRIGHT)


func _on_patsy_triggered(_framer: Node, _target: Node3D, duration: float) -> void:
	_near_patsy_target = null
	show_toast("TACTICAL RADIO // PATSY", "PATSY FRAMED — FRIENDLY FIRE ACTIVE", clampf(duration, 3.2, 4.5), COLOR_AMBER)
	_refresh_prompt()


func _on_devastator_triggered(devastator_id: StringName, _world_pos: Vector3, _radius: float) -> void:
	if devastator_id != &"":
		set_active_devastator(devastator_id, true)


func _on_devastator_changed_dynamic(devastator_id: StringName) -> void:
	if devastator_id != &"":
		set_active_devastator(devastator_id, true)


func _on_entity_consumed(
	_consumer: Node,
	_victim_archetype: StringName,
	disguise_id: StringName,
	heal_amount: float,
	was_stealth: bool,
	_web_node_id: StringName
) -> void:
	_consume_flash_alpha = 0.14 if comfort_mode else 0.30
	_consume_flash_overlay.color = Color(0.62, 0.06, 0.07, _consume_flash_alpha)
	var prefix: String = "STEALTH CONSUME" if was_stealth else "TARGET CONSUMED"
	show_toast(prefix, "DISGUISE: %s  (+%d HP)" % [String(disguise_id).replace("_", " ").to_upper(), int(round(heal_amount))], 3.0, COLOR_CRIMSON_BRIGHT)


func _on_upgrade_purchased(upgrade_id: StringName) -> void:
	show_toast("EVOLUTION ACQUIRED", String(upgrade_id).replace("_", " ").to_upper(), 3.2, COLOR_AMBER)


func _on_comfort_mode_toggled(enabled: bool) -> void:
	comfort_mode = enabled
	if minimap_radar != null:
		minimap_radar.set_comfort_mode(enabled)
	_refresh_vitals()
	if _memory_flash_timer > 0.0:
		_update_memory_flash_overlay()


## Borderless silky vertex-interpolated smoked ribbon backdrop (zero banding!).
class _SmokedRibbonBg extends Control:
	var accent_color: Color = Color(0.90, 0.66, 0.20, 0.85)
	## 0 = centered symmetric fade, 1 = left-anchored fade-to-right.
	var fade_mode: int = 0

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	func _draw() -> void:
		var w: float = size.x
		var h: float = size.y
		if w <= 8.0 or h <= 4.0:
			return
		var c_zero := Color(0.014, 0.018, 0.026, 0.0)
		var c_mid := Color(0.014, 0.018, 0.026, 0.76)
		var c_edge := Color(0.014, 0.018, 0.026, 0.42)
		if fade_mode == 0:
			var x_in_l: float = w * 0.14
			var x_in_r: float = w * 0.86
			draw_polygon(
				PackedVector2Array([Vector2(0.0, 0.0), Vector2(x_in_l, 0.0), Vector2(x_in_l, h), Vector2(0.0, h)]),
				PackedColorArray([c_zero, c_mid, c_mid, c_zero])
			)
			draw_rect(Rect2(x_in_l, 0.0, x_in_r - x_in_l, h), c_mid, true)
			draw_polygon(
				PackedVector2Array([Vector2(x_in_r, 0.0), Vector2(w, 0.0), Vector2(w, h), Vector2(x_in_r, h)]),
				PackedColorArray([c_mid, c_zero, c_zero, c_mid])
			)
			var pad: float = w * 0.12
			var mid_x: float = w * 0.5
			var a_zero := Color(accent_color.r, accent_color.g, accent_color.b, 0.0)
			var a_peak := Color(accent_color.r, accent_color.g, accent_color.b, 0.62)
			draw_polygon(
				PackedVector2Array([Vector2(pad, h - 1.2), Vector2(mid_x, h - 1.2), Vector2(mid_x, h), Vector2(pad, h)]),
				PackedColorArray([a_zero, a_peak, a_peak, a_zero])
			)
			draw_polygon(
				PackedVector2Array([Vector2(mid_x, h - 1.2), Vector2(w - pad, h - 1.2), Vector2(w - pad, h), Vector2(mid_x, h)]),
				PackedColorArray([a_peak, a_zero, a_zero, a_peak])
			)
		else:
			var mid_x: float = w * 0.48
			draw_polygon(
				PackedVector2Array([Vector2(2.0, 0.0), Vector2(mid_x, 0.0), Vector2(mid_x, h), Vector2(0.0, h)]),
				PackedColorArray([c_mid, c_edge, c_edge, c_mid])
			)
			draw_polygon(
				PackedVector2Array([Vector2(mid_x, 0.0), Vector2(w, 0.0), Vector2(w, h), Vector2(mid_x, h)]),
				PackedColorArray([c_edge, c_zero, c_zero, c_edge])
			)
			var slash := PackedVector2Array([
				Vector2(0.0, 0.0), Vector2(3.5, 0.0), Vector2(1.5, h), Vector2(-2.0, h),
			])
			draw_colored_polygon(slash, Color(accent_color.r, accent_color.g, accent_color.b, 0.92))
			draw_polygon(
				PackedVector2Array([Vector2(0.0, h - 1.2), Vector2(w * 0.80, h - 1.2), Vector2(w * 0.80, h), Vector2(0.0, h)]),
				PackedColorArray([
					Color(accent_color.r, accent_color.g, accent_color.b, 0.56),
					Color(accent_color.r, accent_color.g, accent_color.b, 0.0),
					Color(accent_color.r, accent_color.g, accent_color.b, 0.0),
					Color(accent_color.r, accent_color.g, accent_color.b, 0.56),
				])
			)


## Authentic Prototype 1 (2009) Top-Left Unified Health Bar + Right-End Electric-Blue Critical Mass Tip.
## Zero numeric HP text, zero separate sub-bar, zero clutter.
class _VitalsGaugeCanvas extends Control:
	var owner_hud: GameplayHUD

	func _draw() -> void:
		if owner_hud == null:
			return

		var hp_ratio: float = clampf(owner_hud.current_hp / maxf(owner_hud.max_hp, 1.0), 0.0, 1.0)
		var lag_ratio: float = clampf(owner_hud._hp_lag_ratio, hp_ratio, 1.0)
		var cm_cap: float = maxf(owner_hud.max_critical_mass, 1.0)
		var cm_ratio: float = clampf(owner_hud.critical_mass / cm_cap, 0.0, 1.0)
		var cm_ready: bool = owner_hud.critical_mass >= 0.99
		var low_hp_surge: bool = hp_ratio <= 0.25 and hp_ratio > 0.0
		var pulse: float = 0.0 if owner_hud.comfort_mode else (0.5 + 0.5 * sin(owner_hud._pulse_time * 6.8))

		# Primary continuous crimson health bar geometry.
		var hx: float = 4.0
		var hy: float = 7.0
		var hw: float = 216.0
		var hh: float = 14.0
		var shear: float = 6.5

		# Seamless right-end Critical Mass blue overcharge tip geometry.
		var cm_x: float = hx + hw + 2.5
		var cm_y: float = hy + 1.0
		var cm_w: float = 96.0
		var cm_h: float = hh - 2.0
		var cm_shear: float = 5.6

		# 1. Soft exterior drop shadow behind unified bar silhouette.
		var total_w: float = hw + 2.5 + cm_w
		draw_colored_polygon(_slanted_rect(hx + 1.5, hy + 2.5, hw + 2.0, hh + 1.0, shear), Color(0.0, 0.0, 0.0, 0.48))
		if cm_ratio > 0.002:
			draw_colored_polygon(_slanted_rect(cm_x + 1.2, cm_y + 2.0, cm_w * cm_ratio + 1.0, cm_h + 1.0, cm_shear), Color(0.0, 0.0, 0.0, 0.42))

		# 2. Dark obsidian recessed trough for main Health Bar.
		var h_bg: PackedVector2Array = _slanted_rect(hx, hy, hw, hh, shear)
		draw_colored_polygon(h_bg, Color(0.030, 0.036, 0.046, 0.84))

		# Subtle empty Critical Mass extension docking rail on the right end.
		var cm_bg: PackedVector2Array = _slanted_rect(cm_x, cm_y, cm_w, cm_h, cm_shear)
		draw_colored_polygon(cm_bg, Color(0.028, 0.036, 0.050, 0.52 if cm_ratio > 0.002 else 0.20))

		# 3. Trailing damage-drain ghost bar.
		if lag_ratio > hp_ratio + 0.004:
			var lag_w: float = hw * lag_ratio
			draw_colored_polygon(_slanted_rect(hx, hy, lag_w, hh, shear), Color(0.96, 0.78, 0.72, 0.70))

		# 4. Continuous fluid arterial-crimson Health Fill (no RPG grid cuts!).
		if hp_ratio > 0.002:
			var fill_w: float = hw * hp_ratio
			var base_col := Color(0.54, 0.055, 0.065, 0.98)
			var core_col := Color(0.86, 0.125, 0.135, 0.99)
			var sheen_col := Color(1.0, 0.48, 0.44, 0.50)
			if low_hp_surge:
				# Prototype 1 Adrenaline Surge: critical red bar flashes electric blue-crimson!
				base_col = base_col.lerp(Color(0.12, 0.48, 0.88, 0.98), pulse * 0.65)
				core_col = core_col.lerp(Color(0.28, 0.80, 1.0, 0.99), pulse * 0.72)
				sheen_col = Color(0.76, 0.95, 1.0, 0.68)
			draw_colored_polygon(_slanted_rect(hx, hy, fill_w, hh, shear), base_col)
			var mid_shear: float = shear * 0.55
			draw_colored_polygon(_slanted_rect(hx + (shear - mid_shear), hy, fill_w, hh * 0.55, mid_shear), core_col)
			var top_shear: float = shear * 0.18
			draw_colored_polygon(_slanted_rect(hx + (shear - top_shear), hy, fill_w, 2.4, top_shear), sheen_col)
			if hp_ratio < 0.995:
				draw_line(Vector2(hx + fill_w + shear, hy), Vector2(hx + fill_w, hy + hh), Color(1.0, 0.82, 0.78, 0.82), 1.4, true)

		# 5. Seamless Right-End Electric-Blue Critical Mass Overcharge Tip!
		if cm_ratio > 0.002:
			var cm_fill_w: float = cm_w * cm_ratio
			if cm_ready:
				# Soft electric-blue plasma aura around full Critical Mass extension!
				var glow_a: float = 0.22 + pulse * 0.24
				draw_colored_polygon(
					_slanted_rect(cm_x - 2.0, cm_y - 2.0, cm_fill_w + 4.0, cm_h + 4.0, cm_shear),
					Color(0.16, 0.74, 1.0, glow_a)
				)
			var cm_base := Color(0.07, 0.46, 0.88, 0.98)
			var cm_core := Color(
				lerpf(0.20, 0.56, pulse if cm_ready else 0.0),
				lerpf(0.76, 0.94, pulse if cm_ready else 0.0),
				1.0,
				0.99
			)
			draw_colored_polygon(_slanted_rect(cm_x, cm_y, cm_fill_w, cm_h, cm_shear), cm_base)
			var cm_mid_sh: float = cm_shear * 0.54
			draw_colored_polygon(_slanted_rect(cm_x + (cm_shear - cm_mid_sh), cm_y, cm_fill_w, cm_h * 0.54, cm_mid_sh), cm_core)
			var cm_top_sh: float = cm_shear * 0.20
			draw_colored_polygon(_slanted_rect(cm_x + (cm_shear - cm_top_sh), cm_y, cm_fill_w, 2.2, cm_top_sh), Color(0.84, 0.97, 1.0, 0.78))
			# Crisp luminous seam where core health meets Critical Mass overcharge!
			draw_line(Vector2(cm_x + cm_shear, cm_y - 1.0), Vector2(cm_x, cm_y + cm_h + 1.0), Color(0.78, 0.95, 1.0, 0.90), 1.5, true)

		# 6. Sleek brushed-gunmetal bevel frame + left bio-tech end cap.
		var h_rim: PackedVector2Array = h_bg.duplicate()
		h_rim.append(h_bg[0])
		draw_polyline(h_rim, Color(0.72, 0.78, 0.86, 0.42), 1.2, true)
		draw_line(h_bg[0], h_bg[1], Color(0.94, 0.97, 1.0, 0.36), 1.0, true)

		# Left vertical angled crimson cap anchor (signature Prototype 1 silhouette).
		var left_cap := PackedVector2Array([
			Vector2(hx - 4.0 + shear, hy - 1.0),
			Vector2(hx - 0.5 + shear, hy - 1.0),
			Vector2(hx - 0.5, hy + hh + 1.0),
			Vector2(hx - 4.0, hy + hh + 1.0),
		])
		draw_colored_polygon(left_cap, Color(0.84, 0.16, 0.17, 0.92))

		var cm_rim: PackedVector2Array = cm_bg.duplicate()
		cm_rim.append(cm_bg[0])
		var cm_rim_col := Color(0.42, 0.84, 1.0, 0.65) if cm_ratio > 0.002 else Color(0.56, 0.62, 0.72, 0.24)
		draw_polyline(cm_rim, cm_rim_col, 1.0, true)

		# Subtle tapered bottom metallic accent underline fading smoothly to transparent right.
		var base_line_col := Color(0.28, 0.80, 1.0, 0.52) if cm_ready else Color(0.78, 0.84, 0.90, 0.26)
		draw_polygon(
			PackedVector2Array([Vector2(hx - 3.0, hy + hh + 3.5), Vector2(hx + total_w, hy + hh + 3.5), Vector2(hx + total_w, hy + hh + 4.5), Vector2(hx - 3.0, hy + hh + 4.5)]),
			PackedColorArray([base_line_col, Color(base_line_col.r, base_line_col.g, base_line_col.b, 0.0), Color(base_line_col.r, base_line_col.g, base_line_col.b, 0.0), base_line_col])
		)

	func _slanted_rect(x: float, y: float, w: float, h: float, shear: float) -> PackedVector2Array:
		return PackedVector2Array([
			Vector2(x + shear, y),
			Vector2(x + w + shear, y),
			Vector2(x + w, y + h),
			Vector2(x, y + h),
		])


## Bottom-Right Auto-Dimming Pure Vector Active Power & Vision Medallion Cluster.
class _ActivePowerEmblemCanvas extends Control:
	var owner_hud: GameplayHUD

	func _draw() -> void:
		if owner_hud == null:
			return
		var has_bio: bool = owner_hud.active_offensive_power != &"fists"
		var has_def: bool = owner_hud.active_defensive_power != &"none" and owner_hud.active_defensive_power != &""
		var has_vis: bool = owner_hud.active_vision_mode != &"normal" and owner_hud.active_vision_mode != &""

		# Primary Offensive Power Medallion (bottom-right socket).
		var main_c := Vector2(size.x - 26.0, size.y - 26.0)
		var main_r: float = 22.0
		_draw_chamfered_socket(
			main_c,
			main_r,
			Color(0.86, 0.16, 0.16, 0.84) if has_bio else Color(0.66, 0.72, 0.80, 0.42)
		)
		var glyph_col := Color(0.96, 0.97, 0.99, 0.98) if has_bio else Color(0.82, 0.86, 0.92, 0.88)
		var glyph_acc := Color(0.92, 0.22, 0.22, 0.96) if has_bio else Color(0.68, 0.74, 0.80, 0.78)
		_draw_power_glyph(main_c, owner_hud.active_offensive_power, 14.0, glyph_col, glyph_acc)

		# Secondary Defensive Satellite Socket (upper-left of main socket, visible when Armor/Shield active).
		if has_def:
			var def_c: Vector2 = main_c + Vector2(-34.0, -18.0)
			var def_col := Color(0.40, 0.74, 0.98, 0.96) if owner_hud.active_defensive_power == &"shield" else Color(0.88, 0.20, 0.20, 0.96)
			_draw_chamfered_socket(def_c, 13.5, def_col)
			_draw_defensive_glyph(def_c, owner_hud.active_defensive_power, 8.2, Color(0.95, 0.97, 1.0, 0.96), def_col)

		# Vision Mode Satellite Socket (lower-left of main socket, visible when Infected/Thermal active).
		if has_vis:
			var vis_c: Vector2 = main_c + Vector2(-36.0, 12.0)
			var vis_col: Color = GameplayHUD.COLOR_VISION_INFECTED if owner_hud.active_vision_mode == &"infected" else GameplayHUD.COLOR_VISION_THERMAL
			_draw_chamfered_socket(vis_c, 12.5, vis_col)
			_draw_vision_glyph(vis_c, owner_hud.active_vision_mode, 7.2, vis_col)

	func _draw_chamfered_socket(c: Vector2, r: float, rim_col: Color) -> void:
		var cut: float = r * 0.34
		var pts := PackedVector2Array([
			c + Vector2(-r + cut, -r),
			c + Vector2(r - cut, -r),
			c + Vector2(r, -r + cut),
			c + Vector2(r, r - cut),
			c + Vector2(r - cut, r),
			c + Vector2(-r + cut, r),
			c + Vector2(-r, r - cut),
			c + Vector2(-r, -r + cut),
		])
		var sh := PackedVector2Array()
		for p: Vector2 in pts:
			sh.append(p + Vector2(0.0, 2.0))
		draw_colored_polygon(sh, Color(0.0, 0.0, 0.0, 0.45))
		draw_colored_polygon(pts, Color(0.032, 0.038, 0.048, 0.84))
		var ring: PackedVector2Array = pts.duplicate()
		ring.append(pts[0])
		draw_polyline(ring, rim_col, 1.4, true)
		draw_line(pts[7], pts[0], Color(0.95, 0.97, 1.0, 0.30), 1.0, true)
		draw_line(pts[0], pts[1], Color(0.95, 0.97, 1.0, 0.22), 1.0, true)

	func _xform(c: Vector2, s: float, pts: Array[Vector2]) -> PackedVector2Array:
		var out := PackedVector2Array()
		for p: Vector2 in pts:
			out.append(c + p * s)
		return out

	func _draw_defensive_glyph(c: Vector2, def_id: StringName, s: float, col: Color, acc: Color) -> void:
		if def_id == &"shield":
			draw_colored_polygon(_xform(c, s, [
				Vector2(0.0, -0.88), Vector2(0.72, -0.54), Vector2(0.64, 0.14),
				Vector2(0.0, 0.88), Vector2(-0.64, 0.14), Vector2(-0.72, -0.54),
			]), col)
			draw_line(c + Vector2(0.0, -0.78) * s, c + Vector2(0.0, 0.78) * s, acc, 1.4, true)
		else:
			draw_colored_polygon(_xform(c, s, [
				Vector2(-0.88, -0.22), Vector2(-0.52, -0.66), Vector2(-0.20, -0.50), Vector2(-0.32, 0.04), Vector2(-0.74, 0.04),
			]), acc)
			draw_colored_polygon(_xform(c, s, [
				Vector2(0.88, -0.22), Vector2(0.52, -0.66), Vector2(0.20, -0.50), Vector2(0.32, 0.04), Vector2(0.74, 0.04),
			]), acc)
			draw_colored_polygon(_xform(c, s, [
				Vector2(-0.38, -0.54), Vector2(0.0, -0.80), Vector2(0.38, -0.54),
				Vector2(0.44, 0.18), Vector2(0.0, 0.86), Vector2(-0.44, 0.18),
			]), col)

	func _draw_vision_glyph(c: Vector2, _vis_id: StringName, s: float, col: Color) -> void:
		var top_arc := PackedVector2Array()
		var bot_arc := PackedVector2Array()
		for i: int in range(7):
			var t: float = float(i) / 6.0
			var x: float = lerpf(-s, s, t)
			var y: float = sin(t * PI) * s * 0.56
			top_arc.append(c + Vector2(x, -y))
			bot_arc.append(c + Vector2(x, y))
		draw_polyline(top_arc, col, 1.5, true)
		draw_polyline(bot_arc, col, 1.5, true)
		draw_circle(c, s * 0.34, col)

	func _draw_power_glyph(c: Vector2, power_id: StringName, s: float, col: Color, accent: Color) -> void:
		match power_id:
			&"claws":
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.76, 0.56), Vector2(-0.28, 0.22), Vector2(0.06, 0.56), Vector2(-0.46, 0.84),
				]), accent)
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.40, 0.26), Vector2(-0.18, -0.22), Vector2(0.20, -0.68), Vector2(0.66, -0.88),
					Vector2(0.30, -0.44), Vector2(-0.04, 0.02), Vector2(-0.18, 0.34),
				]), col)
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.20, 0.38), Vector2(0.12, -0.08), Vector2(0.50, -0.42), Vector2(0.92, -0.44),
					Vector2(0.50, -0.16), Vector2(0.14, 0.16), Vector2(-0.02, 0.46),
				]), col)
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.02, 0.50), Vector2(0.30, 0.18), Vector2(0.66, 0.02), Vector2(0.90, 0.10),
					Vector2(0.54, 0.28), Vector2(0.18, 0.48), Vector2(0.04, 0.62),
				]), col)
			&"blade":
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.92, 0.76), Vector2(-0.58, 0.34), Vector2(-0.26, 0.56), Vector2(-0.62, 0.94),
				]), accent)
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.64, 0.40), Vector2(-0.42, 0.06), Vector2(-0.50, -0.08), Vector2(-0.18, -0.16),
					Vector2(0.14, -0.50), Vector2(0.96, -0.94), Vector2(0.72, -0.20),
					Vector2(0.32, 0.28), Vector2(-0.18, 0.58), Vector2(-0.50, 0.70),
				]), col)
			&"hammerfist":
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.28, 0.42), Vector2(0.28, 0.42), Vector2(0.20, 0.88), Vector2(-0.36, 0.88),
				]), accent)
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.88, -0.44), Vector2(-0.62, -0.76), Vector2(0.54, -0.72), Vector2(0.88, -0.32),
					Vector2(0.84, 0.30), Vector2(0.52, 0.54), Vector2(-0.44, 0.54), Vector2(-0.86, 0.22),
				]), col)
				var hcut := Color(0.03, 0.035, 0.045, 0.88)
				draw_line(c + Vector2(-0.26, -0.72) * s, c + Vector2(-0.28, 0.06) * s, hcut, 1.3, true)
				draw_line(c + Vector2(0.22, -0.70) * s, c + Vector2(0.20, 0.06) * s, hcut, 1.3, true)
				draw_line(c + Vector2(-0.80, 0.06) * s, c + Vector2(0.36, 0.08) * s, hcut, 1.3, true)
			&"whipfist":
				var wp: PackedVector2Array = _xform(c, s, [
					Vector2(-0.84, 0.76), Vector2(-0.76, 0.36), Vector2(-0.42, 0.16),
					Vector2(-0.04, 0.28), Vector2(0.30, 0.16), Vector2(0.48, -0.26), Vector2(0.66, -0.58),
				])
				draw_polyline(wp, col, 2.2, true)
				draw_colored_polygon(_xform(c, s, [
					Vector2(0.38, -0.58), Vector2(0.94, -0.90), Vector2(0.74, -0.22), Vector2(0.56, -0.44),
				]), accent)
			&"musclemass":
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.78, 0.44), Vector2(-0.72, -0.10), Vector2(-0.34, -0.40), Vector2(0.10, -0.30),
					Vector2(0.26, 0.00), Vector2(0.42, -0.56), Vector2(0.78, -0.64), Vector2(0.82, -0.18),
					Vector2(0.50, 0.54), Vector2(-0.10, 0.62), Vector2(-0.56, 0.58),
				]), col)
				draw_polyline(_xform(c, s, [Vector2(-0.38, -0.56), Vector2(-0.12, -0.80), Vector2(0.14, -0.56)]), accent, 1.5, true)
			_:
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.68, -0.34), Vector2(-0.36, -0.58), Vector2(0.36, -0.58),
					Vector2(0.68, -0.34), Vector2(0.68, 0.22), Vector2(0.38, 0.50),
					Vector2(-0.38, 0.50), Vector2(-0.68, 0.20),
				]), col)
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.36, 0.58), Vector2(0.36, 0.58), Vector2(0.28, 0.84), Vector2(-0.28, 0.84),
				]), accent)
				var fcut := Color(0.03, 0.035, 0.045, 0.92)
				draw_line(c + Vector2(-0.26, -0.56) * s, c + Vector2(-0.24, -0.02) * s, fcut, 1.2, true)
				draw_line(c + Vector2(0.02, -0.56) * s, c + Vector2(0.02, -0.02) * s, fcut, 1.2, true)
				draw_line(c + Vector2(0.30, -0.54) * s, c + Vector2(0.28, -0.02) * s, fcut, 1.2, true)
				draw_polyline(_xform(c, s, [Vector2(-0.58, 0.08), Vector2(0.18, 0.06), Vector2(0.26, 0.36)]), fcut, 1.3, true)


class _TargetLockBracket extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(44.0, 44.0)
		size = Vector2(44.0, 44.0)

	func _draw() -> void:
		var s: float = size.x
		var corner: float = 10.0
		var col := Color(0.92, 0.16, 0.16, 0.94)
		var w: float = 2.0
		draw_line(Vector2(0.0, 0.0), Vector2(corner, 0.0), col, w, true)
		draw_line(Vector2(0.0, 0.0), Vector2(0.0, corner), col, w, true)
		draw_line(Vector2(s, 0.0), Vector2(s - corner, 0.0), col, w, true)
		draw_line(Vector2(s, 0.0), Vector2(s, corner), col, w, true)
		draw_line(Vector2(0.0, s), Vector2(corner, s), col, w, true)
		draw_line(Vector2(0.0, s), Vector2(0.0, s - corner), col, w, true)
		draw_line(Vector2(s, s), Vector2(s - corner, s), col, w, true)
		draw_line(Vector2(s, s), Vector2(s, s - corner), col, w, true)


## 0.8s stylized monochrome + crimson neural memory flashback pulse (attenuated in Comfort Mode).
class _MemoryFlashOverlay extends Control:
	var intensity: float = 0.0
	var pulse_phase: float = 0.0
	var comfort_mode: bool = false
	var flash_title: String = ""

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	func _draw() -> void:
		if intensity <= 0.002 or size.x < 10.0 or size.y < 10.0:
			return
		var w: float = size.x
		var h: float = size.y
		var a: float = clampf(intensity, 0.0, 0.85)

		# 1. High-contrast monochrome flash veil (bright cold silver-white punch decaying to charcoal).
		var mono_bright: float = clampf(1.0 - pulse_phase * 2.2, 0.0, 1.0)
		var mono_col := Color(
			lerpf(0.05, 0.88, mono_bright),
			lerpf(0.055, 0.90, mono_bright),
			lerpf(0.065, 0.92, mono_bright),
			a * (0.42 if comfort_mode else 0.56)
		)
		draw_rect(Rect2(Vector2.ZERO, size), mono_col, true)

		# 2. Crimson neural perimeter vignette strips.
		var edge_w: float = w * 0.16
		var edge_h: float = h * 0.14
		var crim_edge := Color(0.76, 0.06, 0.08, a * (0.46 if comfort_mode else 0.72))
		var crim_zero := Color(0.76, 0.06, 0.08, 0.0)
		draw_polygon(
			PackedVector2Array([Vector2(0.0, 0.0), Vector2(edge_w, 0.0), Vector2(edge_w, h), Vector2(0.0, h)]),
			PackedColorArray([crim_edge, crim_zero, crim_zero, crim_edge])
		)
		draw_polygon(
			PackedVector2Array([Vector2(w - edge_w, 0.0), Vector2(w, 0.0), Vector2(w, h), Vector2(w - edge_w, h)]),
			PackedColorArray([crim_zero, crim_edge, crim_edge, crim_zero])
		)
		draw_polygon(
			PackedVector2Array([Vector2(0.0, 0.0), Vector2(w, 0.0), Vector2(w, edge_h), Vector2(0.0, edge_h)]),
			PackedColorArray([crim_edge, crim_edge, crim_zero, crim_zero])
		)
		draw_polygon(
			PackedVector2Array([Vector2(0.0, h - edge_h), Vector2(w, h - edge_h), Vector2(w, h), Vector2(0.0, h)]),
			PackedColorArray([crim_zero, crim_zero, crim_edge, crim_edge])
		)

		# 3. Stylized crimson neural synapse tendrils + scan flicker bars.
		var strand_alpha: float = a * (0.35 if comfort_mode else 0.82)
		var strand_col := Color(0.92, 0.12, 0.14, strand_alpha)
		var center := Vector2(w * 0.5, h * 0.5)
		var ray_count: int = 6 if comfort_mode else 12
		for i: int in range(ray_count):
			var ang: float = (float(i) / float(ray_count)) * TAU + pulse_phase * 0.45
			var dir := Vector2(cos(ang), sin(ang))
			var perp := Vector2(-dir.y, dir.x)
			var p0: Vector2 = center + dir * (minf(w, h) * 0.24)
			var p1: Vector2 = center + dir * (minf(w, h) * 0.42) + perp * (sin(float(i) * 2.7 + pulse_phase * 9.0) * 26.0)
			var p2: Vector2 = center + dir * (maxf(w, h) * 0.62) + perp * (cos(float(i) * 1.9) * 44.0)
			draw_polyline(PackedVector2Array([p0, p1, p2]), strand_col, 1.6, true)

		if not comfort_mode:
			var scan_col := Color(0.96, 0.96, 0.98, a * 0.28)
			for s_i: int in range(4):
				var sy: float = fmod((float(s_i) * 0.23 + pulse_phase * 0.65), 1.0) * h
				draw_rect(Rect2(0.0, sy, w, 2.0), scan_col, true)
