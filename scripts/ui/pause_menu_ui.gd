class_name PauseMenuUI
extends CanvasLayer

## Prototype Pause & System Menu overlay.
## Opens via `pause_menu` (P) or open_pause(), pauses SceneTree cleanly, restores on Resume/Exit,
## and wires Resume, Upgrades, Web of Intrigue, Save/Load, Comfort Mode, Restart Mission, Quit to Title.

signal resume_requested()
signal open_upgrades_requested()
signal open_web_requested()
signal save_requested()
signal load_requested()
signal restart_mission_requested()
signal quit_to_title_requested()

const DEFAULT_SAVE_PATH: String = "user://saves/slot_0.json"

@export var save_path_override: String = ""

var is_paused_open: bool = false
var comfort_mode_enabled: bool = false

var _comfort_button: Button
var _status_label: Label
var _paused_tree_here: bool = false
var _previous_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_CAPTURED


func _ready() -> void:
	layer = 25
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_build_ui()
	_connect_events()
	if not tree_exiting.is_connected(_restore_pause_state):
		tree_exiting.connect(_restore_pause_state)


func _exit_tree() -> void:
	_restore_pause_state()
	if GameEventBus.instance != null:
		if GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
			GameEventBus.instance.comfort_mode_toggled.disconnect(_on_comfort_mode_toggled)


func _connect_events() -> void:
	if GameEventBus.instance != null and not GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
		GameEventBus.instance.comfort_mode_toggled.connect(_on_comfort_mode_toggled)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"pause_menu") and not event.is_echo():
		toggle_pause()
		get_viewport().set_input_as_handled()
		return
	if is_paused_open and event is InputEventKey:
		var kev: InputEventKey = event as InputEventKey
		if kev.pressed and not kev.echo and kev.keycode == KEY_ESCAPE:
			close_pause()
			get_viewport().set_input_as_handled()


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
		ok = bool(mgr.call("save_game", "slot_0"))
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
	_status_label.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 1.0) if ok else Color(0.769, 0.141, 0.141, 1.0))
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
	_status_label.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 1.0) if ok else Color(0.769, 0.141, 0.141, 1.0))
	return ok


func toggle_comfort_mode() -> void:
	comfort_mode_enabled = not comfort_mode_enabled
	_update_comfort_button_text()
	if GameEventBus.instance != null:
		GameEventBus.instance.comfort_mode_toggled.emit(comfort_mode_enabled)


func get_status_text() -> String:
	return _status_label.text if _status_label != null else ""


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


func _make_btn(btn_name: String, label_text: String) -> Button:
	var btn := Button.new()
	btn.name = btn_name
	btn.text = "  " + label_text
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.custom_minimum_size = Vector2(0.0, 36.0)
	btn.add_theme_stylebox_override(&"normal", _make_style(Color(0.085, 0.094, 0.11, 0.92), Color(0.36, 0.40, 0.46, 0.60), 2))
	btn.add_theme_stylebox_override(&"hover", _make_style(Color(0.28, 0.07, 0.08, 0.95), Color(0.769, 0.141, 0.141, 0.95), 3))
	return btn


func _build_ui() -> void:
	var root := Control.new()
	root.name = "PauseRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var backdrop := ColorRect.new()
	backdrop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	backdrop.color = Color(0.028, 0.032, 0.040, 0.76)
	root.add_child(backdrop)

	var panel := PanelContainer.new()
	panel.name = "PausePanel"
	panel.anchor_left = 0.5
	panel.anchor_right = 0.5
	panel.anchor_top = 0.5
	panel.anchor_bottom = 0.5
	panel.offset_left = -180.0
	panel.offset_right = 180.0
	panel.offset_top = -238.0
	panel.offset_bottom = 238.0
	panel.add_theme_stylebox_override(&"panel", _make_style(Color(0.063, 0.071, 0.082, 0.94), Color(0.62, 0.106, 0.106, 0.90), 3))
	root.add_child(panel)

	var m := MarginContainer.new()
	m.add_theme_constant_override(&"margin_left", 20)
	m.add_theme_constant_override(&"margin_top", 18)
	m.add_theme_constant_override(&"margin_right", 20)
	m.add_theme_constant_override(&"margin_bottom", 18)
	panel.add_child(m)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 8)
	m.add_child(vbox)

	var title := Label.new()
	title.text = "PAUSED // BLACKLIGHT"
	title.add_theme_font_size_override(&"font_size", 18)
	title.add_theme_color_override(&"font_color", Color(0.94, 0.95, 0.97, 1.0))
	vbox.add_child(title)

	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0.0, 2.0)
	rule.color = Color(0.769, 0.141, 0.141, 0.90)
	vbox.add_child(rule)

	var b_resume := _make_btn("ResumeButton", "RESUME")
	b_resume.pressed.connect(close_pause)
	vbox.add_child(b_resume)

	var b_upgrades := _make_btn("UpgradesButton", "EVOLUTION UPGRADES")
	b_upgrades.pressed.connect(func() -> void: open_upgrades_requested.emit())
	vbox.add_child(b_upgrades)

	var b_web := _make_btn("WebButton", "WEB OF INTRIGUE")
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
	_status_label.add_theme_font_size_override(&"font_size", 11)
	vbox.add_child(_status_label)


func _on_comfort_mode_toggled(enabled: bool) -> void:
	comfort_mode_enabled = enabled
	_update_comfort_button_text()


func _update_comfort_button_text() -> void:
	if _comfort_button != null:
		_comfort_button.text = "  COMFORT MODE: %s" % ("ON" if comfort_mode_enabled else "OFF")
