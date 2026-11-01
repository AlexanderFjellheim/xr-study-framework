class_name StudyConfirmationRouter
extends Node

## Both hands confirm independently. The panel captures only an active drag.
## The external joystick belongs to the left hand. Menu fallback never changes
## its pointer ownership; triggers and A/X always belong to their own hand.

const PRESSED_THRESHOLD := 0.55

var _left_hand: Node
var _right_hand: Node
var _runtime: StudyRuntime
var _condition: StudyConditionDefinition
var menu_joystick: StudyConditionDefinition
var _focused_pointers: Array[Dictionary] = []
var _pressed_by_hand := {&"left": false, &"right": false}
var _confirmation_sources := {}
var _enabled := true
var _await_release := false
var _joystick_down := false
var _joystick_pointer: Node


func configure(runtime: StudyRuntime, left_hand: Node, right_hand: Node) -> void:
	_runtime = runtime
	_left_hand = left_hand
	_right_hand = right_hand


func set_condition(condition: StudyConditionDefinition) -> void:
	_condition = condition
	_joystick_down = false
	_joystick_pointer = null
	_pressed_by_hand = {&"left": false, &"right": false}


func set_enabled(enabled: bool) -> void:
	_enabled = enabled
	if not enabled:
		_pressed_by_hand = {&"left": false, &"right": false}


func require_release() -> void:
	_await_release = true


func _any_confirmation_down() -> bool:
	for hand: Node in [_left_hand, _right_hand]:
		if _read_pressed(hand, &"trigger") or _read_pressed(hand, &"ax_button"):
			return true
	return menu_joystick != null and _read_joystick_pressed(menu_joystick)


func pointer_focus_changed(pointer: Node, hand: StringName, focused: bool) -> void:
	for index: int in range(_focused_pointers.size() - 1, -1, -1):
		if _focused_pointers[index].get("pointer") == pointer:
			_focused_pointers.remove_at(index)
	if focused:
		_focused_pointers.append({"pointer": pointer, "hand": hand})


func is_confirmation_pressed(pointer: Node, hand: StringName) -> bool:
	return not _confirmation_source(pointer, hand).is_empty()


func _confirmation_source(pointer: Node, hand: StringName) -> String:
	if not _enabled or not _condition or _await_release:
		return ""
	if not _focused_pointers.any(func(item: Dictionary): return item.pointer == pointer):
		return ""
	var navigation: bool = pointer.has_method("is_navigation_target") and pointer.is_navigation_target()
	_update_joystick_capture()
	var joystick_pressed := _joystick_down and _joystick_pointer == pointer
	var source := _left_hand if hand == &"left" else _right_hand
	var trigger_pressed := _read_pressed(source, &"trigger")
	var ax_pressed := _read_pressed(source, &"ax_button")
	if not navigation:
		joystick_pressed = joystick_pressed and _condition.uses_external_joystick()
		trigger_pressed = trigger_pressed and (not _condition.uses_external_joystick() or hand == &"right")
		ax_pressed = ax_pressed and _condition.input_mode == StudyConditionDefinition.InputMode.CONTROLLERS
	var sources: Array[String] = []
	if trigger_pressed:
		sources.append("trigger")
	if ax_pressed:
		sources.append("ax_button")
	if joystick_pressed:
		sources.append("finger_joystick")
	return "+".join(sources)


func _update_joystick_capture() -> void:
	var config := _condition if _condition and _condition.uses_external_joystick() else menu_joystick
	var down := _enabled and config != null and _read_joystick_pressed(config)
	if down and not _joystick_down:
		_joystick_pointer = null
		for item: Dictionary in _focused_pointers:
			if item.hand == &"left":
				_joystick_pointer = item.pointer
				break
	elif not down:
		_joystick_pointer = null
	_joystick_down = down


func _read_joystick_pressed(config: StudyConditionDefinition) -> bool:
	var device_id := StudyJoypadResolver.find_name_contains(config.joypad_name_contains)
	return device_id >= 0 and Input.is_joy_button_pressed(device_id, config.joypad_confirm_button)


func _process(_delta: float) -> void:
	if _await_release and not _any_confirmation_down():
		_await_release = false
	_update_joystick_capture()
	for hand: StringName in [&"left", &"right"]:
		var now_source := ""
		for item: Dictionary in _focused_pointers:
			if item.hand == hand:
				var source := _confirmation_source(item.pointer, hand)
				if not source.is_empty():
					now_source = source
		var now_pressed := not now_source.is_empty()
		if now_pressed == bool(_pressed_by_hand[hand]):
			continue
		_pressed_by_hand[hand] = now_pressed
		if now_pressed:
			_confirmation_sources[hand] = now_source
		if is_instance_valid(_runtime) and _runtime.is_recording():
			_runtime.record_event(
				&"study_confirmation_pressed" if now_pressed else &"study_confirmation_released",
				{"hand": String(hand), "source": _confirmation_sources.get(hand, "trigger")}
			)


func _read_pressed(source: Node, action: StringName) -> bool:
	if not is_instance_valid(source) or not source.has_method("get_input"):
		return false
	var value: Variant = source.call("get_input", action)
	if value is bool:
		return value
	if value is float or value is int:
		return float(value) >= PRESSED_THRESHOLD
	return false
