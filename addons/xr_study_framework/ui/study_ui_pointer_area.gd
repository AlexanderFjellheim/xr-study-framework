@tool
extends "res://addons/godot-xr-development-kit/components/ui/gxdk_ui_2d_in_3d_area.gd"

# Keep GXDK's coordinate conversion and mouse delivery. Hover does not reserve
# the panel: either pointer can acquire it by pressing. Capture lasts only for
# that press/drag, since Godot Controls expose a single mouse per viewport.
var _captured: GXDKPointer
# Only the suite panel supplies this predicate. Task panels stay condition-bound.
var navigation_filter: Callable

func allows_navigation_input(world_point: Vector3) -> bool:
	return navigation_filter.is_valid() and navigation_filter.call(_point_to_coords(world_point))


func _xr_pointer_input(event: GXDKPointer.PointerEvent) -> void:
	if event is GXDKPointer.PressedEvent:
		if is_instance_valid(_captured) or not _pointers.has(event.pointer):
			return
		_pointers.erase(event.pointer)
		_pointers.push_front(event.pointer)
		_captured = event.pointer
		# Establish this hand's mouse position before delivering its click.
		var moved := GXDKPointer.MovedEvent.new()
		moved.pointer = event.pointer
		moved.pointing_at = event.pointing_at
		moved.was_pointing_at = event.pointing_at
		moved.pressed = false
		super._xr_pointer_input(moved)
		super._xr_pointer_input(event)
	elif event is GXDKPointer.ReleasedEvent:
		if _captured == event.pointer:
			super._xr_pointer_input(event)
			_captured = null
	elif event is GXDKPointer.LostFocusEvent:
		if _captured == event.pointer:
			# Cancel outside the viewport; releasing over the old button could
			# otherwise click it when tracking or panel focus is lost.
			var outside := InputEventMouseMotion.new()
			outside.position = Vector2(-1, -1)
			outside.global_position = outside.position
			display_viewport.push_input(outside)
			var release := InputEventMouseButton.new()
			release.button_index = MOUSE_BUTTON_LEFT
			release.position = Vector2(-1, -1)
			release.global_position = release.position
			display_viewport.set_meta(&"study_pointer_cancelled", true)
			display_viewport.push_input(release)
			display_viewport.remove_meta(&"study_pointer_cancelled")
			_captured = null
		super._xr_pointer_input(event)
	else:
		if event is GXDKPointer.MovedEvent:
			# A rejected press must never turn hover motion into a mouse drag.
			event.pressed = _captured == event.pointer
		super._xr_pointer_input(event)

	if event is GXDKPointer.MovedEvent and not _pointers.is_empty() and _pointers[0] == event.pointer:
		if event.pointer.has_method("ui_hover_feedback"):
			event.pointer.ui_hover_feedback(display_viewport.gui_get_hovered_control())
