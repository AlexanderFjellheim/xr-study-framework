class_name StudyButtonObserver
extends Node

## Attach below a BaseButton, or set target_path to a button elsewhere.
@export var study_id: StringName
@export var target_path: NodePath = NodePath("..")

var _runtime: StudyRuntime
var _button: BaseButton


func _ready() -> void:
	_runtime = StudyRuntime.find(self)
	_button = get_node_or_null(target_path) as BaseButton
	if not _button:
		push_error("StudyButtonObserver '%s' has no BaseButton target." % study_id)
		return
	_button.pressed.connect(_on_pressed)


func _on_pressed() -> void:
	if is_instance_valid(_runtime):
		_runtime.record_event(&"ui_button_pressed", {
			"button_id": String(study_id),
		})
