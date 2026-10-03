class_name StudySuitePanel
extends Control

signal start_requested
signal resume_requested
signal participant_changed(delta: int)
signal mode_requested
signal continue_requested
signal replay_requested
signal inspect_requested
signal inspect_move_requested(direction: int)
signal inspect_open_requested
signal inspect_back_requested
signal inspect_pause_requested
signal inspect_event_requested(direction: int)
signal inspect_exit_requested
signal cancel_preparation_requested
signal questionnaire_submitted(values: Dictionary)

@onready var title: Label = $Panel/Margin/VBox/Title
@onready var status: Label = $Panel/Margin/VBox/Status
@onready var details: Label = $Panel/Margin/VBox/Details
@onready var progress: ProgressBar = $Panel/Margin/VBox/Progress
@onready var home_buttons: HBoxContainer = $Panel/Margin/VBox/HomeButtons
@onready var start_button: Button = $Panel/Margin/VBox/HomeButtons/Start
@onready var resume_button: Button = $Panel/Margin/VBox/HomeButtons/Resume
@onready var continue_button: Button = $Panel/Margin/VBox/Continue
@onready var review_buttons: HBoxContainer = $Panel/Margin/VBox/ReviewButtons
@onready var questionnaire: VBoxContainer = $Panel/Margin/VBox/Questionnaire
@onready var inspect_list_buttons: HBoxContainer = $Panel/Margin/VBox/InspectListButtons
@onready var inspect_view_buttons: HBoxContainer = $Panel/Margin/VBox/InspectViewButtons
@onready var cancel_preparation_button: Button = $Panel/Margin/VBox/CancelPreparation

var _scales: Dictionary = {}


func _ready() -> void:
	$Panel/Margin/VBox/HomeButtons/PreviousParticipant.pressed.connect(participant_changed.emit.bind(-1))
	$Panel/Margin/VBox/HomeButtons/NextParticipant.pressed.connect(participant_changed.emit.bind(1))
	$Panel/Margin/VBox/HomeButtons/Mode.pressed.connect(mode_requested.emit)
	$Panel/Margin/VBox/HomeButtons/Inspect.pressed.connect(inspect_requested.emit)
	start_button.pressed.connect(start_requested.emit)
	resume_button.pressed.connect(resume_requested.emit)
	continue_button.pressed.connect(continue_requested.emit)
	cancel_preparation_button.pressed.connect(cancel_preparation_requested.emit)
	($Panel/Margin/VBox/ReviewButtons/Replay as Button).pressed.connect(replay_requested.emit)
	($Panel/Margin/VBox/ReviewButtons/Continue as Button).pressed.connect(continue_requested.emit)
	(inspect_list_buttons.get_node("Previous") as Button).pressed.connect(inspect_move_requested.emit.bind(-1))
	(inspect_list_buttons.get_node("Next") as Button).pressed.connect(inspect_move_requested.emit.bind(1))
	(inspect_list_buttons.get_node("Open") as Button).pressed.connect(inspect_open_requested.emit)
	(inspect_list_buttons.get_node("Back") as Button).pressed.connect(inspect_back_requested.emit)
	(inspect_view_buttons.get_node("PreviousEvent") as Button).pressed.connect(inspect_event_requested.emit.bind(-1))
	(inspect_view_buttons.get_node("Pause") as Button).pressed.connect(inspect_pause_requested.emit)
	(inspect_view_buttons.get_node("NextEvent") as Button).pressed.connect(inspect_event_requested.emit.bind(1))
	(inspect_view_buttons.get_node("Exit") as Button).pressed.connect(inspect_exit_requested.emit)
	(questionnaire.get_node("Submit") as Button).pressed.connect(_submit_questionnaire)
	for scale_name: String in ["Mental", "Physical", "Temporal", "Performance", "Effort", "Frustration", "Borg"]:
		var rating_slider := questionnaire.get_node(scale_name) as HSlider
		_scales[scale_name] = rating_slider
		rating_slider.value_changed.connect(_update_scale_label.bind(scale_name))
		_update_scale_label(rating_slider.value, scale_name)


func show_home(participant_id: String, mode_name: String, has_resume: bool, saved_progress: String) -> void:
	_hide_inspection()
	visible = true
	title.text = "XR Study Suite"
	status.text = "%s  •  %s" % [participant_id, mode_name]
	details.text = "One scene runs every condition and task.\n%s\nUse Start for a fresh plan or Resume to continue saved progress." % saved_progress
	progress.visible = false
	home_buttons.visible = true
	start_button.visible = true
	resume_button.visible = has_resume
	start_button.disabled = has_resume
	cancel_preparation_button.visible = false
	continue_button.visible = false
	review_buttons.visible = false
	questionnaire.visible = false


func show_condition(condition_name: String, instructions: String, completed: int, total: int) -> void:
	_hide_inspection()
	cancel_preparation_button.visible = true
	visible = true
	title.text = condition_name
	status.text = "Prepare the required input, then select Begin block"
	details.text = instructions
	_set_progress(completed, total)
	home_buttons.visible = false
	continue_button.text = "Begin block"
	continue_button.visible = true
	review_buttons.visible = false
	questionnaire.visible = false


func show_waiting(message: String, instruction: String, completed: int, total: int) -> void:
	_hide_inspection()
	cancel_preparation_button.visible = true
	visible = true
	title.text = "Input and position check"
	status.text = message
	details.text = instruction
	_set_progress(completed, total)
	home_buttons.visible = false
	continue_button.visible = false
	review_buttons.visible = false
	questionnaire.visible = false


func show_countdown(seconds: int, trial_label: String, completed: int, total: int) -> void:
	_hide_inspection()
	cancel_preparation_button.visible = true
	visible = true
	title.text = trial_label
	status.text = "Starting in %d" % seconds
	details.text = "Keep the required input active. The task will appear automatically."
	_set_progress(completed, total)
	home_buttons.visible = false
	continue_button.visible = false
	review_buttons.visible = false
	questionnaire.visible = false


func show_invalid(reason: String, completed: int, total: int) -> void:
	_hide_inspection()
	cancel_preparation_button.visible = false
	visible = true
	title.text = "Trial will be repeated"
	status.text = reason
	details.text = "The invalid attempt was saved for audit and excluded from primary analysis. Correct the input or position; the same trial will restart."
	_set_progress(completed, total)
	home_buttons.visible = false
	continue_button.visible = false
	review_buttons.visible = false
	questionnaire.visible = false


func show_review(trial_label: String, replay_status: String, completed: int, total: int) -> void:
	_hide_inspection()
	cancel_preparation_button.visible = false
	visible = true
	title.text = "Trial complete"
	status.text = trial_label
	details.text = replay_status
	_set_progress(completed, total)
	home_buttons.visible = false
	continue_button.visible = false
	review_buttons.visible = true
	questionnaire.visible = false


func show_questionnaire(condition_name: String, completed: int, total: int) -> void:
	_hide_inspection()
	cancel_preparation_button.visible = false
	visible = true
	title.text = "Workload: %s" % condition_name
	status.text = "Rate the condition you just completed"
	details.text = "Raw NASA-TLX: 0 = very low/good, 100 = very high/poor. Borg: 0 = nothing, 10 = maximal."
	_set_progress(completed, total)
	home_buttons.visible = false
	continue_button.visible = false
	review_buttons.visible = false
	questionnaire.visible = true


func show_complete(participant_id: String, total: int) -> void:
	_hide_inspection()
	cancel_preparation_button.visible = false
	visible = true
	title.text = "Study suite complete"
	status.text = "%s completed %d planned trials" % [participant_id, total]
	details.text = "Return to the home screen or transfer user://study_data for analysis."
	_set_progress(total, total)
	home_buttons.visible = false
	continue_button.text = "Return home"
	continue_button.visible = true
	review_buttons.visible = false
	questionnaire.visible = false


func show_inspection_list(index: int, total: int, description: String, playable: bool) -> void:
	visible = true
	cancel_preparation_button.visible = false
	title.text = "Saved attempts"
	status.text = "%d / %d" % [index + 1, total] if total > 0 else "No sessions found"
	details.text = description
	progress.visible = false
	home_buttons.visible = false
	continue_button.visible = false
	review_buttons.visible = false
	questionnaire.visible = false
	inspect_list_buttons.visible = true
	inspect_view_buttons.visible = false
	(inspect_list_buttons.get_node("Previous") as Button).disabled = index <= 0
	(inspect_list_buttons.get_node("Next") as Button).disabled = index >= total - 1
	(inspect_list_buttons.get_node("Open") as Button).disabled = not playable


func show_inspection_view(description: String, playback: Dictionary) -> void:
	visible = true
	cancel_preparation_button.visible = false
	title.text = "Session inspection"
	status.text = description
	details.text = "%.1f / %.1f s  •  tick %d\n%s\nRecorded state playback; no physics resimulation." % [
		float(playback.get("seconds", 0.0)),
		float(playback.get("duration_seconds", 0.0)),
		int(playback.get("physics_tick", -1)),
		String(playback.get("event", "")),
	]
	progress.visible = false
	home_buttons.visible = false
	continue_button.visible = false
	review_buttons.visible = false
	questionnaire.visible = false
	inspect_list_buttons.visible = false
	inspect_view_buttons.visible = true
	(inspect_view_buttons.get_node("Pause") as Button).text = "Play" if bool(playback.get("paused", false)) else "Pause"


func _hide_inspection() -> void:
	inspect_list_buttons.visible = false
	inspect_view_buttons.visible = false


func _set_progress(completed: int, total: int) -> void:
	progress.visible = true
	progress.max_value = maxi(1, total)
	progress.value = completed
	(progress.get_node("Label") as Label).text = "%d / %d" % [completed, total]


func _update_scale_label(value: float, scale_name: String) -> void:
	var rating_slider := _scales.get(scale_name) as HSlider
	if rating_slider:
		(rating_slider.get_node("Value") as Label).text = "%s: %d" % [scale_name, int(value)]


func _submit_questionnaire() -> void:
	var values := {
		"mental_demand": _scale_value("Mental"),
		"physical_demand": _scale_value("Physical"),
		"temporal_demand": _scale_value("Temporal"),
		"performance": _scale_value("Performance"),
		"effort": _scale_value("Effort"),
		"frustration": _scale_value("Frustration"),
		"borg_cr10": _scale_value("Borg"),
	}
	questionnaire_submitted.emit(values)


func _scale_value(scale_name: String) -> float:
	var rating_slider := _scales.get(scale_name) as HSlider
	return rating_slider.value if rating_slider else 0.0
