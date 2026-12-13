@tool
extends EditorPlugin

const Publication := preload("publication.gd")

var _seen: Dictionary[String, String] = {}
var _pending: Dictionary[String, PackedStringArray] = {}
var _poll_timer: Timer


func _enter_tree() -> void:
	# Publications from before this editor started are already on disk.
	_collect(true)
	_poll_timer = Timer.new()
	_poll_timer.wait_time = 0.75
	_poll_timer.timeout.connect(_refresh)
	add_child(_poll_timer)
	_poll_timer.start()


func _exit_tree() -> void:
	_poll_timer.stop()
	_poll_timer.queue_free()


func _collect(baseline: bool) -> void:
	if not DirAccess.dir_exists_absolute(Publication.DIRECTORY):
		return
	for name in DirAccess.get_files_at(Publication.DIRECTORY):
		if name.get_extension() != "event":
			continue
		var file := FileAccess.open(Publication.DIRECTORY.path_join(name), FileAccess.READ)
		if file == null:
			continue
		var level := file.get_line()
		var child := file.get_line()
		var nonce := file.get_line()
		file.close()
		if nonce.is_empty() or _seen.get(name, "") == nonce:
			continue
		_seen[name] = nonce
		if baseline or not Publication.valid_paths(level, child):
			continue
		var paths := PackedStringArray(_pending.get(level, PackedStringArray()))
		if not child.is_empty() and not paths.has(child):
			paths.append(child)
		_pending[level] = paths


func _refresh() -> void:
	_collect(false)
	if _pending.is_empty():
		return
	var filesystem := EditorInterface.get_resource_filesystem()
	if filesystem.is_scanning() or get_last_exclusive_window() != get_window():
		return
	var focus := get_viewport().gui_get_focus_owner()
	if Input.get_mouse_button_mask() != 0 or (focus is LineEdit and focus.is_editing()):
		return
	# Godot can ignore another scene change during a tab switch. Process one
	# open tab per tick, keeping the parent last so it sees all updated children.
	for level: String in _pending.keys():
		var paths := _pending[level]
		if _has_local_changes(level, paths):
			push_warning("Creation Kit updated %s. Local edits were kept. Review them before reloading from disk." % level)
			_pending.erase(level)
			continue
		var path := level if paths.is_empty() else paths[0]
		if not FileAccess.file_exists(path):
			_pending.erase(level)
			continue
		var open := EditorInterface.get_open_scenes().has(path)
		if open and not _reload_open_scene(path):
			return
		if not open and ResourceLoader.has_cached(path):
			# Props and regions can be instantiated by an open level without
			# having a tab. Preserve shared material and model resource drafts.
			if not ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_REPLACE):
				push_warning("Creation Kit could not refresh the cached scene %s." % path)
				_pending.erase(level)
				continue
		if paths.is_empty():
			_pending.erase(level)
		else:
			paths.remove_at(0)
			_pending[level] = paths
		if filesystem.get_file_type(path).is_empty():
			filesystem.scan()
			return
		filesystem.update_file(path)
		if open:
			return


func _has_local_changes(level: String, paths: PackedStringArray) -> bool:
	for path in EditorInterface.get_unsaved_scenes():
		if path == level or paths.has(path):
			return true
	# Native edits can be dirty before the current stroke enters UndoRedo.
	for root in EditorInterface.get_open_scene_roots():
		if root.scene_file_path != level and not paths.has(root.scene_file_path):
			continue
		for terrain: Terrain in root.find_children("*", "Terrain", true, false):
			if terrain.has_unsaved_changes():
				return true
	return false


func _reload_open_scene(path: String) -> bool:
	for root in EditorInterface.get_open_scene_roots():
		if root.scene_file_path != path:
			continue
		var previous := root.get_instance_id()
		EditorInterface.reload_scene_from_path(path)
		for current in EditorInterface.get_open_scene_roots():
			if current.scene_file_path == path:
				return current.get_instance_id() != previous
		return false
	return false
