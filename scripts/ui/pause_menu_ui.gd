class_name PauseMenuUI
extends CanvasLayer

## Tactical Pause & System Menu overlay.
## Opens via `pause_menu` (P) or open_pause(), pauses SceneTree cleanly, restores on Resume/Exit,
## and wires Resume, Upgrades, Memory Web, Save/Load, Comfort Mode, Restart Mission, Quit to Title.

signal resume_requested()
signal open_upgrades_requested()
signal open_web_requested()
signal save_requested()
signal load_requested()
signal restart_mission_requested()
signal quit_to_title_requested()

const DEFAULT_SAVE_PATH: String = "user://saves/slot_0.json"

const COLOR_PANEL_BG := Color(0.06, 0.07, 0.09, 0.90)
const COLOR_BTN_NORMAL_BG := Color(0.078, 0.088, 0.108, 0.90)
const COLOR_BTN_HOVER_BG := Color(0.24, 0.055, 0.065, 0.94)
const COLOR_BTN_PRESSED_BG := Color(0.36, 0.075, 0.085, 0.96)
const COLOR_BTN_DISABLED_BG := Color(0.046, 0.052, 0.064, 0.68)
const COLOR_BORDER_SLATE := Color(0.32, 0.37, 0.44, 0.68)
const COLOR_BORDER_CRIMSON := Color(0.78, 0.14, 0.14, 0.92)
const COLOR_BORDER_DISABLED := Color(0.22, 0.25, 0.30, 0.42)
const COLOR_AMBER := Color(0.90, 0.66, 0.20, 1.0)
const COLOR_TEXT := Color(0.94, 0.96, 0.98, 1.0)
const COLOR_MUTED := Color(0.54, 0.58, 0.64, 0.85)

@export var save_path_override: String = ""

var is_paused_open: bool = false
var comfort_mode_enabled: bool = false

var _comfort_button: Button
var _status_label: Label
var _paused_tree_here: bool = false
var _previous_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_CAPTURED
var _font_bold: FontVariation = null
var _font_reg: FontVariation = null


func _ready() -> void:
	layer = 25
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	add_to_group(&"pause_menu_ui")
	_init_fonts()
	_build_ui()
	_connect_events()
	if not tree_exiting.is_connected(_restore_pause_state):
		tree_exiting.connect(_restore_pause_state)


func _exit_tree() -> void:
	_restore_pause_state()
	if GameEventBus.instance != null:
		if GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
			GameEventBus.instance.comfort_mode_toggled.disconnect(_on_comfort_mode_toggled)


func _init_fonts() -> void:
	if ThemeDB.fallback_font == null:
		return
	_font_bold = FontVariation.new()
	_font_bold.base_font = ThemeDB.fallback_font
	_font_bold.variation_embolden = 0.28
	_font_bold.spacing_glyph = 1

	_font_reg = FontVariation.new()
	_font_reg.base_font = ThemeDB.fallback_font
	_font_reg.variation_embolden = 0.06
	_font_reg.spacing_glyph = 1


func _connect_events() -> void:
	if GameEventBus.instance != null and not GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		GameEventBus.instance.comfort_mode_toggled.connect(_on_comfort_mode_toggled)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause_menu") and not event.is_echo():
		if _is_main_menu_open():
			return
		if not is_paused_open:
			_close_conflicting_menus()
		toggle_pause()
		var vp: Viewport = get_viewport()
		if vp != null:
			vp.set_input_as_handled()
		return
	if is_paused_open and event is InputEventKey:
		var kev: InputEventKey = event as InputEventKey
		if kev.pressed and not kev.echo and kev.keycode == KEY_ESCAPE:
			close_pause()
			var vp_esc: Viewport = get_viewport()
			if vp_esc != null:
				vp_esc.set_input_as_handled()


func toggle_pause() -> void:
	if is_paused_open:
		close_pause()
	else:
		open_pause()


func open_pause() -> void:
	if is_paused_open:
		return
	is_paused_open = true
	visible = true
	_status_label.text = ""
	if get_tree() != null and not get_tree().paused:
		get_tree().paused = true
		_paused_tree_here = true
	if DisplayServer.get_name() != "headless":
		_previous_mouse_mode = Input.get_mouse_mode()
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	if GameEventBus.instance != null:
		GameEventBus.instance.game_paused_changed.emit(true)


func close_pause() -> void:
	if not is_paused_open:
		_restore_pause_state()
		return
	is_paused_open = false
	visible = false
	_restore_pause_state()
	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(_previous_mouse_mode)
	if GameEventBus.instance != null:
		GameEventBus.instance.game_paused_changed.emit(false)
	resume_requested.emit()


func _restore_pause_state() -> void:
	if _paused_tree_here and get_tree() != null:
		get_tree().paused = false
		_paused_tree_here = false


func trigger_save() -> bool:
	save_requested.emit()
	var mgr: Node = _find_save_manager()
	var path: String = save_path_override if not save_path_override.is_empty() else DEFAULT_SAVE_PATH
	var ok: bool = false
	var handled_by_mgr: bool = false
	if mgr != null and mgr.has_method("save_game") and save_path_override.is_empty():
		ok = bool(mgr.call("save_game", "slot_0", _build_live_world_state()))
		handled_by_mgr = true
	elif BlacklightGameState.instance != null:
		var abs_dir: String = ProjectSettings.globalize_path(path.get_base_dir())
		DirAccess.make_dir_recursive_absolute(abs_dir)
		var payload: String = JSON.stringify(BlacklightGameState.instance.to_save_dict(), "\t")
		var file: FileAccess = FileAccess.open(path, FileAccess.WRITE)
		if file != null:
			file.store_string(payload)
			file.close()
			ok = true
	if not handled_by_mgr and GameEventBus.instance != null:
		GameEventBus.instance.save_completed.emit(ok, path)
	_status_label.text = "GAME SAVED" if ok else "SAVE FAILED"
	_status_label.add_theme_color_override(&"font_color", COLOR_AMBER if ok else COLOR_BORDER_CRIMSON)
	return ok


func trigger_load() -> bool:
	load_requested.emit()
	var mgr: Node = _find_save_manager()
	var path: String = save_path_override if not save_path_override.is_empty() else DEFAULT_SAVE_PATH
	var ok: bool = false
	var handled_by_mgr: bool = false
	if mgr != null and mgr.has_method("load_game") and save_path_override.is_empty():
		var res_v: Variant = mgr.call("load_game", "slot_0")
		if res_v is Dictionary:
			ok = not (res_v as Dictionary).is_empty()
		elif res_v is bool:
			ok = bool(res_v)
		handled_by_mgr = true
	elif FileAccess.file_exists(path) and BlacklightGameState.instance != null:
		var raw: String = FileAccess.get_file_as_string(path)
		var parser := JSON.new()
		if parser.parse(raw) == OK and parser.data is Dictionary:
			BlacklightGameState.instance.from_save_dict(parser.data as Dictionary)
			ok = true
	if not handled_by_mgr and GameEventBus.instance != null:
		GameEventBus.instance.load_completed.emit(ok, path)
	_status_label.text = "GAME LOADED" if ok else "NO SAVE DATA FOUND"
	_status_label.add_theme_color_override(&"font_color", COLOR_AMBER if ok else COLOR_BORDER_CRIMSON)
	return ok


func toggle_comfort_mode() -> void:
	comfort_mode_enabled = not comfort_mode_enabled
	_update_comfort_button_text()
	if GameEventBus.instance != null:
		GameEventBus.instance.comfort_mode_toggled.emit(comfort_mode_enabled)


func get_status_text() -> String:
	return _status_label.text if _status_label != null else ""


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


func _build_live_world_state() -> Dictionary:
	var ws: Dictionary = {}
	var player_node: Node3D = _find_live_player()
	if player_node != null and player_node.is_inside_tree():
		ws["player_position"] = player_node.global_position
		ws["player_pos"] = player_node.global_position
		ws["player_yaw"] = player_node.rotation.y
	return ws


func _find_live_player() -> Node3D:
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	for p: Node in tree.get_nodes_in_group(&"player"):
		if p is Node3D and is_instance_valid(p) and not p.is_queued_for_deletion():
			return p as Node3D
	if tree.current_scene != null:
		var direct: Node = tree.current_scene.get_node_or_null("Player")
		if direct is Node3D:
			return direct as Node3D
	return null


func _is_main_menu_open() -> bool:
	var tree: SceneTree = get_tree()
	if tree == null:
		return false
	for node: Node in tree.get_nodes_in_group(&"main_menu_ui"):
		if node is CanvasLayer and (node as CanvasLayer).visible:
			return true
	return false


func _close_conflicting_menus() -> void:
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for group_name: StringName in [&"upgrade_menu_ui", &"memory_web_ui"]:
		for node: Node in tree.get_nodes_in_group(group_name):
			if node is CanvasLayer and (node as CanvasLayer).visible and node.has_method("close_menu"):
				node.call("close_menu")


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


func _make_btn(btn_name: String, label_text: String) -> Button:
	var btn := Button.new()
	btn.name = btn_name
	btn.text = label_text
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.custom_minimum_size = Vector2(0.0, 38.0)
	btn.add_theme_stylebox_override(&"normal", _make_tactical_style(COLOR_BTN_NORMAL_BG, COLOR_BORDER_SLATE, 2, 5, 14, 6))
	btn.add_theme_stylebox_override(&"hover", _make_tactical_style(COLOR_BTN_HOVER_BG, COLOR_BORDER_CRIMSON, 4, 5, 14, 6))
	btn.add_theme_stylebox_override(&"pressed", _make_tactical_style(COLOR_BTN_PRESSED_BG, COLOR_BORDER_CRIMSON, 4, 5, 14, 6))
	btn.add_theme_stylebox_override(&"focus", _make_tactical_style(COLOR_BTN_HOVER_BG, COLOR_BORDER_CRIMSON, 4, 5, 14, 6))
	btn.add_theme_stylebox_override(&"disabled", _make_tactical_style(COLOR_BTN_DISABLED_BG, COLOR_BORDER_DISABLED, 2, 5, 14, 6))
	if _font_bold != null:
		btn.add_theme_font_override(&"font", _font_bold)
	btn.add_theme_font_size_override(&"font_size", 12)
	btn.add_theme_color_override(&"font_color", COLOR_TEXT)
	btn.add_theme_color_override(&"font_hover_color", Color(1.0, 1.0, 1.0, 1.0))
	btn.add_theme_color_override(&"font_pressed_color", Color(1.0, 0.94, 0.94, 1.0))
	btn.add_theme_color_override(&"font_focus_color", Color(1.0, 1.0, 1.0, 1.0))
	btn.add_theme_color_override(&"font_disabled_color", COLOR_MUTED)
	btn.focus_mode = Control.FOCUS_ALL
	return btn


func _build_ui() -> void:
	var root := Control.new()
	root.name = "PauseRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var backdrop := ColorRect.new()
	backdrop.name = "DimBackdrop"
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.022, 0.026, 0.034, 0.78)
	root.add_child(backdrop)

	var panel := PanelContainer.new()
	panel.name = "PausePanel"
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -195.0
	panel.offset_right = 195.0
	panel.offset_top = -256.0
	panel.offset_bottom = 256.0
	panel.add_theme_stylebox_override(&"panel", _make_tactical_style(COLOR_PANEL_BG, COLOR_BORDER_CRIMSON, 4, 8, 0, 0, true))
	root.add_child(panel)

	var m := MarginContainer.new()
	m.add_theme_constant_override(&"margin_left", 22)
	m.add_theme_constant_override(&"margin_top", 20)
	m.add_theme_constant_override(&"margin_right", 22)
	m.add_theme_constant_override(&"margin_bottom", 18)
	panel.add_child(m)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 8)
	m.add_child(vbox)

	var sub := Label.new()
	sub.text = "TACTICAL SYSTEM"
	_style_label(sub, 10, COLOR_AMBER, true)
	vbox.add_child(sub)

	var title := Label.new()
	title.name = "PauseTitleLabel"
	title.text = "PAUSED // BLACKLIGHT"
	_style_label(title, 18, COLOR_TEXT, true)
	vbox.add_child(title)

	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0.0, 2.0)
	rule.color = COLOR_BORDER_CRIMSON
	vbox.add_child(rule)

	var b_resume := _make_btn("ResumeButton", "RESUME")
	b_resume.pressed.connect(close_pause)
	vbox.add_child(b_resume)

	var b_upgrades := _make_btn("UpgradesButton", "EVOLUTION UPGRADES")
	b_upgrades.pressed.connect(func() -> void: open_upgrades_requested.emit())
	vbox.add_child(b_upgrades)

	var b_web := _make_btn("WebButton", "MEMORY WEB")
	b_web.pressed.connect(func() -> void: open_web_requested.emit())
	vbox.add_child(b_web)

	var b_save := _make_btn("SaveButton", "SAVE GAME")
	b_save.pressed.connect(trigger_save)
	vbox.add_child(b_save)

	var b_load := _make_btn("LoadButton", "LOAD GAME")
	b_load.pressed.connect(trigger_load)
	vbox.add_child(b_load)

	_comfort_button = _make_btn("ComfortButton", "COMFORT MODE: OFF")
	_comfort_button.pressed.connect(toggle_comfort_mode)
	vbox.add_child(_comfort_button)

	var b_restart := _make_btn("RestartMissionButton", "RESTART MISSION")
	b_restart.pressed.connect(func() -> void: restart_mission_requested.emit())
	vbox.add_child(b_restart)

	var b_quit := _make_btn("QuitToTitleButton", "QUIT TO TITLE")
	b_quit.pressed.connect(func() -> void:
		close_pause()
		quit_to_title_requested.emit()
	)
	vbox.add_child(b_quit)

	_status_label = Label.new()
	_status_label.name = "PauseStatusLabel"
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_style_label(_status_label, 11, COLOR_AMBER, true)
	vbox.add_child(_status_label)


func _on_comfort_mode_toggled(enabled: bool) -> void:
	comfort_mode_enabled = enabled
	_update_comfort_button_text()


func _update_comfort_button_text() -> void:
	if _comfort_button != null:
		_comfort_button.text = "COMFORT MODE: %s" % ("ON" if comfort_mode_enabled else "OFF")
