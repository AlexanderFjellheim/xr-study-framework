class_name StudyRuntime
extends Node

const FRAMEWORK_VERSION := "0.13.0"

signal trial_started(session_dir: String)
signal trial_stopped(session_dir: String)
signal task_completed(success: bool, metrics: Dictionary)
signal trial_invalidated(reason: String, details: Dictionary)
signal status_changed(text: String)

@export_group("Study identifiers")
@export var participant_id := "P001"
@export var condition_id := "controller_only_v1"
@export var trial_id := "trial_001"
@export var task_id := "placement"

@export_group("Reproducibility")
@export var experiment_version := "0.1"
@export var project_revision := "development"
@export var gxdk_revision := "record-the-commit-hash"

@export_group("Player paths")
## Path from StudyRuntime to the one local GXDK player rig.
@export var local_player_path: NodePath
@export var head_path_from_player := NodePath("XROrigin3D/XRCamera3D")
@export var left_hand_path_from_player := NodePath("XROrigin3D/LeftCollisionHand")
@export var right_hand_path_from_player := NodePath("XROrigin3D/RightCollisionHand")

@export_group("Behaviour")
@export var auto_start := false
@export var stop_recording_on_task_completion := true
@export var reset_trackables_on_start := true

@onready var recorder: StudyRecorder = $Recorder
@onready var input_observer: StudyInputObserver = $InputObserver
@onready var pickup_observer: StudyPickupObserver = $PickupObserver
@onready var replay: StudyReplay = $Replay

var _local_player: Node
var _head: Node3D
var _left_hand: Node3D
var _right_hand: Node3D
var _trial_is_invalid := false


func _enter_tree() -> void:
	add_to_group(&"study_runtime")


func _ready() -> void:
	_resolve_player_nodes()

	recorder.configure(_head, _left_hand, _right_hand, input_observer)
	input_observer.configure(recorder, _left_hand, _right_hand)
	pickup_observer.configure(recorder, _local_player)
	replay.configure(get_parent(), recorder, _head, _left_hand, _right_hand)

	recorder.recording_started.connect(_on_recording_started)
	recorder.recording_stopped.connect(_on_recording_stopped)
	replay.replay_status_changed.connect(status_changed.emit)
	replay.replay_event.connect(_on_replay_event)

	if auto_start:
		start_trial.call_deferred()
	else:
		status_changed.emit("Ready — Ctrl+Shift+R record, Ctrl+Shift+S stop, Ctrl+Shift+P replay")


func start_trial() -> bool:
	if replay.is_replaying():
		replay.stop_replay()

	var preflight := _run_trial_preflight()
	if not bool(preflight.get("ok", true)):
		var errors: Array = preflight.get("errors", [])
		var message := "Trial preflight failed"
		if not errors.is_empty():
			message += ": %s" % "; ".join(PackedStringArray(errors))
		push_error(message)
		status_changed.emit(message)
		return false

	if reset_trackables_on_start:
		reset_trackables()
	_trial_is_invalid = false

	recorder.set_context(participant_id, condition_id, trial_id, task_id)
	var stage_root := get_parent()
	var started := recorder.start_recording({
		"framework_version": FRAMEWORK_VERSION,
		"experiment_version": experiment_version,
		"project_revision": project_revision,
		"gxdk_revision": gxdk_revision,
		"stage_scene_file": stage_root.scene_file_path if stage_root else "",
		"trial_preflight": preflight,
	})
	if not started:
		return false

	recorder.record_event(&"task_started", {
		"task_id": task_id,
		"condition_id": condition_id,
		"preflight_warnings": preflight.get("warnings", []),
	})
	status_changed.emit("Recording %s / %s" % [condition_id, trial_id])
	return true


func _run_trial_preflight() -> Dictionary:
	var errors: Array[String] = []
	var warnings: Array[String] = []
	var extension_metadata: Dictionary = {}

	for node: Node in get_tree().get_nodes_in_group(&"study_trial_extension"):
		if node == self:
			continue
		if node.has_method("validate_trial_start"):
			var validation: Variant = node.call("validate_trial_start")
			if validation is Dictionary:
				var result := validation as Dictionary
				for item: Variant in result.get("errors", []):
					errors.append(str(item))
				for item: Variant in result.get("warnings", []):
					warnings.append(str(item))
		if node.has_method("get_trial_metadata"):
			var supplied_metadata: Variant = node.call("get_trial_metadata")
			if supplied_metadata is Dictionary:
				extension_metadata[String(node.name)] = supplied_metadata

	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"warnings": warnings,
		"extensions": extension_metadata,
	}


func stop_trial(reason := "manual") -> void:
	if recorder.is_recording():
		recorder.stop_recording(reason)


func complete_task(success: bool, metrics: Dictionary = {}) -> void:
	if not recorder.is_recording() or _trial_is_invalid:
		return

	recorder.record_event(&"task_completed", {
		"success": success,
		"metrics": metrics,
	})
	task_completed.emit(success, metrics)
	status_changed.emit("Task complete" if success else "Task failed")

	if stop_recording_on_task_completion:
		stop_trial("task_completed")


func invalidate_trial(reason: String, details: Dictionary = {}) -> void:
	if _trial_is_invalid:
		return
	_trial_is_invalid = true
	var payload := details.duplicate(true)
	payload["reason"] = reason
	if recorder.is_recording():
		recorder.record_event(&"trial_invalidated", payload)
	trial_invalidated.emit(reason, payload)
	status_changed.emit("Trial invalid — %s" % reason)
	if recorder.is_recording():
		stop_trial("invalidated:%s" % reason)


func reset_trackables() -> void:
	for node: Node in get_tree().get_nodes_in_group(&"study_trackable"):
		if node is StudyTrackable:
			(node as StudyTrackable).reset_to_initial_state()


func record_event(event_type: StringName, payload: Dictionary = {}) -> void:
	recorder.record_event(event_type, payload)


func replay_latest() -> bool:
	if recorder.is_recording():
		stop_trial("replay_requested")
	return replay.play_latest()


func replay_session(session_dir: String) -> bool:
	if recorder.is_recording():
		stop_trial("replay_requested")
	return replay.play_session(session_dir)


func stop_replay() -> void:
	replay.stop_replay()


func toggle_replay_pause() -> void:
	replay.toggle_pause()


func get_pickup_observer() -> StudyPickupObserver:
	# This method may be called by sibling nodes before StudyRuntime._ready(),
	# in which case the @onready field has not been assigned yet. Resolve the
	# child directly so scene sibling order does not matter.
	if is_instance_valid(pickup_observer):
		return pickup_observer
	return get_node_or_null("PickupObserver") as StudyPickupObserver


func is_recording() -> bool:
	return is_instance_valid(recorder) and recorder.is_recording()


func is_replaying() -> bool:
	return is_instance_valid(replay) and replay.is_replaying()


func is_replay_paused() -> bool:
	return is_instance_valid(replay) and replay.is_paused()


func _unhandled_key_input(event: InputEvent) -> void:
	# Developer shortcuts must not start, stop, or replay a suite attempt outside
	# its guarded lifecycle. The suite owns all trial transitions.
	if not get_tree().get_nodes_in_group(&"study_trial_extension").is_empty():
		return
	if not event is InputEventKey:
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return

	# F9/F10 belong to Godot's embedded Game view (suspend/frame advance).
	# Do not share those shortcuts: XR can keep rendering while physics is suspended.
	if not key_event.ctrl_pressed or not key_event.shift_pressed or key_event.alt_pressed or key_event.meta_pressed:
		return

	match key_event.keycode:
		KEY_R:
			start_trial()
		KEY_S:
			stop_trial()
		KEY_P:
			replay_latest()
		KEY_SPACE:
			toggle_replay_pause()


func _resolve_player_nodes() -> void:
	_local_player = get_node_or_null(local_player_path)
	if not _local_player:
		_local_player = get_tree().get_first_node_in_group(&"local_xr_player")
	if not _local_player and get_parent():
		_local_player = get_parent().get_node_or_null("LocalPlayer")

	if not _local_player:
		push_error("StudyRuntime could not find the local GXDK player. Set local_player_path.")
		return

	_head = _local_player.get_node_or_null(head_path_from_player) as Node3D
	_left_hand = _local_player.get_node_or_null(left_hand_path_from_player) as Node3D
	_right_hand = _local_player.get_node_or_null(right_hand_path_from_player) as Node3D

	if not _head:
		push_error("StudyRuntime could not find the head node.")
	if not _left_hand:
		push_error("StudyRuntime could not find the left hand node.")
	if not _right_hand:
		push_error("StudyRuntime could not find the right hand node.")


func _on_recording_started(session_dir: String) -> void:
	trial_started.emit(session_dir)


func _on_recording_stopped(session_dir: String) -> void:
	trial_stopped.emit(session_dir)
	status_changed.emit("Saved: %s" % session_dir.get_file())


func _on_replay_event(event: Dictionary) -> void:
	var event_type := str(event.get("event_type", "event"))
	status_changed.emit("Replay: %s" % event_type)


static func find(context: Node) -> StudyRuntime:
	var tree := context.get_tree()
	if not tree:
		return null
	return tree.get_first_node_in_group(&"study_runtime") as StudyRuntime
