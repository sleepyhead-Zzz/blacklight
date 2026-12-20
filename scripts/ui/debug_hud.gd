extends CanvasLayer

## Hard-edge Prototype-style telemetry HUD toggled with F3 (enabled by default).
## Communicates strictly through EventBus signals with zero relative node paths.

@export var default_visible: bool = true

@onready var panel: PanelContainer = $RootPanel
@onready var title_label: Label = $RootPanel/Margin/VBox/TitleLabel
@onready var metrics_label: Label = $RootPanel/Margin/VBox/MetricsLabel
@onready var charge_container: VBoxContainer = $RootPanel/Margin/VBox/ChargeContainer
@onready var charge_label: Label = $RootPanel/Margin/VBox/ChargeContainer/ChargeLabel
@onready var charge_bar: ProgressBar = $RootPanel/Margin/VBox/ChargeContainer/ChargeBar

var _latest_telemetry: Dictionary = {
	"state": "IdleState",
	"horizontal_speed": 0.0,
	"vertical_speed": 0.0,
	"is_on_floor": false,
	"wall_chest_hit": false,
	"wall_foot_hit": false,
	"wall_any_hit": false,
	"wall_normal": Vector3.ZERO,
	"position": Vector3.ZERO,
	"jump_charge_ratio": 0.0,
	"fov": 78.0,
	"wall_reattach_cooldown": 0.0,
	"is_sprinting": false,
	"air_dashes_remaining": 1,
	"last_impact_speed": 0.0,
	"comfort_mode": false,
}

var _comfort_mode_enabled: bool = false


func _ready() -> void:
	visible = default_visible
	_apply_hard_edge_theme()
	if GameEventBus.instance != null:
		GameEventBus.instance.player_telemetry_updated.connect(_on_player_telemetry_updated)
		GameEventBus.instance.comfort_mode_toggled.connect(_on_comfort_mode_toggled)
	_refresh_text()


func _exit_tree() -> void:
	if GameEventBus.instance != null:
		if GameEventBus.instance.player_telemetry_updated.is_connected(_on_player_telemetry_updated):
			GameEventBus.instance.player_telemetry_updated.disconnect(_on_player_telemetry_updated)
		if GameEventBus.instance.comfort_mode_toggled.is_connected(_on_comfort_mode_toggled):
			GameEventBus.instance.comfort_mode_toggled.disconnect(_on_comfort_mode_toggled)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed(&"toggle_debug_hud"):
		visible = not visible
		if GameEventBus.instance != null:
			GameEventBus.instance.debug_hud_toggled.emit(visible)


func _process(_delta: float) -> void:
	if visible:
		_refresh_text()


func _on_player_telemetry_updated(telemetry: Dictionary) -> void:
	_latest_telemetry = telemetry
	if telemetry.has("comfort_mode"):
		_comfort_mode_enabled = bool(telemetry["comfort_mode"])


func _on_comfort_mode_toggled(enabled: bool) -> void:
	_comfort_mode_enabled = enabled
	_latest_telemetry["comfort_mode"] = enabled
	if visible:
		_refresh_text()


func _apply_hard_edge_theme() -> void:
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.025, 0.03, 0.042, 0.72)
	box.border_color = Color(0.92, 0.16, 0.18, 0.62)
	box.border_width_left = 3
	box.border_width_top = 1
	box.border_width_right = 1
	box.border_width_bottom = 1
	box.shadow_color = Color(0.0, 0.0, 0.0, 0.35)
	box.shadow_size = 6
	panel.add_theme_stylebox_override(&"panel", box)

	title_label.add_theme_color_override(&"font_color", Color(0.96, 0.24, 0.24, 1.0))
	metrics_label.add_theme_color_override(&"font_color", Color(0.88, 0.90, 0.94, 0.95))
	charge_label.add_theme_color_override(&"font_color", Color(1.0, 0.28, 0.24, 1.0))

	var bar_bg := StyleBoxFlat.new()
	bar_bg.bg_color = Color(0.06, 0.065, 0.085, 0.92)
	bar_bg.border_color = Color(0.90, 0.90, 0.94, 0.55)
	bar_bg.border_width_left = 1
	bar_bg.border_width_top = 1
	bar_bg.border_width_right = 1
	bar_bg.border_width_bottom = 1

	var bar_fill := StyleBoxFlat.new()
	bar_fill.bg_color = Color(0.95, 0.15, 0.15, 1.0)

	charge_bar.add_theme_stylebox_override(&"background", bar_bg)
	charge_bar.add_theme_stylebox_override(&"fill", bar_fill)


func _refresh_text() -> void:
	var fps := Engine.get_frames_per_second()
	var state_name: String = str(_latest_telemetry.get("state", "None"))
	var h_speed: float = float(_latest_telemetry.get("horizontal_speed", 0.0))
	var v_speed: float = float(_latest_telemetry.get("vertical_speed", 0.0))
	var on_floor: bool = bool(_latest_telemetry.get("is_on_floor", false))
	var chest_hit: bool = bool(_latest_telemetry.get("wall_chest_hit", false))
	var foot_hit: bool = bool(_latest_telemetry.get("wall_foot_hit", false))
	var any_hit: bool = bool(_latest_telemetry.get("wall_any_hit", false))
	var normal: Vector3 = _latest_telemetry.get("wall_normal", Vector3.ZERO)
	var charge_ratio: float = clampf(float(_latest_telemetry.get("jump_charge_ratio", 0.0)), 0.0, 1.0)
	var fov: float = float(_latest_telemetry.get("fov", 78.0))
	var wall_cd: float = float(_latest_telemetry.get("wall_reattach_cooldown", 0.0))
	var is_sprinting: bool = bool(_latest_telemetry.get("is_sprinting", false))
	var air_dashes: int = int(_latest_telemetry.get("air_dashes_remaining", 0))
	var last_impact: float = float(_latest_telemetry.get("last_impact_speed", 0.0))
	var comfort_on: bool = bool(_latest_telemetry.get("comfort_mode", _comfort_mode_enabled))

	var hit_str := "HIT" if any_hit else "CLEAR"
	var chest_str := "Y" if chest_hit else "-"
	var foot_str := "Y" if foot_hit else "-"

	metrics_label.text = (
		"FPS      : %d\n"
		+ "STATE    : %s\n"
		+ "VEL H/V  : %.2f m/s | %+.2f m/s\n"
		+ "SPRINT   : %s | FOV: %.1f\n"
		+ "COMFORT [F4] : %s\n"
		+ "AIR_DASH : %d | IMPACT: %.1f m/s\n"
		+ "ON_FLOOR : %s | WALL_CD: %.2fs\n"
		+ "WALL_RAY : %s [CHEST:%s FOOT:%s]\n"
		+ "WALL_NRM : (%.2f, %.2f, %.2f)"
	) % [
		fps,
		state_name,
		h_speed,
		v_speed,
		"ACTIVE" if is_sprinting else "OFF",
		fov,
		"ON" if comfort_on else "OFF",
		air_dashes,
		last_impact,
		"TRUE" if on_floor else "FALSE",
		wall_cd,
		hit_str,
		chest_str,
		foot_str,
		normal.x,
		normal.y,
		normal.z,
	]

	var is_charging := charge_ratio > 0.001
	charge_container.visible = is_charging
	if is_charging:
		charge_bar.value = charge_ratio
		charge_label.text = "JUMP CHARGE : %d%%" % int(round(charge_ratio * 100.0))
