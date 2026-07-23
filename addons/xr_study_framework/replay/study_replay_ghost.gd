class_name StudyReplayGhost
extends Node3D

@onready var head: Node3D = $Head
@onready var left_hand: Node3D = $LeftHand
@onready var right_hand: Node3D = $RightHand


func apply_pose(head_transform: Transform3D, left_transform: Transform3D, right_transform: Transform3D) -> void:
	head.global_transform = head_transform
	left_hand.global_transform = left_transform
	right_hand.global_transform = right_transform
