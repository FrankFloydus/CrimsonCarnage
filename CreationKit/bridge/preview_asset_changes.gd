extends RefCounted

# Independent reader of the Kit's committed asset batches. The Godot editor
# also consumes these files, so never claim or delete a notification here.
const Publication := preload("res://addons/creation_kit_sync/publication.gd")

var _directory: String
var _seen := {}
var _last := ""
var _next_check := 0


func _init(directory := Publication.DIRECTORY) -> void:
	_directory = directory
	_last = _token()
	if DirAccess.dir_exists_absolute(_directory):
		for name in DirAccess.get_files_at(_directory):
			if name.ends_with(".assets"):
				_seen[name] = true


func _token() -> String:
	var path := _directory.path_join("latest")
	return FileAccess.get_file_as_string(path) if FileAccess.file_exists(path) else ""


func poll() -> Dictionary:
	var now := Time.get_ticks_msec()
	if now < _next_check:
		return {}
	_next_check = now + 300
	var latest := _token()
	if latest.is_empty() or latest == _last:
		return {}
	_last = latest
	var changes := {}
	for name in DirAccess.get_files_at(_directory):
		if not name.ends_with(".assets") or _seen.has(name):
			continue
		var file := FileAccess.open(_directory.path_join(name), FileAccess.READ)
		if not file:
			_last = ""
			continue
		_seen[name] = true
		var paths: Variant = JSON.parse_string(file.get_line())
		if paths is Array:
			for path in paths:
				# A live node need not hold a reference to its PackedScene.
				if path is String and Publication.valid_asset(path):
					changes[path] = true
	return changes
