class_name StudyGrabPlaceTask
extends Node3D

## Objects accept contact, pickup and handover until placed successfully.

@export_range(0.5, 1.5, 0.05) var route_scale := 1.0
@export_range(0.1, 1.0, 0.05) var settle_time_seconds := 0.30
@export_range(0.01, 0.5, 0.01) var position_tolerance_m := 0.12
@export var require_rotation_match := true
@export_range(1.0, 180.0, 1.0) var rotation_tolerance_deg := 25.0

var _runtime: StudyRuntime
var _recorder: StudyRecorder
var _pickup_observer: StudyPickupObserver
var _target_labels: Array[Label3D] = []
var _object_layers: Array[int] = []
var _object_masks: Array[int] = []
var _objects: Array[RigidBody3D] = []
var _targets: Array[Area3D] = []
var _desired_poses: Array[Node3D] = []
var _object_ids: Array[StringName] = []
var _start_transforms: Array[Transform3D] = []
var _completed: Array[bool] = []
var _settle_seconds: Array[float] = []
var _pickups: Array[int] = []
var _drops: Array[int] = []
var _target_entries: Array[int] = []
var _target_exits: Array[int] = []
var _failed_placements: Array[int] = []
var _max_hands_holding: Array[int] = []
var _pickup_sources: Array[Dictionary] = []
var _object_paths: Array[float] = []
var _held_paths: Array[float] = []
var _unheld_paths: Array[float] = []
var _previous_object_positions: Array[Vector3] = []
var _entry_checked: Array[bool] = []
var _item_metrics: Array[Dictionary] = []
var _head: Node3D
var _player_body: Node3D
var _left_hand: Node3D
var _right_hand: Node3D
var _previous_head := Vector3.ZERO
var _previous_player := Vector3.ZERO
var _previous_left := Vector3.ZERO
var _previous_right := Vector3.ZERO
var _head_path_m := 0.0
var _player_path_m := 0.0
var _left_hand_path_m := 0.0
var _right_hand_path_m := 0.0
var _task_start_us := 0
var _grab_attempts := 0
var _last_grab_attempt_key := ""
var _out_of_bounds_resets := 0
var _active := false
var _layout_scaled := false
var _replay_placements: Array[Dictionary] = []


func _enter_tree() -> void:
	if not _layout_scaled:
		_scale_course_layout()
		_layout_scaled = true


func _ready() -> void:
	_collect_course_nodes()
	_reset_all_objects(true)
	_runtime = StudyRuntime.find(self)
	if not _runtime:
		push_error("StudyGrabPlaceTask could not find StudyRuntime.")
		return
	_pickup_observer = _runtime.get_pickup_observer()
	_recorder = _runtime.get_node_or_null("Recorder") as StudyRecorder
	if not _pickup_observer or not _recorder:
		push_error("StudyGrabPlaceTask could not find the study observers.")
		return
	_runtime.trial_started.connect(_on_trial_started)
	_runtime.trial_stopped.connect(_on_trial_stopped)
	_pickup_observer.object_picked_up.connect(_on_object_picked_up)
	_pickup_observer.object_dropped.connect(_on_object_dropped)
	_recorder.event_recorded.connect(_on_event_recorded)
	for index: int in _targets.size():
		_targets[index].body_entered.connect(_on_target_body_entered.bind(index))
		_targets[index].body_exited.connect(_on_target_body_exited.bind(index))
	_resolve_player_nodes()
	_runtime.replay.replay_started.connect(_cache_replay_progress)
	_runtime.replay.position_applied.connect(_show_replay_progress)
	_update_targets()


func _cache_replay_progress(_session_dir: String) -> void:
	_replay_placements.clear()
	for event: Dictionary in _runtime.replay.get_recorded_events():
		if event.get("event_type") == "placement_item_succeeded":
			_replay_placements.append(event)
	_show_replay_progress(0.0)


func _show_replay_progress(time_us: float) -> void:
	# Recompute from unique completion events so backward seeks also work.
	# Existing recordings already contain these events; no data migration needed.
	var completed := {}
	for event: Dictionary in _replay_placements:
		if float(event.get("t_us", 0)) <= time_us:
			var object_id := String(event.get("payload", {}).get("object_id", ""))
			if not object_id.is_empty():
				completed[object_id] = true
	for index: int in _objects.size():
		_show_target_completed(index, completed.has(String(_object_ids[index])))


func _physics_process(delta: float) -> void:
	if not _active:
		return
	_accumulate_participant_paths()
	for index: int in _objects.size():
		if _completed[index]:
			continue
		var object := _objects[index]
		var held_count := GXDKPickup.picked_up_count(object)
		_max_hands_holding[index] = maxi(_max_hands_holding[index], held_count)
		var step := object.global_position.distance_to(_previous_object_positions[index])
		if step < 0.5:
			_object_paths[index] += step
			if held_count > 0:
				_held_paths[index] += step
			else:
				_unheld_paths[index] += step
		_previous_object_positions[index] = object.global_position

		if object.global_position.y < -0.5:
			_out_of_bounds_resets += 1
			_runtime.record_event(&"placement_object_reset", {
				"object_id": String(_object_ids[index]),
				"reason": "out_of_bounds",
			})
			_reset_object(index, false)
			continue

		var inside := _targets[index].overlaps_body(object)
		var errors := _pose_errors(index)
		var pose_valid := float(errors["position_error_m"]) <= position_tolerance_m
		pose_valid = pose_valid and (
			not _requires_rotation(index)
			or float(errors["rotation_error_deg"]) <= rotation_tolerance_deg
		)
		if inside and held_count == 0 and pose_valid:
			_settle_seconds[index] += delta
			if _settle_seconds[index] >= settle_time_seconds:
				_complete_item(index, errors)
		elif inside and held_count == 0:
			_settle_seconds[index] = 0.0
			if not _entry_checked[index]:
				_entry_checked[index] = true
				_failed_placements[index] += 1
				_runtime.record_event(&"placement_attempt_failed", {
					"object_id": String(_object_ids[index]),
					"reason": "pose_tolerance",
					"position_error_m": errors["position_error_m"],
					"rotation_error_deg": errors["rotation_error_deg"],
				})
		else:
			_settle_seconds[index] = 0.0


func _on_trial_started(_session_dir: String) -> void:
	_reset_trial_state()
	_reset_all_objects(false)
	_active = true
	_task_start_us = Time.get_ticks_usec()
	_runtime.record_event(&"grab_place_task_configured", {
		"course_type": "open_navigation_manipulation",
		"placement_rules_version": 2,
		"rotation_matching": "shape_symmetry",
		"object_ids": _strings(_object_ids),
		"item_count": _objects.size(),
		"route_scale": route_scale,
		"position_tolerance_m": position_tolerance_m,
		"require_rotation_match": require_rotation_match,
		"rotation_tolerance_deg": rotation_tolerance_deg,
		"accepted_strategies": ["physical_contact", "pickup", "handover", "bimanual"],
	})
	_update_targets()


func _on_trial_stopped(_session_dir: String) -> void:
	_active = false
	for object: RigidBody3D in _objects:
		object.freeze = true


func _on_object_picked_up(object: PhysicsBody3D, study_id: StringName, source_id: StringName) -> void:
	var index := _objects.find(object)
	if not _active or index < 0 or _completed[index]:
		return
	_pickups[index] += 1
	_pickup_sources[index][String(source_id)] = true
	_runtime.record_event(&"placement_object_acquired", {
		"object_id": String(study_id),
		"source": String(source_id),
		"pickup_number": _pickups[index],
	})


func _on_object_dropped(object: PhysicsBody3D, _study_id: StringName, _source_id: StringName) -> void:
	var index := _objects.find(object)
	if not _active or index < 0 or _completed[index]:
		return
	if GXDKPickup.picked_up_count(object) == 0:
		_drops[index] += 1


func _on_event_recorded(event: Dictionary) -> void:
	if not _active or String(event.get("event_type", "")) != "xr_action_pressed":
		return
	var payload := event.get("payload", {}) as Dictionary
	if String(payload.get("action", "")) != "grip_click":
		return
	var key := "%s:%s" % [event.get("physics_tick", -1), payload.get("source", "unknown")]
	if key != _last_grab_attempt_key:
		_last_grab_attempt_key = key
		_grab_attempts += 1


func _on_target_body_entered(body: Node3D, target_index: int) -> void:
	if not _active or body != _objects[target_index] or _completed[target_index]:
		return
	_target_entries[target_index] += 1
	_entry_checked[target_index] = false
	_runtime.record_event(&"target_entered", {
		"object_id": String(_object_ids[target_index]),
		"target_index": target_index,
	})


func _on_target_body_exited(body: Node3D, target_index: int) -> void:
	if not _active or body != _objects[target_index] or _completed[target_index]:
		return
	_target_exits[target_index] += 1
	_entry_checked[target_index] = false
	_runtime.record_event(&"target_exited", {
		"object_id": String(_object_ids[target_index]),
		"target_index": target_index,
	})


func _complete_item(index: int, errors: Dictionary) -> void:
	_completed[index] = true
	var object := _objects[index]
	object.freeze = true
	object.linear_velocity = Vector3.ZERO
	object.angular_velocity = Vector3.ZERO
	# Frozen bodies can still be grabbed as static objects in GXDK. Remove
	# completed items from its detection queries as well as physical contact.
	object.collision_layer = 0
	object.collision_mask = 0
	var strategy := _strategy_for(index)
	var item := {
		"course_index": index,
		"object_id": String(_object_ids[index]),
		"target_id": String(_targets[index].name),
		"completion_time_ms": float(Time.get_ticks_usec() - _task_start_us) / 1000.0,
		"strategy": strategy,
		"pickup_count": _pickups[index],
		"drop_count": _drops[index],
		"pickup_sources": _pickup_sources[index].keys(),
		"max_simultaneous_hands": _max_hands_holding[index],
		"failed_placements": _failed_placements[index],
		"target_entries": _target_entries[index],
		"target_exits": _target_exits[index],
		"position_error_m": errors["position_error_m"],
		"rotation_error_deg": errors["rotation_error_deg"],
		"object_path_m": _object_paths[index],
		"held_object_path_m": _held_paths[index],
		"unheld_object_path_m": _unheld_paths[index],
	}
	_item_metrics[index] = item
	_runtime.record_event(&"placement_item_succeeded", item)
	_update_targets()
	if _completed.count(true) == _completed.size():
		_complete_task()


func _complete_task() -> void:
	_active = false
	var total_pickups := 0
	var total_drops := 0
	var total_failed := 0
	var total_entries := 0
	var total_exits := 0
	var total_object_path := 0.0
	var total_unheld_path := 0.0
	var physical_only := 0
	var bimanual := 0
	var max_position_error := 0.0
	for index: int in _objects.size():
		total_pickups += _pickups[index]
		total_drops += _drops[index]
		total_failed += _failed_placements[index]
		total_entries += _target_entries[index]
		total_exits += _target_exits[index]
		total_object_path += _object_paths[index]
		total_unheld_path += _unheld_paths[index]
		physical_only += 1 if _pickups[index] == 0 else 0
		bimanual += 1 if _max_hands_holding[index] >= 2 else 0
		max_position_error = maxf(max_position_error, float(_item_metrics[index]["position_error_m"]))
	var regrabs := maxi(0, total_pickups - (_objects.size() - physical_only))
	var metrics := {
		"course_type": "open_navigation_manipulation",
		"placement_rules_version": 2,
		"rotation_matching": "shape_symmetry",
		"item_count": _objects.size(),
		"completion_time_ms": float(Time.get_ticks_usec() - _task_start_us) / 1000.0,
		"grab_attempts": _grab_attempts,
		"successful_pickups": total_pickups,
		"regrabs": regrabs,
		"drops": total_drops,
		"failed_releases": total_failed,
		"target_entries": total_entries,
		"target_exits": total_exits,
		"corrective_actions": regrabs + total_failed + total_exits + _out_of_bounds_resets,
		"position_error_m": max_position_error,
		"physical_contact_only_items": physical_only,
		"bimanual_items": bimanual,
		"object_path_m": total_object_path,
		"unheld_object_path_m": total_unheld_path,
		"head_path_m": _head_path_m,
		"player_body_path_m": _player_path_m,
		"left_hand_path_m": _left_hand_path_m,
		"right_hand_path_m": _right_hand_path_m,
	}
	_runtime.record_event(&"placement_succeeded", metrics)
	_runtime.complete_task(true, metrics)


func _strategy_for(index: int) -> String:
	if _pickups[index] == 0:
		return "physical_contact"
	if _max_hands_holding[index] >= 2:
		return "bimanual"
	if _pickup_sources[index].size() > 1:
		return "handover"
	if _unheld_paths[index] > 0.03:
		return "contact_and_pickup"
	return "pickup"


func _pose_errors(index: int) -> Dictionary:
	var object := _objects[index]
	var desired := _desired_poses[index]
	return {
		"position_error_m": object.global_position.distance_to(desired.global_position),
		"rotation_error_deg": _shape_rotation_error(index, object.global_basis, desired.global_basis),
	}


func _shape_rotation_error(index: int, actual: Basis, desired: Basis) -> float:
	actual = actual.orthonormalized()
	desired = desired.orthonormalized()
	if index == 1:
		return 0.0 # Sphere.
	if index == 2:
		return rad_to_deg(acos(clampf(absf(actual.y.dot(desired.y)), 0.0, 1.0)))
	# A plain cube has 24 equivalent orientations (six faces, four turns).
	var error := PI
	var axes: Array[Vector3] = [Vector3.RIGHT, Vector3.LEFT, Vector3.UP, Vector3.DOWN, Vector3.FORWARD, Vector3.BACK]
	var rotation := actual.get_rotation_quaternion()
	for x: Vector3 in axes:
		for y: Vector3 in axes:
			if x.dot(y) == 0.0:
				var equivalent := desired * Basis(x, y, x.cross(y))
				error = minf(error, rotation.angle_to(equivalent.get_rotation_quaternion()))
	return rad_to_deg(error)


func _requires_rotation(index: int) -> bool:
	# A sphere has no meaningful yaw.
	return require_rotation_match and index != 1


func _collect_course_nodes() -> void:
	_objects.assign([
		get_node("Objects/CubeObject"),
		get_node("Objects/SphereObject"),
		get_node("Objects/CylinderObject"),
	])
	_targets.assign([
		get_node("Targets/CubeTarget"),
		get_node("Targets/SphereTarget"),
		get_node("Targets/CylinderTarget"),
	])
	for shape_name: String in ["Cube", "Sphere", "Cylinder"]:
		_target_labels.append(get_node("Pedestals/%sEnd/Label" % shape_name) as Label3D)
	for target: Area3D in _targets:
		_desired_poses.append(target.get_node("DesiredPose") as Node3D)
	for object: RigidBody3D in _objects:
		_start_transforms.append(object.transform)
		_object_layers.append(object.collision_layer)
		_object_masks.append(object.collision_mask)
		var trackable := StudyTrackable.find_for_node(object)
		_object_ids.append(trackable.study_id if trackable else StringName(object.name))


func _scale_course_layout() -> void:
	for root_name: String in ["Pedestals", "Objects", "Targets"]:
		var root := get_node_or_null(root_name)
		if not root:
			continue
		for child: Node in root.get_children():
			if child is Node3D:
				var point := (child as Node3D).position
				point.x *= route_scale
				point.z *= route_scale
				(child as Node3D).position = point


func _reset_trial_state() -> void:
	_completed.assign([false, false, false])
	_settle_seconds.assign([0.0, 0.0, 0.0])
	_pickups.assign([0, 0, 0])
	_drops.assign([0, 0, 0])
	_target_entries.assign([0, 0, 0])
	_target_exits.assign([0, 0, 0])
	_failed_placements.assign([0, 0, 0])
	_max_hands_holding.assign([0, 0, 0])
	_pickup_sources.assign([{}, {}, {}])
	_object_paths.assign([0.0, 0.0, 0.0])
	_held_paths.assign([0.0, 0.0, 0.0])
	_unheld_paths.assign([0.0, 0.0, 0.0])
	_entry_checked.assign([false, false, false])
	_item_metrics.assign([{}, {}, {}])
	_previous_object_positions.clear()
	for object: RigidBody3D in _objects:
		_previous_object_positions.append(object.global_position)
	_head_path_m = 0.0
	_player_path_m = 0.0
	_left_hand_path_m = 0.0
	_right_hand_path_m = 0.0
	_previous_head = _head.global_position if is_instance_valid(_head) else Vector3.ZERO
	_previous_player = _player_body.global_position if is_instance_valid(_player_body) else Vector3.ZERO
	_previous_left = _left_hand.global_position if is_instance_valid(_left_hand) else Vector3.ZERO
	_previous_right = _right_hand.global_position if is_instance_valid(_right_hand) else Vector3.ZERO
	_grab_attempts = 0
	_last_grab_attempt_key = ""
	_out_of_bounds_resets = 0


func _reset_all_objects(frozen: bool) -> void:
	for index: int in _objects.size():
		_reset_object(index, frozen)


func _reset_object(index: int, frozen: bool) -> void:
	var object := _objects[index]
	object.freeze = true
	object.linear_velocity = Vector3.ZERO
	object.angular_velocity = Vector3.ZERO
	object.collision_layer = _object_layers[index]
	object.collision_mask = _object_masks[index]
	object.transform = _start_transforms[index]
	object.sleeping = false
	if not frozen:
		object.set_deferred("freeze", false)


func _resolve_player_nodes() -> void:
	_player_body = _runtime.get_node_or_null(_runtime.local_player_path) as Node3D
	if not _player_body:
		return
	_head = _player_body.get_node_or_null(_runtime.head_path_from_player) as Node3D
	_left_hand = _player_body.get_node_or_null(_runtime.left_hand_path_from_player) as Node3D
	_right_hand = _player_body.get_node_or_null(_runtime.right_hand_path_from_player) as Node3D


func _accumulate_participant_paths() -> void:
	if is_instance_valid(_head):
		_head_path_m += _horizontal_step(_previous_head, _head.global_position)
		_previous_head = _head.global_position
	if is_instance_valid(_player_body):
		_player_path_m += _horizontal_step(_previous_player, _player_body.global_position)
		_previous_player = _player_body.global_position
	if is_instance_valid(_left_hand):
		_left_hand_path_m += _safe_step(_previous_left, _left_hand.global_position)
		_previous_left = _left_hand.global_position
	if is_instance_valid(_right_hand):
		_right_hand_path_m += _safe_step(_previous_right, _right_hand.global_position)
		_previous_right = _right_hand.global_position


func _horizontal_step(from: Vector3, to: Vector3) -> float:
	var delta := to - from
	delta.y = 0.0
	return delta.length() if delta.length() < 0.5 else 0.0


func _safe_step(from: Vector3, to: Vector3) -> float:
	var distance := from.distance_to(to)
	return distance if distance < 0.5 else 0.0


func _update_targets() -> void:
	for index: int in _targets.size():
		_show_target_completed(index, index < _completed.size() and _completed[index])


func _show_target_completed(index: int, completed: bool) -> void:
	_target_labels[index].text = "Done" if completed else "Place here"
	(_targets[index].get_node("Visual") as MeshInstance3D).visible = not completed


func _strings(values: Array[StringName]) -> Array[String]:
	var result: Array[String] = []
	for value: StringName in values:
		result.append(String(value))
	return result
