extends SceneTree

func _initialize() -> void:
	run.call_deferred()

func run() -> void:
	var review = load("res://study/desktop_review.tscn").instantiate()
	root.add_child(review)
	await process_frame
	await process_frame
	if "--sync-test" in OS.get_cmdline_user_args():
		review.sync_quest()
		while review.worker != null:
			await process_frame
		print("UI sync: " + review.detail.text)
	while review.worker != null:
		await process_frame
	assert(review.tabs.get_tab_title(0) == "Replay")
	assert(review.tabs.get_tab_title(1) == "Plots & metrics")
	review._set_split_view(true)
	await process_frame
	assert(review.replay_page.get_parent() == review.split_view and review.analysis_panel.visible)
	review._set_split_view(false)
	assert(review.replay_page.get_parent() == review.split_view and review.replay_page.visible and not review.analysis_panel.visible)
	var hashes := {}
	for session: Dictionary in review.sessions:
		for filename: String in ["metadata.json", "samples.bin", "events.jsonl", "summary.json"]:
			var path := String(session.path).path_join(filename)
			if FileAccess.file_exists(path):
				hashes[path] = FileAccess.get_sha256(path)
	if review.attempts.item_count >= 2:
		review.attempts.deselect_all()
		review.attempts.select(0, false)
		review._on_attempt_multi_selected(0, true)
		review.attempts.select(1, false)
		review._on_attempt_multi_selected(1, true)
		assert(review.attempts.get_selected_items().size() == 2)
		review._on_delete_pressed()
		assert(review._delete_paths.size() == 2)
		review.get_node("DeleteDialog").hide()
	var failures := 0
	var count: int = review.attempts.item_count
	for index: int in count:
		review.open_attempt(index)
		var arcade: bool = review.sessions[review.stage._inspection_index].metadata.get("task_id") == "ball_target"
		assert(review.stage.get_node("DirectionalLight3D").visible == (review._stage_light_visible and not arcade))
		assert((review.stage.get_node("WorldEnvironment").environment == null) == arcade)
		if not review.stage.runtime.is_replaying():
			failures += 1
			continue
		if review.analysis_panel.charts.is_empty():
			if not review.analysis_panel.replay_only:
				failures += 1
		else:
			var panel = review.analysis_panel
			for chart: Dictionary in panel.charts:
				if not chart.points.is_empty():
					panel.seek_requested.emit(chart.points[0].seconds)
					if absf(review.stage.runtime.replay.get_inspection_status().seconds - chart.points[0].seconds) > 0.01:
						failures += 1
			panel.compare.button_pressed = true
			panel.include_excluded.button_pressed = true
			panel.update_view()
			panel.export_csv("/tmp/review-comparison-test.csv")
			panel.compare.button_pressed = false
		review._go_to_end()
		assert(is_equal_approx(review.stage.runtime.replay.get_inspection_status().seconds, review.timeline.max_value))
		review._go_to_beginning()
		assert(not review.follow_timeline)
		assert(is_equal_approx(review.stage.runtime.replay.get_inspection_status().seconds, review.stage.runtime.replay.get_task_start_sample_seconds()))
		review.stage.runtime.replay.seek_normalized(0.5)
		await process_frame
		review.stage.runtime.replay.seek_normalized(1)
		await process_frame
	for path: String in hashes:
		if FileAccess.get_sha256(path) != hashes[path]:
			failures += 1
			push_error("Review changed source: " + path)
	# Follow seeks in both directions, preserve a clicked duplicate, and clear
	# selection before the first event without emitting another seek request.
	review.events.clear()
	for seconds: float in [1.0, 2.0, 2.0, 4.0]:
		var row: int = review.events.add_item(str(seconds))
		review.events.set_item_metadata(row, seconds)
	review.active_event = -1
	review._follow_event(3.0)
	assert(review.events.get_selected_items()[0] == 2)
	review._follow_event(1.5)
	assert(review.events.get_selected_items()[0] == 0)
	review.events.select(1)
	review._follow_event(2.0, true)
	assert(review.events.get_selected_items()[0] == 1)
	review._follow_event(0.0)
	assert(review.events.get_selected_items().is_empty())
	print("Desktop review: %d attempts, %d failures" % [count, failures])
	if "--capture" in OS.get_cmdline_user_args():
		if count > 0:
			review.open_attempt(count - 1)
			review.stage.runtime.replay.seek_normalized(0.5)
		await process_frame
		if "--plots" in OS.get_cmdline_user_args():
			review.tabs.current_tab = 1
			for index: int in count:
				if review.sessions[int(review.attempts.get_item_metadata(index))].metadata.get("task_id") == "pointing":
					review.open_attempt(index)
					break
		if "--scatter" in OS.get_cmdline_user_args():
			review.analysis_panel.selector.select(1)
			review.analysis_panel.update_view()
		if "--comparison" in OS.get_cmdline_user_args():
			for index: int in count:
				var metadata: Dictionary = review.sessions[int(review.attempts.get_item_metadata(index))].metadata
				if metadata.get("participant_id") == "P007" and metadata.get("task_id") == "grab_place":
					review.open_attempt(index)
					break
			review.analysis_panel.compare.button_pressed = true
			review.analysis_panel.update_view()
		await process_frame
		if "--split" in OS.get_cmdline_user_args():
			review._set_split_view(true)
			review._seek_review(2.0)
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/tmp/xr-desktop-review.png")
		if "--archive-dialog" in OS.get_cmdline_user_args():
			root.gui_embed_subwindows = true
			review._on_archive_pressed()
			await process_frame
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("/tmp/xr-review-archive-dialog.png")
			review.archive_dialog.hide()
		if "--dropdown" in OS.get_cmdline_user_args():
			review.analysis_panel.compare.button_pressed = false
			review.analysis_panel.selector.show_popup()
			await process_frame
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("/tmp/xr-review-dropdown.png")
			review.analysis_panel.selector.get_popup().hide()
			await process_frame
			var plot: Control = review.analysis_panel.plot
			if not plot.screen_points.is_empty():
				var motion := InputEventMouseMotion.new()
				motion.position = plot.global_position + plot.screen_points[0]
				Input.parse_input_event(motion)
				await create_timer(1.0).timeout
				await RenderingServer.frame_post_draw
				root.get_texture().get_image().save_png("/tmp/xr-review-tooltip.png")
		if "--dialog" in OS.get_cmdline_user_args():
			root.gui_embed_subwindows = true
			review.analysis_panel._on_export_pressed()
			await process_frame
			await RenderingServer.frame_post_draw
			root.get_texture().get_image().save_png("/tmp/xr-review-dialog.png")
			review.analysis_panel.export_dialog.hide()
		if "--hover" in OS.get_cmdline_user_args():
			var control: Control = review.side_by_side
			var initial_size := control.size
			var motion := InputEventMouseMotion.new()
			motion.position = control.get_global_rect().get_center()
			Input.parse_input_event(motion)
			await process_frame
			await RenderingServer.frame_post_draw
			assert(control.size == initial_size)
			root.get_texture().get_image().save_png("/tmp/xr-review-hover.png")
	root.remove_child(review)
	review.queue_free()
	await process_frame
	quit(1 if failures or count == 0 else 0)
