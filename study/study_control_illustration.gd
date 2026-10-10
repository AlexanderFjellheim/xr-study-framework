class_name StudyControlIllustration
extends Control

# Meta controller line art stays on the panel; the Bluetooth device remains
# an explicitly labelled application-owned schematic. No runtime render models.
const CONTROLLER_ART := preload("res://study/assets/quest_touch_plus.png")
var _hands: Array[Node3D] = []
var mode := 0:
	set(value):
		mode = value
		custom_minimum_size.y = 200
		queue_redraw()

func _init() -> void:
	custom_minimum_size = Vector2(0, 200)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

func configure(left: Node3D, right: Node3D) -> void:
	_hands.assign([left, right])

func _process(_delta: float) -> void:
	if is_visible_in_tree() and mode == StudyConditionDefinition.InputMode.CONTROLLERS:
		queue_redraw()

func _input_active(action: StringName, side := -1) -> bool:
	for index: int in _hands.size():
		if side >= 0 and side != index:
			continue
		if not is_instance_valid(_hands[index]):
			continue
		var value: Variant = _hands[index].get_input(action)
		if value is Vector2 and value.length() > 0.15:
			return true
		if (value is float or value is bool) and float(value) > 0.2:
			return true
	return false

func _draw() -> void:
	var font := ThemeDB.fallback_font
	var cyan := Color("79d7ef")
	var white := Color("ecf4fa")
	if mode == StudyConditionDefinition.InputMode.CONTROLLERS:
		draw_texture_rect(CONTROLLER_ART, Rect2(12, 4, 300, 189), false)
		var labels := ["Left stick: move / sidestep", "Right stick: turn", "Trigger or X / A: select / drag", "Side grip: pick up / release", "Left ≡ button: pause / controls"]
		var actions: Array[StringName] = [&"primary", &"primary", &"trigger", &"grip", &"menu_button"]
		for row: int in labels.size():
			var side := row if row < 2 else 0 if row == 4 else -1
			var active := _input_active(actions[row], side) or (row == 2 and _input_active(&"ax_button"))
			var color := Color("ffd166") if active else white
			draw_string(font, Vector2(336, 30 + row * 37), labels[row], HORIZONTAL_ALIGNMENT_LEFT, -1, 22, color)
	else:
		var joystick := mode == StudyConditionDefinition.InputMode.HANDS_WITH_FINGER_JOYSTICK
		var left_rows := ["Swipe ↑ ↓: forward / back", "Swipe ← →: sidestep", "Pinch: left select / drag", "Grasp: pick up / release"]
		if joystick:
			left_rows = ["Stick: move / sidestep", "Button 0: left select / drag", "Left swipes: disabled", "Grasp: pick up / release"]
		_draw_hand_card(12, "LEFT JOYSTICK" if joystick else "LEFT HAND", left_rows, joystick)
		_draw_hand_card(size.x / 2 + 6, "RIGHT HAND", ["Swipe ← →: turn", "Pinch: right select / drag", "Thumb tap: stop gesture", "Grasp: pick up / release"], false)
		draw_string(font, Vector2(20, 189), "Pause: face your left palm toward you and hold a pinch.", HORIZONTAL_ALIGNMENT_LEFT, -1, 22, cyan)


func _draw_hand_card(x: float, heading: String, rows: Array, joystick: bool) -> void:
	var font := ThemeDB.fallback_font
	var cyan := Color("79d7ef")
	draw_style_box(_box(Color("223b50")), Rect2(x, 4, size.x / 2 - 18, 154))
	draw_string(font, Vector2(x + 16, 31), heading, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, cyan)
	# Small input symbols: thumb/index pinch or a stick plus its separate button.
	if joystick:
		draw_circle(Vector2(x + 38, 75), 18, cyan)
		draw_line(Vector2(x + 38, 75), Vector2(x + 45, 59), Color.WHITE, 5, true)
		draw_circle(Vector2(x + 38, 119), 9, Color.WHITE)
	else:
		draw_arc(Vector2(x + 38, 91), 24, -1.2, 1.2, 24, cyan, 5, true)
		draw_line(Vector2(x + 20, 64), Vector2(x + 49, 69), cyan, 6, true)
		draw_circle(Vector2(x + 49, 69), 5, Color.WHITE)
	for row: int in rows.size():
		draw_string(font, Vector2(x + 78, 61 + row * 27), rows[row], HORIZONTAL_ALIGNMENT_LEFT, -1, 20, Color("ecf4fa"))

func _box(color: Color) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = color
	style.set_corner_radius_all(12)
	return style
