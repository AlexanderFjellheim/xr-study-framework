class_name StudyReviewMetrics
extends RefCounted

# Derived views only: each point retains its source event time for replay/export.
static func number(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))

static func quantile(values: Array, fraction: float) -> float:
	var sorted := values.duplicate()
	sorted.sort()
	var index := (sorted.size() - 1) * fraction
	return lerpf(float(sorted[floori(index)]), float(sorted[ceili(index)]), index - floorf(index))

static func describe(points: Array) -> String:
	var values: Array = []
	for point: Dictionary in points:
		values.append(point.y)
	if values.is_empty():
		return "No recorded values"
	return "n=%d   median %.3f   Q1–Q3 %.3f–%.3f   range %.3f–%.3f" % [values.size(), quantile(values, 0.5), quantile(values, 0.25), quantile(values, 0.75), values.min(), values.max()]

static func flag_unusual(points: Array) -> void:
	# Exploratory Tukey fences, not an exclusion rule. Avoid tiny/degenerate groups.
	if points.size() < 8:
		return
	var values: Array = []
	for p: Dictionary in points:
		values.append(p.y)
	var q1 := quantile(values, 0.25)
	var q3 := quantile(values, 0.75)
	var spread := q3 - q1
	if spread <= 0.0:
		return
	for p: Dictionary in points:
		p.flag = p.y < q1 - 1.5 * spread or p.y > q3 + 1.5 * spread

static func series(title: String, x_label: String, y_label: String, joined := false) -> Dictionary:
	return {"title": title, "x_label": x_label, "y_label": y_label, "joined": joined, "points": []}

static func add(chart: Dictionary, x: Variant, y: Variant, event: Dictionary, label: String) -> void:
	if number(x) and number(y):
		chart.points.append({"x": float(x), "y": float(y), "seconds": float(event.get("t_us", 0)) / 1e6, "label": label, "flag": false})

static func build(task: String, recorded: Array) -> Array[Dictionary]:
	var charts: Array[Dictionary] = []
	if task == "pointing":
		charts = [series("Selection timing", "Selection (1-based)", "Movement time (ms)"), series("Endpoint scatter — successful selections", "Horizontal error / target width", "Vertical error / target width (+panel down)"), series("Difficulty and movement time", "Nominal difficulty (bits)", "Movement time (ms)")]
	elif task == "slider":
		charts = [series("Slider adjustment", "Recorded time (s)", "Slider value", true), series("Release error", "Recorded time (s)", "Absolute error (slider units)")]
	elif task == "grab_place":
		charts = [series("Placement progress", "Recorded time (s)", "Objects placed", true), series("Placement accuracy", "Object index (1-based)", "Position error (cm)")]
	for event: Dictionary in recorded:
		var p: Variant = event.get("payload", {})
		if not p is Dictionary:
			continue
		var kind := String(event.get("event_type", ""))
		var seconds := float(event.get("t_us", 0)) / 1e6
		var label := "%.3f s • %s\n%s" % [seconds, kind, JSON.stringify(p)]
		if task == "pointing" and kind == "pointing_selection_succeeded":
			add(charts[0], charts[0].points.size() + 1, p.get("movement_time_ms"), event, label)
			add(charts[2], p.get("nominal_id_bits"), p.get("movement_time_ms"), event, label)
			var endpoint: Variant = p.get("selection_position_px")
			var center: Variant = p.get("target_center_px")
			var width: Variant = p.get("target_width_px")
			if endpoint is Array and center is Array and endpoint.size() == 2 and center.size() == 2 and number(width) and width > 0 and number(endpoint[0]) and number(endpoint[1]) and number(center[0]) and number(center[1]):
				add(charts[1], float(endpoint[0] - center[0]) / float(width), float(endpoint[1] - center[1]) / float(width), event, label)
		elif task == "slider":
			if kind == "slider_value_changed":
				add(charts[0], seconds, p.get("value"), event, label)
			elif kind == "slider_task_configured":
				add(charts[0], seconds, p.get("start_value"), event, label)
				charts[0]["target"] = p.get("target_value")
				charts[0]["tolerance"] = p.get("tolerance", 0)
			elif kind == "slider_released":
				add(charts[1], seconds, p.get("endpoint_error"), event, label)
		elif task == "grab_place" and kind == "task_started":
			add(charts[0], seconds, 0, event, label)
		elif task == "grab_place" and kind == "placement_item_succeeded":
			add(charts[0], seconds, int(charts[0].points[-1].y) + 1 if not charts[0].points.is_empty() else 1, event, label)
			if number(p.get("course_index")) and number(p.get("position_error_m")):
				add(charts[1], p.course_index + 1, p.position_error_m * 100, event, label)
	if task == "pointing":
		flag_unusual(charts[0].points)
	return charts

# Bound evidence tooltips without dropping fields, including long paths/JSON tokens.
static func wrap_tooltip(value: String, width: int = 72) -> String:
	var lines := PackedStringArray()
	for original: String in value.split("\n"):
		var line := original
		while line.length() > width:
			var cut := line.rfind(" ", width)
			if cut < width / 2:
				cut = width
			lines.append(line.substr(0, cut))
			line = line.substr(cut).strip_edges()
		lines.append(line)
	return "\n".join(lines)
