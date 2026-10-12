class_name StudyReviewArchive
extends RefCounted

## Review-only visibility preferences. Recording files stay intact.
const PATH := "user://study_review_archive.cfg"
var _settings := ConfigFile.new()
var _path: String
var _load_error: Error

func _init(path := PATH) -> void:
	_path = path
	_load_error = _settings.load(path)

func contains(path: String) -> bool:
	return _settings.has_section_key("archived", StudySessionCatalog.attempt_key(path))

func set_archived(path: String, archived: bool) -> Error:
	if _load_error != OK and _load_error != ERR_FILE_NOT_FOUND:
		return _load_error
	var key := StudySessionCatalog.attempt_key(path)
	var previous: Variant = _settings.get_value("archived", key) if _settings.has_section_key("archived", key) else null
	if archived:
		_settings.set_value("archived", key, Time.get_unix_time_from_system())
	elif previous != null:
		_settings.erase_section_key("archived", key)
	var error := _settings.save(_path)
	if error != OK:
		if previous != null:
			_settings.set_value("archived", key, previous)
		elif _settings.has_section_key("archived", key):
			_settings.erase_section_key("archived", key)
	return error
