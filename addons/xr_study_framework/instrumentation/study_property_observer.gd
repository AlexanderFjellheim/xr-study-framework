class_name StudyPropertyObserver
extends Node

## Generic observer for sliders, levers, switches, and other objects exposing a property.
@export var study_id: StringName
@export var target_path: NodePath = NodePath("..")
@export var property_name: StringName = &"value"
@export var event_type: StringName = &"property_changed"
@export var numeric_epsilon := 0.001

var _runtime: StudyRuntime
var _target: Node
var _previous_value: Variant
var _has_previous := false


func _ready() -> void:
	_runtime = StudyRuntime.find(self)
	_target = get_node_or_null(target_path)
	if not _target:
		push_error("StudyPropertyObserver '%s' has no target." % study_id)
		return
	var property_found := false
	for property_info: Dictionary in _target.get_property_list():
		if StringName(property_info.get("name", "")) == property_name:
			property_found = true
			break
	if not property_found:
		push_error("StudyPropertyObserver '%s' cannot find property '%s'." % [study_id, property_name])
		return

	_previous_value = _target.get(property_name)
	_has_previous = true


func _physics_process(_delta: float) -> void:
	if not _has_previous or not is_instance_valid(_target):
		return

	var value := _target.get(property_name)
	if not _changed_enough(_previous_value, value):
		return

	if is_instance_valid(_runtime):
		_runtime.record_event(event_type, {
			"object_id": String(study_id),
			"property": String(property_name),
			"previous": _previous_value,
			"value": value,
		})
	_previous_value = value


func _changed_enough(previous: Variant, current: Variant) -> bool:
	if previous is float or previous is int:
		if current is float or current is int:
			return absf(float(current) - float(previous)) >= numeric_epsilon
	return previous != current
