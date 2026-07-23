class_name StudyPickupObserver
extends Node

signal object_picked_up(object: PhysicsBody3D, study_id: StringName, source_id: StringName)
signal object_dropped(object: PhysicsBody3D, study_id: StringName, source_id: StringName)

var _recorder: StudyRecorder
var _player_root: Node


func configure(recorder: StudyRecorder, player_root: Node) -> void:
	_recorder = recorder
	_player_root = player_root
	_connect_pickups.call_deferred()


func _connect_pickups() -> void:
	if not is_instance_valid(_player_root):
		push_warning("StudyPickupObserver has no player root.")
		return

	for pickup: GXDKPickup in _find_pickups(_player_root):
		if not pickup.picked_up.is_connected(_on_picked_up):
			pickup.picked_up.connect(_on_picked_up)
		if not pickup.dropped.is_connected(_on_dropped):
			pickup.dropped.connect(_on_dropped)


func _find_pickups(root: Node) -> Array[GXDKPickup]:
	var result: Array[GXDKPickup] = []
	for child: Node in root.get_children():
		if child is GXDKPickup:
			result.append(child as GXDKPickup)
		result.append_array(_find_pickups(child))
	return result


func _on_picked_up(by: GXDKPickup, what: PhysicsBody3D) -> void:
	var study_id := _study_id_for(what)
	var source_id := _source_id_for(by)
	if is_instance_valid(_recorder):
		_recorder.record_event(&"object_picked_up", {
			"object_id": String(study_id),
			"source": String(source_id),
			"position": what.global_position,
		})
	object_picked_up.emit(what, study_id, source_id)


func _on_dropped(by: GXDKPickup, what: PhysicsBody3D) -> void:
	var study_id := _study_id_for(what)
	var source_id := _source_id_for(by)
	var payload := {
		"object_id": String(study_id),
		"source": String(source_id),
		"position": what.global_position,
	}
	if what is RigidBody3D:
		payload["linear_velocity"] = (what as RigidBody3D).linear_velocity
		payload["angular_velocity"] = (what as RigidBody3D).angular_velocity

	if is_instance_valid(_recorder):
		_recorder.record_event(&"object_dropped", payload)
	object_dropped.emit(what, study_id, source_id)


func _study_id_for(object: Node) -> StringName:
	var trackable := StudyTrackable.find_for_node(object)
	if trackable and not trackable.study_id.is_empty():
		return trackable.study_id
	return StringName(object.name)


func _source_id_for(pickup: GXDKPickup) -> StringName:
	var path := String(pickup.get_path()).to_lower()
	if "left" in path:
		return &"left_hand"
	if "right" in path:
		return &"right_hand"
	return StringName(pickup.name)
