@tool
class_name StudyPointer
extends GXDKPointer

## A thin GXDKPointer specialization: condition-aware confirmation, per-hand
## telemetry, and a laser that appears only while this pointer hits XR UI.

var _hand_id := &"right"
var _router: StudyConfirmationRouter
var _runtime: StudyRuntime


func configure(
	hand_id: StringName,
	router: StudyConfirmationRouter,
	runtime: StudyRuntime
) -> void:
	_hand_id = hand_id
	_router = router
	_runtime = runtime


func set_active(active: bool) -> void:
	enabled = active
	visible = active
	if is_instance_valid(_laser):
		_laser.visible = false


func _ready() -> void:
	super._ready()
	if is_instance_valid(_laser):
		_laser.visible = false


func _is_action_pressed() -> bool:
	if is_instance_valid(_router):
		return _router.is_confirmation_pressed(self, _hand_id)
	return super._is_action_pressed()


func _focus(on: CollisionObject3D, at: Vector3) -> void:
	var previous := _focus_on
	super._focus(on, at)
	if _focus_on and _focus_on != previous:
		if is_instance_valid(_router):
			_router.pointer_focus_changed(self, _hand_id, true)
	if is_instance_valid(_laser):
		_laser.visible = enabled and show_laser and _focus_on != null


func _loose_focus() -> void:
	var had_focus := _focus_on != null
	super._loose_focus()
	if had_focus and is_instance_valid(_router):
		_router.pointer_focus_changed(self, _hand_id, false)
	if is_instance_valid(_laser):
		_laser.visible = false


func _pressed() -> void:
	var was_pressed := _interacting_pressed
	super._pressed()
	if not was_pressed and _interacting_pressed and is_instance_valid(_runtime) and _runtime.is_recording():
		_runtime.record_event(&"study_pointer_pressed", {
			"hand": String(_hand_id),
			"hit_position": _interacting_point,
		})
