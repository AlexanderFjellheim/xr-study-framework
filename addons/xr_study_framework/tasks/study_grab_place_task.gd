class_name StudyGrabPlaceTask
extends Node3D

@export var object_id: StringName = &"placement_cube_01"
@export var target_id: StringName = &"placement_target_01"
@export var object_path := NodePath("Object")
@export var target_area_path := NodePath("Target")
@export var desired_pose_path := NodePath("Target/DesiredPose")
@export_range(0.0, 1.0, 0.05) var settle_time_seconds := 0.2
@export_group("Success tolerances")
@export_range(0.01, 1.0, 0.01) var position_tolerance_m := 0.18
@export var require_rotation_match := false
@export_range(1.0, 180.0, 1.0) var rotation_tolerance_deg := 30.0

var _runtime: StudyRuntime
var _recorder: StudyRecorder
var _pickup_observer: StudyPickupObserver
var _object: PhysicsBody3D
var _target_area: Area3D
var _desired_pose: Node3D
var _left_hand: Node3D
var _right_hand: Node3D
var _active := false
var _task_start_us := 0
var _grab_attempts := 0
var _successful_pickups := 0
var _regrabs := 0
var _drops := 0
var _failed_releases := 0
var _target_entries := 0
var _target_exits := 0
var _last_source := StringName()
var _last_grab_attempt_key := ""
var _object_path_m := 0.0
var _left_hand_path_m := 0.0
var _right_hand_path_m := 0.0
var _previous_object_position := Vector3.ZERO
var _previous_left_position := Vector3.ZERO
var _previous_right_position := Vector3.ZERO
var _has_previous_object := false
var _has_previous_left := false
var _has_previous_right := false
var _prepared_object_transform := Transform3D.IDENTITY


func _ready() -> void:
	_object = get_node_or_null(object_path) as PhysicsBody3D
	_target_area = get_node_or_null(target_area_path) as Area3D
	_desired_pose = get_node_or_null(desired_pose_path) as Node3D
	if not _object or not _target_area or not _desired_pose:
		push_error("StudyGrabPlaceTask is missing its object, target area, or desired pose.")
		return
	_prepared_object_transform = _object.transform
	_freeze_and_reset_object()

	_runtime = StudyRuntime.find(self)
	if not _runtime:
		push_error("StudyGrabPlaceTask could not find StudyRuntime.")
		return

	_pickup_observer = _runtime.get_pickup_observer()
	_recorder = _runtime.get_node_or_null("Recorder") as StudyRecorder
	if not _pickup_observer or not _recorder:
		push_error("StudyGrabPlaceTask could not resolve runtime observers.")
		return

	_runtime.trial_started.connect(_on_trial_started)
	_runtime.trial_stopped.connect(_on_trial_stopped)
	_pickup_observer.object_picked_up.connect(_on_object_picked_up)
	_pickup_observer.object_dropped.connect(_on_object_dropped)
	_recorder.event_recorded.connect(_on_event_recorded)
	_target_area.body_entered.connect(_on_target_body_entered)
	_target_area.body_exited.connect(_on_target_body_exited)
	_resolve_hands()


func _physics_process(_delta: float) -> void:
	if not _active:
		return

	_object_path_m += _accumulate_path(_object, _previous_object_position, _has_previous_object)
	_previous_object_position = _object.global_position
	_has_previous_object = true

	if is_instance_valid(_left_hand):
		_left_hand_path_m += _accumulate_path(_left_hand, _previous_left_position, _has_previous_left)
		_previous_left_position = _left_hand.global_position
		_has_previous_left = true
	if is_instance_valid(_right_hand):
		_right_hand_path_m += _accumulate_path(_right_hand, _previous_right_position, _has_previous_right)
		_previous_right_position = _right_hand.global_position
		_has_previous_right = true


func _on_trial_started(_session_dir: String) -> void:
	_freeze_and_reset_object()
	_object.freeze = false
	_object.sleeping = false
	_active = true
	_task_start_us = Time.get_ticks_usec()
	_grab_attempts = 0
	_successful_pickups = 0
	_regrabs = 0
	_drops = 0
	_failed_releases = 0
	_target_entries = 0
	_target_exits = 0
	_last_source = StringName()
	_last_grab_attempt_key = ""
	_object_path_m = 0.0
	_left_hand_path_m = 0.0
	_right_hand_path_m = 0.0
	_has_previous_object = false
	_has_previous_left = false
	_has_previous_right = false
	_resolve_hands()
	_runtime.record_event(&"grab_place_task_configured", {
		"object_id": String(object_id),
		"target_id": String(target_id),
		"object_start_transform": _object.global_transform,
		"desired_transform": _desired_pose.global_transform,
		"position_tolerance_m": position_tolerance_m,
		"require_rotation_match": require_rotation_match,
		"rotation_tolerance_deg": rotation_tolerance_deg,
	})


func _on_trial_stopped(_session_dir: String) -> void:
	_active = false
	if is_instance_valid(_object):
		_object.freeze = true


func _on_event_recorded(event: Dictionary) -> void:
	if not _active:
		return
	var event_type := String(event.get("event_type", ""))
	var payload: Dictionary = event.get("payload", {})
	var is_grab_attempt := event_type == "grab_attempted"
	if event_type == "xr_action_pressed" and String(payload.get("action", "")) == "grip":
		is_grab_attempt = true
	if not is_grab_attempt:
		return

	var attempt_key := "%s:%s" % [event.get("physics_tick", -1), payload.get("source", "unknown")]
	if attempt_key == _last_grab_attempt_key:
		return
	_last_grab_attempt_key = attempt_key
	_grab_attempts += 1


func _on_object_picked_up(object: PhysicsBody3D, study_id: StringName, source_id: StringName) -> void:
	if not _active or object != _object or study_id != object_id:
		return
	_successful_pickups += 1
	if _successful_pickups > 1:
		_regrabs += 1
	_last_source = source_id
	_runtime.record_event(&"placement_object_acquired", {
		"object_id": String(object_id),
		"source": String(source_id),
		"pickup_number": _successful_pickups,
	})


func _on_object_dropped(object: PhysicsBody3D, study_id: StringName, source_id: StringName) -> void:
	if not _active or object != _object or study_id != object_id:
		return
	# A two-hand release emits once per hand. Evaluate only the final release.
	if GXDKPickup.picked_up_by(object) != null:
		return
	_drops += 1
	_last_source = source_id
	_evaluate_drop.call_deferred(object)


func _evaluate_drop(object: PhysicsBody3D) -> void:
	if settle_time_seconds > 0.0:
		await get_tree().create_timer(settle_time_seconds).timeout
	if not _active or not is_instance_valid(object):
		return
	if GXDKPickup.picked_up_by(object) != null:
		return

	if not _target_area.overlaps_body(object):
		_failed_releases += 1
		_runtime.record_event(&"placement_attempt_failed", {
			"target_id": String(target_id),
			"object_id": String(object_id),
			"source": String(_last_source),
			"reason": "released_outside_target",
			"attempt": _failed_releases,
		})
		return

	var position_error := object.global_position.distance_to(_desired_pose.global_position)
	var object_rotation := object.global_basis.orthonormalized().get_rotation_quaternion()
	var target_rotation := _desired_pose.global_basis.orthonormalized().get_rotation_quaternion()
	var rotation_error_deg := rad_to_deg(object_rotation.angle_to(target_rotation))
	var position_valid := position_error <= position_tolerance_m
	var rotation_valid := not require_rotation_match or rotation_error_deg <= rotation_tolerance_deg
	if not position_valid or not rotation_valid:
		_failed_releases += 1
		_runtime.record_event(&"placement_attempt_failed", {
			"target_id": String(target_id),
			"object_id": String(object_id),
			"source": String(_last_source),
			"reason": "position_tolerance" if not position_valid else "rotation_tolerance",
			"attempt": _failed_releases,
			"position_error_m": position_error,
			"position_tolerance_m": position_tolerance_m,
			"rotation_error_deg": rotation_error_deg,
			"rotation_tolerance_deg": rotation_tolerance_deg,
		})
		return
	var completion_time_ms := float(Time.get_ticks_usec() - _task_start_us) / 1000.0
	var metrics := {
		"target_id": String(target_id),
		"object_id": String(object_id),
		"source": String(_last_source),
		"completion_time_ms": completion_time_ms,
		"grab_attempts": _grab_attempts,
		"successful_pickups": _successful_pickups,
		"missed_grabs": maxi(0, _grab_attempts - _successful_pickups),
		"regrabs": _regrabs,
		"drops": _drops,
		"failed_releases": _failed_releases,
		"target_entries": _target_entries,
		"target_exits": _target_exits,
		"corrective_actions": _failed_releases + _regrabs + _target_exits,
		"position_error_m": position_error,
		"position_tolerance_m": position_tolerance_m,
		"rotation_error_deg": rotation_error_deg,
		"rotation_tolerance_deg": rotation_tolerance_deg,
		"rotation_match_required": require_rotation_match,
		"object_path_m": _object_path_m,
		"left_hand_path_m": _left_hand_path_m,
		"right_hand_path_m": _right_hand_path_m,
	}
	_active = false
	_runtime.record_event(&"placement_succeeded", metrics)
	_runtime.complete_task(true, metrics)


func _on_target_body_entered(body: Node3D) -> void:
	if not _active or body != _object:
		return
	_target_entries += 1
	_runtime.record_event(&"target_entered", {
		"target_id": String(target_id),
		"object_id": String(object_id),
		"entry_number": _target_entries,
	})


func _on_target_body_exited(body: Node3D) -> void:
	if not _active or body != _object:
		return
	_target_exits += 1
	_runtime.record_event(&"target_exited", {
		"target_id": String(target_id),
		"object_id": String(object_id),
		"exit_number": _target_exits,
	})


func _resolve_hands() -> void:
	var player: Node
	if not _runtime.local_player_path.is_empty():
		player = _runtime.get_node_or_null(_runtime.local_player_path)
	if not player:
		player = get_tree().get_first_node_in_group(&"local_xr_player")
	if not player and _runtime.get_parent():
		player = _runtime.get_parent().get_node_or_null("LocalPlayer")
	if not player:
		return
	_left_hand = player.get_node_or_null(_runtime.left_hand_path_from_player) as Node3D
	_right_hand = player.get_node_or_null(_runtime.right_hand_path_from_player) as Node3D


func _accumulate_path(node: Node3D, previous: Vector3, has_previous: bool) -> float:
	if not is_instance_valid(node) or not has_previous:
		return 0.0
	return node.global_position.distance_to(previous)


func _freeze_and_reset_object() -> void:
	if not is_instance_valid(_object):
		return
	_object.freeze = true
	_object.linear_velocity = Vector3.ZERO
	_object.angular_velocity = Vector3.ZERO
	_object.transform = _prepared_object_transform
