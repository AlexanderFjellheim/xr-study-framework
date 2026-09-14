class_name StudyInputObserver
extends Node

## OpenXR/GXDK action names to poll from each hand source, grouped by the
## action types declared in the OpenXR Action Map. Missing or unbound actions
## are ignored by the event polling code.
@export_category("OpenXR Actions")
@export var bool_actions: PackedStringArray = [
	"trigger_click",
	"trigger_touch",
	"grip_click",
	"primary_click",
	"primary_touch",
	"secondary_click",
	"secondary_touch",
	"menu_button",
	"select_button",
	"ax_button",
	"ax_touch",
	"by_button",
	"by_touch",
	"teleport",
	"swipe_left",
	"swipe_right",
	"swipe_forward",
	"swipe_backward",
	"tap_thumb",
]

@export var float_actions: PackedStringArray = [
	"trigger",
	"grip",
	"grip_force",
]

@export var vector2_actions: PackedStringArray = [
	"primary",
	"secondary",
]

## Used only to turn Bool/Float actions into pressed/released edge events.
## Vector2 actions never use this threshold.
@export_range(0.0, 1.0, 0.01) var pressed_threshold := 0.5

var _recorder: StudyRecorder
var _left_source: Node
var _right_source: Node
var _joy_axes: Dictionary = {}
var _joy_buttons: Dictionary = {}
var _previous_pressed: Dictionary = {}
var _previous_vector2: Dictionary = {}


func configure(recorder: StudyRecorder, left_source: Node, right_source: Node) -> void:
	_recorder = recorder
	_left_source = left_source
	_right_source = right_source
	_previous_pressed.clear()
	_previous_vector2.clear()


func _ready() -> void:
	add_to_group(&"study_input_observer")


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadMotion:
		var motion := event as InputEventJoypadMotion
		var device_axes: Dictionary = _joy_axes.get(motion.device, {})
		device_axes[motion.axis] = motion.axis_value
		_joy_axes[motion.device] = device_axes
		return

	if event is InputEventJoypadButton:
		var button := event as InputEventJoypadButton
		var device_buttons: Dictionary = _joy_buttons.get(button.device, {})
		device_buttons[button.button_index] = {
			"pressed": button.pressed,
		}
		_joy_buttons[button.device] = device_buttons

		_record_event(
			&"gamepad_button_pressed" if button.pressed else &"gamepad_button_released",
			{
				"device": button.device,
				"button": button.button_index,
			}
		)
		return

	if event is InputEventAction:
		var action_event := event as InputEventAction
		_record_event(
			&"input_action_pressed" if action_event.pressed else &"input_action_released",
			{
				"device": action_event.device,
				"action": String(action_event.action),
				"strength": action_event.strength,
			}
		)


func _physics_process(_delta: float) -> void:
	_poll_action_edges(&"left", _left_source)
	_poll_action_edges(&"right", _right_source)
	_poll_vector2_changes(&"left", _left_source)
	_poll_vector2_changes(&"right", _right_source)


func capture_state() -> Dictionary:
	return {
		"xr": {
			"left": _capture_xr_source(_left_source),
			"right": _capture_xr_source(_right_source),
		},
		"gamepads": {
			"axes": _joy_axes.duplicate(true),
			"buttons": _joy_buttons.duplicate(true),
		},
	}


func get_device_metadata() -> Dictionary:
	var devices: Array[Dictionary] = []
	for device_id: int in Input.get_connected_joypads():
		devices.append({
			"device_id": device_id,
			"name": Input.get_joy_name(device_id),
			"guid": Input.get_joy_guid(device_id),
		})

	return {
		"joypads": devices,
		"xr_actions": Array(_get_all_xr_actions()),
		"xr_action_types": {
			"bool": Array(bool_actions),
			"float": Array(float_actions),
			"vector2": Array(vector2_actions),
		},
	}


func _capture_xr_source(source: Node) -> Dictionary:
	var result: Dictionary = {}
	if not is_instance_valid(source):
		return result

	for action_name: String in _get_all_xr_actions():
		var value := _read_source_input(source, StringName(action_name))
		if value != null:
			result[action_name] = value

	return result


func _poll_action_edges(source_id: StringName, source: Node) -> void:
	if not is_instance_valid(source):
		return

	var edge_actions := bool_actions.duplicate()
	edge_actions.append_array(float_actions)

	for action_name: String in edge_actions:
		var value := _read_source_input(source, StringName(action_name))
		if value == null:
			continue

		var is_pressed := false
		if value is bool:
			is_pressed = value
		elif value is float or value is int:
			is_pressed = float(value) >= pressed_threshold
		else:
			continue

		var key := "%s:%s" % [source_id, action_name]
		var was_pressed := bool(_previous_pressed.get(key, false))
		if is_pressed != was_pressed:
			_previous_pressed[key] = is_pressed
			_record_event(
				&"xr_action_pressed" if is_pressed else &"xr_action_released",
				{
					"source": String(source_id),
					"action": action_name,
					"value": value,
				}
			)


func _poll_vector2_changes(source_id: StringName, source: Node) -> void:
	if not is_instance_valid(source):
		return

	for action_name: String in vector2_actions:
		var input_value := _read_source_input(source, StringName(action_name))
		if not (input_value is Vector2):
			continue

		var value: Vector2 = input_value
		var key := "%s:%s" % [source_id, action_name]
		if not _previous_vector2.has(key):
			_previous_vector2[key] = value
			# Do not emit an artificial event for the initial resting state.
			if value == Vector2.ZERO:
				continue
		else:
			var previous: Vector2 = _previous_vector2[key]
			if value == previous:
				continue
			_previous_vector2[key] = value

		_record_event(
			&"xr_action_vector2_changed",
			{
				"source": String(source_id),
				"action": action_name,
				"value": {
					"x": value.x,
					"y": value.y,
				},
			}
		)


func _get_all_xr_actions() -> PackedStringArray:
	var actions := bool_actions.duplicate()
	actions.append_array(float_actions)
	actions.append_array(vector2_actions)
	return actions


func _read_source_input(source: Node, action_name: StringName) -> Variant:
	if source.has_method("get_input"):
		return source.call("get_input", action_name)

	if source is XRController3D:
		return (source as XRController3D).get_input(action_name)

	return null


func _record_event(event_type: StringName, payload: Dictionary) -> void:
	if is_instance_valid(_recorder):
		_recorder.record_event(event_type, payload)
