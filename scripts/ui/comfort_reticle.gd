extends Control

## Minimal always-on translucent center dot anchor to reduce 3D motion sickness.
## Hosted on its own CanvasLayer so it remains visible even when F3 hides DebugHUD.

@export var dot_radius: float = 2.6
@export var halo_radius: float = 4.0
@export var dot_color: Color = Color(1.0, 1.0, 1.0, 0.56)
@export var halo_color: Color = Color(0.02, 0.02, 0.03, 0.36)


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	resized.connect(queue_redraw)
	queue_redraw()


func _draw() -> void:
	var center := size * 0.5
	draw_circle(center, halo_radius, halo_color)
	draw_circle(center, dot_radius, dot_color)
