class_name StudyConditionDefinition
extends Resource

enum TrackingRequirement {
	IGNORE,
	CONTROLLER,
	OPTICAL_HAND,
}

enum ConfirmationSource {
	RIGHT_HAND_ACTION,
	LEFT_HAND_ACTION,
	INPUT_MAP_ACTION,
}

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
@export var locomotion_with := ""

@export_group("Live modality requirement")
## Enforced continuously by StudyTrialGuard. These are deliberately separate
## from the human-readable role labels above.
@export_enum("Ignore", "Controller", "Optical hand") var left_hand_requirement: int = TrackingRequirement.IGNORE
@export_enum("Ignore", "Controller", "Optical hand") var right_hand_requirement: int = TrackingRequirement.IGNORE
@export_enum("Right hand action", "Left hand action", "InputMap action") var confirmation_source: int = ConfirmationSource.RIGHT_HAND_ACTION
@export var confirmation_action: StringName = &"trigger"

@export_group("Optional technique enforcement")
## Paths selected in the Inspector may be relative to this controller. Paths
## typed by hand may instead be relative to its configured stage root.
@export var enable_nodes: Array[NodePath] = []
@export var disable_nodes: Array[NodePath] = []

@export_group("Optional external device check")
## Leave empty for OpenXR controllers and Monado's QWERTY driver. Use only for
## a separate Godot joypad such as the finger joystick.
@export var required_joypad_name_contains := ""
@export var require_external_joypad := false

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
		"live_requirements": {
			"left": tracking_requirement_name(left_hand_requirement),
			"right": tracking_requirement_name(right_hand_requirement),
			"confirmation_source": confirmation_source_name(confirmation_source),
			"confirmation_action": String(confirmation_action),
		},
		"node_rules": {
			"enable": _paths_to_strings(enable_nodes),
			"disable": _paths_to_strings(disable_nodes),
		},
		"required_joypad_name_contains": required_joypad_name_contains,
		"require_external_joypad": require_external_joypad,
		"configuration": configuration,
		"notes": notes,
	}


func get_input_roles() -> Dictionary:
	return {
		"point": point_with,
		"select": select_with,
		"grab": grab_with,
		"locomotion": locomotion_with,
	}


func _paths_to_strings(paths: Array[NodePath]) -> Array[String]:
	var result: Array[String] = []
	for path: NodePath in paths:
		result.append(String(path))
	return result


static func tracking_requirement_name(value: int) -> String:
	match value:
		TrackingRequirement.CONTROLLER:
			return "controller"
		TrackingRequirement.OPTICAL_HAND:
			return "optical_hand"
	return "ignore"


static func confirmation_source_name(value: int) -> String:
	match value:
		ConfirmationSource.LEFT_HAND_ACTION:
			return "left_hand_action"
		ConfirmationSource.INPUT_MAP_ACTION:
			return "input_map_action"
	return "right_hand_action"
