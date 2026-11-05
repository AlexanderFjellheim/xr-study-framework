class_name StudyReplay
extends Node

signal replay_started(session_dir: String)
signal replay_event(event: Dictionary)
signal position_applied(time_us: float)
signal replay_finished()
signal replay_status_changed(text: String)

const GHOST_SCENE := preload("res://addons/xr_study_framework/scenes/study_replay_ghost.tscn")

@export var output_root := "user://study_data"
@export_range(0.1, 4.0, 0.1) var playback_speed := 1.0
@export_group("Replay appearance")
## Optional replacement scenes. Leave the hand overrides empty to duplicate
## the player's actual hand visual branches. The default head is a simple HMD
## avatar; assign head_visual_override only when the host project has its own.
@export var head_visual_override: PackedScene
@export var left_hand_visual_override: PackedScene
@export var right_hand_visual_override: PackedScene
## Optional paths from each collision-hand root to a smaller visual-only root.
## Leave empty to auto-detect branches containing meshes or a Skeleton3D.
@export var left_hand_visual_path: NodePath
@export var right_hand_visual_path: NodePath
@export_range(0.0, 0.95, 0.05) var ghost_transparency := 0.25

var _stage_root: Node
var _recorder: StudyRecorder
var _head_source: Node3D
var _left_hand_source: Node3D
var _right_hand_source: Node3D
var _ghost: StudyReplayGhost
var _ghost_setup_queued := false
var _samples: Array[Dictionary] = []
var _events: Array[Dictionary] = []
var _trackables: Dictionary = {}
var _session_dir := ""
var _playing := false
var _paused := false
var _playhead_us := 0.0
var _sample_index := 0
var _event_index := 0
var _sample_header: Dictionary = {}
var _task_started_us := -1.0
var pause_at_end := false
var trackable_root: Node
var _inspection_anchor_enabled := false
var _inspection_anchor_head := Transform3D.IDENTITY
var _inspection_distance_m := 1.25
var _world_from_recorded := Transform3D.IDENTITY

const INSPECTION_EVENTS := [
	"pointing_anchor_selected", "pointing_target_presented",
	"pointing_selection_attempt", "pointing_selection_succeeded",
	"slider_drag_started", "slider_released", "slider_adjustment_succeeded",
	"xr_action_pressed", "object_picked_up", "object_dropped",
	"target_entered", "target_exited", "placement_attempt_failed",
	"placement_item_succeeded", "trial_invalidated", "task_completed",
]


func configure(
	stage_root: Node,
	recorder: StudyRecorder,
	head_source: Node3D,
	left_hand_source: Node3D,
	right_hand_source: Node3D
) -> void:
	_stage_root = stage_root
	_recorder = recorder
	_head_source = head_source
	_left_hand_source = left_hand_source
	_right_hand_source = right_hand_source

	# StudyRuntime is configured while GXDK is still finishing the stage's
	# child setup. Adding another child to the stage at that point is illegal,
	# so create the replay ghost on the next idle turn instead.
	_queue_ghost_setup()


func is_replaying() -> bool:
	return _playing


func is_paused() -> bool:
	return _paused


func get_session_dir() -> String:
	return _session_dir


func set_inspection_anchor(viewer_head: Transform3D, distance_m := 1.25) -> void:
	_inspection_anchor_enabled = true
	_inspection_anchor_head = viewer_head
	_inspection_distance_m = distance_m


func clear_inspection_anchor() -> void:
	_inspection_anchor_enabled = false
	_world_from_recorded = Transform3D.IDENTITY


func get_world_from_recorded() -> Transform3D:
	return _world_from_recorded


func get_initial_recorded_head() -> Transform3D:
	return _samples[0].get("head", Transform3D.IDENTITY) if not _samples.is_empty() else Transform3D.IDENTITY


func _duration_us() -> float:
	var duration := float(_samples.back().get("t_us", 0)) if not _samples.is_empty() else 0.0
	if not _events.is_empty():
		duration = maxf(duration, float(_events.back().get("t_us", 0)))
	return duration


func get_inspection_status() -> Dictionary:
	var tick := -1
	if not _samples.is_empty():
		tick = int(_samples[_sample_index].get("physics_tick", -1))
	var last_event := ""
	for index: int in range(_event_index - 1, -1, -1):
		var event_type := String(_events[index].get("event_type", ""))
		if INSPECTION_EVENTS.has(event_type):
			last_event = _inspection_event_label(_events[index])
			break
	return {
		"seconds": _playhead_us / 1_000_000.0,
		"duration_seconds": _duration_us() / 1_000_000.0 if not _samples.is_empty() else 0.0,
		"physics_tick": tick,
		"event": last_event,
		"paused": _paused,
	}


func _inspection_event_label(event: Dictionary) -> String:
	var label := String(event.get("event_type", "event")).replace("_", " ")
	var payload := event.get("payload", {}) as Dictionary
	for field: String in ["object_id", "target_index", "selection_index", "reason", "value"]:
		if payload.has(field):
			return "%s  •  %s: %s" % [label, field.replace("_", " "), str(payload[field])]
	return label


func step_inspection_event(direction: int) -> void:
	if not _playing or direction == 0:
		return
	if direction > 0:
		for event: Dictionary in _events:
			if INSPECTION_EVENTS.has(String(event.get("event_type", ""))) and float(event.get("t_us", 0)) > _playhead_us + 1.0:
				_seek_time(float(event.get("t_us", 0)))
				return
	else:
		for index: int in range(_events.size() - 1, -1, -1):
			var event := _events[index]
			if INSPECTION_EVENTS.has(String(event.get("event_type", ""))) and float(event.get("t_us", 0)) < _playhead_us - 1.0:
				_seek_time(float(event.get("t_us", 0)))
				return


func play_latest() -> bool:
	var latest := find_latest_session(output_root)
	if latest.is_empty():
		push_warning("No study recording was found in %s." % output_root)
		replay_status_changed.emit("No recording found")
		return false
	return play_session(latest)


func play_session(session_dir: String) -> bool:
	if is_instance_valid(_recorder) and _recorder.is_recording():
		push_warning("Stop recording before replaying.")
		return false

	# This also repairs an orphaned ghost if an earlier add_child() failed.
	if not _ensure_ghost():
		push_error("Replay cannot start because the replay ghost is not ready.")
		replay_status_changed.emit("Replay ghost unavailable")
		return false

	stop_replay()
	if not _load_session(session_dir):
		return false
	_world_from_recorded = Transform3D.IDENTITY
	if _inspection_anchor_enabled:
		var recorded_head: Transform3D = _samples[0].get("head", Transform3D.IDENTITY)
		var recorded_frame := _yaw_frame(recorded_head)
		var viewer_frame := _yaw_frame(_inspection_anchor_head)
		var desired_head := Transform3D(
			viewer_frame.basis,
			viewer_frame.origin - viewer_frame.basis.z * _inspection_distance_m
		)
		_world_from_recorded = desired_head * recorded_frame.affine_inverse()
		# Reposition horizontally; differing viewer heights must not lift the floor.
		_world_from_recorded.origin.y = 0.0

	_ghost.reset_visuals()
	_ghost.configure_visuals(
		_head_source,
		_left_hand_source,
		_right_hand_source,
		head_visual_override,
		left_hand_visual_override,
		right_hand_visual_override,
		left_hand_visual_path,
		right_hand_visual_path,
		ghost_transparency
	)
	var skeletons: Dictionary = _sample_header.get("hand_skeletons", {})
	_ghost.configure_bone_layouts(
		skeletons.get("left", {}),
		skeletons.get("right", {})
	)

	_cache_trackables()
	for value: Variant in _trackables.values():
		if not is_instance_valid(value):
			continue
		var trackable := value as StudyTrackable
		if trackable:
			trackable.begin_replay()

	_session_dir = session_dir
	_playhead_us = 0.0
	_sample_index = 0
	_event_index = 0
	_paused = false
	_playing = true
	_ghost.visible = true

	_apply_at_time(0.0)
	replay_started.emit(session_dir)
	replay_status_changed.emit("Replaying %s" % session_dir.get_file())
	return true


func toggle_pause() -> void:
	if not _playing:
		return
	_paused = not _paused
	replay_status_changed.emit("Replay paused" if _paused else "Replay playing")


func stop_replay() -> void:
	if not _playing and _samples.is_empty():
		return

	_playing = false
	_paused = false
	if is_instance_valid(_ghost):
		_ghost.visible = false

	for value: Variant in _trackables.values():
		if not is_instance_valid(value):
			continue
		var trackable := value as StudyTrackable
		if trackable:
			trackable.end_replay()

	_trackables.clear()
	_samples.clear()
	_events.clear()
	_sample_index = 0
	_event_index = 0
	_playhead_us = 0.0
	replay_finished.emit()
	replay_status_changed.emit("Replay stopped")


func seek_normalized(value: float) -> void:
	if _samples.is_empty():
		return
	var duration_us := _duration_us()
	_seek_time(clampf(value, 0.0, 1.0) * duration_us)


func _seek_time(time_us: float) -> void:
	_playhead_us = time_us
	_sample_index = 0
	_event_index = 0
	while _event_index < _events.size() and float(_events[_event_index].get("t_us", 0)) <= _playhead_us:
		_event_index += 1
	_apply_at_time(_playhead_us)


func _process(delta: float) -> void:
	if not _playing or _paused or _samples.is_empty():
		return

	_playhead_us += delta * playback_speed * 1_000_000.0
	_process_events()
	_apply_at_time(_playhead_us)

	var duration_us := _duration_us()
	if _playhead_us >= duration_us:
		if pause_at_end:
			_playhead_us = duration_us
			_paused = true
			replay_status_changed.emit("Replay at end")
		else:
			stop_replay()


func _queue_ghost_setup() -> void:
	if _ghost_setup_queued:
		return
	_ghost_setup_queued = true
	_ensure_ghost.call_deferred()


func _ensure_ghost() -> bool:
	_ghost_setup_queued = false

	if not is_instance_valid(_stage_root):
		push_error("StudyReplay has no valid stage root.")
		return false

	if not is_instance_valid(_ghost):
		_ghost = GHOST_SCENE.instantiate() as StudyReplayGhost

	if not is_instance_valid(_ghost):
		push_error("StudyReplay could not instantiate StudyReplayGhost.")
		return false

	# A failed add_child() leaves the instantiated node alive but orphaned.
	# Add that same instance once the stage is no longer setting up children.
	if not _ghost.is_inside_tree():
		if _ghost.get_parent() != null:
			push_error("StudyReplayGhost has a parent but is not inside the scene tree.")
			return false
		_stage_root.add_child(_ghost)

	if not _ghost.is_inside_tree() or not _ghost.is_ready_for_pose():
		push_error("StudyReplayGhost entered the tree without valid pose nodes.")
		return false

	if not _playing:
		_ghost.visible = false
	return true


func _process_events() -> void:
	while _event_index < _events.size():
		var event := _events[_event_index]
		if float(event.get("t_us", 0)) > _playhead_us:
			break
		replay_event.emit(event)
		print("REPLAY EVENT: %s" % event.get("event_type", "unknown"))
		_event_index += 1


func _apply_at_time(time_us: float) -> void:
	if _samples.is_empty() or not is_instance_valid(_ghost):
		return

	while _sample_index + 1 < _samples.size() and float(_samples[_sample_index + 1].get("t_us", 0)) <= time_us:
		_sample_index += 1

	var a := _samples[_sample_index]
	var b := a
	if _sample_index + 1 < _samples.size():
		b = _samples[_sample_index + 1]

	var a_time := float(a.get("t_us", 0))
	var b_time := float(b.get("t_us", a_time))
	var weight := 0.0
	if b_time > a_time:
		weight = clampf((time_us - a_time) / (b_time - a_time), 0.0, 1.0)
	# Initialization is a discontinuity, not recorded object motion.
	if a_time < _task_started_us and b_time >= _task_started_us:
		weight = 0.0

	var head := _interpolate_transform(a.get("head", Transform3D.IDENTITY), b.get("head", Transform3D.IDENTITY), weight)
	var left := _interpolate_transform(a.get("left_hand", Transform3D.IDENTITY), b.get("left_hand", Transform3D.IDENTITY), weight)
	var right := _interpolate_transform(a.get("right_hand", Transform3D.IDENTITY), b.get("right_hand", Transform3D.IDENTITY), weight)
	_ghost.apply_pose(_world_from_recorded * head, _world_from_recorded * left,
		_world_from_recorded * right)
	_ghost.apply_bone_poses(
		_interpolate_bone_poses(a.get("left_hand_bones", []), b.get("left_hand_bones", []), weight),
		_interpolate_bone_poses(a.get("right_hand_bones", []), b.get("right_hand_bones", []), weight)
	)

	_apply_trackables(a.get("trackables", {}), b.get("trackables", {}), weight)
	position_applied.emit(time_us)


func _apply_trackables(a_states: Dictionary, b_states: Dictionary, weight: float) -> void:
	for study_id: Variant in a_states:
		var id_string := str(study_id)
		if not _trackables.has(id_string) or not is_instance_valid(_trackables[id_string]):
			continue

		var a_state: Dictionary = a_states[study_id]
		var b_state: Dictionary = b_states.get(study_id, a_state)
		var state := a_state.duplicate(true)

		if a_state.has("transform") and b_state.has("transform"):
			var a_transform: Transform3D = a_state["transform"]
			var b_transform: Transform3D = b_state["transform"]
			state["transform"] = _world_from_recorded * _interpolate_transform(a_transform, b_transform, weight)

		(_trackables[id_string] as StudyTrackable).apply_state(state)


func _interpolate_transform(a: Transform3D, b: Transform3D, weight: float) -> Transform3D:
	return a.interpolate_with(b, weight)


func _yaw_frame(pose: Transform3D) -> Transform3D:
	var forward := -pose.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.001 else Vector3.FORWARD
	return Transform3D(Basis(Vector3.UP, atan2(-forward.x, -forward.z)), pose.origin)


func _interpolate_bone_poses(a_value: Variant, b_value: Variant, weight: float) -> Array:
	var a: Array = a_value if a_value is Array else []
	var b: Array = b_value if b_value is Array else a
	var result: Array = []
	var count := mini(a.size(), b.size())
	for pose_index: int in count:
		if a[pose_index] is Transform3D and b[pose_index] is Transform3D:
			result.append(_interpolate_transform(a[pose_index], b[pose_index], weight))
	return result


func _cache_trackables() -> void:
	_trackables.clear()
	for node: Node in get_tree().get_nodes_in_group(&"study_trackable"):
		if node is StudyTrackable:
			if is_instance_valid(trackable_root) and not trackable_root.is_ancestor_of(node):
				continue
			var trackable := node as StudyTrackable
			_trackables[String(trackable.study_id)] = trackable


func _load_session(session_dir: String) -> bool:
	_samples.clear()
	_events.clear()
	_sample_header.clear()
	_task_started_us = -1.0

	var samples_path := session_dir.path_join(StudyRecorder.SAMPLES_FILENAME)
	var sample_file := FileAccess.open(samples_path, FileAccess.READ)
	if not sample_file:
		push_error("Unable to open replay samples: %s" % samples_path)
		return false

	if sample_file.get_position() < sample_file.get_length():
		var header := sample_file.get_var()
		if not header is Dictionary:
			push_error("Invalid replay sample header.")
			return false
		_sample_header = header

	while sample_file.get_position() < sample_file.get_length():
		var value := sample_file.get_var()
		if value is Dictionary:
			var sample: Dictionary = value
			_samples.append(sample)

	if _samples.is_empty():
		push_error("Replay contains no samples.")
		return false

	var events_path := session_dir.path_join(StudyRecorder.EVENTS_FILENAME)
	var event_file := FileAccess.open(events_path, FileAccess.READ)
	if event_file:
		while event_file.get_position() < event_file.get_length():
			var line := event_file.get_line().strip_edges()
			if line.is_empty():
				continue
			var parsed := JSON.parse_string(line)
			if parsed is Dictionary:
				var event: Dictionary = parsed
				_events.append(event)
				if (String(event.get("event_type", "")).ends_with("_task_configured") or event.get("event_type") == "task_started") and _task_started_us < 0.0:
					_task_started_us = float(event.get("t_us", 0))

	return true


static func find_latest_session(root: String) -> String:
	var directory := DirAccess.open(root)
	if not directory:
		return ""
	var directories := directory.get_directories()
	if directories.is_empty():
		return ""
	directories.sort()
	return root.path_join(directories[directories.size() - 1])


func get_recorded_events() -> Array[Dictionary]:
	return _events.duplicate(true)


func seek_seconds(seconds: float) -> void:
	if _playing:
		_paused = true
		_seek_time(clampf(seconds * 1_000_000.0, 0.0, _duration_us()))

# Use an observed pose, never extrapolate task setup backwards to time zero.
func get_task_start_sample_seconds() -> float:
	for sample: Dictionary in _samples:
		if float(sample.get("t_us", 0)) >= _task_started_us:
			return float(sample.get("t_us", 0)) / 1e6
	return 0.0
