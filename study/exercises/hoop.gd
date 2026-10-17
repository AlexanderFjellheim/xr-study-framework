extends Node3D

signal scored
signal trigger_net_animation
signal dunk
signal swish
signal basket

@export var ball: RigidBody3D

@onready var top_gate: Area3D = $TopGate
@onready var bottom_gate: Area3D = $BottomGate
@onready var top_shape: CollisionShape3D = $TopGate/CollisionShape3D

var scoring_enabled := true
var time_remaining := 0.0
var last_shot := "basket"
var _contact := false
var _held_at_top := false
var _net_motion: Tween
var score := 0
var _armed := false


func begin_shot() -> void:
	_contact = false


func _on_ball_body_entered(body: Node) -> void:
	if body == $Rim or body == $Backboard:
		_contact = true


func animate_net() -> void:
	var net := get_node_or_null("Net") as MeshInstance3D
	if not net:
		return
	if _net_motion:
		_net_motion.kill()
	var material := net.material_override as ShaderMaterial
	material.set_shader_parameter("pulse", 1.0)
	_net_motion = create_tween()
	_net_motion.tween_property(material, "shader_parameter/pulse", 0.0, 0.65)


func reset() -> void:
	_armed = false
	score = 0
	_contact = false
	_held_at_top = false


func _on_top_gate_body_entered(body: Node3D) -> void:
	if body == ball and scoring_enabled:
		_armed = true
		_held_at_top = GXDKPickup.picked_up_count(ball) > 0
		print("HOOP: top_entered")


func _on_top_gate_body_exited(body: Node3D) -> void:
	if body != ball or not _armed:
		return
	print("HOOP: top_exited")
	var position_in_gate := top_shape.to_local(ball.global_position)
	var opening := top_shape.shape as CylinderShape3D
	# Leaving through the top or side is not a passage through the hoop.
	if position_in_gate.y >= 0.0 or Vector2(position_in_gate.x, position_in_gate.z).length() > opening.radius:
		_armed = false
		print("HOOP: passage_cancelled (top/side exit)")


func _on_bottom_gate_body_entered(body: Node3D) -> void:
	if body != ball:
		return
	var valid := _armed and scoring_enabled
	print("HOOP: bottom_entered, armed=", _armed)
	_armed = false
	if valid:
		score += 1
		last_shot = "dunk" if _held_at_top or GXDKPickup.picked_up_count(ball) > 0 else ("basket" if _contact else "swish")
		emit_signal(last_shot)
		print("HOOP: scored, total=", score)
		scored.emit()
		trigger_net_animation.emit()
