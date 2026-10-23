extends RigidBody3D
## Arcade impact feedback; GXDK owns pickup/throw motion and collision exceptions.

var _sound_cooldown := 0.0

@onready var impact_audio: AudioStreamPlayer3D = $ImpactAudio


func _integrate_forces(state: PhysicsDirectBodyState3D) -> void:
	_sound_cooldown = maxf(0.0, _sound_cooldown - state.step)
	if freeze or not visible or GXDKPickup.picked_up_count(self) > 0:
		return

	var impact_speed := 0.0
	var contact_count := state.get_contact_count()

	for i in range(contact_count):
		# Impulse / mass is the collision's change in velocity, not ball speed
		# along the floor. This avoids bounce sounds while simply rolling.
		var speed := state.get_contact_impulse(i).length() / mass
		impact_speed = maxf(impact_speed, speed)
		var collider := state.get_contact_collider_object(i)
		if _sound_cooldown <= 0.0 and speed >= 0.8 and is_instance_valid(collider) and collider.has_method("register_impact"):
			collider.register_impact(state.get_contact_collider_position(i), speed)

	if _sound_cooldown > 0.0 or impact_speed < 0.8:
		return

	_sound_cooldown = 0.09
	impact_audio.volume_db = linear_to_db(clampf(impact_speed / 10.0, 0.06, 1.0)) - 8.0
	impact_audio.pitch_scale = lerpf(1.12, 0.92, clampf(impact_speed / 10.0, 0.0, 1.0))
	impact_audio.play()
