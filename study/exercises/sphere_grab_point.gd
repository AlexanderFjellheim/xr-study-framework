@tool
extends GXDKGrabPoint
## Keep the authored palm offset/pose, but let a sphere have any orientation.
## The arcade assigns the matching pickup; the editor uses the normal preview.
var pickup: GXDKPickup


func get_hand_transform(_hand_position: Vector3) -> Transform3D:
	if Engine.is_editor_hint() or not is_instance_valid(pickup):
		return global_transform
	# GXDK converts this into a ball-local grip. Matching the pickup basis means
	# its target rotation starts at the ball's existing rotation, without a snap.
	var palm_basis := pickup.global_basis.orthonormalized()
	return Transform3D(palm_basis, get_parent().global_position + palm_basis * position)
