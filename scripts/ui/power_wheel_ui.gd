class_name PowerWheelUI
extends CanvasLayer

## AAA Prototype-style 8-segment biomechanical dark-metallic radial Power Wheel with slow-motion.
## Features radial vignette backdrop, layered metallic bevel wedges, bespoke polygon weapon
## silhouette glyphs for all 8 powers, subtle crimson active highlight, and safe time_scale restore.

signal power_selected(slot: StringName, power_id: StringName)
signal wheel_opened()
signal wheel_closed()

@export var slow_mo_time_scale: float = 0.2
@export var outer_radius: float = 200.0
@export var inner_radius: float = 68.0

const SEGMENTS: Array[Dictionary] = [
	{"id": &"fists", "slot": &"offensive", "label": "FISTS", "desc": "Unarmed CQC & Parkour"},
	{"id": &"claws", "slot": &"offensive", "label": "CLAWS", "desc": "High-Speed Shredding Slashes"},
	{"id": &"blade", "slot": &"offensive", "label": "BLADE", "desc": "Armor-Piercing Heavy Cleave"},
	{"id": &"hammerfist", "slot": &"offensive", "label": "HAMMERFIST", "desc": "Seismic Vehicle Crusher"},
	{"id": &"whipfist", "slot": &"offensive", "label": "WHIPFIST", "desc": "Long-Range Tendril Lash"},
	{"id": &"musclemass", "slot": &"offensive", "label": "MUSCLEMASS", "desc": "Amplified Throw & Strikes"},
	{"id": &"shield", "slot": &"defensive", "label": "SHIELD", "desc": "Frontal Ballistic Deflector"},
	{"id": &"armor", "slot": &"defensive", "label": "ARMOR", "desc": "Full Chitin Carapace Plating"},
]

var is_open: bool = false
var hovered_index: int = -1

var _canvas: _PowerWheelCanvas
var _backdrop: ColorRect
var _saved_time_scale: float = 1.0
var _previous_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_CAPTURED
var _modified_time_scale: bool = false


func _ready() -> void:
	layer = 15
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_build_ui()
	if not tree_exiting.is_connected(_restore_time_scale):
		tree_exiting.connect(_restore_time_scale)


func _exit_tree() -> void:
	_restore_time_scale()


func _build_ui() -> void:
	var root := Control.new()
	root.name = "PowerWheelRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	_backdrop = ColorRect.new()
	_backdrop.name = "DimBackdrop"
	_backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_backdrop.color = Color(0.015, 0.018, 0.025, 0.34)
	_backdrop.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(_backdrop)

	_canvas = _PowerWheelCanvas.new()
	_canvas.name = "WheelCanvas"
	_canvas.owner_wheel = self
	_canvas.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_PASS
	root.add_child(_canvas)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"power_wheel") and not event.is_echo():
		if not is_open:
			open_wheel()
			get_viewport().set_input_as_handled()
		return

	if not is_open:
		return

	if event.is_action_released(&"power_wheel"):
		confirm_hovered_selection()
		close_wheel()
		get_viewport().set_input_as_handled()
		return

	if event is InputEventKey:
		var key_ev: InputEventKey = event as InputEventKey
		if key_ev.pressed and not key_ev.echo and key_ev.keycode == KEY_ESCAPE:
			close_wheel()
			get_viewport().set_input_as_handled()
			return

	if event is InputEventMouseMotion:
		var motion: InputEventMouseMotion = event as InputEventMouseMotion
		_update_hover_from_screen_pos(motion.position)
	elif event is InputEventMouseButton:
		var mb: InputEventMouseButton = event as InputEventMouseButton
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
			_update_hover_from_screen_pos(mb.position)
			confirm_hovered_selection()
			close_wheel()
			get_viewport().set_input_as_handled()


func _process(_delta: float) -> void:
	if not is_open:
		return
	var dir: Vector2 = Input.get_vector(&"move_left", &"move_right", &"move_forward", &"move_backward")
	if dir.length_squared() > 0.16:
		set_hover_vector(dir)
	if _canvas != null:
		_canvas.queue_redraw()


func open_wheel() -> void:
	if is_open:
		return
	is_open = true
	visible = true
	_saved_time_scale = Engine.time_scale
	Engine.time_scale = clampf(slow_mo_time_scale, 0.05, 1.0)
	_modified_time_scale = true
	hovered_index = _find_active_offensive_index()
	if DisplayServer.get_name() != "headless":
		_previous_mouse_mode = Input.get_mouse_mode()
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if _canvas != null:
		_canvas.queue_redraw()
	if GameEventBus.instance != null:
		GameEventBus.instance.power_wheel_toggled.emit(true)
	wheel_opened.emit()


func close_wheel() -> void:
	if not is_open:
		_restore_time_scale()
		return
	is_open = false
	visible = false
	_restore_time_scale()
	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(_previous_mouse_mode)
	if GameEventBus.instance != null:
		GameEventBus.instance.power_wheel_toggled.emit(false)
	wheel_closed.emit()


func _restore_time_scale() -> void:
	if _modified_time_scale:
		Engine.time_scale = _saved_time_scale if _saved_time_scale > 0.05 else 1.0
		_modified_time_scale = false


func is_segment_unlocked(index: int) -> bool:
	if index < 0 or index >= SEGMENTS.size():
		return false
	var seg: Dictionary = SEGMENTS[index]
	var pid: StringName = seg["id"] as StringName
	if BlacklightGameState.instance == null:
		return pid == &"fists" or pid == &"claws"
	return BlacklightGameState.instance.is_power_unlocked(pid)


func is_segment_active(index: int) -> bool:
	if index < 0 or index >= SEGMENTS.size() or BlacklightGameState.instance == null:
		return false
	var seg: Dictionary = SEGMENTS[index]
	var pid: StringName = seg["id"] as StringName
	var slot: StringName = seg["slot"] as StringName
	if slot == &"offensive":
		return BlacklightGameState.instance.active_offensive_power == pid
	return BlacklightGameState.instance.active_defensive_power == pid


func set_hover_vector(dir: Vector2) -> void:
	if dir.length_squared() < 0.01:
		return
	# Angle 0 at top (-Y), advancing clockwise across 8 wedges.
	var ang: float = atan2(dir.x, -dir.y)
	if ang < 0.0:
		ang += TAU
	var step: float = TAU / float(SEGMENTS.size())
	var idx: int = int(floor(fmod(ang + step * 0.5, TAU) / step)) % SEGMENTS.size()
	if idx != hovered_index:
		hovered_index = idx
		if GameEventBus.instance != null:
			GameEventBus.instance.sfx_requested.emit(&"ui_wheel_tick", Vector3.ZERO, 0.55)
		if _canvas != null:
			_canvas.queue_redraw()


func _update_hover_from_screen_pos(screen_pos: Vector2) -> void:
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var center: Vector2 = vp.get_visible_rect().size * 0.5
	var rel: Vector2 = screen_pos - center
	if rel.length() < inner_radius * 0.65:
		return
	set_hover_vector(rel.normalized())


func confirm_hovered_selection() -> bool:
	return select_segment(hovered_index)


func select_segment(index: int) -> bool:
	if index < 0 or index >= SEGMENTS.size():
		return false
	if not is_segment_unlocked(index):
		return false
	var seg: Dictionary = SEGMENTS[index]
	var slot: StringName = seg["slot"] as StringName
	var target_id: StringName = seg["id"] as StringName
	var gs: BlacklightGameState = BlacklightGameState.instance
	# Toggle off defensive power if player re-selects the currently active one.
	if slot == &"defensive" and gs != null and gs.active_defensive_power == target_id:
		target_id = &"none"
	if gs != null:
		if not gs.set_active_power(slot, target_id):
			return false
	elif GameEventBus.instance != null:
		GameEventBus.instance.power_changed.emit(slot, target_id)

	var bus: GameEventBus = GameEventBus.instance
	if bus != null:
		if bus.has_signal(&"power_switch_requested"):
			bus.emit_signal(&"power_switch_requested", slot, target_id)
		bus.sfx_requested.emit(&"morph_shift", Vector3.ZERO, 0.85)

	power_selected.emit(slot, target_id)
	if _canvas != null:
		_canvas.queue_redraw()
	return true


func _find_active_offensive_index() -> int:
	if BlacklightGameState.instance == null:
		return 0
	var active_id: StringName = BlacklightGameState.instance.active_offensive_power
	for i: int in range(SEGMENTS.size()):
		if (SEGMENTS[i]["id"] as StringName) == active_id:
			return i
	return 0


class _PowerWheelCanvas extends Control:
	var owner_wheel: PowerWheelUI
	var _font_bold: FontVariation = null
	var _font_reg: FontVariation = null
	var _vignette_tex: GradientTexture2D = null

	func _ready() -> void:
		if ThemeDB.fallback_font != null:
			_font_bold = FontVariation.new()
			_font_bold.base_font = ThemeDB.fallback_font
			_font_bold.variation_embolden = 0.30
			_font_bold.spacing_glyph = 1

			_font_reg = FontVariation.new()
			_font_reg.base_font = ThemeDB.fallback_font
			_font_reg.variation_embolden = 0.08
			_font_reg.spacing_glyph = 1

		# Smooth 32-bit radial vignette texture (zero banding/onion rings!).
		# Note GODOT_PITFALLS.md: set_color(0/1) BEFORE add_point!
		var grad := Gradient.new()
		grad.set_color(0, Color(0.008, 0.010, 0.016, 0.62))
		grad.set_color(1, Color(0.008, 0.010, 0.016, 0.0))
		grad.add_point(0.58, Color(0.008, 0.010, 0.016, 0.40))
		grad.add_point(0.82, Color(0.008, 0.010, 0.016, 0.14))
		_vignette_tex = GradientTexture2D.new()
		_vignette_tex.width = 256
		_vignette_tex.height = 256
		_vignette_tex.fill = GradientTexture2D.FILL_RADIAL
		_vignette_tex.fill_from = Vector2(0.5, 0.5)
		_vignette_tex.fill_to = Vector2(1.0, 0.5)
		_vignette_tex.gradient = grad

	func _draw() -> void:
		if owner_wheel == null:
			return
		var center: Vector2 = size * 0.5
		var r_out: float = owner_wheel.outer_radius
		var r_in: float = owner_wheel.inner_radius
		var count: int = PowerWheelUI.SEGMENTS.size()
		var step: float = TAU / float(count)
		var gap: float = 0.026
		var f_bold: Font = _font_bold if _font_bold != null else ThemeDB.fallback_font
		var f_reg: Font = _font_reg if _font_reg != null else ThemeDB.fallback_font

		# 1. Silky-smooth radial dark vignette spotlight centered behind wheel (zero concentric rings).
		if _vignette_tex != null:
			var vr: float = r_out * 1.85
			draw_texture_rect(_vignette_tex, Rect2(center - Vector2(vr, vr), Vector2(vr * 2.0, vr * 2.0)), false)

		# 2. Outer biomechanical telemetry frame: thin dark metallic rim + micro degree ticks.
		draw_arc(center, r_out + 18.0, 0.0, TAU, 72, Color(0.54, 0.60, 0.68, 0.14), 1.0, true)
		draw_arc(center, r_out + 7.5, 0.0, TAU, 72, Color(0.02, 0.024, 0.032, 0.72), 2.4, true)
		draw_arc(center, r_out + 6.5, 0.0, TAU, 72, Color(0.58, 0.64, 0.72, 0.24), 1.0, true)

		for ti: int in range(24):
			var tang: float = -PI * 0.5 + float(ti) * (TAU / 24.0)
			var is_sector: bool = ((ti + 1) % 3 == 0)
			var d_v := Vector2(cos(tang), sin(tang))
			var t_len: float = 6.5 if is_sector else 3.2
			var t_col := Color(0.76, 0.16, 0.16, 0.42) if is_sector else Color(0.68, 0.74, 0.82, 0.20)
			draw_line(center + d_v * (r_out + 11.5), center + d_v * (r_out + 11.5 + t_len), t_col, 1.1, true)

		# 3. Render 8 beveled dark-metallic radial wedges + bespoke vector weapon silhouettes.
		for i: int in range(count):
			var seg: Dictionary = PowerWheelUI.SEGMENTS[i]
			var pid: StringName = seg["id"] as StringName
			var slot: StringName = seg["slot"] as StringName
			var a_mid: float = -PI * 0.5 + float(i) * step
			var a0: float = a_mid - step * 0.5 + gap
			var a1: float = a_mid + step * 0.5 - gap
			var unlocked: bool = owner_wheel.is_segment_unlocked(i)
			var active: bool = owner_wheel.is_segment_active(i)
			var hovered: bool = (i == owner_wheel.hovered_index)

			var r_draw: float = r_out + (9.0 if hovered else 0.0)
			var r_mid: float = lerpf(r_in, r_draw, 0.52)

			# Drop shadow beneath each wedge.
			_draw_wedge_band(center + Vector2(0.0, 2.5), r_in, r_draw, a0, a1, Color(0.0, 0.0, 0.0, 0.42))

			# Metallic two-band radial shading (darker smoked inner core -> metallic outer lip).
			var col_inner := Color(0.045, 0.052, 0.064, 0.88)
			var col_outer := Color(0.095, 0.108, 0.126, 0.90)
			var border_col := Color(0.46, 0.52, 0.60, 0.42)
			var specular_col := Color(0.76, 0.82, 0.88, 0.22)
			var glyph_col := Color(0.86, 0.90, 0.94, 0.94)
			var glyph_accent := Color(0.78, 0.16, 0.16, 0.88) if slot == &"offensive" else Color(0.42, 0.68, 0.92, 0.88)

			if not unlocked:
				col_inner = Color(0.028, 0.032, 0.040, 0.72)
				col_outer = Color(0.048, 0.054, 0.064, 0.74)
				border_col = Color(0.24, 0.27, 0.32, 0.30)
				specular_col = Color(0.42, 0.46, 0.52, 0.10)
				glyph_col = Color(0.36, 0.39, 0.44, 0.58)
				glyph_accent = Color(0.40, 0.42, 0.46, 0.40)
			elif hovered:
				# Subtle crimson outer bloom behind hovered sector.
				_draw_wedge_band(center, r_in - 1.0, r_draw + 4.0, a0 - 0.008, a1 + 0.008, Color(0.72, 0.08, 0.09, 0.22))
				col_inner = Color(0.24, 0.040, 0.048, 0.94)
				col_outer = Color(0.46, 0.070, 0.078, 0.96)
				border_col = Color(0.92, 0.18, 0.18, 0.96)
				specular_col = Color(1.0, 0.68, 0.66, 0.46)
				glyph_col = Color(0.98, 0.98, 0.99, 1.0)
				glyph_accent = Color(1.0, 0.42, 0.38, 0.96)
			elif active:
				col_inner = Color(0.11, 0.042, 0.048, 0.90)
				col_outer = Color(0.18, 0.062, 0.068, 0.92)
				border_col = Color(0.76, 0.15, 0.16, 0.78)
				specular_col = Color(0.92, 0.44, 0.44, 0.34)
				glyph_col = Color(0.96, 0.96, 0.98, 0.98)

			_draw_wedge_band(center, r_in, r_mid, a0, a1, col_inner)
			_draw_wedge_band(center, r_mid, r_draw, a0, a1, col_outer)
			_draw_wedge_outline(center, r_in, r_draw, a0, a1, border_col, 1.6 if hovered else 1.2)
			# Crisp inner & outer bevel highlight hairlines.
			draw_arc(center, r_draw - 2.2, a0 + 0.02, a1 - 0.02, 12, specular_col, 1.1, true)
			draw_arc(center, r_in + 2.2, a0 + 0.02, a1 - 0.02, 10, Color(specular_col.r, specular_col.g, specular_col.b, specular_col.a * 0.6), 0.9, true)

			# Subtle active equipped outer rim bar + pip (no boxy "ACTIVE" text clutter).
			if active and unlocked:
				var eq_col := Color(0.96, 0.24, 0.22, 0.98) if slot == &"offensive" else Color(0.42, 0.72, 0.96, 0.98)
				draw_arc(center, r_draw + 1.4, a0 + 0.05, a1 - 0.05, 12, eq_col, 2.8, true)

			# Bespoke vector weapon silhouette glyph positioned cleanly in each sector.
			var dir_mid := Vector2(cos(a_mid), sin(a_mid))
			var sector_center: Vector2 = center + dir_mid * lerpf(r_in, r_draw, 0.50)
			var glyph_pos: Vector2 = sector_center + Vector2(0.0, -9.0)
			var glyph_scale: float = 21.5 if hovered else 18.5
			_draw_power_glyph(glyph_pos, pid, glyph_scale, glyph_col, glyph_accent)

			# Clean micro-label directly underneath the weapon silhouette.
			var label_txt: String = str(seg["label"])
			var txt_col: Color = Color(0.96, 0.97, 0.99, 0.98) if hovered else (Color(0.84, 0.88, 0.92, 0.92) if unlocked else Color(0.46, 0.49, 0.54, 0.68))
			if f_bold != null:
				var text_sz: Vector2 = f_bold.get_string_size(label_txt, HORIZONTAL_ALIGNMENT_CENTER, -1, 10)
				var text_origin := Vector2(sector_center.x - text_sz.x * 0.5, sector_center.y + 24.0)
				draw_string(f_bold, text_origin + Vector2(1.0, 1.0), label_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(0.0, 0.0, 0.0, 0.85))
				draw_string(f_bold, text_origin, label_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, txt_col)

			# Tiny vector padlock glyph for locked powers.
			if not unlocked:
				_draw_padlock(sector_center + Vector2(0.0, 32.0), Color(0.66, 0.24, 0.24, 0.82))

		# 4. Crisp beveled divider spokes between sectors.
		for di: int in range(count):
			var a_div: float = -PI * 0.5 + (float(di) - 0.5) * step
			var dv := Vector2(cos(a_div), sin(a_div))
			var perp := Vector2(-dv.y, dv.x)
			draw_line(center + dv * (r_in - 2.0), center + dv * (r_out + 4.0), Color(0.015, 0.018, 0.025, 0.85), 2.2, true)
			draw_line(center + dv * (r_in + 2.0) + perp * 0.8, center + dv * (r_out - 2.0) + perp * 0.8, Color(0.66, 0.72, 0.80, 0.22), 0.9, true)

		# 5. Biomechanical recessed Center Hub + directional selector chevron.
		draw_circle(center + Vector2(0.0, 2.0), r_in - 3.0, Color(0.0, 0.0, 0.0, 0.55))
		draw_circle(center, r_in - 4.0, Color(0.032, 0.038, 0.048, 0.95))
		draw_circle(center, r_in - 12.0, Color(0.060, 0.068, 0.082, 0.40))
		draw_arc(center, r_in - 4.0, 0.0, TAU, 48, Color(0.56, 0.62, 0.70, 0.34), 1.4, true)
		draw_arc(center, r_in - 6.5, 0.0, TAU, 48, Color(0.74, 0.14, 0.15, 0.72), 1.5, true)

		# Directional selector pointer needle on hub perimeter pointing cleanly toward hovered sector.
		if owner_wheel.hovered_index >= 0 and owner_wheel.hovered_index < count:
			var h_ang: float = -PI * 0.5 + float(owner_wheel.hovered_index) * step
			var h_dir := Vector2(cos(h_ang), sin(h_ang))
			var h_perp := Vector2(-h_dir.y, h_dir.x)
			var tip: Vector2 = center + h_dir * (r_in - 1.5)
			var base_l: Vector2 = center + h_dir * (r_in - 8.5) + h_perp * 5.0
			var base_r: Vector2 = center + h_dir * (r_in - 8.5) - h_perp * 5.0
			draw_colored_polygon(PackedVector2Array([tip, base_l, base_r]), Color(0.94, 0.18, 0.18, 0.98))

		# Center hub crisp readout + borderless bottom power description caption.
		var hub_title: String = "BIOMASS"
		var hub_sub: String = "SELECT POWER"
		var hub_sub_col := Color(0.84, 0.64, 0.24, 0.95)
		var bottom_desc: String = ""
		if owner_wheel.hovered_index >= 0 and owner_wheel.hovered_index < count:
			var hseg: Dictionary = PowerWheelUI.SEGMENTS[owner_wheel.hovered_index]
			var h_unlocked: bool = owner_wheel.is_segment_unlocked(owner_wheel.hovered_index)
			var h_active: bool = owner_wheel.is_segment_active(owner_wheel.hovered_index)
			hub_title = str(hseg["label"])
			bottom_desc = str(hseg["desc"]).to_upper()
			if not h_unlocked:
				hub_sub = "LOCKED"
				hub_sub_col = Color(0.78, 0.24, 0.24, 0.90)
			elif h_active:
				hub_sub = "%s · ACTIVE" % str(hseg["slot"]).to_upper()
				hub_sub_col = Color(0.94, 0.70, 0.24, 0.98)
			else:
				hub_sub = str(hseg["slot"]).to_upper()
				hub_sub_col = Color(0.72, 0.78, 0.86, 0.92)

		if f_bold != null:
			var t_sz: Vector2 = f_bold.get_string_size(hub_title, HORIZONTAL_ALIGNMENT_CENTER, -1, 13)
			var t_pos: Vector2 = center + Vector2(-t_sz.x * 0.5, -1.0)
			draw_string(f_bold, t_pos + Vector2(1.0, 1.0), hub_title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.0, 0.0, 0.0, 0.85))
			draw_string(f_bold, t_pos, hub_title, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Color(0.96, 0.97, 0.99, 1.0))

		if f_reg != null:
			var s_sz: Vector2 = f_reg.get_string_size(hub_sub, HORIZONTAL_ALIGNMENT_CENTER, -1, 9)
			var s_pos: Vector2 = center + Vector2(-s_sz.x * 0.5, 14.0)
			draw_string(f_reg, s_pos + Vector2(1.0, 1.0), hub_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, Color(0.0, 0.0, 0.0, 0.82))
			draw_string(f_reg, s_pos, hub_sub, HORIZONTAL_ALIGNMENT_LEFT, -1, 9, hub_sub_col)

			if not bottom_desc.is_empty():
				var d_sz: Vector2 = f_reg.get_string_size(bottom_desc, HORIZONTAL_ALIGNMENT_CENTER, -1, 11)
				var cap_y: float = center.y + r_out + 38.0
				var pill_hw: float = d_sz.x * 0.5 + 46.0
				var inner_hw: float = d_sz.x * 0.5 + 10.0
				var p_top: float = cap_y - 13.0
				var p_bot: float = cap_y + 9.0
				var c_zero := Color(0.015, 0.018, 0.026, 0.0)
				var c_mid := Color(0.015, 0.018, 0.026, 0.68)
				# Silky vertex-interpolated borderless caption strip (zero banding!).
				draw_polygon(
					PackedVector2Array([Vector2(center.x - pill_hw, p_top), Vector2(center.x - inner_hw, p_top), Vector2(center.x - inner_hw, p_bot), Vector2(center.x - pill_hw, p_bot)]),
					PackedColorArray([c_zero, c_mid, c_mid, c_zero])
				)
				draw_rect(Rect2(center.x - inner_hw, p_top, inner_hw * 2.0, p_bot - p_top), c_mid, true)
				draw_polygon(
					PackedVector2Array([Vector2(center.x + inner_hw, p_top), Vector2(center.x + pill_hw, p_top), Vector2(center.x + pill_hw, p_bot), Vector2(center.x + inner_hw, p_bot)]),
					PackedColorArray([c_mid, c_zero, c_zero, c_mid])
				)
				# Tapered top crimson accent hairline.
				draw_polygon(
					PackedVector2Array([Vector2(center.x - pill_hw * 0.72, p_top), Vector2(center.x, p_top), Vector2(center.x, p_top + 1.2), Vector2(center.x - pill_hw * 0.72, p_top + 1.2)]),
					PackedColorArray([Color(0.86, 0.16, 0.16, 0.0), Color(0.86, 0.16, 0.16, 0.65), Color(0.86, 0.16, 0.16, 0.65), Color(0.86, 0.16, 0.16, 0.0)])
				)
				draw_polygon(
					PackedVector2Array([Vector2(center.x, p_top), Vector2(center.x + pill_hw * 0.72, p_top), Vector2(center.x + pill_hw * 0.72, p_top + 1.2), Vector2(center.x, p_top + 1.2)]),
					PackedColorArray([Color(0.86, 0.16, 0.16, 0.65), Color(0.86, 0.16, 0.16, 0.0), Color(0.86, 0.16, 0.16, 0.0), Color(0.86, 0.16, 0.16, 0.65)])
				)
				var d_pos := Vector2(center.x - d_sz.x * 0.5, cap_y + 2.0)
				draw_string(f_reg, d_pos + Vector2(1.0, 1.0), bottom_desc, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.0, 0.0, 0.0, 0.90))
				draw_string(f_reg, d_pos, bottom_desc, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.92, 0.94, 0.97, 0.96))

	func _draw_wedge_band(center: Vector2, r0: float, r1: float, a0: float, a1: float, col: Color) -> void:
		var steps: int = 12
		var poly := PackedVector2Array()
		for s: int in range(steps + 1):
			var a: float = lerpf(a0, a1, float(s) / float(steps))
			poly.append(center + Vector2(cos(a), sin(a)) * r1)
		for s: int in range(steps, -1, -1):
			var a: float = lerpf(a0, a1, float(s) / float(steps))
			poly.append(center + Vector2(cos(a), sin(a)) * r0)
		draw_colored_polygon(poly, col)

	func _draw_wedge_outline(center: Vector2, r0: float, r1: float, a0: float, a1: float, col: Color, width: float) -> void:
		var steps: int = 12
		var poly := PackedVector2Array()
		for s: int in range(steps + 1):
			var a: float = lerpf(a0, a1, float(s) / float(steps))
			poly.append(center + Vector2(cos(a), sin(a)) * r1)
		for s: int in range(steps, -1, -1):
			var a: float = lerpf(a0, a1, float(s) / float(steps))
			poly.append(center + Vector2(cos(a), sin(a)) * r0)
		poly.append(poly[0])
		draw_polyline(poly, col, width, true)

	func _draw_padlock(pos: Vector2, col: Color) -> void:
		draw_arc(pos + Vector2(0.0, -3.0), 2.8, PI, TAU, 10, col, 1.2, true)
		draw_rect(Rect2(pos + Vector2(-4.0, -2.5), Vector2(8.0, 6.0)), col, true)

	func _xform_poly(center: Vector2, s: float, pts: Array[Vector2]) -> PackedVector2Array:
		var out := PackedVector2Array()
		for p: Vector2 in pts:
			out.append(center + p * s)
		return out

	func _draw_shadowed_poly(center: Vector2, s: float, pts: Array[Vector2], col: Color) -> void:
		var shadow_pts: PackedVector2Array = _xform_poly(center + Vector2(1.2, 1.6), s, pts)
		draw_colored_polygon(shadow_pts, Color(0.0, 0.0, 0.0, 0.62))
		draw_colored_polygon(_xform_poly(center, s, pts), col)

	func _draw_power_glyph(c: Vector2, power_id: StringName, s: float, col: Color, accent: Color) -> void:
		var cut_col := Color(0.03, 0.035, 0.045, 0.90)
		match power_id:
			&"fists":
				# Clenched heavy tactical fist with knuckle articulation & wrist cuff.
				_draw_shadowed_poly(c, s, [
					Vector2(-0.62, -0.34), Vector2(-0.34, -0.56), Vector2(0.32, -0.56),
					Vector2(0.64, -0.36), Vector2(0.66, 0.20), Vector2(0.38, 0.50),
					Vector2(-0.36, 0.50), Vector2(-0.64, 0.18),
				], col)
				_draw_shadowed_poly(c, s, [
					Vector2(-0.34, 0.58), Vector2(0.34, 0.58), Vector2(0.26, 0.84), Vector2(-0.26, 0.84),
				], accent)
				# Knuckle seam cuts + wrapped thumb crease.
				draw_line(c + Vector2(-0.24, -0.54) * s, c + Vector2(-0.22, -0.02) * s, cut_col, 1.4, true)
				draw_line(c + Vector2(0.04, -0.55) * s, c + Vector2(0.04, -0.02) * s, cut_col, 1.4, true)
				draw_line(c + Vector2(0.32, -0.52) * s, c + Vector2(0.30, -0.02) * s, cut_col, 1.4, true)
				draw_polyline(_xform_poly(c, s, [Vector2(-0.56, 0.08), Vector2(0.18, 0.04), Vector2(0.26, 0.36)]), cut_col, 1.5, true)

			&"claws":
				# Three sweeping curved razor talons erupting from a jagged biomass gauntlet.
				_draw_shadowed_poly(c, s, [
					Vector2(-0.82, 0.56), Vector2(-0.30, 0.22), Vector2(0.06, 0.56), Vector2(-0.46, 0.86),
				], accent)
				var claw1: Array[Vector2] = [
					Vector2(-0.42, 0.26), Vector2(-0.22, -0.22), Vector2(0.18, -0.68), Vector2(0.66, -0.90),
					Vector2(0.32, -0.46), Vector2(-0.02, -0.04), Vector2(-0.18, 0.34),
				]
				var claw2: Array[Vector2] = [
					Vector2(-0.22, 0.38), Vector2(0.10, -0.08), Vector2(0.50, -0.44), Vector2(0.94, -0.46),
					Vector2(0.52, -0.18), Vector2(0.14, 0.16), Vector2(-0.02, 0.46),
				]
				var claw3: Array[Vector2] = [
					Vector2(-0.04, 0.50), Vector2(0.28, 0.18), Vector2(0.66, 0.00), Vector2(0.92, 0.08),
					Vector2(0.56, 0.26), Vector2(0.22, 0.46), Vector2(0.04, 0.62),
				]
				_draw_shadowed_poly(c, s, claw1, col)
				_draw_shadowed_poly(c, s, claw2, col)
				_draw_shadowed_poly(c, s, claw3, col)
				draw_line(c + Vector2(0.18, -0.68) * s, c + Vector2(0.66, -0.90) * s, accent, 1.2, true)
				draw_line(c + Vector2(0.50, -0.44) * s, c + Vector2(0.94, -0.46) * s, accent, 1.2, true)

			&"blade":
				# Dramatic elongated Prototype curved biomass cleaver blade with jagged dorsal spine & fuller cutout.
				_draw_shadowed_poly(c, s, [
					Vector2(-0.96, 0.78), Vector2(-0.62, 0.34), Vector2(-0.28, 0.58), Vector2(-0.66, 0.96),
				], accent)
				_draw_shadowed_poly(c, s, [
					Vector2(-0.68, 0.42), Vector2(-0.46, 0.06), Vector2(-0.56, -0.10), Vector2(-0.22, -0.18),
					Vector2(0.10, -0.52), Vector2(0.04, -0.68), Vector2(0.38, -0.66), Vector2(0.98, -0.96),
					Vector2(0.76, -0.22), Vector2(0.34, 0.30), Vector2(-0.18, 0.60), Vector2(-0.52, 0.72),
				], col)
				# Hollow dark fuller slit inside blade + luminous razor cutting edge highlight.
				draw_line(c + Vector2(-0.20, 0.18) * s, c + Vector2(0.46, -0.44) * s, cut_col, 2.0, true)
				draw_polyline(_xform_poly(c, s, [
					Vector2(-0.16, 0.52), Vector2(0.30, 0.24), Vector2(0.70, -0.24), Vector2(0.94, -0.90),
				]), accent, 1.5, true)

			&"hammerfist":
				# Massive blocky angular chitin crusher maul/gauntlet with heavy square knuckle anvil & dorsal spikes.
				_draw_shadowed_poly(c, s, [
					Vector2(-0.30, 0.42), Vector2(0.28, 0.42), Vector2(0.20, 0.92), Vector2(-0.38, 0.92),
				], accent)
				# Main heavy rectangular anvil-maul head with brutal angular bevels.
				_draw_shadowed_poly(c, s, [
					Vector2(-0.90, -0.46), Vector2(-0.68, -0.78), Vector2(-0.48, -0.60), Vector2(-0.26, -0.82),
					Vector2(0.56, -0.74), Vector2(0.90, -0.34), Vector2(0.86, 0.32), Vector2(0.54, 0.56),
					Vector2(-0.46, 0.56), Vector2(-0.88, 0.22),
				], col)
				# Heavy block knuckle dividers + thumb plate seam + impact spike flare.
				draw_line(c + Vector2(-0.36, -0.72) * s, c + Vector2(-0.38, 0.04) * s, cut_col, 1.7, true)
				draw_line(c + Vector2(0.06, -0.74) * s, c + Vector2(0.04, 0.06) * s, cut_col, 1.7, true)
				draw_line(c + Vector2(0.46, -0.70) * s, c + Vector2(0.42, 0.08) * s, cut_col, 1.7, true)
				draw_polyline(_xform_poly(c, s, [Vector2(-0.84, 0.06), Vector2(0.22, 0.08), Vector2(0.32, 0.50)]), cut_col, 1.8, true)
				draw_line(c + Vector2(-0.64, -0.72) * s, c + Vector2(0.52, -0.68) * s, accent, 1.4, true)

			&"whipfist":
				# Graceful tapered S-curved biomechanical tendril lash terminating in a serrated twin-hook scythe blade.
				var spine: Array[Vector2] = [
					Vector2(-0.86, 0.78), Vector2(-0.82, 0.46), Vector2(-0.62, 0.20),
					Vector2(-0.28, 0.14), Vector2(-0.02, 0.30), Vector2(0.26, 0.22),
					Vector2(0.44, -0.06), Vector2(0.52, -0.38), Vector2(0.66, -0.62),
				]
				var spine_pts: PackedVector2Array = _xform_poly(c, s, spine)
				var spine_shadow: PackedVector2Array = _xform_poly(c + Vector2(1.2, 1.6), s, spine)
				draw_polyline(spine_shadow, Color(0.0, 0.0, 0.0, 0.62), maxf(s * 0.18, 2.4), true)
				draw_polyline(spine_pts, col, maxf(s * 0.15, 2.0), true)
				# Organic armored cuff at base.
				_draw_shadowed_poly(c, s, [
					Vector2(-0.94, 0.72), Vector2(-0.74, 0.56), Vector2(-0.62, 0.84), Vector2(-0.86, 0.94),
				], accent)
				# Razor twin-barbed harpoon/hook lash head at tip.
				_draw_shadowed_poly(c, s, [
					Vector2(0.36, -0.58), Vector2(0.96, -0.92), Vector2(0.76, -0.22),
					Vector2(0.62, -0.44), Vector2(0.48, -0.36),
				], col)
				# Swept tendril thorn barbs along the curves.
				_draw_shadowed_poly(c, s, [Vector2(-0.62, 0.16), Vector2(-0.82, -0.12), Vector2(-0.44, 0.10)], accent)
				_draw_shadowed_poly(c, s, [Vector2(0.24, 0.24), Vector2(0.58, 0.34), Vector2(0.38, 0.02)], accent)
				_draw_shadowed_poly(c, s, [Vector2(0.48, -0.26), Vector2(0.22, -0.42), Vector2(0.52, -0.42)], accent)

			&"musclemass":
				# Sculpted flexed power arm + dual surging kinetic shockwave chevrons.
				_draw_shadowed_poly(c, s, [
					Vector2(-0.80, 0.44), Vector2(-0.74, -0.10), Vector2(-0.36, -0.40), Vector2(0.08, -0.32),
					Vector2(0.26, 0.00), Vector2(0.42, -0.58), Vector2(0.78, -0.66), Vector2(0.84, -0.20),
					Vector2(0.52, 0.56), Vector2(-0.10, 0.64), Vector2(-0.56, 0.60),
				], col)
				draw_polyline(_xform_poly(c, s, [Vector2(-0.42, -0.56), Vector2(-0.14, -0.78), Vector2(0.14, -0.56)]), accent, 1.8, true)
				draw_polyline(_xform_poly(c, s, [Vector2(-0.30, -0.74), Vector2(-0.14, -0.90), Vector2(0.02, -0.74)]), Color(accent.r, accent.g, accent.b, 0.68), 1.4, true)
				draw_line(c + Vector2(-0.24, 0.14) * s, c + Vector2(0.22, 0.10) * s, cut_col, 1.4, true)

			&"shield":
				# Angular Prototype hexagonal ballistic carapace kite shield.
				_draw_shadowed_poly(c, s, [
					Vector2(0.0, -0.86), Vector2(0.70, -0.56), Vector2(0.64, 0.12),
					Vector2(0.0, 0.88), Vector2(-0.64, 0.12), Vector2(-0.70, -0.56),
				], col)
				draw_colored_polygon(_xform_poly(c, s, [
					Vector2(0.0, -0.66), Vector2(0.48, -0.44), Vector2(0.44, 0.06),
					Vector2(0.0, 0.64), Vector2(-0.44, 0.06), Vector2(-0.48, -0.44),
				]), Color(cut_col.r, cut_col.g, cut_col.b, 0.52))
				draw_line(c + Vector2(0.0, -0.82) * s, c + Vector2(0.0, 0.82) * s, accent, 1.8, true)
				draw_line(c + Vector2(-0.58, -0.30) * s, c + Vector2(0.58, -0.30) * s, accent, 1.2, true)

			&"armor":
				# Iconic Prototype angular chitin shoulder pauldrons & segmented carapace torso.
				_draw_shadowed_poly(c, s, [
					Vector2(-0.90, -0.22), Vector2(-0.58, -0.66), Vector2(-0.22, -0.54),
					Vector2(-0.32, 0.02), Vector2(-0.76, 0.04),
				], accent)
				_draw_shadowed_poly(c, s, [
					Vector2(0.90, -0.22), Vector2(0.58, -0.66), Vector2(0.22, -0.54),
					Vector2(0.32, 0.02), Vector2(0.76, 0.04),
				], accent)
				_draw_shadowed_poly(c, s, [
					Vector2(-0.36, -0.54), Vector2(0.0, -0.78), Vector2(0.36, -0.54),
					Vector2(0.44, 0.14), Vector2(0.24, 0.78), Vector2(0.0, 0.88),
					Vector2(-0.24, 0.78), Vector2(-0.44, 0.14),
				], col)
				# Segmented chitin chevron armor plate seams.
				draw_polyline(_xform_poly(c, s, [Vector2(-0.36, -0.18), Vector2(0.0, 0.02), Vector2(0.36, -0.18)]), cut_col, 1.5, true)
				draw_polyline(_xform_poly(c, s, [Vector2(-0.34, 0.14), Vector2(0.0, 0.34), Vector2(0.34, 0.14)]), cut_col, 1.5, true)
				draw_polyline(_xform_poly(c, s, [Vector2(-0.26, 0.44), Vector2(0.0, 0.62), Vector2(0.26, 0.44)]), cut_col, 1.4, true)
