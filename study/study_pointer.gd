@tool
class_name StudyPointer
extends GXDKPointer

## A thin GXDKPointer specialization: condition-aware confirmation, per-hand
## telemetry, and a laser that appears only while this pointer hits XR UI.

var _hand_id := &"right"
var _router: StudyConfirmationRouter
var _runtime: StudyRuntime
var _hover_control_id := 0
var _last_haptic_ms := -1000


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


func is_navigation_target() -> bool:
	return is_instance_valid(_focus_on) and _focus_on.has_method("allows_navigation_input") and _focus_on.allows_navigation_input(_interacting_point)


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
		_request_ui_haptic()
	if is_instance_valid(_laser):
		_laser.visible = enabled and show_laser and _focus_on != null


func _loose_focus() -> void:
	_hover_control_id = 0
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


func ui_hover_feedback(control: Control) -> void:
	# Pulse only on a new actionable widget, never on every pointer movement.
	while control and not (control is BaseButton or control is Range):
		control = control.get_parent() as Control
	var id := control.get_instance_id() if control else 0
	if id == _hover_control_id:
		return
	_hover_control_id = id
	if not control or (control is BaseButton and control.disabled):
		return
	_request_ui_haptic()


func _request_ui_haptic() -> void:
	var now := Time.get_ticks_msec()
	if now - _last_haptic_ms < 120:
		return
	var hand_tracker := XRServer.get_tracker("/user/hand_tracker/%s" % _hand_id) as XRHandTracker
	if hand_tracker and hand_tracker.has_tracking_data and hand_tracker.hand_tracking_source == XRHandTracker.HAND_TRACKING_SOURCE_UNOBSTRUCTED:
		return
	if not is_instance_valid(_xr_collision_hand) or not _xr_collision_hand.get_has_tracking_data():
		return
	_last_haptic_ms = now
	_xr_collision_hand.trigger_haptic_pulse("haptic", 0.0, 0.12, 0.018, 0.0)
	if is_instance_valid(_runtime) and _runtime.is_recording():
		_runtime.record_event(&"ui_hover_haptic_requested", {"hand": String(_hand_id), "duration_ms": 18, "amplitude": 0.12})
