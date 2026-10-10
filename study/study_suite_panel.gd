class_name StudySuitePanel
extends Control

signal menu_resume_requested
signal start_requested
signal resume_requested
signal participant_changed(delta: int)
signal mode_selected(mode: int)
signal home_requested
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
var rehearsal: HBoxContainer
var rehearsal_target: Button
var control_illustration: StudyControlIllustration
var session_options: VBoxContainer
var home_tools: HBoxContainer
var _home_context: Dictionary
var _mode_buttons: Array[Button] = []
var menu_buttons: HBoxContainer
var guide_tabs: HBoxContainer


func _ready() -> void:
	rehearsal = HBoxContainer.new()
	rehearsal.alignment = BoxContainer.ALIGNMENT_CENTER
	$Panel/Margin/VBox.add_child(rehearsal)
	$Panel/Margin/VBox.move_child(rehearsal, details.get_index() + 1)
	rehearsal_target = Button.new()
	rehearsal_target.text = "Try selecting me"
	rehearsal_target.pressed.connect(func(): rehearsal_target.text = "Selected! Try again")
	rehearsal.add_child(rehearsal_target)
	var slider := HSlider.new()
	slider.custom_minimum_size = Vector2(300, 44)
	slider.value = 50
	rehearsal.add_child(slider)
	rehearsal.visible = false
	control_illustration = StudyControlIllustration.new()
	$Panel/Margin/VBox.add_child(control_illustration)
	$Panel/Margin/VBox.move_child(control_illustration, details.get_index() + 1)
	control_illustration.visible = false
	cancel_preparation_button.text = "Return to main menu"
	$Panel/Margin/VBox/HomeButtons/PreviousParticipant.pressed.connect(participant_changed.emit.bind(-1))
	$Panel/Margin/VBox/HomeButtons/NextParticipant.pressed.connect(participant_changed.emit.bind(1))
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
	home_tools = HBoxContainer.new()
	home_tools.alignment = BoxContainer.ALIGNMENT_CENTER
	home_tools.add_theme_constant_override("separation", 12)
	$Panel/Margin/VBox.add_child(home_tools)
	var inspect_button := home_buttons.get_node("Inspect") as Button
	inspect_button.reparent(home_tools)
	inspect_button.text = "Review saved attempts"
	var setup_button := Button.new()
	setup_button.text = "Session setup"
	home_tools.add_child(setup_button)
	setup_button.pressed.connect(show_session_options)
	home_buttons.get_node("Mode").queue_free()
	session_options = VBoxContainer.new()
	session_options.add_theme_constant_override("separation", 14)
	$Panel/Margin/VBox.add_child(session_options)
	var participant_row := HBoxContainer.new()
	participant_row.alignment = BoxContainer.ALIGNMENT_CENTER
	participant_row.add_theme_constant_override("separation", 16)
	session_options.add_child(participant_row)
	for child_name: String in ["PreviousParticipant", "NextParticipant"]:
		var button := home_buttons.get_node(child_name) as Button
		button.reparent(participant_row)
		button.text = "Previous participant" if child_name == "PreviousParticipant" else "Next participant"
	var mode_grid := GridContainer.new()
	mode_grid.columns = 2
	mode_grid.add_theme_constant_override("h_separation", 12)
	mode_grid.add_theme_constant_override("v_separation", 12)
	session_options.add_child(mode_grid)
	var names := ["Smoke · Equipment check", "Pilot · Short study", "Full · Complete study", "Practice only · Learn controls"]
	var group := ButtonGroup.new()
	for index: int in names.size():
		var button := Button.new()
		button.text = names[index]
		button.toggle_mode = true
		button.button_group = group
		button.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		button.pressed.connect(mode_selected.emit.bind(index))
		mode_grid.add_child(button)
		_mode_buttons.append(button)
	var back := Button.new()
	back.text = "Done · Back to welcome"
	back.pressed.connect(home_requested.emit)
	session_options.add_child(back)
	session_options.hide()

	menu_buttons = HBoxContainer.new()
	menu_buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	$Panel/Margin/VBox.add_child(menu_buttons)
	for caption: String in ["Continue", "Controls"]:
		var button := Button.new()
		button.text = caption
		menu_buttons.add_child(button)
		if caption == "Continue":
			button.pressed.connect(menu_resume_requested.emit)
		else:
			button.pressed.connect(_toggle_controls)
	menu_buttons.hide()
	guide_tabs = HBoxContainer.new()
	guide_tabs.alignment = BoxContainer.ALIGNMENT_CENTER
	$Panel/Margin/VBox.add_child(guide_tabs)
	$Panel/Margin/VBox.move_child(guide_tabs, control_illustration.get_index())
	for index: int in 3:
		var tab := Button.new()
		tab.text = ["Touch", "Hands", "Left joystick"][index]
		tab.pressed.connect(func(): control_illustration.mode = index)
		guide_tabs.add_child(tab)
	guide_tabs.hide()


func _toggle_controls() -> void:
	control_illustration.visible = not control_illustration.visible
	guide_tabs.visible = control_illustration.visible



func show_menu(restart_trial: bool, active_trial: bool, input_mode := StudyConditionDefinition.InputMode.CONTROLLERS) -> void:
	_hide_inspection()
	visible = true
	title.text = "Paused"
	status.text = "Measured attempt saved as invalid" if restart_trial else "Take a break"
	details.text = "Continue restarts this task with the input check." if restart_trial else "Continue resumes your practice. Held objects have been released." if active_trial else "Continue returns to where you left off."
	progress.hide()
	home_buttons.hide()
	continue_button.hide()
	review_buttons.hide()
	questionnaire.hide()
	cancel_preparation_button.show()
	menu_buttons.show()
	control_illustration.mode = input_mode


func show_home(participant_id: String, mode_name: String, has_resume: bool, saved_progress: String) -> void:
	_home_context = {"participant": participant_id, "mode": mode_name, "saved": saved_progress}
	_hide_inspection()
	home_tools.show()
	visible = true
	title.text = "Welcome to the study"
	status.text = "%s  •  %s" % [participant_id, mode_name]
	details.text = "1. Learn the controls and practise — practice is not measured.\n2. Point, adjust sliders, and move objects in the measured tasks.\n3. Answer short workload questions after each set of controls.\nInvalid attempts are saved and retried."
	if mode_name.begins_with("Smoke"):
		details.text = "Smoke check: a short equipment check, with no task practice.\nTry the controls before pointing, slider and object tasks.\nInvalid attempts are saved and retried. Workload questions follow each set of controls."
	elif mode_name.begins_with("Practice only"):
		details.text = "Practice only: learn all three control methods with pointing, slider and object tasks.\nThese attempts are saved separately and never count as measured results.\nThere are no measured trials or workload questions in this mode."
	if has_resume:
		details.text += "\nResume continues your saved session. New participant keeps it and starts separately."
	progress.visible = false
	home_buttons.visible = true
	start_button.visible = true
	resume_button.visible = has_resume
	start_button.disabled = false
	start_button.text = "New participant" if has_resume else "Begin session"
	cancel_preparation_button.visible = false
	continue_button.visible = false
	review_buttons.visible = false
	questionnaire.visible = false


func is_navigation_position(position: Vector2) -> bool:
	# The rehearsal uses the selected condition; all surrounding navigation is universal.
	return not (rehearsal.is_visible_in_tree() and rehearsal.get_global_rect().has_point(position))


func show_session_options() -> void:
	_hide_inspection()
	details.size_flags_vertical = Control.SIZE_FILL
	title.text = "Session setup"
	status.text = "Participant " + String(_home_context.get("participant", ""))
	details.text = "Choose a participant and a mode for a new session.\nResume always keeps the saved plan. Previous recordings are preserved.\n" + String(_home_context.get("saved", ""))
	home_buttons.hide()
	progress.hide()
	continue_button.hide()
	review_buttons.hide()
	questionnaire.hide()
	cancel_preparation_button.hide()
	var mode_name := String(_home_context.get("mode", ""))
	for index: int in _mode_buttons.size():
		_mode_buttons[index].set_pressed_no_signal(mode_name.begins_with(["Smoke", "Pilot", "Full", "Practice only"][index]))
	session_options.show()


func show_condition(condition_name: String, instructions: String, completed: int, total: int, trial_label := "Practice") -> void:
	_hide_inspection()
	rehearsal.visible = true
	control_illustration.visible = true
	rehearsal_target.text = "Try joystick button" if control_illustration.mode == StudyConditionDefinition.InputMode.HANDS_WITH_FINGER_JOYSTICK else "Try selecting me"
	cancel_preparation_button.visible = true
	visible = true
	title.text = trial_label
	status.text = condition_name + " • Controls rehearsal (not recorded)"
	details.text = instructions
	_set_progress(completed, total)
	progress.visible = false
	home_buttons.visible = false
	continue_button.text = "Start practice" if trial_label.begins_with("Practice") else "Start measured task"
	details.text += "\nPractice is not measured. Menus accept any input." if trial_label.begins_with("Practice") else "\nThe next task is measured. Menus accept any input."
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
	cancel_preparation_button.visible = true
	visible = true
	title.text = "Trial will be repeated"
	status.text = reason
	details.text = "This attempt was saved but will not count toward your results. Adjust your input or position; the same task will restart."
	_set_progress(completed, total)
	home_buttons.visible = false
	continue_button.visible = false
	review_buttons.visible = false
	questionnaire.visible = false


func show_review(trial_label: String, replay_status: String, completed: int, total: int) -> void:
	_hide_inspection()
	cancel_preparation_button.visible = true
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
	cancel_preparation_button.visible = true
	visible = true
	title.text = "Workload: %s" % condition_name
	status.text = "Rate the condition you just completed"
	details.text = "Raw NASA-TLX: 0 = very low/good, 100 = very high/poor. Borg: 0 = nothing, 10 = maximal."
	_set_progress(completed, total)
	progress.visible = false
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
	details.text = "Thank you for completing the study. You can now return to the welcome screen."
	_set_progress(total, total)
	home_buttons.visible = false
	continue_button.text = "Return home"
	continue_button.visible = true
	review_buttons.visible = false
	questionnaire.visible = false


func show_inspection_list(index: int, total: int, description: String, playable: bool) -> void:
	_hide_inspection()
	visible = true
	cancel_preparation_button.visible = true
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
	cancel_preparation_button.visible = true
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
	if is_instance_valid(guide_tabs):
		guide_tabs.hide()
	details.size_flags_vertical = Control.SIZE_EXPAND_FILL
	if is_instance_valid(home_tools):
		home_tools.hide()
	if is_instance_valid(menu_buttons):
		menu_buttons.hide()
	if is_instance_valid(session_options):
		session_options.hide()
	if is_instance_valid(rehearsal):
		rehearsal.visible = false
	if is_instance_valid(control_illustration):
		control_illustration.visible = false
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
