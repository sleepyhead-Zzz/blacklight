class_name MinimapRadar
extends Control

## AAA Prototype-style circular dark-smoked glass tactical radar (_draw() vector widget).
## Displays subtle Manhattan district atmosphere tint, rotating street grid, concentric
## range rings, tapered directional vision wedge, rotating North compass pip, crisp
## shadowed faction/landmark/mission/HVT blips, and Comfort-Mode-aware Alert pulse ring.

@export var radar_range_meters: float = 95.0
@export var radar_diameter: float = 158.0

const COLOR_GLASS_BG := Color(0.028, 0.034, 0.044, 0.74)
const COLOR_GLASS_CORE := Color(0.075, 0.088, 0.106, 0.16)
const COLOR_GRID := Color(0.62, 0.70, 0.78, 0.13)
const COLOR_RING := Color(0.72, 0.78, 0.86, 0.20)
const COLOR_RIM_GLASS := Color(0.82, 0.87, 0.93, 0.24)
const COLOR_RIM_DARK := Color(0.015, 0.018, 0.024, 0.78)
const COLOR_PLAYER := Color(0.96, 0.97, 0.99, 0.98)
const COLOR_BLACKWATCH := Color(0.36, 0.62, 0.88, 0.96)
const COLOR_INFECTED := Color(0.84, 0.14, 0.15, 0.96)
const COLOR_CIVILIAN := Color(0.74, 0.78, 0.84, 0.56)
const COLOR_HIVE := Color(0.76, 0.10, 0.12, 0.98)
const COLOR_BASE := Color(0.30, 0.54, 0.80, 0.98)
const COLOR_MISSION := Color(0.92, 0.68, 0.22, 1.0)
const COLOR_HVT := Color(0.98, 0.78, 0.28, 1.0)

var player_world_pos: Vector3 = Vector3.ZERO
var player_yaw_rad: float = 0.0
var zone_type: StringName = &"yellow_quarantine"
var alert_level: int = 0
var comfort_mode: bool = false
var has_mission_marker: bool = false
var mission_marker_pos: Vector3 = Vector3.ZERO
var custom_blips: Array[Dictionary] = []

var _pulse_time: float = 0.0
var _cached_scene_blips: Array[Dictionary] = []
var _scan_accumulator: float = 0.0
var _north_font: FontVariation = null


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	custom_minimum_size = Vector2(radar_diameter, radar_diameter)
	size = Vector2(radar_diameter, radar_diameter)
	if ThemeDB.fallback_font != null:
		_north_font = FontVariation.new()
		_north_font.base_font = ThemeDB.fallback_font
		_north_font.variation_embolden = 0.35
	queue_redraw()


func _process(delta: float) -> void:
	var dt: float = minf(delta, 0.05)
	_pulse_time += dt
	_scan_accumulator += dt
	if _scan_accumulator >= 0.15:
		_scan_accumulator = 0.0
		_refresh_scene_blips()
	queue_redraw()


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


func get_rendered_blip_count() -> int:
	return _cached_scene_blips.size() + custom_blips.size() + (1 if has_mission_marker else 0)


func _refresh_scene_blips() -> void:
	_cached_scene_blips.clear()
	var tree: SceneTree = get_tree()
	if tree == null:
		return

	# Sync heading automatically from active camera if available.
	var vp: Viewport = get_viewport()
	if vp != null:
		var cam: Camera3D = vp.get_camera_3d()
		if cam != null:
			var fwd: Vector3 = -cam.global_transform.basis.z
			player_yaw_rad = atan2(-fwd.x, -fwd.z)

	var max_r_sq: float = radar_range_meters * radar_range_meters
	for node: Node in tree.get_nodes_in_group(&"ai_actor"):
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		var n3: Node3D = node as Node3D
		if n3.has_method("is_dead") and bool(n3.call("is_dead")):
			continue
		var delta_xz := Vector2(n3.global_position.x - player_world_pos.x, n3.global_position.z - player_world_pos.z)
		if delta_xz.length_squared() > max_r_sq:
			continue
		var faction: StringName = &"civilian"
		if n3.has_method("get_faction"):
			faction = StringName(str(n3.call("get_faction")))
		var is_hvt: bool = n3.is_in_group(&"web_target")
		_cached_scene_blips.append({
			"pos": n3.global_position,
			"kind": &"hvt" if is_hvt else faction,
		})

	for node: Node in tree.get_nodes_in_group(&"hive"):
		if node is Node3D and is_instance_valid(node):
			var h3: Node3D = node as Node3D
			if h3.has_method("is_dead") and bool(h3.call("is_dead")):
				continue
			_cached_scene_blips.append({"pos": h3.global_position, "kind": &"hive", "clamp": true})

	for node: Node in tree.get_nodes_in_group(&"military_base"):
		if node is Node3D and is_instance_valid(node):
			var b3: Node3D = node as Node3D
			if b3.has_method("is_dead") and bool(b3.call("is_dead")):
				continue
			_cached_scene_blips.append({"pos": b3.global_position, "kind": &"military_base", "clamp": true})


func _get_zone_ring_color() -> Color:
	match zone_type:
		&"green_civilian":
			return Color(0.32, 0.64, 0.44, 0.52)
		&"red_infected":
			return Color(0.80, 0.16, 0.16, 0.64)
		&"blackwatch_base":
			return Color(0.34, 0.58, 0.82, 0.60)
		_:
			return Color(0.76, 0.60, 0.28, 0.50)


func _world_to_radar(world_pos: Vector3, radius: float, clamp_to_edge: bool) -> Dictionary:
	var dx: float = world_pos.x - player_world_pos.x
	var dz: float = world_pos.z - player_world_pos.z
	# Rotate world offset into player-heading-up radar space (forward = -Z -> radar -Y).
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
	var center: Vector2 = size * 0.5
	var radius: float = minf(size.x, size.y) * 0.5 - 7.0
	if radius <= 10.0:
		return

	var zone_col: Color = _get_zone_ring_color()

	# 1. Soft exterior drop shadow rings so the smoked glass floats naturally over bright asphalt.
	draw_circle(center + Vector2(0.0, 1.5), radius + 5.0, Color(0.0, 0.0, 0.0, 0.09))
	draw_circle(center + Vector2(0.0, 1.0), radius + 2.5, Color(0.0, 0.0, 0.0, 0.18))

	# 2. Dark-smoked glass disc with subtle inner depth + whisper-soft zone tint.
	draw_circle(center, radius, COLOR_GLASS_BG)
	draw_circle(center, radius * 0.66, COLOR_GLASS_CORE)
	draw_circle(center, radius - 2.0, Color(zone_col.r, zone_col.g, zone_col.b, 0.05))

	# 3. Rotating Manhattan street grid clipped inside radar circle.
	var grid_step: float = 26.0
	var offset_x: float = fmod(player_world_pos.x, grid_step)
	var offset_z: float = fmod(player_world_pos.z, grid_step)
	var cos_y: float = cos(player_yaw_rad)
	var sin_y: float = sin(player_yaw_rad)
	var right_dir := Vector2(cos_y, sin_y)
	var down_dir := Vector2(-sin_y, cos_y)

	for i: int in range(-4, 5):
		var wx: float = float(i) * grid_step - offset_x
		var p_mid_v: Vector2 = center + right_dir * (wx / maxf(radar_range_meters, 1.0) * radius)
		_draw_clipped_segment(center, radius - 4.0, p_mid_v - down_dir * radius, p_mid_v + down_dir * radius, COLOR_GRID)

		var wz: float = float(i) * grid_step - offset_z
		var p_mid_h: Vector2 = center + down_dir * (wz / maxf(radar_range_meters, 1.0) * radius)
		_draw_clipped_segment(center, radius - 4.0, p_mid_h - right_dir * radius, p_mid_h + right_dir * radius, COLOR_GRID)

	# 4. Fine concentric tactical range rings & subtle perimeter ticks.
	draw_arc(center, radius * 0.34, 0.0, TAU, 40, Color(COLOR_RING.r, COLOR_RING.g, COLOR_RING.b, 0.15), 0.9, true)
	draw_arc(center, radius * 0.67, 0.0, TAU, 48, COLOR_RING, 0.9, true)

	for tick_i: int in range(12):
		var ang: float = float(tick_i) * (TAU / 12.0) - player_yaw_rad
		var is_cardinal: bool = (tick_i % 3 == 0)
		var tick_len: float = 5.0 if is_cardinal else 2.6
		var dir_v := Vector2(cos(ang), sin(ang))
		var t_col := Color(0.82, 0.87, 0.93, 0.30 if is_cardinal else 0.16)
		draw_line(center + dir_v * (radius - tick_len - 1.5), center + dir_v * (radius - 1.5), t_col, 1.0, true)

	# 5. Layered tapered directional vision wedge (multi-pass soft alpha fade + thin edge hairlines).
	_draw_vision_wedge(center, radius)

	# 6. Sleek smoked-glass bezel ring (crisp dark outer rim + subtle glass sheen + muted zone ring).
	draw_arc(center, radius + 0.8, 0.0, TAU, 64, COLOR_RIM_DARK, 1.6, true)
	draw_arc(center, radius - 0.5, 0.0, TAU, 64, COLOR_RIM_GLASS, 1.1, true)
	draw_arc(center, radius - 2.2, 0.0, TAU, 64, zone_col, 1.4, true)
	# Top-left subtle glass specular reflection arc.
	draw_arc(center, radius - 1.2, -2.42, -0.78, 24, Color(0.95, 0.97, 1.0, 0.22), 1.0, true)

	# 7. Alert tactical pulse ring when Suspicious/Alert/Hunted.
	if alert_level == 1:
		draw_arc(center, radius + 2.2, 0.0, TAU, 56, Color(0.88, 0.64, 0.20, 0.42), 1.6, true)
	elif alert_level >= 2:
		var pulse_amp: float = 0.20 if comfort_mode else 0.55
		var pulse_wave: float = 0.5 + 0.5 * sin(_pulse_time * (3.0 + float(alert_level) * 0.7))
		var alert_alpha: float = (0.34 + pulse_wave * pulse_amp) * clampf(float(alert_level) / 4.0, 0.50, 1.0)
		var alert_col := Color(0.88, 0.14, 0.15, alert_alpha)
		draw_arc(center, radius + 2.2, 0.0, TAU, 64, alert_col, 2.2, true)
		if not comfort_mode:
			var sweep_t: float = fmod(_pulse_time * 0.65, 1.0)
			var sweep_r: float = lerpf(radius * 0.25, radius - 3.0, sweep_t)
			draw_arc(center, sweep_r, 0.0, TAU, 48, Color(0.88, 0.16, 0.16, (1.0 - sweep_t) * 0.22), 1.1, true)

	# 8. Render scene & custom blips.
	var all_blips: Array[Dictionary] = []
	all_blips.append_array(_cached_scene_blips)
	all_blips.append_array(custom_blips)
	for blip: Dictionary in all_blips:
		var pos_v: Variant = blip.get("pos", Vector3.ZERO)
		if not (pos_v is Vector3):
			continue
		var kind: StringName = StringName(str(blip.get("kind", "civilian")))
		var clamp_edge: bool = bool(blip.get("clamp", false))
		var mapped: Dictionary = _world_to_radar(pos_v as Vector3, radius, clamp_edge)
		if not bool(mapped["visible"]):
			continue
		var pt: Vector2 = center + (mapped["offset"] as Vector2)
		_draw_blip(pt, kind)

	# 9. Mission objective marker (always clamped to perimeter if distant).
	if has_mission_marker:
		var m_mapped: Dictionary = _world_to_radar(mission_marker_pos, radius, true)
		if bool(m_mapped["visible"]):
			var m_pt: Vector2 = center + (m_mapped["offset"] as Vector2)
			var m_scale: float = 5.0 + (0.0 if comfort_mode else sin(_pulse_time * 4.2) * 0.8)
			_draw_diamond(m_pt, m_scale + 1.4, Color(0.02, 0.02, 0.03, 0.85))
			_draw_diamond(m_pt, m_scale, COLOR_MISSION)
			_draw_diamond(m_pt, m_scale * 0.42, Color(1.0, 0.94, 0.78, 0.92))
			draw_arc(m_pt, m_scale + 2.8, 0.0, TAU, 18, Color(COLOR_MISSION.r, COLOR_MISSION.g, COLOR_MISSION.b, 0.48), 1.1, true)

	# 10. Rotating North compass badge on perimeter.
	var north_dir := Vector2(sin_y, -cos_y)
	var north_pt: Vector2 = center + north_dir * (radius + 0.5)
	draw_circle(north_pt, 6.2, Color(0.025, 0.03, 0.04, 0.90))
	draw_arc(north_pt, 6.2, 0.0, TAU, 16, Color(0.84, 0.88, 0.94, 0.45), 1.0, true)
	var n_font: Font = _north_font if _north_font != null else ThemeDB.fallback_font
	if n_font != null:
		var n_sz: Vector2 = n_font.get_string_size("N", HORIZONTAL_ALIGNMENT_CENTER, -1, 8)
		draw_string(n_font, north_pt + Vector2(-n_sz.x * 0.5, 3.0), "N", HORIZONTAL_ALIGNMENT_LEFT, -1, 8, Color(0.95, 0.96, 0.98, 0.95))

	# 11. Player center sharp directional chevron with subtle shadow backing.
	var chevron_shadow := PackedVector2Array([
		center + Vector2(0.0, -7.8),
		center + Vector2(5.4, 5.4),
		center + Vector2(0.0, 2.6),
		center + Vector2(-5.4, 5.4),
	])
	draw_colored_polygon(chevron_shadow, Color(0.0, 0.0, 0.0, 0.68))
	var chevron := PackedVector2Array([
		center + Vector2(0.0, -6.4),
		center + Vector2(4.4, 4.4),
		center + Vector2(0.0, 1.9),
		center + Vector2(-4.4, 4.4),
	])
	draw_colored_polygon(chevron, COLOR_PLAYER)


func _draw_vision_wedge(center: Vector2, radius: float) -> void:
	var half_angle: float = deg_to_rad(32.0)
	var base_angle: float = -PI * 0.5
	var bands: Array[Array] = [
		[0.0, 0.28, 0.13],
		[0.28, 0.52, 0.08],
		[0.52, 0.76, 0.04],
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

	var edge_len: float = radius * 0.74
	var left_dir := Vector2(cos(base_angle - half_angle), sin(base_angle - half_angle))
	var right_dir := Vector2(cos(base_angle + half_angle), sin(base_angle + half_angle))
	var edge_col := Color(0.86, 0.91, 0.96, 0.20)
	draw_line(center, center + left_dir * edge_len, edge_col, 0.9, true)
	draw_line(center, center + right_dir * edge_len, edge_col, 0.9, true)


func _draw_blip(pt: Vector2, kind: StringName) -> void:
	var shadow_col := Color(0.0, 0.0, 0.0, 0.72)
	match kind:
		&"blackwatch":
			var tri_bg := PackedVector2Array([
				pt + Vector2(0.0, -4.8),
				pt + Vector2(4.2, 3.6),
				pt + Vector2(-4.2, 3.6),
			])
			draw_colored_polygon(tri_bg, shadow_col)
			var tri := PackedVector2Array([
				pt + Vector2(0.0, -3.7),
				pt + Vector2(3.2, 2.8),
				pt + Vector2(-3.2, 2.8),
			])
			draw_colored_polygon(tri, COLOR_BLACKWATCH)
		&"infected":
			draw_circle(pt, 3.6, shadow_col)
			draw_circle(pt, 2.7, COLOR_INFECTED)
		&"hunter":
			_draw_diamond(pt, 5.4, shadow_col)
			_draw_diamond(pt, 4.4, COLOR_INFECTED)
			draw_arc(pt, 6.2, 0.0, TAU, 12, Color(0.90, 0.18, 0.18, 0.55), 1.0, true)
		&"hive":
			_draw_diamond(pt, 6.4, shadow_col)
			_draw_diamond(pt, 5.4, COLOR_HIVE)
			draw_arc(pt, 7.2, 0.0, TAU, 14, Color(0.90, 0.16, 0.18, 0.68), 1.3, true)
		&"military_base":
			draw_rect(Rect2(pt - Vector2(5.0, 5.0), Vector2(10.0, 10.0)), shadow_col, true)
			draw_rect(Rect2(pt - Vector2(4.0, 4.0), Vector2(8.0, 8.0)), COLOR_BASE, true)
			draw_rect(Rect2(pt - Vector2(4.0, 4.0), Vector2(8.0, 8.0)), Color(0.86, 0.92, 0.98, 0.75), false, 1.0)
		&"hvt":
			_draw_diamond(pt, 5.8, shadow_col)
			_draw_diamond(pt, 4.8, COLOR_HVT)
			draw_circle(pt, 1.6, Color(0.08, 0.06, 0.04, 1.0))
		_:
			draw_circle(pt, 2.5, Color(0.0, 0.0, 0.0, 0.45))
			draw_circle(pt, 1.7, COLOR_CIVILIAN)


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
		draw_line(p0 + d * t1, p0 + d * t2, col, 0.9, true)
