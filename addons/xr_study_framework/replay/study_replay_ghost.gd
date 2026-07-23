class_name StudyReplayGhost
extends Node3D

var head: Node3D
var left_hand: Node3D
var right_hand: Node3D
var _reported_missing_nodes := false


func _ready() -> void:
	_resolve_pose_nodes()


func is_ready_for_pose() -> bool:
	return _resolve_pose_nodes()


func apply_pose(
	head_transform: Transform3D,
	left_transform: Transform3D,
	right_transform: Transform3D
) -> bool:
	if not _resolve_pose_nodes():
		if not _reported_missing_nodes:
			push_error("StudyReplayGhost is missing Head, LeftHand, or RightHand.")
			_reported_missing_nodes = true
		return false

	head.global_transform = head_transform
	left_hand.global_transform = left_transform
	right_hand.global_transform = right_transform
	return true


func _resolve_pose_nodes() -> bool:
	if not is_instance_valid(head):
		head = get_node_or_null("Head") as Node3D
	if not is_instance_valid(left_hand):
		left_hand = get_node_or_null("LeftHand") as Node3D
	if not is_instance_valid(right_hand):
		right_hand = get_node_or_null("RightHand") as Node3D

	return (
		is_instance_valid(head)
		and is_instance_valid(left_hand)
		and is_instance_valid(right_hand)
	)
