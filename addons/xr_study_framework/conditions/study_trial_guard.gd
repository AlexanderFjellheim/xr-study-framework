class_name StudyTrialGuard
extends Node

## Verifies what the Quest is actually tracking. It never removes player
## agency. A sustained mismatch stops and retains the invalid attempt; the
## suite then prepares a clean retry.

signal readiness_changed(ready: bool, message: String)
signal guard_invalidated(reason: String, details: Dictionary)

enum SpatialProfile {
	PANEL_TASK,
	FREE_MOVEMENT,
}

@export_range(0.1, 3.0, 0.1) var ready_stability_seconds := 1.0
@export_range(0.05, 1.0, 0.01) var panel_warning_distance_m := 0.15
@export_range(0.05, 1.0, 0.01) var panel_max_distance_m := 0.25

const VIOLATION_DEBOUNCE_SECONDS := 0.25

var _condition: StudyConditionDefinition
var _runtime: StudyRuntime
var _head: Node3D
var _left_input_node: Node
var _right_input_node: Node
var _profile := SpatialProfile.PANEL_TASK
var _reference_head := Transform3D.IDENTITY
var _armed := false
var _ready_seconds := 0.0
var _violation_seconds := 0.0
var _last_ready := false
var _last_message := "Guard idle"
var _invalidated := false


func _enter_tree() -> void:
	add_to_group(&"study_trial_extension")


func configure(
	runtime: StudyRuntime,
	_condition_controller: StudyConditionController,
	head: Node3D,
	left_input_node: Node,
	right_input_node: Node
) -> void:
	_runtime = runtime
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
	return "Input verified" if is_ready_for_trial() else _last_message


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

	if (
		not valid
		and not _invalidated
		and is_instance_valid(_runtime)
		and _runtime.is_recording()
		and _violation_seconds >= VIOLATION_DEBOUNCE_SECONDS
	):
		_invalidated = true
		var reason := String(evaluation.get("reason", "guard_violation"))
		var details := evaluation.get("details", {}) as Dictionary
		guard_invalidated.emit(reason, details)
		_runtime.invalidate_trial(reason, details)


func _evaluate() -> Dictionary:
	if not _condition:
		return _failure("condition_missing", "No input condition is active")
	if not is_instance_valid(_head):
		return _failure("head_tracking_missing", "Head tracking is unavailable")

	var optical_required := _condition.requires_optical_hands()
	for entry: Array in [
		[&"left", _left_input_node],
		[&"right", _right_input_node],
	]:
		var hand_result := _evaluate_hand(StringName(entry[0]), entry[1] as Node, optical_required)
		if not bool(hand_result.get("valid", false)):
			return hand_result

	if _condition.uses_external_joystick():
		if StudyJoypadResolver.find_name_contains(_condition.joypad_name_contains) < 0:
			return _failure("external_joystick_missing", "Connect the finger joystick")

	if _profile == SpatialProfile.FREE_MOVEMENT:
		return {"valid": true, "message": "Input verified"}

	var displacement := _horizontal_displacement()
	var details := {
		"horizontal_displacement_m": displacement,
		"maximum_displacement_m": panel_max_distance_m,
	}
	if displacement > panel_max_distance_m:
		return _failure("spatial_boundary", "Return to the blue marker", details)
	if displacement > panel_warning_distance_m:
		return {"valid": true, "message": "Move back toward the blue marker", "details": details}
	return {"valid": true, "message": "Hold this position", "details": details}


func _evaluate_hand(side: StringName, input_node: Node, optical_required: bool) -> Dictionary:
	# Meta can keep controller-derived hand joints available while controllers
	# are active. GXDK's get_is_hand_tracking() therefore answers whether joint
	# data exists, not which physical source produced it. Godot's source enum is
	# the authoritative distinction for simultaneous hands/controllers.
	var tracker := XRServer.get_tracker("/user/hand_tracker/%s" % String(side)) as XRHandTracker
	if tracker and tracker.has_tracking_data:
		var source := tracker.hand_tracking_source
		if (
			optical_required
			and source == XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED
		) or (
			not optical_required
			and source == XRHandTracker.HAND_TRACKING_SOURCE_CONTROLLER
		):
			return {"valid": true}
		return _wrong_source(side, optical_required, _source_name(source))

	# Compatibility fallback for runtimes that do not publish XRHandTracker at
	# all. It is intentionally not used when a tracker reports UNKNOWN: guessing
	# would undermine the condition validity check.
	if is_instance_valid(input_node) and input_node.has_method("get_is_hand_tracking"):
		var has_tracking := (
			bool(input_node.call("get_has_tracking_data"))
			if input_node.has_method("get_has_tracking_data")
			else false
		)
		if has_tracking:
			var is_optical := bool(input_node.call("get_is_hand_tracking"))
			if is_optical == optical_required:
				return {"valid": true}
			return _wrong_source(
				side,
				optical_required,
				"optical_hand" if is_optical else "controller"
			)
	if not optical_required and _controller_node_active(input_node):
		return {"valid": true}
	return _wrong_source(side, optical_required, "not_tracked")


func _wrong_source(side: StringName, optical_required: bool, observed: String) -> Dictionary:
	var required := "optical_hand"
	var message := "Put down the %s controller and show your %s hand" % [side, side]
	if observed == "unknown":
		message = "Cannot verify the %s input source; switch input once and try again" % side
	elif observed == "not_tracked":
		message = (
			"Show your %s hand to the headset" % side
			if optical_required
			else "Wake and pick up the %s controller" % side
		)
	elif not optical_required:
		message = "Pick up the %s controller" % side
	if not optical_required:
		required = "controller"
	return _failure("wrong_input_modality", message, {
		"side": String(side),
		"required": required,
		"observed": observed,
	})


func _controller_node_active(input_node: Node) -> bool:
	if not is_instance_valid(input_node):
		return false
	# GXDKCollisionHand exposes the currently selected controller fallback pose
	# through this method; no XRController3D has to be a child of the hand.
	if input_node.has_method("get_has_tracking_data") and bool(input_node.call("get_has_tracking_data")):
		return true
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
		errors.append("Trial guard is not armed.")
	elif not is_ready_for_trial():
		errors.append("Input or position is not stable: %s" % get_status_text())
	return {"ok": errors.is_empty(), "errors": errors, "warnings": []}


func get_trial_metadata() -> Dictionary:
	return {
		"spatial_profile": "free" if _profile == SpatialProfile.FREE_MOVEMENT else "fixed_panel",
		"reference_head_transform": _reference_head,
		"panel_warning_distance_m": panel_warning_distance_m,
		"panel_max_distance_m": panel_max_distance_m,
		"modality_violation_debounce_seconds": VIOLATION_DEBOUNCE_SECONDS,
	}
