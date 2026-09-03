@tool
class_name StudyPointer
extends GXDKPointer

## Uses GXDKPointer's normal ray focus and UI event path while allowing the
## confirmation action to come from the condition router.
var confirmation_reader := Callable()


func set_confirmation_reader(reader: Callable) -> void:
	confirmation_reader = reader


func _is_action_pressed() -> bool:
	if confirmation_reader.is_valid():
		return bool(confirmation_reader.call())
	return super._is_action_pressed()
