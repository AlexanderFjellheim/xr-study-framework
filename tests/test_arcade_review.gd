extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var review = load("res://study/desktop_review.tscn").instantiate()
	root.add_child(review)
	await process_frame
	await process_frame
	while review.worker != null:
		await process_frame
	var count := 0
	for index: int in review.attempts.item_count:
		var session: Dictionary = review.sessions[int(review.attempts.get_item_metadata(index))]
		if session.metadata.get("task_id") != "ball_target":
			continue
		review.open_attempt(index)
		assert(review.stage.runtime.is_replaying())
		var court = review.stage._current_task
		assert(not court.has_node("StudyRuntime") and not court.has_node("PlayerPrefab"))
		assert(not court.get_node("Hoop").scoring_enabled)
		assert(review.analysis_panel.replay_only)
		review._go_to_end()
		for event: Dictionary in review.stage.runtime.replay.get_recorded_events():
			if event.get("event_type") == "task_completed":
				review._go_to_end()
				assert(court.get_node("Hoop").score == int(event.payload.metrics.score))
				assert(court.get_node("Hoop").time_remaining == 0.0)
			if event.get("event_type") == "arcade_clock_started":
				review.stage.runtime.replay.seek_seconds(float(event.t_us) / 1000000.0 + 0.1)
				assert(not court.get_node("Pedestal").visible)
		review.stage.runtime.replay.seek_seconds(0.0)
		assert(court.get_node("Pedestal").visible)
		count += 1
	assert(count > 0, "Run against a library containing arcade recordings")
	print("Arcade review: %d rounds; read-only scene, recorded results and backward seeks passed" % count)
	review.free()
	quit()
