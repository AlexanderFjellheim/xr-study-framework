class_name StudyConditionController
extends Node

## Applies one declared technique configuration before a trial and supplies a
## complete condition snapshot to StudyRuntime's preflight metadata.
@export var active_condition: StudyConditionDefinition
@export var stage_root_path := NodePath("..")
@export var synchronize_runtime_condition_id := true
@export var strict_node_rules := false

var _stage_root: Node
var _applied := false
var _apply_errors: Array[String] = []
var _apply_warnings: Array[String] = []


func _enter_tree() -> void:
	add_to_group(&"study_trial_extension")


func _ready() -> void:
	apply_active_condition()


func apply_active_condition() -> bool:
	_apply_errors.clear()
	_apply_warnings.clear()
	_applied = false
	_stage_root = get_node_or_null(stage_root_path)

	if not active_condition:
		_apply_errors.append("No active StudyConditionDefinition is assigned.")
		return false
	if active_condition.condition_id.is_empty():
		_apply_errors.append("The active condition has an empty condition_id.")
		return false
	if not _stage_root:
		_apply_errors.append("Condition stage_root_path does not resolve: %s" % stage_root_path)
		return false

	if strict_node_rules and active_condition.enabled_node_paths.is_empty() and active_condition.disabled_node_paths.is_empty():
		_apply_errors.append("Strict node rules are enabled, but the condition declares no enabled or disabled node paths.")

	for path: NodePath in active_condition.disabled_node_paths:
		_set_technique_node(path, false)
	for path: NodePath in active_condition.enabled_node_paths:
		_set_technique_node(path, true)

	var runtime := StudyRuntime.find(self)
	if synchronize_runtime_condition_id and runtime:
		runtime.condition_id = String(active_condition.condition_id)
	elif synchronize_runtime_condition_id:
		_apply_warnings.append("StudyRuntime was not available while applying the condition.")

	_applied = _apply_errors.is_empty()
	return _applied


func validate_trial_start() -> Dictionary:
	var errors := _apply_errors.duplicate()
	var warnings := _apply_warnings.duplicate()
	if not _applied:
		errors.append("The active study condition was not applied successfully.")

	if active_condition:
		for fragment: String in active_condition.required_joypad_name_fragments:
			if fragment.strip_edges().is_empty():
				continue
			if not _has_joypad_name_fragment(fragment):
				errors.append("Required joypad was not found (name contains '%s')." % fragment)

	return {
		"ok": errors.is_empty(),
		"errors": errors,
		"warnings": warnings,
	}


func get_trial_metadata() -> Dictionary:
	return {
		"applied": _applied,
		"strict_node_rules": strict_node_rules,
		"definition": active_condition.to_metadata() if active_condition else {},
		"connected_joypads": _connected_joypad_metadata(),
	}


func _set_technique_node(path: NodePath, enabled: bool) -> void:
	if path.is_empty():
		return
	var node := _stage_root.get_node_or_null(path)
	if not node:
		_apply_errors.append("Condition node path does not resolve: %s" % path)
		return
	node.process_mode = Node.PROCESS_MODE_INHERIT if enabled else Node.PROCESS_MODE_DISABLED
	if node is Node3D:
		(node as Node3D).visible = enabled
	elif node is CanvasItem:
		(node as CanvasItem).visible = enabled


func _has_joypad_name_fragment(fragment: String) -> bool:
	var needle := fragment.to_lower()
	for device_id: int in Input.get_connected_joypads():
		if needle in Input.get_joy_name(device_id).to_lower():
			return true
	return false


func _connected_joypad_metadata() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for device_id: int in Input.get_connected_joypads():
		result.append({
			"device_id": device_id,
			"name": Input.get_joy_name(device_id),
			"guid": Input.get_joy_guid(device_id),
		})
	return result
