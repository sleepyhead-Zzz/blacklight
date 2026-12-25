class_name MinimapRadar
extends Control

## Authentic Prototype (2009) Bottom-Left Circular Tactical Street Minimap + Attached Disguise/Alert Shutter Eye.
## - Renders real Manhattan streets, sidewalks, district territories, and building footprints clipped to circle.
## - Tracks real vehicles (Tank/APC/Apache), Blackwatch/Infected/Hunters/Civilians, Hives, Military Bases & HVTs
##   with Prototype awareness coloring (white unaware / amber suspicious / crimson hostile) & elevation carets.
## - Welds the iconic Prototype Disguise & Alert Shutter Dial cleanly onto the upper-right radar bezel.

@export var radar_range_meters: float = 105.0
@export var radar_diameter: float = 162.0
@export var elevation_threshold_meters: float = 6.0

const COLOR_MAP_BG := Color(0.042, 0.048, 0.060, 0.84)
const COLOR_MAP_CORE := Color(0.070, 0.080, 0.096, 0.24)
const COLOR_ROAD := Color(0.28, 0.31, 0.36, 0.78)
const COLOR_ROAD_EDGE := Color(0.56, 0.61, 0.68, 0.30)
const COLOR_SIDEWALK := Color(0.18, 0.20, 0.24, 0.52)
const COLOR_BUILDING_FILL := Color(0.078, 0.090, 0.110, 0.92)
const COLOR_BUILDING_RIM := Color(0.48, 0.53, 0.60, 0.46)
const COLOR_RIM_OUTER := Color(0.014, 0.018, 0.024, 0.88)
const COLOR_RIM_METAL := Color(0.74, 0.79, 0.86, 0.34)
const COLOR_RIM_INNER := Color(0.14, 0.17, 0.22, 0.75)

const COLOR_PLAYER := Color(0.97, 0.98, 1.0, 0.99)
const COLOR_UNAWARE := Color(0.84, 0.88, 0.94, 0.94)
const COLOR_SUSPICIOUS := Color(0.94, 0.70, 0.18, 0.98)
const COLOR_HOSTILE := Color(0.90, 0.16, 0.16, 0.98)
const COLOR_BLACKWATCH_BASE := Color(0.32, 0.58, 0.86, 0.98)
const COLOR_INFECTED := Color(0.86, 0.14, 0.16, 0.96)
const COLOR_CIVILIAN := Color(0.72, 0.76, 0.82, 0.42)
const COLOR_HIVE := Color(0.82, 0.10, 0.12, 0.98)
const COLOR_MISSION := Color(0.96, 0.72, 0.20, 1.0)
const COLOR_HVT := Color(0.98, 0.66, 0.18, 1.0)
const COLOR_EVADE_BLUE := Color(0.34, 0.74, 0.98, 0.96)

const CLIP_SIDES: int = 28

var player_world_pos: Vector3 = Vector3.ZERO
var player_yaw_rad: float = 0.0
var zone_type: StringName = &"yellow_quarantine"
var alert_level: int = 0
var is_disguised: bool = false
var stealth_state: StringName = &"clear"
var suspicion_ratio: float = 0.0
var evasion_progress: float = 0.0
var comfort_mode: bool = false
var has_mission_marker: bool = false
var mission_marker_pos: Vector3 = Vector3.ZERO
var custom_blips: Array[Dictionary] = []

var _pulse_time: float = 0.0
var _cached_scene_blips: Array[Dictionary] = []
var _cached_vehicle_blips: Array[Dictionary] = []
var _scan_accumulator: float = 0.0
var _geometry_loaded: bool = false
var _map_buildings: Array[Dictionary] = []
var _map_districts: Array[Dictionary] = []
var _avenue_half_width: float = 12.0
var _sidewalk_width: float = 5.5
var _cross_street_z: float = 54.0
var _cross_road_half_width: float = 9.0
var _north_font: FontVariation = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	var w: float = radar_diameter + 52.0
	var h: float = radar_diameter + 24.0
	custom_minimum_size = Vector2(w, h)
	size = Vector2(w, h)
	if ThemeDB.fallback_font != null:
		_north_font = FontVariation.new()
		_north_font.base_font = ThemeDB.fallback_font
		_north_font.variation_embolden = 0.35
	_refresh_map_geometry()
	_refresh_scene_blips()
	queue_redraw()


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	_pulse_time += dt
	_sync_camera_yaw()
	_scan_accumulator += dt
	if _scan_accumulator >= 0.14:
		_scan_accumulator = 0.0
		if not _geometry_loaded:
			_refresh_map_geometry()
		_refresh_scene_blips()
	queue_redraw()


func _sync_camera_yaw() -> void:
	var vp: Viewport = get_viewport()
	if vp == null:
		return
	var cam: Camera3D = vp.get_camera_3d()
	if cam != null:
		var fwd: Vector3 = -cam.global_transform.basis.z
		player_yaw_rad = atan2(-fwd.x, -fwd.z)


static func compute_relative_vehicle_heading(player_yaw: float, vehicle_yaw: float) -> Vector2:
	# World forward XZ for yaw=atan2(-fwd.x,-fwd.z) is (-sin(yaw), -cos(yaw)).
	# Rotating into heading-up radar space gives (sin(player_yaw - vehicle_yaw), -cos(player_yaw - vehicle_yaw)).
	var rel: float = player_yaw - vehicle_yaw
	return Vector2(sin(rel), -cos(rel))


func set_player_pose(world_pos: Vector3, yaw_rad: float) -> void:
	player_world_pos = world_pos
	player_yaw_rad = yaw_rad
	queue_redraw()


func set_zone_type(new_zone_type: StringName) -> void:
	zone_type = new_zone_type
	queue_redraw()


func set_alert_level(level: int) -> void:
	alert_level = clampi(level, 0, 5)
	queue_redraw()


func set_disguise_state(disguised: bool, new_stealth: StringName, suspicion: float = 0.0, evasion: float = 0.0) -> void:
	is_disguised = disguised
	stealth_state = new_stealth
	suspicion_ratio = clampf(suspicion, 0.0, 1.0)
	evasion_progress = clampf(evasion, 0.0, 1.0)
	queue_redraw()


func set_comfort_mode(enabled: bool) -> void:
	comfort_mode = enabled
	queue_redraw()


func set_mission_marker(world_pos: Vector3, active: bool = true) -> void:
	mission_marker_pos = world_pos
	has_mission_marker = active
	queue_redraw()


func set_custom_blips(blips: Array[Dictionary]) -> void:
	custom_blips = blips.duplicate(true)
	queue_redraw()


func set_map_geometry_override(buildings: Array[Dictionary], ave_hw: float = 12.0, cross_z: float = 54.0, cross_hw: float = 9.0) -> void:
	_map_buildings = buildings.duplicate(true)
	_avenue_half_width = ave_hw
	_cross_street_z = cross_z
	_cross_road_half_width = cross_hw
	_geometry_loaded = true
	queue_redraw()


func get_rendered_blip_count() -> int:
	return _cached_scene_blips.size() + _cached_vehicle_blips.size() + custom_blips.size() + (1 if has_mission_marker else 0)


func get_building_count() -> int:
	return _map_buildings.size()


func get_vehicle_blip_count() -> int:
	return _cached_vehicle_blips.size()


func get_shutter_state() -> StringName:
	if stealth_state == &"evading" and alert_level > 0:
		return &"evading"
	if alert_level >= 2 or stealth_state == &"compromised":
		return &"compromised"
	if alert_level == 1 or stealth_state == &"suspicious" or suspicion_ratio > 0.01:
		return &"suspicious"
	if is_disguised:
		return &"disguised"
	return &"clear"


func _refresh_map_geometry() -> void:
	var tree: SceneTree = get_tree()
	if tree == null:
		return

	_map_buildings.clear()
	_map_districts.clear()

	# 1. Preferred SSOT: ManhattanCityBuilder in group "city_map_source".
	var sources: Array[Node] = tree.get_nodes_in_group(&"city_map_source")
	for src: Node in sources:
		if src != null and is_instance_valid(src) and src.has_method(&"get_minimap_layout"):
			var layout_v: Variant = src.call(&"get_minimap_layout")
			if layout_v is Dictionary:
				var layout: Dictionary = layout_v as Dictionary
				_avenue_half_width = float(layout.get("avenue_half_width", 12.0))
				_sidewalk_width = float(layout.get("sidewalk_width", 5.5))
				_cross_street_z = float(layout.get("cross_street_z", 54.0))
				_cross_road_half_width = float(layout.get("cross_road_half_width", 9.0))
				var bldgs_v: Variant = layout.get("buildings", [])
				if bldgs_v is Array:
					for item: Variant in (bldgs_v as Array):
						if item is Dictionary:
							_map_buildings.append(item as Dictionary)
				if not _map_buildings.is_empty():
					_geometry_loaded = true
					break

	# 2. Fallback: inspect top-level $Buildings StaticBody3D boxes if scene has buildings without builder.
	if _map_buildings.is_empty() and tree.current_scene != null:
		var b_root: Node = tree.current_scene.get_node_or_null("Buildings")
		if b_root != null:
			for child: Node in b_root.get_children():
				if not (child is StaticBody3D):
					continue
				var sb: StaticBody3D = child as StaticBody3D
				# Only take base tier footprints (skip upper setback tiers ending in _T1/_T2).
				if sb.name.ends_with("_T1") or sb.name.ends_with("_T2"):
					continue
				var col: CollisionShape3D = sb.get_node_or_null("CollisionShape3D") as CollisionShape3D
				if col != null and col.shape is BoxShape3D:
					var bs: Vector3 = (col.shape as BoxShape3D).size
					var gp: Vector3 = sb.global_position
					_map_buildings.append({
						"rect": Rect2(gp.x - bs.x * 0.5, gp.z - bs.z * 0.5, bs.x, bs.z),
						"height": bs.y,
						"zone_z": gp.z,
					})
			if not _map_buildings.is_empty():
				_geometry_loaded = true

	# 3. District territory bounds from DistrictManager if active.
	if DistrictManager.instance != null:
		for cfg: DistrictConfig in DistrictManager.instance.districts:
			if cfg != null:
				_map_districts.append({
					"bounds": cfg.bounds,
					"zone_type": cfg.zone_type,
				})


func _refresh_scene_blips() -> void:
	_cached_scene_blips.clear()
	_cached_vehicle_blips.clear()
	var tree: SceneTree = get_tree()
	if tree == null:
		return

	_sync_camera_yaw()

	var max_r_sq: float = radar_range_meters * radar_range_meters

	# 1. AI Actors with Prototype awareness state (white unaware -> amber suspicious -> red hostile).
	for node: Node in tree.get_nodes_in_group(&"ai_actor"):
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		var n3: Node3D = node as Node3D
		if n3.has_method(&"is_dead") and bool(n3.call(&"is_dead")):
			continue
		var delta_xz := Vector2(n3.global_position.x - player_world_pos.x, n3.global_position.z - player_world_pos.z)
		if delta_xz.length_squared() > max_r_sq:
			continue
		var faction: StringName = &"civilian"
		if n3.has_method(&"get_faction"):
			faction = StringName(str(n3.call(&"get_faction")))
		var is_hvt: bool = n3.is_in_group(&"web_target") or (n3.get(&"is_commander") == true)
		var kind: StringName = &"hvt" if is_hvt else faction
		if kind == &"infected":
			var stats_v: Variant = n3.get(&"stats")
			if stats_v != null and StringName(str(stats_v.get(&"archetype_id"))) == &"hunter_brawler":
				kind = &"hunter"
		var awareness: StringName = _resolve_actor_awareness(n3, faction)
		_cached_scene_blips.append({
			"pos": n3.global_position,
			"kind": kind,
			"awareness": awareness,
			"dy": n3.global_position.y - player_world_pos.y,
		})

	# 2. Military Vehicles (Tank, APC, Apache Heli); exclude all civilian traffic cars.
	for node: Node in tree.get_nodes_in_group(&"vehicle"):
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		var v3: Node3D = node as Node3D
		if v3.has_method(&"is_dead") and bool(v3.call(&"is_dead")):
			continue
		var piloted: bool = false
		if v3.has_method(&"is_player_piloted"):
			piloted = bool(v3.call(&"is_player_piloted"))
		else:
			var p_v: Variant = v3.get(&"is_player_piloted")
			if p_v is bool:
				piloted = p_v as bool
		if piloted:
			continue
		if v3.is_in_group(&"traffic_car"):
			continue
		if v3.has_method(&"get_faction") and StringName(str(v3.call(&"get_faction"))) == &"civilian":
			continue
		var vtype: StringName = StringName(str(v3.get(&"vehicle_type")))
		if vtype == &"civilian_car" or vtype == &"civilian_traffic_car" or vtype == &"traffic_car":
			continue
		var delta_xz := Vector2(v3.global_position.x - player_world_pos.x, v3.global_position.z - player_world_pos.z)
		var is_heli: bool = String(vtype).contains("heli")
		if not is_heli and delta_xz.length_squared() > max_r_sq:
			continue
		var v_fwd: Vector3 = -v3.global_transform.basis.z
		var v_yaw: float = atan2(-v_fwd.x, -v_fwd.z)
		var awareness: StringName = _resolve_vehicle_awareness()
		_cached_vehicle_blips.append({
			"pos": v3.global_position,
			"kind": vtype,
			"yaw": v_yaw,
			"awareness": awareness,
			"clamp": is_heli and alert_level >= 3,
			"dy": v3.global_position.y - player_world_pos.y,
		})

	# 3. Landmarks (Infected Hives & Military Bases — always clamped to rim).
	for node: Node in tree.get_nodes_in_group(&"hive"):
		if node is Node3D and is_instance_valid(node):
			var h3: Node3D = node as Node3D
			if h3.has_method(&"is_dead") and bool(h3.call(&"is_dead")):
				continue
			_cached_scene_blips.append({
				"pos": h3.global_position,
				"kind": &"hive",
				"clamp": true,
				"dy": 0.0,
			})

	for node: Node in tree.get_nodes_in_group(&"military_base"):
		if node is Node3D and is_instance_valid(node):
			var b3: Node3D = node as Node3D
			if b3.has_method(&"is_dead") and bool(b3.call(&"is_dead")):
				continue
			_cached_scene_blips.append({
				"pos": b3.global_position,
				"kind": &"military_base",
				"clamp": true,
				"dy": 0.0,
			})


func _resolve_actor_awareness(actor: Node3D, faction: StringName) -> StringName:
	if faction == &"infected":
		return &"hostile"
	if faction != &"blackwatch":
		return &"unaware"
	var perc: Node = actor.get_node_or_null("AiPerception")
	if perc != null:
		var tgt_v: Variant = perc.get(&"current_target")
		if tgt_v is Node and is_instance_valid(tgt_v as Node):
			var tgt_n: Node = tgt_v as Node
			if tgt_n.is_in_group(&"player") or tgt_n is Player:
				return &"hostile"
		if perc.get(&"has_threat") == true:
			return &"suspicious"
	if alert_level >= 2 or stealth_state == &"compromised":
		return &"hostile"
	if alert_level == 1 or stealth_state == &"suspicious" or suspicion_ratio > 0.05:
		return &"suspicious"
	return &"unaware"


func _resolve_vehicle_awareness() -> StringName:
	if alert_level >= 2 or stealth_state == &"compromised":
		return &"hostile"
	if alert_level == 1 or stealth_state == &"suspicious" or suspicion_ratio > 0.05:
		return &"suspicious"
	return &"unaware"


func _awareness_color(awareness: StringName) -> Color:
	match awareness:
		&"hostile":
			return COLOR_HOSTILE
		&"suspicious":
			return COLOR_SUSPICIOUS
		_:
			return COLOR_UNAWARE


func _get_radar_center() -> Vector2:
	var r: float = radar_diameter * 0.5
	return Vector2(r + 8.0, size.y - r - 8.0)


func _world_xz_to_radar_point(wx: float, wz: float, center: Vector2, radius: float) -> Vector2:
	var dx: float = wx - player_world_pos.x
	var dz: float = wz - player_world_pos.z
	var cos_y: float = cos(player_yaw_rad)
	var sin_y: float = sin(player_yaw_rad)
	var rx: float = dx * cos_y - dz * sin_y
	var ry: float = dx * sin_y + dz * cos_y
	return center + Vector2(rx, ry) * (radius / maxf(radar_range_meters, 1.0))


func _world_rect_to_radar_poly(rect: Rect2, center: Vector2, radius: float) -> PackedVector2Array:
	return PackedVector2Array([
		_world_xz_to_radar_point(rect.position.x, rect.position.y, center, radius),
		_world_xz_to_radar_point(rect.end.x, rect.position.y, center, radius),
		_world_xz_to_radar_point(rect.end.x, rect.end.y, center, radius),
		_world_xz_to_radar_point(rect.position.x, rect.end.y, center, radius),
	])


func _clip_polygon_to_circle(poly: PackedVector2Array, center: Vector2, radius: float) -> PackedVector2Array:
	if poly.size() < 3:
		return PackedVector2Array()
	var current: Array[Vector2] = []
	for pt: Vector2 in poly:
		current.append(pt)
	var r_in: float = radius * cos(PI / float(CLIP_SIDES))
	for side_i: int in range(CLIP_SIDES):
		if current.size() < 3:
			return PackedVector2Array()
		var ang: float = float(side_i) * (TAU / float(CLIP_SIDES))
		var normal := Vector2(cos(ang), sin(ang))
		var next_poly: Array[Vector2] = []
		var count: int = current.size()
		var prev_pt: Vector2 = current[count - 1]
		var prev_d: float = (prev_pt - center).dot(normal) - r_in
		var prev_in: bool = prev_d <= 0.0
		for j: int in range(count):
			var cur_pt: Vector2 = current[j]
			var cur_d: float = (cur_pt - center).dot(normal) - r_in
			var cur_in: bool = cur_d <= 0.0
			if cur_in != prev_in:
				var denom: float = prev_d - cur_d
				if absf(denom) > 0.00001:
					var t: float = prev_d / denom
					next_poly.append(prev_pt.lerp(cur_pt, clampf(t, 0.0, 1.0)))
			if cur_in:
				next_poly.append(cur_pt)
			prev_pt = cur_pt
			prev_d = cur_d
			prev_in = cur_in
		current = next_poly
	if current.size() < 3:
		return PackedVector2Array()
	var out := PackedVector2Array()
	for pt: Vector2 in current:
		out.append(pt)
	return out


func _world_to_radar(world_pos: Vector3, radius: float, clamp_to_edge: bool) -> Dictionary:
	var dx: float = world_pos.x - player_world_pos.x
	var dz: float = world_pos.z - player_world_pos.z
	var cos_y: float = cos(player_yaw_rad)
	var sin_y: float = sin(player_yaw_rad)
	var rx: float = dx * cos_y - dz * sin_y
	var ry: float = dx * sin_y + dz * cos_y
	var norm: Vector2 = Vector2(rx, ry) / maxf(radar_range_meters, 1.0)
	var len_n: float = norm.length()
	var clamped: bool = false
	if len_n > 0.90:
		if not clamp_to_edge:
			return {"visible": false, "offset": Vector2.ZERO, "clamped": false}
		norm = norm / len_n * 0.90
		clamped = true
	return {"visible": true, "offset": norm * radius, "clamped": clamped}


func _draw() -> void:
	var radius: float = radar_diameter * 0.5 - 4.0
	if radius <= 12.0:
		return
	var center: Vector2 = _get_radar_center()
	var clip_r: float = radius - 2.2

	# 1. Soft exterior drop shadow so dark smoked glass sits cleanly on daylight tarmac.
	draw_circle(center + Vector2(0.0, 2.0), radius + 5.0, Color(0.0, 0.0, 0.0, 0.14))
	draw_circle(center + Vector2(0.0, 1.0), radius + 2.5, Color(0.0, 0.0, 0.0, 0.24))

	# 2. Dark obsidian tactical map disc.
	draw_circle(center, radius, COLOR_MAP_BG)
	draw_circle(center, radius * 0.64, COLOR_MAP_CORE)

	# 3. Territory infection / district washes (real Rect2 bounds clipped inside circle).
	_draw_district_washes(center, clip_r)

	# 4. Real Manhattan street network (avenue, sidewalks, N/S cross-streets) clipped to circle.
	_draw_manhattan_roads(center, clip_r)

	# 5. Real Manhattan building footprints rotated heading-up & clipped to circle.
	_draw_manhattan_buildings(center, clip_r)

	# 6. Subtle forward camera FOV cone + faint single range ring (clean Prototype 1 tactical look).
	_draw_vision_wedge(center, clip_r)
	draw_arc(center, radius * 0.55, 0.0, TAU, 48, Color(0.76, 0.82, 0.90, 0.10), 0.8, true)

	# 7. Brushed gunmetal tactical bezel + alert pulse ring.
	draw_arc(center, radius + 1.0, 0.0, TAU, 64, COLOR_RIM_OUTER, 2.2, true)
	draw_arc(center, radius - 0.6, 0.0, TAU, 64, COLOR_RIM_METAL, 1.2, true)
	draw_arc(center, radius - 2.2, 0.0, TAU, 64, COLOR_RIM_INNER, 1.2, true)
	# Subtle upper-left glass specular highlight.
	draw_arc(center, radius - 1.2, -2.55, -1.15, 20, Color(0.95, 0.97, 1.0, 0.22), 1.0, true)

	var shutter_state: StringName = get_shutter_state()
	if shutter_state == &"suspicious":
		draw_arc(center, radius + 2.4, 0.0, TAU, 56, Color(0.92, 0.68, 0.18, 0.50), 1.8, true)
	elif shutter_state == &"evading":
		draw_arc(center, radius + 2.4, 0.0, TAU, 56, Color(0.34, 0.74, 0.98, 0.58), 1.9, true)
	elif shutter_state == &"compromised":
		var pulse_wave: float = 0.0 if comfort_mode else (0.5 + 0.5 * sin(_pulse_time * (3.6 + float(alert_level) * 0.6)))
		var alert_col := Color(0.90, 0.14, 0.15, 0.46 + pulse_wave * 0.42)
		draw_arc(center, radius + 2.6, 0.0, TAU, 64, alert_col, 2.4, true)

	# 8. Render AI / Landmark / Custom blips.
	var all_blips: Array[Dictionary] = []
	all_blips.append_array(_cached_scene_blips)
	all_blips.append_array(custom_blips)
	for blip: Dictionary in all_blips:
		var pos_v: Variant = blip.get("pos", Vector3.ZERO)
		if not (pos_v is Vector3):
			continue
		var kind: StringName = StringName(str(blip.get("kind", "civilian")))
		var awareness: StringName = StringName(str(blip.get("awareness", "hostile" if kind == &"infected" else "unaware")))
		var clamp_edge: bool = bool(blip.get("clamp", false))
		var dy: float = float(blip.get("dy", 0.0))
		var mapped: Dictionary = _world_to_radar(pos_v as Vector3, radius, clamp_edge)
		if not bool(mapped["visible"]):
			continue
		var pt: Vector2 = center + (mapped["offset"] as Vector2)
		_draw_blip(pt, kind, awareness, dy)

	# 9. Render Military Vehicle silhouettes (Tank, APC, Apache Heli).
	for vblip: Dictionary in _cached_vehicle_blips:
		var pos_v: Variant = vblip.get("pos", Vector3.ZERO)
		if not (pos_v is Vector3):
			continue
		var vtype: StringName = StringName(str(vblip.get("kind", "blackwatch_apc")))
		var v_yaw: float = float(vblip.get("yaw", 0.0))
		var awareness: StringName = StringName(str(vblip.get("awareness", "unaware")))
		var clamp_edge: bool = bool(vblip.get("clamp", false))
		var dy: float = float(vblip.get("dy", 0.0))
		var mapped: Dictionary = _world_to_radar(pos_v as Vector3, radius, clamp_edge)
		if not bool(mapped["visible"]):
			continue
		var pt: Vector2 = center + (mapped["offset"] as Vector2)
		_draw_vehicle_blip(pt, vtype, compute_relative_vehicle_heading(player_yaw_rad, v_yaw), awareness, dy)

	# 10. Mission objective marker (always clamped to perimeter if distant).
	if has_mission_marker:
		var m_mapped: Dictionary = _world_to_radar(mission_marker_pos, radius, true)
		if bool(m_mapped["visible"]):
			var m_pt: Vector2 = center + (m_mapped["offset"] as Vector2)
			var m_scale: float = 5.2 + (0.0 if comfort_mode else sin(_pulse_time * 4.0) * 0.7)
			_draw_diamond(m_pt, m_scale + 1.5, Color(0.02, 0.02, 0.03, 0.88))
			_draw_diamond(m_pt, m_scale, COLOR_MISSION)
			_draw_diamond(m_pt, m_scale * 0.42, Color(1.0, 0.96, 0.82, 0.95))
			draw_arc(m_pt, m_scale + 2.8, 0.0, TAU, 18, Color(COLOR_MISSION.r, COLOR_MISSION.g, COLOR_MISSION.b, 0.50), 1.1, true)

	# 11. Rotating North compass pip on outer rim.
	var cos_y: float = cos(player_yaw_rad)
	var sin_y: float = sin(player_yaw_rad)
	var north_dir := Vector2(sin_y, -cos_y)
	var north_pt: Vector2 = center + north_dir * (radius + 0.5)
	draw_circle(north_pt, 6.2, Color(0.024, 0.030, 0.040, 0.94))
	draw_arc(north_pt, 6.2, 0.0, TAU, 16, Color(0.84, 0.88, 0.94, 0.52), 1.0, true)
	var n_font: Font = _north_font if _north_font != null else ThemeDB.fallback_font
	if n_font != null:
		var n_sz: Vector2 = n_font.get_string_size("N", HORIZONTAL_ALIGNMENT_CENTER, -1, 8)
		draw_string(n_font, north_pt + Vector2(-n_sz.x * 0.5, 3.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(0.96, 0.97, 0.99, 0.96))

	# 12. Player center crisp white directional arrowhead.
	var chevron_shadow := PackedVector2Array([
		center + Vector2(0.0, -7.8),
		center + Vector2(5.4, 5.2),
		center + Vector2(0.0, 2.5),
		center + Vector2(-5.4, 5.2),
	])
	draw_colored_polygon(chevron_shadow, Color(0.0, 0.0, 0.0, 0.72))
	var chevron := PackedVector2Array([
		center + Vector2(0.0, -6.5),
		center + Vector2(4.4, 4.3),
		center + Vector2(0.0, 1.8),
		center + Vector2(-4.4, 4.3),
	])
	draw_colored_polygon(chevron, COLOR_PLAYER)

	# 13. Welded Prototype 1 Disguise & Alert Shutter Eye Ring on upper-right bezel!
	_draw_attached_shutter_dial(center, radius, shutter_state)


func _draw_district_washes(center: Vector2, clip_r: float) -> void:
	if not _map_districts.is_empty():
		for d: Dictionary in _map_districts:
			var b_v: Variant = d.get("bounds", Rect2())
			if not (b_v is Rect2):
				continue
			var zt: StringName = StringName(str(d.get("zone_type", "yellow_quarantine")))
			var wash: Color
			if zt == &"red_infected":
				wash = Color(0.62, 0.08, 0.09, 0.17)
			elif zt == &"green_civilian":
				wash = Color(0.18, 0.36, 0.24, 0.10)
			else:
				continue
			var clipped: PackedVector2Array = _clip_polygon_to_circle(_world_rect_to_radar_poly(b_v as Rect2, center, clip_r), center, clip_r)
			if clipped.size() >= 3:
				draw_colored_polygon(clipped, wash)
	else:
		# Fallback red zone territory north of z = -cross_street_z.
		var red_rect := Rect2(-220.0, -240.0, 440.0, 240.0 - _cross_street_z)
		var red_poly: PackedVector2Array = _clip_polygon_to_circle(_world_rect_to_radar_poly(red_rect, center, clip_r), center, clip_r)
		if red_poly.size() >= 3:
			draw_colored_polygon(red_poly, Color(0.62, 0.08, 0.09, 0.15))


func _draw_manhattan_roads(center: Vector2, clip_r: float) -> void:
	var ave_hw: float = _avenue_half_width
	var sw: float = _sidewalk_width
	var cz: float = _cross_street_z
	var chw: float = _cross_road_half_width

	# Sidewalk shoulders along main avenue.
	var sw_rects: Array[Rect2] = [
		Rect2(-(ave_hw + sw), -260.0, sw, 520.0),
		Rect2(ave_hw, -260.0, sw, 520.0),
	]
	for sr: Rect2 in sw_rects:
		var sp: PackedVector2Array = _clip_polygon_to_circle(_world_rect_to_radar_poly(sr, center, clip_r), center, clip_r)
		if sp.size() >= 3:
			draw_colored_polygon(sp, COLOR_SIDEWALK)

	# Asphalt roads: Central N-S Avenue + North/South E-W Cross Streets.
	var road_rects: Array[Rect2] = [
		Rect2(-ave_hw, -260.0, ave_hw * 2.0, 520.0),
		Rect2(-260.0, -cz - chw, 520.0, chw * 2.0),
		Rect2(-260.0, cz - chw, 520.0, chw * 2.0),
	]
	for rr: Rect2 in road_rects:
		var rp: PackedVector2Array = _clip_polygon_to_circle(_world_rect_to_radar_poly(rr, center, clip_r), center, clip_r)
		if rp.size() >= 3:
			draw_colored_polygon(rp, COLOR_ROAD)

	# Crisp curb hairlines along main avenue edges.
	var curb_x_vals: PackedFloat32Array = PackedFloat32Array([-ave_hw, ave_hw])
	for cx_w: float in curb_x_vals:
		var p0: Vector2 = _world_xz_to_radar_point(cx_w, -220.0, center, clip_r)
		var p1: Vector2 = _world_xz_to_radar_point(cx_w, 220.0, center, clip_r)
		_draw_clipped_segment(center, clip_r, p0, p1, COLOR_ROAD_EDGE)

	# Subtle dashed avenue centerline.
	var dash_step: float = 14.0
	var z_start: float = floor((player_world_pos.z - radar_range_meters) / dash_step) * dash_step
	var z_end: float = player_world_pos.z + radar_range_meters
	var z_cur: float = z_start
	while z_cur < z_end:
		var dp0: Vector2 = _world_xz_to_radar_point(0.0, z_cur, center, clip_r)
		var dp1: Vector2 = _world_xz_to_radar_point(0.0, z_cur + 6.0, center, clip_r)
		_draw_clipped_segment(center, clip_r, dp0, dp1, Color(0.84, 0.78, 0.56, 0.22))
		z_cur += dash_step


func _draw_manhattan_buildings(center: Vector2, clip_r: float) -> void:
	for bldg: Dictionary in _map_buildings:
		var rect_v: Variant = bldg.get("rect", null)
		if not (rect_v is Rect2):
			continue
		var br: Rect2 = rect_v as Rect2
		var b_center: Vector2 = br.get_center()
		var dist_sq: float = Vector2(b_center.x - player_world_pos.x, b_center.y - player_world_pos.z).length_squared()
		var cull_r: float = radar_range_meters + maxf(br.size.x, br.size.y)
		if dist_sq > cull_r * cull_r:
			continue
		var clipped: PackedVector2Array = _clip_polygon_to_circle(_world_rect_to_radar_poly(br, center, clip_r), center, clip_r)
		if clipped.size() < 3:
			continue
		draw_colored_polygon(clipped, COLOR_BUILDING_FILL)
		var outline: PackedVector2Array = clipped.duplicate()
		outline.append(clipped[0])
		draw_polyline(outline, COLOR_BUILDING_RIM, 1.0, true)


func _draw_vision_wedge(center: Vector2, radius: float) -> void:
	var half_angle: float = deg_to_rad(30.0)
	var base_angle: float = -PI * 0.5
	var bands: Array[Array] = [
		[0.0, 0.30, 0.11],
		[0.30, 0.58, 0.06],
	]
	for band: Array in bands:
		var r0: float = radius * float(band[0])
		var r1: float = radius * float(band[1])
		var alpha: float = float(band[2])
		var poly := PackedVector2Array()
		var segs: int = 8
		for s: int in range(segs + 1):
			var a: float = lerpf(base_angle - half_angle, base_angle + half_angle, float(s) / float(segs))
			poly.append(center + Vector2(cos(a), sin(a)) * r1)
		if r0 <= 0.01:
			poly.append(center)
		else:
			for s: int in range(segs, -1, -1):
				var a: float = lerpf(base_angle - half_angle, base_angle + half_angle, float(s) / float(segs))
				poly.append(center + Vector2(cos(a), sin(a)) * r0)
		draw_colored_polygon(poly, Color(0.86, 0.91, 0.96, alpha))


func _draw_attached_shutter_dial(radar_center: Vector2, radar_radius: float, state: StringName) -> void:
	# Prototype 1 iconic Disguise / Alert Shutter welded onto upper-right bezel of minimap.
	var anchor_ang: float = deg_to_rad(-36.0)
	var anchor_dir := Vector2(cos(anchor_ang), sin(anchor_ang))
	var dial_c: Vector2 = radar_center + anchor_dir * (radar_radius + 7.5)
	var dial_r: float = 17.5

	# Metallic bridge collar joining radar rim and shutter dial.
	var perp := Vector2(-anchor_dir.y, anchor_dir.x)
	var bridge_p0: Vector2 = radar_center + anchor_dir * (radar_radius - 3.0) + perp * 9.0
	var bridge_p1: Vector2 = radar_center + anchor_dir * (radar_radius - 3.0) - perp * 9.0
	var bridge_p2: Vector2 = dial_c - perp * 9.0
	var bridge_p3: Vector2 = dial_c + perp * 9.0
	draw_colored_polygon(PackedVector2Array([bridge_p0, bridge_p1, bridge_p2, bridge_p3]), Color(0.03, 0.035, 0.045, 0.88))

	# Drop shadow + dark smoked dial body.
	draw_circle(dial_c + Vector2(0.0, 1.5), dial_r + 2.5, Color(0.0, 0.0, 0.0, 0.34))
	draw_circle(dial_c, dial_r, Color(0.032, 0.038, 0.048, 0.94))

	var ring_col: Color = Color(0.62, 0.68, 0.76, 0.48)
	var core_col: Color = Color(0.76, 0.82, 0.88, 0.86)
	var arc_ratio: float = 0.0
	var pulse: float = 0.0 if comfort_mode else (0.5 + 0.5 * sin(_pulse_time * 6.0))

	match state:
		&"compromised":
			ring_col = Color(lerpf(0.84, 1.0, pulse * 0.4), 0.14, 0.14, 0.98)
			core_col = ring_col
			arc_ratio = 1.0
		&"evading":
			ring_col = COLOR_EVADE_BLUE
			core_col = COLOR_EVADE_BLUE
			arc_ratio = clampf(1.0 - evasion_progress, 0.05, 1.0)
		&"suspicious":
			ring_col = COLOR_SUSPICIOUS
			core_col = COLOR_SUSPICIOUS
			arc_ratio = clampf(maxf(suspicion_ratio, 0.30), 0.0, 1.0)
		&"disguised":
			ring_col = Color(0.46, 0.72, 0.92, 0.86)
			core_col = Color(0.82, 0.90, 0.96, 0.92)
			arc_ratio = 0.0
		_:
			ring_col = Color(0.56, 0.62, 0.70, 0.42)
			core_col = Color(0.66, 0.72, 0.78, 0.72)

	# Outer gunmetal bezel + radial progress/alert arc.
	draw_arc(dial_c, dial_r + 0.6, 0.0, TAU, 32, COLOR_RIM_OUTER, 1.8, true)
	draw_arc(dial_c, dial_r - 1.2, 0.0, TAU, 32, Color(0.42, 0.47, 0.54, 0.34), 1.4, true)
	if arc_ratio > 0.01:
		draw_arc(dial_c, dial_r - 1.5, -PI * 0.5, -PI * 0.5 + TAU * arc_ratio, 32, ring_col, 2.6, true)
	elif state == &"disguised":
		draw_arc(dial_c, dial_r - 1.5, 0.0, TAU, 32, ring_col, 1.5, true)

	# Inner Prototype Shutter / Eye / Disguise Glyph.
	if state == &"compromised":
		# Wide-open crimson detection eye!
		_draw_eye_glyph(dial_c, 9.5, 5.2, core_col, true)
	elif state == &"suspicious":
		# Narrowed amber caution eye!
		_draw_eye_glyph(dial_c, 9.2, 3.1, core_col, true)
	elif state == &"evading":
		# Breaking-contact dual stealth chevrons + slashed eye arc.
		draw_arc(dial_c, 7.5, -PI * 0.8, -PI * 0.2, 12, Color(core_col.r, core_col.g, core_col.b, 0.55), 1.3, true)
		draw_polyline(PackedVector2Array([dial_c + Vector2(3.5, -4.5), dial_c + Vector2(-1.0, 0.0), dial_c + Vector2(3.5, 4.5)]), core_col, 1.8, true)
		draw_polyline(PackedVector2Array([dial_c + Vector2(-0.5, -3.5), dial_c + Vector2(-4.2, 0.0), dial_c + Vector2(-0.5, 3.5)]), Color(core_col.r, core_col.g, core_col.b, 0.65), 1.4, true)
	elif state == &"disguised":
		# Clean human disguise silhouette inside closed safe ring.
		draw_circle(dial_c + Vector2(0.0, -3.5), 3.1, core_col)
		var shoulders := PackedVector2Array([
			dial_c + Vector2(-6.2, 6.0),
			dial_c + Vector2(-4.8, 1.4),
			dial_c + Vector2(0.0, 0.2),
			dial_c + Vector2(4.8, 1.4),
			dial_c + Vector2(6.2, 6.0),
		])
		draw_colored_polygon(shoulders, core_col)
	else:
		# Closed mechanical shutter iris (Alex true form, undetected).
		draw_arc(dial_c, 7.8, 0.0, TAU, 20, Color(core_col.r, core_col.g, core_col.b, 0.45), 1.1, true)
		draw_line(dial_c + Vector2(-7.0, 0.0), dial_c + Vector2(7.0, 0.0), core_col, 1.4, true)
		draw_line(dial_c + Vector2(-4.5, -3.2), dial_c + Vector2(4.5, -3.2), Color(core_col.r, core_col.g, core_col.b, 0.40), 1.0, true)
		draw_line(dial_c + Vector2(-4.5, 3.2), dial_c + Vector2(4.5, 3.2), Color(core_col.r, core_col.g, core_col.b, 0.40), 1.0, true)


func _draw_eye_glyph(c: Vector2, rx: float, ry: float, col: Color, with_pupil: bool) -> void:
	var top_arc := PackedVector2Array()
	var bot_arc := PackedVector2Array()
	var steps: int = 8
	for i: int in range(steps + 1):
		var t: float = float(i) / float(steps)
		var x: float = lerpf(-rx, rx, t)
		var curve: float = sin(t * PI)
		top_arc.append(c + Vector2(x, -ry * curve))
		bot_arc.append(c + Vector2(x, ry * curve))
	var fill_poly := PackedVector2Array()
	for p: Vector2 in top_arc:
		fill_poly.append(p)
	for i: int in range(bot_arc.size() - 1, -1, -1):
		fill_poly.append(bot_arc[i])
	draw_colored_polygon(fill_poly, Color(col.r, col.g, col.b, 0.26))
	draw_polyline(top_arc, col, 1.6, true)
	draw_polyline(bot_arc, col, 1.6, true)
	if with_pupil:
		draw_circle(c, minf(ry * 0.72, 3.0), col)
		draw_circle(c, minf(ry * 0.30, 1.3), Color(0.05, 0.02, 0.02, 0.92))


func _draw_blip(pt: Vector2, kind: StringName, awareness: StringName, dy: float) -> void:
	var shadow_col := Color(0.0, 0.0, 0.0, 0.76)
	match kind:
		&"blackwatch":
			var bw_col: Color = _awareness_color(awareness)
			var tri_bg := PackedVector2Array([
				pt + Vector2(0.0, -4.6),
				pt + Vector2(4.0, 3.4),
				pt + Vector2(-4.0, 3.4),
			])
			draw_colored_polygon(tri_bg, shadow_col)
			var tri := PackedVector2Array([
				pt + Vector2(0.0, -3.5),
				pt + Vector2(3.0, 2.6),
				pt + Vector2(-3.0, 2.6),
			])
			draw_colored_polygon(tri, bw_col)
			_draw_elevation_caret(pt, dy, bw_col)
		&"infected":
			draw_circle(pt, 3.4, shadow_col)
			draw_circle(pt, 2.5, COLOR_INFECTED)
			_draw_elevation_caret(pt, dy, COLOR_INFECTED)
		&"hunter":
			_draw_diamond(pt, 5.5, shadow_col)
			_draw_diamond(pt, 4.4, COLOR_INFECTED)
			draw_arc(pt, 6.3, 0.0, TAU, 12, Color(0.95, 0.24, 0.24, 0.70), 1.1, true)
			_draw_elevation_caret(pt, dy, COLOR_INFECTED)
		&"hive":
			# Prototype red biohazard/spiked Hive emblem.
			draw_circle(pt, 7.0, shadow_col)
			_draw_diamond(pt, 5.8, COLOR_HIVE)
			draw_arc(pt, 6.8, 0.0, TAU, 14, Color(0.98, 0.22, 0.22, 0.85), 1.4, true)
			draw_circle(pt, 2.0, Color(0.10, 0.02, 0.02, 0.95))
		&"military_base":
			# Fortified bastion square + white inner star cross.
			draw_rect(Rect2(pt - Vector2(5.4, 5.4), Vector2(10.8, 10.8)), shadow_col, true)
			draw_rect(Rect2(pt - Vector2(4.4, 4.4), Vector2(8.8, 8.8)), COLOR_BLACKWATCH_BASE, true)
			draw_rect(Rect2(pt - Vector2(4.4, 4.4), Vector2(8.8, 8.8)), Color(0.88, 0.93, 0.99, 0.82), false, 1.1)
			draw_line(pt + Vector2(-2.4, 0.0), pt + Vector2(2.4, 0.0), Color(0.96, 0.98, 1.0, 0.92), 1.2, true)
			draw_line(pt + Vector2(0.0, -2.4), pt + Vector2(0.0, 2.4), Color(0.96, 0.98, 1.0, 0.92), 1.2, true)
		&"hvt":
			# Web of Intrigue / Commander golden target crosshair pip.
			_draw_diamond(pt, 5.8, shadow_col)
			_draw_diamond(pt, 4.7, COLOR_HVT)
			draw_arc(pt, 6.4, 0.0, TAU, 14, Color(1.0, 0.80, 0.30, 0.72), 1.0, true)
			draw_circle(pt, 1.6, Color(0.08, 0.06, 0.04, 1.0))
			_draw_elevation_caret(pt, dy, COLOR_HVT)
		_:
			draw_circle(pt, 2.3, Color(0.0, 0.0, 0.0, 0.42))
			draw_circle(pt, 1.5, COLOR_CIVILIAN)


func _draw_vehicle_blip(pt: Vector2, vtype: StringName, fwd: Vector2, awareness: StringName, dy: float) -> void:
	var col: Color = _awareness_color(awareness)
	var shadow_col := Color(0.0, 0.0, 0.0, 0.80)
	var v_str: String = String(vtype)

	if v_str.contains("heli"):
		# Apache Attack Helicopter: crisp X-rotor blades + fuselage diamond.
		var spin: float = 0.0 if comfort_mode else _pulse_time * 9.0
		for bi: int in range(2):
			var a: float = spin + float(bi) * (PI * 0.5)
			var dv := Vector2(cos(a), sin(a)) * 6.8
			draw_line(pt - dv, pt + dv, shadow_col, 2.6, true)
			draw_line(pt - dv, pt + dv, col, 1.4, true)
		_draw_diamond(pt, 3.6, shadow_col)
		_draw_diamond(pt, 2.7, col)
		_draw_elevation_caret(pt, dy, col)
		return

	# Ground Armored Vehicle (Tank / APC) oriented along heading-up radar forward vector.
	var right := Vector2(-fwd.y, fwd.x)
	var is_tank: bool = v_str.contains("tank")
	var hw: float = 4.2 if is_tank else 3.4
	var hl: float = 6.2 if is_tank else 5.0

	var hull_shadow := PackedVector2Array([
		pt + fwd * (hl + 1.0) + right * (hw + 1.0),
		pt + fwd * (hl + 1.0) - right * (hw + 1.0),
		pt - fwd * (hl + 1.0) - right * (hw + 1.0),
		pt - fwd * (hl + 1.0) + right * (hw + 1.0),
	])
	draw_colored_polygon(hull_shadow, shadow_col)
	var hull := PackedVector2Array([
		pt + fwd * hl + right * hw,
		pt + fwd * hl - right * hw,
		pt - fwd * hl - right * hw,
		pt - fwd * hl + right * hw,
	])
	draw_colored_polygon(hull, col)
	if is_tank:
		# Turret ring + extended main cannon barrel!
		draw_circle(pt, 2.5, Color(0.05, 0.06, 0.08, 0.90))
		draw_line(pt, pt + fwd * (hl + 3.8), shadow_col, 2.6, true)
		draw_line(pt, pt + fwd * (hl + 3.4), col, 1.5, true)
	else:
		# APC armored roof stripe.
		draw_line(pt - fwd * (hl * 0.5), pt + fwd * (hl * 0.6), Color(0.05, 0.06, 0.08, 0.78), 1.4, true)
	_draw_elevation_caret(pt, dy, col)


func _draw_elevation_caret(pt: Vector2, dy: float, col: Color) -> void:
	if absf(dy) < elevation_threshold_meters:
		return
	var offset_y: float = -7.5 if dy > 0.0 else 7.5
	var dir_y: float = -1.0 if dy > 0.0 else 1.0
	var tip: Vector2 = pt + Vector2(0.0, offset_y + dir_y * 2.4)
	var bl: Vector2 = pt + Vector2(-2.6, offset_y)
	var br: Vector2 = pt + Vector2(2.6, offset_y)
	draw_colored_polygon(PackedVector2Array([tip, bl, br]), Color(0.0, 0.0, 0.0, 0.75))
	var tip_i: Vector2 = pt + Vector2(0.0, offset_y + dir_y * 1.9)
	var bl_i: Vector2 = pt + Vector2(-2.0, offset_y)
	var br_i: Vector2 = pt + Vector2(2.0, offset_y)
	draw_colored_polygon(PackedVector2Array([tip_i, bl_i, br_i]), col)


func _draw_diamond(pt: Vector2, r: float, col: Color) -> void:
	var pts := PackedVector2Array([
		pt + Vector2(0.0, -r),
		pt + Vector2(r, 0.0),
		pt + Vector2(0.0, r),
		pt + Vector2(-r, 0.0),
	])
	draw_colored_polygon(pts, col)


func _draw_clipped_segment(center: Vector2, radius: float, p0: Vector2, p1: Vector2, col: Color) -> void:
	var d: Vector2 = p1 - p0
	var f: Vector2 = p0 - center
	var a: float = d.dot(d)
	if a < 0.0001:
		return
	var b: float = 2.0 * f.dot(d)
	var c: float = f.dot(f) - radius * radius
	var disc: float = b * b - 4.0 * a * c
	if disc <= 0.0:
		return
	var sqrt_d: float = sqrt(disc)
	var t1: float = clampf((-b - sqrt_d) / (2.0 * a), 0.0, 1.0)
	var t2: float = clampf((-b + sqrt_d) / (2.0 * a), 0.0, 1.0)
	if t2 > t1:
		draw_line(p0 + d * t1, p0 + d * t2, col, 1.0, true)
