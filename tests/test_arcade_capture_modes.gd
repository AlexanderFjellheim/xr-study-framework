extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var head := XRPositionalTracker.new()
	head.name = &"head"
	head.type = XRServer.TRACKER_HEAD
	XRServer.add_tracker(head)
	head.set_pose(&"default", Transform3D(Basis.IDENTITY, Vector3(0, 1.7, 0)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
	var scene = load("res://study/exercises/ball_exercise.tscn").instantiate()
	root.add_child(scene)
	await process_frame
	var output := "/tmp/capture-modes-%s" % Time.get_ticks_usec()
	scene.runtime.recorder.output_root = output
	scene.round_seconds = 0.2
	for capture: bool in [false, true, false]:
		scene.capture_enabled = capture
		scene._update_capture_mode()
		var before := DirAccess.get_directories_at(output) if DirAccess.dir_exists_absolute(output) else PackedStringArray()
		scene._on_start_pressed()
		assert(scene.runtime.is_recording() == capture)
		assert(scene.ball.freeze)
		scene._on_capture_button_pressed()
		assert(scene.capture_enabled == capture, "Mode must remain locked during the round")
		scene._on_ball_picked_up(scene.ball, &"exercise_ball", &"left_hand")
		assert(scene.state == scene.State.PLAYING and not scene.ball.freeze)
		scene.hoop.score = 1
		scene.hoop.last_shot = "dunk"
		scene._on_hoop_scored()
		assert(scene._shot_counts.dunk == 1 and scene.get_node("Celebration").emitting)
		await scene.round_timer.timeout
		await process_frame
		assert(scene.state == scene.State.IDLE and not scene.runtime.is_recording())
		assert(scene.pedestal.visible and scene.start_button.enabled and scene.mode_button.enabled)
		var after := DirAccess.get_directories_at(output) if DirAccess.dir_exists_absolute(output) else PackedStringArray()
		assert(after.size() == before.size() + (1 if capture else 0))
		if capture:
			var path: String = scene.runtime.recorder.get_session_dir()
			assert(scene.runtime.replay_session(path))
			scene.runtime.replay.seek_normalized(1.0)
			assert(scene.hoop.score == 1)
			scene.runtime.stop_replay()
	# A fixed-mode batch includes labelled warmups and stops at its configured limit.
	scene._batch = {"id": "test", "mode": "off", "rounds": 1, "warmup": 1}
	scene._round_number = 0
	scene.capture_enabled = false
	scene._update_capture_mode()
	assert(not scene.mode_button.enabled and "Warmup 1/1" in scene.instructions.text)
	scene._on_capture_button_pressed()
	assert(not scene.capture_enabled)
	for number: int in [1, 2]:
		scene._on_start_pressed()
		scene._on_ball_picked_up(scene.ball, &"exercise_ball", &"left_hand")
		await scene.round_timer.timeout
		await process_frame
		assert(scene._round_number == number and not scene.runtime.is_recording())
	assert(not scene.start_button.enabled and "BATCH COMPLETE" in scene.instructions.text)
	scene._on_start_pressed()
	assert(scene._round_number == 2)
	scene.free()
	XRServer.remove_tracker(head)
	print("Capture modes: identical scoring/effects/lifecycle, mode lock, off creates no recording, on replays")
	quit()
