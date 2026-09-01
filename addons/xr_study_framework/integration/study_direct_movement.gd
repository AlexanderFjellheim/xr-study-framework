class_name StudyDirectMovement
extends GXDKMovementProvider

## Project-owned direct movement provider for study rigs.
##
## It follows GXDKDirectMovement's MIT-licensed locomotion behavior, but always
## merges matching Godot InputMap axes. This lets a separate finger joystick
## drive `primary-x/+x/-y/+y` even when this node is below a GXDKCollisionHand,
## without editing the GXDK submodule.

@export var movement_action := "primary"
@export_range(0.0, 180.0, 0.1, "radians_as_degrees", "suffix:°/s") var rotation_speed := deg_to_rad(90.0)
@export_range(0.0, 180.0, 0.1, "radians_as_degrees") var rotation_step_angle := 0.0
@export_range(0.0, 100.0, 0.1, "suffix:m/s") var forward_movement_speed := 5.0
@export_range(0.0, 100.0, 1.0, "suffix:m/s") var strafe_movement_speed := 0.0
@export var movement_acceleration := 15.0
@export var merge_input_map_axes := true

var _xr_collision_hand: GXDKCollisionHand
var _xr_controller: XRController3D
var _accumulated_rotation := 0.0


func _enter_tree() -> void:
	super._enter_tree()
	_xr_collision_hand = GXDKCollisionHand.get_xr_collision_hand(self)
	if not _xr_collision_hand:
		_xr_controller = GXDK.get_xr_controller(self)


func _exit_tree() -> void:
	super._exit_tree()
	_xr_collision_hand = null
	_xr_controller = null


func _process_locomotion(delta: float) -> void:
	if not enabled or not _character_body or not _locomotion_handler:
		return

	var movement_input := _read_movement_input().limit_length(1.0)
	_apply_rotation(movement_input.x, delta)
	_apply_translation(movement_input, delta)


func _read_movement_input() -> Vector2:
	var result := Vector2.ZERO

	if _xr_collision_hand:
		var hand_input: Variant = _xr_collision_hand.get_input(StringName(movement_action))
		if hand_input is Vector2:
			result += hand_input
	elif _xr_controller:
		result += _xr_controller.get_vector2(StringName(movement_action))
	else:
		var controller_count := 0
		var controllers := XRServer.get_trackers(XRServer.TRACKER_CONTROLLER)
		for controller_path: Variant in controllers:
			var controller := controllers[controller_path] as XRControllerTracker
			if not controller:
				continue
			var controller_input: Variant = controller.get_input(StringName(movement_action))
			if controller_input is Vector2:
				result += controller_input
				controller_count += 1
		if controller_count > 0:
			result /= float(controller_count)

	if merge_input_map_axes:
		result += _read_input_map_axes()
	return result


func _read_input_map_axes() -> Vector2:
	var result := Vector2.ZERO
	var negative_x := movement_action + "-x"
	var positive_x := movement_action + "+x"
	var negative_y := movement_action + "-y"
	var positive_y := movement_action + "+y"

	if InputMap.has_action(negative_x) and InputMap.has_action(positive_x):
		result.x = Input.get_axis(negative_x, positive_x)
	if InputMap.has_action(negative_y) and InputMap.has_action(positive_y):
		result.y = Input.get_axis(negative_y, positive_y)
	return result


func _apply_rotation(horizontal_input: float, delta: float) -> void:
	if horizontal_input != 0.0 and rotation_speed > 0.0:
		_accumulated_rotation += -horizontal_input * delta * rotation_speed
		if absf(_accumulated_rotation) > rotation_step_angle:
			var player_basis: Basis = _character_body.global_basis
			_character_body.global_basis = player_basis.rotated(player_basis.y, _accumulated_rotation)
			_accumulated_rotation = 0.0
	else:
		_accumulated_rotation = 0.0


func _apply_translation(movement_input: Vector2, delta: float) -> void:
	if not _locomotion_handler.is_on_floor():
		return
	if strafe_movement_speed <= 0.0 and forward_movement_speed <= 0.0:
		return
	if movement_input == Vector2.ZERO:
		return

	var local_velocity: Vector3 = _character_body.global_basis.inverse() * _character_body.velocity
	var direction := Vector3(
		movement_input.x * strafe_movement_speed,
		0.0,
		-movement_input.y * forward_movement_speed
	)
	local_velocity.x = move_toward(local_velocity.x, direction.x, delta * movement_acceleration)
	local_velocity.z = move_toward(local_velocity.z, direction.z, delta * movement_acceleration)
	_character_body.velocity = _character_body.global_basis * local_velocity
