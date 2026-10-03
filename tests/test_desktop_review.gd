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
	var hashes := {}
	for session: Dictionary in review.sessions:
		for filename: String in ["metadata.json", "samples.bin", "events.jsonl", "summary.json"]:
			var path := String(session.path).path_join(filename)
			if FileAccess.file_exists(path):
				hashes[path] = FileAccess.get_sha256(path)
	var failures := 0
	var count: int = review.attempts.item_count
	for index: int in count:
		review.open_attempt(index)
		if not review.stage.runtime.is_replaying():
			failures += 1
			continue
		review.stage.runtime.replay.seek_normalized(0.5)
		await process_frame
		review.stage.runtime.replay.seek_normalized(1)
		await process_frame
	for path: String in hashes:
		if FileAccess.get_sha256(path) != hashes[path]:
			failures += 1
			push_error("Review changed source: " + path)
	print("Desktop review: %d attempts, %d failures" % [count, failures])
	if "--capture" in OS.get_cmdline_user_args():
		if count > 0:
			review.open_attempt(count - 1)
			review.stage.runtime.replay.seek_normalized(0.5)
		await process_frame
		await RenderingServer.frame_post_draw
		root.get_texture().get_image().save_png("/tmp/xr-desktop-review.png")
	root.remove_child(review)
	review.queue_free()
	await process_frame
	quit(1 if failures or count == 0 else 0)
