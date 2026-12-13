extends RefCounted

const Fields := preload("environment_fields.gd")
const Materials := preload("material_store.gd")
const TerrainCatalog := preload("terrain_catalog.gd")
const Publication := preload("res://addons/creation_kit_sync/publication.gd")
const FOLDER := "res://data/environments"
const FACTORY := "res://addons/dynamic_sky/configuration/default.tres"
const STAGING := "res://.godot/creation_kit"


static func _failure(reason: String) -> Dictionary:
	return {"ok": false, "error": reason}


static func _valid(path: String) -> bool:
	return path.get_base_dir() == FOLDER and path.get_extension() == "tres" and Materials._project_path(path)


static func load_profile(path: String) -> DynamicSkyConfiguration:
	if not _valid(path) or not FileAccess.file_exists(path) or ResourceLoader.get_resource_type(path) != "DynamicSkyConfiguration":
		return null
	return ResourceLoader.load(path, "DynamicSkyConfiguration") as DynamicSkyConfiguration


static func _worlds() -> Array[Dictionary]:
	var worlds := TerrainCatalog.levels()
	for world: Dictionary in worlds:
		var path := str(world.path)
		world["revision"] = FileAccess.get_sha256(path)
		world["environment"] = ""
		for dep: String in ResourceLoader.get_dependencies(path):
			var destination := dep.get_slice("::", dep.count("::"))
			if destination.begins_with(FOLDER + "/"):
				world.environment = destination
				break
	return worlds


static func catalog() -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(FOLDER):
		return rows
	var worlds := _worlds()
	for file: String in DirAccess.get_files_at(FOLDER):
		var path := FOLDER.path_join(file)
		var profile := load_profile(path)
		if profile == null:
			continue
		var uses := 0
		for world: Dictionary in worlds:
			if world.environment == path:
				uses += 1
		var climate := profile.climate
		var weather := profile.start_weather
		rows.append({"path": path, "type": "Environment", "name": profile.resource_name,
				"metadata": {"climate": climate.resource_name if climate else "",
				"start_weather": weather.resource_name if weather else "",
				"time_of_day": profile.time_of_day, "uses": uses}})
	return rows


# Capture the authored rig off-tree so opening an editor never starts the clock,
# loads terrain cells, triggers the player's input capture or writes a scene.
static func _capture(path: String) -> DynamicSkyConfiguration:
	var scene := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if scene == null:
		return null
	var root := scene.instantiate()
	if root == null:
		return null
	var sky := root.get_node_or_null("DynamicSky") as DynamicSky
	if sky == null:
		root.free()
		return null
	var profile := sky.configuration as DynamicSkyConfiguration
	if profile == null:
		profile = DynamicSkyConfiguration.new()
		for field: Dictionary in profile.get_property_list():
			if not Fields._editable(field):
				continue
			if field.name == "environment":
				var world := sky.get_node_or_null("WorldEnvironment") as WorldEnvironment
				if world != null:
					profile.environment = world.environment
			else:
				profile.set(field.name, sky.get(field.name))
	root.free()
	return profile


static func source(path: String) -> DynamicSkyConfiguration:
	if path.is_empty():
		return ResourceLoader.load(FACTORY, "DynamicSkyConfiguration") as DynamicSkyConfiguration
	if TerrainCatalog.valid_level(path):
		return _capture(path)
	if not _valid(path) or not FileAccess.file_exists(path):
		return null
	return ResourceLoader.load(path, "DynamicSkyConfiguration", ResourceLoader.CACHE_MODE_IGNORE) as DynamicSkyConfiguration


static func _revision(path: String) -> String:
	return FileAccess.get_sha256(FACTORY if path.is_empty() else path)


static func _read(path: String) -> Dictionary:
	var profile := source(path)
	if profile == null:
		return _failure("This resource has no readable Dynamic Sky environment.")
	var existing := _valid(path)
	return {"ok": true, "source": path, "revision": _revision(path),
			"name": profile.resource_name if existing else "", "worlds": _worlds(),
			"fields": Fields.describe(profile), "choices": Fields.choices()}


static func _stage(extension: String) -> String:
	var root := DirAccess.open("res://")
	if not root or root.is_link(".godot") or root.is_link(".godot/creation_kit"):
		return ""
	if DirAccess.make_dir_recursive_absolute(STAGING) != OK:
		return ""
	return STAGING.path_join(Crypto.new().generate_random_bytes(12).hex_encode() + extension)


static func _save(request: Dictionary, commit: Callable) -> Dictionary:
	var path := str(request.get("path", ""))
	var original := str(request.get("source", ""))
	var name := str(request.get("name", "")).strip_edges()
	var revision := str(request.get("revision", ""))
	if not _valid(path) or RegEx.create_from_string("^[a-z][a-z0-9_]{0,62}\\.tres$").search(path.get_file()) == null:
		return _failure("Use 1–63 lowercase letters, digits or underscores for the Environment ID. Start with a letter.")
	if name.is_empty() or name.length() > 128 or "\n" in name:
		return _failure("Enter a display name of up to 128 characters.")
	if original != path and FileAccess.file_exists(path):
		return _failure("This Environment ID is already in use.")
	var base := source(original)
	if base == null or revision.is_empty() or revision != _revision(original):
		return _failure("The source changed on disk. Reload it before saving.")
	if request.get("reset", false) == true:
		base = source("")
	var draft := Fields.draft(base, request.get("changes", {}))
	if not draft.ok:
		return draft
	var profile: DynamicSkyConfiguration = draft.profile
	profile.resource_name = name
	if DirAccess.make_dir_recursive_absolute(FOLDER) != OK:
		return _failure("Could not create the Environment library.")
	var stage := _stage(".tres")
	if stage.is_empty():
		return _failure("Could not create an Environment staging directory.")
	var uid := ResourceUID.INVALID_ID
	if original == path:
		var header := FileAccess.open(path, FileAccess.READ)
		if header:
			var match_uid := RegEx.create_from_string('uid="(uid://[a-z0-9]+)"').search(header.get_line())
			if match_uid:
				uid = ResourceUID.text_to_id(match_uid.get_string(1))
			header.close()
	if uid == ResourceUID.INVALID_ID:
		uid = ResourceUID.create_id()
	var error := ResourceSaver.save(profile, stage)
	if error == OK:
		error = ResourceSaver.set_uid(stage, uid)
	var saved := ResourceLoader.load(stage, "DynamicSkyConfiguration", ResourceLoader.CACHE_MODE_IGNORE) as DynamicSkyConfiguration if error == OK else null
	var problem := ""
	if saved == null or saved.resource_name != name:
		problem = "Godot could not reopen the staged Environment."
	elif revision != _revision(original):
		problem = "The source changed during save. Reload it before saving."
	else:
		problem = commit.call(stage, path, revision if path == original else "")
	if FileAccess.file_exists(stage):
		DirAccess.remove_absolute(stage)
	if not problem.is_empty():
		return _failure(problem)
	var result := _read(path)
	for world: Dictionary in result.get("worlds", []):
		if world.environment == path:
			Publication.notify_saved(world.path)
	return result


# A full repack would rewrite unrelated terrain, scripts and inherited nodes.
# Change the single direct rig assignment and preserve every other scene byte.
static func _assign_text(text: String, path: String) -> String:
	var header := RegEx.create_from_string('(?m)^\\[node name="DynamicSky" [^\\r\\n]*parent="\\."[^\\r\\n]*\\]\\r?$').search(text)
	if not header:
		return ""
	var newline := "\r\n" if text.contains("\r\n") else "\n"
	var body_at := header.get_end() + 1
	var end := text.find("\n[", body_at)
	if end < 0:
		end = text.length()
	else:
		end += 1
	var body := text.substr(body_at, end - body_at)
	var line := RegEx.create_from_string('(?m)^configuration\\s*=\\s*([^\\r\\n]+)\\r?\\n?').search(body)
	var old := ""
	if line:
		old = line.get_string(1)
		body = body.left(line.get_start()) + body.substr(line.get_end())
	var id := "env_" + Crypto.new().generate_random_bytes(8).hex_encode()
	var link := 'configuration = ExtResource("%s")' % id
	var changed := text.left(body_at) + link + newline + body + text.substr(end)
	if old.begins_with('ExtResource("') and not changed.contains(old):
		var old_id := old.get_slice('"', 1)
		if old_id.is_valid_identifier() or RegEx.create_from_string("^[a-zA-Z0-9_]+$").search(old_id):
			changed = RegEx.create_from_string('(?m)^\\[ext_resource [^\\r\\n]*id="%s"\\]\\r?\\n' % old_id).sub(changed, "")
	var offset := changed.find("\n[ext_resource ")
	if offset < 0:
		return ""
	var reference := '[ext_resource type="DynamicSkyConfiguration" path="%s" id="%s"]' % [path, id]
	return changed.left(offset + 1) + reference + newline + changed.substr(offset + 1)


static func _assign(request: Dictionary, commit: Callable) -> Dictionary:
	var path := str(request.get("path", ""))
	var level := str(request.get("level", ""))
	var revision := str(request.get("level_revision", ""))
	if load_profile(path) == null or _revision(path) != request.get("revision"):
		return _failure("The Environment changed on disk. Reload it before assigning it.")
	if not TerrainCatalog.valid_level(level) or revision.is_empty() or _revision(level) != revision:
		return _failure("The world changed on disk. Reload it before assigning an Environment.")
	var text := FileAccess.get_file_as_string(level)
	var changed := _assign_text(text, path)
	if changed.is_empty():
		return _failure("This level has no assignable top-level DynamicSky node.")
	var stage := _stage(".tscn")
	var file := FileAccess.open(stage, FileAccess.WRITE) if not stage.is_empty() else null
	if file == null:
		return _failure("Cannot stage the world Environment assignment.")
	var written := file.store_string(changed)
	file.close()
	var check := _capture(stage) if written else null
	var problem := ""
	if check == null or check.resource_path != path:
		problem = "The staged world could not resolve the selected Environment."
	elif _revision(path) != request.get("revision"):
		problem = "The Environment changed during assignment."
	else:
		problem = commit.call(stage, level, revision)
	if FileAccess.file_exists(stage):
		DirAccess.remove_absolute(stage)
	if not problem.is_empty():
		return _failure(problem)
	Publication.notify_saved(level)
	return {"ok": true, "worlds": _worlds(), "level": level, "path": path}


static func dispatch(request: Dictionary, commit: Callable) -> Dictionary:
	match request.get("operation", ""):
		"read": return _read(str(request.get("path", "")))
		"save": return _save(request, commit)
		"assign": return _assign(request, commit)
	return _failure("Unknown Environment operation.")
