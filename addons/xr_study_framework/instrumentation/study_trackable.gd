class_name StudyTrackable
extends Node

## Stable identifier used in recordings. Keep this unchanged between sessions.
@export var study_id: StringName

## Node whose state is recorded. Empty means the parent node.
@export var target_path: NodePath = NodePath("..")

@export var record_transform: bool = true
@export var record_velocity: bool = true

## Optional properties such as "value", "angle", or "is_on".
## Only Variant-compatible values should be listed.
@export var recorded_properties: PackedStringArray = PackedStringArray()
@export var reset_with_trial: bool = true

var _target: Node
var _property_names: Dictionary = {}
var _replay_active := false
var _cached_freeze := false
var _cached_collision_layer := 0
var _cached_collision_mask := 0
var _cached_process_mode := Node.PROCESS_MODE_INHERIT
var _initial_state: Dictionary = {}
var _pre_replay_state: Dictionary = {}


func _ready() -> void:
	_target = get_node_or_null(target_path)
	if not _target:
		push_error("StudyTrackable '%s' has no valid target." % study_id)
		return

	for property_info: Dictionary in _target.get_property_list():
		_property_names[StringName(property_info.get("name", ""))] = true

	add_to_group(&"study_trackable")
	_initial_state = capture_state()


func get_target() -> Node:
	return _target


func capture_state() -> Dictionary:
	var state: Dictionary = {}
	if not is_instance_valid(_target):
		return state

	if record_transform and _target is Node3D:
		state["transform"] = (_target as Node3D).global_transform

	if record_velocity and _target is RigidBody3D:
		var body := _target as RigidBody3D
		state["linear_velocity"] = body.linear_velocity
		state["angular_velocity"] = body.angular_velocity

	if not recorded_properties.is_empty():
		var properties: Dictionary = {}
		for property_name: String in recorded_properties:
			var key := StringName(property_name)
			if _property_names.has(key):
				properties[property_name] = _target.get(key)
		state["properties"] = properties

	return state


func apply_state(state: Dictionary) -> void:
	if not is_instance_valid(_target):
		return

	if state.has("transform") and _target is Node3D:
		var recorded_transform: Transform3D = state["transform"]
		(_target as Node3D).global_transform = recorded_transform

	if _target is RigidBody3D:
		var body := _target as RigidBody3D
		body.sleeping = false
		if state.has("linear_velocity"):
			var recorded_linear_velocity: Vector3 = state["linear_velocity"]
			body.linear_velocity = recorded_linear_velocity
		if state.has("angular_velocity"):
			var recorded_angular_velocity: Vector3 = state["angular_velocity"]
			body.angular_velocity = recorded_angular_velocity

	var properties: Dictionary = state.get("properties", {})
	for property_name: Variant in properties:
		var key := StringName(str(property_name))
		if _property_names.has(key):
			_target.set(key, properties[property_name])


func reset_to_initial_state() -> void:
	if reset_with_trial and not _initial_state.is_empty():
		apply_state(_initial_state)


func begin_replay() -> void:
	if _replay_active or not is_instance_valid(_target):
		return

	_replay_active = true
	_pre_replay_state = capture_state()
	_cached_process_mode = _target.process_mode
	_target.process_mode = Node.PROCESS_MODE_DISABLED
	if _target is CollisionObject3D:
		_cached_collision_layer = _target.collision_layer
		_cached_collision_mask = _target.collision_mask
		_target.collision_layer = 0
		_target.collision_mask = 0

	if _target is RigidBody3D:
		var body := _target as RigidBody3D
		_cached_freeze = body.freeze
		body.freeze = true
		body.linear_velocity = Vector3.ZERO
		body.angular_velocity = Vector3.ZERO


func end_replay() -> void:
	if not _replay_active or not is_instance_valid(_target):
		return

	_target.process_mode = _cached_process_mode
	if _target is CollisionObject3D:
		_target.collision_layer = _cached_collision_layer
		_target.collision_mask = _cached_collision_mask
	if not _pre_replay_state.is_empty():
		apply_state(_pre_replay_state)

	if _target is RigidBody3D:
		(_target as RigidBody3D).freeze = _cached_freeze

	_pre_replay_state.clear()
	_replay_active = false


static func find_for_node(node: Node) -> StudyTrackable:
	if node is StudyTrackable:
		return node as StudyTrackable

	for child: Node in node.get_children():
		if child is StudyTrackable:
			return child as StudyTrackable
		var nested := find_for_node(child)
		if nested:
			return nested

	return null
