extends Node3D

# Visual court only: no player, game controller, timer or recorder.
var replay: StudyReplay
var _clock_start := INF
var _finished := INF


func _ready() -> void:
	$Hoop.scoring_enabled = false
	$Pedestal/StartButton.enabled = false
	$Pedestal/CaptureButton.enabled = false
	$Ball.freeze = true
	# Cutaway keeps the orbit camera useful outside the enclosed room.
	$Room.visible = false
	for node: Node in find_children("*", "CollisionObject3D", true, false):
		node.collision_layer = 0
		node.collision_mask = 0


func configure(source: StudyReplay) -> void:
	replay = source
	for event: Dictionary in replay.get_recorded_events():
		var seconds := float(event.get("t_us", 0)) / 1000000.0
		if event.get("event_type") == "arcade_clock_started":
			_clock_start = seconds
		elif event.get("event_type") == "arcade_finished":
			_finished = seconds
	replay.position_applied.connect(_on_position_applied)
	_on_position_applied(0.0)


func _on_position_applied(time_us: float) -> void:
	var seconds := time_us / 1000000.0
	$Pedestal.visible = seconds < _clock_start or seconds >= _finished
	$Scoreboard/Score.text = "SCORE  %02d     TIME  %02d" % [$Hoop.score, ceili($Hoop.time_remaining)]
	$Scoreboard/Instructions.text = "REPLAY — waiting for pickup" if seconds < _clock_start else ("REPLAY — final score" if seconds >= _finished else "REPLAY")
