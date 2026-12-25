class_name UpgradeMenuUI
extends CanvasLayer

## Tabbed Prototype Evolution Points (EP) Upgrade Shop.
## Dynamically discovers UpgradeDefinition .tres files under res://resources/upgrades/
## (with a full 16-upgrade fallback catalog), validates prerequisites/EP, and purchases via
## UpgradeManager (if present) or BlacklightGameState + EventBus.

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
const UPGRADES_DIR: String = "res://resources/upgrades"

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


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_load_upgrades()
	_build_ui()
	_connect_events()
	_refresh_view()


func _exit_tree() -> void:
	if _paused_by_menu and get_tree() != null:
		get_tree().paused = false
		_paused_by_menu = false
	if GameEventBus.instance != null:
		if GameEventBus.instance.ep_changed.is_connected(_on_ep_changed):
			GameEventBus.instance.ep_changed.disconnect(_on_ep_changed)
		if GameEventBus.instance.upgrade_purchased.is_connected(_on_upgrade_purchased):
			GameEventBus.instance.upgrade_purchased.disconnect(_on_upgrade_purchased)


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
		if visible:
			close_menu()
		else:
			open_menu()
		get_viewport().set_input_as_handled()
		return
	if visible and event is InputEventKey:
		var kev: InputEventKey = event as InputEventKey
		if kev.pressed and not kev.echo and kev.keycode == KEY_ESCAPE:
			close_menu()
			get_viewport().set_input_as_handled()


func open_menu(pause_tree: bool = true) -> void:
	reload_upgrades()
	visible = true
	if pause_tree and get_tree() != null and not get_tree().paused:
		get_tree().paused = true
		_paused_by_menu = true
	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_feedback_label.text = ""
	_refresh_view()


func close_menu() -> void:
	visible = false
	if _paused_by_menu and get_tree() != null:
		get_tree().paused = false
		_paused_by_menu = false
	menu_closed.emit()


func reload_upgrades() -> void:
	_load_upgrades()
	_refresh_view()


func get_upgrade_count() -> int:
	return _all_upgrades.size()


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
		_refresh_details()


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
			return {"ok": false, "reason": "REQUIRES: %s" % String(req).replace("_", " ").to_upper()}
	if gs.ep < def.ep_cost:
		return {"ok": false, "reason": "NEED %d MORE EP" % (def.ep_cost - gs.ep)}
	return {"ok": true, "reason": "AVAILABLE"}


func try_purchase_upgrade(upgrade_id: StringName) -> bool:
	var check: Dictionary = can_purchase_upgrade(upgrade_id)
	if not bool(check["ok"]):
		if _feedback_label != null:
			_feedback_label.text = str(check["reason"])
			_feedback_label.add_theme_color_override(&"font_color", Color(0.769, 0.141, 0.141, 1.0))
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
		if bus != null:
			bus.sfx_requested.emit(&"ui_upgrade_unlock", Vector3.ZERO, 0.9)
		if _feedback_label != null:
			_feedback_label.text = "EVOLUTION ACQUIRED"
			_feedback_label.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 1.0))
		_refresh_view()
	return purchased


func _find_upgrade_manager() -> Node:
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
	if DirAccess.dir_exists_absolute(UPGRADES_DIR):
		var dir: DirAccess = DirAccess.open(UPGRADES_DIR)
		if dir != null:
			var files: Array[String] = []
			dir.list_dir_begin()
			var entry: String = dir.get_next()
			while not entry.is_empty():
				if not dir.current_is_dir() and entry.ends_with(".tres"):
					files.append("%s/%s" % [UPGRADES_DIR, entry])
				entry = dir.get_next()
			dir.list_dir_end()
			files.sort()
			for path: String in files:
				if ResourceLoader.exists(path):
					var res: Resource = ResourceLoader.load(path)
					if res is UpgradeDefinition:
						var ud: UpgradeDefinition = res as UpgradeDefinition
						if ud.upgrade_id != &"" and not _by_id.has(ud.upgrade_id):
							_all_upgrades.append(ud)
							_by_id[ud.upgrade_id] = ud
	if _all_upgrades.is_empty():
		_populate_default_catalog()
	if selected_upgrade_id == &"" and not _all_upgrades.is_empty():
		var first_items: Array[UpgradeDefinition] = get_upgrades_for_tab(active_tab)
		selected_upgrade_id = first_items[0].upgrade_id if not first_items.is_empty() else _all_upgrades[0].upgrade_id


func _populate_default_catalog() -> void:
	var specs: Array[Dictionary] = [
		{"id": &"sprint_boost_1", "cat": &"Movement", "name": "Sprint Speed Boost", "desc": "Increases ground & wall-run velocity by 15%.", "cost": 800, "req": [], "pwr": &"", "mods": {"sprint_speed_mult": 1.15}},
		{"id": &"super_jump_1", "cat": &"Movement", "name": "Charged Jump Apex+", "desc": "Extends charged super-jump vertical height by 25%.", "cost": 1000, "req": [], "pwr": &"", "mods": {"jump_height_mult": 1.25}},
		{"id": &"air_dash_3", "cat": &"Movement", "name": "Triple Air Dash", "desc": "Adds a 3rd midair biomass propulsion burst.", "cost": 1800, "req": [&"sprint_boost_1"], "pwr": &"", "mods": {"air_dash_max_charges": 3}},
		{"id": &"power_blade", "cat": &"Combat & Powers", "name": "Morph: Biomass Blade", "desc": "Unlocks the razor-edged arm blade with high armor pierce.", "cost": 1500, "req": [], "pwr": &"blade", "mods": {"armor_pierce": 0.75}},
		{"id": &"power_hammerfist", "cat": &"Combat & Powers", "name": "Morph: Hammerfist", "desc": "Unlocks massive maul fists built to crush APCs & Tanks.", "cost": 2200, "req": [], "pwr": &"hammerfist", "mods": {"vehicle_damage_mult": 1.8}},
		{"id": &"power_whipfist", "cat": &"Combat & Powers", "name": "Morph: Whipfist", "desc": "Unlocks long-range biomass lash for rooftops & helicopters.", "cost": 2000, "req": [], "pwr": &"whipfist", "mods": {"whip_range_m": 16.0}},
		{"id": &"power_musclemass", "cat": &"Combat & Powers", "name": "Morph: Musclemass", "desc": "Doubles melee strike impact & vehicle throw distance.", "cost": 1600, "req": [], "pwr": &"musclemass", "mods": {"throw_velocity_mult": 1.6}},
		{"id": &"power_shield", "cat": &"Health & Biomass", "name": "Morph: Biomass Shield", "desc": "Forms a frontal chitin barrier deflecting Blackwatch fire.", "cost": 1400, "req": [], "pwr": &"shield", "mods": {"damage_reduction": 0.45}},
		{"id": &"power_armor", "cat": &"Health & Biomass", "name": "Morph: Full Chitin Armor", "desc": "Encases Mercer in heavy obsidian armor plates.", "cost": 3200, "req": [&"power_shield"], "pwr": &"armor", "mods": {"damage_reduction": 0.65}},
		{"id": &"health_boost_1", "cat": &"Health & Biomass", "name": "Cellular Density I", "desc": "Raises maximum Biomass health by +40 HP.", "cost": 1000, "req": [], "pwr": &"", "mods": {"max_hp_bonus": 40.0}},
		{"id": &"critical_mass_1", "cat": &"Health & Biomass", "name": "Critical Mass Surge", "desc": "Increases Critical Mass gain from Consumes by +35%.", "cost": 1800, "req": [&"health_boost_1"], "pwr": &"", "mods": {"critical_mass_mult": 1.35}},
		{"id": &"stealth_consume_1", "cat": &"Stealth & Consume", "name": "Rapid Stealth Consume", "desc": "Reduces Consume duration by 35% with minimal noise.", "cost": 1200, "req": [], "pwr": &"", "mods": {"consume_speed_mult": 1.35}},
		{"id": &"disguise_mastery", "cat": &"Stealth & Consume", "name": "Blackwatch Protocol", "desc": "Slows suspicion buildup by 40% while wearing military cover.", "cost": 1600, "req": [&"stealth_consume_1"], "pwr": &"", "mods": {"suspicion_rate_mult": 0.6}},
		{"id": &"devastator_groundspike", "cat": &"Devastators", "name": "Groundspike Graveyard", "desc": "Erupts lethal jet-black obsidian spires around Mercer.", "cost": 2600, "req": [], "pwr": &"groundspike", "mods": {"devastator_radius_m": 16.0}},
		{"id": &"devastator_tendril", "cat": &"Devastators", "name": "Tendril Barrage", "desc": "Unleashes omnidirectional biomass lances shredding crowds.", "cost": 3000, "req": [&"devastator_groundspike"], "pwr": &"tendril_barrage", "mods": {"devastator_damage": 240.0}},
		{"id": &"devastator_critical_pain", "cat": &"Devastators", "name": "Critical Pain Beam", "desc": "Focused forward biomass lance obliterating armor & Hives.", "cost": 3600, "req": [&"devastator_tendril"], "pwr": &"critical_pain", "mods": {"devastator_armor_pierce": 1.0}},
	]
	for sp: Dictionary in specs:
		var ud := UpgradeDefinition.new()
		ud.upgrade_id = sp["id"] as StringName
		ud.category = sp["cat"] as StringName
		ud.display_name = str(sp["name"])
		ud.description = str(sp["desc"])
		ud.ep_cost = int(sp["cost"])
		var req_arr: Array[StringName] = []
		for r: Variant in (sp["req"] as Array):
			req_arr.append(r as StringName)
		ud.prerequisite_ids = req_arr
		ud.unlocks_power_id = sp["pwr"] as StringName
		ud.stat_modifiers = (sp["mods"] as Dictionary).duplicate(true)
		_all_upgrades.append(ud)
		_by_id[ud.upgrade_id] = ud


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


func _make_style(bg: Color, border: Color, left_w: int = 2) -> StyleBoxFlat:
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
	root.name = "UpgradeRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.03, 0.035, 0.042, 0.84)
	root.add_child(bg)

	_panel = PanelContainer.new()
	_panel.name = "UpgradeWindow"
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.anchor_top = 0.5
	_panel.anchor_bottom = 0.5
	_panel.offset_left = -460.0
	_panel.offset_right = 460.0
	_panel.offset_top = -290.0
	_panel.offset_bottom = 290.0
	_panel.add_theme_stylebox_override(&"panel", _make_style(Color(0.063, 0.071, 0.082, 0.94), Color(0.62, 0.106, 0.106, 0.85), 3))
	root.add_child(_panel)

	var outer_m := MarginContainer.new()
	outer_m.add_theme_constant_override(&"margin_left", 18)
	outer_m.add_theme_constant_override(&"margin_top", 14)
	outer_m.add_theme_constant_override(&"margin_right", 18)
	outer_m.add_theme_constant_override(&"margin_bottom", 14)
	_panel.add_child(outer_m)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 10)
	outer_m.add_child(vbox)

	# Header bar.
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override(&"separation", 10)
	vbox.add_child(hdr)

	var title := Label.new()
	title.text = "BLACKLIGHT // EVOLUTION UPGRADES"
	title.add_theme_font_size_override(&"font_size", 18)
	title.add_theme_color_override(&"font_color", Color(0.92, 0.94, 0.96, 1.0))
	hdr.add_child(title)

	_ep_value_label = Label.new()
	_ep_value_label.name = "EpBalanceLabel"
	_ep_value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_ep_value_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_ep_value_label.add_theme_font_size_override(&"font_size", 16)
	_ep_value_label.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 1.0))
	hdr.add_child(_ep_value_label)

	var web_btn := Button.new()
	web_btn.name = "WebTabButton"
	web_btn.text = "WEB OF INTRIGUE"
	web_btn.pressed.connect(func() -> void: switch_to_web_requested.emit())
	hdr.add_child(web_btn)

	var close_btn := Button.new()
	close_btn.name = "CloseButton"
	close_btn.text = "CLOSE [ESC]"
	close_btn.pressed.connect(close_menu)
	hdr.add_child(close_btn)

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
		var cap_tab: String = tab_name
		tb.pressed.connect(func() -> void: select_tab(cap_tab))
		tabs.add_child(tb)
		_tab_buttons[tab_name] = tb

	# Main split: left scrollable upgrade list, right details & buy button.
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override(&"separation", 14)
	vbox.add_child(body)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.custom_minimum_size = Vector2(470.0, 0.0)
	body.add_child(scroll)

	_list_container = VBoxContainer.new()
	_list_container.name = "UpgradeList"
	_list_container.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_container.add_theme_constant_override(&"separation", 6)
	scroll.add_child(_list_container)

	var detail_panel := PanelContainer.new()
	detail_panel.name = "DetailInspector"
	detail_panel.custom_minimum_size = Vector2(360.0, 0.0)
	detail_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	detail_panel.add_theme_stylebox_override(&"panel", _make_style(Color(0.045, 0.050, 0.060, 0.92), Color(0.32, 0.36, 0.42, 0.60), 2))
	body.add_child(detail_panel)

	var dm := MarginContainer.new()
	dm.add_theme_constant_override(&"margin_left", 14)
	dm.add_theme_constant_override(&"margin_top", 12)
	dm.add_theme_constant_override(&"margin_right", 14)
	dm.add_theme_constant_override(&"margin_bottom", 12)
	detail_panel.add_child(dm)

	var dv := VBoxContainer.new()
	dv.add_theme_constant_override(&"separation", 8)
	dm.add_child(dv)

	_detail_category = Label.new()
	_detail_category.add_theme_font_size_override(&"font_size", 11)
	_detail_category.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 0.95))
	dv.add_child(_detail_category)

	_detail_title = Label.new()
	_detail_title.name = "DetailTitle"
	_detail_title.add_theme_font_size_override(&"font_size", 18)
	_detail_title.add_theme_color_override(&"font_color", Color(0.94, 0.95, 0.97, 1.0))
	_detail_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	dv.add_child(_detail_title)

	_detail_desc = Label.new()
	_detail_desc.name = "DetailDescription"
	_detail_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_desc.add_theme_font_size_override(&"font_size", 12)
	_detail_desc.add_theme_color_override(&"font_color", Color(0.78, 0.81, 0.85, 0.95))
	dv.add_child(_detail_desc)

	_detail_cost = Label.new()
	_detail_cost.name = "DetailCost"
	_detail_cost.add_theme_font_size_override(&"font_size", 14)
	_detail_cost.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 1.0))
	dv.add_child(_detail_cost)

	_detail_prereq = Label.new()
	_detail_prereq.name = "DetailPrereq"
	_detail_prereq.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_prereq.add_theme_font_size_override(&"font_size", 11)
	_detail_prereq.add_theme_color_override(&"font_color", Color(0.64, 0.68, 0.74, 0.90))
	dv.add_child(_detail_prereq)

	_detail_mods = Label.new()
	_detail_mods.name = "DetailModifiers"
	_detail_mods.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_detail_mods.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_detail_mods.add_theme_font_size_override(&"font_size", 11)
	_detail_mods.add_theme_color_override(&"font_color", Color(0.72, 0.76, 0.82, 0.92))
	dv.add_child(_detail_mods)

	_feedback_label = Label.new()
	_feedback_label.name = "FeedbackLabel"
	_feedback_label.add_theme_font_size_override(&"font_size", 11)
	dv.add_child(_feedback_label)

	_buy_button = Button.new()
	_buy_button.name = "PurchaseButton"
	_buy_button.custom_minimum_size = Vector2(0.0, 38.0)
	_buy_button.text = "PURCHASE UPGRADE"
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
		var is_sel: bool = (t_name == active_tab)
		var border: Color = Color(0.769, 0.141, 0.141, 0.95) if is_sel else Color(0.30, 0.34, 0.40, 0.55)
		var fill: Color = Color(0.24, 0.07, 0.08, 0.92) if is_sel else Color(0.08, 0.09, 0.105, 0.88)
		btn.add_theme_stylebox_override(&"normal", _make_style(fill, border, 2))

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
		btn.text = "  %s   —   %d EP   [%s]" % [u.display_name, u.ep_cost, status_str]
		var is_current: bool = (u.upgrade_id == selected_upgrade_id)
		var accent: Color = Color(0.831, 0.604, 0.165, 0.95) if owned else (Color(0.769, 0.141, 0.141, 0.95) if is_current else Color(0.32, 0.36, 0.42, 0.55))
		btn.add_theme_stylebox_override(&"normal", _make_style(Color(0.085, 0.094, 0.11, 0.90), accent, 3))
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


func _on_ep_changed(_current_ep: int, _delta_ep: int) -> void:
	if visible:
		_refresh_view()


func _on_upgrade_purchased(_upgrade_id: StringName) -> void:
	if visible:
		_refresh_view()
