class_name StudyConditionDefinition
extends Resource

## Reproducible description of one experimental input condition.
##
## The four role fields describe which source performs each job. They are
## labels recorded with the trial; they do not switch Godot nodes themselves.
## Node rules are optional enforcement for techniques that coexist in one rig.
@export_group("Identity")
@export var condition_id: StringName
@export var display_name := ""
@export_multiline var summary := ""

@export_group("Inputs used")
@export var point_with := ""
@export var select_with := ""
@export var grab_with := ""
@export var move_with := ""

@export_group("Optional technique enforcement")
## Paths selected in the Inspector may be relative to this controller. Paths
## typed by hand may instead be relative to its configured stage root.
@export var enable_nodes: Array[NodePath] = []
@export var disable_nodes: Array[NodePath] = []

@export_group("Optional external device check")
## Leave empty for OpenXR controllers and Monado's QWERTY driver. Use only for
## a separate Godot joypad such as the finger joystick.
@export var required_joypad_name_contains := ""

@export_group("Recorded configuration")
## Settings that could change the result: dead zones, thresholds, mappings,
## calibration values, versions, or an explicit "none" policy.
@export var configuration: Dictionary = {}
@export_multiline var notes := ""


func to_metadata() -> Dictionary:
	return {
		"condition_id": String(condition_id),
		"display_name": display_name,
		"summary": summary,
		"input_roles": get_input_roles(),
		"node_rules": {
			"enable": _paths_to_strings(enable_nodes),
			"disable": _paths_to_strings(disable_nodes),
		},
		"required_joypad_name_contains": required_joypad_name_contains,
		"configuration": configuration,
		"notes": notes,
	}


func get_input_roles() -> Dictionary:
	return {
		"point": point_with,
		"select": select_with,
		"grab": grab_with,
		"move": move_with,
	}


func _paths_to_strings(paths: Array[NodePath]) -> Array[String]:
	var result: Array[String] = []
	for path: NodePath in paths:
		result.append(String(path))
	return result
