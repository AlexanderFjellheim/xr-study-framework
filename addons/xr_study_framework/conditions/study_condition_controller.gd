class_name StudyConditionController
extends Node

## Selects input sources; it does not implement locomotion or interaction.
##
## Movement remains GXDKDirectMovement. Providers opt into one of two groups:
## `study_controller_locomotion` for the hand-childed controller providers, or
## `study_bridged_locomotion` for the project InputMap providers. The bridge
## feeds the latter from Meta microgestures or one named external joystick.

const CONTROLLER_GROUP := &"study_controller_locomotion"
const BRIDGED_GROUP := &"study_bridged_locomotion"
const TURN_GROUP := &"study_turn_provider"
const BRIDGE_GROUP := &"study_input_bridge"

@export var active_condition: StudyConditionDefinition

var _runtime: StudyRuntime
var _bridge: StudyInputBridge
var _left_hand: Node
var _right_hand: Node
var _applied := false
var _errors: Array[String] = []


func _enter_tree() -> void:
	add_to_group(&"study_trial_extension")


func _ready() -> void:
	_resolve_dependencies()
	apply_active_condition()


func set_active_condition(condition: StudyConditionDefinition) -> bool:
	active_condition = condition
	return apply_active_condition()


func apply_active_condition() -> bool:
	_errors.clear()
	_applied = false
	_resolve_dependencies()
	if not active_condition:
		_errors.append("No study condition is assigned.")
		return false
	if active_condition.condition_id.is_empty():
		_errors.append("The study condition has no condition_id.")
		return false
	if not is_instance_valid(_runtime):
		_errors.append("StudyRuntime was not found.")
		return false

	var controller_mode := active_condition.input_mode == StudyConditionDefinition.InputMode.CONTROLLERS
	_set_provider_group(CONTROLLER_GROUP, controller_mode)
	_set_provider_group(BRIDGED_GROUP, not controller_mode)
	_configure_turn_style()

	if not controller_mode:
		if not is_instance_valid(_bridge):
			_errors.append("StudyInputBridge was not found in the player.")
		else:
			_bridge.configure(active_condition, _left_hand, _right_hand, _runtime)
	elif is_instance_valid(_bridge):
		_bridge.disable()

	_runtime.condition_id = String(active_condition.condition_id)
	_applied = _errors.is_empty()
	return _applied


func set_locomotion_paused(paused: bool) -> void:
	if not paused:
		apply_active_condition()
		return
	_set_provider_group(CONTROLLER_GROUP, false)
	_set_provider_group(BRIDGED_GROUP, false)
	if is_instance_valid(_bridge):
		_bridge.disable()


func validate_trial_start() -> Dictionary:
	var errors := _errors.duplicate()
	if not _applied:
		errors.append("The active input condition was not applied.")
	if active_condition and active_condition.uses_external_joystick():
		if active_condition.joypad_name_contains.strip_edges().is_empty():
			errors.append("Set a stable finger-joystick device-name substring.")
		elif StudyJoypadResolver.find_name_contains(active_condition.joypad_name_contains) < 0:
			errors.append("The required finger joystick is not connected.")
	return {"ok": errors.is_empty(), "errors": errors, "warnings": []}


func get_trial_metadata() -> Dictionary:
	return {
		"applied": _applied,
		"definition": active_condition.to_metadata() if active_condition else {},
		"connected_joypads": StudyJoypadResolver.connected_devices(),
		"gxdk_provider_groups": {
			"controller": CONTROLLER_GROUP,
			"bridged": BRIDGED_GROUP,
		},
	}


func _resolve_dependencies() -> void:
	_runtime = StudyRuntime.find(self)
	_bridge = get_tree().get_first_node_in_group(BRIDGE_GROUP) as StudyInputBridge
	if not is_instance_valid(_runtime):
		return
	var player := _runtime.get_node_or_null(_runtime.local_player_path)
	if not player:
		return
	_left_hand = player.get_node_or_null(_runtime.left_hand_path_from_player)
	_right_hand = player.get_node_or_null(_runtime.right_hand_path_from_player)


func _set_provider_group(group_name: StringName, enabled: bool) -> void:
	for node: Node in get_tree().get_nodes_in_group(group_name):
		if _has_property(node, &"enabled"):
			node.set(&"enabled", enabled)


func _configure_turn_style() -> void:
	var step := deg_to_rad(30.0)
	if active_condition.turn_style == StudyConditionDefinition.TurnStyle.CONTINUOUS:
		step = 0.0
	for node: Node in get_tree().get_nodes_in_group(TURN_GROUP):
		if _has_property(node, &"rotation_step_angle"):
			node.set(&"rotation_step_angle", step)


func _has_property(object: Object, property_name: StringName) -> bool:
	for property: Dictionary in object.get_property_list():
		if StringName(property.get("name", "")) == property_name:
			return true
	return false
