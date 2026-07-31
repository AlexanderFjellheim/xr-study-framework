@tool
extends GXDKStageBase

const GXDK_POINTER_SCRIPT := preload(
	"res://addons/godot-xr-development-kit/player/interaction_functions/gxdk_pointer.gd"
)

@export var install_demo_ui_pointer := true
@export var ui_pointer_hand_path := NodePath(
	"LocalPlayer/XROrigin3D/RightCollisionHand"
)


func _ready() -> void:
	super()
	if Engine.is_editor_hint():
		return
	if install_demo_ui_pointer:
		_install_ui_pointer.call_deferred()


func _install_ui_pointer() -> void:
	var hand := get_node_or_null(ui_pointer_hand_path) as Node3D
	if not hand:
		push_warning("Milestone 2 example could not find the hand for its GXDK UI pointer.")
		return

	for child: Node in hand.get_children():
		if child is GXDKPointer:
			return

	var pointer := Node3D.new()
	pointer.name = "StudyTaskPointer"
	pointer.set_script(GXDK_POINTER_SCRIPT)
	pointer.set("press_action", "trigger")
	pointer.set("cast_distance", 4.0)
	pointer.set("collision_mask", 1)
	pointer.set("collide_with_areas", true)
	pointer.set("collide_with_bodies", false)
	pointer.set("show_laser", true)
	pointer.set("show_target", true)
	hand.add_child(pointer)
