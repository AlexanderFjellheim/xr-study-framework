class_name StudyReplayGhost
extends Node3D

## Copy only serialized scene state. In particular, do not use
## DUPLICATE_INTERNAL_STATE here: Node3D's cached global transform belongs to
## the live hand and can both leak the current hand rotation into replay and
## query global_transform while the duplicate is still outside the tree.
const VISUAL_DUPLICATE_FLAGS := 0
const DEFAULT_HEAD_SCENE := preload("res://addons/xr_study_framework/scenes/study_replay_head.tscn")

var head: Node3D
var left_hand: Node3D
var right_hand: Node3D
var _left_skeleton: Skeleton3D
var _right_skeleton: Skeleton3D
var _left_bone_indices: PackedInt32Array = []
var _right_bone_indices: PackedInt32Array = []
var _visuals_configured := false
var _head_visual_configured := false
var _left_visual_configured := false
var _right_visual_configured := false
var _reported_missing_skeletons := false
var _reported_missing_nodes := false


func _ready() -> void:
	_resolve_pose_nodes()


func is_ready_for_pose() -> bool:
	return _resolve_pose_nodes()


func has_visuals() -> bool:
	return _visuals_configured


func reset_visuals() -> void:
	if not _resolve_pose_nodes():
		return
	for anchor: Node3D in [head, left_hand, right_hand]:
		for child: Node in anchor.get_children(true):
			anchor.remove_child(child)
			child.free()
	_left_skeleton = null
	_right_skeleton = null
	_left_bone_indices.clear()
	_right_bone_indices.clear()
	_visuals_configured = false
	_head_visual_configured = false
	_left_visual_configured = false
	_right_visual_configured = false
	_reported_missing_skeletons = false


func configure_visuals(
	head_source: Node3D,
	left_source: Node3D,
	right_source: Node3D,
	head_override: PackedScene,
	left_override: PackedScene,
	right_override: PackedScene,
	left_visual_path: NodePath,
	right_visual_path: NodePath,
	ghost_transparency: float
) -> bool:
	if _visuals_configured:
		return true
	if not _resolve_pose_nodes():
		return false

	if not _head_visual_configured:
		_attach_override(
			head,
			head_override if head_override else DEFAULT_HEAD_SCENE,
			ghost_transparency
		)
		_head_visual_configured = head.get_child_count(true) > 0

	if not _left_visual_configured:
		_left_skeleton = _attach_hand_visual(
			left_hand,
			left_source,
			left_override,
			left_visual_path,
			ghost_transparency
		)
		_left_visual_configured = left_hand.get_child_count(true) > 0
	if not _right_visual_configured:
		_right_skeleton = _attach_hand_visual(
			right_hand,
			right_source,
			right_override,
			right_visual_path,
			ghost_transparency
		)
		_right_visual_configured = right_hand.get_child_count(true) > 0

	_visuals_configured = _left_visual_configured and _right_visual_configured
	if (
		_visuals_configured
		and not _reported_missing_skeletons
		and not is_instance_valid(_left_skeleton)
		and not is_instance_valid(_right_skeleton)
	):
		push_warning("StudyReplay found no Skeleton3D in the replay visuals. Root poses still replay, but finger poses are unavailable.")
		_reported_missing_skeletons = true
	return true


func configure_bone_layouts(left_layout: Dictionary, right_layout: Dictionary) -> void:
	_left_bone_indices = _make_bone_index_map(_left_skeleton, left_layout.get("bone_names", []))
	_right_bone_indices = _make_bone_index_map(_right_skeleton, right_layout.get("bone_names", []))


func apply_pose(
	head_transform: Transform3D,
	left_transform: Transform3D,
	right_transform: Transform3D
) -> bool:
	if not _resolve_pose_nodes():
		if not _reported_missing_nodes:
			push_error("StudyReplayGhost is missing Head, LeftHand, or RightHand anchors.")
			_reported_missing_nodes = true
		return false

	head.global_transform = head_transform
	left_hand.global_transform = left_transform
	right_hand.global_transform = right_transform
	return true


func apply_bone_poses(left_poses: Array, right_poses: Array) -> void:
	_apply_skeleton_pose(_left_skeleton, _left_bone_indices, left_poses)
	_apply_skeleton_pose(_right_skeleton, _right_bone_indices, right_poses)


func _attach_hand_visual(
	anchor: Node3D,
	source_hand: Node3D,
	override_scene: PackedScene,
	visual_path: NodePath,
	ghost_transparency: float
) -> Skeleton3D:
	var visual: Node
	var relative_transform := Transform3D.IDENTITY

	if override_scene:
		visual = override_scene.instantiate()
	elif is_instance_valid(source_hand):
		if visual_path.is_empty():
			visual = _duplicate_visual_branches(source_hand)
		else:
			var source_visual := source_hand.get_node_or_null(visual_path)
			if source_visual:
				visual = source_visual.duplicate(VISUAL_DUPLICATE_FLAGS)
				if source_visual is Node3D:
					relative_transform = source_hand.global_transform.affine_inverse() * (source_visual as Node3D).global_transform
		if not visual:
			if visual_path.is_empty():
				push_warning("Replay found no mesh or Skeleton3D branch below hand: %s" % source_hand.get_path())
			else:
				push_warning("Replay hand visual path does not resolve: %s" % visual_path)
			return null

	if not visual:
		return null

	anchor.add_child(visual)
	if visual is Node3D:
		(visual as Node3D).transform = relative_transform
	_prepare_visual_subtree(visual, ghost_transparency)
	return _find_skeleton(visual)


func _duplicate_visual_branches(source_hand: Node3D) -> Node3D:
	# GXDK creates a physical hand and a tracked-location ghost. Prefer the first
	# skeletal branch so replay draws one hand and copies no interaction logic.
	var container := Node3D.new()
	container.name = "ReplayHandVisual"
	var skeletal_branch: Node
	for child: Node in source_hand.get_children(true):
		if child is Skeleton3D or not child.find_children("*", "Skeleton3D", true, false).is_empty():
			skeletal_branch = child
			break

	if skeletal_branch:
		var duplicate := skeletal_branch.duplicate(VISUAL_DUPLICATE_FLAGS)
		if duplicate:
			container.add_child(duplicate)
	else:
		for child: Node in source_hand.get_children(true):
			if not _contains_visual_data(child):
				continue
			var duplicate := child.duplicate(VISUAL_DUPLICATE_FLAGS)
			if duplicate:
				container.add_child(duplicate)

	if container.get_child_count(true) == 0:
		container.free()
		return null
	return container


func _contains_visual_data(root: Node) -> bool:
	if root is GeometryInstance3D or root is Skeleton3D:
		return true
	if not root.find_children("*", "GeometryInstance3D", true, false).is_empty():
		return true
	return not root.find_children("*", "Skeleton3D", true, false).is_empty()


func _attach_override(anchor: Node3D, scene: PackedScene, ghost_transparency: float) -> void:
	var visual := scene.instantiate()
	if not visual:
		return
	anchor.add_child(visual)
	if visual is Node3D:
		(visual as Node3D).transform = Transform3D.IDENTITY
	_prepare_visual_subtree(visual, ghost_transparency)


func _prepare_visual_subtree(root: Node, ghost_transparency: float) -> void:
	var nodes: Array[Node] = [root]
	nodes.append_array(root.find_children("*", "Node", true, false))
	for node: Node in nodes:
		node.process_mode = Node.PROCESS_MODE_DISABLED
		if node is CollisionObject3D:
			var collision := node as CollisionObject3D
			collision.collision_layer = 0
			collision.collision_mask = 0
		if node is GeometryInstance3D:
			var geometry := node as GeometryInstance3D
			geometry.transparency = clampf(ghost_transparency, 0.0, 0.95)
			geometry.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF


func _find_skeleton(root: Node) -> Skeleton3D:
	if root is Skeleton3D:
		return root as Skeleton3D
	var matches := root.find_children("*", "Skeleton3D", true, false)
	return matches[0] as Skeleton3D if not matches.is_empty() else null


func _make_bone_index_map(skeleton: Skeleton3D, bone_names: Array) -> PackedInt32Array:
	var result := PackedInt32Array()
	if not is_instance_valid(skeleton):
		return result
	for bone_name: Variant in bone_names:
		result.append(skeleton.find_bone(str(bone_name)))
	return result


func _apply_skeleton_pose(skeleton: Skeleton3D, indices: PackedInt32Array, poses: Array) -> void:
	if not is_instance_valid(skeleton):
		return
	var count := mini(indices.size(), poses.size())
	for pose_index: int in count:
		var bone_index := indices[pose_index]
		if bone_index >= 0 and poses[pose_index] is Transform3D:
			skeleton.set_bone_pose(bone_index, poses[pose_index])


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
