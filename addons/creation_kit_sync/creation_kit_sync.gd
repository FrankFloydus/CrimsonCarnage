@tool
extends EditorPlugin

const Publication := preload("publication.gd")
const WAKEUP := Publication.DIRECTORY + "/latest"
const POLL_INTERVAL := 0.35
const ASSET_BATCH_SIZE := 32

var _seen: Dictionary[String, String] = {}
var _pending: Dictionary[String, PackedStringArray] = {}
var _assets: Dictionary[String, String] = {}
var _warned: Dictionary[String, bool] = {}
var _latest := ""
var _poll_timer: Timer


func _enter_tree() -> void:
	# Publications from before this editor started are already on disk.
	_collect(true)
	_poll_timer = Timer.new()
	_poll_timer.wait_time = POLL_INTERVAL
	_poll_timer.timeout.connect(_refresh)
	add_child(_poll_timer)
	_poll_timer.start()


func _exit_tree() -> void:
	_poll_timer.stop()
	_poll_timer.queue_free()


func _collect(baseline: bool) -> void:
	var latest := FileAccess.get_file_as_string(WAKEUP) if FileAccess.file_exists(WAKEUP) else ""
	if not baseline and _latest == latest:
		return
	_latest = latest
	if not DirAccess.dir_exists_absolute(Publication.DIRECTORY):
		return
	for name in DirAccess.get_files_at(Publication.DIRECTORY):
		var batch := name.get_extension() == "assets"
		var path := Publication.DIRECTORY.path_join(name)
		if batch:
			# Leave recent events available to concurrent editor processes.
			if baseline and FileAccess.get_modified_time(path) < Time.get_unix_time_from_system() - 86400:
				DirAccess.remove_absolute(path)
				continue
			if baseline:
				_seen[name] = name
			if _seen.has(name):
				continue
		elif name.get_extension() != "event":
			continue
		var file := FileAccess.open(path, FileAccess.READ)
		if file == null:
			_latest = ""
			continue
		var target := file.get_line()
		var child := file.get_line()
		var nonce := file.get_line()
		file.close()
		if nonce.is_empty() or _seen.get(name, "") == nonce:
			continue
		_seen[name] = nonce
		if baseline:
			continue
		if batch:
			var paths: Variant = JSON.parse_string(target)
			var sources: Variant = JSON.parse_string(child) if not child.is_empty() else {}
			if paths is Array and sources is Dictionary:
				for asset: Variant in paths:
					if asset is String and Publication.valid_asset(asset):
						_assets[asset] = str(sources.get(asset, _assets.get(asset, "")))
		elif Publication.valid_paths(target, child):
			_queue_level(target, child)


func _queue_level(level: String, child := "") -> void:
	var paths := PackedStringArray(_pending.get(level, PackedStringArray()))
	if not child.is_empty() and not paths.has(child):
		paths.append(child)
	_pending[level] = paths


func _refresh() -> void:
	if _poll_timer.wait_time != POLL_INTERVAL:
		_poll_timer.start(POLL_INTERVAL)
	_collect(false)
	if _pending.is_empty() and _assets.is_empty():
		return
	var filesystem := EditorInterface.get_resource_filesystem()
	if filesystem.is_scanning() or filesystem.is_importing() or get_last_exclusive_window() != get_window():
		return
	var focus := get_viewport().gui_get_focus_owner()
	if Input.get_mouse_button_mask() != 0 or (focus is LineEdit and focus.is_editing()):
		return
	if not _assets.is_empty() and _refresh_assets(filesystem):
		return
	# Godot can ignore another scene change during a tab switch. Process one
	# open tab per tick, keeping the parent last so it sees all updated children.
	for level: String in _pending.keys():
		var paths := _pending[level]
		if _has_local_changes(level, paths):
			_warn_once(level)
			continue
		_warned.erase(level)
		while true:
			var path := level if paths.is_empty() else paths[0]
			if not FileAccess.file_exists(path):
				filesystem.update_file(path)
				_pending.erase(level)
				break
			var open := EditorInterface.get_open_scenes().has(path)
			if open and not _reload_open_scene(path):
				return
			if not open and ResourceLoader.has_cached(path):
				if not ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_REPLACE):
					push_warning("Creation Kit could not refresh the cached scene %s." % path)
					_pending.erase(level)
					break
			var new_level := path == level and filesystem.get_file_type(path).is_empty()
			filesystem.update_file(path)
			if path.get_file() == "regions.tscn":
				_update_generated(filesystem, path.get_base_dir().path_join("generated"))
			if paths.is_empty():
				_pending.erase(level)
				# World creation may have added a whole subtree of files.
				if new_level:
					filesystem.scan()
					return
				if open:
					return
				break
			paths.remove_at(0)
			_pending[level] = paths
			if open:
				return


# The region manifest references immutable, content-addressed batches. Only
# index the new ones and forget retired ones, without rescanning the project.
func _update_generated(filesystem: EditorFileSystem, folder: String) -> void:
	var files := {}
	var indexed := filesystem.get_filesystem_path(folder)
	if indexed:
		for i in indexed.get_file_count():
			files[indexed.get_file(i)] = true
	if DirAccess.dir_exists_absolute(folder):
		for name in DirAccess.get_files_at(folder):
			if not files.erase(name) and name.get_extension() == "res":
				filesystem.update_file(folder.path_join(name))
	for name: String in files:
		if name.get_extension() == "res":
			filesystem.update_file(folder.path_join(name))


func _already_imported(path: String, source_hash: String) -> bool:
	# ResourceFormatImporter uses this key for all texture variants. A missing
	# cache or a different layout simply falls back to the normal importer.
	var stamp := "res://.godot/imported/%s-%s.md5" % [path.get_file(), path.md5_text()]
	if not FileAccess.file_exists(path + ".import") or not FileAccess.file_exists(stamp):
		return false
	var settings := ConfigFile.new()
	if settings.load(path + ".import") != OK or not settings.get_value("remap", "valid", true):
		return false
	var artifacts: Array = settings.get_value("deps", "dest_files", [])
	for artifact: String in artifacts:
		if not FileAccess.file_exists(artifact):
			return false
	return not artifacts.is_empty() and FileAccess.get_file_as_string(stamp).begins_with('source_md5="%s"' % source_hash)


func _refresh_assets(filesystem: EditorFileSystem) -> bool:
	var imports := PackedStringArray()
	var batch := PackedStringArray()
	var dirty := EditorInterface.get_unsaved_scenes()
	for path: String in _assets:
		var cached := ResourceLoader.get_cached_ref(path)
		if dirty.has(path) or (cached and EditorInterface.is_object_edited(cached)):
			_warn_once(path)
			continue
		batch.append(path)
		if batch.size() == ASSET_BATCH_SIZE:
			break
	for path in batch:
		_warned.erase(path)
		var source_hash := _assets[path]
		_assets.erase(path)
		filesystem.update_file(path)
		if not FileAccess.file_exists(path):
			continue
		if not source_hash.is_empty() and not _already_imported(path, source_hash):
			imports.append(path)
		elif path.get_extension() in ["tscn", "scn"]:
			# Instantiated props can outlive their source PackedScene.
			_queue_level(path)
			_queue_instances(path)
		elif ResourceLoader.has_cached(path):
			# Replace in place so open inspectors and native terrain
			# keep their resource identity and external dependencies.
			var updated := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
			if updated:
				updated.emit_changed()
				if updated is FoliageType:
					_queue_instances(path)
			else:
				push_warning("Creation Kit could not refresh %s." % path)
	if not imports.is_empty():
		filesystem.reimport_files(imports)
	if batch.size() == ASSET_BATCH_SIZE and not _assets.is_empty():
		# Drain a large import over consecutive frames without copying the
		# entire pending dictionary on each frame.
		_poll_timer.start(0.016)
		return true
	return not imports.is_empty()


# Existing static instances and generated MultiMeshes need to be rebuilt
# after an asset's geometry or collision changes. Only inspect open worlds.
func _queue_instances(path: String) -> void:
	for root in EditorInterface.get_open_scene_roots():
		if not Publication.valid_paths(root.scene_file_path, ""):
			continue
		for name: String in ["WorldObjects", "ClimateRegions"]:
			var branch := root.get_node_or_null(name)
			if not branch or branch.scene_file_path.is_empty():
				continue
			for dep in ResourceLoader.get_dependencies(branch.scene_file_path):
				if dep == path or dep.get_slice("::", 2) == path:
					_queue_level(root.scene_file_path, branch.scene_file_path)
					break


func _warn_once(path: String) -> void:
	if not _warned.has(path):
		_warned[path] = true
		push_warning("Creation Kit updated %s. Local edits were kept. Refresh will resume once they are resolved." % path)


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
