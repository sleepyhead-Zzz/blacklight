class_name UpgradeMenuUI
extends CanvasLayer

## Tabbed Evolution Points (EP) Upgrade Shop.
## Loads strictly from UpgradeManager (or the identical export-safe .tres loader when isolated),
## guaranteeing 100% single-source parity with res://resources/upgrades/*.tres (18 upgrades).

signal upgrade_requested(upgrade_id: StringName)
signal menu_closed()
signal switch_to_web_requested()

const TAB_CATEGORIES: PackedStringArray = [
	"Movement",
	"Combat & Powers",
	"Health & Biomass",
	"Stealth & Consume",
	"Devastators",
]
const UPGRADES_DIR: String = UpgradeManager.UPGRADES_DIR

const COLOR_PANEL_BG := Color(0.06, 0.07, 0.09, 0.90)
const COLOR_SUBPANEL_BG := Color(0.042, 0.048, 0.062, 0.92)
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

var active_tab: String = "Movement"
var selected_upgrade_id: StringName = &""
var _all_upgrades: Array[UpgradeDefinition] = []
var _by_id: Dictionary = {}

var _panel: PanelContainer
var _ep_value_label: Label
var _tab_buttons: Dictionary = {}
var _list_container: VBoxContainer
var _detail_title: Label
var _detail_category: Label
var _detail_desc: Label
var _detail_cost: Label
var _detail_prereq: Label
var _detail_mods: Label
var _buy_button: Button
var _feedback_label: Label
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
	add_to_group(&"upgrade_menu_ui")
	_init_fonts()
	_load_upgrades()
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
		if GameEventBus.instance.ep_changed.is_connected(_on_ep_changed):
			GameEventBus.instance.ep_changed.disconnect(_on_ep_changed)
		if GameEventBus.instance.upgrade_purchased.is_connected(_on_upgrade_purchased):
			GameEventBus.instance.upgrade_purchased.disconnect(_on_upgrade_purchased)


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
	var bus: GameEventBus = GameEventBus.instance
	if bus == null:
		return
	if not bus.ep_changed.is_connected(_on_ep_changed):
		bus.ep_changed.connect(_on_ep_changed)
	if not bus.upgrade_purchased.is_connected(_on_upgrade_purchased):
		bus.upgrade_purchased.connect(_on_upgrade_purchased)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"upgrade_menu") and not event.is_echo():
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
	reload_upgrades()
	visible = true
	if pause_tree and get_tree() != null and not get_tree().paused:
		get_tree().paused = true
		_paused_by_menu = true
	if not was_visible:
		_previous_mouse_mode = _get_current_mouse_mode()
		_saved_mouse_mode = true
	_apply_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_feedback_label.text = ""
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
	for node: Node in tree.get_nodes_in_group(&"memory_web_ui"):
		if node is CanvasLayer and (node as CanvasLayer).visible and node.has_method("close_menu"):
			node.call("close_menu")
	for node: Node in tree.get_nodes_in_group(&"pause_menu_ui"):
		if node is CanvasLayer and (node as CanvasLayer).visible and node.has_method("close_pause"):
			node.call("close_pause")


func reload_upgrades() -> void:
	_load_upgrades()
	_refresh_view()


func get_upgrade_count() -> int:
	return _all_upgrades.size()


func get_all_upgrade_ids() -> Array[StringName]:
	var ids: Array[StringName] = []
	for u: UpgradeDefinition in _all_upgrades:
		ids.append(u.upgrade_id)
	return ids


func get_upgrades_for_tab(tab_name: String) -> Array[UpgradeDefinition]:
	var result: Array[UpgradeDefinition] = []
	for u: UpgradeDefinition in _all_upgrades:
		if _normalize_tab(String(u.category)) == tab_name:
			result.append(u)
	return result


func select_tab(tab_name: String) -> void:
	if not (tab_name in TAB_CATEGORIES):
		return
	active_tab = tab_name
	var items: Array[UpgradeDefinition] = get_upgrades_for_tab(active_tab)
	selected_upgrade_id = items[0].upgrade_id if not items.is_empty() else &""
	_refresh_view()


func select_upgrade(upgrade_id: StringName) -> void:
	if _by_id.has(upgrade_id):
		selected_upgrade_id = upgrade_id
		_refresh_view()


func can_purchase_upgrade(upgrade_id: StringName) -> Dictionary:
	if not _by_id.has(upgrade_id):
		return {"ok": false, "reason": "UNKNOWN UPGRADE"}
	var def: UpgradeDefinition = _by_id[upgrade_id] as UpgradeDefinition
	var gs: BlacklightGameState = BlacklightGameState.instance
	if gs == null:
		return {"ok": false, "reason": "GAMESTATE UNAVAILABLE"}
	if gs.has_upgrade(upgrade_id):
		return {"ok": false, "reason": "ALREADY OWNED"}
	for req: StringName in def.prerequisite_ids:
		if req != &"" and not gs.has_upgrade(req):
			var req_label: String = String(req).replace("_", " ").to_upper()
			if _by_id.has(req):
				req_label = (_by_id[req] as UpgradeDefinition).display_name.to_upper()
			return {"ok": false, "reason": "REQUIRES: %s" % req_label}
	if gs.ep < def.ep_cost:
		return {"ok": false, "reason": "NEED %d MORE EP" % (def.ep_cost - gs.ep)}
	return {"ok": true, "reason": "AVAILABLE"}


func try_purchase_upgrade(upgrade_id: StringName) -> bool:
	var check: Dictionary = can_purchase_upgrade(upgrade_id)
	if not bool(check["ok"]):
		if _feedback_label != null:
			_feedback_label.text = str(check["reason"])
			_feedback_label.add_theme_color_override(&"font_color", COLOR_BORDER_CRIMSON)
		return false

	upgrade_requested.emit(upgrade_id)
	var bus: GameEventBus = GameEventBus.instance
	if bus != null and bus.has_signal(&"upgrade_purchase_requested"):
		bus.emit_signal(&"upgrade_purchase_requested", upgrade_id)

	var purchased: bool = false
	var mgr: Node = _find_upgrade_manager()
	if mgr != null and mgr.has_method("purchase_upgrade"):
		purchased = bool(mgr.call("purchase_upgrade", upgrade_id))
	else:
		var def: UpgradeDefinition = _by_id[upgrade_id] as UpgradeDefinition
		var gs: BlacklightGameState = BlacklightGameState.instance
		if gs != null and gs.spend_ep(def.ep_cost):
			gs.unlock_upgrade(upgrade_id)
			if def.unlocks_power_id != &"":
				gs.unlock_power(def.unlocks_power_id)
			purchased = true

	if purchased:
		if _feedback_label != null:
			_feedback_label.text = "EVOLUTION ACQUIRED"
			_feedback_label.add_theme_color_override(&"font_color", COLOR_AMBER)
		_refresh_view()
	return purchased


func _find_upgrade_manager() -> Node:
	if UpgradeManager.instance != null and is_instance_valid(UpgradeManager.instance):
		return UpgradeManager.instance
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	var grouped: Array[Node] = tree.get_nodes_in_group(&"upgrade_manager")
	if not grouped.is_empty():
		return grouped[0]
	if tree.root != null:
		return tree.root.find_child("UpgradeManager", true, false)
	return null


func _load_upgrades() -> void:
	_all_upgrades.clear()
	_by_id.clear()

	# 1. Single-source from live UpgradeManager when present in the scene tree.
	var mgr: Node = _find_upgrade_manager()
	if mgr != null and mgr.has_method("get_all_upgrades"):
		var mgr_list_v: Variant = mgr.call("get_all_upgrades")
		if mgr_list_v is Array:
			for item: Variant in (mgr_list_v as Array):
				var ud: UpgradeDefinition = item as UpgradeDefinition
				if ud != null and ud.upgrade_id != &"" and not _by_id.has(ud.upgrade_id):
					_all_upgrades.append(ud)
					_by_id[ud.upgrade_id] = ud

	# 2. Export-safe .tres loader fallback (identical to UpgradeManager) for isolated UI scenes/tests.
	if _all_upgrades.is_empty():
		var paths: Array[String] = []
		var seen: Dictionary = {}
		var listed: PackedStringArray = ResourceLoader.list_directory(UPGRADES_DIR)
		for entry: String in listed:
			if entry.is_empty() or entry.ends_with("/") or entry.begins_with("."):
				continue
			var clean_name: String = entry.trim_suffix(".remap")
			if not clean_name.ends_with(".tres"):
				continue
			var full_path: String = "%s/%s" % [UPGRADES_DIR, clean_name]
			if not seen.has(full_path) and ResourceLoader.exists(full_path):
				seen[full_path] = true
				paths.append(full_path)

		if paths.is_empty():
			for fallback_path: String in UpgradeManager.FALLBACK_UPGRADE_PATHS:
				if not seen.has(fallback_path) and ResourceLoader.exists(fallback_path):
					seen[fallback_path] = true
					paths.append(fallback_path)

		paths.sort()
		for path: String in paths:
			var res: Resource = ResourceLoader.load(path)
			var ud: UpgradeDefinition = res as UpgradeDefinition
			if ud != null and ud.upgrade_id != &"" and not _by_id.has(ud.upgrade_id):
				_all_upgrades.append(ud)
				_by_id[ud.upgrade_id] = ud

	if (selected_upgrade_id == &"" or not _by_id.has(selected_upgrade_id)) and not _all_upgrades.is_empty():
		var first_items: Array[UpgradeDefinition] = get_upgrades_for_tab(active_tab)
		selected_upgrade_id = first_items[0].upgrade_id if not first_items.is_empty() else _all_upgrades[0].upgrade_id


static func _normalize_tab(raw_category: String) -> String:
	var low: String = raw_category.strip_edges().to_lower()
	if low.contains("move") or low.contains("parkour") or low.contains("locomotion"):
		return "Movement"
	if low.contains("devastator"):
		return "Devastators"
	if low.contains("stealth") or low.contains("disguise") or low.contains("consume"):
		return "Stealth & Consume"
	if low.contains("health") or low.contains("surviv") or low.contains("biomass") or low.contains("armor"):
		return "Health & Biomass"
	return "Combat & Powers"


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
		sb.shadow_color = Color(0.0, 0.0, 0.0, 0.56)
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


func _apply_tactical_button_theme(
	btn: Button,
	size_px: int = 12,
	is_active: bool = false,
	normal_border: Color = COLOR_BORDER_SLATE,
	normal_left_w: int = 2
) -> void:
	var n_bg: Color = COLOR_BTN_HOVER_BG if is_active else COLOR_BTN_NORMAL_BG
	var n_border: Color = COLOR_BORDER_CRIMSON if is_active else normal_border
	var n_left: int = 4 if is_active else normal_left_w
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
	root.name = "UpgradeRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var bg := ColorRect.new()
	bg.name = "DimBackdrop"
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.022, 0.026, 0.034, 0.84)
	root.add_child(bg)

	_panel = PanelContainer.new()
	_panel.name = "UpgradeWindow"
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -480.0
	_panel.offset_right = 480.0
	_panel.offset_top = -300.0
	_panel.offset_bottom = 300.0
	_panel.add_theme_stylebox_override(&"panel", _make_tactical_style(COLOR_PANEL_BG, COLOR_BORDER_CRIMSON, 4, 8, 0, 0, true))
	root.add_child(_panel)

	var outer_m := MarginContainer.new()
	outer_m.add_theme_constant_override(&"margin_left", 20)
	outer_m.add_theme_constant_override(&"margin_top", 16)
	outer_m.add_theme_constant_override(&"margin_right", 20)
	outer_m.add_theme_constant_override(&"margin_bottom", 16)
	_panel.add_child(outer_m)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 10)
	outer_m.add_child(vbox)

	# Header bar.
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override(&"separation", 10)
	vbox.add_child(hdr)

	var title := Label.new()
	title.name = "UpgradeHeaderTitle"
	title.text = "BLACKLIGHT // EVOLUTION UPGRADES"
	_style_label(title, 18, COLOR_TEXT, true)
	hdr.add_child(title)

	_ep_value_label = Label.new()
	_ep_value_label.name = "EpBalanceLabel"
	_ep_value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ep_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_style_label(_ep_value_label, 15, COLOR_AMBER, true)
	hdr.add_child(_ep_value_label)

	var web_btn := Button.new()
	web_btn.name = "WebTabButton"
	web_btn.text = "MEMORY WEB"
	_apply_tactical_button_theme(web_btn, 11, false)
	web_btn.pressed.connect(func() -> void: switch_to_web_requested.emit())
	hdr.add_child(web_btn)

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

	# Category tabs row.
	var tabs := HBoxContainer.new()
	tabs.name = "CategoryTabs"
	tabs.add_theme_constant_override(&"separation", 6)
	vbox.add_child(tabs)
	_tab_buttons.clear()
	for tab_name: String in TAB_CATEGORIES:
		var tb := Button.new()
		tb.name = "Tab_%s" % tab_name.replace(" ", "_").replace("&", "and")
		tb.text = tab_name.to_upper()
		tb.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tb.custom_minimum_size = Vector2(0.0, 34.0)
		_apply_tactical_button_theme(tb, 11, tab_name == active_tab)
		var cap_tab: String = tab_name
		tb.pressed.connect(func() -> void: select_tab(cap_tab))
		tabs.add_child(tb)
		_tab_buttons[tab_name] = tb

	# Main split: left scrollable upgrade list, right details & buy button.
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override(&"separation", 14)
	vbox.add_child(body)

	var list_frame := PanelContainer.new()
	list_frame.name = "UpgradeListFrame"
	list_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_frame.custom_minimum_size = Vector2(490.0, 0.0)
	list_frame.add_theme_stylebox_override(&"panel", _make_tactical_style(COLOR_SUBPANEL_BG, COLOR_BORDER_SLATE, 2, 6, 8, 8))
	body.add_child(list_frame)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	list_frame.add_child(scroll)

	_list_container = VBoxContainer.new()
	_list_container.name = "UpgradeList"
	_list_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_container.add_theme_constant_override(&"separation", 6)
	scroll.add_child(_list_container)

	var detail_panel := PanelContainer.new()
	detail_panel.name = "DetailInspector"
	detail_panel.custom_minimum_size = Vector2(370.0, 0.0)
	detail_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail_panel.add_theme_stylebox_override(&"panel", _make_tactical_style(COLOR_SUBPANEL_BG, COLOR_BORDER_CRIMSON, 3, 6, 0, 0))
	body.add_child(detail_panel)

	var dm := MarginContainer.new()
	dm.add_theme_constant_override(&"margin_left", 16)
	dm.add_theme_constant_override(&"margin_top", 14)
	dm.add_theme_constant_override(&"margin_right", 16)
	dm.add_theme_constant_override(&"margin_bottom", 14)
	detail_panel.add_child(dm)

	var dv := VBoxContainer.new()
	dv.add_theme_constant_override(&"separation", 8)
	dm.add_child(dv)

	_detail_category = Label.new()
	_style_label(_detail_category, 11, COLOR_AMBER, true)
	dv.add_child(_detail_category)

	_detail_title = Label.new()
	_detail_title.name = "DetailTitle"
	_detail_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_detail_title, 18, COLOR_TEXT, true)
	dv.add_child(_detail_title)

	var d_rule := ColorRect.new()
	d_rule.custom_minimum_size = Vector2(0.0, 1.0)
	d_rule.color = Color(0.78, 0.14, 0.14, 0.55)
	dv.add_child(d_rule)

	_detail_desc = Label.new()
	_detail_desc.name = "DetailDescription"
	_detail_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_detail_desc, 12, COLOR_SUBTEXT, false)
	dv.add_child(_detail_desc)

	_detail_cost = Label.new()
	_detail_cost.name = "DetailCost"
	_style_label(_detail_cost, 14, COLOR_AMBER, true)
	dv.add_child(_detail_cost)

	_detail_prereq = Label.new()
	_detail_prereq.name = "DetailPrereq"
	_detail_prereq.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_detail_prereq, 11, COLOR_SUBTEXT, false)
	dv.add_child(_detail_prereq)

	_detail_mods = Label.new()
	_detail_mods.name = "DetailModifiers"
	_detail_mods.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail_mods.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_style_label(_detail_mods, 11, Color(0.80, 0.85, 0.91, 0.94), false)
	dv.add_child(_detail_mods)

	_feedback_label = Label.new()
	_feedback_label.name = "FeedbackLabel"
	_style_label(_feedback_label, 11, COLOR_AMBER, true)
	dv.add_child(_feedback_label)

	_buy_button = Button.new()
	_buy_button.name = "PurchaseButton"
	_buy_button.custom_minimum_size = Vector2(0.0, 40.0)
	_buy_button.text = "PURCHASE UPGRADE"
	_apply_tactical_button_theme(_buy_button, 13, true)
	_buy_button.pressed.connect(func() -> void: try_purchase_upgrade(selected_upgrade_id))
	dv.add_child(_buy_button)


func _refresh_view() -> void:
	if _ep_value_label == null:
		return
	var ep_now: int = BlacklightGameState.instance.ep if BlacklightGameState.instance != null else 0
	_ep_value_label.text = "EVOLUTION POINTS: %d EP" % ep_now

	for t_key: Variant in _tab_buttons.keys():
		var t_name: String = str(t_key)
		var btn: Button = _tab_buttons[t_key] as Button
		_apply_tactical_button_theme(btn, 11, t_name == active_tab)

	for child: Node in _list_container.get_children():
		_list_container.remove_child(child)
		child.queue_free()

	var items: Array[UpgradeDefinition] = get_upgrades_for_tab(active_tab)
	var gs: BlacklightGameState = BlacklightGameState.instance
	for u: UpgradeDefinition in items:
		var owned: bool = gs != null and gs.has_upgrade(u.upgrade_id)
		var check: Dictionary = can_purchase_upgrade(u.upgrade_id)
		var status_str: String = "OWNED" if owned else ("BUY" if bool(check["ok"]) else "LOCKED")
		var btn := Button.new()
		btn.name = "UpgradeItem_%s" % String(u.upgrade_id)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(0.0, 42.0)
		btn.text = "%s   —   %d EP   [%s]" % [u.display_name, u.ep_cost, status_str]
		var is_current: bool = (u.upgrade_id == selected_upgrade_id)
		var item_border: Color = COLOR_AMBER if owned else COLOR_BORDER_SLATE
		_apply_tactical_button_theme(btn, 12, is_current, item_border, 3)
		var cap_id: StringName = u.upgrade_id
		btn.pressed.connect(func() -> void: select_upgrade(cap_id))
		_list_container.add_child(btn)

	_refresh_details()


func _refresh_details() -> void:
	if not _by_id.has(selected_upgrade_id):
		_detail_title.text = "SELECT AN EVOLUTION"
		_detail_desc.text = ""
		_detail_cost.text = ""
		_detail_prereq.text = ""
		_detail_mods.text = ""
		_buy_button.disabled = true
		return
	var u: UpgradeDefinition = _by_id[selected_upgrade_id] as UpgradeDefinition
	var check: Dictionary = can_purchase_upgrade(u.upgrade_id)
	_detail_category.text = String(u.category).to_upper()
	_detail_title.text = u.display_name.to_upper()
	_detail_desc.text = u.description
	_detail_cost.text = "COST: %d EP" % u.ep_cost

	if u.prerequisite_ids.is_empty():
		_detail_prereq.text = "PREREQUISITES: NONE"
	else:
		var req_names: Array[String] = []
		for r: StringName in u.prerequisite_ids:
			if _by_id.has(r):
				req_names.append((_by_id[r] as UpgradeDefinition).display_name.to_upper())
			else:
				req_names.append(String(r).replace("_", " ").to_upper())
		_detail_prereq.text = "PREREQUISITES: " + ", ".join(req_names)

	var mod_lines: Array[String] = []
	if u.unlocks_power_id != &"":
		mod_lines.append("UNLOCKS POWER: %s" % String(u.unlocks_power_id).to_upper())
	for k: Variant in u.stat_modifiers.keys():
		mod_lines.append("• %s: %s" % [str(k).replace("_", " ").to_upper(), str(u.stat_modifiers[k])])
	_detail_mods.text = "\n".join(mod_lines)

	var is_ok: bool = bool(check["ok"])
	_buy_button.disabled = not is_ok
	_buy_button.text = "PURCHASE (%d EP)" % u.ep_cost if is_ok else str(check["reason"])
	_apply_tactical_button_theme(_buy_button, 13, is_ok)


func _on_ep_changed(_current_ep: int, _delta_ep: int) -> void:
	if visible:
		_refresh_view()


func _on_upgrade_purchased(_upgrade_id: StringName) -> void:
	if visible:
		_refresh_view()
