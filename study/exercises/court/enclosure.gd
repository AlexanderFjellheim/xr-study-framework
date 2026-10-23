extends StaticBody3D
## Cosmetic net response; the imported boundary owns the physical collision.

const RIPPLE_DURATION := 1.4
var _impacts := PackedVector4Array([
	Vector4(0, 0, 0, 2), Vector4(0, 0, 0, 2),
	Vector4(0, 0, 0, 2), Vector4(0, 0, 0, 2)])
var _strengths := PackedFloat32Array([0, 0, 0, 0])
var _next_impact := 0

@onready var _material: ShaderMaterial = $"../WallNet".material_override


func _ready() -> void:
	_update_material()
	set_process(false)


func register_impact(point: Vector3, speed: float) -> void:
	var local_point: Vector3 = get_parent().to_local(point)
	if local_point.y < 0.6 or speed < 0.8:
		return
	_impacts[_next_impact] = Vector4(local_point.x, local_point.y, local_point.z, 0)
	_strengths[_next_impact] = clampf(speed * 0.015, 0.02, 0.14)
	_next_impact = (_next_impact + 1) % _impacts.size()
	_update_material()
	set_process(true)


func _process(delta: float) -> void:
	var active := false
	for i in _impacts.size():
		_impacts[i].w += delta
		active = active or _impacts[i].w < RIPPLE_DURATION
	_update_material()
	set_process(active)


func _update_material() -> void:
	_material.set_shader_parameter("impacts", _impacts)
	_material.set_shader_parameter("strengths", _strengths)
