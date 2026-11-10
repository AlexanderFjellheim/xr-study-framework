class_name StudyReviewAnalysisPanel
extends VBoxContainer
signal seek_requested(seconds: float)
signal attempt_requested(path: String)
var charts: Array[Dictionary] = []
var reports: Array = []
var session_path := ""
var replay_only := false
@onready var selector: OptionButton = %ChartSelector
@onready var summary: Label = %Summary
@onready var plot: Control = %Plot
@onready var compare: CheckButton = %Compare
@onready var include_excluded: CheckButton = %IncludeExcluded
@onready var export_dialog: FileDialog = %ExportDialog
@onready var comparison_section: VBoxContainer = %ComparisonSection
@onready var comparison_detail: Label = %ComparisonDetail
@onready var comparison_rows: Tree = %ComparisonRows
@onready var note: Label = %Note

func _on_chart_selected(_index: int) -> void:
	update_view()

func _on_comparison_toggled(_enabled: bool) -> void:
	update_view()

func _on_point_selected(point: Dictionary) -> void:
	if point.has("path"):
		attempt_requested.emit(point.path)
	else:
		seek_requested.emit(point.seconds)

func _on_export_pressed() -> void:
	export_dialog.popup_centered_ratio(0.7)

func show_attempt(task: String, recorded: Array, path: String) -> void:
	replay_only = task == "ball_target"
	compare.disabled = replay_only
	if replay_only:
		compare.button_pressed = false
	session_path = ProjectSettings.globalize_path(path)
	charts = StudyReviewMetrics.build(task, recorded)
	selector.clear()
	for chart: Dictionary in charts:
		selector.add_item(chart.title)
	update_view()

func update_view() -> void:
	if not is_instance_valid(plot):
		return
	if replay_only:
		selector.disabled = true
		include_excluded.visible = false
		comparison_section.visible = false
		plot.chart = {}
		plot.queue_redraw()
		summary.text = "Arcade: replay and event inspection only."
		note.text = "No task-specific plots or comparison metrics are configured for this mini-game."
		return
	include_excluded.visible = compare.button_pressed
	selector.disabled = compare.button_pressed
	var selected: Dictionary = {}
	for row: Dictionary in reports:
		if row.path == session_path:
			selected = row
	var quality := "Quality report loading or unavailable."
	if not selected.is_empty():
		quality = "Eligible under exporter checks" if selected.eligible else "Excluded from primary analysis"
		quality += " • " + ("practice" if selected.practice else "measured")
		if not String(selected.flags).is_empty():
			quality += "\n" + String(selected.flags).replace(";", " • ")
	comparison_section.visible = compare.button_pressed
	comparison_rows.visible = compare.button_pressed
	comparison_detail.visible = compare.button_pressed
	if compare.button_pressed:
		_show_comparison(selected)
	else:
		plot.chart = charts[selector.selected] if selector.selected >= 0 and selector.selected < charts.size() else {}
		summary.tooltip_text = ""
		summary.text = quality
		if not plot.chart.is_empty():
			summary.text += "\n" + StudyReviewMetrics.describe(plot.chart.points)
		note.text = "Click a dot to seek replay; hover for the original event. Amber timing points fall outside 1.5×IQR fences (n≥8, nonzero IQR): inspect, do not automatically exclude. Endpoint scatter includes successes only; placement time is cumulative."
	plot.queue_redraw()

func _show_comparison(selected: Dictionary) -> void:
	var chart := StudyReviewMetrics.series("Matched attempts — click a dot to inspect", "", "")
	comparison_rows.clear()
	comparison_rows.set_column_title(0, "Attempt")
	comparison_rows.set_column_title(1, "Analysis status")
	comparison_rows.set_column_title(2, "Ease (SEQ) / outcome")
	for column: int in 3:
		comparison_rows.set_column_clip_content(column, true)
		comparison_rows.set_column_custom_minimum_width(column, 100)
	var root_item := comparison_rows.create_item()
	var matched := 0
	var missing := 0
	var excluded_with_metrics := 0
	if not selected.is_empty():
		chart.x_label = selected.x_label
		chart.y_label = selected.y_label
		for row: Dictionary in reports:
			if row.group != selected.group:
				continue
			matched += 1
			var has_metrics := StudyReviewMetrics.number(row.x) and StudyReviewMetrics.number(row.y)
			if not has_metrics:
				missing += 1
			elif not row.eligible:
				excluded_with_metrics += 1
			var plotted: bool = has_metrics and (row.eligible or include_excluded.button_pressed)
			var stamp := String(row.path).get_file().split("_")
			var time := "%s:%s:%s" % [stamp[1].substr(0, 2), stamp[1].substr(2, 2), stamp[1].substr(4, 2)] if stamp.size() > 1 else String(row.path).get_file()
			var condition_name: String = {"controller_only_v1": "Controllers", "hand_tracking_only_v1": "Hands", "hand_tracking_finger_joystick_v1": "Joystick"}.get(row.condition, row.condition)
			var identity := "%s · %s" % [condition_name, time]
			var eligibility := "Eligible" if row.eligible else "Excluded: " + ("practice; " if row.practice else "") + String(row.flags).replace(";", "; ")
			var status := "Plotted" if plotted else ("Hidden by filter" if has_metrics else "No dot: missing completion metrics")
			var item := comparison_rows.create_item(root_item)
			item.set_text(0, ("Selected · " if row.path == session_path else "") + identity)
			var short_reason := "eligible"
			if not row.eligible:
				short_reason = "practice" if row.practice else String(row.flags).get_slice(";", 0).replace("trial_invalidated_", "").replace("_", " ")
			item.set_text(1, ("Plotted" if plotted else "Hidden" if has_metrics else "Missing metrics") + " · " + short_reason)
			item.set_text(2, String(row.ease_label) + " · " + String(row.outcome))
			item.set_metadata(0, row.path)
			item.set_metadata(1, identity + " · " + status + "\n" + eligibility.replace("_", " "))
			if row.path == session_path:
				item.select(0)
			for column: int in 3:
				item.set_tooltip_text(column, StudyReviewMetrics.wrap_tooltip(identity + "\n" + status + "\n" + eligibility + "\nEase (SEQ): " + String(row.ease_label) + " · " + String(row.outcome) + "\nDouble-click to open.\n" + row.path))
			if plotted:
				chart.points.append({"x": row.x, "y": row.y, "path": row.path, "flag": not row.eligible, "color": {"controller_only_v1": "62c9e9", "hand_tracking_only_v1": "b1a0ff", "hand_tracking_finger_joystick_v1": "71dbb3"}.get(row.condition, "ffffff"), "label": identity + "\n" + eligibility})
	_on_comparison_selected()
	include_excluded.disabled = excluded_with_metrics == 0
	include_excluded.tooltip_text = "No excluded attempts in this group have both metrics to plot." if excluded_with_metrics == 0 else "Add excluded attempts with both metrics. All matched attempts remain listed below."
	include_excluded.tooltip_text = StudyReviewMetrics.wrap_tooltip(include_excluded.tooltip_text)
	plot.chart = chart
	var scope := "No matching report available."
	if not selected.is_empty():
		scope = "%s · %s · %s" % [selected.participant, {"grab_place": "Placement", "pointing": "Pointing", "slider": "Slider"}.get(selected.task, selected.task), selected.group_details.get("source", "")]
	summary.tooltip_text = StudyReviewMetrics.wrap_tooltip("Matched recorded fields:\n" + JSON.stringify(selected.get("group_details", {}), "  "))
	summary.text = "%s\n%d matched · %d plotted · %d missing completion metrics" % [scope, matched, chart.points.size(), missing]
	if chart.points.size() == 1:
		summary.text += "\nOnly one attempt plotted; no visible between-attempt comparison."
	note.text = "Cyan: controllers · Purple: hands · Green: joystick · Amber: excluded.\nMatches participant, task configuration and recorded build/protocol fields across conditions. Missing completion metrics cannot be plotted. Hover a row for full reasons; double-click to inspect. Repeats are not independent participants."

func _on_comparison_selected() -> void:
	var item := comparison_rows.get_selected()
	comparison_detail.text = String(item.get_metadata(1)) if item else "Select a row to see its analysis eligibility and reasons."

func _on_comparison_activated() -> void:
	var item := comparison_rows.get_selected()
	if item:
		attempt_requested.emit(item.get_metadata(0))

func export_csv(path: String) -> void:
	# Never let a convenience export overwrite raw evidence.
	for row: Dictionary in reports:
		if path.simplify_path().begins_with(String(row.path).simplify_path() + "/"):
			note.text = "Choose a file outside the recording folders."
			return
	if path.get_extension().to_lower() != "csv" or "/study_data/" in path or "/study_inspection_import/" in path:
		note.text = "Choose a .csv file outside the recording libraries."
		return
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file:
		note.text = "Could not write CSV."
		return
	file.store_csv_line(PackedStringArray(["x", "y", "x_unit", "y_unit", "event_seconds", "flagged", "source_attempt", "evidence"]))
	for p: Dictionary in plot.chart.get("points", []):
		file.store_csv_line(PackedStringArray([str(p.x), str(p.y), plot.chart.x_label, plot.chart.y_label, str(p.get("seconds", "")), str(p.get("flag", false)), p.get("path", session_path), p.label]))
	note.text = "Exported " + path

func set_playback_time(seconds: float) -> void:
	plot.cursor_seconds = seconds
	plot.queue_redraw()

func set_reports(rows: Array) -> void:
	reports = rows
	update_view()

func show_report_error() -> void:
	note.text = "Comparison report unavailable. Check Python 3 and the analysis script; attempt plots remain available."
