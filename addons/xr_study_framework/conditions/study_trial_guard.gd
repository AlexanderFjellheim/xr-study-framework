class_name StudyTrialGuard
extends Node

## Continuously validates the physical tracking modality and the participant's
## calibrated test position. Node rules select implementations; this guard
## verifies what the Quest is actually tracking.

signal readiness_changed(ready: bool, message: String)
signal guard_invalidated(reason: String, details: Dictionary)

enum SpatialProfile {
	PANEL_TASK,
	FREE_MOVEMENT,
}

@export_group("Timing")
@export_range(0.1, 3.0, 0.1) var ready_stability_seconds := 1.0
@export_range(0.05, 1.0, 0.05) var violation_debounce_seconds := 0.25
@export_group("Pointing and slider boundary")
@export_range(0.05, 1.0, 0.01) var panel_warning_distance_m := 0.15
@export_range(0.05, 1.0, 0.01) var panel_max_distance_m := 0.25
@export_group("Runtime compatibility")
## Some runtimes report optical hands as UNKNOWN. Quest-native OpenXR normally
## reports UNOBSTRUCTED, but this fallback can be disabled after pilot checks.
@export var accept_unknown_as_optical := true

var _condition: StudyConditionDefinition
var _runtime: StudyRuntime
var _controller: StudyConditionController
var _head: Node3D
var _left_input_node: Node
var _right_input_node: Node
var _profile := SpatialProfile.PANEL_TASK
var _reference_head := Transform3D.IDENTITY
var _armed := false
var _ready_seconds := 0.0
var _violation_seconds := 0.0
var _last_ready := false
var _last_message := "Not armed"
var _invalidated := false


func _enter_tree() -> void:
	add_to_group(&"study_trial_extension")


func configure(
	runtime: StudyRuntime,
	controller: StudyConditionController,
	head: Node3D,
	left_input_node: Node,
	right_input_node: Node
) -> void:
	_runtime = runtime
	_controller = controller
	_head = head
	_left_input_node = left_input_node
	_right_input_node = right_input_node


func arm(condition: StudyConditionDefinition, profile: int) -> void:
	_condition = condition
	_profile = profile
	_reference_head = _head.global_transform if is_instance_valid(_head) else Transform3D.IDENTITY
	_ready_seconds = 0.0
	_violation_seconds = 0.0
	_last_ready = false
	_invalidated = false
	_armed = true
	_evaluate_and_publish(0.0)


func disarm() -> void:
	_armed = false
	_ready_seconds = 0.0
	_violation_seconds = 0.0
	_last_ready = false
	_last_message = "Guard idle"


func is_ready_for_trial() -> bool:
	return _armed and _last_ready and _ready_seconds >= ready_stability_seconds


func get_status_text() -> String:
	if is_ready_for_trial():
		if _last_message == "Return to the blue floor marker":
			return _last_message
		return "Input verified"
	return _last_message


func _process(delta: float) -> void:
	if _armed:
		_evaluate_and_publish(delta)


func _evaluate_and_publish(delta: float) -> void:
	var evaluation := _evaluate()
	var valid := bool(evaluation.get("valid", false))
	var message := String(evaluation.get("message", "Waiting for valid input"))

	if valid:
		_ready_seconds += delta
		_violation_seconds = 0.0
	else:
		_ready_seconds = 0.0
		_violation_seconds += delta

	var now_ready := valid and _ready_seconds >= ready_stability_seconds
	if now_ready != _last_ready or message != _last_message:
		_last_ready = now_ready
		_last_message = message
		readiness_changed.emit(now_ready, get_status_text())

	if not valid and not _invalidated and is_instance_valid(_runtime) and _runtime.is_recording():
		if _violation_seconds >= violation_debounce_seconds:
			_invalidated = true
			if is_instance_valid(_controller):
				_controller.set_interaction_enabled(false)
			var reason := String(evaluation.get("reason", "guard_violation"))
			var details := evaluation.get("details", {}) as Dictionary
			guard_invalidated.emit(reason, details)
			_runtime.invalidate_trial(reason, details)


func _evaluate() -> Dictionary:
	if not _condition:
		return _failure("condition_missing", "No study condition is active")
	if not is_instance_valid(_head):
		return _failure("head_tracking_missing", "Head tracking is unavailable")

	var left := _evaluate_hand(&"left", _condition.left_hand_requirement)
	if not bool(left.get("valid", false)):
		return left
	var right := _evaluate_hand(&"right", _condition.right_hand_requirement)
	if not bool(right.get("valid", false)):
		return right

	if _condition.require_external_joypad and Input.get_connected_joypads().is_empty():
		return _failure("external_joystick_missing", "Connect the finger joystick")

	if _profile == SpatialProfile.FREE_MOVEMENT:
		return {"valid": true, "message": "Input verified — natural reaching allowed", "details": {
			"spatial_constraint": "free_movement",
		}}

	var displacement := _horizontal_displacement()
	var details := {
		"horizontal_displacement_m": displacement,
		"maximum_displacement_m": panel_max_distance_m,
	}
	if displacement > panel_max_distance_m:
		return _failure("spatial_boundary", "Return to the blue floor marker", details)
	if displacement > panel_warning_distance_m:
		return {"valid": true, "message": "Return to the blue floor marker", "details": details}
	return {"valid": true, "message": "Stand on the blue marker while input is verified", "details": details}


func _evaluate_hand(side: StringName, requirement: int) -> Dictionary:
	if requirement == StudyConditionDefinition.TrackingRequirement.IGNORE:
		return {"valid": true}
	var tracker_path := "/user/hand_tracker/%s" % String(side)
	var tracker := XRServer.get_tracker(tracker_path) as XRHandTracker
	if not tracker or not tracker.has_tracking_data:
		if requirement == StudyConditionDefinition.TrackingRequirement.CONTROLLER and _controller_node_active(side):
			return {"valid": true}
		var device := "controller" if requirement == StudyConditionDefinition.TrackingRequirement.CONTROLLER else "hand tracking"
		return _failure("tracking_missing", "Show the %s %s" % [String(side), device], {
			"side": String(side),
			"required": StudyConditionDefinition.tracking_requirement_name(requirement),
			"observed": "not_tracked",
		})

	var source := tracker.hand_tracking_source
	var observed := _source_name(source)
	var valid := false
	if requirement == StudyConditionDefinition.TrackingRequirement.CONTROLLER:
		valid = source == XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER
	elif requirement == StudyConditionDefinition.TrackingRequirement.OPTICAL_HAND:
		valid = source == XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
		valid = valid or (accept_unknown_as_optical and source == XRHandTracker.HAND_TRACKING_SOURCE_UNKNOWN)
	if valid:
		return {"valid": true}

	var required := StudyConditionDefinition.tracking_requirement_name(requirement)
	var instruction := "Pick up the %s controller" % String(side)
	if requirement == StudyConditionDefinition.TrackingRequirement.OPTICAL_HAND:
		instruction = "Put down the %s controller and show your %s hand" % [String(side), String(side)]
	return _failure("wrong_input_modality", instruction, {
		"side": String(side),
		"required": required,
		"observed": observed,
	})


func _controller_node_active(side: StringName) -> bool:
	var input_node := _left_input_node if side == &"left" else _right_input_node
	if not is_instance_valid(input_node):
		return false
	if input_node.has_method("get_is_active") and bool(input_node.call("get_is_active")):
		return true
	for child: Node in input_node.find_children("*", "XRController3D", true, false):
		if child.has_method("get_is_active") and bool(child.call("get_is_active")):
			return true
	return false


func _horizontal_displacement() -> float:
	var delta := _head.global_position - _reference_head.origin
	return Vector2(delta.x, delta.z).length()


func _source_name(source: int) -> String:
	match source:
		XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED:
			return "optical_hand"
		XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER:
			return "controller"
		XRHandTracker.HAND_TRACKING_SOURCE_NOT_TRACKED:
			return "not_tracked"
	return "unknown"


func _failure(reason: String, message: String, details: Dictionary = {}) -> Dictionary:
	return {"valid": false, "reason": reason, "message": message, "details": details}


func validate_trial_start() -> Dictionary:
	var errors: Array[String] = []
	if not _armed:
		errors.append("Trial guard is not armed for the prepared task.")
	elif not is_ready_for_trial():
		errors.append("Input or spatial guard is not stable: %s" % get_status_text())
	return {"ok": errors.is_empty(), "errors": errors, "warnings": []}


func get_trial_metadata() -> Dictionary:
	return {
		"armed": _armed,
		"ready_stability_seconds": ready_stability_seconds,
		"violation_debounce_seconds": violation_debounce_seconds,
		"spatial_profile": "free_movement" if _profile == SpatialProfile.FREE_MOVEMENT else "fixed_panel",
		"reference_head_transform": _reference_head,
		"status": get_status_text(),
		"accept_unknown_as_optical": accept_unknown_as_optical,
	}
