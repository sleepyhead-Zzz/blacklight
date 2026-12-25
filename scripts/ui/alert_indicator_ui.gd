class_name AlertIndicatorUI
extends Control

## Top-right AAA Prototype minimalist dynamic threat/alert/evasion HUD (Alert Levels 0-5).
## Completely hidden when Alert == 0 and suspicion == 0 (clean peaceful exploration!),
## dynamically surfacing with razor-sharp slanted crimson/amber threat chevrons & slim
## suspicion/evasion bars ONLY when Suspicious, Alert, Hunted, Strike Team, Evading, or Lockdown.

const ALERT_TITLES: PackedStringArray = [
	"CLEAR",
	"SUSPICIOUS",
	"ALERT // PATROLS",
	"HUNTED // APC RESPONSE",
	"STRIKE TEAM",
	"BLACKWATCH LOCKDOWN",
]

var alert_level: int = 0
var stealth_state: StringName = &"clear"
var suspicion_ratio: float = 0.0
var strike_team_eta: float = 0.0
var evasion_progress: float = 0.0
var comfort_mode: bool = false

var _panel: Control
var _canvas: _AlertTacticalCanvas
var _status_label: Label
var _sub_label: Label
var _bar_caption_label: Label
var _suspicion_row: Control
var _evasion_row: Control
var _pulse_time: float = 0.0
var _visual_alpha: float = 0.0
var _font_bold: FontVariation = null
var _font_reg: FontVariation = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(276.0, 84.0)
	_init_fonts()
	_build_layout()
	_sync_from_game_state()
	_connect_events()
	_refresh_visuals(true)


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.alert_level_changed.is_connected(_on_alert_level_changed):
			GameEventBus.instance.alert_level_changed.disconnect(_on_alert_level_changed)
		if GameEventBus.instance.stealth_state_changed.is_connected(_on_stealth_state_changed):
			GameEventBus.instance.stealth_state_changed.disconnect(_on_stealth_state_changed)
		if GameEventBus.instance.strike_team_dispatched.is_connected(_on_strike_team_dispatched):
			GameEventBus.instance.strike_team_dispatched.disconnect(_on_strike_team_dispatched)
		if GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
			GameEventBus.instance.comfort_mode_toggled.disconnect(_on_comfort_mode_toggled)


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


func _connect_events() -> void:
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if not bus.alert_level_changed.is_connected(_on_alert_level_changed):
		bus.alert_level_changed.connect(_on_alert_level_changed)
	if not bus.stealth_state_changed.is_connected(_on_stealth_state_changed):
		bus.stealth_state_changed.connect(_on_stealth_state_changed)
	if not bus.strike_team_dispatched.is_connected(_on_strike_team_dispatched):
		bus.strike_team_dispatched.connect(_on_strike_team_dispatched)
	if not bus.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		bus.comfort_mode_toggled.connect(_on_comfort_mode_toggled)


func _sync_from_game_state() -> void:
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		return
	alert_level = clampi(gs.alert_level, 0, 5)
	stealth_state = gs.stealth_state
	suspicion_ratio = clampf(gs.suspicion_ratio, 0.0, 1.0)
	strike_team_eta = maxf(gs.strike_team_eta, 0.0)


func _build_layout() -> void:
	# Borderless container (preserves node name "AlertPanel" without boxy PanelContainer chrome).
	_panel = Control.new()
	_panel.name = "AlertPanel"
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_panel)

	_canvas = _AlertTacticalCanvas.new()
	_canvas.name = "AlertPips"
	_canvas.owner_ui = self
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_panel.add_child(_canvas)

	_status_label = Label.new()
	_status_label.name = "StatusLabel"
	_status_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_status_label.anchor_left = 0.0
	_status_label.anchor_right = 1.0
	_status_label.offset_left = 0.0
	_status_label.offset_right = -36.0
	_status_label.offset_top = 4.0
	_status_label.offset_bottom = 22.0
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_status_label, 12, Color(0.92, 0.94, 0.96, 0.96), true)
	_panel.add_child(_status_label)

	_sub_label = Label.new()
	_sub_label.name = "SubStatusLabel"
	_sub_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_sub_label.anchor_left = 0.0
	_sub_label.anchor_right = 1.0
	_sub_label.offset_left = 0.0
	_sub_label.offset_right = -36.0
	_sub_label.offset_top = 34.0
	_sub_label.offset_bottom = 48.0
	_sub_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_sub_label, 10, Color(0.84, 0.86, 0.90, 0.90), false)
	_panel.add_child(_sub_label)

	_bar_caption_label = Label.new()
	_bar_caption_label.name = "BarCaptionLabel"
	_bar_caption_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_bar_caption_label.anchor_left = 0.0
	_bar_caption_label.anchor_right = 1.0
	_bar_caption_label.offset_left = 0.0
	_bar_caption_label.offset_right = -36.0
	_bar_caption_label.offset_top = 56.0
	_bar_caption_label.offset_bottom = 70.0
	_bar_caption_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_bar_caption_label, 9, Color(0.88, 0.66, 0.22, 0.94), true)
	_panel.add_child(_bar_caption_label)

	# Compatibility markers preserved cleanly (zero visual bloat).
	_suspicion_row = Control.new()
	_suspicion_row.name = "SuspicionRow"
	_suspicion_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_suspicion_row.visible = false
	_panel.add_child(_suspicion_row)

	_evasion_row = Control.new()
	_evasion_row.name = "EvasionRow"
	_evasion_row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_evasion_row.visible = false
	_panel.add_child(_evasion_row)


func is_threat_active() -> bool:
	# Prototype 1 layout: Suspicion (level 1) is handled by the Minimap Shutter Eye.
	# Top-right AlertIndicatorUI only surfaces during full military Alert (level >= 2).
	return alert_level >= 2


func should_show_suspicion_bar() -> bool:
	return false


func should_show_evasion_bar() -> bool:
	return stealth_state == &"evading" and alert_level >= 2


func get_accent_color() -> Color:
	if stealth_state == &"evading" and alert_level > 0:
		return Color(0.38, 0.68, 0.92, 1.0)
	if alert_level == 1 or (alert_level == 0 and (stealth_state == &"suspicious" or suspicion_ratio > 0.01)):
		return Color(0.90, 0.66, 0.20, 1.0)
	if alert_level == 2:
		return Color(0.92, 0.42, 0.16, 1.0)
	if alert_level >= 3:
		return Color(0.86, 0.14, 0.15, 1.0)
	return Color(0.72, 0.76, 0.82, 0.85)


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	var active: bool = is_threat_active()
	var target_a: float = 1.0 if active else 0.0
	if not is_equal_approx(_visual_alpha, target_a):
		var speed: float = 8.0 if target_a > _visual_alpha else 3.2
		_visual_alpha = move_toward(_visual_alpha, target_a, dt * speed)
		_panel.modulate.a = _visual_alpha
		_panel.visible = _visual_alpha > 0.01

	if active and _panel.visible:
		if alert_level >= 2 and not comfort_mode:
			_pulse_time += dt
			_canvas.queue_redraw()


func set_alert_state(level: int, eta: float = 0.0) -> void:
	alert_level = clampi(level, 0, 5)
	strike_team_eta = maxf(eta, 0.0)
	_refresh_visuals(false)


func set_stealth_status(state: StringName, ratio: float) -> void:
	stealth_state = state
	var clamped: float = clampf(ratio, 0.0, 1.0)
	if state == &"evading":
		evasion_progress = clamped
	else:
		suspicion_ratio = clamped
		if state == &"clear":
			evasion_progress = 0.0
	_refresh_visuals(false)


func get_status_text() -> String:
	return _status_label.text if _status_label != null else ""


func _on_alert_level_changed(level: int, eta: float, _last_known_pos: Vector3) -> void:
	set_alert_state(level, eta)


func _on_stealth_state_changed(state: StringName, ratio: float) -> void:
	set_stealth_status(state, ratio)


func _on_strike_team_dispatched(level: int, _target_pos: Vector3) -> void:
	alert_level = maxi(alert_level, clampi(level, 0, 5))
	_refresh_visuals(false)


func _on_comfort_mode_toggled(enabled: bool) -> void:
	comfort_mode = enabled
	_refresh_visuals(false)


func _refresh_visuals(immediate_hide: bool) -> void:
	if _status_label == null:
		return
	var title: String = ALERT_TITLES[clampi(alert_level, 0, ALERT_TITLES.size() - 1)]
	if stealth_state == &"evading" and alert_level > 0:
		title = "EVADING // LVL %d" % alert_level
	elif alert_level == 0 and (stealth_state == &"suspicious" or suspicion_ratio > 0.01):
		title = "SUSPICIOUS"
	_status_label.text = title

	var accent: Color = get_accent_color()
	_status_label.add_theme_color_override(&"font_color", accent)

	var active: bool = is_threat_active()
	if active:
		# Snap immediately on threat activation so screenshots & alerts respond with zero lag.
		_visual_alpha = 1.0
		_panel.modulate.a = 1.0
		_panel.visible = true
	elif immediate_hide:
		_visual_alpha = 0.0
		_panel.modulate.a = 0.0
		_panel.visible = false

	# Sub-status line: only show meaningful active telemetry (never "NO ACTIVE PURSUIT"!).
	if strike_team_eta > 0.05 and alert_level >= 3:
		_sub_label.text = "STRIKE TEAM ETA  %.1fs" % strike_team_eta
		_sub_label.add_theme_color_override(&"font_color", Color(0.95, 0.80, 0.78, 0.94))
		_sub_label.visible = true
	elif stealth_state == &"evading" and alert_level > 0:
		_sub_label.text = "BREAK LINE OF SIGHT"
		_sub_label.add_theme_color_override(&"font_color", Color(0.74, 0.86, 0.96, 0.90))
		_sub_label.visible = true
	elif stealth_state == &"compromised" and alert_level > 0 and alert_level < 3:
		_sub_label.text = "COVER COMPROMISED"
		_sub_label.add_theme_color_override(&"font_color", Color(0.95, 0.68, 0.42, 0.92))
		_sub_label.visible = true
	else:
		_sub_label.text = ""
		_sub_label.visible = false

	var show_susp: bool = should_show_suspicion_bar()
	var show_evade: bool = should_show_evasion_bar()
	_suspicion_row.visible = show_susp
	_evasion_row.visible = show_evade

	if show_evade:
		_bar_caption_label.text = "EVADING  %d%%" % int(round(evasion_progress * 100.0))
		_bar_caption_label.add_theme_color_override(&"font_color", Color(0.56, 0.80, 0.98, 0.95))
		_bar_caption_label.visible = true
	elif show_susp:
		_bar_caption_label.text = "SUSPICION  %d%%" % int(round(suspicion_ratio * 100.0))
		_bar_caption_label.add_theme_color_override(&"font_color", Color(0.94, 0.72, 0.24, 0.95))
		_bar_caption_label.visible = true
	else:
		_bar_caption_label.text = ""
		_bar_caption_label.visible = false

	var bar_y: float = 50.0 if _sub_label.visible else 36.0
	_bar_caption_label.offset_top = bar_y + 6.0
	_bar_caption_label.offset_bottom = bar_y + 20.0

	if _canvas != null:
		_canvas.queue_redraw()


class _AlertTacticalCanvas extends Control:
	var owner_ui: AlertIndicatorUI

	func _draw() -> void:
		if owner_ui == null or not owner_ui.is_threat_active():
			return
		var w: float = size.x
		if w <= 20.0:
			return

		var accent: Color = owner_ui.get_accent_color()
		var show_bar: bool = owner_ui.should_show_evasion_bar() or owner_ui.should_show_suspicion_bar()
		var has_sub: bool = owner_ui._sub_label != null and owner_ui._sub_label.visible
		var bar_y: float = 50.0 if has_sub else 36.0
		var ribbon_h: float = (bar_y + 22.0) if show_bar else (52.0 if has_sub else 36.0)

		# 1. Silky vertex-interpolated smoked ribbon fading smoothly to 0 alpha on the left (zero banding!).
		var ribbon_left: float = w - 260.0
		var ribbon_mid: float = w - 110.0
		var col_zero := Color(0.018, 0.022, 0.030, 0.0)
		var col_mid := Color(0.018, 0.022, 0.030, 0.44)
		var col_right := Color(0.018, 0.022, 0.030, 0.68)
		var r_shear: float = clampf(ribbon_h * 0.11, 3.5, 7.5)
		draw_polygon(
			PackedVector2Array([
				Vector2(ribbon_left + r_shear, 2.0),
				Vector2(ribbon_mid + r_shear, 2.0),
				Vector2(ribbon_mid, ribbon_h),
				Vector2(ribbon_left, ribbon_h),
			]),
			PackedColorArray([col_zero, col_mid, col_mid, col_zero])
		)
		draw_polygon(
			PackedVector2Array([
				Vector2(ribbon_mid + r_shear, 2.0),
				Vector2(w - 3.0, 2.0),
				Vector2(w - 3.0 - r_shear, ribbon_h),
				Vector2(ribbon_mid, ribbon_h),
			]),
			PackedColorArray([col_mid, col_right, col_right, col_mid])
		)

		# Tapered bottom accent hairline fading cleanly from transparent left to luminous right.
		draw_polygon(
			PackedVector2Array([
				Vector2(w - 220.0, ribbon_h - 1.2),
				Vector2(w - 3.0 - r_shear, ribbon_h - 1.2),
				Vector2(w - 3.0 - r_shear, ribbon_h),
				Vector2(w - 220.0, ribbon_h),
			]),
			PackedColorArray([
				Color(accent.r, accent.g, accent.b, 0.0),
				Color(accent.r, accent.g, accent.b, 0.56),
				Color(accent.r, accent.g, accent.b, 0.56),
				Color(accent.r, accent.g, accent.b, 0.0),
			])
		)

		# 2. Right-edge angled threat chevron emblem + vertical slash accent.
		var pulse: float = 0.0
		if owner_ui.alert_level >= 3 and not owner_ui.comfort_mode:
			pulse = 0.5 + 0.5 * sin(owner_ui._pulse_time * 6.0)
		var slash_col := Color(
			lerpf(accent.r, 1.0, pulse * 0.25),
			lerpf(accent.g, 0.45, pulse * 0.20),
			lerpf(accent.b, 0.45, pulse * 0.20),
			0.95
		)
		var slash := PackedVector2Array([
			Vector2(w - 3.0, 2.0),
			Vector2(w, 2.0),
			Vector2(w - r_shear, ribbon_h),
			Vector2(w - r_shear - 3.0, ribbon_h),
		])
		draw_colored_polygon(slash, slash_col)

		# Threat chevron glyph anchored at right of title/pips.
		var icon_c := Vector2(w - 19.0, 19.0)
		_draw_threat_emblem(icon_c, accent, pulse)

		# 3. 5 Slanted Prototype alert chevron bars (right-aligned under StatusLabel).
		var pip_count: int = 5
		var pip_w: float = 28.0
		var pip_h: float = 5.5
		var pip_gap: float = 5.0
		var shear: float = 3.5
		var total_w: float = float(pip_count) * pip_w + float(pip_count - 1) * pip_gap
		var start_x: float = w - 36.0 - total_w
		var pip_y: float = 25.0

		for i: int in range(pip_count):
			var px: float = start_x + float(i) * (pip_w + pip_gap)
			var pts := PackedVector2Array([
				Vector2(px + shear, pip_y),
				Vector2(px + pip_w + shear, pip_y),
				Vector2(px + pip_w, pip_y + pip_h),
				Vector2(px, pip_y + pip_h),
			])
			if i < owner_ui.alert_level:
				var p_col: Color
				if owner_ui.stealth_state == &"evading":
					p_col = Color(0.36, 0.66, 0.90, 0.94)
				elif i == 0:
					p_col = Color(0.90, 0.66, 0.20, 0.96)
				elif i == 1:
					p_col = Color(0.92, 0.42, 0.16, 0.96)
				else:
					p_col = Color(lerpf(0.82, 0.96, pulse * 0.45), 0.13, 0.14, 0.98)
				draw_colored_polygon(pts, p_col)
				draw_line(pts[0], pts[1], Color(1.0, 0.88, 0.84, 0.45), 1.0, true)
			else:
				draw_colored_polygon(pts, Color(0.08, 0.10, 0.13, 0.56))
				draw_line(pts[0], pts[1], Color(0.55, 0.60, 0.68, 0.20), 0.8, true)

		# 4. Slim slanted Suspicion or Evasion bar dynamically tucked under pips/subtext.
		if show_bar:
			var is_evade: bool = owner_ui.should_show_evasion_bar()
			var ratio: float = owner_ui.evasion_progress if is_evade else owner_ui.suspicion_ratio
			var bar_col: Color = Color(0.38, 0.70, 0.96, 0.96) if is_evade else Color(0.92, 0.68, 0.20, 0.96)
			var bar_w: float = total_w
			var bar_x: float = start_x
			var bar_h: float = 4.0
			var b_shear: float = 2.5
			var bg_poly := PackedVector2Array([
				Vector2(bar_x + b_shear, bar_y),
				Vector2(bar_x + bar_w + b_shear, bar_y),
				Vector2(bar_x + bar_w, bar_y + bar_h),
				Vector2(bar_x, bar_y + bar_h),
			])
			draw_colored_polygon(bg_poly, Color(0.03, 0.04, 0.05, 0.72))

			var fill_w: float = bar_w * clampf(ratio, 0.0, 1.0)
			if fill_w > 1.0:
				var fx0: float = bar_x + (bar_w - fill_w)
				var fill_poly := PackedVector2Array([
					Vector2(fx0 + b_shear, bar_y),
					Vector2(bar_x + bar_w + b_shear, bar_y),
					Vector2(bar_x + bar_w, bar_y + bar_h),
					Vector2(fx0, bar_y + bar_h),
				])
				draw_colored_polygon(fill_poly, bar_col)
				draw_line(fill_poly[0], fill_poly[1], Color(1.0, 0.96, 0.90, 0.50), 0.9, true)

	func _draw_threat_emblem(c: Vector2, col: Color, pulse: float) -> void:
		var r: float = 9.5
		var diamond := PackedVector2Array([
			c + Vector2(0.0, -r),
			c + Vector2(r, 0.0),
			c + Vector2(0.0, r),
			c + Vector2(-r, 0.0),
		])
		draw_colored_polygon(diamond, Color(0.03, 0.035, 0.045, 0.82))
		var ring: PackedVector2Array = diamond.duplicate()
		ring.append(diamond[0])
		draw_polyline(ring, Color(col.r, col.g, col.b, 0.85 + pulse * 0.15), 1.4, true)
		if owner_ui.stealth_state == &"evading":
			# Dual stealth chevrons pointing left (breaking contact).
			draw_polyline(PackedVector2Array([c + Vector2(2.5, -4.0), c + Vector2(-1.5, 0.0), c + Vector2(2.5, 4.0)]), col, 1.6, true)
			draw_polyline(PackedVector2Array([c + Vector2(-1.0, -3.2), c + Vector2(-4.2, 0.0), c + Vector2(-1.0, 3.2)]), Color(col.r, col.g, col.b, 0.6), 1.3, true)
		else:
			# Razor Prototype alert exclamation / nested threat chevron.
			var chev := PackedVector2Array([
				c + Vector2(0.0, -4.6),
				c + Vector2(3.6, 1.6),
				c + Vector2(0.0, -0.4),
				c + Vector2(-3.6, 1.6),
			])
			draw_colored_polygon(chev, col)
			draw_circle(c + Vector2(0.0, 3.8), 1.4, col)
