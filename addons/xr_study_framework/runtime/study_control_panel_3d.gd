@tool
class_name StudyControlPanel3D
extends Node3D

## Physical size of the panel in metres.
@export var panel_size := Vector2(1.15, 0.72):
	set(value):
		panel_size = value
		if is_inside_tree():
			_apply_configuration()

## Rendering rate for the control panel. The UI is mostly static, so 30 Hz is
## sufficient while still updating status and button hover smoothly.
@export_range(-1, 120, 1) var panel_fps := 30:
	set(value):
		panel_fps = value
		if is_inside_tree():
			_apply_configuration()

@onready var viewport: SubViewport = $Viewport
@onready var display: GXDKUI2Din3D = $Display


func _ready() -> void:
	_apply_configuration()


func _apply_configuration() -> void:
	if not is_instance_valid(viewport) or not is_instance_valid(display):
		return

	display.display_viewport = viewport
	display.display_size = panel_size

	var limited_viewport := viewport as GXDKFrameLimitedSubViewport
	if limited_viewport:
		limited_viewport.target_fps = panel_fps
