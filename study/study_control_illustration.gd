@tool
class_name StudyControlIllustration
extends VBoxContainer

# Static content belongs to the scene; this script selects a page and highlights input.
@export_enum("Touch controllers", "Optical hands", "Left joystick") var mode := 0:
	set(value):
		mode = value
		if is_node_ready():
			_show_mode()

@onready var controllers: HBoxContainer = %Controllers
@onready var hands: VBoxContainer = %Hands
@onready var joystick: VBoxContainer = %Joystick
@onready var _input_labels: Array[Label] = [%MoveLabel, %TurnLabel, %SelectLabel, %GrabLabel, %MenuLabel]
var _hands: Array[Node3D] = []

func _ready() -> void:
	_show_mode()

func _show_mode() -> void:
	controllers.visible = mode == StudyConditionDefinition.InputMode.CONTROLLERS
	hands.visible = mode == StudyConditionDefinition.InputMode.HANDS
	joystick.visible = mode == StudyConditionDefinition.InputMode.HANDS_WITH_FINGER_JOYSTICK

func configure(left: Node3D, right: Node3D) -> void:
	_hands.assign([left, right])

func _process(_delta: float) -> void:
	if Engine.is_editor_hint() or not is_visible_in_tree() or mode != StudyConditionDefinition.InputMode.CONTROLLERS:
		return
	var inputs: Array[StringName] = [&"primary", &"primary", &"trigger", &"grip", &"menu_button"]
	for row: int in inputs.size():
		var side := row if row < 2 else 0 if row == 4 else -1
		var active := _input_active(inputs[row], side) or (row == 2 and _input_active(&"ax_button"))
		_input_labels[row].modulate = get_theme_color("font_selected_color", "Label") if active else Color.WHITE

func _input_active(action: StringName, side := -1) -> bool:
	for index: int in _hands.size():
		if side >= 0 and side != index:
			continue
		if not is_instance_valid(_hands[index]):
			continue
		var value: Variant = _hands[index].get_input(action)
		if value is Vector2 and value.length() > 0.15:
			return true
		if (value is float or value is bool) and float(value) > 0.2:
			return true
	return false
