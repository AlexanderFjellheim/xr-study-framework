class_name StudyConfirmationRouter
extends Node

## Supplies confirmation to both GXDK pointers. Focus order mirrors GXDK's
## 2D-in-3D UI rule: the first pointer on a panel owns it until that pointer
## leaves, after which the other hand can take over.

const PRESSED_THRESHOLD := 0.55

var _left_hand: Node
var _right_hand: Node
var _runtime: StudyRuntime
var _condition: StudyConditionDefinition
var _focused_pointers: Array[Dictionary] = []
var _pressed := false
var _enabled := true


func configure(runtime: StudyRuntime, left_hand: Node, right_hand: Node) -> void:
	_runtime = runtime
	_left_hand = left_hand
	_right_hand = right_hand


func set_condition(condition: StudyConditionDefinition) -> void:
	_condition = condition
	_pressed = false


func set_enabled(enabled: bool) -> void:
	_enabled = enabled
	if not enabled:
		_pressed = false


func pointer_focus_changed(pointer: Node, hand: StringName, focused: bool) -> void:
	for index: int in range(_focused_pointers.size() - 1, -1, -1):
		if _focused_pointers[index].get("pointer") == pointer:
			_focused_pointers.remove_at(index)
	if focused:
		_focused_pointers.append({"pointer": pointer, "hand": hand})


func is_confirmation_pressed(pointer: Node, hand: StringName) -> bool:
	if not _enabled or not _condition or _focused_pointers.is_empty():
		return false
	if _focused_pointers[0].get("pointer") != pointer:
		return false
	if _condition.uses_external_joystick():
		var device_id := StudyJoypadResolver.find_name_contains(_condition.joypad_name_contains)
		return device_id >= 0 and Input.is_joy_button_pressed(
			device_id, _condition.joypad_confirm_button
		)
	var source := _left_hand if hand == &"left" else _right_hand
	return _read_pressed(source, &"trigger")


func _process(_delta: float) -> void:
	var now_pressed := false
	var hand := StringName()
	if not _focused_pointers.is_empty():
		var active: Dictionary = _focused_pointers[0]
		hand = active.get("hand", StringName())
		now_pressed = is_confirmation_pressed(active.get("pointer") as Node, hand)
	if now_pressed == _pressed:
		return
	_pressed = now_pressed
	if is_instance_valid(_runtime) and _runtime.is_recording():
		_runtime.record_event(
			&"study_confirmation_pressed" if _pressed else &"study_confirmation_released",
			{
				"hand": String(hand),
				"source": "finger_joystick" if _condition and _condition.uses_external_joystick() else "trigger",
			}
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
