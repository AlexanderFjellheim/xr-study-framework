class_name StudyPointingTask
extends Control

## Nine-target multidirectional Fitts task. Successive targets advance four
## positions around the ring, producing equal 160-degree movements in changing
## directions instead of a single repeated left/right axis.

const TARGET_COUNT := 9
const TARGET_STEP := 4
const NOMINAL_VIEWING_DISTANCE_M := 1.55

@export_range(1, 100, 1) var measured_selection_count := 18
@export_range(32.0, 180.0, 1.0) var target_width_px := 80.0
@export_range(120.0, 620.0, 1.0) var ring_diameter_px := 460.0
@export var panel_size_m := Vector2(1.2, 1.0)

@onready var instruction_label: Label = $Panel/Margin/VBox/Instruction
@onready var progress_label: Label = $Panel/Margin/VBox/Progress
@onready var task_area: Control = $Panel/Margin/VBox/TaskArea
@onready var target_template: Button = $Panel/Margin/VBox/TaskArea/TargetTemplate

var _runtime: StudyRuntime
var _head: Node3D
var _panel_3d: Node3D
var _targets: Array[Button] = []
var _active := false
var _anchor_acquired := false
var _active_target_index := 0
var _completed_selections := 0
var _total_misses := 0
var _target_misses := 0
var _target_entries := 0
var _target_exits := 0
var _target_presented_us := 0
var _pointer_path_px := 0.0
var _last_pointer_position := Vector2.ZERO
var _movement_start_viewport := Vector2.ZERO
var _has_pointer_position := false
var _movement_times_ms: Array[float] = []
var _endpoint_errors_px: Array[float] = []
var _total_pointer_path_px := 0.0

var recorded_phase := 0:
	set(value):
		recorded_phase = value
		if is_node_ready():
			_apply_recorded_visual_state()
var recorded_active_target_index := 0:
	set(value):
		recorded_active_target_index = value
		if is_node_ready():
			_apply_recorded_visual_state()
var recorded_completed_selections := 0:
	set(value):
		recorded_completed_selections = value
		if is_node_ready():
			_apply_recorded_visual_state()


func _ready() -> void:
	_runtime = StudyRuntime.find(self)
	if not _runtime:
		push_error("StudyPointingTask could not find StudyRuntime.")
		return
	var player := _runtime.get_node_or_null(_runtime.local_player_path)
	if player:
		_head = player.get_node_or_null(_runtime.head_path_from_player) as Node3D
	_panel_3d = get_viewport().get_parent() as Node3D
	_create_targets()
	_runtime.trial_started.connect(_on_trial_started)
	_runtime.trial_stopped.connect(_on_trial_stopped)
	task_area.gui_input.connect(_on_background_gui_input)
	_layout_targets.call_deferred()
	_apply_recorded_visual_state()


func _create_targets() -> void:
	for index: int in TARGET_COUNT:
		var target := target_template.duplicate() as Button
		target.name = "Target%02d" % index
		target.visible = true
		target.gui_input.connect(_on_target_gui_input.bind(index))
		target.mouse_entered.connect(_on_target_entered.bind(index))
		target.mouse_exited.connect(_on_target_exited.bind(index))
		task_area.add_child(target)
		_targets.append(target)
	target_template.queue_free()


func _on_trial_started(_session_dir: String) -> void:
	_active = true
	_anchor_acquired = false
	_active_target_index = 0
	_completed_selections = 0
	_total_misses = 0
	_target_misses = 0
	_target_entries = 0
	_target_exits = 0
	_pointer_path_px = 0.0
	_has_pointer_position = false
	_movement_times_ms.clear()
	_endpoint_errors_px.clear()
	_total_pointer_path_px = 0.0
	recorded_completed_selections = 0
	recorded_active_target_index = 0
	recorded_phase = 1
	_layout_targets()
	_activate_target(0)
	instruction_label.text = "Select the highlighted anchor"
	_update_progress()
	_runtime.record_event(&"pointing_task_configured", _configuration_payload())
	_runtime.record_event(&"pointing_anchor_presented", {
		"target_index": 0,
		"target_center_px": _target_center_viewport(_targets[0]),
	})


func _on_trial_stopped(_session_dir: String) -> void:
	_active = false
	_set_targets_enabled(false)


func _layout_targets() -> void:
	if _targets.is_empty():
		return
	var width := minf(target_width_px, maxf(24.0, task_area.size.y * 0.25))
	var diameter_limit := minf(task_area.size.x, task_area.size.y) - width - 20.0
	var diameter := minf(ring_diameter_px, maxf(width, diameter_limit))
	var centre := task_area.size * 0.5
	var target_size := Vector2(width, width)
	for index: int in _targets.size():
		var angle := -PI * 0.5 + TAU * float(index) / float(TARGET_COUNT)
		var offset := Vector2(cos(angle), sin(angle)) * diameter * 0.5
		_targets[index].size = target_size
		_targets[index].position = centre + offset - target_size * 0.5


func _on_target_gui_input(event: InputEvent, target_index: int) -> void:
	if not _active or target_index != _active_target_index:
		return
	var event_position := _mouse_event_position(event)
	if event_position == null:
		return
	var task_position := _targets[target_index].position + (event_position as Vector2)
	_accumulate_pointer_position(task_position)
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT and button.pressed:
			_submit_hit(task_position)
			accept_event()


func _on_background_gui_input(event: InputEvent) -> void:
	if not _active:
		return
	var event_position := _mouse_event_position(event)
	if event_position == null:
		return
	var task_position := event_position as Vector2
	_accumulate_pointer_position(task_position)
	if event is InputEventMouseButton:
		var button := event as InputEventMouseButton
		if button.button_index == MOUSE_BUTTON_LEFT and button.pressed:
			_total_misses += 1
			_target_misses += 1
			_runtime.record_event(&"pointing_selection_attempt", {
				"hit": false,
				"phase": "measured" if _anchor_acquired else "anchor",
				"selection_index": _completed_selections,
				"active_target_index": _active_target_index,
				"selection_position_px": _to_viewport_position(task_position),
			})


func _submit_hit(task_position: Vector2) -> void:
	var target := _targets[_active_target_index]
	var endpoint := _to_viewport_position(task_position)
	var target_center := _target_center_viewport(target)
	if not _anchor_acquired:
		_anchor_acquired = true
		_runtime.record_event(&"pointing_anchor_selected", {
			"target_index": _active_target_index,
			"selection_position_px": endpoint,
		})
		_begin_measured_target(_next_target(_active_target_index), task_position)
		return

	var movement_time_ms := float(Time.get_ticks_usec() - _target_presented_us) / 1000.0
	var endpoint_error_px := endpoint.distance_to(target_center)
	var movement_axis := (target_center - _movement_start_viewport).normalized()
	var projected_error_px := (endpoint - target_center).dot(movement_axis)
	var amplitude_px := _movement_start_viewport.distance_to(target_center)
	var amplitude_m := _pixels_to_metres_x(amplitude_px)
	var width_m := _pixels_to_metres_x(_effective_target_width_px())
	var view_geometry := _view_geometry()
	var viewing_distance := float(view_geometry["distance_m"])
	var metrics := {
		"selection_index": _completed_selections,
		"target_index": _active_target_index,
		"movement_time_ms": movement_time_ms,
		"misses_before_success": _target_misses,
		"target_entries": _target_entries,
		"target_exits": _target_exits,
		"pointer_path_px": _pointer_path_px,
		"pointer_path_m": _pixels_to_metres_x(_pointer_path_px),
		"selection_position_px": endpoint,
		"movement_start_position_px": _movement_start_viewport,
		"movement_axis_unit": movement_axis,
		"target_center_px": target_center,
		"endpoint_error_px": endpoint_error_px,
		"projected_endpoint_error_px": projected_error_px,
		"endpoint_error_m": _pixels_to_metres_x(endpoint_error_px),
		"amplitude_px": amplitude_px,
		"target_width_px": _effective_target_width_px(),
		"amplitude_m": amplitude_m,
		"target_width_m": width_m,
		"viewing_distance_m": viewing_distance,
		"panel_view_angle_deg": view_geometry["angle_deg"],
		"angular_amplitude_deg": _angular_size_deg(amplitude_m, viewing_distance),
		"angular_width_deg": _angular_size_deg(width_m, viewing_distance),
		"nominal_id_bits": _index_of_difficulty(amplitude_px, _effective_target_width_px()),
	}
	_runtime.record_event(&"pointing_selection_succeeded", metrics)
	_movement_times_ms.append(movement_time_ms)
	_endpoint_errors_px.append(endpoint_error_px)
	_total_pointer_path_px += _pointer_path_px
	_completed_selections += 1
	recorded_completed_selections = _completed_selections
	if _completed_selections >= measured_selection_count:
		_complete_task()
	else:
		_begin_measured_target(_next_target(_active_target_index), task_position)


func _begin_measured_target(target_index: int, pointer_start: Vector2) -> void:
	_active_target_index = target_index
	recorded_active_target_index = target_index
	recorded_phase = 2
	_target_misses = 0
	_target_entries = 0
	_target_exits = 0
	_pointer_path_px = 0.0
	_last_pointer_position = pointer_start
	_movement_start_viewport = _to_viewport_position(pointer_start)
	_has_pointer_position = true
	_target_presented_us = Time.get_ticks_usec()
	_activate_target(target_index)
	instruction_label.text = "Select the highlighted target"
	_update_progress()
	var target_center := _target_center_viewport(_targets[target_index])
	var amplitude_px := _movement_start_viewport.distance_to(target_center)
	var view_geometry := _view_geometry()
	_runtime.record_event(&"pointing_target_presented", {
		"selection_index": _completed_selections,
		"target_index": target_index,
		"target_center_px": target_center,
		"movement_start_position_px": _movement_start_viewport,
		"amplitude_px": amplitude_px,
		"target_width_px": _effective_target_width_px(),
		"viewing_distance_m": view_geometry["distance_m"],
		"panel_view_angle_deg": view_geometry["angle_deg"],
		"nominal_id_bits": _index_of_difficulty(amplitude_px, _effective_target_width_px()),
	})


func _complete_task() -> void:
	_active = false
	recorded_phase = 3
	_set_targets_enabled(false)
	instruction_label.text = "Pointing task complete"
	_runtime.complete_task(true, {
		"layout": "radial_9",
		"measured_selections": _completed_selections,
		"total_misses": _total_misses,
		"error_rate": float(_total_misses) / float(maxi(1, _completed_selections + _total_misses)),
		"mean_movement_time_ms": _mean(_movement_times_ms),
		"mean_endpoint_error_px": _mean(_endpoint_errors_px),
		"mean_endpoint_error_m": _pixels_to_metres_x(_mean(_endpoint_errors_px)),
		"total_pointer_path_px": _total_pointer_path_px,
		"total_pointer_path_m": _pixels_to_metres_x(_total_pointer_path_px),
	})


func _on_target_entered(target_index: int) -> void:
	if not _active or not _anchor_acquired or target_index != _active_target_index:
		return
	_target_entries += 1
	_runtime.record_event(&"pointing_target_entered", {
		"selection_index": _completed_selections,
		"target_index": target_index,
	})


func _on_target_exited(target_index: int) -> void:
	if not _active or not _anchor_acquired or target_index != _active_target_index:
		return
	_target_exits += 1
	_runtime.record_event(&"pointing_target_exited", {
		"selection_index": _completed_selections,
		"target_index": target_index,
	})


func _activate_target(index: int) -> void:
	for target_index: int in _targets.size():
		var enabled := target_index == index
		_targets[target_index].disabled = not enabled
		_targets[target_index].mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE
		_targets[target_index].modulate = Color.WHITE if enabled else Color(0.25, 0.28, 0.33, 0.55)


func _set_targets_enabled(enabled: bool) -> void:
	for target: Button in _targets:
		target.disabled = not enabled
		target.mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE


func _apply_recorded_visual_state() -> void:
	if _targets.is_empty():
		return
	if recorded_phase == 1:
		instruction_label.text = "Select the highlighted anchor"
		_activate_target(recorded_active_target_index)
	elif recorded_phase == 2:
		instruction_label.text = "Select the highlighted target"
		_activate_target(recorded_active_target_index)
	elif recorded_phase == 3:
		instruction_label.text = "Pointing task complete"
		_set_targets_enabled(false)
	else:
		instruction_label.text = "Waiting for the trial to start"
		_set_targets_enabled(false)
	_update_progress()


func _update_progress() -> void:
	progress_label.text = "%d / %d" % [recorded_completed_selections, measured_selection_count]


func _next_target(index: int) -> int:
	return (index + TARGET_STEP) % TARGET_COUNT


func _accumulate_pointer_position(position_in_task_area: Vector2) -> void:
	if _has_pointer_position:
		_pointer_path_px += position_in_task_area.distance_to(_last_pointer_position)
	_last_pointer_position = position_in_task_area
	_has_pointer_position = true


func _mouse_event_position(event: InputEvent) -> Variant:
	if event is InputEventMouseMotion:
		return (event as InputEventMouseMotion).position
	if event is InputEventMouseButton:
		return (event as InputEventMouseButton).position
	return null


func _target_center_viewport(target: Control) -> Vector2:
	return target.global_position + target.size * 0.5


func _to_viewport_position(task_position: Vector2) -> Vector2:
	return task_area.global_position + task_position


func _effective_target_width_px() -> float:
	return _targets[0].size.x if not _targets.is_empty() else target_width_px


func _pixels_to_metres_x(value_px: float) -> float:
	return value_px * panel_size_m.x / size.x if size.x > 0.0 else 0.0


func _angular_size_deg(size_m: float, distance_m: float) -> float:
	return rad_to_deg(2.0 * atan2(size_m * 0.5, maxf(distance_m, 0.001)))


func _view_geometry() -> Dictionary:
	if not is_instance_valid(_head) or not is_instance_valid(_panel_3d):
		return {"distance_m": NOMINAL_VIEWING_DISTANCE_M, "angle_deg": 0.0}
	var to_head := _head.global_position - _panel_3d.global_position
	var distance := to_head.length()
	if distance <= 0.001:
		return {"distance_m": NOMINAL_VIEWING_DISTANCE_M, "angle_deg": 0.0}
	var panel_normal := _panel_3d.global_basis.z.normalized()
	var cosine := clampf(absf(to_head.normalized().dot(panel_normal)), 0.0, 1.0)
	return {
		"distance_m": distance,
		"angle_deg": rad_to_deg(acos(cosine)),
	}


func _index_of_difficulty(amplitude: float, width: float) -> float:
	return log(amplitude / maxf(width, 0.001) + 1.0) / log(2.0)


func _configuration_payload() -> Dictionary:
	return {
		"layout": "radial_9",
		"target_count": TARGET_COUNT,
		"target_step": TARGET_STEP,
		"measured_selection_count": measured_selection_count,
		"ring_diameter_px": ring_diameter_px,
		"target_width_px": _effective_target_width_px(),
		"panel_size_m": panel_size_m,
		"nominal_viewing_distance_m": NOMINAL_VIEWING_DISTANCE_M,
	}


func _mean(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for value: float in values:
		total += value
	return total / float(values.size())
