class_name MainMenuUI
extends CanvasLayer

## Authentic Prototype Title Overlay (BLACKLIGHT // PROTOTYPE).
## Provides New Game, Continue (enabled when save exists), Free Roam, Controls, and Quit.

signal new_game_requested()
signal continue_requested()
signal free_roam_requested()
signal quit_requested()

const DEFAULT_SAVE_PATH: String = "user://saves/slot_0.json"

@export var show_on_ready: bool = false
@export var save_path_override: String = ""

var _continue_button: Button
var _controls_panel: PanelContainer
var _status_label: Label


func _ready() -> void:
	layer = 30
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build_ui()
	refresh_save_state()
	visible = show_on_ready and not _is_automated_run()


func _is_automated_run() -> bool:
	if DisplayServer.get_name() == "headless":
		return true
	var args: PackedStringArray = OS.get_cmdline_args()
	args.append_array(OS.get_cmdline_user_args())
	for arg: String in args:
		if arg == "--capture" or arg.begins_with("--capture-scenario=") or arg == "--benchmark-fps":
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
	var tree: SceneTree = get_tree()
	if tree == null or tree.root == null:
		return null
	var grouped: Array[Node] = tree.get_nodes_in_group(&"save_manager")
	if not grouped.is_empty():
		return grouped[0]
	return tree.root.find_child("SaveManager", true, false)


func _make_style(bg: Color, border: Color, left_w: int = 3) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.border_width_left = left_w
	sb.border_width_top = 1
	sb.border_width_right = 1
	sb.border_width_bottom = 1
	return sb


func _build_ui() -> void:
	var root := Control.new()
	root.name = "MainMenuRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var backdrop := ColorRect.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.032, 0.036, 0.044, 0.86)
	root.add_child(backdrop)

	var menu_panel := PanelContainer.new()
	menu_panel.name = "TitleCard"
	menu_panel.anchor_top = 0.5
	menu_panel.anchor_bottom = 0.5
	menu_panel.offset_left = 72.0
	menu_panel.offset_right = 442.0
	menu_panel.offset_top = -235.0
	menu_panel.offset_bottom = 235.0
	menu_panel.add_theme_stylebox_override(&"panel", _make_style(Color(0.063, 0.071, 0.082, 0.92), Color(0.62, 0.106, 0.106, 0.90), 4))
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
	sub.text = "MANHATTAN QUARANTINE // DAY 18"
	sub.add_theme_font_size_override(&"font_size", 11)
	sub.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 0.95))
	vbox.add_child(sub)

	var title := Label.new()
	title.name = "GameTitleLabel"
	title.text = "BLACKLIGHT // PROTOTYPE"
	title.add_theme_font_size_override(&"font_size", 24)
	title.add_theme_color_override(&"font_color", Color(0.94, 0.95, 0.97, 1.0))
	vbox.add_child(title)

	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0.0, 2.0)
	rule.color = Color(0.769, 0.141, 0.141, 0.92)
	vbox.add_child(rule)

	var spacer := Control.new()
	spacer.custom_minimum_size = Vector2(0.0, 10.0)
	vbox.add_child(spacer)

	var new_btn := _make_menu_button("NewGameButton", "NEW GAME // CAMPAIGN")
	new_btn.pressed.connect(_on_new_game_pressed)
	vbox.add_child(new_btn)

	_continue_button = _make_menu_button("ContinueButton", "CONTINUE")
	_continue_button.pressed.connect(_on_continue_pressed)
	vbox.add_child(_continue_button)

	var roam_btn := _make_menu_button("FreeRoamButton", "FREE ROAM // MANHATTAN")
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
	_status_label.add_theme_font_size_override(&"font_size", 11)
	_status_label.add_theme_color_override(&"font_color", Color(0.65, 0.70, 0.76, 0.90))
	vbox.add_child(_status_label)

	# Controls Reference Overlay Panel.
	_controls_panel = PanelContainer.new()
	_controls_panel.name = "ControlsPanel"
	_controls_panel.visible = false
	_controls_panel.anchor_top = 0.5
	_controls_panel.anchor_bottom = 0.5
	_controls_panel.offset_left = 472.0
	_controls_panel.offset_right = 920.0
	_controls_panel.offset_top = -235.0
	_controls_panel.offset_bottom = 235.0
	_controls_panel.add_theme_stylebox_override(&"panel", _make_style(Color(0.055, 0.062, 0.072, 0.94), Color(0.36, 0.40, 0.46, 0.72), 2))
	root.add_child(_controls_panel)

	var cm := MarginContainer.new()
	cm.add_theme_constant_override(&"margin_left", 20)
	cm.add_theme_constant_override(&"margin_top", 18)
	cm.add_theme_constant_override(&"margin_right", 20)
	cm.add_theme_constant_override(&"margin_bottom", 18)
	_controls_panel.add_child(cm)

	var cv := VBoxContainer.new()
	cv.add_theme_constant_override(&"separation", 6)
	cm.add_child(cv)

	var c_title := Label.new()
	c_title.text = "TACTICAL CONTROLS"
	c_title.add_theme_font_size_override(&"font_size", 16)
	c_title.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 1.0))
	cv.add_child(c_title)

	var bindings := Label.new()
	bindings.text = (
		"WASD              Move / Omnidirectional Wall-Run\n"
		+ "SHIFT             Sprint / Wall-Sprint / Air Dash (2x)\n"
		+ "SPACE (Hold/Tap)  Charged Super-Jump / Toggle Glide\n"
		+ "LMB / RMB         Light Combo / Heavy Attack\n"
		+ "Q (Hold)          Biomass Power Wheel (Slow-Mo)\n"
		+ "1 - 5 / C         Quick Power Morph / Shield-Armor\n"
		+ "E / R             Grab & Hijack / Consume Target\n"
		+ "V / G             Toggle Disguise / Viral Vision\n"
		+ "F                 Ground Pound (Air) / Devastator\n"
		+ "TAB / MMB         Target Lock-On\n"
		+ "M / P             Evolution Upgrades / Pause Menu\n"
		+ "F3 / F4 / F6      Debug HUD / Comfort Mode / Gym"
	)
	bindings.add_theme_font_size_override(&"font_size", 12)
	bindings.add_theme_color_override(&"font_color", Color(0.84, 0.87, 0.91, 0.95))
	cv.add_child(bindings)


func _make_menu_button(btn_name: String, label_text: String) -> Button:
	var btn := Button.new()
	btn.name = btn_name
	btn.text = "  " + label_text
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.custom_minimum_size = Vector2(0.0, 40.0)
	btn.add_theme_stylebox_override(&"normal", _make_style(Color(0.085, 0.094, 0.11, 0.92), Color(0.36, 0.40, 0.46, 0.62), 2))
	btn.add_theme_stylebox_override(&"hover", _make_style(Color(0.28, 0.07, 0.08, 0.95), Color(0.769, 0.141, 0.141, 0.95), 3))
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
