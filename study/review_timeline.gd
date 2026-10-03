extends HSlider

var recorded_events: Array[Dictionary] = []:
	set(value):
		recorded_events = value
		queue_redraw()

func _draw() -> void:
	if max_value <= 0:
		return
	for event: Dictionary in recorded_events:
		var type := String(event.get("event_type", ""))
		if not StudyReplay.INSPECTION_EVENTS.has(type):
			continue
		var x := 8.0 + clampf(float(event.get("t_us", 0)) / 1_000_000.0 / max_value, 0, 1) * maxf(0, size.x - 16)
		var color := Color("ef7d67") if type == "trial_invalidated" else Color("75c9dc")
		draw_line(Vector2(x, 0), Vector2(x, 6), color, 2.0)
