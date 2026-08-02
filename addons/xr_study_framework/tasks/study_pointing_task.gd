class_name StudyPointingTask
extends Control

## Reciprocal target-acquisition task. The first target is an unmeasured anchor;
## every following selection has a known amplitude and target width.
@export_group("Task geometry")
@export_range(1, 100, 1) var measured_selection_count := 12
@export_range(32.0, 300.0, 1.0) var target_width_px := 96.0
@export_range(80.0, 800.0, 1.0) var amplitude_px := 520.0
@export var panel_size_m := Vector2(1.15, 0.72)

@onready var instruction_label: Label = $Panel/Margin/VBox/Instruction
@onready var progress_label: Label = $Panel/Margin/VBox/Progress
@onready var task_area: Control = $Panel/Margin/VBox/TaskArea
@onready var left_target: Button = $Panel/Margin/VBox/TaskArea/LeftTarget
@onready var right_target: Button = $Panel/Margin/VBox/TaskArea/RightTarget

var _runtime: StudyRuntime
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

## Sampled by StudyTrackable so replay restores the task's visible state.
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
		_set_targets_enabled(false)
		return

	if not _runtime.trial_started.is_connected(_on_trial_started):
		_runtime.trial_started.connect(_on_trial_started)
	if not _runtime.trial_stopped.is_connected(_on_trial_stopped):
		_runtime.trial_stopped.connect(_on_trial_stopped)

	left_target.gui_input.connect(_on_target_gui_input.bind(0))
	right_target.gui_input.connect(_on_target_gui_input.bind(1))
	left_target.mouse_entered.connect(_on_target_entered.bind(0))
	right_target.mouse_entered.connect(_on_target_entered.bind(1))
	left_target.mouse_exited.connect(_on_target_exited.bind(0))
	right_target.mouse_exited.connect(_on_target_exited.bind(1))
	task_area.gui_input.connect(_on_background_gui_input)

	_active_target_index = 0
	_layout_targets.call_deferred()
	_apply_recorded_visual_state()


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
	instruction_label.text = "Select the highlighted anchor target"
	_update_progress()
	_runtime.record_event(&"pointing_task_configured", _configuration_payload())
	_runtime.record_event(&"pointing_anchor_presented", {
		"target_index": 0,
		"target_center_px": _target_center_viewport(left_target),
	})


func _on_trial_stopped(_session_dir: String) -> void:
	var was_active := _active
	_active = false
	if was_active:
		recorded_phase = 0
	_set_targets_enabled(false)


func _layout_targets() -> void:
	var width := minf(target_width_px, maxf(16.0, task_area.size.y - 16.0))
	var usable_amplitude := minf(amplitude_px, maxf(width, task_area.size.x - width - 16.0))
	var center := task_area.size * 0.5
	var target_size := Vector2(width, width)

	left_target.size = target_size
	right_target.size = target_size
	left_target.position = center + Vector2(-0.5 * usable_amplitude, 0.0) - target_size * 0.5
	right_target.position = center + Vector2(0.5 * usable_amplitude, 0.0) - target_size * 0.5


func _on_target_gui_input(event: InputEvent, target_index: int) -> void:
	if not _active or target_index != _active_target_index:
		return

	var target := _target_for_index(target_index)
	var event_position := _mouse_event_position(event)
	if event_position == null:
		return
	var local_event_position: Vector2 = event_position
	var task_position := target.position + local_event_position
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
	var task_position: Vector2 = event_position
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
	var target := _target_for_index(_active_target_index)
	var endpoint_viewport := _to_viewport_position(task_position)
	var target_center := _target_center_viewport(target)

	if not _anchor_acquired:
		_anchor_acquired = true
		_runtime.record_event(&"pointing_anchor_selected", {
			"target_index": _active_target_index,
			"selection_position_px": endpoint_viewport,
		})
		_begin_measured_target(1, task_position)
		return

	var movement_time_ms := float(Time.get_ticks_usec() - _target_presented_us) / 1000.0
	var endpoint_error_px := endpoint_viewport.distance_to(target_center)
	var movement_axis := (target_center - _movement_start_viewport).normalized()
	var projected_endpoint_error_px := (endpoint_viewport - target_center).dot(movement_axis)
	var amplitude_m := _pixels_to_metres_x(_effective_amplitude_px())
	var width_m := _pixels_to_metres_x(_effective_target_width_px())
	var metrics := {
		"selection_index": _completed_selections,
		"target_index": _active_target_index,
		"movement_time_ms": movement_time_ms,
		"misses_before_success": _target_misses,
		"target_entries": _target_entries,
		"target_exits": _target_exits,
		"pointer_path_px": _pointer_path_px,
		"pointer_path_m": _pixels_to_metres_x(_pointer_path_px),
		"selection_position_px": endpoint_viewport,
		"movement_start_position_px": _movement_start_viewport,
		"movement_axis_unit": movement_axis,
		"target_center_px": target_center,
		"endpoint_error_px": endpoint_error_px,
		"projected_endpoint_error_px": projected_endpoint_error_px,
		"endpoint_error_m": _pixels_to_metres_x(endpoint_error_px),
		"amplitude_px": _effective_amplitude_px(),
		"target_width_px": _effective_target_width_px(),
		"amplitude_m": amplitude_m,
		"target_width_m": width_m,
		"nominal_id_bits": _nominal_index_of_difficulty(),
	}

	_runtime.record_event(&"pointing_selection_succeeded", metrics)
	_movement_times_ms.append(movement_time_ms)
	_endpoint_errors_px.append(endpoint_error_px)
	_total_pointer_path_px += _pointer_path_px
	_completed_selections += 1
	recorded_completed_selections = _completed_selections

	if _completed_selections >= measured_selection_count:
		_complete_task()
		return

	_begin_measured_target(1 - _active_target_index, task_position)


func _begin_measured_target(target_index: int, pointer_start: Vector2) -> void:
	_active_target_index = target_index
	recorded_active_target_index = target_index
	recorded_completed_selections = _completed_selections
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
	_runtime.record_event(&"pointing_target_presented", {
		"selection_index": _completed_selections,
		"target_index": target_index,
		"target_center_px": _target_center_viewport(_target_for_index(target_index)),
		"movement_start_position_px": _movement_start_viewport,
		"amplitude_px": _effective_amplitude_px(),
		"target_width_px": _effective_target_width_px(),
		"nominal_id_bits": _nominal_index_of_difficulty(),
	})


func _complete_task() -> void:
	_active = false
	recorded_phase = 3
	_set_targets_enabled(false)
	instruction_label.text = "Pointing task complete"
	update_minimum_size()
	_runtime.complete_task(true, {
		"measured_selections": _completed_selections,
		"total_misses": _total_misses,
		"error_rate": float(_total_misses) / float(maxi(1, _completed_selections + _total_misses)),
		"mean_movement_time_ms": _mean(_movement_times_ms),
		"mean_endpoint_error_px": _mean(_endpoint_errors_px),
		"mean_endpoint_error_m": _pixels_to_metres_x(_mean(_endpoint_errors_px)),
		"total_pointer_path_px": _total_pointer_path_px,
		"total_pointer_path_m": _pixels_to_metres_x(_total_pointer_path_px),
		"amplitude_px": _effective_amplitude_px(),
		"target_width_px": _effective_target_width_px(),
		"nominal_id_bits": _nominal_index_of_difficulty(),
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


func _activate_target(index: int) -> void:
	left_target.disabled = index != 0
	right_target.disabled = index != 1
	left_target.mouse_filter = Control.MOUSE_FILTER_STOP if index == 0 else Control.MOUSE_FILTER_IGNORE
	right_target.mouse_filter = Control.MOUSE_FILTER_STOP if index == 1 else Control.MOUSE_FILTER_IGNORE
	left_target.modulate = Color.WHITE if index == 0 else Color(0.28, 0.31, 0.36, 1.0)
	right_target.modulate = Color.WHITE if index == 1 else Color(0.28, 0.31, 0.36, 1.0)


func _set_targets_enabled(enabled: bool) -> void:
	left_target.disabled = not enabled
	right_target.disabled = not enabled
	left_target.mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE
	right_target.mouse_filter = Control.MOUSE_FILTER_STOP if enabled else Control.MOUSE_FILTER_IGNORE


func _target_for_index(index: int) -> Button:
	return left_target if index == 0 else right_target


func _target_center_viewport(target: Control) -> Vector2:
	return target.global_position + target.size * 0.5


func _to_viewport_position(task_position: Vector2) -> Vector2:
	return task_area.global_position + task_position


func _effective_target_width_px() -> float:
	return left_target.size.x


func _effective_amplitude_px() -> float:
	return left_target.position.distance_to(right_target.position)


func _pixels_to_metres_x(value_px: float) -> float:
	if size.x <= 0.0:
		return 0.0
	return value_px * panel_size_m.x / size.x


func _nominal_index_of_difficulty() -> float:
	var width := maxf(_effective_target_width_px(), 0.001)
	return log(_effective_amplitude_px() / width + 1.0) / log(2.0)


func _configuration_payload() -> Dictionary:
	return {
		"measured_selection_count": measured_selection_count,
		"amplitude_px": _effective_amplitude_px(),
		"target_width_px": _effective_target_width_px(),
		"amplitude_m": _pixels_to_metres_x(_effective_amplitude_px()),
		"target_width_m": _pixels_to_metres_x(_effective_target_width_px()),
		"panel_size_m": panel_size_m,
		"viewport_size_px": size,
		"nominal_id_bits": _nominal_index_of_difficulty(),
		"first_target_is_unmeasured_anchor": true,
	}


func _update_progress() -> void:
	progress_label.text = "%d / %d measured selections" % [
		_completed_selections,
		measured_selection_count,
	]


func _apply_recorded_visual_state() -> void:
	match recorded_phase:
		1:
			_activate_target(recorded_active_target_index)
			instruction_label.text = "Select the highlighted anchor target"
			progress_label.text = "0 / %d measured selections" % measured_selection_count
		2:
			_activate_target(recorded_active_target_index)
			instruction_label.text = "Select the highlighted target"
			progress_label.text = "%d / %d measured selections" % [
				recorded_completed_selections,
				measured_selection_count,
			]
		3:
			_set_targets_enabled(false)
			instruction_label.text = "Pointing task complete"
			progress_label.text = "%d / %d measured selections" % [
				recorded_completed_selections,
				measured_selection_count,
			]
		_:
			_set_targets_enabled(false)
			instruction_label.text = "Waiting for the trial to start"
			progress_label.text = ""


func _mean(values: Array[float]) -> float:
	if values.is_empty():
		return 0.0
	var total := 0.0
	for value: float in values:
		total += value
	return total / float(values.size())
