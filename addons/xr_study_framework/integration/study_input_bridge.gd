class_name StudyInputBridge
extends Node

## Adapts non-stick inputs to private InputMap actions. Stock
## GXDKDirectMovement nodes consume those actions and remain solely responsible
## for movement, acceleration, collision and turning.

const MOVE_ACTION := "study_move"
const TURN_ACTION := "study_turn"
const MOVE_LEFT := MOVE_ACTION + "-x"
const MOVE_RIGHT := MOVE_ACTION + "+x"
const MOVE_BACK := MOVE_ACTION + "-y"
const MOVE_FORWARD := MOVE_ACTION + "+y"
const TURN_LEFT := TURN_ACTION + "-x"
const TURN_RIGHT := TURN_ACTION + "+x"

const SWIPE_LEFT := &"swipe_left"
const SWIPE_RIGHT := &"swipe_right"
const SWIPE_FORWARD := &"swipe_forward"
const SWIPE_BACKWARD := &"swipe_backward"
const TAP_THUMB := &"tap_thumb"

const MOVE_PULSE_SECONDS := 0.28
const TURN_PULSE_SECONDS := 0.20

var _condition: StudyConditionDefinition
var _left_hand: Node
var _right_hand: Node
var _runtime: StudyRuntime
var _previous_gestures: Dictionary = {}
var _pulses: Dictionary = {}


func _ready() -> void:
	_ensure_virtual_actions()
	set_process(false)


func configure(
	condition: StudyConditionDefinition,
	left_hand: Node,
	right_hand: Node,
	runtime: StudyRuntime
) -> void:
	_release_all()
	_ensure_virtual_actions()
	_condition = condition
	_left_hand = left_hand
	_right_hand = right_hand
	_runtime = runtime
	_previous_gestures.clear()
	_seed_gesture_edges()
	set_process(
		condition != null
		and condition.input_mode != StudyConditionDefinition.InputMode.CONTROLLERS
	)


func disable() -> void:
	set_process(false)
	_release_all()
	_condition = null


func _exit_tree() -> void:
	_release_all()


func _process(delta: float) -> void:
	if not _condition:
		return
	if _condition.input_mode == StudyConditionDefinition.InputMode.HANDS:
		_poll_hand_only_gestures()
	elif _condition.input_mode == StudyConditionDefinition.InputMode.HANDS_WITH_FINGER_JOYSTICK:
		_poll_joystick()
		_poll_joystick_strafe_gestures()
	_update_pulses(delta)


func _poll_hand_only_gestures() -> void:
	_gesture_edge(_left_hand, &"left", SWIPE_FORWARD, MOVE_FORWARD, MOVE_BACK, "move_forward")
	_gesture_edge(_left_hand, &"left", SWIPE_BACKWARD, MOVE_BACK, MOVE_FORWARD, "move_backward")
	_gesture_edge(_left_hand, &"left", SWIPE_LEFT, MOVE_LEFT, MOVE_RIGHT, "strafe_left")
	_gesture_edge(_left_hand, &"left", SWIPE_RIGHT, MOVE_RIGHT, MOVE_LEFT, "strafe_right")
	_gesture_edge(_right_hand, &"right", SWIPE_LEFT, TURN_LEFT, TURN_RIGHT, "turn_left", TURN_PULSE_SECONDS)
	_gesture_edge(_right_hand, &"right", SWIPE_RIGHT, TURN_RIGHT, TURN_LEFT, "turn_right", TURN_PULSE_SECONDS)
	_stop_edge(_left_hand, &"left")
	_stop_edge(_right_hand, &"right")


func _poll_joystick_strafe_gestures() -> void:
	# A right-hand finger joystick uses X for turning and Y for forward/back.
	# Left-hand swipes retain lateral agency without adding a mode switch.
	_gesture_edge(_left_hand, &"left", SWIPE_LEFT, MOVE_LEFT, MOVE_RIGHT, "strafe_left")
	_gesture_edge(_left_hand, &"left", SWIPE_RIGHT, MOVE_RIGHT, MOVE_LEFT, "strafe_right")
	_stop_edge(_left_hand, &"left")


func _poll_joystick() -> void:
	var device_id := StudyJoypadResolver.find_name_contains(_condition.joypad_name_contains)
	if device_id < 0:
		_set_axis(MOVE_BACK, MOVE_FORWARD, 0.0)
		_set_axis(TURN_LEFT, TURN_RIGHT, 0.0)
		return
	var x := Input.get_joy_axis(device_id, _condition.joypad_x_axis)
	var y := Input.get_joy_axis(device_id, _condition.joypad_y_axis)
	if _condition.joypad_invert_y:
		y = -y
	var input := _radial_dead_zone(Vector2(x, y), _condition.joypad_dead_zone)
	_set_axis(MOVE_BACK, MOVE_FORWARD, input.y)
	_set_axis(TURN_LEFT, TURN_RIGHT, input.x)


func _gesture_edge(
	source: Node,
	hand: StringName,
	gesture: StringName,
	action: String,
	opposite: String,
	command: String,
	duration: float = MOVE_PULSE_SECONDS
) -> void:
	var key := "%s:%s" % [hand, gesture]
	var pressed := _read_pressed(source, gesture)
	var was_pressed := bool(_previous_gestures.get(key, pressed))
	_previous_gestures[key] = pressed
	if pressed and not was_pressed:
		_pulse(action, opposite, duration)
		_record_command(hand, gesture, command)


func _stop_edge(source: Node, hand: StringName) -> void:
	var key := "%s:%s" % [hand, TAP_THUMB]
	var pressed := _read_pressed(source, TAP_THUMB)
	var was_pressed := bool(_previous_gestures.get(key, pressed))
	_previous_gestures[key] = pressed
	if pressed and not was_pressed:
		_pulses.clear()
		_release_action(MOVE_LEFT)
		_release_action(MOVE_RIGHT)
		_release_action(MOVE_BACK)
		_release_action(MOVE_FORWARD)
		_release_action(TURN_LEFT)
		_release_action(TURN_RIGHT)
		_record_command(hand, TAP_THUMB, "stop")


func _pulse(action: String, opposite: String, duration: float) -> void:
	_pulses.erase(opposite)
	_release_action(opposite)
	_pulses[action] = duration
	Input.action_press(action, 1.0)


func _update_pulses(delta: float) -> void:
	for action: Variant in _pulses.keys():
		var remaining := float(_pulses[action]) - delta
		if remaining <= 0.0:
			_pulses.erase(action)
			_release_action(String(action))
		else:
			_pulses[action] = remaining


func _set_axis(negative: String, positive: String, value: float) -> void:
	if value < -0.001:
		Input.action_press(negative, -value)
		Input.action_release(positive)
	elif value > 0.001:
		Input.action_release(negative)
		Input.action_press(positive, value)
	else:
		Input.action_release(negative)
		Input.action_release(positive)


func _read_pressed(source: Node, action: StringName) -> bool:
	if not is_instance_valid(source) or not source.has_method("get_input"):
		return false
	var value: Variant = source.call("get_input", action)
	if value is bool:
		return value
	if value is float or value is int:
		return float(value) >= 0.5
	return false


func _seed_gesture_edges() -> void:
	for hand_entry: Array in [
		[_left_hand, &"left"],
		[_right_hand, &"right"],
	]:
		for action: StringName in [
			SWIPE_LEFT, SWIPE_RIGHT, SWIPE_FORWARD, SWIPE_BACKWARD, TAP_THUMB,
		]:
			_previous_gestures["%s:%s" % [hand_entry[1], action]] = _read_pressed(
				hand_entry[0] as Node, action
			)


func _radial_dead_zone(value: Vector2, dead_zone: float) -> Vector2:
	var length := value.length()
	if length <= dead_zone:
		return Vector2.ZERO
	var magnitude := (length - dead_zone) / maxf(0.001, 1.0 - dead_zone)
	return value.normalized() * clampf(magnitude, 0.0, 1.0)


func _record_command(hand: StringName, gesture: StringName, command: String) -> void:
	if is_instance_valid(_runtime) and _runtime.is_recording():
		_runtime.record_event(&"locomotion_gesture_command", {
			"hand": String(hand),
			"gesture": String(gesture),
			"command": command,
		})


func _ensure_virtual_actions() -> void:
	for action: String in [
		MOVE_LEFT, MOVE_RIGHT, MOVE_BACK, MOVE_FORWARD, TURN_LEFT, TURN_RIGHT,
	]:
		if not InputMap.has_action(action):
			InputMap.add_action(action)


func _release_all() -> void:
	_pulses.clear()
	for action: String in [
		MOVE_LEFT, MOVE_RIGHT, MOVE_BACK, MOVE_FORWARD, TURN_LEFT, TURN_RIGHT,
	]:
		_release_action(action)


func _release_action(action: String) -> void:
	if InputMap.has_action(action):
		Input.action_release(action)
