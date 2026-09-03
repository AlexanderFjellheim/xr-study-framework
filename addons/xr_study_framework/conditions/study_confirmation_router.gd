class_name StudyConfirmationRouter
extends Node

## Resolves one declared confirmation source. StudyPointer reads this value
## inside GXDKPointer's normal focus/press/drag/release state machine.

@export_range(0.05, 0.95, 0.05) var pressed_threshold := 0.55

var _left_hand: Node
var _right_hand: Node
var _runtime: StudyRuntime
var _condition: StudyConditionDefinition
var _enabled := false
var _pressed := false


func configure(runtime: StudyRuntime, left_hand: Node, right_hand: Node) -> void:
	_runtime = runtime
	_left_hand = left_hand
	_right_hand = right_hand


func set_condition(condition: StudyConditionDefinition) -> void:
	_pressed = false
	_condition = condition


func set_enabled(enabled: bool) -> void:
	_enabled = enabled
	if not enabled:
		_pressed = false


func _process(_delta: float) -> void:
	var now_pressed := is_confirmation_pressed()
	if now_pressed != _pressed:
		_pressed = now_pressed
		if is_instance_valid(_runtime) and _runtime.is_recording():
			_runtime.record_event(
				&"study_confirmation_pressed" if _pressed else &"study_confirmation_released",
				{
					"source": StudyConditionDefinition.confirmation_source_name(_condition.confirmation_source),
					"action": String(_condition.confirmation_action),
				}
			)


func is_confirmation_pressed() -> bool:
	return _enabled and _condition != null and _read_confirmation()


func _read_confirmation() -> bool:
	var action := _condition.confirmation_action
	if _condition.confirmation_source == StudyConditionDefinition.ConfirmationSource.INPUT_MAP_ACTION:
		return InputMap.has_action(action) and Input.get_action_strength(action) >= pressed_threshold
	var source := _right_hand
	if _condition.confirmation_source == StudyConditionDefinition.ConfirmationSource.LEFT_HAND_ACTION:
		source = _left_hand
	if not is_instance_valid(source) or not source.has_method("get_input"):
		return false
	var value: Variant = source.call("get_input", action)
	if value is bool:
		return value
	if value is float or value is int:
		return float(value) >= pressed_threshold
	return false
