extends Node3D

signal pressed

@export var enabled := true
@onready var cap: MeshInstance3D = $Cap
var _hands: Array[Node3D] = []
var _motion: Tween


func _on_body_entered(body: Node3D) -> void:
	if not body is GXDKCollisionHand or body in _hands:
		return
	_hands.append(body)
	if enabled and _hands.size() == 1:
		_move_cap(-0.025)
		pressed.emit()


func _on_body_exited(body: Node3D) -> void:
	_hands.erase(body)
	if _hands.is_empty():
		_move_cap(0.0)


func _move_cap(height: float) -> void:
	if _motion:
		_motion.kill()
	_motion = create_tween()
	_motion.tween_property(cap, "position:y", height, 0.08)
