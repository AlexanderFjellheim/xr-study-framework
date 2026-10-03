@tool
class_name StudyUIPanel3D
extends Node3D

## Small lifecycle wrapper around GXDKUI2Din3D.
##
## GXDK creates its Area3D interaction surface at runtime. Node3D visibility
## does not disable that collider, so an invisible panel can otherwise keep
## pointer focus and block a visible panel at the same position. Call
## set_active() instead of assigning visible directly.
@export var panel_size := Vector2(1.15, 0.72):
	set(value):
		panel_size = value
		if is_inside_tree():
			_apply_configuration()

@export_range(-1, 120, 1) var panel_fps := 90:
	set(value):
		panel_fps = value
		if is_inside_tree():
			_apply_configuration()

@onready var viewport: SubViewport = $Viewport
@onready var display: GXDKUI2Din3D = $Display

var _interaction_area: Area3D
var _enabled_collision_layer := 1


func _ready() -> void:
	_apply_configuration()
	_cache_interaction_area()
	set_active(visible)


func set_active(active: bool) -> void:
	visible = active
	if not is_node_ready():
		return
	if not is_instance_valid(_interaction_area):
		_cache_interaction_area()
	if is_instance_valid(_interaction_area):
		_interaction_area.collision_layer = _enabled_collision_layer if active else 0


func show_for_inspection() -> void:
	# Display recorded task state without allowing pointer input to score it.
	set_active(true)
	if is_instance_valid(_interaction_area):
		_interaction_area.collision_layer = 0


func _apply_configuration() -> void:
	if not is_instance_valid(viewport) or not is_instance_valid(display):
		return
	viewport.transparent_bg = false
	display.display_viewport = viewport
	display.display_size = panel_size
	display.unshaded = true

	var limited_viewport := viewport as GXDKFrameLimitedSubViewport
	if limited_viewport:
		limited_viewport.target_fps = panel_fps


func _cache_interaction_area() -> void:
	if not is_instance_valid(display):
		return
	# GXDK adds the Area3D as an internal direct child during Display._ready().
	for child: Node in display.get_children(true):
		if child is Area3D:
			_interaction_area = child as Area3D
			_enabled_collision_layer = _interaction_area.collision_layer
			return
	push_error("StudyUIPanel3D could not find GXDK's interaction Area3D.")
