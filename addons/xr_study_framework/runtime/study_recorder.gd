class_name StudyRecorder
extends Node

signal recording_started(session_dir: String)
signal recording_stopped(session_dir: String)
signal event_recorded(event: Dictionary)

const SCHEMA_VERSION := 2
const EVENTS_FILENAME := "events.jsonl"
const SAMPLES_FILENAME := "samples.bin"
const METADATA_FILENAME := "metadata.json"
const SUMMARY_FILENAME := "summary.json"

@export var output_root := "user://study_data"
@export_range(1, 16, 1) var sample_every_n_physics_ticks := 1
@export_range(0.1, 10.0, 0.1) var flush_interval_seconds := 1.0
@export_group("Hand replay")
## Records local Skeleton3D bone poses so replay can bend the actual player
## hand meshes. Disable only when hand animation is irrelevant to the study.
@export var record_hand_skeletons := true

var participant_id := "P000"
var condition_id := "unassigned"
var trial_id := "trial_001"
var task_id := "task"

var _head: Node3D
var _left_hand: Node3D
var _right_hand: Node3D
var _input_observer: StudyInputObserver
var _left_skeleton: Skeleton3D
var _right_skeleton: Skeleton3D
var _left_bone_pose_cache: Array[Transform3D] = []
var _right_bone_pose_cache: Array[Transform3D] = []
var _left_uses_modifier_cache := false
var _right_uses_modifier_cache := false

var _recording := false
var _session_dir := ""
var _start_us := 0
var _physics_tick := 0
var _sample_count := 0
var _event_count := 0
var _flush_accumulator := 0.0
var _events_file: FileAccess
var _samples_file: FileAccess


func configure(
	head: Node3D,
	left_hand: Node3D,
	right_hand: Node3D,
	input_observer: StudyInputObserver
) -> void:
	_head = head
	_left_hand = left_hand
	_right_hand = right_hand
	_input_observer = input_observer
	_left_skeleton = _find_skeleton(_left_hand)
	_right_skeleton = _find_skeleton(_right_hand)
	_left_uses_modifier_cache = _connect_skeleton_modifiers(_left_skeleton, &"left")
	_right_uses_modifier_cache = _connect_skeleton_modifiers(_right_skeleton, &"right")
	_refresh_bone_pose_cache(&"left")
	_refresh_bone_pose_cache(&"right")


func set_context(
	new_participant_id: String,
	new_condition_id: String,
	new_trial_id: String,
	new_task_id: String
) -> void:
	participant_id = new_participant_id
	condition_id = new_condition_id
	trial_id = new_trial_id
	task_id = new_task_id


func is_recording() -> bool:
	return _recording


func get_session_dir() -> String:
	return _session_dir


func start_recording(extra_metadata: Dictionary = {}) -> bool:
	if _recording:
		push_warning("StudyRecorder is already recording.")
		return false

	if participant_id.strip_edges().is_empty() or condition_id.strip_edges().is_empty() or trial_id.strip_edges().is_empty():
		push_error("Participant, condition, and trial IDs must not be empty.")
		return false

	if not _validate_trackables():
		return false

	_session_dir = _make_session_directory()
	if _session_dir.is_empty():
		return false

	_events_file = FileAccess.open(_session_dir.path_join(EVENTS_FILENAME), FileAccess.WRITE)
	if not _events_file:
		push_error("Unable to open events file: %s" % FileAccess.get_open_error())
		return false

	_samples_file = FileAccess.open(_session_dir.path_join(SAMPLES_FILENAME), FileAccess.WRITE)
	if not _samples_file:
		push_error("Unable to open samples file: %s" % FileAccess.get_open_error())
		_events_file = null
		return false

	_start_us = Time.get_ticks_usec()
	_physics_tick = 0
	_sample_count = 0
	_event_count = 0
	_flush_accumulator = 0.0
	_recording = true

	var metadata := _base_metadata()
	metadata.merge(extra_metadata, true)
	_write_json_file(_session_dir.path_join(METADATA_FILENAME), metadata)

	_samples_file.store_var({
		"schema_version": SCHEMA_VERSION,
		"record_type": "sample_stream_header",
		"physics_ticks_per_second": Engine.physics_ticks_per_second,
		"sample_every_n_physics_ticks": sample_every_n_physics_ticks,
		"hand_skeletons": {
			"left": _skeleton_metadata(_left_skeleton),
			"right": _skeleton_metadata(_right_skeleton),
		},
	})

	record_event(&"recording_started", {
		"session_dir": _session_dir,
	})
	# Task callbacks initialize object poses before the first captured sample.
	recording_started.emit(_session_dir)
	_write_sample()
	print("Study recording started: %s" % ProjectSettings.globalize_path(_session_dir))
	return true


func stop_recording(reason := "manual") -> void:
	if not _recording:
		return

	_write_sample()
	record_event(&"recording_stopped", {"reason": reason})

	var duration_us := Time.get_ticks_usec() - _start_us
	var summary := {
		"schema_version": SCHEMA_VERSION,
		"participant_id": participant_id,
		"condition_id": condition_id,
		"trial_id": trial_id,
		"task_id": task_id,
		"duration_us": duration_us,
		"duration_seconds": float(duration_us) / 1_000_000.0,
		"event_count": _event_count,
		"sample_count": _sample_count,
	}

	_write_json_file(_session_dir.path_join(SUMMARY_FILENAME), summary)

	if _events_file:
		_events_file.flush()
	if _samples_file:
		_samples_file.flush()

	_events_file = null
	_samples_file = null
	_recording = false

	var finished_dir := _session_dir
	recording_stopped.emit(finished_dir)
	print("Study recording stopped: %s" % ProjectSettings.globalize_path(finished_dir))


func record_event(event_type: StringName, payload: Dictionary = {}) -> void:
	if not _recording or not _events_file:
		return

	var event := {
		"schema_version": SCHEMA_VERSION,
		"t_us": Time.get_ticks_usec() - _start_us,
		"physics_tick": _physics_tick,
		"participant_id": participant_id,
		"condition_id": condition_id,
		"trial_id": trial_id,
		"task_id": task_id,
		"event_type": String(event_type),
		"payload": _json_safe(payload),
	}

	_events_file.store_line(JSON.stringify(event))
	_event_count += 1
	event_recorded.emit(event)


func _physics_process(delta: float) -> void:
	if not _recording:
		return

	_physics_tick += 1
	_flush_accumulator += delta

	if _physics_tick % sample_every_n_physics_ticks == 0:
		_write_sample()

	if _flush_accumulator >= flush_interval_seconds:
		_flush_accumulator = 0.0
		if _events_file:
			_events_file.flush()
		if _samples_file:
			_samples_file.flush()


func _write_sample() -> void:
	if not _samples_file:
		return

	var sample := {
		"t_us": Time.get_ticks_usec() - _start_us,
		"physics_tick": _physics_tick,
		"head": _head.global_transform if is_instance_valid(_head) else Transform3D.IDENTITY,
		"left_hand": _left_hand.global_transform if is_instance_valid(_left_hand) else Transform3D.IDENTITY,
		"right_hand": _right_hand.global_transform if is_instance_valid(_right_hand) else Transform3D.IDENTITY,
		"inputs": _input_observer.capture_state() if is_instance_valid(_input_observer) else {},
		"trackables": _capture_trackables(),
	}
	if record_hand_skeletons:
		sample["left_hand_bones"] = _capture_bone_poses(_left_skeleton, _left_bone_pose_cache, _left_uses_modifier_cache)
		sample["right_hand_bones"] = _capture_bone_poses(_right_skeleton, _right_bone_pose_cache, _right_uses_modifier_cache)

	_samples_file.store_var(sample)
	_sample_count += 1


func _find_skeleton(root: Node) -> Skeleton3D:
	if not is_instance_valid(root):
		return null
	if root is Skeleton3D:
		return root as Skeleton3D
	var matches := root.find_children("*", "Skeleton3D", true, false)
	return matches[0] as Skeleton3D if not matches.is_empty() else null


func _connect_skeleton_modifiers(skeleton: Skeleton3D, side: StringName) -> bool:
	if not is_instance_valid(skeleton):
		return false
	var found := false
	for node: Node in skeleton.find_children("*", "SkeletonModifier3D", true, false):
		var modifier := node as SkeletonModifier3D
		if not modifier:
			continue
		found = true
		var callback := Callable(self, "_on_skeleton_modified").bind(side)
		if not modifier.modification_processed.is_connected(callback):
			modifier.modification_processed.connect(callback)
	return found


func _on_skeleton_modified(side: StringName) -> void:
	# Godot exposes modifier-produced final poses only while this signal fires.
	_refresh_bone_pose_cache(side)


func _refresh_bone_pose_cache(side: StringName) -> void:
	var skeleton := _left_skeleton if side == &"left" else _right_skeleton
	var target := _left_bone_pose_cache if side == &"left" else _right_bone_pose_cache
	target.clear()
	if is_instance_valid(skeleton):
		for bone_index: int in skeleton.get_bone_count():
			target.append(skeleton.get_bone_pose(bone_index))


func _capture_bone_poses(
	skeleton: Skeleton3D,
	cached: Array[Transform3D],
	use_modifier_cache: bool
) -> Array[Transform3D]:
	if not is_instance_valid(skeleton):
		return []
	if use_modifier_cache and cached.size() == skeleton.get_bone_count():
		return cached.duplicate()
	var poses: Array[Transform3D] = []
	for bone_index: int in skeleton.get_bone_count():
		poses.append(skeleton.get_bone_pose(bone_index))
	return poses


func _skeleton_metadata(skeleton: Skeleton3D) -> Dictionary:
	if not record_hand_skeletons or not is_instance_valid(skeleton):
		return {}
	var names: Array[String] = []
	for bone_index: int in skeleton.get_bone_count():
		names.append(skeleton.get_bone_name(bone_index))
	return {
		"bone_names": names,
		"bone_count": names.size(),
	}


func _validate_trackables() -> bool:
	var seen: Dictionary = {}
	var valid := true
	for node: Node in get_tree().get_nodes_in_group(&"study_trackable"):
		if not node is StudyTrackable:
			continue
		var trackable := node as StudyTrackable
		if trackable.study_id.is_empty():
			push_warning("A StudyTrackable has an empty study_id and will not be recorded: %s" % trackable.get_path())
			continue
		var key := String(trackable.study_id)
		if seen.has(key):
			push_error("Duplicate StudyTrackable ID '%s': %s and %s" % [key, seen[key], trackable.get_path()])
			valid = false
		else:
			seen[key] = trackable.get_path()
	return valid


func _capture_trackables() -> Dictionary:
	var result: Dictionary = {}
	for node: Node in get_tree().get_nodes_in_group(&"study_trackable"):
		if not node is StudyTrackable:
			continue
		var trackable := node as StudyTrackable
		if trackable.study_id.is_empty():
			continue
		result[String(trackable.study_id)] = trackable.capture_state()
	return result


func _base_metadata() -> Dictionary:
	var metadata := {
		"schema_version": SCHEMA_VERSION,
		"participant_id": participant_id,
		"condition_id": condition_id,
		"trial_id": trial_id,
		"task_id": task_id,
		"created_unix_time": Time.get_unix_time_from_system(),
		"scene_file": get_tree().current_scene.scene_file_path if get_tree().current_scene else "",
		"godot_version": Engine.get_version_info(),
		"physics_ticks_per_second": Engine.physics_ticks_per_second,
		"sample_every_n_physics_ticks": sample_every_n_physics_ticks,
		"hand_skeleton_recording": {
			"enabled": record_hand_skeletons,
			"left_found": is_instance_valid(_left_skeleton),
			"right_found": is_instance_valid(_right_skeleton),
		},
	}

	if is_instance_valid(_input_observer):
		metadata["input_devices"] = _input_observer.get_device_metadata()

	return _json_safe(metadata)


func _make_session_directory() -> String:
	var now := Time.get_datetime_dict_from_system()
	var timestamp := "%04d%02d%02d_%02d%02d%02d_%03d" % [
		int(now["year"]),
		int(now["month"]),
		int(now["day"]),
		int(now["hour"]),
		int(now["minute"]),
		int(now["second"]),
		Time.get_ticks_msec() % 1000,
	]
	var safe_participant := _safe_filename(participant_id)
	var safe_condition := _safe_filename(condition_id)
	var safe_trial := _safe_filename(trial_id)
	var directory_name := "%s_%s_%s_%s" % [
		timestamp,
		safe_participant,
		safe_condition,
		safe_trial,
	]
	var path := output_root.path_join(directory_name)
	var absolute_path := ProjectSettings.globalize_path(path)
	var error := DirAccess.make_dir_recursive_absolute(absolute_path)
	if error != OK:
		push_error("Unable to create study directory '%s': %s" % [absolute_path, error_string(error)])
		return ""
	return path


func _safe_filename(value: String) -> String:
	var result := value.strip_edges()
	for character: String in ["/", "\\", ":", "*", "?", "\"", "<", ">", "|", " "]:
		result = result.replace(character, "_")
	return result if not result.is_empty() else "unset"


func _write_json_file(path: String, data: Dictionary) -> void:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file:
		push_error("Unable to write JSON file '%s': %s" % [path, FileAccess.get_open_error()])
		return
	file.store_string(JSON.stringify(_json_safe(data), "\t"))


func _json_safe(value: Variant) -> Variant:
	if value == null or value is bool or value is int or value is float or value is String:
		return value
	if value is StringName:
		return String(value)
	if value is Vector2:
		var vector2: Vector2 = value
		return [vector2.x, vector2.y]
	if value is Vector3:
		var vector3: Vector3 = value
		return [vector3.x, vector3.y, vector3.z]
	if value is Quaternion:
		var quaternion: Quaternion = value
		return [quaternion.x, quaternion.y, quaternion.z, quaternion.w]
	if value is Basis:
		var basis: Basis = value
		return {
			"x": _json_safe(basis.x),
			"y": _json_safe(basis.y),
			"z": _json_safe(basis.z),
		}
	if value is Transform3D:
		var transform: Transform3D = value
		return {
			"basis": _json_safe(transform.basis),
			"origin": _json_safe(transform.origin),
		}
	if value is Array:
		var array_result: Array = []
		for item: Variant in value:
			array_result.append(_json_safe(item))
		return array_result
	if value is Dictionary:
		var dictionary_result: Dictionary = {}
		for key: Variant in value:
			dictionary_result[str(key)] = _json_safe(value[key])
		return dictionary_result
	return str(value)
