extends Control

# Researcher-only entry point. Reuses suite reconstruction and StudyReplay.
var stage: StudySuiteRunner
var sessions: Array[Dictionary] = []
var attempts: ItemList
var events: ItemList
var timeline: HSlider
var status: Label
var detail: Label
var sync_button: Button
var viewport: SubViewport
var camera: Camera3D
var worker: Thread
var xr_enabled := false
var orbit := Vector2(0.35, -0.15)
var distance := 2.5
var focus := Vector3(0, 1.3, -2.5)

func _ready() -> void:
	get_window().title = "XR Study — Desktop Review"
	get_window().size = Vector2i(1440, 900)
	_build_ui()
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
	await get_tree().process_frame
	stage.get_node("LocalPlayer").process_mode = Node.PROCESS_MODE_DISABLED
	stage.get_node("LocalPlayer").visible = false
	stage._head.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.6, 0))
	stage.confirmation_router.set_enabled(false)
	stage._set_pointer_enabled(false)
	stage._set_suite_panel_active(false)
	camera = Camera3D.new()
	viewport.add_child(camera)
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

func _build_ui() -> void:
	var background := ColorRect.new()
	background.color = Color("111923")
	background.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(background)
	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	for side: String in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 12)
	add_child(margin)
	var columns := HBoxContainer.new()
	margin.add_child(columns)
	var sidebar := VBoxContainer.new()
	sidebar.custom_minimum_size.x = 410
	columns.add_child(sidebar)
	var title := Label.new()
	title.text = "Saved attempts • read-only"
	title.add_theme_font_size_override("font_size", 22)
	sidebar.add_child(title)
	var buttons := HBoxContainer.new()
	sidebar.add_child(buttons)
	sync_button = _button(buttons, "Sync Quest", sync_quest)
	_button(buttons, "Refresh", refresh)
	_button(buttons, "Open library", func(): OS.shell_open(ProjectSettings.globalize_path(StudySessionCatalog.IMPORT_ROOT)))
	var filter := LineEdit.new()
	filter.placeholder_text = "Filter participant, condition, task, status…"
	filter.text_changed.connect(_filter_attempts)
	sidebar.add_child(filter)
	attempts = ItemList.new()
	attempts.size_flags_vertical = Control.SIZE_EXPAND_FILL
	attempts.item_selected.connect(open_attempt)
	attempts.add_theme_font_size_override("font_size", 15)
	sidebar.add_child(attempts)
	detail = Label.new()
	detail.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	detail.custom_minimum_size.y = 105
	sidebar.add_child(detail)
	_button(sidebar, "Open selected attempt folder", func():
		if stage._state == StudySuiteRunner.SuiteState.INSPECT_VIEW:
			OS.shell_open(ProjectSettings.globalize_path(stage.runtime.replay.get_session_dir()))
	)
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	columns.add_child(right)
	var render := SubViewportContainer.new()
	render.stretch = true
	render.size_flags_vertical = Control.SIZE_EXPAND_FILL
	render.gui_input.connect(_camera_input)
	right.add_child(render)
	viewport = SubViewport.new()
	viewport.size = Vector2i(1000, 600)
	viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	render.add_child(viewport)
	var controls := HBoxContainer.new()
	right.add_child(controls)
	_button(controls, "Play / Pause", func(): stage.runtime.toggle_replay_pause())
	_button(controls, "Previous event", func(): stage.runtime.replay.step_inspection_event(-1))
	_button(controls, "Next event", func(): stage.runtime.replay.step_inspection_event(1))
	_button(controls, "Reset camera", func(): orbit = Vector2(0.35, -0.15); distance = 2.5; _update_camera())
	var speed := OptionButton.new()
	for value: String in ["0.25×", "0.5×", "1×", "2×"]:
		speed.add_item(value)
	speed.select(2)
	speed.item_selected.connect(func(index: int): stage.runtime.replay.playback_speed = [0.25, 0.5, 1.0, 2.0][index])
	controls.add_child(speed)
	timeline = preload("res://study/review_timeline.gd").new()
	timeline.step = 0.001
	timeline.value_changed.connect(func(value: float): stage.runtime.replay.seek_seconds(value))
	right.add_child(timeline)
	status = Label.new()
	status.text = "Right-drag to orbit • wheel to zoom • select an attempt to inspect"
	right.add_child(status)
	events = ItemList.new()
	events.custom_minimum_size.y = 160
	events.item_selected.connect(func(index: int): stage.runtime.replay.seek_seconds(float(events.get_item_metadata(index))))
	right.add_child(events)

func _button(parent: Node, text: String, action: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.pressed.connect(action)
	parent.add_child(button)
	return button

func refresh() -> void:
	if not is_instance_valid(stage):
		return
	sessions = StudySessionCatalog.list_sessions(stage.runtime.recorder.output_root)
	_filter_attempts("")
	status.text = "%d attempts available. Stop Quest recording before Sync Quest." % sessions.size()

func _filter_attempts(query: String) -> void:
	attempts.clear()
	for index: int in sessions.size():
		var session := sessions[index]
		var meta := session.metadata as Dictionary
		var source := "Quest" if "/quest/" in String(session.path) else "Desktop / imported"
		var condition := String(meta.get("condition_id", "?")).replace("controller_only_v1", "Controllers").replace("hand_tracking_only_v1", "Hands").replace("hand_tracking_finger_joystick_v1", "Joystick")
		var result := "invalid" if String(session.status).begins_with("invalid") else String(session.status)
		var label := "%s • %s • %s • %s" % [meta.get("participant_id", "?"), condition, String(meta.get("task_id", "?")).replace("grab_place", "Placement"), result]
		if query.is_empty() or query.to_lower() in label.to_lower():
			var item := attempts.add_item(label)
			attempts.set_item_metadata(item, index)
			attempts.set_item_tooltip(item, source + "\n" + String(session.status) + "\n" + String(session.path))

func open_attempt(item: int) -> void:
	attempts.select(item)
	if stage._state == StudySuiteRunner.SuiteState.INSPECT_VIEW:
		stage._exit_inspection_session()
	stage._inspection_sessions = sessions
	stage._inspection_index = int(attempts.get_item_metadata(item))
	stage._state = StudySuiteRunner.SuiteState.INSPECT_LIST
	stage._open_inspection_session()
	stage._set_suite_panel_active(false)
	stage._set_pointer_enabled(false)
	stage.confirmation_router.set_enabled(false)
	var selected := sessions[stage._inspection_index]
	var metadata := selected.metadata as Dictionary
	detail.text = "%s\n%s\n%s\n%s" % [metadata.get("trial_id", "?"), selected.status, "Quest import" if "/quest/" in String(selected.path) else "Desktop / imported", stage._inspection_note]
	events.clear()
	if not stage.runtime.is_replaying():
		status.text = "Could not open attempt: " + stage._inspection_note
		return
	stage.runtime.replay.seek_seconds(0)
	for event: Dictionary in stage.runtime.replay.get_recorded_events():
		var seconds := float(event.get("t_us", 0)) / 1_000_000.0
		var row := events.add_item("%.3f s • tick %s • %s" % [seconds, str(event.get("physics_tick", "?")), event.get("event_type", "?")])
		events.set_item_metadata(row, seconds)
		events.set_item_tooltip(row, JSON.stringify(event.get("payload", {}), "  "))
	var info := stage.runtime.replay.get_inspection_status()
	timeline.max_value = maxf(0.001, info.duration_seconds)
	timeline.tick_count = 0
	timeline.set("recorded_events", stage.runtime.replay.get_recorded_events())
	focus = stage._current_task.global_position
	distance = 2.5
	if String(metadata.get("task_id", "")) == "grab_place":
		focus += Vector3(0, 1, 0)
		distance = 7.0
	_update_camera()

func _process(_delta: float) -> void:
	if is_instance_valid(stage) and stage.runtime.is_replaying():
		var info := stage.runtime.replay.get_inspection_status()
		timeline.set_value_no_signal(info.seconds)
		status.text = "%s • %.3f / %.3f s • tick %d • %s" % ["Paused" if info.paused else "Playing", info.seconds, info.duration_seconds, info.physics_tick, info.event]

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
	refresh()
	status.text = "Quest sync complete" if code == 0 else "Quest sync failed — see details"
	detail.text = message

func _exit_tree() -> void:
	if worker != null:
		worker.wait_to_finish()
