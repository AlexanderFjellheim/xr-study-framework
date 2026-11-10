extends Control

# Researcher-only entry point. Reuses suite reconstruction and StudyReplay.
var stage: StudySuiteRunner
var _stage_environment: Environment
var _stage_light_visible := true
var sessions: Array[Dictionary] = []
var archive := StudyReviewArchive.new()
@onready var archived_attempts: CheckButton = %ArchivedAttempts
@onready var archive_button: Button = %ArchiveAttempt
@onready var archive_dialog: ConfirmationDialog = %ArchiveDialog
@onready var attempts: ItemList = %Attempts
@onready var events: ItemList = %Events
@onready var timeline: HSlider = %Timeline
@onready var status: Label = %Status
@onready var detail: Label = %Detail
@onready var ease_rating: Label = %EaseRating
@onready var sync_button: Button = %SyncQuest
@onready var viewport: SubViewport = %ReplayViewport
@onready var camera: Camera3D = %ReviewCamera
var worker: Thread
var xr_enabled := false
var orbit := Vector2(0.35, -0.15)
var distance := 2.5
@onready var tabs: TabBar = %Tabs
@onready var side_by_side: CheckButton = %SideBySide
var split_enabled := false
@onready var replay_page: VBoxContainer = %Replay
@onready var split_view: HSplitContainer = %SplitView
var follow_timeline := false
var active_event := -1
@onready var analysis_panel: StudyReviewAnalysisPanel = %Analysis
var focus := Vector3(0, 1.3, -2.5)

func _ready() -> void:
	get_window().title = "XR Study — Desktop Review"
	get_window().size = Vector2i(1440, 900)
	_apply_review_layout()
	if "--monado" in OS.get_cmdline_user_args():
		var xr := XRServer.find_interface("OpenXR")
		xr_enabled = xr != null and (xr.is_initialized() or xr.initialize())
		if not xr_enabled:
			status.text = "OpenXR unavailable; using desktop camera."
	else:
		# GXDK expects a head tracker even with the stationary desktop camera.
		var head := XRPositionalTracker.new()
		head.type = XRServer.TRACKER_HEAD
		head.name = &"head"
		head.set_pose(&"default", Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0)), Vector3.ZERO, Vector3.ZERO, XRPose.XR_TRACKING_CONFIDENCE_HIGH)
		XRServer.add_tracker(head)
	stage = preload("res://study/study_suite_stage.tscn").instantiate()
	viewport.add_child(stage)
	_stage_environment = stage.get_node("WorldEnvironment").environment
	_stage_light_visible = stage.get_node("DirectionalLight3D").visible
	await get_tree().process_frame
	stage.get_node("LocalPlayer").process_mode = Node.PROCESS_MODE_DISABLED
	stage.get_node("LocalPlayer").visible = false
	stage._head.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	stage.confirmation_router.set_enabled(false)
	stage._set_pointer_enabled(false)
	stage._set_suite_panel_active(false)
	camera.make_current()
	_update_camera()
	if xr_enabled:
		# XR renders a stereo texture array; keep an ordinary spectator viewport
		# for the clickable desktop UI instead of showing that array as 2D.
		var xr_view := SubViewport.new()
		xr_view.world_3d = viewport.find_world_3d()
		xr_view.size = Vector2i(XRServer.find_interface("OpenXR").get_render_target_size())
		xr_view.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		xr_view.use_xr = true
		add_child(xr_view)
		var origin := XROrigin3D.new()
		xr_view.add_child(origin)
		origin.add_child(XRCamera3D.new())
	refresh()

func refresh() -> void:
	if not is_instance_valid(stage) or worker != null:
		return
	sessions = StudySessionCatalog.list_sessions(stage.runtime.recorder.output_root)
	# Keep related attempts adjacent; the catalog's newest-first order survives within groups.
	sessions.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var am: Dictionary = a.metadata
		var bm: Dictionary = b.metadata
		for key: String in ["participant_id", "condition_id", "task_id"]:
			var av := String(am.get(key, ""))
			var bv := String(bm.get(key, ""))
			if av != bv:
				return av.naturalnocasecmp_to(bv) < 0
		return float(am.get("created_unix_time", 0)) > float(bm.get("created_unix_time", 0))
	)
	_filter_attempts("")
	_load_comparisons()
	status.text = "%d attempts available. Stop Quest recording before Sync Quest." % sessions.size()

func _on_archived_toggled(_enabled: bool) -> void:
	archive_button.text = "Restore selected attempts" if archived_attempts.button_pressed else "Archive selected attempts…"
	_filter_attempts("")

func _on_archive_pressed() -> void:
	if attempts.get_selected_items().is_empty() or worker != null:
		return
	if archived_attempts.button_pressed:
		_set_selected_archived(false)
	else:
		archive_dialog.dialog_text = "Archive %d selected attempts from desktop review?" % attempts.get_selected_items().size() + "\n\nRecording files and the Quest original stay intact. Identical copies from later syncs stay archived. Restore it from Archived attempts. This does not free disk space or change analysis exports."
		archive_dialog.popup_centered(Vector2i(600, 300))

func _on_archive_confirmed() -> void:
	_set_selected_archived(true)

func _set_selected_archived(archived: bool) -> void:
	if worker != null or attempts.get_selected_items().is_empty():
		return
	for item: int in attempts.get_selected_items():
		var path := String(sessions[int(attempts.get_item_metadata(item))].path)
		var error := archive.set_archived(path, archived)
		if error != OK:
			detail.text = "Could not save archive preference: " + error_string(error)
			return
	if stage._state == StudySuiteRunner.SuiteState.INSPECT_VIEW:
		stage._exit_inspection_session()
	_update_ease_rating("")
	events.clear()
	active_event = -1
	analysis_panel.show_attempt("", [], "")
	refresh()
	detail.text = "Attempt archived. Restore it from Archived attempts." if archived else "Attempt restored to the active library."

func _filter_attempts(query: String) -> void:
	attempts.clear()
	archive_button.disabled = true
	for index: int in sessions.size():
		var session := sessions[index]
		if archive.contains(String(session.path)) != archived_attempts.button_pressed:
			continue
		var meta := session.metadata as Dictionary
		var source := "Quest" if "/quest/" in String(session.path) else "Desktop / imported"
		var condition := String(meta.get("condition_id", "?")).replace("controller_only_v1", "Controllers").replace("hand_tracking_only_v1", "Hands").replace("hand_tracking_finger_joystick_v1", "Joystick")
		var result := "invalid" if String(session.status).begins_with("invalid") else String(session.status)
		var label := "%s • %s • %s • %s" % [meta.get("participant_id", "?"), condition, String(meta.get("task_id", "?")).replace("grab_place", "Placement"), result]
		if query.is_empty() or query.to_lower() in label.to_lower():
			var item := attempts.add_item(label)
			attempts.set_item_metadata(item, index)
			if result == "invalid" or result == "partial":
				attempts.set_item_custom_fg_color(item, get_theme_color(result, "ReviewStatus"))
			attempts.set_item_tooltip(item, StudyReviewMetrics.wrap_tooltip(source + "\n" + String(session.status) + "\n" + String(session.path)))

func open_attempt(item: int) -> void:
	attempts.select(item, false)
	archive_button.disabled = false
	follow_timeline = false
	if stage._state == StudySuiteRunner.SuiteState.INSPECT_VIEW:
		stage._exit_inspection_session()
	stage._inspection_sessions = sessions
	stage._inspection_index = int(attempts.get_item_metadata(item))
	stage._state = StudySuiteRunner.SuiteState.INSPECT_LIST
	# The arcade supplies its own indoor lighting; do not add the suite sun/sky.
	var arcade: bool = sessions[stage._inspection_index].metadata.get("task_id") == "ball_target"
	stage.get_node("DirectionalLight3D").visible = _stage_light_visible and not arcade
	stage.get_node("WorldEnvironment").environment = null if arcade else _stage_environment
	stage._open_inspection_session()
	stage._set_suite_panel_active(false)
	stage._set_pointer_enabled(false)
	stage.confirmation_router.set_enabled(false)
	var selected := sessions[stage._inspection_index]
	var metadata := selected.metadata as Dictionary
	detail.text = "%s\n%s\n%s\n%s" % [metadata.get("trial_id", "?"), selected.status, "Quest import" if "/quest/" in String(selected.path) else "Desktop / imported", stage._inspection_note]
	_update_ease_rating(String(selected.path))
	events.clear()
	active_event = -1
	analysis_panel.show_attempt(String(metadata.get("task_id", "")), _read_plot_events(String(selected.path)), String(selected.path))
	if not stage.runtime.is_replaying():
		status.text = "Could not open attempt: " + stage._inspection_note
		return
	var initial_seconds := stage.runtime.replay.get_task_start_sample_seconds()
	stage.runtime.replay.seek_seconds(initial_seconds)
	detail.text += "\nInitial view: first task sample at %.3f s; setup samples retained." % initial_seconds
	analysis_panel.show_attempt(String(metadata.get("task_id", "")), stage.runtime.replay.get_recorded_events(), String(selected.path))
	for event: Dictionary in stage.runtime.replay.get_recorded_events():
		var seconds := float(event.get("t_us", 0)) / 1_000_000.0
		var row := events.add_item("%.3f s • tick %s • %s" % [seconds, str(event.get("physics_tick", "?")), event.get("event_type", "?")])
		events.set_item_metadata(row, seconds)
		events.set_item_tooltip(row, StudyReviewMetrics.wrap_tooltip(JSON.stringify(event.get("payload", {}), "  ")))
	var info := stage.runtime.replay.get_inspection_status()
	timeline.max_value = maxf(0.001, info.duration_seconds)
	timeline.tick_count = 0
	timeline.set("recorded_events", stage.runtime.replay.get_recorded_events())
	focus = stage._current_task.global_position
	distance = 2.5
	if String(metadata.get("task_id", "")) == "grab_place":
		focus += Vector3(0, 1, 0)
		distance = 7.0
	if String(metadata.get("task_id", "")) == "ball_target":
		focus = stage._current_task.to_global(Vector3(0, 1.8, -2))
		distance = 8.0
	_update_camera()

func _process(_delta: float) -> void:
	if is_instance_valid(stage) and stage.runtime.is_replaying():
		var info := stage.runtime.replay.get_inspection_status()
		analysis_panel.set_playback_time(info.seconds if follow_timeline else -1.0)
		timeline.set_value_no_signal(info.seconds)
		_follow_event(info.seconds)
		status.text = "%s • %.3f / %.3f s • tick %d • %s" % ["Paused" if info.paused else "Playing", info.seconds, info.duration_seconds, info.physics_tick, info.event]

# Select the last event at or before the cursor. Binary search keeps playback
# cheap for long input logs. Programmatic ItemList selection emits no seek signal.
func _follow_event(seconds: float, force_scroll := false) -> void:
	var low := 0
	var high := events.item_count
	while low < high:
		var middle := (low + high) / 2
		if float(events.get_item_metadata(middle)) <= seconds:
			low = middle + 1
		else:
			high = middle
	var index := low - 1
	# Preserve an explicitly selected event when multiple rows share its timestamp.
	var selected := events.get_selected_items()
	if not selected.is_empty() and is_equal_approx(float(events.get_item_metadata(selected[0])), seconds):
		index = selected[0]
	if index == active_event and not force_scroll:
		return
	active_event = index
	if index < 0:
		events.deselect_all()
		return
	events.select(index)
	events.ensure_current_is_visible()

func _camera_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		orbit += event.relative * 0.006
		orbit.y = clampf(orbit.y, -1.3, 1.3)
		_update_camera()
	elif event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			distance = maxf(0.3, distance * 0.9)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			distance = minf(30.0, distance * 1.1)
		_update_camera()

func _update_camera() -> void:
	if is_instance_valid(camera):
		camera.global_position = focus + Vector3(sin(orbit.x) * cos(orbit.y), -sin(orbit.y), cos(orbit.x) * cos(orbit.y)) * distance
		camera.look_at(focus)

func sync_quest() -> void:
	if worker != null:
		return
	sync_button.disabled = true
	archive_button.disabled = true
	status.text = "Copying Quest dataset…"
	worker = Thread.new()
	worker.start(func():
		var output: Array = []
		var code := OS.execute("python3", PackedStringArray([ProjectSettings.globalize_path("res://tools/sync_quest.py"), "--library", ProjectSettings.globalize_path(StudySessionCatalog.IMPORT_ROOT)]), output, true)
		_sync_finished.call_deferred(code, "\n".join(PackedStringArray(output)))
	)

func _sync_finished(code: int, message: String) -> void:
	worker.wait_to_finish()
	worker = null
	sync_button.disabled = false
	archive_button.disabled = attempts.get_selected_items().is_empty()
	refresh()
	status.text = "Quest sync complete" if code == 0 else "Quest sync failed — see details"
	detail.text = message

func _exit_tree() -> void:
	if worker != null:
		worker.wait_to_finish()
		worker = null

func _open_path(path: String) -> void:
	_filter_attempts("")
	for item: int in attempts.item_count:
		var session: Dictionary = sessions[int(attempts.get_item_metadata(item))]
		if ProjectSettings.globalize_path(session.path) == path:
			open_attempt(item)
			return

func _load_comparisons() -> void:
	if worker != null:
		return
	var args := PackedStringArray(["-B", ProjectSettings.globalize_path("res://tools/review_report.py")])
	for session: Dictionary in sessions:
		if not archive.contains(String(session.path)):
			args.append(ProjectSettings.globalize_path(session.path))
	sync_button.disabled = true
	archive_button.disabled = true
	worker = Thread.new()
	worker.start(func():
		var output: Array = []
		var code := OS.execute("python3", args, output, false)
		_comparisons_finished.call_deferred(code, "".join(output))
	)

func _comparisons_finished(code: int, message: String) -> void:
	if worker == null:
		return
	worker.wait_to_finish()
	worker = null
	sync_button.disabled = false
	archive_button.disabled = attempts.get_selected_items().is_empty()
	var parsed: Variant = JSON.parse_string(message) if code == 0 else null
	analysis_panel.set_reports(parsed if parsed is Array else [])
	_update_ease_rating(analysis_panel.session_path)
	if code != 0:
		analysis_panel.show_report_error()

func _update_ease_rating(path: String) -> void:
	ease_rating.text = "Ease (SEQ): " + ("select an attempt" if path.is_empty() else "report unavailable")
	for row: Dictionary in analysis_panel.reports:
		if String(row.path) == ProjectSettings.globalize_path(path):
			ease_rating.text = "Ease (SEQ): " + String(row.ease_label)
			return


func _read_plot_events(path: String) -> Array:
	var result: Array = []
	var file := FileAccess.open(path.path_join("events.jsonl"), FileAccess.READ)
	if file:
		while not file.eof_reached():
			var line := file.get_line().strip_edges()
			if line.is_empty():
				continue
			var parser := JSON.new()
			if parser.parse(line) == OK and parser.data is Dictionary:
				result.append(parser.data)
	return result

func _seek_review(seconds: float) -> void:
	follow_timeline = true
	stage.runtime.replay.seek_seconds(seconds)
	_follow_event(seconds, true)

func _set_split_view(enabled: bool) -> void:
	split_enabled = enabled
	side_by_side.set_pressed_no_signal(enabled)
	_apply_review_layout()

func _apply_review_layout() -> void:
	# Keep the viewport in the tree: reparenting it restarts XR lifecycle hooks.
	tabs.visible = not split_enabled
	split_view.visible = true
	replay_page.visible = split_enabled or tabs.current_tab == 0
	analysis_panel.visible = split_enabled or tabs.current_tab == 1

func _open_library() -> void:
	OS.shell_open(ProjectSettings.globalize_path(StudySessionCatalog.IMPORT_ROOT))

func _open_attempt_folder() -> void:
	if stage._state == StudySuiteRunner.SuiteState.INSPECT_VIEW:
		OS.shell_open(ProjectSettings.globalize_path(stage.runtime.replay.get_session_dir()))

func _go_to_beginning() -> void:
	_seek_review(stage.runtime.replay.get_task_start_sample_seconds())
	if stage.runtime.is_replaying() and not stage.runtime.replay.is_paused():
		stage.runtime.toggle_replay_pause()
	follow_timeline = false

func _go_to_end() -> void:
	_seek_review(timeline.max_value)

func _on_tab_changed(_index: int) -> void:
	_apply_review_layout()

func _on_event_selected(index: int) -> void:
	_seek_review(float(events.get_item_metadata(index)))

func _toggle_playback() -> void:
	follow_timeline = true
	stage.runtime.toggle_replay_pause()

func _step_event(direction: int) -> void:
	follow_timeline = true
	stage.runtime.replay.step_inspection_event(direction)

func _reset_camera() -> void:
	orbit = Vector2(0.35, -0.15)
	distance = 2.5
	_update_camera()

func _set_playback_speed(index: int) -> void:
	stage.runtime.replay.playback_speed = [0.25, 0.5, 1.0, 2.0][index]


func _on_attempt_multi_selected(item: int, selected: bool) -> void:
	archive_button.disabled = attempts.get_selected_items().is_empty()
	if selected and attempts.get_selected_items().size() == 1:
		open_attempt(item)


var _delete_paths := PackedStringArray()

func _on_delete_pressed() -> void:
	if worker != null or attempts.get_selected_items().is_empty():
		return
	_delete_paths.clear()
	for item: int in attempts.get_selected_items():
		_delete_paths.append(ProjectSettings.globalize_path(String(sessions[int(attempts.get_item_metadata(item))].path)))
	%DeleteMessage.text = "Permanently delete %d selected recordings and identical copies in this desktop library?\n\nStop recording on Quest first. This cannot be undone. Archive remains available instead.\n\nWith Quest deletion unchecked, originals remain and can return after a later sync." % _delete_paths.size()
	%DeleteDialog.popup_centered(Vector2i(650, 320))


func _on_delete_confirmed() -> void:
	if worker != null or _delete_paths.is_empty():
		return
	if stage._state == StudySuiteRunner.SuiteState.INSPECT_VIEW:
		stage._exit_inspection_session()
	events.clear()
	analysis_panel.show_attempt("", [], "")
	var args := PackedStringArray([ProjectSettings.globalize_path("res://tools/delete_recordings.py"), "--userdata", ProjectSettings.globalize_path("user://")])
	if %DeleteQuest.button_pressed:
		args.append("--quest")
	args.append_array(_delete_paths)
	sync_button.disabled = true
	worker = Thread.new()
	worker.start(func():
		var output: Array = []
		var code := OS.execute("python3", args, output, true)
		_delete_finished.call_deferred(code, "\n".join(PackedStringArray(output)))
	)


func _delete_finished(code: int, message: String) -> void:
	worker.wait_to_finish()
	worker = null
	refresh()
	status.text = "Deletion complete" if code == 0 else "Deletion failed — see details"
	detail.text = message
