class_name StudyJoypadResolver
extends RefCounted


static func find_name_contains(fragment: String) -> int:
	var needle := fragment.strip_edges().to_lower()
	if needle.is_empty():
		return -1
	for device_id: int in Input.get_connected_joypads():
		if needle in Input.get_joy_name(device_id).to_lower():
			return device_id
	return -1


static func connected_devices() -> Array[Dictionary]:
	var devices: Array[Dictionary] = []
	for device_id: int in Input.get_connected_joypads():
		devices.append({
			"device_id": device_id,
			"name": Input.get_joy_name(device_id),
			"guid": Input.get_joy_guid(device_id),
		})
	return devices
