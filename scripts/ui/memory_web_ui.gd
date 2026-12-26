class_name MemoryWebUI
extends CanvasLayer

## Interactive Memory Web neural node-graph viewer.
## Loads strictly from MemoryWebManager (or the identical export-safe .tres loader when
## isolated), guaranteeing 100% single-source parity with res://resources/memory_web/*.tres.

signal node_selected(node_id: StringName)
signal menu_closed()
signal switch_to_upgrades_requested()

const WEB_DIR: String = MemoryWebManager.DEFAULT_WEB_DIR

const COLOR_PANEL_BG := Color(0.06, 0.07, 0.09, 0.90)
const COLOR_SUBPANEL_BG := Color(0.040, 0.046, 0.060, 0.94)
const COLOR_BTN_NORMAL_BG := Color(0.078, 0.088, 0.108, 0.90)
const COLOR_BTN_HOVER_BG := Color(0.24, 0.055, 0.065, 0.94)
const COLOR_BTN_PRESSED_BG := Color(0.36, 0.075, 0.085, 0.96)
const COLOR_BTN_DISABLED_BG := Color(0.046, 0.052, 0.064, 0.68)
const COLOR_BORDER_SLATE := Color(0.32, 0.37, 0.44, 0.68)
const COLOR_BORDER_CRIMSON := Color(0.78, 0.14, 0.14, 0.92)
const COLOR_BORDER_DISABLED := Color(0.22, 0.25, 0.30, 0.42)
const COLOR_AMBER := Color(0.90, 0.66, 0.20, 1.0)
const COLOR_TEXT := Color(0.94, 0.96, 0.98, 1.0)
const COLOR_SUBTEXT := Color(0.76, 0.80, 0.86, 0.92)
const COLOR_MUTED := Color(0.54, 0.58, 0.64, 0.85)

var selected_node_id: StringName = &""
var _nodes: Array[WebNodeDefinition] = []
var _by_id: Dictionary = {}

var _progress_label: Label
var _graph_canvas: _WebGraphCanvas
var _dossier_status: Label
var _dossier_name: Label
var _dossier_role: Label
var _dossier_zone: Label
var _dossier_memory_title: Label
var _dossier_transcript: RichTextLabel
var _dossier_links: Label
var _paused_by_menu: bool = false
var _previous_mouse_mode: Input.MouseMode = Input.MOUSE_MODE_CAPTURED
var _saved_mouse_mode: bool = false
var _mouse_mode_getter: Callable = Callable()
var _mouse_mode_setter: Callable = Callable()
var _font_bold: FontVariation = null
var _font_reg: FontVariation = null


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	add_to_group(&"memory_web_ui")
	_init_fonts()
	_load_web_nodes()
	_build_ui()
	_connect_events()
	_refresh_view()


func _exit_tree() -> void:
	if _paused_by_menu and get_tree() != null:
		get_tree().paused = false
		_paused_by_menu = false
	if _saved_mouse_mode:
		_saved_mouse_mode = false
		_apply_mouse_mode(_previous_mouse_mode)
	if GameEventBus.instance != null:
		if GameEventBus.instance.web_node_unlocked.is_connected(_on_web_node_unlocked):
			GameEventBus.instance.web_node_unlocked.disconnect(_on_web_node_unlocked)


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
	if GameEventBus.instance != null and not GameEventBus.instance.web_node_unlocked.is_connected(_on_web_node_unlocked):
		GameEventBus.instance.web_node_unlocked.connect(_on_web_node_unlocked)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"memory_web") and not event.is_echo():
		if _is_main_menu_open():
			return
		if visible:
			close_menu()
		else:
			_close_conflicting_menus()
			open_menu()
		var vp: Viewport = get_viewport()
		if vp != null:
			vp.set_input_as_handled()
		return
	if visible and event is InputEventKey:
		var kev: InputEventKey = event as InputEventKey
		if kev.pressed and not kev.echo and kev.keycode == KEY_ESCAPE:
			close_menu()
			var vp_esc: Viewport = get_viewport()
			if vp_esc != null:
				vp_esc.set_input_as_handled()


func open_menu(pause_tree: bool = true) -> void:
	var was_visible: bool = visible
	_load_web_nodes()
	visible = true
	if pause_tree and get_tree() != null and not get_tree().paused:
		get_tree().paused = true
		_paused_by_menu = true
	if not was_visible:
		_previous_mouse_mode = _get_current_mouse_mode()
		_saved_mouse_mode = true
	_apply_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_refresh_view()


func close_menu() -> void:
	var was_visible: bool = visible
	visible = false
	if _paused_by_menu and get_tree() != null:
		get_tree().paused = false
		_paused_by_menu = false
	if was_visible or _saved_mouse_mode:
		_saved_mouse_mode = false
		_apply_mouse_mode(_previous_mouse_mode)
	menu_closed.emit()


func _get_current_mouse_mode() -> Input.MouseMode:
	if _mouse_mode_getter.is_valid():
		return _mouse_mode_getter.call() as Input.MouseMode
	return Input.get_mouse_mode()


func _apply_mouse_mode(mode: Input.MouseMode) -> void:
	if _mouse_mode_setter.is_valid():
		_mouse_mode_setter.call(mode)
		return
	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(mode)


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
	for node: Node in tree.get_nodes_in_group(&"upgrade_menu_ui"):
		if node is CanvasLayer and (node as CanvasLayer).visible and node.has_method("close_menu"):
			node.call("close_menu")
	for node: Node in tree.get_nodes_in_group(&"pause_menu_ui"):
		if node is CanvasLayer and (node as CanvasLayer).visible and node.has_method("close_pause"):
			node.call("close_pause")


func get_node_count() -> int:
	return _nodes.size()


func get_all_node_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for n: WebNodeDefinition in _nodes:
		ids.append(n.node_id)
	return ids


func get_unlocked_count() -> int:
	var count: int = 0
	for n: WebNodeDefinition in _nodes:
		if is_node_unlocked(n.node_id):
			count += 1
	return count


func is_node_unlocked(node_id: StringName) -> bool:
	if BlacklightGameState.instance == null:
		return false
	return node_id in BlacklightGameState.instance.unlocked_web_nodes


func select_node(node_id: StringName) -> void:
	if not _by_id.has(node_id):
		return
	selected_node_id = node_id
	_refresh_dossier()
	if _graph_canvas != null:
		_graph_canvas.queue_redraw()
	node_selected.emit(node_id)


func get_dossier_transcript_text() -> String:
	return _dossier_transcript.text if _dossier_transcript != null else ""


func get_dossier_status_text() -> String:
	return _dossier_status.text if _dossier_status != null else ""


func _find_web_manager() -> Node:
	if MemoryWebManager.instance != null and is_instance_valid(MemoryWebManager.instance):
		return MemoryWebManager.instance
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	var grouped: Array[Node] = tree.get_nodes_in_group("memory_web_manager")
	if not grouped.is_empty():
		return grouped[0]
	if tree.root != null:
		return tree.root.find_child("MemoryWebManager", true, false)
	return null


func _load_web_nodes() -> void:
	_nodes.clear()
	_by_id.clear()

	# 1. Single-source from live MemoryWebManager when present in the scene tree.
	var mgr: Node = _find_web_manager()
	if mgr != null and mgr.has_method("get_all_nodes"):
		var mgr_nodes_v: Variant = mgr.call("get_all_nodes")
		if mgr_nodes_v is Array:
			for item: Variant in (mgr_nodes_v as Array):
				var wn: WebNodeDefinition = item as WebNodeDefinition
				if wn != null and wn.node_id != &"" and not _by_id.has(wn.node_id):
					_nodes.append(wn)
					_by_id[wn.node_id] = wn

	# 2. Export-safe .tres loader fallback (identical to MemoryWebManager) for isolated UI scenes/tests.
	if _nodes.is_empty():
		var file_paths: Array[String] = []
		var seen: Dictionary = {}
		var listed: PackedStringArray = ResourceLoader.list_directory(WEB_DIR)
		for entry: String in listed:
			if entry.is_empty() or entry.ends_with("/") or entry.begins_with("."):
				continue
			var clean_name: String = entry.trim_suffix(".remap")
			if not clean_name.ends_with(".tres"):
				continue
			var full_path: String = "%s/%s" % [WEB_DIR, clean_name]
			if not seen.has(full_path) and ResourceLoader.exists(full_path):
				seen[full_path] = true
				file_paths.append(full_path)

		if file_paths.is_empty():
			for fallback_path: String in MemoryWebManager.FALLBACK_WEB_PATHS:
				if not seen.has(fallback_path) and ResourceLoader.exists(fallback_path):
					seen[fallback_path] = true
					file_paths.append(fallback_path)

		file_paths.sort()
		for path: String in file_paths:
			var res: Resource = ResourceLoader.load(path)
			var wn: WebNodeDefinition = res as WebNodeDefinition
			if wn != null and wn.node_id != &"" and not _by_id.has(wn.node_id):
				_nodes.append(wn)
				_by_id[wn.node_id] = wn

	if (selected_node_id == &"" or not _by_id.has(selected_node_id)) and not _nodes.is_empty():
		selected_node_id = _nodes[0].node_id


func _make_tactical_style(
	bg: Color,
	border: Color,
	left_w: int = 2,
	bevel: int = 6,
	pad_x: int = 12,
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


func _apply_tactical_button_theme(btn: Button, size_px: int = 11, is_active: bool = false) -> void:
	var n_bg: Color = COLOR_BTN_HOVER_BG if is_active else COLOR_BTN_NORMAL_BG
	var n_border: Color = COLOR_BORDER_CRIMSON if is_active else COLOR_BORDER_SLATE
	var n_left: int = 4 if is_active else 2
	btn.add_theme_stylebox_override(&"normal", _make_tactical_style(n_bg, n_border, n_left, 5, 12, 6))
	btn.add_theme_stylebox_override(&"hover", _make_tactical_style(COLOR_BTN_HOVER_BG, COLOR_BORDER_CRIMSON, 4, 5, 12, 6))
	btn.add_theme_stylebox_override(&"pressed", _make_tactical_style(COLOR_BTN_PRESSED_BG, COLOR_BORDER_CRIMSON, 4, 5, 12, 6))
	btn.add_theme_stylebox_override(&"focus", _make_tactical_style(COLOR_BTN_HOVER_BG, COLOR_BORDER_CRIMSON, 4, 5, 12, 6))
	btn.add_theme_stylebox_override(&"disabled", _make_tactical_style(COLOR_BTN_DISABLED_BG, COLOR_BORDER_DISABLED, 2, 5, 12, 6))
	if _font_bold != null:
		btn.add_theme_font_override(&"font", _font_bold)
	btn.add_theme_font_size_override(&"font_size", size_px)
	btn.add_theme_color_override(&"font_color", COLOR_TEXT)
	btn.add_theme_color_override(&"font_hover_color", Color(1.0, 1.0, 1.0, 1.0))
	btn.add_theme_color_override(&"font_pressed_color", Color(1.0, 0.94, 0.94, 1.0))
	btn.add_theme_color_override(&"font_focus_color", Color(1.0, 1.0, 1.0, 1.0))
	btn.add_theme_color_override(&"font_disabled_color", COLOR_MUTED)
	btn.focus_mode = Control.FOCUS_ALL


func _build_ui() -> void:
	var root := Control.new()
	root.name = "WebRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var bg := ColorRect.new()
	bg.name = "DimBackdrop"
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.020, 0.024, 0.032, 0.86)
	root.add_child(bg)

	var win := PanelContainer.new()
	win.name = "WebWindow"
	win.anchor_left = 0.5
	win.anchor_right = 0.5
	win.anchor_top = 0.5
	win.anchor_bottom = 0.5
	win.offset_left = -500.0
	win.offset_right = 500.0
	win.offset_top = -305.0
	win.offset_bottom = 305.0
	win.add_theme_stylebox_override(&"panel", _make_tactical_style(COLOR_PANEL_BG, COLOR_BORDER_CRIMSON, 4, 8, 0, 0, true))
	root.add_child(win)

	var m := MarginContainer.new()
	m.add_theme_constant_override(&"margin_left", 20)
	m.add_theme_constant_override(&"margin_top", 16)
	m.add_theme_constant_override(&"margin_right", 20)
	m.add_theme_constant_override(&"margin_bottom", 16)
	win.add_child(m)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 10)
	m.add_child(vbox)

	# Header.
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override(&"separation", 10)
	vbox.add_child(hdr)

	var title := Label.new()
	title.name = "WebHeaderTitle"
	title.text = "MEMORY WEB // NEURAL CONSPIRACY GRAPH"
	_style_label(title, 17, COLOR_TEXT, true)
	hdr.add_child(title)

	_progress_label = Label.new()
	_progress_label.name = "WebProgressLabel"
	_progress_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_progress_label, 13, COLOR_AMBER, true)
	hdr.add_child(_progress_label)

	var upg_btn := Button.new()
	upg_btn.name = "UpgradesTabButton"
	upg_btn.text = "UPGRADES"
	_apply_tactical_button_theme(upg_btn, 11, false)
	upg_btn.pressed.connect(func() -> void: switch_to_upgrades_requested.emit())
	hdr.add_child(upg_btn)

	var close_btn := Button.new()
	close_btn.name = "CloseButton"
	close_btn.text = "CLOSE [ESC]"
	_apply_tactical_button_theme(close_btn, 11, false)
	close_btn.pressed.connect(close_menu)
	hdr.add_child(close_btn)

	var rule := ColorRect.new()
	rule.custom_minimum_size = Vector2(0.0, 2.0)
	rule.color = COLOR_BORDER_CRIMSON
	vbox.add_child(rule)

	# Split: Left conspiracy graph canvas, Right intel dossier panel.
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override(&"separation", 14)
	vbox.add_child(body)

	var graph_frame := PanelContainer.new()
	graph_frame.name = "GraphFrame"
	graph_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	graph_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	graph_frame.add_theme_stylebox_override(&"panel", _make_tactical_style(Color(0.034, 0.038, 0.048, 0.95), COLOR_BORDER_SLATE, 2, 6, 4, 4))
	body.add_child(graph_frame)

	_graph_canvas = _WebGraphCanvas.new()
	_graph_canvas.name = "WebGraphCanvas"
	_graph_canvas.owner_ui = self
	_graph_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_graph_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	graph_frame.add_child(_graph_canvas)

	var dossier_panel := PanelContainer.new()
	dossier_panel.name = "DossierPanel"
	dossier_panel.custom_minimum_size = Vector2(356.0, 0.0)
	dossier_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dossier_panel.add_theme_stylebox_override(&"panel", _make_tactical_style(COLOR_SUBPANEL_BG, COLOR_BORDER_CRIMSON, 3, 6, 0, 0))
	body.add_child(dossier_panel)

	var dm := MarginContainer.new()
	dm.add_theme_constant_override(&"margin_left", 16)
	dm.add_theme_constant_override(&"margin_top", 14)
	dm.add_theme_constant_override(&"margin_right", 16)
	dm.add_theme_constant_override(&"margin_bottom", 14)
	dossier_panel.add_child(dm)

	var dv := VBoxContainer.new()
	dv.add_theme_constant_override(&"separation", 7)
	dm.add_child(dv)

	_dossier_status = Label.new()
	_dossier_status.name = "DossierStatusLabel"
	_style_label(_dossier_status, 11, COLOR_AMBER, true)
	dv.add_child(_dossier_status)

	_dossier_name = Label.new()
	_dossier_name.name = "DossierNameLabel"
	_dossier_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_dossier_name, 17, COLOR_TEXT, true)
	dv.add_child(_dossier_name)

	_dossier_role = Label.new()
	_dossier_role.name = "DossierRoleLabel"
	_dossier_role.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_dossier_role, 12, COLOR_SUBTEXT, false)
	dv.add_child(_dossier_role)

	_dossier_zone = Label.new()
	_dossier_zone.name = "DossierZoneLabel"
	_dossier_zone.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_dossier_zone, 11, COLOR_AMBER, true)
	dv.add_child(_dossier_zone)

	var d_rule := ColorRect.new()
	d_rule.custom_minimum_size = Vector2(0.0, 1.0)
	d_rule.color = Color(0.78, 0.14, 0.14, 0.55)
	dv.add_child(d_rule)

	_dossier_memory_title = Label.new()
	_dossier_memory_title.name = "MemoryTitleLabel"
	_dossier_memory_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_dossier_memory_title, 14, COLOR_BORDER_CRIMSON, true)
	dv.add_child(_dossier_memory_title)

	_dossier_transcript = RichTextLabel.new()
	_dossier_transcript.name = "MemoryTranscript"
	_dossier_transcript.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_dossier_transcript.fit_content = false
	if _font_reg != null:
		_dossier_transcript.add_theme_font_override(&"normal_font", _font_reg)
	_dossier_transcript.add_theme_font_size_override(&"normal_font_size", 12)
	_dossier_transcript.add_theme_color_override(&"default_color", Color(0.86, 0.89, 0.93, 0.96))
	dv.add_child(_dossier_transcript)

	_dossier_links = Label.new()
	_dossier_links.name = "DossierLinksLabel"
	_dossier_links.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_dossier_links, 10, COLOR_MUTED, false)
	dv.add_child(_dossier_links)


func _refresh_view() -> void:
	if _progress_label == null:
		return
	_progress_label.text = "%d / %d MEMORIES RECOVERED" % [get_unlocked_count(), _nodes.size()]
	_refresh_dossier()
	if _graph_canvas != null:
		_graph_canvas.queue_redraw()


func _refresh_dossier() -> void:
	if not _by_id.has(selected_node_id):
		return
	var wn: WebNodeDefinition = _by_id[selected_node_id] as WebNodeDefinition
	var unlocked: bool = is_node_unlocked(wn.node_id)
	var zone_str: String = String(wn.zone_id).replace("_", " ").to_upper()

	if unlocked:
		_dossier_status.text = "MEMORY RECOVERED // +%d EP" % wn.ep_bonus
		_dossier_status.add_theme_color_override(&"font_color", COLOR_AMBER)
		_dossier_name.text = wn.target_name.to_upper()
		_dossier_role.text = wn.target_role
		_dossier_zone.text = "SECTOR: %s" % zone_str
		_dossier_memory_title.text = wn.memory_title.to_upper()
		_dossier_transcript.text = wn.memory_transcript
	else:
		_dossier_status.text = "CLASSIFIED // TARGET UNCONSUMED"
		_dossier_status.add_theme_color_override(&"font_color", COLOR_BORDER_CRIMSON)
		_dossier_name.text = "UNKNOWN HVT [SILHOUETTE]"
		_dossier_role.text = "BIOMASS INTEL SEALED"
		_dossier_zone.text = "HUNT HINT: LOCATE & CONSUME HVT IN %s" % zone_str
		_dossier_memory_title.text = "MEMORY CORRUPTED"
		_dossier_transcript.text = "Track Aegis Division commanders or Helix BioCorp personnel marked with the HVT DNA reticle in %s. Consume the target to extract this outbreak memory." % zone_str

	var link_names: Array[String] = []
	for cid: StringName in wn.connected_ids:
		if _by_id.has(cid):
			var other: WebNodeDefinition = _by_id[cid] as WebNodeDefinition
			link_names.append(other.memory_title if is_node_unlocked(cid) else "[LOCKED NODE]")
	_dossier_links.text = "LINKED THREADS: " + (", ".join(link_names) if not link_names.is_empty() else "NONE")


func _on_web_node_unlocked(node_id: StringName, _memory_title: String) -> void:
	if _by_id.has(node_id):
		selected_node_id = node_id
	_refresh_view()


class _WebGraphCanvas extends Control:
	var owner_ui: MemoryWebUI

	func _gui_input(event: InputEvent) -> void:
		if owner_ui == null:
			return
		if event is InputEventMouseButton:
			var mb: InputEventMouseButton = event as InputEventMouseButton
			if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT:
				var best_id: StringName = &""
				var best_dist: float = 26.0
				for i: int in range(owner_ui._nodes.size()):
					var wn: WebNodeDefinition = owner_ui._nodes[i]
					var pt: Vector2 = _node_screen_pos(wn, i, owner_ui._nodes.size())
					var d: float = pt.distance_to(mb.position)
					if d < best_dist:
						best_dist = d
						best_id = wn.node_id
				if best_id != &"":
					owner_ui.select_node(best_id)

	func _node_screen_pos(wn: WebNodeDefinition, idx: int, total: int) -> Vector2:
		var gp: Vector2 = wn.graph_position
		if gp == Vector2.ZERO:
			var ang: float = (float(idx) / float(maxi(total, 1))) * TAU
			gp = Vector2(0.5 + cos(ang) * 0.36, 0.5 + sin(ang) * 0.36)
		elif gp.x > 1.2 or gp.y > 1.2:
			return Vector2(clampf(gp.x, 28.0, maxf(size.x - 28.0, 28.0)), clampf(gp.y, 28.0, maxf(size.y - 28.0, 28.0)))
		return Vector2(gp.x * size.x, gp.y * size.y)

	func _draw() -> void:
		if owner_ui == null or size.x < 10.0 or size.y < 10.0:
			return
		# Subtle tactical grid backdrop.
		var grid_col := Color(0.28, 0.33, 0.40, 0.12)
		var step_x: float = maxf(size.x / 10.0, 32.0)
		var step_y: float = maxf(size.y / 8.0, 32.0)
		var gx: float = step_x
		while gx < size.x:
			draw_line(Vector2(gx, 0.0), Vector2(gx, size.y), grid_col, 1.0, false)
			gx += step_x
		var gy: float = step_y
		while gy < size.y:
			draw_line(Vector2(0.0, gy), Vector2(size.x, gy), grid_col, 1.0, false)
			gy += step_y

		var nodes: Array[WebNodeDefinition] = owner_ui._nodes
		var total: int = nodes.size()
		var pos_map: Dictionary = {}
		for i: int in range(total):
			pos_map[nodes[i].node_id] = _node_screen_pos(nodes[i], i, total)

		# 1. Draw connecting neural conspiracy threads.
		var drawn_edges: Dictionary = {}
		for wn: WebNodeDefinition in nodes:
			var p0: Vector2 = pos_map[wn.node_id] as Vector2
			var u0: bool = owner_ui.is_node_unlocked(wn.node_id)
			for cid: StringName in wn.connected_ids:
				if not pos_map.has(cid):
					continue
				var edge_key: String = "%s|%s" % [String(wn.node_id), String(cid)] if String(wn.node_id) < String(cid) else "%s|%s" % [String(cid), String(wn.node_id)]
				if drawn_edges.has(edge_key):
					continue
				drawn_edges[edge_key] = true
				var p1: Vector2 = pos_map[cid] as Vector2
				var u1: bool = owner_ui.is_node_unlocked(cid)
				var line_col: Color = Color(0.78, 0.14, 0.14, 0.88) if (u0 and u1) else (Color(0.64, 0.28, 0.22, 0.56) if (u0 or u1) else Color(0.30, 0.35, 0.42, 0.44))
				draw_line(p0, p1, line_col, 2.2 if (u0 and u1) else 1.3, true)

		# 2. Draw node pins.
		var font: Font = owner_ui._font_bold if owner_ui._font_bold != null else ThemeDB.fallback_font
		for wn: WebNodeDefinition in nodes:
			var pt: Vector2 = pos_map[wn.node_id] as Vector2
			var unlocked: bool = owner_ui.is_node_unlocked(wn.node_id)
			var selected: bool = (wn.node_id == owner_ui.selected_node_id)
			var r: float = 15.5 if selected else 12.0
			var fill: Color = Color(0.66, 0.11, 0.12, 0.96) if unlocked else Color(0.09, 0.105, 0.13, 0.94)
			var ring: Color = Color(0.92, 0.68, 0.22, 1.0) if selected else (Color(0.88, 0.20, 0.20, 0.94) if unlocked else Color(0.38, 0.43, 0.50, 0.78))
			if selected:
				draw_circle(pt, r + 5.0, Color(0.78, 0.14, 0.14, 0.24))
			draw_circle(pt, r, fill)
			draw_arc(pt, r + 1.5, 0.0, TAU, 24, ring, 2.2 if selected else 1.4, true)
			if font != null:
				var glyph: String = "M" if unlocked else "?"
				var g_sz: Vector2 = font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_CENTER, -1, 11)
				draw_string(font, pt + Vector2(-g_sz.x * 0.5, 4.0), glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.95, 0.96, 0.98, 0.98))
