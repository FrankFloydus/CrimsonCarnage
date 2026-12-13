@tool
extends RefCounted

const DIRECTORY := "res://.godot/creation_kit/publications"


# The worker calls this only after commit. Keep one marker per level and changed
# subscene so rapid terrain, region and prop saves cannot mask one another.
static func notify_saved(level: String, subscene := "") -> void:
	if not valid_paths(level, subscene):
		push_warning("Creation Kit saved the world but could not identify it for editor refresh.")
		return
	_write(level, subscene, ".event")


# Import only raw exports. Validated imports already have a native artifact.
static func notify_assets(paths: PackedStringArray, needs_import := false) -> void:
	var accepted := PackedStringArray()
	for path in paths:
		if valid_asset(path):
			accepted.append(path)
	if accepted.is_empty():
		return
	# Hash raw exports on the producer. The editor's own watcher may already
	# have imported the identical PNG by the time the notification arrives.
	var sources := {}
	if needs_import:
		for path in accepted:
			sources[path] = FileAccess.get_md5(path)
	_write(JSON.stringify(accepted), JSON.stringify(sources) if needs_import else "", ".assets")


static func valid_asset(path: String) -> bool:
	return path.begins_with("res://") and path == path.simplify_path() and not path.begins_with("res://.") \
			and not "/." in path and not "\\" in path and not "\n" in path and not "\r" in path \
			and path.get_extension().to_lower() in ["tres", "res", "tscn", "scn", "mesh", "material",
					"png", "jpg", "jpeg", "webp", "tga", "bmp", "exr", "hdr", "dds", "svg", "ktx", "ktx2",
					"ogg", "wav", "mp3", "flac", "glb", "gltf", "obj", "fbx", "dae", "blend", "ctex", "otex"]


static func _write(level: String, subscene: String, suffix: String) -> void:
	var directory := ProjectSettings.globalize_path(DIRECTORY)
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		push_warning("Creation Kit could not create the editor refresh directory.")
		return
	# Asset batches are immutable so readers can skip names already seen.
	var nonce := "%d-%d-%d" % [int(Time.get_unix_time_from_system()), OS.get_process_id(), Time.get_ticks_usec()]
	var key := (level + "\n" + subscene).sha256_text() if suffix == ".event" else nonce
	var path := directory.path_join(key + suffix)
	var temporary := directory.path_join(nonce + ".tmp")
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		push_warning("Creation Kit could not prepare the editor refresh for %s." % level)
		return
	var written := file.store_line(level) and file.store_line(subscene) and file.store_line(nonce)
	file.close()
	if not written or DirAccess.rename_absolute(temporary, path) != OK:
		DirAccess.remove_absolute(temporary)
		push_warning("Creation Kit saved %s but could not notify the editor." % level)
		return
	# Publish the wakeup last. Idle editors read one short token irrespective
	# of the number of assets, worlds or past publications.
	file = FileAccess.open(temporary, FileAccess.WRITE)
	if file:
		file.store_string(nonce)
		file.close()
		if DirAccess.rename_absolute(temporary, directory.path_join("latest")) == OK:
			return
		DirAccess.remove_absolute(temporary)
	push_warning("Creation Kit could not signal the editor refresh.")


static func valid_paths(level: String, subscene: String) -> bool:
	if not level.begins_with("res://scenes/levels/"):
		return false
	if not subscene.is_empty() and not (subscene.begins_with("res://world/") \
			or subscene.begins_with("res://scenes/levels/")):
		return false
	for path: String in [level, subscene]:
		if not path.is_empty() and (path.simplify_path() != path or path.get_extension() != "tscn" \
				or "\n" in path or "\r" in path):
			return false
	return true
