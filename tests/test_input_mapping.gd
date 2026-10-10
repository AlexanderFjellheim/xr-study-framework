extends SceneTree

class Hand extends Node:
	var actions := {}
	func get_input(action: StringName) -> Variant:
		return actions.get(action, false)

class Bridge extends StudyInputBridge:
	var axes := Vector2.ZERO
	func _read_joystick_axes() -> Vector2:
		return axes

var failures := 0
func check(ok: bool, message: String) -> void:
	if not ok:
		failures += 1
		push_error(message)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var left := Hand.new()
	var right := Hand.new()
	var bridge := Bridge.new()
	root.add_child(bridge)
	var condition := load("res://addons/xr_study_framework/resources/conditions/hand_tracking_finger_joystick_v1.tres") as StudyConditionDefinition
	bridge.configure(condition, left, right, null)
	bridge.axes = Vector2(0.8, 0.6)
	bridge._process(0.01)
	check(is_equal_approx(Input.get_action_strength(bridge.MOVE_RIGHT), 0.8), "Joystick horizontal axis strafes")
	check(is_equal_approx(Input.get_action_strength(bridge.MOVE_FORWARD), 0.6), "Joystick vertical axis moves")
	check(not Input.is_action_pressed(bridge.TURN_RIGHT), "Joystick never turns")
	left.actions = {&"swipe_left": true, &"swipe_forward": true, &"tap_thumb": true}
	bridge._process(0.01)
	check(not Input.is_action_pressed(bridge.MOVE_LEFT) and is_equal_approx(Input.get_action_strength(bridge.MOVE_RIGHT), 0.8), "Left swipes and tap cannot alter joystick movement")
	right.actions[&"swipe_right"] = true
	bridge._process(0.01)
	check(Input.is_action_pressed(bridge.TURN_RIGHT), "Right swipe turns alongside joystick movement")
	right.actions[&"tap_thumb"] = true
	bridge._process(0.01)
	check(not Input.is_action_pressed(bridge.TURN_RIGHT) and Input.is_action_pressed(bridge.MOVE_FORWARD), "Right tap cancels turn without stopping joystick")
	bridge.axes = Vector2.ZERO
	bridge._process(0.01)
	check(not Input.is_action_pressed(bridge.MOVE_FORWARD) and not Input.is_action_pressed(bridge.MOVE_RIGHT), "Neutral or missing joystick releases movement")
	left.actions.clear()
	right.actions.clear()
	var hands := StudyConditionDefinition.new()
	hands.input_mode = StudyConditionDefinition.InputMode.HANDS
	bridge.configure(hands, left, right, null)
	left.actions[&"swipe_left"] = true
	bridge._process(0.01)
	check(Input.is_action_pressed(bridge.MOVE_LEFT), "Hand-only left swipe still strafes")
	bridge._process(1.0)
	check(not Input.is_action_pressed(bridge.MOVE_LEFT), "Gesture pulse ends")
	bridge.disable()
	check(condition.to_metadata().finger_joystick.hand == "left" and condition.to_metadata().input_mapping_version == 2, "Mapping and device hand are recorded")
	bridge.queue_free()
	left.free()
	right.free()
	await process_frame
	print("Input mapping checks: %d failure(s)" % failures)
	quit(1 if failures else 0)
