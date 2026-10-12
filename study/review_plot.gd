extends Control
signal point_selected(point: Dictionary)
var chart: Dictionary = {}
var screen_points: Array[Vector2] = []
var cursor_seconds := -1.0
var bounds := Rect2()
var xmin := 0.0
var xmax := 1.0
var ymin := 0.0
var ymax := 1.0

func _ready() -> void:
	resized.connect(queue_redraw)

func position_for(x: float, y: float) -> Vector2:
	return bounds.position + Vector2((x - xmin) / (xmax - xmin) * bounds.size.x, (ymax - y) / (ymax - ymin) * bounds.size.y)

func _draw() -> void:
	var font := get_theme_default_font()
	draw_style_box(get_theme_stylebox("panel", "Panel"), Rect2(Vector2.ZERO, size))
	screen_points.clear()
	if chart.is_empty():
		return
	draw_string(font, Vector2(16, 25), chart.title, HORIZONTAL_ALIGNMENT_LEFT, size.x - 30, get_theme_font_size("title", "ReviewPlot"), Color.WHITE)
	var points: Array = chart.points
	if points.is_empty():
		draw_string(font, Vector2(20, 70), "No recorded values for this view", HORIZONTAL_ALIGNMENT_LEFT, -1, 16)
		return
	xmin = float(points[0].x); xmax = xmin
	ymin = float(points[0].y); ymax = ymin
	for p: Dictionary in points:
		xmin = minf(xmin, p.x); xmax = maxf(xmax, p.x)
		ymin = minf(ymin, p.y); ymax = maxf(ymax, p.y)
	if chart.get("x_label", "").contains("target width"):
		xmin = minf(-0.5, xmin); xmax = maxf(0.5, xmax)
		ymin = minf(-0.5, ymin); ymax = maxf(0.5, ymax)
	if StudyReviewMetrics.number(chart.get("target")):
		ymin = minf(ymin, chart.target - chart.tolerance)
		ymax = maxf(ymax, chart.target + chart.tolerance)
	var dx := maxf(1.0, absf(xmin) * 0.1) if is_equal_approx(xmin, xmax) else maxf(0.01, (xmax - xmin) * 0.06)
	var dy := maxf(1.0, absf(ymin) * 0.1) if is_equal_approx(ymin, ymax) else maxf(0.01, (ymax - ymin) * 0.1)
	xmin -= dx; xmax += dx; ymin -= dy; ymax += dy
	bounds = Rect2(80, 62, maxf(10, size.x - 110), maxf(10, size.y - 116))
	if chart.x_label.contains("target width"):
		var limit := maxf(maxf(absf(xmin), absf(xmax)), maxf(absf(ymin), absf(ymax)))
		xmin = -limit; xmax = limit; ymin = -limit; ymax = limit
		var side := minf(bounds.size.x, bounds.size.y)
		bounds.position.x += (bounds.size.x - side) * 0.5
		bounds.size = Vector2(side, side)
		draw_circle(position_for(0, 0), bounds.size.x / (xmax - xmin) * 0.5, get_theme_color("target", "ReviewPlot"), false, 1.5, true)
	for i: int in 5:
		var y := lerpf(ymin, ymax, i / 4.0)
		var x := lerpf(xmin, xmax, i / 4.0)
		var pixel := position_for(x, y)
		draw_line(Vector2(bounds.position.x, pixel.y), Vector2(bounds.end.x, pixel.y), get_theme_color("grid", "ReviewPlot"))
		draw_string(font, Vector2(bounds.position.x - 74, pixel.y + 5), "%.2f" % y, HORIZONTAL_ALIGNMENT_RIGHT, 65, get_theme_font_size("axis", "ReviewPlot"))
		draw_string(font, Vector2(pixel.x - 26, bounds.end.y + 20), "%.2f" % x, HORIZONTAL_ALIGNMENT_CENTER, 52, get_theme_font_size("axis", "ReviewPlot"))
	draw_string(font, Vector2(80, 48), chart.y_label, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, get_theme_color("caption", "ReviewPlot"))
	draw_string(font, Vector2(80, size.y - 8), chart.x_label, HORIZONTAL_ALIGNMENT_CENTER, bounds.size.x, 14, get_theme_color("caption", "ReviewPlot"))
	if StudyReviewMetrics.number(chart.get("target")):
		var top := position_for(xmin, chart.target + chart.tolerance)
		var bottom := position_for(xmax, chart.target - chart.tolerance)
		draw_rect(Rect2(top, bottom - top), Color(0.25, 0.9, 0.65, 0.12))
		draw_line(position_for(xmin, chart.target), position_for(xmax, chart.target), get_theme_color("target", "ReviewPlot"), 2)
	if chart.x_label == "Recorded time (s)" and cursor_seconds >= xmin and cursor_seconds <= xmax:
		draw_line(position_for(cursor_seconds, ymin), position_for(cursor_seconds, ymax), Color("ffffff"), 1)
	for i: int in points.size():
		var p: Dictionary = points[i]
		var pixel := position_for(p.x, p.y)
		screen_points.append(pixel)
		var ink := point_color(p)
		if chart.get("joined", false) and i > 0:
			if chart.y_label == "Objects placed":
				var corner := Vector2(pixel.x, screen_points[i - 1].y)
				draw_line(screen_points[i - 1], corner, ink, 2, true)
				draw_line(corner, pixel, ink, 2, true)
			else:
				draw_line(screen_points[i - 1], pixel, ink, 2, true)
		draw_circle(pixel, 5 if p.get("flag", false) else 3.5, ink)

func _gui_input(event: InputEvent) -> void:
	if not (event is InputEventMouseMotion or event is InputEventMouseButton):
		return
	var best := -1
	var distance := 14.0
	for i: int in screen_points.size():
		var candidate: float = event.position.distance_to(screen_points[i])
		if candidate < distance:
			distance = candidate
			best = i
	tooltip_text = "" if best < 0 else StudyReviewMetrics.wrap_tooltip(String(chart.points[best].label))
	if best >= 0 and event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		point_selected.emit(chart.points[best])

func point_color(point: Dictionary) -> Color:
	if cursor_seconds >= 0.0 and point.has("seconds") and float(point.seconds) > cursor_seconds:
		return get_theme_color("future", "ReviewPlot")
	return get_theme_color("flagged", "ReviewPlot") if point.get("flag", false) else Color(point.color) if point.has("color") else get_theme_color("accent", "ReviewPlot")
