class_name StudyConditionDefinition
extends Resource

## The smallest reproducible description of an input condition.
##
## Tasks do not branch on this resource. StudyConditionController uses it to
## select the appropriate stock GXDK movement providers and input bridge, while
## StudyTrialGuard verifies the tracking source throughout the trial.

enum InputMode {
	CONTROLLERS,
	HANDS,
	HANDS_WITH_FINGER_JOYSTICK,
}

enum TurnStyle {
	SNAP,
	CONTINUOUS,
}

@export var condition_id: StringName
@export var display_name := ""
@export_enum("Touch controllers", "Optical hands", "Optical hands + finger joystick") var input_mode: int = InputMode.CONTROLLERS:
	set(value):
		input_mode = value
		notify_property_list_changed()
@export_enum("Snap", "Continuous") var turn_style: int = TurnStyle.SNAP

## Only used by the finger-joystick condition. The name prevents another
## paired gamepad from supplying the study input.
@export var joypad_name_contains := ""
@export_range(0, 15, 1) var joypad_x_axis := 0
@export_range(0, 15, 1) var joypad_y_axis := 1
@export var joypad_invert_y := true
@export_range(0, 31, 1) var joypad_confirm_button := 0
@export_range(0.0, 0.95, 0.01) var joypad_dead_zone := 0.20


func _validate_property(property: Dictionary) -> void:
	if property.name in [
		"joypad_name_contains",
		"joypad_x_axis",
		"joypad_y_axis",
		"joypad_invert_y",
		"joypad_confirm_button",
		"joypad_dead_zone",
	] and input_mode != InputMode.HANDS_WITH_FINGER_JOYSTICK:
		property.usage = PROPERTY_USAGE_NONE


func requires_optical_hands() -> bool:
	return input_mode != InputMode.CONTROLLERS


func uses_external_joystick() -> bool:
	return input_mode == InputMode.HANDS_WITH_FINGER_JOYSTICK


func get_input_roles() -> Dictionary:
	match input_mode:
		InputMode.HANDS:
			return {
				"point": "left or right palm pointer",
				"select": "pinch (trigger)",
				"grab": "physical contact or grasp (grip)",
				"move": "left-hand microgestures",
				"turn": "right-hand swipe left/right",
			}
		InputMode.HANDS_WITH_FINGER_JOYSTICK:
			return {
				"point": "left or right palm pointer",
				"select": "left joystick button: left pointer; right pinch: right pointer",
				"grab": "physical contact or grasp (grip)",
				"move": "left joystick: forward/back and strafe; left swipes disabled",
				"turn": "right-hand swipe left/right",
			}
	return {
		"point": "left or right palm pointer (controller fallback)",
		"select": "matching controller trigger or X (left) / A (right)",
		"grab": "physical contact or grip",
		"move": "left controller primary stick",
		"turn": "right controller primary stick",
	}


func to_metadata() -> Dictionary:
	var metadata := {
		"condition_id": String(condition_id),
		"display_name": display_name,
		"input_mode": input_mode_name(input_mode),
		"turn_style": turn_style_name(turn_style),
		"input_roles": get_input_roles(),
		"input_mapping_version": 2,
	}
	if uses_external_joystick():
		metadata["finger_joystick"] = {
			"name_contains": joypad_name_contains,
			"x_axis": joypad_x_axis,
			"y_axis": joypad_y_axis,
			"invert_y": joypad_invert_y,
			"confirm_button": joypad_confirm_button,
			"hand": "left",
			"dead_zone": joypad_dead_zone,
		}
	return metadata


static func input_mode_name(value: int) -> String:
	match value:
		InputMode.HANDS:
			return "optical_hands"
		InputMode.HANDS_WITH_FINGER_JOYSTICK:
			return "optical_hands_with_finger_joystick"
	return "touch_controllers"


static func turn_style_name(value: int) -> String:
	return "continuous" if value == TurnStyle.CONTINUOUS else "snap"
