extends SceneTree

# Run with isolated XDG_DATA_HOME; never reads or writes participant data.
var failures := 0

func check(value: bool, message: String) -> void:
	if not value:
		failures += 1
		push_error(message)

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var head_tracker := XRPositionalTracker.new()
	head_tracker.type = XRServer.TRACKER_HEAD
	head_tracker.name = &"head"
	head_tracker.set_pose(&"default", Transform3D.IDENTITY, Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	XRServer.add_tracker(head_tracker)
	var stage := load("res://study/study_suite_stage.tscn").instantiate() as StudySuiteRunner
	root.add_child(stage)
	await process_frame
	var fixture_root := "/tmp/xr-inspection-test-%s" % Time.get_ticks_usec()
	stage.runtime.recorder.output_root = fixture_root
	var original_files := {}
	for status: String in ["complete", "invalid", "partial"]:
		var path := fixture_root.path_join(status)
		DirAccess.make_dir_recursive_absolute(path)
		var metadata := {"participant_id": "PTEST", "task_id": "pointing", "trial_id": status,
			"trial_preflight": {"extensions": {"StudySuiteStage": {"task_configuration": {
				"ring_diameter_px": 460, "target_width_px": 80, "measured_selection_count": 18}}}}}
		if status == "complete":
			metadata.trial_preflight.extensions.StudySuiteStage["task_world_transform"] = stage.runtime.recorder._json_safe(Transform3D.IDENTITY)
		var file := FileAccess.open(path.path_join("metadata.json"), FileAccess.WRITE)
		file.store_string(JSON.stringify(metadata))
		file.close()
		file = FileAccess.open(path.path_join("samples.bin"), FileAccess.WRITE)
		file.store_var({"schema_version": 2})
		for index: int in 2:
			file.store_var({"t_us": index * 1000000, "physics_tick": index * 60,
				"head": Transform3D.IDENTITY, "trackables": {"pointing_task_state": {
					"properties": {"recorded_active_target_index": index}}}})
		file.close()
		file = FileAccess.open(path.path_join("events.jsonl"), FileAccess.WRITE)
		file.store_line(JSON.stringify({"t_us": 500000, "event_type": "pointing_target_presented", "payload": {}}))
		if status != "partial":
			file.store_line(JSON.stringify({"t_us": 1100000,
				"event_type": "trial_invalidated" if status == "invalid" else "task_completed",
				"payload": {"reason": "spatial_boundary"}}))
		file.close()
		for name: String in ["metadata.json", "samples.bin", "events.jsonl"]:
			original_files[path.path_join(name)] = FileAccess.get_file_as_bytes(path.path_join(name))
	stage._open_inspection_list()
	check(stage._inspection_sessions.size() == 3, "All attempt statuses must remain selectable")
	for index: int in 3:
		stage._inspection_index = index
		stage._open_inspection_session()
		check(stage._state == StudySuiteRunner.SuiteState.INSPECT_VIEW, "Attempt opens")
		check(not stage.runtime.is_recording(), "Inspection must not record")
		check(is_zero_approx(stage.runtime.replay.get_world_from_recorded().origin.y), "Viewer height does not offset recorded floor")
		stage.runtime.replay.seek_normalized(0.25)
		var task := stage._current_task.get_node("Viewport/Task") as StudyPointingTask
		check(task.recorded_active_target_index == 0, "Must not display a future sample's target")
		stage.runtime.replay.step_inspection_event(1)
		check(is_equal_approx(stage.runtime.replay.get_inspection_status().seconds, 0.5), "Event seek")
		stage.runtime.replay.seek_normalized(1.0)
		check(task.recorded_active_target_index == 1, "Final sample target is restored")
		if stage._inspection_sessions[index].status != "partial":
			check(is_equal_approx(stage.runtime.replay.get_inspection_status().seconds, 1.1), "Terminal event after last sample is reachable")
		stage._exit_inspection_session()
		await process_frame
	for path: String in original_files:
		check(FileAccess.get_file_as_bytes(path) == original_files[path], "Inspection altered source: " + path)
	# Legacy grab sessions have placement events but no recorded progress field.
	var grab_path := fixture_root.path_join("grab_progress")
	DirAccess.make_dir_recursive_absolute(grab_path)
	var grab_meta := {"participant_id": "PTEST", "task_id": "grab_place", "trial_id": "grab_progress",
		"trial_preflight": {"extensions": {"StudySuiteStage": {"task_configuration": StudyTrialCatalog.PRACTICE.grab_place}}}}
	var grab_file := FileAccess.open(grab_path.path_join("metadata.json"), FileAccess.WRITE)
	grab_file.store_string(JSON.stringify(grab_meta))
	grab_file.close()
	grab_file = FileAccess.open(grab_path.path_join("samples.bin"), FileAccess.WRITE)
	grab_file.store_var({"schema_version": 2})
	for time_us: int in [0, 2000000]:
		grab_file.store_var({"t_us": time_us, "physics_tick": time_us / 10000, "head": Transform3D.IDENTITY})
	grab_file.close()
	grab_file = FileAccess.open(grab_path.path_join("events.jsonl"), FileAccess.WRITE)
	for index: int in 3:
		grab_file.store_line(JSON.stringify({"t_us": (index + 1) * 500000, "event_type": "placement_item_succeeded", "payload": {"object_id": ["course_cube", "course_sphere", "course_cylinder"][index]}}))
	grab_file.close()
	var grab_bytes := FileAccess.get_file_as_bytes(grab_path.path_join("events.jsonl"))
	stage._state = StudySuiteRunner.SuiteState.HOME
	stage._open_inspection_list()
	for index: int in stage._inspection_sessions.size():
		if stage._inspection_sessions[index].path == grab_path:
			stage._inspection_index = index
	stage._open_inspection_session()
	var grab_task := stage._current_task as StudyGrabPlaceTask
	check(grab_task != null, "Grab recording opens")
	stage.runtime.replay.seek_seconds(1.6)
	check(grab_task._target_labels.all(func(label): return label.text == "Done"), "Replay shows all placement completions")
	stage.runtime.replay.seek_seconds(0.75)
	check(grab_task._target_labels[0].text == "Done" and grab_task._target_labels[1].text == "Place here", "Backward seek restores remaining count")
	stage.runtime.replay.seek_seconds(0.0)
	check(grab_task._target_labels.all(func(label): return label.text == "Place here"), "Replay start restores initial count")
	check(FileAccess.get_file_as_bytes(grab_path.path_join("events.jsonl")) == grab_bytes, "Progress reconstruction is read-only")
	stage._exit_inspection_session()
	await process_frame
	var body := RigidBody3D.new()
	body.collision_layer = 7
	body.collision_mask = 9
	var trackable := StudyTrackable.new()
	trackable.study_id = &"test_body"
	body.add_child(trackable)
	root.add_child(body)
	trackable.begin_replay()
	check(body.freeze and body.collision_layer == 0 and body.collision_mask == 0, "Replay object cannot be physically manipulated")
	trackable.end_replay()
	check(not body.freeze and body.collision_layer == 7 and body.collision_mask == 9, "Replay restores interaction settings")
	body.queue_free()
	var ratings := {"seq_rating": 4}
	stage._pending_rating = {"session_dir": grab_path, "condition_id": "controller_only_v1", "instrument": "SEQ"}
	check(not stage._write_questionnaire("controller_only_v1", {"seq_rating": 0}), "Unanswered rating rejected")
	check(stage._write_questionnaire("controller_only_v1", ratings), "SEQ write succeeds")
	var rating_path := grab_path.path_join("seq_rating.json")
	var rating_bytes := FileAccess.get_file_as_bytes(rating_path)
	check(stage._write_questionnaire("controller_only_v1", ratings), "Resume rating succeeds")
	check(FileAccess.get_file_as_bytes(rating_path) == rating_bytes, "Resume does not overwrite response")
	# A setup discontinuity must not become synthetic travel in older recordings.
	var replay := stage.runtime.replay
	replay._samples = [{"t_us": 0, "head": Transform3D.IDENTITY}, {"t_us": 1000000, "head": Transform3D(Basis.IDENTITY, Vector3(10, 0, 0))}]
	replay._task_started_us = 500000.0
	replay._sample_index = 0
	replay._world_from_recorded = Transform3D.IDENTITY
	check(replay.get_task_start_sample_seconds() == 1.0, "Initial task view uses an actual post-setup sample")
	replay._apply_at_time(750000)
	check(replay._ghost.head.global_position.x == 0.0, "No interpolation across setup boundary")
	replay._apply_at_time(1000000)
	check(replay._ghost.head.global_position.x == 10.0, "Exact post-setup sample is preserved")
	var capture := StudyRecorder.new()
	capture.output_root = fixture_root.path_join("capture_order")
	var capture_head := Node3D.new()
	root.add_child(capture_head)
	root.add_child(capture)
	capture.configure(capture_head, null, null, null)
	capture.recording_started.connect(func(_path: String): capture_head.position.x = 3.0)
	check(capture.start_recording(), "Initialization-order fixture starts")
	capture.stop_recording()
	var recorded := FileAccess.open(capture.get_session_dir().path_join("samples.bin"), FileAccess.READ)
	recorded.get_var()
	var initial: Dictionary = recorded.get_var()
	check(initial.head.origin.x == 3.0, "First sample captures initialized pose")
	capture.queue_free()
	capture_head.queue_free()
	stage.queue_free()
	await process_frame
	print("Inspection regression checks: %s failure(s)" % failures)
	quit(1 if failures else 0)
