class_name StudyControlPanel
extends Control

## Identifier fields are read-only by default because an XR pointer does not
## provide a text keyboard. Enable this only when using the desktop mirror.
@export var allow_identifier_editing := false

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
	_runtime = StudyRuntime.find(self)
	if not _runtime:
		push_error("StudyControlPanel could not find StudyRuntime in the scene tree.")
		_set_controls_enabled(false)
		return

	participant_edit.editable = allow_identifier_editing
	condition_edit.editable = allow_identifier_editing
	trial_edit.editable = allow_identifier_editing
	_sync_identifiers_from_runtime()

	if not start_button.pressed.is_connected(_on_start_pressed):
		start_button.pressed.connect(_on_start_pressed)
	if not stop_button.pressed.is_connected(_on_stop_pressed):
		stop_button.pressed.connect(_on_stop_pressed)
	if not replay_button.pressed.is_connected(_on_replay_pressed):
		replay_button.pressed.connect(_on_replay_pressed)
	if not pause_button.pressed.is_connected(_on_pause_pressed):
		pause_button.pressed.connect(_on_pause_pressed)
	if not _runtime.status_changed.is_connected(_on_status_changed):
		_runtime.status_changed.connect(_on_status_changed)
	if not _runtime.trial_started.is_connected(_on_trial_started):
		_runtime.trial_started.connect(_on_trial_started)
	if not _runtime.trial_stopped.is_connected(_on_trial_stopped):
		_runtime.trial_stopped.connect(_on_trial_stopped)

	_on_status_changed("Ready")
	_refresh_buttons()


func _process(_delta: float) -> void:
	_refresh_buttons()


func _on_start_pressed() -> void:
	if not is_instance_valid(_runtime):
		return

	if allow_identifier_editing:
		_runtime.participant_id = participant_edit.text.strip_edges()
		_runtime.condition_id = condition_edit.text.strip_edges()
		_runtime.trial_id = trial_edit.text.strip_edges()
	else:
		_sync_identifiers_from_runtime()

	_runtime.start_trial()


func _on_stop_pressed() -> void:
	if is_instance_valid(_runtime):
		_runtime.stop_trial("xr_control_panel")


func _on_replay_pressed() -> void:
	if is_instance_valid(_runtime):
		_runtime.replay_latest()


func _on_pause_pressed() -> void:
	if is_instance_valid(_runtime):
		_runtime.toggle_replay_pause()


func _on_trial_started(_session_dir: String) -> void:
	_sync_identifiers_from_runtime()
	_refresh_buttons()


func _on_trial_stopped(_session_dir: String) -> void:
	_refresh_buttons()


func _on_status_changed(text: String) -> void:
	status_label.text = text
	_refresh_buttons()


func _sync_identifiers_from_runtime() -> void:
	if not is_instance_valid(_runtime):
		return
	participant_edit.text = _runtime.participant_id
	condition_edit.text = _runtime.condition_id
	trial_edit.text = _runtime.trial_id


func _refresh_buttons() -> void:
	if not is_instance_valid(_runtime):
		_set_controls_enabled(false)
		return

	var recording := _runtime.is_recording()
	var replaying := _runtime.is_replaying()

	start_button.disabled = recording
	stop_button.disabled = not recording
	replay_button.disabled = recording
	pause_button.disabled = not replaying
	pause_button.text = "Resume replay" if _runtime.is_replay_paused() else "Pause replay"


func _set_controls_enabled(enabled: bool) -> void:
	start_button.disabled = not enabled
	stop_button.disabled = not enabled
	replay_button.disabled = not enabled
	pause_button.disabled = not enabled
