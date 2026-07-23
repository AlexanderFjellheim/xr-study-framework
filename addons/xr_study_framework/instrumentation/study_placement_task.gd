class_name StudyPlacementTask
extends Area3D

@export var target_id: StringName = &"placement_target"
@export var required_object_id: StringName = &"cube_01"
@export var desired_pose_path: NodePath
@export var complete_only_once := true
@export_range(0.0, 1.0, 0.05) var settle_time_seconds := 0.2

var _runtime: StudyRuntime
var _pickup_observer: StudyPickupObserver
var _completed := false


func _ready() -> void:
	_runtime = StudyRuntime.find(self)
	if not _runtime:
		push_error("StudyPlacementTask could not find StudyRuntime.")
		return

	if not _runtime.trial_started.is_connected(_on_trial_started):
		_runtime.trial_started.connect(_on_trial_started)

	_pickup_observer = _runtime.get_pickup_observer()
	if not _pickup_observer:
		push_error("StudyPlacementTask could not find StudyPickupObserver.")
		return
	if not _pickup_observer.object_dropped.is_connected(_on_object_dropped):
		_pickup_observer.object_dropped.connect(_on_object_dropped)

	if not body_entered.is_connected(_on_body_entered):
		body_entered.connect(_on_body_entered)
	if not body_exited.is_connected(_on_body_exited):
		body_exited.connect(_on_body_exited)


func reset_task() -> void:
	_completed = false


func _on_trial_started(_session_dir: String) -> void:
	reset_task()


func _on_body_entered(body: Node3D) -> void:
	var trackable := StudyTrackable.find_for_node(body)
	if trackable and is_instance_valid(_runtime):
		_runtime.record_event(&"target_entered", {
			"target_id": String(target_id),
			"object_id": String(trackable.study_id),
		})


func _on_body_exited(body: Node3D) -> void:
	var trackable := StudyTrackable.find_for_node(body)
	if trackable and is_instance_valid(_runtime):
		_runtime.record_event(&"target_exited", {
			"target_id": String(target_id),
			"object_id": String(trackable.study_id),
		})


func _on_object_dropped(object: PhysicsBody3D, study_id: StringName, source_id: StringName) -> void:
	_evaluate_drop(object, study_id, source_id)


func _evaluate_drop(object: PhysicsBody3D, study_id: StringName, source_id: StringName) -> void:
	if settle_time_seconds > 0.0:
		await get_tree().create_timer(settle_time_seconds).timeout

	if not is_instance_valid(object):
		return
	if _completed and complete_only_once:
		return
	if study_id != required_object_id:
		return

	# GXDK emits dropped for each hand, including when another hand still holds it.
	if GXDKPickup.picked_up_by(object) != null:
		return

	if not overlaps_body(object):
		if is_instance_valid(_runtime):
			_runtime.record_event(&"placement_attempt_failed", {
				"target_id": String(target_id),
				"object_id": String(study_id),
				"source": String(source_id),
				"reason": "released_outside_target",
			})
		return

	var desired_pose := global_transform
	if not desired_pose_path.is_empty():
		var pose_node := get_node_or_null(desired_pose_path) as Node3D
		if pose_node:
			desired_pose = pose_node.global_transform

	var position_error := object.global_position.distance_to(desired_pose.origin)
	var object_rotation := object.global_basis.orthonormalized().get_rotation_quaternion()
	var target_rotation := desired_pose.basis.orthonormalized().get_rotation_quaternion()
	var rotation_error_degrees := rad_to_deg(object_rotation.angle_to(target_rotation))

	var metrics := {
		"target_id": String(target_id),
		"object_id": String(study_id),
		"source": String(source_id),
		"position_error_m": position_error,
		"rotation_error_deg": rotation_error_degrees,
	}

	_completed = true
	_runtime.record_event(&"placement_succeeded", metrics)
	_runtime.complete_task(true, metrics)
