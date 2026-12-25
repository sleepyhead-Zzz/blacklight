class_name GameplayHUD
extends CanvasLayer

## AAA Prototype (2009) Minimalist Cinematic Gameplay HUD.
## Borderless slanted tactical gauges, smoked-glass circular radar, auto-hiding dynamic
## alert indicator, zero permanent bottom keybind bar, and 100% EventBus/test-contract fidelity.

const COLOR_CRIMSON := Color(0.68, 0.095, 0.105, 1.0)
const COLOR_CRIMSON_BRIGHT := Color(0.84, 0.135, 0.140, 1.0)
const COLOR_AMBER := Color(0.90, 0.66, 0.20, 1.0)
const COLOR_STEEL_BLUE := Color(0.38, 0.66, 0.90, 1.0)
const COLOR_TEXT := Color(0.94, 0.95, 0.97, 0.97)
const COLOR_SUBTEXT := Color(0.74, 0.78, 0.84, 0.88)
const COLOR_VISION_INFECTED := Color(0.96, 0.42, 0.24, 0.98)
const COLOR_VISION_THERMAL := Color(0.36, 0.84, 0.96, 0.98)
const PROXIMITY_POLL_INTERVAL: float = 0.12

@export var respect_hide_hud_cli: bool = true

var current_hp: float = 100.0
var max_hp: float = 100.0
var critical_mass: float = 0.0
var active_ep: int = 0
var active_offensive_power: StringName = &"fists"
var active_defensive_power: StringName = &"none"
var active_vision_mode: StringName = &"normal"
var active_disguise_id: StringName = &"alex"
var is_disguised: bool = false
var stealth_state: StringName = &"clear"
var comfort_mode: bool = false
var active_vehicle: Node3D = null
var active_vehicle_type: StringName = &""
var locked_target: Node3D = null
var active_mission_title: String = ""
var active_objective_text: String = ""
var active_objective_progress: float = 0.0
var active_objective_pos: Vector3 = Vector3.ZERO
var side_event_active: bool = false
var side_event_remaining: float = 0.0
var last_toast_text: String = ""

var _root: Control
var _vitals_gauge: _VitalsGaugeCanvas
var _health_bar: ProgressBar
var _health_value_label: Label
var _crit_mass_bar: ProgressBar
var _crit_mass_label: Label
var _disguise_row: HBoxContainer
var _disguise_label: Label
var _disguise_status_label: Label
var _power_label: Label
var _ep_label: Label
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
var _prompt_panel: PanelContainer
var _prompt_ribbon: _SmokedRibbonBg
var _prompt_label: Label
var _district_dot: _DistrictDotGlyph
var _district_label: Label
var _toast_panel: PanelContainer
var _toast_ribbon: _SmokedRibbonBg
var _toast_title_label: Label
var _toast_body_label: Label
var _vignette_overlay: ColorRect
var _consume_flash_overlay: ColorRect
var _lock_reticle: Control

var minimap_radar: MinimapRadar
var alert_indicator: AlertIndicatorUI

var _toast_timer: float = 0.0
var _consume_flash_alpha: float = 0.0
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
var _proximity_poll_timer: float = 0.0


func _ready() -> void:
	layer = 5
	_init_fonts()
	_build_ui()
	_sync_from_game_state()
	_connect_events()
	_refresh_all()
	if respect_hide_hud_cli and _has_hide_hud_arg():
		visible = false


func _exit_tree() -> void:
	_disconnect_events()
	_held_grab_target = null
	_near_hijackable = null
	_near_consumable = null
	_near_grabbable = null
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
	lbl.add_theme_color_override(&"font_outline_color", Color(0.02, 0.024, 0.032, 0.74))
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
	_safe_connect(bus.entity_consumed, _on_entity_consumed)
	_safe_connect(bus.upgrade_purchased, _on_upgrade_purchased)
	_safe_connect(bus.comfort_mode_toggled, _on_comfort_mode_toggled)
	if bus.has_signal(&"district_changed"):
		if not bus.is_connected(&"district_changed", _on_district_changed_dynamic):
			bus.connect(&"district_changed", _on_district_changed_dynamic)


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
	_safe_disconnect(bus.entity_consumed, _on_entity_consumed)
	_safe_disconnect(bus.upgrade_purchased, _on_upgrade_purchased)
	_safe_disconnect(bus.comfort_mode_toggled, _on_comfort_mode_toggled)
	if bus.has_signal(&"district_changed") and bus.is_connected(&"district_changed", _on_district_changed_dynamic):
		bus.disconnect(&"district_changed", _on_district_changed_dynamic)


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
	active_ep = gs.ep
	active_offensive_power = gs.active_offensive_power
	active_defensive_power = gs.active_defensive_power
	active_vision_mode = gs.active_vision_mode
	active_disguise_id = gs.active_disguise_id
	is_disguised = gs.is_disguised
	stealth_state = gs.stealth_state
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

	# --- TOP-LEFT: Borderless Slanted Prototype Vital Gauge + Compact Power/Disguise ---
	var top_left_box := VBoxContainer.new()
	top_left_box.name = "TopLeftCluster"
	top_left_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_left_box.position = Vector2(20.0, 16.0)
	top_left_box.custom_minimum_size = Vector2(288.0, 0.0)
	top_left_box.add_theme_constant_override(&"separation", 4)
	_root.add_child(top_left_box)

	var vitals_panel := PanelContainer.new()
	vitals_panel.name = "VitalsPanel"
	vitals_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vitals_panel.add_theme_stylebox_override(&"panel", _make_empty_style())
	top_left_box.add_child(vitals_panel)

	var vv := VBoxContainer.new()
	vv.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vv.add_theme_constant_override(&"separation", 2)
	vitals_panel.add_child(vv)

	# Bespoke custom-drawn Prototype emblem + slanted crimson health bar + segmented Critical Mass bar.
	_vitals_gauge = _VitalsGaugeCanvas.new()
	_vitals_gauge.name = "VitalsGaugeCanvas"
	_vitals_gauge.owner_hud = self
	_vitals_gauge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_vitals_gauge.custom_minimum_size = Vector2(284.0, 44.0)
	vv.add_child(_vitals_gauge)

	# Compact right-aligned numeric HP label perched cleanly above the health bar tail.
	_health_value_label = Label.new()
	_health_value_label.name = "HealthValueLabel"
	_health_value_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_health_value_label.position = Vector2(168.0, -1.0)
	_health_value_label.size = Vector2(98.0, 14.0)
	_health_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_health_value_label, 9, Color(0.92, 0.94, 0.97, 0.92), true)
	_vitals_gauge.add_child(_health_value_label)

	# Hidden contract-synced ProgressBars (visual rendering is 100% bespoke slanted vector art).
	_health_bar = _make_slim_bar(COLOR_CRIMSON_BRIGHT, 2.0)
	_health_bar.name = "HealthBar"
	_health_bar.visible = false
	_vitals_gauge.add_child(_health_bar)

	_crit_mass_bar = _make_slim_bar(COLOR_AMBER, 2.0)
	_crit_mass_bar.name = "CriticalMassBar"
	_crit_mass_bar.visible = false
	_vitals_gauge.add_child(_crit_mass_bar)

	# Compact borderless metadata strip directly under the slanted bars (power + EP + critical mass ready).
	var meta_row := HBoxContainer.new()
	meta_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meta_row.add_theme_constant_override(&"separation", 8)
	var meta_indent := MarginContainer.new()
	meta_indent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	meta_indent.add_theme_constant_override(&"margin_left", 40)
	meta_indent.add_theme_constant_override(&"margin_right", 22)
	meta_indent.add_child(meta_row)
	vv.add_child(meta_indent)

	_power_label = Label.new()
	_power_label.name = "ActivePowerLabel"
	_power_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style_label(_power_label, 10, Color(0.86, 0.89, 0.94, 0.92), true)
	meta_row.add_child(_power_label)

	_ep_label = Label.new()
	_ep_label.name = "EpLabel"
	_ep_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ep_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ep_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_ep_label, 10, COLOR_AMBER, true)
	meta_row.add_child(_ep_label)

	# Critical Mass ready/charging whisper line (hidden visually when 0% so peaceful HUD stays razor clean).
	var cm_indent := MarginContainer.new()
	cm_indent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	cm_indent.add_theme_constant_override(&"margin_left", 40)
	cm_indent.add_theme_constant_override(&"margin_right", 22)
	vv.add_child(cm_indent)

	_crit_mass_label = Label.new()
	_crit_mass_label.name = "CriticalMassLabel"
	_crit_mass_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_crit_mass_label.text = "CRITICAL MASS"
	_style_label(_crit_mass_label, 10, COLOR_SUBTEXT, true)
	_crit_mass_label.add_theme_constant_override(&"outline_size", 2)
	_crit_mass_label.add_theme_color_override(&"font_outline_color", Color(0.01, 0.012, 0.018, 0.92))
	_crit_mass_label.add_theme_constant_override(&"shadow_outline_size", 3)
	cm_indent.add_child(_crit_mass_label)

	# Disguise compact row (fades completely out when Alex is in true form; lights up crisply when disguised).
	var disg_indent := MarginContainer.new()
	disg_indent.mouse_filter = Control.MOUSE_FILTER_IGNORE
	disg_indent.add_theme_constant_override(&"margin_left", 40)
	disg_indent.add_theme_constant_override(&"margin_right", 22)
	vv.add_child(disg_indent)

	_disguise_row = HBoxContainer.new()
	_disguise_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_disguise_row.add_theme_constant_override(&"separation", 8)
	disg_indent.add_child(_disguise_row)

	_disguise_label = Label.new()
	_disguise_label.name = "DisguiseLabel"
	_disguise_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_style_label(_disguise_label, 10, COLOR_TEXT, true)
	_disguise_row.add_child(_disguise_label)

	_disguise_status_label = Label.new()
	_disguise_status_label.name = "DisguiseStatusLabel"
	_disguise_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_disguise_status_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_disguise_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_disguise_status_label, 9, COLOR_STEEL_BLUE, true)
	_disguise_row.add_child(_disguise_status_label)

	# Vehicle Telemetry Panel (visible ONLY while piloting Tank/APC/Apache — sleek smoked ribbon).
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

	# --- TOP-CENTER: Sleek Borderless Mission Objective, Side Event & Cinematic Toast ---
	var top_center := VBoxContainer.new()
	top_center.name = "TopCenterCluster"
	top_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	top_center.anchor_left = 0.5
	top_center.anchor_right = 0.5
	top_center.offset_left = -210.0
	top_center.offset_right = 210.0
	top_center.offset_top = 14.0
	top_center.add_theme_constant_override(&"separation", 6)
	_root.add_child(top_center)

	_mission_panel = PanelContainer.new()
	_mission_panel.name = "MissionPanel"
	_mission_panel.visible = false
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
	mv.add_child(m_hdr)

	_mission_title_label = Label.new()
	_mission_title_label.name = "MissionTitleLabel"
	_style_label(_mission_title_label, 10, Color(0.96, 0.72, 0.24, 1.0), true)
	_mission_title_label.add_theme_constant_override(&"outline_size", 2)
	_mission_title_label.add_theme_color_override(&"font_outline_color", Color(0.01, 0.014, 0.020, 0.90))
	_mission_title_label.add_theme_constant_override(&"shadow_outline_size", 3)
	m_hdr.add_child(_mission_title_label)

	_mission_dist_label = Label.new()
	_mission_dist_label.name = "MissionDistLabel"
	_mission_dist_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_mission_dist_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_mission_dist_label, 10, Color(0.92, 0.95, 0.98, 0.96), true)
	_mission_dist_label.add_theme_constant_override(&"outline_size", 2)
	_mission_dist_label.add_theme_color_override(&"font_outline_color", Color(0.01, 0.014, 0.020, 0.88))
	m_hdr.add_child(_mission_dist_label)

	_mission_obj_label = Label.new()
	_mission_obj_label.name = "MissionObjectiveLabel"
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
	_side_event_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_style_label(_side_event_label, 10, COLOR_AMBER, true)
	sm.add_child(_side_event_label)

	# Web of Intrigue / Mission Completion / Upgrade Toast Banner (borderless smoked strip).
	_toast_panel = PanelContainer.new()
	_toast_panel.name = "ToastBanner"
	_toast_panel.visible = false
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
	_toast_title_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_style_label(_toast_title_label, 10, COLOR_CRIMSON_BRIGHT, true)
	tv.add_child(_toast_title_label)

	_toast_body_label = Label.new()
	_toast_body_label.name = "ToastBodyLabel"
	_toast_body_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_style_label(_toast_body_label, 12, COLOR_TEXT, false)
	tv.add_child(_toast_body_label)

	# --- TOP-RIGHT: Dynamic Auto-Hiding AlertIndicatorUI ---
	alert_indicator = AlertIndicatorUI.new()
	alert_indicator.name = "AlertIndicatorUI"
	alert_indicator.anchor_left = 1.0
	alert_indicator.anchor_right = 1.0
	alert_indicator.offset_left = -294.0
	alert_indicator.offset_right = -18.0
	alert_indicator.offset_top = 16.0
	alert_indicator.offset_bottom = 104.0
	_root.add_child(alert_indicator)

	# --- BOTTOM-LEFT: Circular Smoked-Glass Radar + Borderless Minimalist District Label ---
	var bottom_left := VBoxContainer.new()
	bottom_left.name = "BottomLeftCluster"
	bottom_left.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_left.anchor_top = 1.0
	bottom_left.anchor_bottom = 1.0
	bottom_left.offset_left = 20.0
	bottom_left.offset_right = 186.0
	bottom_left.offset_top = -194.0
	bottom_left.offset_bottom = -12.0
	bottom_left.add_theme_constant_override(&"separation", 3)
	_root.add_child(bottom_left)

	var radar_center := CenterContainer.new()
	radar_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom_left.add_child(radar_center)

	minimap_radar = MinimapRadar.new()
	minimap_radar.name = "MinimapRadar"
	radar_center.add_child(minimap_radar)

	var dist_panel := PanelContainer.new()
	dist_panel.name = "DistrictBadge"
	dist_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dist_panel.add_theme_stylebox_override(&"panel", _make_empty_style())
	bottom_left.add_child(dist_panel)

	var dist_row := HBoxContainer.new()
	dist_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	dist_row.alignment = BoxContainer.ALIGNMENT_CENTER
	dist_row.add_theme_constant_override(&"separation", 6)
	dist_panel.add_child(dist_row)

	_district_dot = _DistrictDotGlyph.new()
	_district_dot.name = "DistrictDot"
	_district_dot.dot_color = COLOR_AMBER
	dist_row.add_child(_district_dot)

	_district_label = Label.new()
	_district_label.name = "DistrictLabel"
	_district_label.text = "YELLOW QUARANTINE"
	_style_label(_district_label, 10, Color(0.88, 0.91, 0.95, 0.90), true)
	dist_row.add_child(_district_label)

	# --- BOTTOM-CENTER: Contextual-Only Borderless Prompt (HIDDEN during normal exploration!) ---
	_prompt_panel = PanelContainer.new()
	_prompt_panel.name = "ActionPromptPanel"
	_prompt_panel.visible = false
	_prompt_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_prompt_panel.anchor_left = 0.5
	_prompt_panel.anchor_right = 0.5
	_prompt_panel.anchor_top = 1.0
	_prompt_panel.anchor_bottom = 1.0
	_prompt_panel.offset_left = -190.0
	_prompt_panel.offset_right = 190.0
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

	if critical_mass >= 0.99 and not comfort_mode and _vitals_gauge != null:
		_vitals_gauge.queue_redraw()

	if _toast_timer > 0.0:
		_toast_timer = maxf(_toast_timer - dt, 0.0)
		if _toast_panel != null:
			_toast_panel.modulate.a = clampf(_toast_timer / 0.45, 0.0, 1.0)
			if _toast_timer <= 0.0:
				_toast_panel.visible = false

	if _consume_flash_alpha > 0.0:
		_consume_flash_alpha = maxf(_consume_flash_alpha - dt * 1.8, 0.0)
		_consume_flash_overlay.color = Color(0.62, 0.06, 0.07, _consume_flash_alpha)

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
	_refresh_disguise()
	_refresh_power_and_ep()
	_refresh_prompt()


func _refresh_vitals() -> void:
	var hp_ratio: float = clampf(current_hp / maxf(max_hp, 1.0), 0.0, 1.0)
	_health_bar.value = hp_ratio
	_health_value_label.text = "%d / %d" % [int(round(current_hp)), int(round(max_hp))]
	if hp_ratio > _hp_lag_ratio:
		_hp_lag_ratio = hp_ratio

	var cm_ratio: float = clampf(critical_mass, 0.0, 1.0)
	_crit_mass_bar.value = cm_ratio
	if cm_ratio >= 0.99:
		_crit_mass_label.text = "DEVASTATOR READY [F]"
		_crit_mass_label.add_theme_color_override(&"font_color", Color(1.0, 0.46, 0.40, 1.0))
		_crit_mass_label.modulate.a = 1.0
		_crit_mass_label.visible = true
	elif cm_ratio > 0.02:
		_crit_mass_label.text = "CRITICAL MASS  %d%%" % int(round(cm_ratio * 100.0))
		_crit_mass_label.add_theme_color_override(&"font_color", Color(0.82, 0.92, 1.0, 0.94))
		_crit_mass_label.modulate.a = 1.0
		_crit_mass_label.visible = true
	else:
		_crit_mass_label.text = "CRITICAL MASS // 0%"
		_crit_mass_label.modulate.a = 0.0
		_crit_mass_label.visible = false

	# Low-health crimson edge tint (attenuated in Comfort Mode).
	var low_t: float = clampf((0.32 - hp_ratio) / 0.32, 0.0, 1.0)
	var max_alpha: float = 0.08 if comfort_mode else 0.22
	_vignette_overlay.color = Color(0.55, 0.04, 0.05, low_t * max_alpha)

	if _vitals_gauge != null:
		_vitals_gauge.queue_redraw()


func _refresh_disguise() -> void:
	var nice_id: String = String(active_disguise_id).replace("_", " ").to_upper()
	if not is_disguised or active_disguise_id == &"alex":
		_disguise_label.text = "ALEX MERCER"
		_disguise_status_label.text = ""
		_disguise_row.visible = false
	else:
		_disguise_row.visible = true
		_disguise_label.text = nice_id
		if stealth_state == &"compromised":
			_disguise_status_label.text = "COVER BLOWN"
			_disguise_status_label.add_theme_color_override(&"font_color", COLOR_CRIMSON_BRIGHT)
		elif stealth_state == &"suspicious":
			_disguise_status_label.text = "SUSPICIOUS"
			_disguise_status_label.add_theme_color_override(&"font_color", COLOR_AMBER)
		else:
			_disguise_status_label.text = "DISGUISED"
			_disguise_status_label.add_theme_color_override(&"font_color", COLOR_STEEL_BLUE)


func _refresh_power_and_ep() -> void:
	var off_name: String = String(active_offensive_power).to_upper()
	var def_name: String = String(active_defensive_power).to_upper()
	var vis_name: String = String(active_vision_mode).to_upper()
	var parts: Array[String] = [off_name]
	if active_defensive_power != &"none" and active_defensive_power != &"":
		parts.append(def_name)
	if active_vision_mode != &"normal" and active_vision_mode != &"":
		parts.append(vis_name)
	_power_label.text = " · ".join(parts)
	if active_vision_mode == &"infected":
		_power_label.add_theme_color_override(&"font_color", COLOR_VISION_INFECTED)
	elif active_vision_mode == &"thermal":
		_power_label.add_theme_color_override(&"font_color", COLOR_VISION_THERMAL)
	elif active_offensive_power == &"fists" and active_defensive_power == &"none":
		_power_label.add_theme_color_override(&"font_color", Color(0.76, 0.80, 0.86, 0.78))
	else:
		_power_label.add_theme_color_override(&"font_color", Color(0.95, 0.96, 0.98, 0.96))

	_ep_label.text = "%d EP" % active_ep
	_ep_label.visible = active_ep > 0
	if _vitals_gauge != null:
		_vitals_gauge.queue_redraw()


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
		_prompt_label.text = "[F] DEVASTATOR READY"
		_prompt_label.add_theme_color_override(&"font_color", Color(0.98, 0.42, 0.38, 0.98))
		_prompt_ribbon.accent_color = COLOR_CRIMSON_BRIGHT
		_prompt_ribbon.queue_redraw()
		_prompt_panel.visible = true
		return
	if locked_target != null and is_instance_valid(locked_target):
		_prompt_label.text = "[R] CONSUME   ·   [E] GRAB"
		_prompt_label.add_theme_color_override(&"font_color", COLOR_TEXT)
		_prompt_ribbon.accent_color = Color(0.82, 0.18, 0.18, 0.65)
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
	if active_vehicle_type == &"blackwatch_heli" or v_type_str.contains("HELI"):
		_vehicle_ammo_label.text = "M230 CHAINGUN · HYDRA · HELLFIRE"
	elif active_vehicle_type == &"blackwatch_tank" or v_type_str.contains("TANK"):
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


func _poll_proximity_targets() -> void:
	var prev_hijack: Node3D = _near_hijackable if (_near_hijackable != null and is_instance_valid(_near_hijackable)) else null
	var prev_consume: Node3D = _near_consumable if (_near_consumable != null and is_instance_valid(_near_consumable)) else null
	var prev_grab: Node3D = _near_grabbable if (_near_grabbable != null and is_instance_valid(_near_grabbable)) else null
	var had_stale: bool = (
		(_near_hijackable != null and prev_hijack == null)
		or (_near_consumable != null and prev_consume == null)
		or (_near_grabbable != null and prev_grab == null)
	)

	var next_hijack: Node3D = null
	var next_consume: Node3D = null
	var next_grab: Node3D = null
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

	var changed: bool = (
		had_stale
		or next_hijack != prev_hijack
		or next_consume != prev_consume
		or next_grab != prev_grab
	)
	_near_hijackable = next_hijack
	_near_consumable = next_consume
	_near_grabbable = next_grab
	if changed:
		_refresh_prompt()


func _on_player_health_changed(hp: float, p_max_hp: float, crit_mass: float) -> void:
	current_hp = hp
	max_hp = maxf(p_max_hp, 1.0)
	critical_mass = crit_mass
	_refresh_vitals()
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
	if slot == &"offensive":
		active_offensive_power = power_id
	elif slot == &"defensive":
		active_defensive_power = power_id
	_refresh_power_and_ep()


func _on_power_wheel_toggled(is_open: bool) -> void:
	_power_wheel_open = is_open
	_refresh_prompt()


func _on_vision_mode_changed(vision_id: StringName) -> void:
	active_vision_mode = vision_id
	_refresh_power_and_ep()


func _on_disguise_changed(disguise_id: StringName, disguised: bool) -> void:
	active_disguise_id = disguise_id
	is_disguised = disguised
	_refresh_disguise()


func _on_stealth_state_changed(state: StringName, _ratio: float) -> void:
	stealth_state = state
	_refresh_disguise()


func _on_alert_level_changed(level: int, _eta: float, _last_pos: Vector3) -> void:
	if minimap_radar != null:
		minimap_radar.set_alert_level(level)


func _on_ep_changed(current_ep: int, _delta_ep: int) -> void:
	active_ep = current_ep
	_refresh_power_and_ep()


func _on_vehicle_hijacked(_driver: Node, vehicle: Node3D, vehicle_type: StringName) -> void:
	active_vehicle = vehicle
	active_vehicle_type = vehicle_type
	_vehicle_panel.visible = true
	_vehicle_hp_bar.value = 1.0
	_update_vehicle_live()
	_refresh_prompt()


func _on_vehicle_exited(_driver: Node, _vehicle: Node3D) -> void:
	active_vehicle = null
	active_vehicle_type = &""
	_vehicle_panel.visible = false
	_refresh_prompt()


func _on_vehicle_destroyed(vehicle: Node3D, _world_pos: Vector3) -> void:
	if active_vehicle == vehicle:
		active_vehicle = null
		active_vehicle_type = &""
		_vehicle_panel.visible = false
		_refresh_prompt()


func _on_target_lock_changed(target: Node3D) -> void:
	locked_target = target
	_update_target_lock_bracket()
	_refresh_prompt()


func _on_zone_entered(_zone_id: StringName, zone_type: StringName, display_name: String) -> void:
	var name_upper: String = display_name.strip_edges().to_upper()
	var fallback_name: String = ""
	var dot_col: Color = COLOR_AMBER
	match zone_type:
		&"green_civilian":
			fallback_name = "GREEN MIDTOWN"
			dot_col = Color(0.36, 0.72, 0.48, 0.95)
		&"yellow_quarantine":
			fallback_name = "YELLOW QUARANTINE"
			dot_col = COLOR_AMBER
		&"red_infected":
			fallback_name = "RED INFECTED ZONE"
			dot_col = COLOR_CRIMSON_BRIGHT
		&"blackwatch_base":
			fallback_name = "BLACKWATCH BASE"
			dot_col = COLOR_STEEL_BLUE
		_:
			fallback_name = String(zone_type).replace("_", " ").to_upper()
	_district_label.text = fallback_name if name_upper.is_empty() else name_upper
	if _district_dot != null:
		_district_dot.dot_color = dot_col
		_district_dot.queue_redraw()
	if minimap_radar != null:
		minimap_radar.set_zone_type(zone_type)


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


func _on_web_node_unlocked(_node_id: StringName, memory_title: String) -> void:
	show_toast("WEB OF INTRIGUE // MEMORY ABSORBED", memory_title, 4.8, COLOR_CRIMSON_BRIGHT)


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
			# Smooth tapered bottom accent hairline.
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


## Crisp tiny diamond zone indicator placed left of the borderless district name.
class _DistrictDotGlyph extends Control:
	var dot_color: Color = Color(0.90, 0.66, 0.20, 1.0)

	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(8.0, 12.0)

	func _draw() -> void:
		var c := Vector2(size.x * 0.5, size.y * 0.5)
		var r: float = 3.2
		draw_colored_polygon(PackedVector2Array([
			c + Vector2(0.0, -r - 1.0), c + Vector2(r + 1.0, 0.0), c + Vector2(0.0, r + 1.0), c + Vector2(-r - 1.0, 0.0),
		]), Color(0.0, 0.0, 0.0, 0.75))
		draw_colored_polygon(PackedVector2Array([
			c + Vector2(0.0, -r), c + Vector2(r, 0.0), c + Vector2(0.0, r), c + Vector2(-r, 0.0),
		]), dot_color)


## Bespoke Prototype slanted top-left tactical vitals gauge:
## Chamfered power icon badge + beveled deep-crimson health bar + segmented Critical Mass bar.
class _VitalsGaugeCanvas extends Control:
	var owner_hud: GameplayHUD

	func _draw() -> void:
		if owner_hud == null:
			return

		var hp_ratio: float = clampf(owner_hud.current_hp / maxf(owner_hud.max_hp, 1.0), 0.0, 1.0)
		var lag_ratio: float = clampf(owner_hud._hp_lag_ratio, hp_ratio, 1.0)
		var cm_ratio: float = clampf(owner_hud.critical_mass, 0.0, 1.0)
		var has_bio: bool = owner_hud.active_offensive_power != &"fists"
		var has_def: bool = owner_hud.active_defensive_power != &"none" and owner_hud.active_defensive_power != &""

		# 0. Whisper-soft borderless drop scrim behind bars & compact metadata (zero box edges!).
		var has_extra_rows: bool = owner_hud.is_disguised or cm_ratio > 0.02
		var scrim_h: float = 82.0 if has_extra_rows else 56.0
		var s_zero := Color(0.010, 0.013, 0.020, 0.0)
		var s_soft := Color(0.010, 0.013, 0.020, 0.48 if has_extra_rows else 0.36)
		var s_mid := Color(0.010, 0.013, 0.020, 0.30 if has_extra_rows else 0.20)
		draw_polygon(
			PackedVector2Array([Vector2(-8.0, -4.0), Vector2(205.0, -4.0), Vector2(205.0, scrim_h * 0.68), Vector2(-8.0, scrim_h * 0.68)]),
			PackedColorArray([s_soft, s_mid, s_mid, s_soft])
		)
		draw_polygon(
			PackedVector2Array([Vector2(205.0, -4.0), Vector2(292.0, -4.0), Vector2(292.0, scrim_h * 0.68), Vector2(205.0, scrim_h * 0.68)]),
			PackedColorArray([s_mid, s_zero, s_zero, s_mid])
		)
		draw_polygon(
			PackedVector2Array([Vector2(-8.0, scrim_h * 0.68), Vector2(205.0, scrim_h * 0.68), Vector2(205.0, scrim_h + 18.0), Vector2(-8.0, scrim_h + 18.0)]),
			PackedColorArray([s_soft, s_mid, s_zero, s_zero])
		)
		draw_polygon(
			PackedVector2Array([Vector2(205.0, scrim_h * 0.68), Vector2(292.0, scrim_h * 0.68), Vector2(292.0, scrim_h + 18.0), Vector2(205.0, scrim_h + 18.0)]),
			PackedColorArray([s_mid, s_zero, s_zero, s_zero])
		)

		# 1. Left chamfered smoked-glass power emblem (34x34).
		var ec := Vector2(18.0, 23.0)
		var er: float = 16.0
		var cut: float = 5.5
		var badge_pts := PackedVector2Array([
			ec + Vector2(-er + cut, -er),
			ec + Vector2(er - cut, -er),
			ec + Vector2(er, -er + cut),
			ec + Vector2(er, er - cut),
			ec + Vector2(er - cut, er),
			ec + Vector2(-er + cut, er),
			ec + Vector2(-er, er - cut),
			ec + Vector2(-er, -er + cut),
		])
		var badge_shadow := PackedVector2Array()
		for bp: Vector2 in badge_pts:
			badge_shadow.append(bp + Vector2(0.0, 2.0))
		draw_colored_polygon(badge_shadow, Color(0.0, 0.0, 0.0, 0.42))
		draw_colored_polygon(badge_pts, Color(0.032, 0.038, 0.048, 0.78))

		var rim_poly: PackedVector2Array = badge_pts.duplicate()
		rim_poly.append(badge_pts[0])
		var rim_col := Color(0.84, 0.16, 0.16, 0.72) if has_bio else Color(0.66, 0.72, 0.80, 0.34)
		draw_polyline(rim_poly, rim_col, 1.3, true)
		# Crisp top-left bevel specular highlight.
		draw_line(badge_pts[7], badge_pts[0], Color(0.95, 0.97, 1.0, 0.32), 1.0, true)
		draw_line(badge_pts[0], badge_pts[1], Color(0.95, 0.97, 1.0, 0.24), 1.0, true)

		var glyph_col := Color(0.96, 0.97, 0.99, 0.96) if has_bio else Color(0.82, 0.86, 0.90, 0.90)
		var glyph_acc := Color(0.92, 0.22, 0.22, 0.95) if has_bio else Color(0.68, 0.74, 0.80, 0.78)
		_draw_mini_power_glyph(ec, owner_hud.active_offensive_power, 10.5, glyph_col, glyph_acc)

		# Small defensive power pip badge on lower-right corner of emblem when Armor/Shield active.
		if has_def:
			var def_c: Vector2 = ec + Vector2(12.5, 11.5)
			draw_circle(def_c, 5.4, Color(0.02, 0.025, 0.035, 0.92))
			var def_col := Color(0.42, 0.72, 0.96, 0.96) if owner_hud.active_defensive_power == &"shield" else Color(0.88, 0.20, 0.20, 0.96)
			draw_arc(def_c, 5.4, 0.0, TAU, 16, def_col, 1.2, true)
			var pip_d := PackedVector2Array([
				def_c + Vector2(0.0, -3.0), def_c + Vector2(2.8, 0.0), def_c + Vector2(0.0, 3.0), def_c + Vector2(-2.8, 0.0),
			])
			draw_colored_polygon(pip_d, def_col)

		# 2. Slanted Prototype Health Bar (beveled dark smoked trough + vibrant arterial crimson fill).
		var hx: float = 41.0
		var hy: float = 12.5
		var hw: float = 222.0
		var hh: float = 12.0
		var shear: float = 5.5

		var h_shadow: PackedVector2Array = _slanted_rect(hx + 1.0, hy + 2.0, hw, hh, shear)
		draw_colored_polygon(h_shadow, Color(0.0, 0.0, 0.0, 0.44))

		var h_bg: PackedVector2Array = _slanted_rect(hx, hy, hw, hh, shear)
		draw_colored_polygon(h_bg, Color(0.030, 0.036, 0.046, 0.74))

		# Trailing damage-drain ghost bar.
		if lag_ratio > hp_ratio + 0.004:
			var lag_w: float = hw * lag_ratio
			draw_colored_polygon(_slanted_rect(hx, hy, lag_w, hh, shear), Color(0.96, 0.76, 0.68, 0.68))

		# Vivid deep-crimson health fill with layered top-to-bottom depth & razor highlight.
		if hp_ratio > 0.002:
			var fill_w: float = hw * hp_ratio
			# Lower deep blood-crimson base.
			draw_colored_polygon(_slanted_rect(hx, hy, fill_w, hh, shear), Color(0.52, 0.055, 0.065, 0.96))
			# Upper luminous arterial crimson core.
			var mid_shear: float = shear * 0.56
			draw_colored_polygon(_slanted_rect(hx + (shear - mid_shear), hy, fill_w, hh * 0.56, mid_shear), Color(0.80, 0.11, 0.12, 0.98))
			# Top specular metallic sheen strip.
			var top_shear: float = shear * 0.18
			draw_colored_polygon(_slanted_rect(hx + (shear - top_shear), hy, fill_w, 2.2, top_shear), Color(1.0, 0.44, 0.42, 0.46))
			# Crisp leading edge glow slash when partially damaged.
			if hp_ratio < 0.995:
				var tip_top := Vector2(hx + fill_w + shear, hy)
				var tip_bot := Vector2(hx + fill_w, hy + hh)
				draw_line(tip_top, tip_bot, Color(1.0, 0.78, 0.76, 0.80), 1.4, true)

		# Subtle 25% / 50% / 75% tactical segment cut ticks inside health bar.
		for ti: int in range(1, 4):
			var tx: float = hx + hw * (float(ti) * 0.25)
			draw_line(Vector2(tx + shear, hy + 0.5), Vector2(tx, hy + hh - 0.5), Color(0.02, 0.025, 0.035, 0.52), 1.0, true)

		# Clean thin brushed-gunmetal bevel outline (zero chunky red dev border!).
		var h_rim: PackedVector2Array = h_bg.duplicate()
		h_rim.append(h_bg[0])
		draw_polyline(h_rim, Color(0.68, 0.74, 0.82, 0.30), 1.0, true)
		draw_line(h_bg[0], h_bg[1], Color(0.92, 0.95, 1.0, 0.32), 1.0, true)

		# 3. Slanted Critical Mass Overflow Bar (segmented into 10 crisp Prototype micro-cells).
		var cx: float = 39.0
		var cy: float = 29.0
		var cw: float = 196.0
		var ch: float = 5.8
		var c_shear: float = 2.6

		draw_colored_polygon(_slanted_rect(cx + 0.8, cy + 1.5, cw, ch, c_shear), Color(0.0, 0.0, 0.0, 0.40))
		var c_bg: PackedVector2Array = _slanted_rect(cx, cy, cw, ch, c_shear)
		draw_colored_polygon(c_bg, Color(0.028, 0.034, 0.044, 0.68))

		if cm_ratio > 0.002:
			var cm_w: float = cw * cm_ratio
			var is_ready: bool = cm_ratio >= 0.99
			var fill_col: Color
			var gleam_col: Color
			if is_ready:
				var pulse: float = 0.0 if owner_hud.comfort_mode else (0.5 + 0.5 * sin(owner_hud._pulse_time * 6.5))
				fill_col = Color(lerpf(0.84, 1.0, pulse * 0.45), lerpf(0.14, 0.42, pulse * 0.55), lerpf(0.15, 0.44, pulse * 0.55), 0.98)
				gleam_col = Color(1.0, 0.86, 0.86, 0.68)
				# Subtle ready glow halo around overflow bar.
				draw_colored_polygon(_slanted_rect(cx - 1.5, cy - 1.5, cw + 3.0, ch + 3.0, c_shear), Color(0.90, 0.16, 0.16, 0.18 + pulse * 0.14))
			else:
				# Iconic Prototype ice-blue-white Critical Mass charge fill.
				fill_col = Color(0.74, 0.88, 0.98, 0.94)
				gleam_col = Color(0.96, 0.99, 1.0, 0.66)
			draw_colored_polygon(_slanted_rect(cx, cy, cm_w, ch, c_shear), fill_col)
			draw_colored_polygon(_slanted_rect(cx + c_shear * 0.65, cy, cm_w, 1.8, c_shear * 0.35), gleam_col)

		# 10 crisp thin segment divider ticks across the Critical Mass bar.
		for seg_i: int in range(1, 10):
			var sx: float = cx + cw * (float(seg_i) * 0.1)
			draw_line(Vector2(sx + c_shear, cy), Vector2(sx, cy + ch), Color(0.02, 0.025, 0.035, 0.72), 1.1, true)

		var c_rim: PackedVector2Array = c_bg.duplicate()
		c_rim.append(c_bg[0])
		draw_polyline(c_rim, Color(0.64, 0.70, 0.78, 0.24), 0.9, true)

		# 4. Smooth tapered baseline underline fading to 0 alpha on the right.
		var base_col := Color(0.84, 0.16, 0.16, 0.46) if has_bio else Color(0.76, 0.82, 0.90, 0.28)
		draw_polygon(
			PackedVector2Array([Vector2(38.0, 39.0), Vector2(246.0, 39.0), Vector2(246.0, 40.0), Vector2(38.0, 40.0)]),
			PackedColorArray([base_col, Color(base_col.r, base_col.g, base_col.b, 0.0), Color(base_col.r, base_col.g, base_col.b, 0.0), base_col])
		)

	func _slanted_rect(x: float, y: float, w: float, h: float, shear: float) -> PackedVector2Array:
		return PackedVector2Array([
			Vector2(x + shear, y),
			Vector2(x + w + shear, y),
			Vector2(x + w, y + h),
			Vector2(x, y + h),
		])

	func _xform(c: Vector2, s: float, pts: Array[Vector2]) -> PackedVector2Array:
		var out := PackedVector2Array()
		for p: Vector2 in pts:
			out.append(c + p * s)
		return out

	func _draw_mini_power_glyph(c: Vector2, power_id: StringName, s: float, col: Color, accent: Color) -> void:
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
				draw_line(c + Vector2(-0.26, -0.72) * s, c + Vector2(-0.28, 0.06) * s, hcut, 1.2, true)
				draw_line(c + Vector2(0.22, -0.70) * s, c + Vector2(0.20, 0.06) * s, hcut, 1.2, true)
				draw_line(c + Vector2(-0.80, 0.06) * s, c + Vector2(0.36, 0.08) * s, hcut, 1.2, true)
			&"whipfist":
				var wp: PackedVector2Array = _xform(c, s, [
					Vector2(-0.84, 0.76), Vector2(-0.76, 0.36), Vector2(-0.42, 0.16),
					Vector2(-0.04, 0.28), Vector2(0.30, 0.16), Vector2(0.48, -0.26), Vector2(0.66, -0.58),
				])
				draw_polyline(wp, col, 2.0, true)
				draw_colored_polygon(_xform(c, s, [
					Vector2(0.38, -0.58), Vector2(0.94, -0.90), Vector2(0.74, -0.22), Vector2(0.56, -0.44),
				]), accent)
			&"musclemass":
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.78, 0.44), Vector2(-0.72, -0.10), Vector2(-0.34, -0.40), Vector2(0.10, -0.30),
					Vector2(0.26, 0.00), Vector2(0.42, -0.56), Vector2(0.78, -0.64), Vector2(0.82, -0.18),
					Vector2(0.50, 0.54), Vector2(-0.10, 0.62), Vector2(-0.56, 0.58),
				]), col)
				draw_polyline(_xform(c, s, [Vector2(-0.38, -0.56), Vector2(-0.12, -0.80), Vector2(0.14, -0.56)]), accent, 1.4, true)
			_:
				# Fists default silhouette with crisp knuckle articulation cuts.
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.68, -0.34), Vector2(-0.36, -0.58), Vector2(0.36, -0.58),
					Vector2(0.68, -0.34), Vector2(0.68, 0.22), Vector2(0.38, 0.50),
					Vector2(-0.38, 0.50), Vector2(-0.68, 0.20),
				]), col)
				draw_colored_polygon(_xform(c, s, [
					Vector2(-0.36, 0.58), Vector2(0.36, 0.58), Vector2(0.28, 0.84), Vector2(-0.28, 0.84),
				]), accent)
				var fcut := Color(0.03, 0.035, 0.045, 0.92)
				draw_line(c + Vector2(-0.26, -0.56) * s, c + Vector2(-0.24, -0.02) * s, fcut, 1.1, true)
				draw_line(c + Vector2(0.02, -0.56) * s, c + Vector2(0.02, -0.02) * s, fcut, 1.1, true)
				draw_line(c + Vector2(0.30, -0.54) * s, c + Vector2(0.28, -0.02) * s, fcut, 1.1, true)
				draw_polyline(_xform(c, s, [Vector2(-0.58, 0.08), Vector2(0.18, 0.06), Vector2(0.26, 0.36)]), fcut, 1.2, true)


class _TargetLockBracket extends Control:
	func _ready() -> void:
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		custom_minimum_size = Vector2(44.0, 44.0)
		size = Vector2(44.0, 44.0)

	func _draw() -> void:
		var shadow := Color(0.0, 0.0, 0.0, 0.65)
		var col := Color(0.90, 0.16, 0.16, 0.94)
		var s: float = 44.0
		var arm: float = 11.0
		var w: float = 1.8
		var corners: Array[Array] = [
			[Vector2(0.0, 0.0), Vector2(arm, 0.0), Vector2(0.0, arm)],
			[Vector2(s, 0.0), Vector2(s - arm, 0.0), Vector2(s, arm)],
			[Vector2(0.0, s), Vector2(arm, s), Vector2(0.0, s - arm)],
			[Vector2(s, s), Vector2(s - arm, s), Vector2(s, s - arm)],
		]
		for corner: Array in corners:
			var p: Vector2 = corner[0] as Vector2
			var px: Vector2 = corner[1] as Vector2
			var py: Vector2 = corner[2] as Vector2
			draw_line(p + Vector2(1.0, 1.0), px + Vector2(1.0, 1.0), shadow, w + 1.0, true)
			draw_line(p + Vector2(1.0, 1.0), py + Vector2(1.0, 1.0), shadow, w + 1.0, true)
			draw_line(p, px, col, w, true)
			draw_line(p, py, col, w, true)
		# Crisp center dot.
		draw_circle(Vector2(s * 0.5, s * 0.5), 2.0, shadow)
		draw_circle(Vector2(s * 0.5, s * 0.5), 1.3, Color(1.0, 0.82, 0.80, 0.90))
