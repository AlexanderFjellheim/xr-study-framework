class_name StudySessionCatalog
extends RefCounted

## Read-only index of completed and interrupted recordings. A separate import
## root keeps copied Quest recordings out of analysis of local study_data.
const IMPORT_ROOT := "user://study_inspection_import"


static func list_sessions(output_root: String) -> Array[Dictionary]:
	var sessions: Array[Dictionary] = []
	_scan_directory(output_root, sessions)
	_scan_directory(IMPORT_ROOT, sessions)
	if output_root != "user://arcade_data":
		_scan_directory("user://arcade_data", sessions)
	var seen := {}
	var unique: Array[Dictionary] = []
	for session: Dictionary in sessions:
		var key := attempt_key(String(session.path))
		if not seen.has(key):
			seen[key] = true
			unique.append(session)
	sessions = unique
	sessions.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		var a_time := float((a["metadata"] as Dictionary).get("created_unix_time", 0.0))
		var b_time := float((b["metadata"] as Dictionary).get("created_unix_time", 0.0))
		return a_time > b_time if a_time != b_time else String(a["path"]) > String(b["path"])
	)
	return sessions


static func _scan_directory(root: String, result: Array[Dictionary]) -> void:
	var directory := DirAccess.open(root)
	if not directory:
		return
	for name: String in directory.get_directories():
		var path := root.path_join(name)
		var metadata_path := path.path_join(StudyRecorder.METADATA_FILENAME)
		if not FileAccess.file_exists(metadata_path):
			if not name.begins_with("."):
				_scan_directory(path, result)
			continue
		var metadata_file := FileAccess.open(metadata_path, FileAccess.READ)
		if not metadata_file:
			continue
		var parsed: Variant = JSON.parse_string(metadata_file.get_as_text())
		if not parsed is Dictionary:
			continue
		var metadata := parsed as Dictionary
		var summary_path := path.path_join(StudyRecorder.SUMMARY_FILENAME)
		var summary: Dictionary = {}
		var summary_file := FileAccess.open(summary_path, FileAccess.READ)
		if summary_file:
			var parsed_summary: Variant = JSON.parse_string(summary_file.get_as_text())
			if parsed_summary is Dictionary:
				summary = parsed_summary as Dictionary
		var invalid_reason := ""
		var completed := false
		var events_file := FileAccess.open(path.path_join(StudyRecorder.EVENTS_FILENAME), FileAccess.READ)
		if events_file:
			while not events_file.eof_reached():
				var line := events_file.get_line().strip_edges()
				if line.is_empty():
					continue
				var parser := JSON.new()
				if parser.parse(line) != OK:
					continue
				var event: Variant = parser.data
				if not event is Dictionary:
					continue
				if String(event.get("event_type", "")) == "trial_invalidated":
					invalid_reason = String((event.get("payload", {}) as Dictionary).get("reason", "unknown"))
				elif String(event.get("event_type", "")) == "task_completed":
					completed = true
		var playable := FileAccess.file_exists(path.path_join(StudyRecorder.SAMPLES_FILENAME))
		result.append({
			"path": path,
			"metadata": metadata,
			"summary": summary,
			"status": "invalid: %s" % invalid_reason if not invalid_reason.is_empty() else (
				"complete" if completed else "partial"
			),
			"playable": playable,
		})


static func attempt_key(path: String) -> String:
	var absolute := ProjectSettings.globalize_path(path).simplify_path().trim_suffix("/")
	var parent := absolute.get_base_dir()
	while not parent.is_empty():
		var manifest := parent.path_join("import_manifest.json")
		if FileAccess.file_exists(manifest):
			var info: Variant = JSON.parse_string(FileAccess.get_file_as_string(manifest))
			if info is Dictionary and info.get("source") == "quest":
				return "quest/%s/%s" % [info.get("device_serial", ""), absolute.trim_prefix(parent + "/")]
		var next := parent.get_base_dir()
		if next == parent:
			break
		parent = next
	return absolute
