@tool
extends GXDKStageBase

@export_range(1.0, 300.0, 1.0) var round_seconds := 30.0

enum State { IDLE, WAITING_FOR_PICKUP, PLAYING }
var state := State.IDLE
var capture_enabled := true
var _batch: Dictionary = {}
var _run_id := str(Time.get_unix_time_from_system()).replace(".", "_")
var _ready_unix_s := 0.0
var _ready_pipelines: Dictionary = {}
var _round_number := 0
var _releases := 0
var _shot_counts: Dictionary = {}

@onready var runtime: StudyRuntime = $StudyRuntime
@onready var ball: RigidBody3D = $Ball
@onready var hoop: Node3D = $Hoop
@onready var round_timer: Timer = $RoundTimer
@onready var scoreboard: Label3D = $Scoreboard/Score
@onready var instructions: Label3D = $Scoreboard/Instructions
@onready var start_button: Node3D = $Pedestal/StartButton
@onready var pedestal: StaticBody3D = $Pedestal
@onready var ball_spawn: Marker3D = $BallSpawn
@onready var mode_button: Node3D = $Pedestal/CaptureButton
@onready var ball_snap_zone: GXDKSnapZone = $BallSpawn/BallSnapZone


func _enter_tree() -> void:
	add_to_group(&"study_trial_extension")


func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	for side: String in ["Left", "Right"]:
		ball.get_node(side + "GrabPoint").pickup = get_node("PlayerPrefab/XROrigin3D/" + side + "CollisionHand/GXDKPickup")
	var observer := runtime.get_pickup_observer()
	observer.object_picked_up.connect(_on_ball_picked_up)
	observer.object_dropped.connect(_on_ball_dropped)
	runtime.replay.replay_event.connect(_on_replay_event)
	runtime.replay.replay_finished.connect(_on_replay_finished)
	hoop.scoring_enabled = false
	hoop.time_remaining = round_seconds
	_set_ball_available(false)
	_load_benchmark_batch()
	_update_capture_mode()


func _process(_delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if state == State.PLAYING and not runtime.is_replaying():
		hoop.time_remaining = round_timer.time_left
	scoreboard.text = "SCORE  %02d     TIME  %02d" % [hoop.score, ceili(hoop.time_remaining)]


func _on_start_pressed() -> void:
	if state != State.IDLE or _batch_complete():
		return
	runtime.stop_replay()
	_release_ball()
	_round_number += 1
	runtime.trial_id = "arcade_%s_%03d" % [_run_id, _round_number]
	_ready_unix_s = Time.get_unix_time_from_system()
	_ready_pipelines = _pipeline_counts()
	state = State.WAITING_FOR_PICKUP
	hoop.time_remaining = round_seconds
	_releases = 0
	_shot_counts = {"dunk": 0, "swish": 0, "basket": 0}
	hoop.reset()
	hoop.scoring_enabled = false
	ball.global_transform = ball_spawn.global_transform
	ball.linear_velocity = Vector3.ZERO
	ball.angular_velocity = Vector3.ZERO
	_set_ball_available(true)
	ball_snap_zone.enabled = true
	ball_snap_zone.capture_node(ball, $Ball/SnapPoint.transform.affine_inverse())
	start_button.enabled = false
	mode_button.enabled = false
	if capture_enabled and not runtime.start_trial():
		state = State.IDLE
		start_button.enabled = true
		mode_button.enabled = true
		_set_ball_available(false)
		instructions.text = "Recording could not start. Check storage and retry."
		return
	instructions.text = "Pick up the ball — then score as many as you can!"
	if capture_enabled:
		runtime.record_event(&"arcade_ready", {"round_seconds": round_seconds})


func _on_ball_picked_up(object: PhysicsBody3D, _id: StringName, _hand: StringName) -> void:
	if object != ball or runtime.is_replaying():
		return
	hoop.begin_shot()
	if state == State.WAITING_FOR_PICKUP:
		ball_snap_zone.enabled = false
		state = State.PLAYING
		_set_table_visible(false)
		hoop.scoring_enabled = true
		round_timer.start(round_seconds)
		_round_marker("start")
		if capture_enabled:
			runtime.record_event(&"arcade_clock_started", {"round_seconds": round_seconds})
		instructions.text = "Shoot, chase, catch — keep scoring!"


func _on_ball_dropped(object: PhysicsBody3D, _id: StringName, _hand: StringName) -> void:
	if object == ball and state == State.PLAYING and not runtime.is_replaying():
		_releases += 1
		hoop.begin_shot()


func _on_hoop_scored() -> void:
	if state != State.PLAYING or runtime.is_replaying() or round_timer.time_left <= 0.0:
		return
	var kind: String = hoop.last_shot
	_shot_counts[kind] += 1
	instructions.text = kind.to_upper() + "!"
	if capture_enabled:
		runtime.record_event(&"hoop_scored", {
			"object_id": "exercise_ball", "target_id": "exercise_target",
			"score": hoop.score, "shot_type": kind, "time_remaining": round_timer.time_left,
			"position": ball.global_position, "linear_velocity": ball.linear_velocity,
		})
	$Celebration.restart()
	$Celebration.emitting = true


func _on_round_timeout() -> void:
	if state != State.PLAYING:
		return
	hoop.time_remaining = 0.0
	hoop.scoring_enabled = false
	if capture_enabled:
		runtime.record_event(&"arcade_finished", {"score": hoop.score})
		runtime.complete_task(true, {
			"score": hoop.score, "round_seconds": round_seconds,
			"releases": _releases, "shot_counts": _shot_counts.duplicate(),
		})
	_round_marker("end")
	state = State.IDLE
	_release_ball()
	_set_ball_available(false)
	_set_table_visible(true)
	start_button.enabled = true
	mode_button.enabled = true
	instructions.text = "FINAL SCORE: %d\nPress the green button to play again" % hoop.score
	if not _batch.is_empty():
		_update_capture_mode()
		start_button.enabled = not _batch_complete()


func _release_ball() -> void:
	while GXDKPickup.picked_up_count(ball) > 0:
		GXDKPickup.picked_up_by(ball).drop_held_object()


func _set_ball_available(available: bool) -> void:
	if not available:
		ball_snap_zone.enabled = false
	ball.visible = available
	ball.freeze = not available
	ball.set_collision_layer_value(1, available)
	ball.set_collision_mask_value(1, available)


func _set_table_visible(shown: bool) -> void:
	pedestal.visible = shown
	pedestal.set_collision_layer_value(1, shown)
	pedestal.set_collision_mask_value(1, shown)
	$Pedestal/StartButton/Base.set_collision_layer_value(1, shown)
	$Pedestal/CaptureButton/Base.set_collision_layer_value(1, shown)


func _on_replay_event(event: Dictionary) -> void:
	# Effects are cosmetic; pose/score/time come from captured state.
	if event.get("event_type") == "hoop_scored":
		instructions.text = "REPLAY: " + str(event.get("payload", {}).get("shot_type", "basket")).to_upper()
		hoop.animate_net()
	elif event.get("event_type") == "arcade_clock_started":
		_set_table_visible(false)
	elif event.get("event_type") == "arcade_finished":
		_set_table_visible(true)


func _on_replay_finished() -> void:
	_set_table_visible(true)
	instructions.text = "Press the green button to play again"


func _unhandled_key_input(event: InputEvent) -> void:
	if Engine.is_editor_hint() or state != State.IDLE or not event is InputEventKey:
		return
	if event.pressed and not event.echo and event.ctrl_pressed and event.shift_pressed:
		if event.keycode == KEY_P:
			runtime.replay_latest()
		elif event.keycode == KEY_SPACE:
			runtime.toggle_replay_pause()


func validate_trial_start() -> Dictionary:
	return {"errors": [] if state == State.WAITING_FOR_PICKUP else ["Start the arcade using its button."]}


func get_trial_metadata() -> Dictionary:
	var layout := {}
	for path: String in ["Floor", "Pedestal", "Hoop", "Scoreboard", "BallSpawn", "Room"]:
		layout[path] = (get_node(path) as Node3D).transform
	return {"task_configuration": {"arcade_version": 1, "layout": layout},
		"task_world_transform": global_transform,"arcade_version": 1, "capture_mode": "on" if capture_enabled else "off", "round_id": runtime.trial_id, "round_seconds": round_seconds, "clock_starts": "first_pickup",
		"shot_classification": "held_at_gate=dunk; no_rim_or_board_contact_since_release=swish; otherwise=basket"}


func _on_capture_button_pressed() -> void:
	if state != State.IDLE or runtime.is_replaying() or not _batch.is_empty():
		return
	capture_enabled = not capture_enabled
	_update_capture_mode()


func _update_capture_mode() -> void:
	# Keep the gameplay pickup observer active; only capture input polling stops.
	runtime.get_node("InputObserver").process_mode = Node.PROCESS_MODE_INHERIT if capture_enabled else Node.PROCESS_MODE_DISABLED
	mode_button.enabled = _batch.is_empty()
	$Pedestal/CaptureButton/Label.text = ("CAPTURE ON" if capture_enabled else "CAPTURE OFF") + ("\nLOCKED" if not _batch.is_empty() else "")
	instructions.text = "Capture %s — press START\nPick up the ball to start the clock" % ("ON" if capture_enabled else "OFF")

	if not _batch.is_empty():
		var warmup := int(_batch.warmup)
		var progress := "Warmup %d/%d" % [_round_number + 1, warmup] if _round_number < warmup else "Round %d/%d" % [_round_number - warmup + 1, int(_batch.rounds)]
		instructions.text = "%s • Capture %s\nPress START, then pick up the ball" % [progress, "ON" if capture_enabled else "OFF"]
		if _batch_complete():
			instructions.text = "BATCH COMPLETE • %d rounds\nReturn to Quest Home, then finish collection on the computer" % int(_batch.rounds)


func _load_benchmark_batch() -> void:
	var file := FileAccess.open("user://arcade_benchmark.json", FileAccess.READ)
	if file == null:
		return
	var config: Variant = JSON.parse_string(file.get_as_text())
	if not config is Dictionary or not config.get("mode", "") in ["on", "off"]:
		return
	if int(config.get("rounds", 0)) < 1 or int(config.get("warmup", -1)) < 0:
		return
	_batch = config
	capture_enabled = config.mode == "on"


func _batch_complete() -> bool:
	return not _batch.is_empty() and _round_number >= int(_batch.rounds) + int(_batch.warmup)


func _pipeline_counts() -> Dictionary:
	var counts := {}
	for name: String in ClassDB.class_get_integer_constant_list("Performance"):
		if name.begins_with("PIPELINE_COMPILATIONS_"):
			counts[name.trim_prefix("PIPELINE_COMPILATIONS_").to_lower()] = Performance.get_monitor(ClassDB.class_get_integer_constant("Performance", name))
	return counts


func _round_marker(phase: String) -> void:
	var xr := XRServer.find_interface("OpenXR")
	var marker := {
		"batch_id": _batch.get("id", ""), "batch_round": _round_number,
		"warmup": not _batch.is_empty() and _round_number <= int(_batch.warmup),
		"phase": phase, "mode": "on" if capture_enabled else "off", "round_id": runtime.trial_id,
		"unix_s": Time.get_unix_time_from_system(), "ticks_us": Time.get_ticks_usec(),
		"ready_unix_s": _ready_unix_s, "score": hoop.score, "releases": _releases,
		"renderer": RenderingServer.get_current_rendering_method(),
		"refresh_hz": xr.get_display_refresh_rate() if xr and xr.is_initialized() else 0.0,
		"pipelines": _pipeline_counts(), "ready_pipelines": _ready_pipelines,
		"recording_dir": runtime.recorder.get_session_dir() if capture_enabled else "",
	}
	print("ARCADE_ROUND " + JSON.stringify(marker))
