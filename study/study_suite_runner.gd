@tool
class_name StudySuiteRunner
extends GXDKStageBase

const STUDY_POINTER_SCRIPT := preload("res://study/study_pointer.gd")
const POINTING_SCENE := preload(
	"res://addons/xr_study_framework/scenes/tasks/study_pointing_task_3d.tscn"
)
const SLIDER_SCENE := preload(
	"res://addons/xr_study_framework/scenes/tasks/study_slider_task_3d.tscn"
)
const GRAB_SCENE := preload(
	"res://addons/xr_study_framework/scenes/tasks/study_grab_place_task.tscn"
)
const CONDITIONS := {
	"controller_only_v1": preload("res://addons/xr_study_framework/resources/conditions/controller_only_v1.tres"),
	"hand_tracking_only_v1": preload("res://addons/xr_study_framework/resources/conditions/hand_tracking_only_v1.tres"),
	"hand_tracking_finger_joystick_v1": preload("res://addons/xr_study_framework/resources/conditions/hand_tracking_finger_joystick_v1.tres"),
}

enum SuiteState {
	HOME,
	CONDITION_SETUP,
	WAITING_FOR_GUARD,
	COUNTDOWN,
	RUNNING,
	REVIEW,
	REPLAYING,
	INVALID_RETRY,
	QUESTIONNAIRE,
	COMPLETE,
	INSPECT_LIST,
	INSPECT_VIEW,
}

@export_group("Session")
@export_range(1, 999, 1) var participant_number := 1
@export_enum("Smoke", "Pilot", "Full") var run_mode: int = StudyTrialCatalog.RunMode.SMOKE
@export var experiment_version := "1.3.0-pilot"
@export var project_revision := "record-the-project-commit"
@export var gxdk_revision := "record-the-gxdk-commit"
## Adds an optional replay/continue screen after Smoke-mode trials. Pilot and
## Full modes always advance directly so replay cannot affect the protocol.
@export var offer_replay_after_smoke_trial := true
@export_group("Scene paths")
@export var head_path := NodePath("LocalPlayer/XROrigin3D/XRCamera3D")
@export var left_hand_path := NodePath("LocalPlayer/XROrigin3D/LeftCollisionHand")
@export var right_hand_path := NodePath("LocalPlayer/XROrigin3D/RightCollisionHand")

@onready var runtime: StudyRuntime = $StudyRuntime
@onready var condition_controller: StudyConditionController = $StudyConditionController
@onready var guard: StudyTrialGuard = $StudyTrialGuard
@onready var confirmation_router: StudyConfirmationRouter = $StudyConfirmationRouter
@onready var task_container: Node3D = $TaskContainer
@onready var suite_panel_3d: StudyUIPanel3D = $StudySuitePanel3D
@onready var suite_panel: StudySuitePanel = $StudySuitePanel3D/Viewport/Panel
@onready var start_marker: Node3D = $StudyStartMarker

var _head: Node3D
var _left_hand: Node3D
var _right_hand: Node3D
var _pointers: Array[StudyPointer] = []
var _guard_warning: Label3D
var _current_task: Node3D
var _current_task_viewport: SubViewport
var _plan: Array[Dictionary] = []
var _plan_index := 0
var _invalid_attempts: Dictionary = {}
var _attempt_numbers: Dictionary = {}
var _state := SuiteState.HOME
var _countdown_remaining := 0.0
var _active_condition_id := ""
var _pending_questionnaire_condition := ""
var _waiting_instruction := ""
var _review_condition_id := ""
var _review_trial_label := ""
var _last_completed_session_dir := ""
var _inspection_sessions: Array[Dictionary] = []
var _inspection_index := 0
var _inspection_note := ""
var _inspection_update_seconds := 0.0


func _enter_tree() -> void:
	add_to_group(&"study_trial_extension")


func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	_head = get_node_or_null(head_path) as Node3D
	_left_hand = get_node_or_null(left_hand_path) as Node3D
	_right_hand = get_node_or_null(right_hand_path) as Node3D
	if not _head or not _left_hand or not _right_hand:
		push_error("StudySuiteRunner could not resolve the configured head/hand paths.")
		return
	runtime.participant_id = _participant_id()
	runtime.experiment_version = experiment_version
	runtime.project_revision = project_revision
	runtime.gxdk_revision = gxdk_revision
	guard.configure(runtime, condition_controller, _head, _left_hand, _right_hand)
	confirmation_router.configure(runtime, _left_hand, _right_hand)
	_create_guard_warning()

	suite_panel.start_requested.connect(_start_new)
	suite_panel.resume_requested.connect(_resume)
	suite_panel.participant_changed.connect(_change_participant)
	suite_panel.mode_requested.connect(_cycle_mode)
	suite_panel.continue_requested.connect(_on_continue)
	suite_panel.replay_requested.connect(_on_replay_requested)
	suite_panel.inspect_requested.connect(_open_inspection_list)
	suite_panel.inspect_move_requested.connect(_move_inspection_selection)
	suite_panel.inspect_open_requested.connect(_open_inspection_session)
	suite_panel.inspect_back_requested.connect(show_home)
	suite_panel.inspect_pause_requested.connect(_toggle_inspection_pause)
	suite_panel.inspect_event_requested.connect(_step_inspection_event)
	suite_panel.inspect_exit_requested.connect(_exit_inspection_session)
	suite_panel.cancel_preparation_requested.connect(_cancel_preparation)
	suite_panel.questionnaire_submitted.connect(_on_questionnaire_submitted)
	runtime.task_completed.connect(_on_task_completed)
	runtime.trial_stopped.connect(_on_trial_stopped)
	runtime.replay.replay_finished.connect(_on_replay_finished)
	runtime.trial_invalidated.connect(_on_trial_invalidated)
	guard.readiness_changed.connect(_on_guard_readiness_changed)
	_print_connected_joypads()

	_install_ui_pointers.call_deferred()
	_place_panel_in_front(suite_panel_3d, 1.55)
	show_home.call_deferred()


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		return
	if _state == SuiteState.INSPECT_VIEW:
		_inspection_update_seconds += delta
		if _inspection_update_seconds >= 0.15:
			_inspection_update_seconds = 0.0
			_update_inspection_view()
	if _state == SuiteState.WAITING_FOR_GUARD and guard.is_ready_for_trial():
		_begin_countdown()
	elif _state == SuiteState.COUNTDOWN:
		if not guard.is_ready_for_trial():
			_state = SuiteState.WAITING_FOR_GUARD
			suite_panel.show_waiting(
				guard.get_status_text(), _waiting_instruction, _plan_index, _plan.size()
			)
			return
		var previous_second := int(ceil(_countdown_remaining))
		_countdown_remaining -= delta
		var current_second := int(ceil(_countdown_remaining))
		if current_second != previous_second and current_second > 0:
			suite_panel.show_countdown(current_second, _trial_label(), _plan_index, _plan.size())
		if _countdown_remaining <= 0.0:
			_start_current_trial()


func show_home() -> void:
	_state = SuiteState.HOME
	guard.disarm()
	_clear_task()
	_set_pointer_enabled(true)
	_set_start_marker_visible(false)
	_set_guard_warning("")
	confirmation_router.set_condition(CONDITIONS["controller_only_v1"] as StudyConditionDefinition)
	confirmation_router.set_enabled(true)
	_place_panel_in_front(suite_panel_3d, 1.55)
	_set_suite_panel_active(true)
	suite_panel.show_home(
		_participant_id(),
		StudyTrialCatalog.mode_name(run_mode),
		_has_saved_state(),
		_saved_progress_summary()
	)


func _start_new() -> void:
	if _has_saved_state():
		show_home()
		return
	# Preserve an older protocol's progress before creating a new plan.
	if FileAccess.file_exists(_state_path()):
		var backup := _state_path() + ".%s.%s.bak" % [str(Time.get_unix_time_from_system()), str(Time.get_ticks_usec())]
		if DirAccess.copy_absolute(ProjectSettings.globalize_path(_state_path()), ProjectSettings.globalize_path(backup)) != OK:
			suite_panel.details.text = "Could not preserve the previous plan. Start new was cancelled."
			return
	_plan = StudyTrialCatalog.build_plan(participant_number, run_mode)
	_plan_index = 0
	_invalid_attempts.clear()
	_attempt_numbers.clear()
	_pending_questionnaire_condition = ""
	_write_suite_state()
	_prepare_condition()


func _resume() -> void:
	if not _load_suite_state():
		show_home()
		return
	if not _pending_questionnaire_condition.is_empty():
		_active_condition_id = _pending_questionnaire_condition
		condition_controller.set_active_condition(
			CONDITIONS[_active_condition_id] as StudyConditionDefinition
		)
		_show_questionnaire(_active_condition_id)
		return
	if _plan_index >= _plan.size():
		_show_complete()
	else:
		_prepare_condition()


func _change_participant(delta: int) -> void:
	participant_number = clampi(participant_number + delta, 1, 999)
	runtime.participant_id = _participant_id()
	show_home()


func _cycle_mode() -> void:
	run_mode = (run_mode + 1) % 3
	show_home()


func _on_continue() -> void:
	if _state == SuiteState.COMPLETE:
		show_home()
	elif _state == SuiteState.CONDITION_SETUP:
		_prepare_trial()
	elif _state == SuiteState.REVIEW:
		_continue_after_review()


func _cancel_preparation() -> void:
	if _state in [SuiteState.CONDITION_SETUP, SuiteState.WAITING_FOR_GUARD, SuiteState.COUNTDOWN]:
		# The saved plan remains available through Resume.
		show_home()


func _prepare_condition() -> void:
	if _plan_index >= _plan.size():
		_show_complete()
		return
	var entry := _plan[_plan_index]
	_active_condition_id = String(entry["condition_id"])
	var condition := CONDITIONS[_active_condition_id] as StudyConditionDefinition
	condition_controller.set_active_condition(condition)
	_set_guard_warning("")
	confirmation_router.set_condition(condition)
	confirmation_router.set_enabled(true)
	_set_pointer_enabled(true)
	_set_start_marker_visible(false)
	_clear_task()
	_place_panel_in_front(suite_panel_3d, 1.55)
	_set_suite_panel_active(true)
	_state = SuiteState.CONDITION_SETUP
	suite_panel.show_condition(
		condition.display_name,
		_condition_instructions(condition),
		_plan_index,
		_plan.size()
	)


func _prepare_trial() -> void:
	_clear_task()
	var entry := _plan[_plan_index]
	_current_task = _create_task(entry)
	if not _current_task:
		push_error("Unable to create task: %s" % entry)
		return
	task_container.add_child(_current_task)
	_place_task(_current_task, String(entry["task_id"]))
	_set_current_task_active(false)
	_current_task_viewport = _current_task.get_node_or_null("Viewport") as SubViewport
	var task_id := String(entry["task_id"])
	var profile := StudyTrialGuard.SpatialProfile.FREE_MOVEMENT
	if task_id != "grab_place":
		profile = StudyTrialGuard.SpatialProfile.PANEL_TASK
		_place_start_marker(_current_task)
		_set_start_marker_visible(true)
		_waiting_instruction = "Stand on the blue marker. Locomotion remains available, but leaving the test position invalidates and restarts this trial."
	else:
		_set_start_marker_visible(false)
		_waiting_instruction = "Room-scale movement and the condition's locomotion controls are both available. Move naturally and use either hand."
	guard.arm(CONDITIONS[_active_condition_id] as StudyConditionDefinition, profile)
	confirmation_router.set_enabled(true)
	_set_pointer_enabled(true)
	_place_panel_in_front(suite_panel_3d, 1.55)
	_set_suite_panel_active(true)
	_state = SuiteState.WAITING_FOR_GUARD
	suite_panel.show_waiting(
		guard.get_status_text(), _waiting_instruction, _plan_index, _plan.size()
	)


func _begin_countdown() -> void:
	_state = SuiteState.COUNTDOWN
	_countdown_remaining = 3.0
	suite_panel.show_countdown(3, _trial_label(), _plan_index, _plan.size())


func _start_current_trial() -> void:
	var entry := _plan[_plan_index]
	runtime.participant_id = _participant_id()
	runtime.condition_id = String(entry["condition_id"])
	var logical_trial_id := String(entry["trial_id"])
	var attempt_key := _trial_attempt_key(runtime.condition_id, logical_trial_id)
	var attempt_number := int(_attempt_numbers.get(attempt_key, 0))
	runtime.trial_id = logical_trial_id if attempt_number == 0 else "%s_retry%02d" % [logical_trial_id, attempt_number]
	runtime.task_id = String(entry["task_id"])
	# Save the next attempt number before recording so an application stop or
	# headset restart cannot reuse a trial identifier on Resume.
	_attempt_numbers[attempt_key] = attempt_number + 1
	_write_suite_state()
	# Reset GXDK focus while swapping two panels that occupy the same pose.
	_set_pointer_enabled(false)
	_set_suite_panel_active(false)
	_set_current_task_active(true)
	var uses_pointer := is_instance_valid(_current_task_viewport)
	confirmation_router.set_enabled(uses_pointer)
	_set_pointer_enabled(uses_pointer)
	_set_guard_warning("")
	if runtime.start_trial():
		_state = SuiteState.RUNNING
	else:
		guard.disarm()
		_state = SuiteState.WAITING_FOR_GUARD
		_set_current_task_active(false)
		_set_pointer_enabled(true)
		_place_panel_in_front(suite_panel_3d, 1.55)
		_set_suite_panel_active(true)
		suite_panel.show_waiting("Trial preflight failed; see the Godot log.",
			"Cancel preparation, correct the configuration, then Resume this plan.",
			_plan_index, _plan.size())


func _on_task_completed(_success: bool, _metrics: Dictionary) -> void:
	if _state != SuiteState.RUNNING:
		return
	_finish_success.call_deferred()


func _finish_success() -> void:
	_release_held_objects()
	confirmation_router.set_enabled(false)
	_set_guard_warning("")
	_set_start_marker_visible(false)
	guard.disarm()
	_review_condition_id = String(_plan[_plan_index]["condition_id"])
	_review_trial_label = _trial_label()
	_plan_index += 1
	_write_suite_state()
	_set_current_task_active(false)
	if offer_replay_after_smoke_trial and run_mode == StudyTrialCatalog.RunMode.SMOKE:
		_show_review("Replay is a visualization only; it does not alter the saved trial.")
	else:
		_advance_after_completed_trial()


func _show_review(message: String) -> void:
	_state = SuiteState.REVIEW
	confirmation_router.set_enabled(true)
	_set_pointer_enabled(true)
	_place_panel_in_front(suite_panel_3d, 1.55)
	_set_suite_panel_active(true)
	suite_panel.show_review(_review_trial_label, message, _plan_index, _plan.size())


func _on_replay_requested() -> void:
	if _state != SuiteState.REVIEW:
		return
	if _last_completed_session_dir.is_empty():
		_show_review("Replay unavailable: the completed recording path was not captured.")
		return

	_state = SuiteState.REPLAYING
	confirmation_router.set_enabled(false)
	_set_pointer_enabled(false)
	_set_suite_panel_active(false)
	_set_current_task_active(true)
	runtime.replay.trackable_root = _current_task
	if not runtime.replay_session(_last_completed_session_dir):
		_set_current_task_active(false)
		_show_review("Replay could not start. The saved trial is unchanged.")


func _on_replay_finished() -> void:
	if _state != SuiteState.REPLAYING:
		return
	_set_current_task_active(false)
	_show_review("Replay finished. Replay again or continue to the next trial.")


func _open_inspection_list() -> void:
	if _state != SuiteState.HOME:
		return
	guard.disarm()
	_inspection_sessions = StudySessionCatalog.list_sessions(runtime.recorder.output_root)
	_inspection_index = 0
	_inspection_note = ""
	_state = SuiteState.INSPECT_LIST
	_show_inspection_list()


func _show_inspection_list() -> void:
	_set_suite_panel_active(true)
	_set_pointer_enabled(true)
	_place_panel_in_front(suite_panel_3d, 1.55)
	if _inspection_sessions.is_empty():
		suite_panel.show_inspection_list(0, 0,
			"Copy Quest attempt folders into user://study_inspection_import, or record a trial here.", false)
		return
	var session := _inspection_sessions[_inspection_index]
	var metadata := session["metadata"] as Dictionary
	var summary := session["summary"] as Dictionary
	var description := "%s\n%s / %s / %s\n%s  •  %.1f s\n%s" % [
		String(session["path"]).get_file(),
		String(metadata.get("participant_id", "?")),
		String(metadata.get("condition_id", "?")),
		String(metadata.get("task_id", "?")),
		String(session["status"]),
		float(summary.get("duration_seconds", 0.0)),
		_inspection_note if not _inspection_note.is_empty() else "Saved files are opened read-only.",
	]
	suite_panel.show_inspection_list(_inspection_index, _inspection_sessions.size(),
		description, bool(session["playable"]))


func _move_inspection_selection(direction: int) -> void:
	if _state != SuiteState.INSPECT_LIST or _inspection_sessions.is_empty():
		return
	_inspection_index = clampi(_inspection_index + direction, 0, _inspection_sessions.size() - 1)
	_inspection_note = ""
	_show_inspection_list()


func _open_inspection_session() -> void:
	if _state != SuiteState.INSPECT_LIST or _inspection_sessions.is_empty():
		return
	var session := _inspection_sessions[_inspection_index]
	if not bool(session["playable"]):
		return
	var metadata := session["metadata"] as Dictionary
	var preflight := metadata.get("trial_preflight", {}) as Dictionary
	var extensions := preflight.get("extensions", {}) as Dictionary
	var suite_data := extensions.get("StudySuiteStage", {}) as Dictionary
	var config := suite_data.get("task_configuration", {}) as Dictionary
	var task_id := String(metadata.get("task_id", ""))
	if not _inspection_has_configuration(task_id, config):
		_inspection_note = "Task configuration is missing; this recording cannot restore the task scene."
		_show_inspection_list()
		return
	_clear_task()
	_current_task = _create_task({"task_id": task_id, "configuration": config})
	if not _current_task:
		_inspection_note = "The task scene could not be loaded."
		_show_inspection_list()
		return
	task_container.add_child(_current_task)
	var transform_data := suite_data.get("task_world_transform", {}) as Dictionary
	if transform_data.has("origin") and transform_data.has("basis"):
		_current_task.global_transform = _decode_task_transform(transform_data)
		_inspection_note = "Shifted to viewer; recorded task placement preserved."
	else:
		_place_task(_current_task, task_id)
		_inspection_note = "Task placement was not captured; spatial alignment is approximate."
	if _current_task is StudyUIPanel3D:
		(_current_task as StudyUIPanel3D).show_for_inspection()
	else:
		_current_task.visible = true
	_state = SuiteState.INSPECT_VIEW
	confirmation_router.set_enabled(true)
	_set_pointer_enabled(true)
	_place_inspection_panel()
	_set_suite_panel_active(true)
	runtime.replay.pause_at_end = true
	runtime.replay.set_inspection_anchor(_head.global_transform)
	runtime.replay.trackable_root = _current_task
	if not runtime.replay_session(String(session["path"])):
		_state = SuiteState.INSPECT_LIST
		runtime.replay.clear_inspection_anchor()
		runtime.replay.pause_at_end = false
		_clear_task()
		_inspection_note = "The samples could not be loaded; saved files were not changed."
		_show_inspection_list()
		return
	if transform_data.has("origin") and transform_data.has("basis"):
		_current_task.global_transform = (
			runtime.replay.get_world_from_recorded() * _decode_task_transform(transform_data)
		)
	else:
		_place_legacy_inspection_task(task_id)
	runtime.replay.seek_normalized(0.0)
	_update_inspection_view()


func _inspection_has_configuration(task_id: String, config: Dictionary) -> bool:
	match task_id:
		"pointing":
			return config.has_all(["ring_diameter_px", "target_width_px", "measured_selection_count"])
		"slider":
			return config.has_all(["start_value", "target_value", "tolerance"])
		"grab_place":
			return config.has_all(["route_scale", "position_tolerance_m", "require_rotation_match", "rotation_tolerance_deg"])
	return false


func _decode_task_transform(data: Dictionary) -> Transform3D:
	var basis_data := data["basis"] as Dictionary
	return Transform3D(Basis(
		_array_to_vector3(basis_data.get("x", [])),
		_array_to_vector3(basis_data.get("y", [])),
		_array_to_vector3(basis_data.get("z", []))
	), _array_to_vector3(data["origin"]))


func _array_to_vector3(value: Variant) -> Vector3:
	if value is Array and value.size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return Vector3.ZERO


func _place_inspection_panel() -> void:
	_place_panel_in_front(suite_panel_3d, 1.20)
	suite_panel_3d.global_position += _head.global_basis.x * 0.88
	suite_panel_3d.look_at(_head.global_position, Vector3.UP, true)


func _place_legacy_inspection_task(task_id: String) -> void:
	var initial_head := runtime.replay.get_world_from_recorded() * runtime.replay.get_initial_recorded_head()
	var forward := -initial_head.basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.001 else Vector3.FORWARD
	if task_id == "grab_place":
		_current_task.global_position = Vector3(initial_head.origin.x, 0.0, initial_head.origin.z)
		_current_task.look_at(_current_task.global_position + forward, Vector3.UP)
	else:
		_current_task.global_position = initial_head.origin + forward * 1.55 + Vector3(0.0, -0.10, 0.0)
		_current_task.look_at(initial_head.origin, Vector3.UP, true)


func _update_inspection_view() -> void:
	if _state != SuiteState.INSPECT_VIEW:
		return
	var session := _inspection_sessions[_inspection_index]
	var metadata := session["metadata"] as Dictionary
	var description := "%s / %s\n%s\n%s" % [
		String(metadata.get("participant_id", "?")),
		String(metadata.get("trial_id", "?")),
		String(session["status"]),
		_inspection_note,
	]
	suite_panel.show_inspection_view(description, runtime.replay.get_inspection_status())


func _toggle_inspection_pause() -> void:
	if _state == SuiteState.INSPECT_VIEW:
		runtime.toggle_replay_pause()
		_update_inspection_view()


func _step_inspection_event(direction: int) -> void:
	if _state == SuiteState.INSPECT_VIEW:
		runtime.replay.step_inspection_event(direction)
		_update_inspection_view()


func _exit_inspection_session() -> void:
	if _state != SuiteState.INSPECT_VIEW:
		return
	_state = SuiteState.INSPECT_LIST
	runtime.stop_replay()
	runtime.replay.pause_at_end = false
	runtime.replay.clear_inspection_anchor()
	_clear_task()
	_show_inspection_list()


func _continue_after_review() -> void:
	_advance_after_completed_trial()


func _advance_after_completed_trial() -> void:
	_clear_task()
	if _plan_index >= _plan.size() or String(_plan[_plan_index]["condition_id"]) != _review_condition_id:
		_show_questionnaire(_review_condition_id)
	else:
		await get_tree().create_timer(1.0).timeout
		_prepare_trial()


func _on_trial_stopped(session_dir: String) -> void:
	_last_completed_session_dir = session_dir


func _on_trial_invalidated(reason: String, _details: Dictionary) -> void:
	if _state != SuiteState.RUNNING:
		return
	_state = SuiteState.INVALID_RETRY
	var trial_id := String(_plan[_plan_index]["trial_id"])
	var attempt_key := _trial_attempt_key(String(_plan[_plan_index]["condition_id"]), trial_id)
	_invalid_attempts[attempt_key] = int(_invalid_attempts.get(attempt_key, 0)) + 1
	_write_suite_state()
	_release_held_objects()
	confirmation_router.set_enabled(false)
	_set_pointer_enabled(false)
	_set_guard_warning("")
	_set_start_marker_visible(false)
	_set_current_task_active(false)
	_place_panel_in_front(suite_panel_3d, 1.55)
	_set_suite_panel_active(true)
	suite_panel.show_invalid(reason.replace("_", " "), _plan_index, _plan.size())
	_retry_after_delay.call_deferred()


func _retry_after_delay() -> void:
	await get_tree().create_timer(2.0).timeout
	_prepare_trial()


func _show_questionnaire(condition_id: String) -> void:
	_state = SuiteState.QUESTIONNAIRE
	_active_condition_id = condition_id
	_pending_questionnaire_condition = condition_id
	_write_suite_state()
	var condition := CONDITIONS[condition_id] as StudyConditionDefinition
	condition_controller.set_active_condition(condition)
	_set_guard_warning("")
	confirmation_router.set_condition(condition)
	confirmation_router.set_enabled(true)
	_set_pointer_enabled(true)
	_set_start_marker_visible(false)
	_place_panel_in_front(suite_panel_3d, 1.55)
	_set_suite_panel_active(true)
	suite_panel.show_questionnaire(condition.display_name, _plan_index, _plan.size())


func _on_questionnaire_submitted(values: Dictionary) -> void:
	if _state != SuiteState.QUESTIONNAIRE:
		return
	if not _write_questionnaire(_active_condition_id, values):
		suite_panel.details.text = "Could not save the questionnaire. Check study storage and submit again."
		return
	_pending_questionnaire_condition = ""
	_write_suite_state()
	if _plan_index >= _plan.size():
		_show_complete()
	else:
		_prepare_condition()


func _show_complete() -> void:
	_state = SuiteState.COMPLETE
	guard.disarm()
	_set_guard_warning("")
	confirmation_router.set_enabled(true)
	_set_pointer_enabled(true)
	_set_start_marker_visible(false)
	_place_panel_in_front(suite_panel_3d, 1.55)
	_set_suite_panel_active(true)
	suite_panel.show_complete(_participant_id(), _plan.size())


func _create_task(entry: Dictionary) -> Node3D:
	var task_id := String(entry["task_id"])
	var config := entry["configuration"] as Dictionary
	var instance: Node3D
	if task_id == "pointing":
		instance = POINTING_SCENE.instantiate()
		var pointing_task := instance.get_node("Viewport/Task") as StudyPointingTask
		pointing_task.ring_diameter_px = float(config["ring_diameter_px"])
		pointing_task.target_width_px = float(config["target_width_px"])
		pointing_task.measured_selection_count = int(config["measured_selection_count"])
	elif task_id == "slider":
		instance = SLIDER_SCENE.instantiate()
		var slider_task := instance.get_node("Viewport/Task") as StudySliderTask
		slider_task.start_value = float(config["start_value"])
		slider_task.target_value = float(config["target_value"])
		slider_task.tolerance = float(config["tolerance"])
	elif task_id == "grab_place":
		instance = GRAB_SCENE.instantiate()
		var grab_task := instance as StudyGrabPlaceTask
		grab_task.route_scale = float(config["route_scale"])
		grab_task.position_tolerance_m = float(config["position_tolerance_m"])
		grab_task.require_rotation_match = bool(config["require_rotation_match"])
		grab_task.rotation_tolerance_deg = float(config["rotation_tolerance_deg"])
	return instance


func _place_task(task: Node3D, task_id: String) -> void:
	var forward := -_head.global_basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.001 else Vector3.FORWARD
	if task_id == "grab_place":
		# Centre the course on the current play-space origin. The authored route
		# then works with room-scale walking and GXDK locomotion together.
		task.global_position = Vector3(_head.global_position.x, 0.0, _head.global_position.z)
		task.look_at(task.global_position + forward, Vector3.UP)
	else:
		task.global_position = _head.global_position + forward * 1.55 + Vector3(0.0, -0.10, 0.0)
		task.look_at(_head.global_position, Vector3.UP, true)


func _place_panel_in_front(panel: Node3D, distance: float) -> void:
	if not is_instance_valid(_head) or not is_instance_valid(panel):
		return
	var forward := -_head.global_basis.z
	forward.y = 0.0
	forward = forward.normalized() if forward.length_squared() > 0.001 else Vector3.FORWARD
	panel.global_position = _head.global_position + forward * distance + Vector3(0.0, -0.10, 0.0)
	panel.look_at(_head.global_position, Vector3.UP, true)


func _set_suite_panel_active(active: bool) -> void:
	if is_instance_valid(suite_panel_3d):
		suite_panel_3d.set_active(active)


func _set_current_task_active(active: bool) -> void:
	if not is_instance_valid(_current_task):
		return
	if _current_task is StudyUIPanel3D:
		(_current_task as StudyUIPanel3D).set_active(active)
	else:
		_current_task.visible = active


func _clear_task() -> void:
	_current_task_viewport = null
	if is_instance_valid(_current_task):
		_set_current_task_active(false)
		_retire_task_when_collision_exceptions_clear(_current_task)
	_current_task = null


func _release_held_objects() -> void:
	# A task body must be released before the task subtree can be removed. GXDK
	# keeps a short-lived collision exception after a drop, so freeing a held
	# body here would leave a null exception in the physical movement handler.
	for node: Node in $LocalPlayer.find_children("*", "GXDKPickup", true, false):
		var pickup := node as GXDKPickup
		if pickup and pickup.get_picked_up():
			pickup.drop_held_object()


func _retire_task_when_collision_exceptions_clear(task: Node3D) -> void:
	var player_body := $LocalPlayer as PhysicsBody3D
	if not player_body:
		task.queue_free()
		return

	# GXDK intentionally retains player/object collision exceptions briefly after
	# a drop. Keep the hidden task alive until GXDK removes those references.
	while is_instance_valid(task) and _task_has_player_collision_exception(task, player_body):
		await get_tree().physics_frame
	if is_instance_valid(task):
		task.queue_free()


func _task_has_player_collision_exception(task: Node, player_body: PhysicsBody3D) -> bool:
	for exception: PhysicsBody3D in player_body.get_collision_exceptions():
		if is_instance_valid(exception) and (exception == task or task.is_ancestor_of(exception)):
			return true
	return false


func _install_ui_pointers() -> void:
	# GXDK UI accepts only the first focused pointer. Disable inherited pointers
	# so only the two condition-aware study pointers reach the UI.
	for candidate: Node in $LocalPlayer.find_children("*", "GXDKPointer", true, false):
		if _has_property(candidate, &"enabled"):
			candidate.set(&"enabled", false)

	_pointers.clear()
	for hand_entry: Array in [
		[_left_hand, &"left", Color(0.20, 0.72, 1.0)],
		[_right_hand, &"right", Color(1.0, 0.32, 0.22)],
	]:
		var pointer_node := Node3D.new()
		pointer_node.name = "%sStudyPointer" % String(hand_entry[1]).capitalize()
		pointer_node.set_script(STUDY_POINTER_SCRIPT)
		(hand_entry[0] as Node3D).add_child(pointer_node)
		var pointer := pointer_node as StudyPointer
		pointer.cast_distance = 4.0
		pointer.collision_mask = 1
		pointer.collide_with_areas = true
		pointer.collide_with_bodies = false
		pointer.show_laser = true
		pointer.show_target = true
		pointer.color = Color(hand_entry[2])
		pointer.configure(StringName(hand_entry[1]), confirmation_router, runtime)
		_pointers.append(pointer)
	_set_pointer_enabled(true)


func _set_pointer_enabled(enabled: bool) -> void:
	for pointer: StudyPointer in _pointers:
		if is_instance_valid(pointer):
			pointer.set_active(enabled)


func _create_guard_warning() -> void:
	_guard_warning = Label3D.new()
	_guard_warning.name = "StudyGuardWarning"
	_guard_warning.position = Vector3(0.0, -0.18, -1.2)
	_guard_warning.font_size = 32
	_guard_warning.pixel_size = 0.0015
	_guard_warning.width = 620.0
	_guard_warning.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_guard_warning.outline_size = 6
	_guard_warning.modulate = Color(1.0, 0.32, 0.2, 1.0)
	_guard_warning.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_guard_warning.visible = false
	_head.add_child(_guard_warning)


func _set_guard_warning(message: String) -> void:
	if not is_instance_valid(_guard_warning):
		return
	_guard_warning.text = message
	_guard_warning.visible = not message.is_empty()


func _on_guard_readiness_changed(_is_input_ready: bool, message: String) -> void:
	if _state == SuiteState.WAITING_FOR_GUARD:
		suite_panel.show_waiting(message, _waiting_instruction, _plan_index, _plan.size())
	elif _state == SuiteState.RUNNING:
		_set_guard_warning("" if message.begins_with("Input verified") else message)


func _condition_instructions(condition: StudyConditionDefinition) -> String:
	var roles := condition.get_input_roles()
	var instructions := "Point: %s\nSelect: %s\nGrab: %s\nMove: %s\nTurn: %s\n\nLocomotion is always available. Pointing and slider trials restart if you leave the blue marker; placement accepts physical contact as well as GXDK pickup." % [
		roles["point"], roles["select"], roles["grab"], roles["move"], roles["turn"],
	]
	if condition.uses_external_joystick():
		if condition.joypad_name_contains == "CHANGE_ME":
			instructions += "\n\nResearcher setup: replace CHANGE_ME with the joystick name before this block."
		instructions += "\n\nConnected Godot joypads:\n%s" % _connected_joypad_names_text()
	return instructions


func _place_start_marker(task: Node3D) -> void:
	if not is_instance_valid(start_marker) or not is_instance_valid(_head):
		return
	start_marker.global_position = Vector3(
		_head.global_position.x,
		0.012,
		_head.global_position.z
	)
	var target := Vector3(task.global_position.x, start_marker.global_position.y, task.global_position.z)
	if start_marker.global_position.distance_squared_to(target) > 0.001:
		start_marker.look_at(target, Vector3.UP)


func _set_start_marker_visible(should_be_visible: bool) -> void:
	if is_instance_valid(start_marker):
		start_marker.visible = should_be_visible


func _has_property(object: Object, property_name: StringName) -> bool:
	for property: Dictionary in object.get_property_list():
		if StringName(property.get("name", "")) == property_name:
			return true
	return false


func _connected_joypad_names_text() -> String:
	var device_ids := Input.get_connected_joypads()
	if device_ids.is_empty():
		return "- None detected"
	var lines: Array[String] = []
	for device_id: int in device_ids:
		lines.append("- %s" % Input.get_joy_name(device_id))
	return "\n".join(lines)


func _print_connected_joypads() -> void:
	var device_ids := Input.get_connected_joypads()
	if device_ids.is_empty():
		print("XR Study: no Godot joypads detected.")
		return
	for device_id: int in device_ids:
		print(
			"XR Study joypad %d: name=\"%s\" guid=\"%s\"" % [
				device_id,
				Input.get_joy_name(device_id),
				Input.get_joy_guid(device_id),
			]
		)


func _trial_label() -> String:
	if _plan_index >= _plan.size():
		return "Complete"
	var entry := _plan[_plan_index]
	var prefix := "Practice" if bool(entry["practice"]) else "Measured"
	return "%s • %s" % [prefix, String(entry["variant_id"])]


func _participant_id() -> String:
	return "P%03d" % participant_number


func _trial_attempt_key(condition_id: String, trial_id: String) -> String:
	return "%s|%s" % [condition_id, trial_id]


func _state_path() -> String:
	return runtime.recorder.output_root.path_join("suite_state_%s.json" % _participant_id())


func _has_saved_state() -> bool:
	var saved := _read_saved_state()
	return (
		not saved.is_empty()
		and int(saved.get("schema_version", 0)) == 2
		and String(saved.get("experiment_version", "")) == experiment_version
	)


func _saved_progress_summary() -> String:
	var saved := _read_saved_state()
	if saved.is_empty():
		return "No saved plan for this participant."
	if int(saved.get("schema_version", 0)) != 2 or String(saved.get("experiment_version", "")) != experiment_version:
		return "An earlier suite plan exists. Use Start new for the %s protocol." % experiment_version
	var completed := int(saved.get("plan_index", 0))
	var total := int(saved.get("planned_trial_count", 0))
	var pending_questionnaire := String(saved.get("pending_questionnaire_condition", ""))
	var invalid := saved.get("invalid_attempts", {}) as Dictionary
	var invalid_count := 0
	for key: Variant in invalid:
		invalid_count += int(invalid[key])
	var suffix := ""
	if not pending_questionnaire.is_empty():
		suffix = " Workload questionnaire pending."
	return "Saved progress: %d / %d completed; %d invalid attempts retained.%s" % [completed, total, invalid_count, suffix]


func _read_saved_state() -> Dictionary:
	var file := FileAccess.open(_state_path(), FileAccess.READ)
	if not file:
		return {}
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if parsed is Dictionary:
		return parsed as Dictionary
	return {}


func _write_suite_state() -> void:
	var absolute_root := ProjectSettings.globalize_path(runtime.recorder.output_root)
	DirAccess.make_dir_recursive_absolute(absolute_root)
	var file := FileAccess.open(_state_path(), FileAccess.WRITE)
	if not file:
		push_error("Could not save suite progress: %s" % FileAccess.get_open_error())
		return
	file.store_string(JSON.stringify({
		"schema_version": 2,
		"experiment_version": experiment_version,
		"participant_id": _participant_id(),
		"run_mode": run_mode,
		"run_mode_name": StudyTrialCatalog.mode_name(run_mode),
		"plan_index": _plan_index,
		"planned_trial_count": _plan.size(),
		"invalid_attempts": _invalid_attempts,
		"attempt_numbers": _attempt_numbers,
		"pending_questionnaire_condition": _pending_questionnaire_condition,
		"plan": _plan,
	}, "\t"))


func _load_suite_state() -> bool:
	var file := FileAccess.open(_state_path(), FileAccess.READ)
	if not file:
		return false
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not parsed is Dictionary:
		return false
	var saved := parsed as Dictionary
	if int(saved.get("schema_version", 0)) != 2:
		return false
	if String(saved.get("experiment_version", "")) != experiment_version:
		return false
	run_mode = int(saved.get("run_mode", StudyTrialCatalog.RunMode.SMOKE))
	_plan_index = int(saved.get("plan_index", 0))
	_invalid_attempts = saved.get("invalid_attempts", {})
	_attempt_numbers = saved.get("attempt_numbers", {})
	_pending_questionnaire_condition = String(saved.get("pending_questionnaire_condition", ""))
	_plan.clear()
	for item: Variant in saved.get("plan", []):
		if item is Dictionary:
			var entry := item as Dictionary
			if not CONDITIONS.has(String(entry.get("condition_id", ""))):
				_plan.clear()
				return false
			_plan.append(entry)
	return not _plan.is_empty()


func _write_questionnaire(condition_id: String, values: Dictionary) -> bool:
	var path := runtime.recorder.output_root.path_join("questionnaires.csv")
	var exists := FileAccess.file_exists(path)
	if exists:
		var existing := FileAccess.open(path, FileAccess.READ)
		if not existing:
			return false
		while not existing.eof_reached():
			var row := existing.get_csv_line()
			if row.size() == 11 and row[0] == _participant_id() and row[1] == condition_id:
				# A crash after the CSV write but before suite-state update should
				# not create a second questionnaire for the same block on Resume.
				return true
	var file := FileAccess.open(path, FileAccess.READ_WRITE if exists else FileAccess.WRITE)
	if not file:
		push_error("Could not write questionnaire CSV: %s" % FileAccess.get_open_error())
		return false
	if exists:
		file.seek_end()
	else:
		file.store_csv_line(PackedStringArray([
			"participant_id", "condition_id", "mental_demand", "physical_demand",
			"temporal_demand", "performance", "effort", "frustration",
			"raw_tlx_mean", "borg_cr10", "created_unix_time",
		]))
	var tlx_mean := (
		float(values["mental_demand"]) + float(values["physical_demand"]) +
		float(values["temporal_demand"]) + float(values["performance"]) +
		float(values["effort"]) + float(values["frustration"])
	) / 6.0
	file.store_csv_line(PackedStringArray([
		_participant_id(), condition_id,
		str(values["mental_demand"]), str(values["physical_demand"]),
		str(values["temporal_demand"]), str(values["performance"]),
		str(values["effort"]), str(values["frustration"]),
		str(tlx_mean), str(values["borg_cr10"]), str(Time.get_unix_time_from_system()),
	]))
	file.flush()
	return file.get_error() == OK


func validate_trial_start() -> Dictionary:
	var errors: Array[String] = []
	if _state != SuiteState.COUNTDOWN:
		errors.append("The suite did not prepare the trial through its guard/countdown flow.")
	return {"ok": errors.is_empty(), "errors": errors, "warnings": []}


func get_trial_metadata() -> Dictionary:
	if _plan_index >= _plan.size():
		return {}
	var entry := _plan[_plan_index]
	var attempt_key := _trial_attempt_key(String(entry["condition_id"]), String(entry["trial_id"]))
	return {
		"run_mode": StudyTrialCatalog.mode_name(run_mode),
		"plan_index": _plan_index,
		"planned_trial_count": _plan.size(),
		"practice": bool(entry["practice"]),
		"variant_id": String(entry["variant_id"]),
		"repetition": int(entry["repetition"]),
		"task_configuration": entry["configuration"],
		"task_world_transform": _current_task.global_transform if is_instance_valid(_current_task) else Transform3D.IDENTITY,
		"invalid_attempt_number": int(_invalid_attempts.get(attempt_key, 0)),
		"attempt_number": maxi(0, int(_attempt_numbers.get(attempt_key, 1)) - 1),
	}
