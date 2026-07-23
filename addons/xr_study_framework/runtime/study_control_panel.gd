class_name StudyControlPanel
extends CanvasLayer

@onready var participant_edit: LineEdit = $Panel/Margin/VBox/ParticipantRow/Participant
@onready var condition_edit: LineEdit = $Panel/Margin/VBox/ConditionRow/Condition
@onready var trial_edit: LineEdit = $Panel/Margin/VBox/TrialRow/Trial
@onready var status_label: Label = $Panel/Margin/VBox/Status
@onready var start_button: Button = $Panel/Margin/VBox/Buttons/Start
@onready var stop_button: Button = $Panel/Margin/VBox/Buttons/Stop
@onready var replay_button: Button = $Panel/Margin/VBox/Buttons/Replay
@onready var pause_button: Button = $Panel/Margin/VBox/Buttons/Pause

var _runtime: StudyRuntime


func _ready() -> void:
	_runtime = get_parent() as StudyRuntime
	if not _runtime:
		push_error("StudyControlPanel must be a child of StudyRuntime.")
		return

	participant_edit.text = _runtime.participant_id
	condition_edit.text = _runtime.condition_id
	trial_edit.text = _runtime.trial_id

	start_button.pressed.connect(_on_start_pressed)
	stop_button.pressed.connect(_runtime.stop_trial)
	replay_button.pressed.connect(_runtime.replay_latest)
	pause_button.pressed.connect(_runtime.toggle_replay_pause)
	_runtime.status_changed.connect(_on_status_changed)

	_on_status_changed("Ready — F9 start, F10 stop, F11 replay, F12 pause")


func _on_start_pressed() -> void:
	_runtime.participant_id = participant_edit.text.strip_edges()
	_runtime.condition_id = condition_edit.text.strip_edges()
	_runtime.trial_id = trial_edit.text.strip_edges()
	_runtime.start_trial()


func _on_status_changed(text: String) -> void:
	status_label.text = text
