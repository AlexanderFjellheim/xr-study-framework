@tool
extends GXDKStaging

# Keep GXDK initialization and loading, but enter the study without a second
# hold-to-continue gate. The study has its own explicit Start/Resume controls.
func _ready() -> void:
	_must_prompt_for_continue = false
	super()

func _on_xr_ended() -> void:
	_must_prompt_for_continue = false
