class_name StudySliderTask
extends Control

@export_group("Task values")
@export_range(0.0, 100.0, 0.1) var start_value := 20.0
@export_range(0.0, 100.0, 0.1) var target_value := 73.0
@export_range(0.1, 20.0, 0.1) var tolerance := 2.0
@export_range(0.001, 5.0, 0.001) var reversal_epsilon := 0.1

@onready var instruction_label: Label = $Panel/Margin/VBox/Instruction
@onready var target_label: Label = $Panel/Margin/VBox/Target
@onready var value_label: Label = $Panel/Margin/VBox/Value
@onready var slider: HSlider = $Panel/Margin/VBox/Slider
@onready var status_label: Label = $Panel/Margin/VBox/Status

var _runtime: StudyRuntime
var _active := false
var _ignore_value_changed := false
var _task_start_us := 0
var _first_tolerance_entry_us := -1
var _inside_tolerance := false
var _time_inside_tolerance_s := 0.0
var _drag_count := 0
var _failed_releases := 0
var _direction_reversals := 0
var _previous_direction := 0
var _last_value := 0.0
var _total_adjustment_distance := 0.0
var _maximum_overshoot := 0.0


func _ready() -> void:
	_runtime = StudyRuntime.find(self)
	if not _runtime:
		push_error("StudySliderTask could not find StudyRuntime.")
		slider.editable = false
		return

	_runtime.trial_started.connect(_on_trial_started)
	_runtime.trial_stopped.connect(_on_trial_stopped)
	slider.value_changed.connect(_on_value_changed)
	slider.drag_started.connect(_on_drag_started)
	slider.drag_ended.connect(_on_drag_ended)

	_set_slider_value(start_value)
	slider.editable = false
	_refresh_labels()
	status_label.text = "Waiting for the trial to start"


func _process(delta: float) -> void:
	if _active and _inside_tolerance:
		_time_inside_tolerance_s += delta


func _on_trial_started(_session_dir: String) -> void:
	_active = true
	_task_start_us = Time.get_ticks_usec()
	_first_tolerance_entry_us = -1
	_inside_tolerance = false
	_time_inside_tolerance_s = 0.0
	_drag_count = 0
	_failed_releases = 0
	_direction_reversals = 0
	_previous_direction = 0
	_total_adjustment_distance = 0.0
	_maximum_overshoot = 0.0
	_set_slider_value(start_value)
	_last_value = slider.value
	slider.editable = true
	status_label.text = "Adjust, then release inside the tolerance"
	_refresh_labels()
	_runtime.record_event(&"slider_task_configured", {
		"slider_id": "precision_slider_01",
		"start_value": start_value,
		"target_value": target_value,
		"tolerance": tolerance,
		"minimum": slider.min_value,
		"maximum": slider.max_value,
		"step": slider.step,
	})


func _on_trial_stopped(_session_dir: String) -> void:
	_active = false
	slider.editable = false


func _on_drag_started() -> void:
	if not _active:
		return
	_drag_count += 1
	_runtime.record_event(&"slider_drag_started", {
		"slider_id": "precision_slider_01",
		"attempt": _drag_count,
		"value": slider.value,
	})


func _on_drag_ended(value_changed: bool) -> void:
	if not _active:
		return
	if get_viewport().get_meta(&"study_pointer_cancelled", false):
		_runtime.record_event(&"slider_drag_cancelled", {"reason": "pointer_focus_lost", "value": slider.value})
		status_label.text = "Adjust, then release inside the tolerance"
		return

	var endpoint_error := absf(slider.value - target_value)
	var release_payload := {
		"slider_id": "precision_slider_01",
		"attempt": _drag_count,
		"value_changed": value_changed,
		"value": slider.value,
		"endpoint_error": endpoint_error,
		"inside_tolerance": endpoint_error <= tolerance,
	}
	_runtime.record_event(&"slider_released", release_payload)

	if endpoint_error <= tolerance:
		_complete_task(endpoint_error)
	else:
		_failed_releases += 1
		status_label.text = "Outside tolerance — adjust and release again"


func _on_value_changed(value: float) -> void:
	_refresh_labels()
	if _ignore_value_changed or not _active:
		return

	var delta := value - _last_value
	_total_adjustment_distance += absf(delta)
	if absf(delta) >= reversal_epsilon:
		var direction := 1 if delta > 0.0 else -1
		if _previous_direction != 0 and direction != _previous_direction:
			_direction_reversals += 1
		_previous_direction = direction

	var target_direction := signf(target_value - start_value)
	var overshoot := maxf(0.0, value - target_value) if target_direction >= 0.0 else maxf(0.0, target_value - value)
	_maximum_overshoot = maxf(_maximum_overshoot, overshoot)

	var now_inside := absf(value - target_value) <= tolerance
	if now_inside and not _inside_tolerance:
		_inside_tolerance = true
		if _first_tolerance_entry_us < 0:
			_first_tolerance_entry_us = Time.get_ticks_usec()
		_runtime.record_event(&"slider_tolerance_entered", {
			"slider_id": "precision_slider_01",
			"value": value,
			"endpoint_error": absf(value - target_value),
		})
	elif not now_inside and _inside_tolerance:
		_inside_tolerance = false
		_runtime.record_event(&"slider_tolerance_exited", {
			"slider_id": "precision_slider_01",
			"value": value,
			"endpoint_error": absf(value - target_value),
		})

	_runtime.record_event(&"slider_value_changed", {
		"slider_id": "precision_slider_01",
		"previous": _last_value,
		"value": value,
	})
	_last_value = value


func _complete_task(endpoint_error: float) -> void:
	_active = false
	slider.editable = false
	status_label.text = "Slider task complete"
	var completion_us := Time.get_ticks_usec()
	var time_to_first_tolerance_ms := -1.0
	if _first_tolerance_entry_us >= 0:
		time_to_first_tolerance_ms = float(_first_tolerance_entry_us - _task_start_us) / 1000.0

	_runtime.record_event(&"slider_adjustment_succeeded", {
		"slider_id": "precision_slider_01",
		"value": slider.value,
		"endpoint_error": endpoint_error,
	})
	_runtime.complete_task(true, {
		"slider_id": "precision_slider_01",
		"completion_time_ms": float(completion_us - _task_start_us) / 1000.0,
		"final_value": slider.value,
		"target_value": target_value,
		"endpoint_error": endpoint_error,
		"time_to_first_tolerance_ms": time_to_first_tolerance_ms,
		"time_inside_tolerance_s": _time_inside_tolerance_s,
		"maximum_overshoot": _maximum_overshoot,
		"direction_reversals": _direction_reversals,
		"drag_attempts": _drag_count,
		"reacquisitions": maxi(0, _drag_count - 1),
		"failed_releases": _failed_releases,
		"total_adjustment_distance": _total_adjustment_distance,
	})


func _set_slider_value(value: float) -> void:
	_ignore_value_changed = true
	slider.value = value
	_ignore_value_changed = false


func _refresh_labels() -> void:
	target_label.text = "Target: %.1f ± %.1f" % [target_value, tolerance]
	value_label.text = "Current: %.1f" % slider.value
