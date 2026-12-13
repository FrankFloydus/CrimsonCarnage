@tool
extends RefCounted

const DIRECTORY := "res://.godot/creation_kit/publications"


# The worker calls this only after commit. Keep one marker per level and changed
# subscene so rapid terrain, region and prop saves cannot mask one another.
static func notify_saved(level: String, subscene := "") -> void:
	if not valid_paths(level, subscene):
		push_warning("Creation Kit saved the world but could not identify it for editor refresh.")
		return
	var directory := ProjectSettings.globalize_path(DIRECTORY)
	if DirAccess.make_dir_recursive_absolute(directory) != OK:
		push_warning("Creation Kit could not create the editor refresh directory.")
		return
	var key := (level + "\n" + subscene).sha256_text()
	var nonce := "%s-%s" % [OS.get_process_id(), Time.get_ticks_usec()]
	var path := directory.path_join(key + ".event")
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
