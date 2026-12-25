class_name WebOfIntrigueUI
extends CanvasLayer

## Interactive Prototype Web of Intrigue conspiracy node-graph viewer.
## Custom-drawn neural thread graph linking 12 outbreak memory targets from
## res://resources/web_of_intrigue/*.tres (or built-in 12-node fallback catalog).
## Unlocked targets expose full dossier + recovered memory transcript; locked nodes show
## classified silhouette + Manhattan hunting district hint.

signal node_selected(node_id: StringName)
signal menu_closed()
signal switch_to_upgrades_requested()

const WEB_DIR: String = "res://resources/web_of_intrigue"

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


func _ready() -> void:
	layer = 20
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_load_web_nodes()
	_build_ui()
	_connect_events()
	_refresh_view()


func _exit_tree() -> void:
	if _paused_by_menu and get_tree() != null:
		get_tree().paused = false
		_paused_by_menu = false
	if GameEventBus.instance != null:
		if GameEventBus.instance.web_node_unlocked.is_connected(_on_web_node_unlocked):
			GameEventBus.instance.web_node_unlocked.disconnect(_on_web_node_unlocked)


func _connect_events() -> void:
	if GameEventBus.instance != null and not GameEventBus.instance.web_node_unlocked.is_connected(_on_web_node_unlocked):
		GameEventBus.instance.web_node_unlocked.connect(_on_web_node_unlocked)


func _unhandled_input(event: InputEvent) -> void:
	if visible and event is InputEventKey:
		var kev: InputEventKey = event as InputEventKey
		if kev.pressed and not kev.echo and kev.keycode == KEY_ESCAPE:
			close_menu()
			get_viewport().set_input_as_handled()


func open_menu(pause_tree: bool = true) -> void:
	_load_web_nodes()
	visible = true
	if pause_tree and get_tree() != null and not get_tree().paused:
		get_tree().paused = true
		_paused_by_menu = true
	if DisplayServer.get_name() != "headless":
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_refresh_view()


func close_menu() -> void:
	visible = false
	if _paused_by_menu and get_tree() != null:
		get_tree().paused = false
		_paused_by_menu = false
	menu_closed.emit()


func get_node_count() -> int:
	return _nodes.size()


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


func _load_web_nodes() -> void:
	_nodes.clear()
	_by_id.clear()
	if DirAccess.dir_exists_absolute(WEB_DIR):
		var dir: DirAccess = DirAccess.open(WEB_DIR)
		if dir != null:
			var files: Array[String] = []
			dir.list_dir_begin()
			var entry: String = dir.get_next()
			while not entry.is_empty():
				if not dir.current_is_dir() and entry.ends_with(".tres"):
					files.append("%s/%s" % [WEB_DIR, entry])
				entry = dir.get_next()
			dir.list_dir_end()
			files.sort()
			for path: String in files:
				if ResourceLoader.exists(path):
					var res: Resource = ResourceLoader.load(path)
					if res is WebNodeDefinition:
						var wn: WebNodeDefinition = res as WebNodeDefinition
						if wn.node_id != &"" and not _by_id.has(wn.node_id):
							_nodes.append(wn)
							_by_id[wn.node_id] = wn

	if _nodes.is_empty():
		_populate_default_web_graph()
	if selected_node_id == &"" and not _nodes.is_empty():
		selected_node_id = _nodes[0].node_id


func _populate_default_web_graph() -> void:
	# Normalized graph_position coordinates in [0.08..0.92] x [0.12..0.88] forming a radial conspiracy web.
	var specs: Array[Dictionary] = [
		{"id": &"web_01_penn_station", "name": "Dr. Raymond McMullen (Aide)", "role": "Gentek Bio-Containment Tech", "title": "PENN STATION RELEASE", "text": "Mercer shattered the DX-1118 C vial on the concourse before Blackwatch marksmen opened fire. The virus rebuilt him from the morgue slab.", "links": [&"web_02_gentek_lab", &"web_03_morgue_breach"], "zone": &"midtown_yellow", "pos": Vector2(0.50, 0.50)},
		{"id": &"web_02_gentek_lab", "name": "Dr. Karen Parker (Contact)", "role": "Gentek Geneticist", "title": "BLACKLIGHT STRAIN SYNTHESIS", "text": "Gentek spliced the Hope, Idaho sample tenfold. Mercer wasn't a victim — he was lead researcher on Project Blacklight.", "links": [&"web_01_penn_station", &"web_04_hope_idaho", &"web_05_greene_containment"], "zone": &"midtown_green", "pos": Vector2(0.32, 0.34)},
		{"id": &"web_03_morgue_breach", "name": "Cpl. Vance", "role": "Blackwatch Morgue Detail", "title": "AUTOPSY ESCAPE", "text": "Two techs went in to prep the cadaver. Only blood came back through the blast doors. Code Red locked the basement.", "links": [&"web_01_penn_station", &"web_06_quarantine_order"], "zone": &"midtown_yellow", "pos": Vector2(0.68, 0.36)},
		{"id": &"web_04_hope_idaho", "name": "Col. Ian Taggart (Adjutant)", "role": "Blackwatch Archivist", "title": "OPERATION CARNIVAL // HOPE 1969", "text": "Blackwatch firebombed Hope, Idaho to bury the Redlight outbreak. One survivor — Elizabeth Greene — was shipped straight to Manhattan.", "links": [&"web_02_gentek_lab", &"web_05_greene_containment", &"web_09_redlight_origin"], "zone": &"blackwatch_base", "pos": Vector2(0.18, 0.22)},
		{"id": &"web_05_greene_containment", "name": "Capt. Cross (Intel Officer)", "role": "Blackwatch Special Projects", "title": "SUBJECT MOTHER", "text": "Greene's viral hive-mind responds to biomass proximity. Every hive spire in Harlem pulses in sync with her heartbeat.", "links": [&"web_02_gentek_lab", &"web_04_hope_idaho", &"web_08_hive_network"], "zone": &"harlem_red", "pos": Vector2(0.30, 0.66)},
		{"id": &"web_06_quarantine_order", "name": "Maj. Randall's Aide", "role": "Blackwatch Command Staff", "title": "MANHATTAN BRIDGE LOCKDOWN", "text": "Bridges and tunnels mined on Day 2. Any civilian breaching the perimeter is logged as vector-positive.", "links": [&"web_03_morgue_breach", &"web_07_viral_detectors", &"web_10_bloodtox_plan"], "zone": &"blackwatch_base", "pos": Vector2(0.80, 0.22)},
		{"id": &"web_07_viral_detectors", "name": "Sgt. Miller", "role": "Blackwatch Sensor Corps", "title": "VIRAL DETECTOR GRID", "text": "Bio-resonance gantries ping cellular drift inside military checkpoints — the only reliable counter to Mercer's disguise.", "links": [&"web_06_quarantine_order", &"web_11_strike_protocol"], "zone": &"blackwatch_base", "pos": Vector2(0.84, 0.52)},
		{"id": &"web_08_hive_network", "name": "Dr. Henrikson", "role": "Gentek Field Biologist", "title": "HUNTER GESTATION", "text": "Water towers and tenement cores incubate Hunter broods in under four hours. Smash the Hive heart to starve the district.", "links": [&"web_05_greene_containment", &"web_09_redlight_origin", &"web_12_apex_protocol"], "zone": &"harlem_red", "pos": Vector2(0.46, 0.82)},
		{"id": &"web_09_redlight_origin", "name": "Lt. Greer", "role": "Blackwatch Veteran", "title": "CARNIVAL II DOSSIER", "text": "Randall lost his left arm in Hope and swore Manhattan would burn before Redlight crossed the Hudson.", "links": [&"web_04_hope_idaho", &"web_08_hive_network"], "zone": &"harlem_red", "pos": Vector2(0.16, 0.58)},
		{"id": &"web_10_bloodtox_plan", "name": "Dr. Ellis", "role": "Gentek Chemical Warfare", "title": "BLOODTOX DEPLOYMENT", "text": "Aerosolized toxin lethal to infected tissue, pumped through subterranean steam vents to drive hives to the surface.", "links": [&"web_06_quarantine_order", &"web_11_strike_protocol"], "zone": &"midtown_yellow", "pos": Vector2(0.68, 0.66)},
		{"id": &"web_11_strike_protocol", "name": "Capt. Morales", "role": "Blackwatch Air Wing", "title": "APACHE & ABRAMS ESCALATION", "text": "Alert Level 4 scrambles Apache gunships from USS Reagan; Level 5 deploys Abrams armor columns into Midtown.", "links": [&"web_07_viral_detectors", &"web_10_bloodtox_plan", &"web_12_apex_protocol"], "zone": &"blackwatch_base", "pos": Vector2(0.80, 0.80)},
		{"id": &"web_12_apex_protocol", "name": "Blackwatch Command Uplink", "role": "High-Value Tactical Lead", "title": "SUPREME HUNTER ANOMALY", "text": "A parasitic apex strain has emerged from the core hive — capable of mimicking Mercer's own biomass weapons.", "links": [&"web_08_hive_network", &"web_11_strike_protocol"], "zone": &"harlem_red", "pos": Vector2(0.62, 0.86)},
	]
	for sp: Dictionary in specs:
		var wn := WebNodeDefinition.new()
		wn.node_id = sp["id"] as StringName
		wn.target_name = str(sp["name"])
		wn.target_role = str(sp["role"])
		wn.memory_title = str(sp["title"])
		wn.memory_transcript = str(sp["text"])
		var links: Array[StringName] = []
		for l: Variant in (sp["links"] as Array):
			links.append(l as StringName)
		wn.connected_ids = links
		wn.zone_id = sp["zone"] as StringName
		wn.graph_position = sp["pos"] as Vector2
		wn.ep_bonus = 1200
		_nodes.append(wn)
		_by_id[wn.node_id] = wn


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
	root.name = "WebRoot"
	root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(root)

	var bg := ColorRect.new()
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.color = Color(0.025, 0.028, 0.036, 0.86)
	root.add_child(bg)

	var win := PanelContainer.new()
	win.name = "WebWindow"
	win.anchor_left = 0.5
	win.anchor_right = 0.5
	win.anchor_top = 0.5
	win.anchor_bottom = 0.5
	win.offset_left = -490.0
	win.offset_right = 490.0
	win.offset_top = -300.0
	win.offset_bottom = 300.0
	win.add_theme_stylebox_override(&"panel", _make_style(Color(0.063, 0.071, 0.082, 0.94), Color(0.62, 0.106, 0.106, 0.88), 3))
	root.add_child(win)

	var m := MarginContainer.new()
	m.add_theme_constant_override(&"margin_left", 18)
	m.add_theme_constant_override(&"margin_top", 14)
	m.add_theme_constant_override(&"margin_right", 18)
	m.add_theme_constant_override(&"margin_bottom", 14)
	win.add_child(m)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override(&"separation", 10)
	m.add_child(vbox)

	# Header.
	var hdr := HBoxContainer.new()
	hdr.add_theme_constant_override(&"separation", 10)
	vbox.add_child(hdr)

	var title := Label.new()
	title.text = "WEB OF INTRIGUE // CONSPIRACY MEMORY GRAPH"
	title.add_theme_font_size_override(&"font_size", 17)
	title.add_theme_color_override(&"font_color", Color(0.93, 0.94, 0.96, 1.0))
	hdr.add_child(title)

	_progress_label = Label.new()
	_progress_label.name = "WebProgressLabel"
	_progress_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_progress_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_progress_label.add_theme_font_size_override(&"font_size", 13)
	_progress_label.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 1.0))
	hdr.add_child(_progress_label)

	var upg_btn := Button.new()
	upg_btn.text = "UPGRADES"
	upg_btn.pressed.connect(func() -> void: switch_to_upgrades_requested.emit())
	hdr.add_child(upg_btn)

	var close_btn := Button.new()
	close_btn.text = "CLOSE [ESC]"
	close_btn.pressed.connect(close_menu)
	hdr.add_child(close_btn)

	# Split: Left conspiracy graph canvas, Right intel dossier panel.
	var body := HBoxContainer.new()
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_theme_constant_override(&"separation", 14)
	vbox.add_child(body)

	var graph_frame := PanelContainer.new()
	graph_frame.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	graph_frame.size_flags_vertical = Control.SIZE_EXPAND_FILL
	graph_frame.add_theme_stylebox_override(&"panel", _make_style(Color(0.036, 0.040, 0.048, 0.96), Color(0.32, 0.36, 0.42, 0.55), 1))
	body.add_child(graph_frame)

	_graph_canvas = _WebGraphCanvas.new()
	_graph_canvas.name = "WebGraphCanvas"
	_graph_canvas.owner_ui = self
	_graph_canvas.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_graph_canvas.size_flags_vertical = Control.SIZE_EXPAND_FILL
	graph_frame.add_child(_graph_canvas)

	var dossier_panel := PanelContainer.new()
	dossier_panel.name = "DossierPanel"
	dossier_panel.custom_minimum_size = Vector2(340.0, 0.0)
	dossier_panel.size_flags_vertical = Control.SIZE_EXPAND_FILL
	dossier_panel.add_theme_stylebox_override(&"panel", _make_style(Color(0.048, 0.054, 0.064, 0.94), Color(0.62, 0.106, 0.106, 0.65), 2))
	body.add_child(dossier_panel)

	var dm := MarginContainer.new()
	dm.add_theme_constant_override(&"margin_left", 14)
	dm.add_theme_constant_override(&"margin_top", 12)
	dm.add_theme_constant_override(&"margin_right", 14)
	dm.add_theme_constant_override(&"margin_bottom", 12)
	dossier_panel.add_child(dm)

	var dv := VBoxContainer.new()
	dv.add_theme_constant_override(&"separation", 7)
	dm.add_child(dv)

	_dossier_status = Label.new()
	_dossier_status.name = "DossierStatusLabel"
	_dossier_status.add_theme_font_size_override(&"font_size", 11)
	dv.add_child(_dossier_status)

	_dossier_name = Label.new()
	_dossier_name.name = "DossierNameLabel"
	_dossier_name.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dossier_name.add_theme_font_size_override(&"font_size", 17)
	_dossier_name.add_theme_color_override(&"font_color", Color(0.94, 0.95, 0.97, 1.0))
	dv.add_child(_dossier_name)

	_dossier_role = Label.new()
	_dossier_role.name = "DossierRoleLabel"
	_dossier_role.add_theme_font_size_override(&"font_size", 12)
	_dossier_role.add_theme_color_override(&"font_color", Color(0.68, 0.72, 0.78, 0.92))
	dv.add_child(_dossier_role)

	_dossier_zone = Label.new()
	_dossier_zone.name = "DossierZoneLabel"
	_dossier_zone.add_theme_font_size_override(&"font_size", 11)
	_dossier_zone.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 0.95))
	dv.add_child(_dossier_zone)

	_dossier_memory_title = Label.new()
	_dossier_memory_title.name = "MemoryTitleLabel"
	_dossier_memory_title.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dossier_memory_title.add_theme_font_size_override(&"font_size", 14)
	_dossier_memory_title.add_theme_color_override(&"font_color", Color(0.769, 0.141, 0.141, 1.0))
	dv.add_child(_dossier_memory_title)

	_dossier_transcript = RichTextLabel.new()
	_dossier_transcript.name = "MemoryTranscript"
	_dossier_transcript.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_dossier_transcript.fit_content = false
	_dossier_transcript.add_theme_color_override(&"default_color", Color(0.84, 0.87, 0.90, 0.95))
	dv.add_child(_dossier_transcript)

	_dossier_links = Label.new()
	_dossier_links.name = "DossierLinksLabel"
	_dossier_links.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_dossier_links.add_theme_font_size_override(&"font_size", 10)
	_dossier_links.add_theme_color_override(&"font_color", Color(0.58, 0.63, 0.70, 0.90))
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
		_dossier_status.add_theme_color_override(&"font_color", Color(0.831, 0.604, 0.165, 1.0))
		_dossier_name.text = wn.target_name.to_upper()
		_dossier_role.text = wn.target_role
		_dossier_zone.text = "SECTOR: %s" % zone_str
		_dossier_memory_title.text = wn.memory_title.to_upper()
		_dossier_transcript.text = wn.memory_transcript
	else:
		_dossier_status.text = "CLASSIFIED // TARGET UNCONSUMED"
		_dossier_status.add_theme_color_override(&"font_color", Color(0.769, 0.141, 0.141, 0.95))
		_dossier_name.text = "UNKNOWN HVT [SILHOUETTE]"
		_dossier_role.text = "BIOMASS INTEL SEALED"
		_dossier_zone.text = "HUNT HINT: LOCATE & CONSUME HVT IN %s" % zone_str
		_dossier_memory_title.text = "MEMORY CORRUPTED"
		_dossier_transcript.text = "Track Blackwatch commanders or Gentek personnel marked with the HVT DNA reticle in %s. Consume the target to extract this outbreak memory." % zone_str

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
	var owner_ui: WebOfIntrigueUI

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
			# Support pixel-space coords gracefully by clamping into canvas.
			return Vector2(clampf(gp.x, 28.0, maxf(size.x - 28.0, 28.0)), clampf(gp.y, 28.0, maxf(size.y - 28.0, 28.0)))
		return Vector2(gp.x * size.x, gp.y * size.y)

	func _draw() -> void:
		if owner_ui == null or size.x < 10.0 or size.y < 10.0:
			return
		var nodes: Array[WebNodeDefinition] = owner_ui._nodes
		var total: int = nodes.size()
		var pos_map: Dictionary = {}
		for i: int in range(total):
			pos_map[nodes[i].node_id] = _node_screen_pos(nodes[i], i, total)

		# 1. Draw connecting conspiracy threads.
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
				var line_col: Color = Color(0.769, 0.141, 0.141, 0.82) if (u0 and u1) else (Color(0.62, 0.28, 0.22, 0.52) if (u0 or u1) else Color(0.28, 0.32, 0.38, 0.42))
				draw_line(p0, p1, line_col, 2.0 if (u0 and u1) else 1.2, true)

		# 2. Draw node pins.
		var font: Font = ThemeDB.fallback_font
		for wn: WebNodeDefinition in nodes:
			var pt: Vector2 = pos_map[wn.node_id] as Vector2
			var unlocked: bool = owner_ui.is_node_unlocked(wn.node_id)
			var selected: bool = (wn.node_id == owner_ui.selected_node_id)
			var r: float = 15.0 if selected else 12.0
			var fill: Color = Color(0.62, 0.106, 0.106, 0.95) if unlocked else Color(0.11, 0.125, 0.148, 0.94)
			var ring: Color = Color(0.92, 0.68, 0.22, 1.0) if selected else (Color(0.86, 0.22, 0.22, 0.92) if unlocked else Color(0.36, 0.40, 0.46, 0.72))
			draw_circle(pt, r, fill)
			draw_arc(pt, r + 1.5, 0.0, TAU, 24, ring, 2.2 if selected else 1.4, true)
			if font != null:
				var glyph: String = "M" if unlocked else "?"
				var g_sz: Vector2 = font.get_string_size(glyph, HORIZONTAL_ALIGNMENT_CENTER, -1, 11)
				draw_string(font, pt + Vector2(-g_sz.x * 0.5, 4.0), glyph, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.94, 0.95, 0.97, 0.95))
