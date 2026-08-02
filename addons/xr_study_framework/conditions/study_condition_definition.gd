class_name StudyConditionDefinition
extends Resource

## Reproducible description of one experimental input condition. Node paths are
## relative to the stage root selected by StudyConditionController.
@export var condition_id: StringName
@export var display_name := ""
@export_multiline var description := ""

@export_group("Semantic roles")
@export var pointing_source := ""
@export var confirmation_source := ""
@export var manipulation_source := ""
@export var locomotion_source := ""

@export_group("Node enforcement")
@export var enabled_node_paths: Array[NodePath] = []
@export var disabled_node_paths: Array[NodePath] = []

@export_group("Device validation")
## Each non-empty fragment must occur in at least one connected joypad name.
@export var required_joypad_name_fragments: Array[String] = []

@export_group("Reproducibility")
@export var parameters: Dictionary = {}
@export_multiline var researcher_notes := ""


func to_metadata() -> Dictionary:
	return {
		"condition_id": String(condition_id),
		"display_name": display_name,
		"description": description,
		"pointing_source": pointing_source,
		"confirmation_source": confirmation_source,
		"manipulation_source": manipulation_source,
		"locomotion_source": locomotion_source,
		"enabled_node_paths": _paths_to_strings(enabled_node_paths),
		"disabled_node_paths": _paths_to_strings(disabled_node_paths),
		"required_joypad_name_fragments": required_joypad_name_fragments,
		"parameters": parameters,
		"researcher_notes": researcher_notes,
	}


func _paths_to_strings(paths: Array[NodePath]) -> Array[String]:
	var result: Array[String] = []
	for path: NodePath in paths:
		result.append(String(path))
	return result
