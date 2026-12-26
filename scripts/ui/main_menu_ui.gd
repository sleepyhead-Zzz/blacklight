class_name MainMenuUI
extends CanvasLayer

## Tactical Title Overlay (BLACKLIGHT // SUBJECT ZERO).
## Provides New Game, Continue (enabled when save exists), Free Roam, Controls, and Quit.

signal new_game_requested()
signal continue_requested()
signal free_roam_requested()
signal quit_requested()

const DEFAULT_SAVE_PATH: String = "user://saves/slot_0.json"

const COLOR_PANEL_BG := Color(0.06, 0.07, 0.09, 0.90)
const COLOR_SUBPANEL_BG := Color(0.045, 0.052, 0.066, 0.92)
const COLOR_BTN_NORMAL_BG := Color(0.078, 0.088, 0.108, 0.90)
const COLOR_BTN_HOVER_BG := Color(0.24, 0.055, 0.065, 0.94)
const COLOR_BTN_PRESSED_BG := Color(0.36, 0.075, 0.085, 0.96)
const COLOR_BTN_DISABLED_BG := Color(0.046, 0.052, 0.064, 0.68)
const COLOR_BORDER_SLATE := Color(0.32, 0.37, 0.44, 0.68)
const COLOR_BORDER_CRIMSON := Color(0.78, 0.14, 0.14, 0.92)
const COLOR_BORDER_DISABLED := Color(0.22, 0.25, 0.30, 0.42)
const COLOR_AMBER := Color(0.90, 0.66, 0.20, 1.0)
const COLOR_TEXT := Color(0.94, 0.96, 0.98, 1.0)
const COLOR_SUBTEXT := Color(0.78, 0.82, 0.88, 0.94)
const COLOR_MUTED := Color(0.54, 0.58, 0.64, 0.85)

@export var show_on_ready: bool = false
@export var save_path_override: String = ""

var _continue_button: Button
var _controls_panel: PanelContainer
var _status_label: Label
var _font_bold: FontVariation = null
var _font_reg: FontVariation = null


func _ready() -> void:
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	add_to_group(&"main_menu_ui")
	_init_fonts()
	_build_ui()
	refresh_save_state()
	visible = show_on_ready and not _is_automated_run()


func _init_fonts() -> void:
	if ThemeDB.fallback_font == null:
		return
	_font_bold = FontVariation.new()
	_font_bold.base_font = ThemeDB.fallback_font
	_font_bold.variation_embolden = 0.30
	_font_bold.spacing_glyph = 1

	_font_reg = FontVariation.new()
	_font_reg.base_font = ThemeDB.fallback_font
	_font_reg.variation_embolden = 0.06
	_font_reg.spacing_glyph = 1


func _is_automated_run() -> bool:
	if DisplayServer.get_name() == "headless":
		return true
	var args: PackedStringArray = OS.get_cmdline_args()
	args.append_array(OS.get_cmdline_user_args())
	for arg: String in args:
		if (
			arg == "--capture"
			or arg.begins_with("--capture-scenario=")
			or arg.begins_with("--capture-batch=")
			or arg == "--benchmark-fps"
		):
			return true
	return false


func open_menu() -> void:
	refresh_save_state()
	visible = true
	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func close_menu() -> void:
	visible = false
	if _controls_panel != null:
		_controls_panel.visible = false


func has_existing_save() -> bool:
	var mgr: Node = _find_save_manager()
	if save_path_override.is_empty() and mgr != null and mgr.has_method("list_saves"):
		var saves_v: Variant = mgr.call("list_saves")
		if saves_v is Array and not (saves_v as Array).is_empty():
			return true
		if saves_v is PackedStringArray and not (saves_v as PackedStringArray).is_empty():
			return true
	var path: String = save_path_override if not save_path_override.is_empty() else DEFAULT_SAVE_PATH
	return FileAccess.file_exists(path)


func refresh_save_state() -> void:
	if _continue_button != null:
		_continue_button.disabled = not has_existing_save()


func is_controls_visible() -> bool:
	return _controls_panel != null and _controls_panel.visible


func toggle_controls() -> void:
	if _controls_panel != null:
		_controls_panel.visible = not _controls_panel.visible


func _find_save_manager() -> Node:
	if SaveManager.instance != null and is_instance_valid(SaveManager.instance):
		return SaveManager.instance
	var tree: SceneTree = get_tree()
	if tree == null or tree.root == null:
		return null
	var grouped: Array[Node] = tree.get_nodes_in_group(&"save_manager")
	if not grouped.is_empty():
		return grouped[0]
	return tree.root.find_child("SaveManager", true, false)


func _make_tactical_style(
	bg: Color,
	border: Color,
	left_w: int = 3,
	bevel: int = 6,
	pad_x: int = 14,
	pad_y: int = 6,
	with_shadow: bool = false
) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.border_width_left = left_w
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	sb.corner_detail = 1
	sb.corner_radius_top_left = 1
	sb.corner_radius_top_right = bevel
	sb.corner_radius_bottom_right = 1
	sb.corner_radius_bottom_left = bevel
	sb.content_margin_left = pad_x
	sb.content_margin_right = pad_x
	sb.content_margin_top = pad_y
	sb.content_margin_bottom = pad_y
	if with_shadow:
		sb.shadow_color = Color(0.0, 0.0, 0.0, 0.58)
		sb.shadow_size = 10
		sb.shadow_offset = Vector2(0.0, 4.0)
	return sb


func _style_label(lbl: Label, size_px: int, col: Color, bold: bool = false) -> void:
	var f: Font = _font_bold if bold else _font_reg
	if f != null:
		lbl.add_theme_font_override(&"font", f)
	lbl.add_theme_font_size_override(&"font_size", size_px)
	lbl.add_theme_color_override(&"font_color", col)
	lbl.add_theme_color_override(&"font_shadow_color", Color(0.0, 0.0, 0.0, 0.85))
	lbl.add_theme_constant_override(&"shadow_offset_x", 1)
	lbl.add_theme_constant_override(&"shadow_offset_y", 1)


func _build_ui() -> void:
	var root := Control.new()
	root.name = "MainMenuRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var backdrop := ColorRect.new()
	backdrop.name = "DimBackdrop"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.024, 0.028, 0.036, 0.84)
	root.add_child(backdrop)

	var menu_panel := PanelContainer.new()
	menu_panel.name = "TitleCard"
	menu_panel.anchor_left = 0.0
	menu_panel.anchor_right = 0.0
	menu_panel.anchor_top = 0.5
	menu_panel.anchor_bottom = 0.5
	menu_panel.offset_left = 72.0
	menu_panel.offset_right = 452.0
	menu_panel.offset_top = -245.0
	menu_panel.offset_bottom = 245.0
	menu_panel.add_theme_stylebox_override(&"panel", _make_tactical_style(COLOR_PANEL_BG, COLOR_BORDER_CRIMSON, 4, 8, 0, 0, true))
	root.add_child(menu_panel)

	var m := MarginContainer.new()
	m.add_theme_constant_override(&"margin_left", 24)
	m.add_theme_constant_override(&"margin_top", 22)
	m.add_theme_constant_override(&"margin_right", 24)
	m.add_theme_constant_override(&"margin_bottom", 22)
	menu_panel.add_child(m)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 10)
	m.add_child(vbox)

	var sub := Label.new()
	sub.text = "NEW MANHATTAN QUARANTINE // DAY 18"
	_style_label(sub, 11, COLOR_AMBER, true)
	vbox.add_child(sub)

	var title := Label.new()
	title.name = "GameTitleLabel"
	title.text = "BLACKLIGHT // SUBJECT ZERO"
	_style_label(title, 22, COLOR_TEXT, true)
	vbox.add_child(title)

	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0.0, 2.0)
	rule.color = COLOR_BORDER_CRIMSON
	vbox.add_child(rule)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0.0, 8.0)
	vbox.add_child(spacer)

	var new_btn := _make_menu_button("NewGameButton", "NEW GAME // CAMPAIGN")
	new_btn.pressed.connect(_on_new_game_pressed)
	vbox.add_child(new_btn)

	_continue_button = _make_menu_button("ContinueButton", "CONTINUE")
	_continue_button.pressed.connect(_on_continue_pressed)
	vbox.add_child(_continue_button)

	var roam_btn := _make_menu_button("FreeRoamButton", "FREE ROAM // NEW MANHATTAN")
	roam_btn.pressed.connect(_on_free_roam_pressed)
	vbox.add_child(roam_btn)

	var ctrl_btn := _make_menu_button("ControlsButton", "CONTROLS")
	ctrl_btn.pressed.connect(toggle_controls)
	vbox.add_child(ctrl_btn)

	var quit_btn := _make_menu_button("QuitButton", "QUIT")
	quit_btn.pressed.connect(_on_quit_pressed)
	vbox.add_child(quit_btn)

	_status_label = Label.new()
	_status_label.name = "MainMenuStatus"
	_style_label(_status_label, 11, COLOR_SUBTEXT, false)
	vbox.add_child(_status_label)

	# Controls Reference Overlay Panel.
	_controls_panel = PanelContainer.new()
	_controls_panel.name = "ControlsPanel"
	_controls_panel.visible = false
	_controls_panel.anchor_left = 0.0
	_controls_panel.anchor_right = 0.0
	_controls_panel.anchor_top = 0.5
	_controls_panel.anchor_bottom = 0.5
	_controls_panel.offset_left = 478.0
	_controls_panel.offset_right = 968.0
	_controls_panel.offset_top = -245.0
	_controls_panel.offset_bottom = 245.0
	_controls_panel.add_theme_stylebox_override(&"panel", _make_tactical_style(COLOR_SUBPANEL_BG, COLOR_BORDER_SLATE, 3, 8, 0, 0, true))
	root.add_child(_controls_panel)

	var cm := MarginContainer.new()
	cm.add_theme_constant_override(&"margin_left", 22)
	cm.add_theme_constant_override(&"margin_top", 20)
	cm.add_theme_constant_override(&"margin_right", 22)
	cm.add_theme_constant_override(&"margin_bottom", 20)
	_controls_panel.add_child(cm)

	var cv := VBoxContainer.new()
	cv.add_theme_constant_override(&"separation", 8)
	cm.add_child(cv)

	var c_title := Label.new()
	c_title.text = "TACTICAL CONTROLS"
	_style_label(c_title, 16, COLOR_AMBER, true)
	cv.add_child(c_title)

	var c_rule := ColorRect.new()
	c_rule.custom_minimum_size = Vector2(0.0, 1.0)
	c_rule.color = COLOR_BORDER_CRIMSON
	cv.add_child(c_rule)

	var bindings := Label.new()
	bindings.text = (
		"WASD              Move / Omnidirectional Wall-Run\n"
		+ "SHIFT             Sprint / Wall-Sprint / Air Dash (2x)\n"
		+ "SPACE (Hold/Tap)  Charged Super-Jump / Toggle Glide\n"
		+ "LMB / RMB         Light Combo / Heavy Attack\n"
		+ "Q (Hold)          Biomass Power Wheel (Slow-Mo)\n"
		+ "1 - 5 / C / ALT   Quick Morph / Shield-Armor / Block\n"
		+ "E / R / T         Grab & Hijack / Consume / Patsy\n"
		+ "V / G             Toggle Disguise / Viral Vision\n"
		+ "F / X             Ground Pound & Devastator / Cycle\n"
		+ "TAB / MMB         Target Lock-On\n"
		+ "U / M / P         Upgrades / Memory Web / Pause\n"
		+ "F3 / F4 / F5 / F9 Debug HUD / Comfort / Save / Load"
	)
	_style_label(bindings, 12, COLOR_SUBTEXT, false)
	cv.add_child(bindings)


func _make_menu_button(btn_name: String, label_text: String) -> Button:
	var btn := Button.new()
	btn.name = btn_name
	btn.text = label_text
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.custom_minimum_size = Vector2(0.0, 40.0)
	btn.add_theme_stylebox_override(&"normal", _make_tactical_style(COLOR_BTN_NORMAL_BG, COLOR_BORDER_SLATE, 2, 5, 14, 6))
	btn.add_theme_stylebox_override(&"hover", _make_tactical_style(COLOR_BTN_HOVER_BG, COLOR_BORDER_CRIMSON, 4, 5, 14, 6))
	btn.add_theme_stylebox_override(&"pressed", _make_tactical_style(COLOR_BTN_PRESSED_BG, COLOR_BORDER_CRIMSON, 4, 5, 14, 6))
	btn.add_theme_stylebox_override(&"focus", _make_tactical_style(COLOR_BTN_HOVER_BG, COLOR_BORDER_CRIMSON, 4, 5, 14, 6))
	btn.add_theme_stylebox_override(&"disabled", _make_tactical_style(COLOR_BTN_DISABLED_BG, COLOR_BORDER_DISABLED, 2, 5, 14, 6))
	if _font_bold != null:
		btn.add_theme_font_override(&"font", _font_bold)
	btn.add_theme_font_size_override(&"font_size", 13)
	btn.add_theme_color_override(&"font_color", COLOR_TEXT)
	btn.add_theme_color_override(&"font_hover_color", Color(1.0, 1.0, 1.0, 1.0))
	btn.add_theme_color_override(&"font_pressed_color", Color(1.0, 0.94, 0.94, 1.0))
	btn.add_theme_color_override(&"font_focus_color", Color(1.0, 1.0, 1.0, 1.0))
	btn.add_theme_color_override(&"font_disabled_color", COLOR_MUTED)
	btn.focus_mode = Control.FOCUS_ALL
	return btn


func _on_new_game_pressed() -> void:
	if BlacklightGameState.instance != null:
		BlacklightGameState.instance.reset_to_defaults()
	close_menu()
	new_game_requested.emit()


func _on_continue_pressed() -> void:
	if not has_existing_save():
		_status_label.text = "NO SAVE FILE FOUND"
		return
	var mgr: Node = _find_save_manager()
	if mgr != null and mgr.has_method("load_game") and save_path_override.is_empty():
		mgr.call("load_game", "slot_0")
	else:
		var path: String = save_path_override if not save_path_override.is_empty() else DEFAULT_SAVE_PATH
		if FileAccess.file_exists(path) and BlacklightGameState.instance != null:
			var raw: String = FileAccess.get_file_as_string(path)
			var parser := JSON.new()
			if parser.parse(raw) == OK and parser.data is Dictionary:
				BlacklightGameState.instance.from_save_dict(parser.data as Dictionary)
	close_menu()
	continue_requested.emit()


func _on_free_roam_pressed() -> void:
	close_menu()
	free_roam_requested.emit()


func _on_quit_pressed() -> void:
	quit_requested.emit()
	if DisplayServer.get_name() != "headless" and get_tree() != null:
		get_tree().quit(0)
