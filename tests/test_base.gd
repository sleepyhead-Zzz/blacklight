class_name TestSuiteBase
extends Node

## Base class for modular headless test suites discovered under res://tests/suites/test_*.gd.
## Provides shared assertions, physics stepping, input simulation, and collider checks.

var passed: int = 0
var failed: int = 0

const ALL_TRACKED_ACTIONS: Array[StringName] = [
	&"move_forward",
	&"move_backward",
	&"move_left",
	&"move_right",
	&"sprint",
	&"jump",
	&"attack_light",
	&"attack_heavy",
	&"grab",
	&"consume",
	&"disguise_toggle",
	&"target_lock",
	&"power_wheel",
	&"devastator",
	&"hijack",
	&"pause_menu",
	&"upgrade_menu",
	&"vision_toggle",
	&"defense_toggle",
	&"power_slot_1",
	&"power_slot_2",
	&"power_slot_3",
	&"power_slot_4",
	&"power_slot_5",
]


func suite_name() -> String:
	return String(name)


func run_suite() -> void:
	pass


func assert_true(condition: bool, label: String, detail: String = "") -> void:
	if condition:
		passed += 1
		print("[PASS] %s" % label)
	else:
		failed += 1
		var suffix: String = (" -- " + detail) if not detail.is_empty() else ""
		printerr("[FAIL] %s%s" % [label, suffix])


func _assert(condition: bool, label: String, detail: String = "") -> void:
	assert_true(condition, label, detail)


func step_physics(frames: int) -> void:
	for _i: int in range(frames):
		await get_tree().physics_frame


func send_action_event(action: StringName, pressed: bool) -> void:
	var ev := InputEventAction.new()
	ev.action = action
	ev.pressed = pressed
	Input.parse_input_event(ev)
	Input.flush_buffered_events()


func release_all_inputs() -> void:
	for action: StringName in ALL_TRACKED_ACTIONS:
		if InputMap.has_action(action) and Input.is_action_pressed(action):
			Input.action_release(action)


func subtree_has_collider(node: Node) -> bool:
	if node == null:
		return false
	for child: Node in node.get_children():
		if child is CollisionShape3D or child is CollisionObject3D:
			return true
		if subtree_has_collider(child):
			return true
	return false


func find_first_by_type(root: Node, target_type: Variant) -> Node:
	if root == null:
		return null
	if is_instance_of(root, target_type):
		return root
	for child: Node in root.get_children():
		var found: Node = find_first_by_type(child, target_type)
		if found != null:
			return found
	return null
