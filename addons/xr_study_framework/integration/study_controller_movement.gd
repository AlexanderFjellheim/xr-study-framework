@tool
class_name StudyControllerMovement
extends GXDKDirectMovement

## Controller snap turns fire once per stick excursion. Smooth turning and
## translation retain GXDK's implementation; gesture providers stay unchanged.
const SNAP_THRESHOLD := 0.7
const NEUTRAL_THRESHOLD := 0.3
var _snap_ready := true

func _process_locomotion(delta: float) -> void:
	if rotation_step_angle <= 0.0 or rotation_speed <= 0.0:
		super._process_locomotion(delta)
		return
	if not enabled or not _character_body or not _locomotion_handler:
		_snap_ready = false
		return
	var stick := Vector2.ZERO
	if _xr_collision_hand:
		var value: Variant = _xr_collision_hand.get_input(movement_action)
		if value is Vector2:
			stick = value
	elif _xr_controller:
		stick = _xr_controller.get_vector2(movement_action)
	var angle := _consume_snap(stick.x)
	if angle != 0.0:
		var player_basis := _character_body.global_basis
		_character_body.global_basis = player_basis.rotated(player_basis.y, angle)
	# Keep GXDK translation, but suppress its time-accumulated turning.
	var speed := rotation_speed
	rotation_speed = 0.0
	super._process_locomotion(delta)
	rotation_speed = speed

func _consume_snap(axis: float) -> float:
	if absf(axis) <= NEUTRAL_THRESHOLD:
		_snap_ready = true
	if _snap_ready and absf(axis) >= SNAP_THRESHOLD:
		_snap_ready = false
		return -signf(axis) * rotation_step_angle
	return 0.0
