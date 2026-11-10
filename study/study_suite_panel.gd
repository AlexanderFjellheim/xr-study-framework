class_name StudySuitePanel
extends Control

signal menu_resume_requested
signal start_requested
signal resume_requested
signal participant_changed(delta: int)
signal mode_selected(mode: int)
signal home_requested
signal continue_requested
signal screen_changed
signal reposition_requested
signal inspect_requested
signal inspect_move_requested(direction: int)
signal inspect_open_requested
signal inspect_pause_requested
signal inspect_event_requested(direction: int)
signal inspect_exit_requested
signal cancel_preparation_requested
signal questionnaire_submitted(values: Dictionary)

var _questionnaire_condition := ""
var _ease_rating := 0

@onready var title: Label = %Title
@onready var status: Label = %Status
@onready var details: Label = %Details
@onready var progress: ProgressBar = %Progress
@onready var home_buttons: HBoxContainer = %HomeButtons
@onready var start_button: Button = %Start
@onready var resume_button: Button = %Resume
@onready var continue_button: Button = %Continue
@onready var questionnaire: VBoxContainer = %Questionnaire
@onready var inspect_list_buttons: HBoxContainer = %InspectListButtons
@onready var inspect_view_buttons: HBoxContainer = %InspectViewButtons
@onready var cancel_preparation_button: Button = %CancelPreparation


@onready var rehearsal: HBoxContainer = %Rehearsal
@onready var rehearsal_target: Button = %SelectTarget
@onready var control_illustration: StudyControlIllustration = %ControlIllustration
@onready var session_options: VBoxContainer = %SessionOptions
@onready var home_tools: HBoxContainer = %HomeTools
var _home_context: Dictionary
var _mode_buttons: Array[Button] = []
@onready var menu_buttons: HBoxContainer = %MenuButtons
@onready var guide_tabs: HBoxContainer = %GuideTabs


func _ready() -> void:
	$Panel/Margin/VBox/SessionOptions/Participant/PreviousParticipant.pressed.connect(participant_changed.emit.bind(-1))
	$Panel/Margin/VBox/SessionOptions/Participant/NextParticipant.pressed.connect(participant_changed.emit.bind(1))
	$Panel/Margin/VBox/SessionOptions/Inspect.pressed.connect(inspect_requested.emit)
	start_button.pressed.connect(start_requested.emit)
	resume_button.pressed.connect(resume_requested.emit)
	continue_button.pressed.connect(continue_requested.emit)
	cancel_preparation_button.pressed.connect(cancel_preparation_requested.emit)
	(inspect_list_buttons.get_node("Previous") as Button).pressed.connect(inspect_move_requested.emit.bind(-1))
	(inspect_list_buttons.get_node("Next") as Button).pressed.connect(inspect_move_requested.emit.bind(1))
	(inspect_list_buttons.get_node("Open") as Button).pressed.connect(inspect_open_requested.emit)
	(inspect_view_buttons.get_node("PreviousEvent") as Button).pressed.connect(inspect_event_requested.emit.bind(-1))
	(inspect_view_buttons.get_node("Pause") as Button).pressed.connect(inspect_pause_requested.emit)
	(inspect_view_buttons.get_node("NextEvent") as Button).pressed.connect(inspect_event_requested.emit.bind(1))
	(inspect_view_buttons.get_node("Exit") as Button).pressed.connect(inspect_exit_requested.emit)
	(questionnaire.get_node("Submit") as Button).pressed.connect(_submit_questionnaire)
	for index in range(7):
		var choice := questionnaire.get_node("Choices").get_child(index) as Button
		choice.pressed.connect(_select_ease_rating.bind(index + 1))
	_mode_buttons.assign([
		$Panel/Margin/VBox/SessionOptions/Modes/Smoke,
		$Panel/Margin/VBox/SessionOptions/Modes/Pilot,
		$Panel/Margin/VBox/SessionOptions/Modes/Full,
		$Panel/Margin/VBox/SessionOptions/Modes/Practice,
	])

func _on_rehearsal_selected() -> void:
	rehearsal_target.text = "Selected! Try again"

func _on_home_requested() -> void:
	home_requested.emit()

func _on_menu_resume_requested() -> void:
	menu_resume_requested.emit()

func _on_guide_selected(index: int) -> void:
	control_illustration.mode = index

func _on_mode_selected(index: int) -> void:
	mode_selected.emit(index)

func _toggle_controls() -> void:
	control_illustration.visible = not control_illustration.visible
	guide_tabs.visible = control_illustration.visible and menu_buttons.visible
	details.visible = not control_illustration.visible and not details.text.is_empty()



# All pages share the same navigation and layout. Content is authored in the scene.
func _show_page(heading: String, context := "", body := "") -> void:
	for section: Control in [home_buttons, continue_button, questionnaire, rehearsal,
		control_illustration, session_options, home_tools, menu_buttons, guide_tabs,
		inspect_list_buttons, inspect_view_buttons]:
		section.hide()
	%Controls.hide()
	%Readiness.hide()
	%HomeConfirmation.hide()
	cancel_preparation_button.show()
	cancel_preparation_button.disabled = false
	continue_button.disabled = false
	details.size_flags_vertical = Control.SIZE_EXPAND_FILL
	title.text = heading
	status.text = context
	details.text = body
	details.visible = not body.is_empty()
	visible = true
	screen_changed.emit()


func show_menu(restart_trial: bool, active_trial: bool, input_mode := StudyConditionDefinition.InputMode.CONTROLLERS) -> void:
	_show_page("Paused", "Take your time", "This task will restart when you continue." if restart_trial else "Continue when you’re ready.")
	menu_buttons.show()
	control_illustration.mode = input_mode


func show_home(participant_id: String, mode_name: String, has_resume: bool, saved_progress: String) -> void:
	_home_context = {"participant": participant_id, "mode": mode_name, "saved": saved_progress, "has_resume": has_resume}
	_show_page("Welcome", "", "Try the controls, then point at targets, adjust sliders and move objects.\nAfter each task, rate how difficult or easy it was.\nIf you experience technical issues or are unable to proceed, you can pause using the menu button and restart, this will invalidate that session.")
	if mode_name.begins_with("Practice only"):
		details.text = "Try the controls with a few short activities: pointing, adjusting sliders and moving objects.\nTake as much time as you need."
	cancel_preparation_button.disabled = true
	progress.hide()
	home_tools.show()
	home_buttons.show()
	start_button.visible = not has_resume
	resume_button.visible = has_resume
	start_button.text = "Begin"


func is_navigation_position(position: Vector2) -> bool:
	return not (rehearsal.is_visible_in_tree() and rehearsal.get_global_rect().has_point(position))


func show_session_options() -> void:
	_show_page("Researcher tools", "Participant " + String(_home_context.get("participant", "")) + " · " + String(_home_context.get("mode", "")), String(_home_context.get("saved", "")))
	progress.hide()
	var mode_name := String(_home_context.get("mode", ""))
	for index: int in _mode_buttons.size():
		_mode_buttons[index].disabled = bool(_home_context.get("has_resume", false))
		_mode_buttons[index].set_pressed_no_signal(mode_name.begins_with(["Smoke", "Pilot", "Full", "Practice only"][index]))
	session_options.show()


func show_condition(condition_name: String, instructions: String, completed: int, total: int, _trial_label := "") -> void:
	_show_page("Your controls", "Use " + condition_name, instructions)
	_set_progress(completed, total)
	rehearsal.show()
	control_illustration.show()
	rehearsal_target.text = "Try the joystick button" if control_illustration.mode == StudyConditionDefinition.InputMode.HANDS_WITH_FINGER_JOYSTICK else "Try selecting this"
	continue_button.text = "Continue"
	continue_button.show()


func show_preparation(task_label: String, condition_name: String, instruction: String, completed: int, total: int) -> void:
	_show_page(task_label, "Use " + condition_name, instruction)
	_set_progress(completed, total)
	%Controls.show()
	continue_button.text = "Start"
	continue_button.disabled = true
	continue_button.show()
	%Readiness.show()
	%Readiness.text = "Getting ready…"


func update_readiness(ready: bool, message: String) -> void:
	%Readiness.show()
	%Readiness.text = "Ready when you are" if ready else message
	continue_button.disabled = not ready


func show_countdown(seconds: int, _trial_label: String, _completed: int, _total: int) -> void:
	continue_button.hide()
	%Controls.hide()
	control_illustration.hide()
	guide_tabs.hide()
	%Readiness.text = "Starting in %d" % seconds


func show_waiting(message: String, instruction: String, completed: int, total: int) -> void:
	show_preparation("Get ready", "", instruction, completed, total)
	update_readiness(false, message)


func show_invalid(reason: String, completed: int, total: int) -> void:
	_show_page("Let’s try again", "", reason)
	_set_progress(completed, total)
	continue_button.text = "Try again"
	continue_button.show()


func show_practice_complete(completed: int, total: int) -> void:
	_show_page("Practice complete", "", "You’re ready to continue.")
	_set_progress(completed, total)
	continue_button.text = "Continue"
	continue_button.show()


func show_questionnaire(condition_name: String, completed: int, total: int, response_key := "", task_name := "", interrupted := false) -> void:
	var key := response_key if not response_key.is_empty() else condition_name
	if _questionnaire_condition != key:
		_questionnaire_condition = key
		_select_ease_rating(0)
	_show_page("Task stopped" if interrupted else "Task complete", (task_name + " · " if not task_name.is_empty() else "") + condition_name)
	_set_progress(completed, total)
	questionnaire.show()
	(questionnaire.get_node("Submit") as Button).text = "Try again" if interrupted else "Continue"
	_update_questionnaire_submit()


func show_complete(_participant_id: String, total: int) -> void:
	_show_page("All done", "", "Thank you for taking part.")
	_set_progress(total, total)


func show_inspection_list(index: int, total: int, description: String, playable: bool) -> void:
	_show_page("Saved attempts", "%d / %d" % [index + 1, total] if total > 0 else "No sessions found", description)
	progress.hide()
	inspect_list_buttons.show()
	(inspect_list_buttons.get_node("Previous") as Button).disabled = index <= 0
	(inspect_list_buttons.get_node("Next") as Button).disabled = index >= total - 1
	(inspect_list_buttons.get_node("Open") as Button).disabled = not playable


func show_inspection_view(description: String, playback: Dictionary) -> void:
	# Playback updates frequently; do not reset navigation or its input latch.
	title.text = "Session inspection"
	status.text = description
	details.show()
	details.text = "%.1f / %.1f s · tick %d\n%s" % [float(playback.get("seconds", 0.0)), float(playback.get("duration_seconds", 0.0)), int(playback.get("physics_tick", -1)), String(playback.get("event", ""))]
	progress.hide()
	inspect_list_buttons.hide()
	inspect_view_buttons.show()
	(inspect_view_buttons.get_node("Pause") as Button).text = "Play" if bool(playback.get("paused", false)) else "Pause"


func _set_progress(completed: int, total: int) -> void:
	progress.show()
	progress.max_value = maxi(1, total)
	progress.value = completed
	(progress.get_node("Label") as Label).text = "%d / %d" % [completed, total]


func confirm_home() -> void:
	%HomeConfirmation.show()
	screen_changed.emit()


func _cancel_home() -> void:
	%HomeConfirmation.hide()
	screen_changed.emit()


func _confirm_home() -> void:
	%HomeConfirmation.hide()
	home_requested.emit()


func _reposition() -> void:
	reposition_requested.emit()


func _new_session() -> void:
	start_requested.emit()


func reset_questionnaire() -> void:
	_questionnaire_condition = ""
	_select_ease_rating(0)


func _select_ease_rating(value: int) -> void:
	_ease_rating = value if value >= 1 and value <= 7 else 0
	for index in range(7):
		var choice := questionnaire.get_node("Choices").get_child(index) as Button
		choice.set_pressed_no_signal(index + 1 == _ease_rating)
	_update_questionnaire_submit()


func _update_questionnaire_submit() -> void:
	(questionnaire.get_node("Submit") as Button).disabled = _ease_rating == 0


func _submit_questionnaire() -> void:
	if _ease_rating >= 1 and _ease_rating <= 7:
		questionnaire_submitted.emit({"seq_rating": _ease_rating})
