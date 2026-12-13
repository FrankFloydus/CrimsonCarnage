extends RefCounted

const GltfReferences := preload("gltf_references.gd")
const PublishedModels := preload("published_models.gd")

const RESOURCE_TYPES := ["tres", "res", "material", "tscn", "scn", "glb", "gltf", "fbx", "blend", "obj", "dae", "gd", "gdshader", "gdshaderinc"]
const TEXT_TYPES := ["tres", "tscn", "gltf", "gd", "gdshader", "gdshaderinc", "godot", "json", "cfg", "import"]
const SKIP := ["build", "docs", "sources", "node_modules", "__pycache__"]


static func find(path: String) -> Array[String]:
	var uid := ResourceLoader.get_resource_uid(path)
	var uid_text := ResourceUID.id_to_text(uid) if uid != ResourceUID.INVALID_ID else ""
	var owners: Array[String] = []
	_scan_project("res://", path, uid_text, owners)
	# The custom editor also has authored default paths compiled into its modules.
	var project_root := ProjectSettings.globalize_path("res://").trim_suffix("/")
	var native_path := project_root.get_base_dir().path_join("DreadEngine/modules/crimson_world")
	_scan_native(native_path, "", path, owners)
	owners.sort()
	var unique: Array[String] = []
	for owner in owners:
		if unique.is_empty() or unique.back() != owner:
			unique.append(owner)
	return unique


static func is_terrain_bake(path: String) -> bool:
	var file := path.get_file()
	if file not in ["ground_material.res", "heightfield_lod.res"] and not file.match("cell_*_*.scn"):
		return false
	return FileAccess.file_exists(path.get_base_dir().path_join("heightfield.res"))


static func published_models(path: String, owners: Array[String]) -> Array[Dictionary]:
	var matches := {path: true}
	for owner in owners:
		if owner.begins_with("res://"):
			matches[owner] = true
	var models: Array[Dictionary] = []
	var dependency_cache := {}
	for candidate in PublishedModels.collect():
		if _model_reaches(candidate.path, matches, dependency_cache):
			models.append({"path": candidate.path, "name": candidate.name})
	return models


static func _model_reaches(model: String, matches: Dictionary, dependency_cache: Dictionary) -> bool:
	var visited := {}
	var pending: Array[String] = [model]
	while not pending.is_empty():
		var path: String = pending.pop_back()
		if matches.has(path):
			return true
		if visited.has(path):
			continue
		visited[path] = true
		if not dependency_cache.has(path):
			var paths: Array[String] = []
			for dependency in ResourceLoader.get_dependencies(path):
				for item in dependency.split("::", false):
					var resolved := ResourceUID.ensure_path(item) if item.begins_with("uid://") else item
					if resolved.begins_with("res://") and FileAccess.file_exists(resolved):
						paths.append(resolved.simplify_path())
			dependency_cache[path] = paths
		pending.append_array(dependency_cache[path])
	return false

static func _scan_project(folder: String, path: String, uid: String, owners: Array[String]) -> void:
	var directory := DirAccess.open(folder)
	if directory == null or directory.file_exists(".gdignore"):
		return
	for name: String in directory.get_files():
		if directory.is_link(name) or name.begins_with("."):
			continue
		var owner := folder.path_join(name)
		if owner == path or owner == path + ".import":
			continue
		# The first-saved defaults point back to the record they describe.
		# That identity is not a consumer and must not block Undo creation.
		if folder.trim_suffix("/") == "res://data/creation_kit/defaults" and name == path.sha256_text() + ".json":
			continue
		var extension := name.get_extension().to_lower()
		if extension in RESOURCE_TYPES and _uses_dependency(owner, path, uid):
			owners.append(owner)
		elif extension in TEXT_TYPES:
			var text := FileAccess.get_file_as_string(owner)
			if _uses_text(text, path) or (not uid.is_empty() and _uses_text(text, uid)) or (
					extension == "gltf" and _uses_gltf_source(text, owner.get_base_dir(), path)) or (
					extension == "json" and _uses_record_paths(JSON.parse_string(text), owner.get_base_dir(), path)):
				owners.append(owner.trim_suffix(".import") if extension == "import" else owner)
	for name: String in directory.get_directories():
		if not name.begins_with(".") and name.to_lower() not in SKIP and not directory.is_link(name):
			_scan_project(folder.path_join(name), path, uid, owners)


static func _uses_dependency(owner: String, path: String, uid: String) -> bool:
	for dependency in ResourceLoader.get_dependencies(owner):
		for part in dependency.split("::", false):
			if part == uid and not uid.is_empty():
				return true
			if part.begins_with("res://") and part.simplify_path() == path:
				return true
	return false


static func _uses_text(text: String, value: String) -> bool:
	for delimiter in ['"', "'", "::"]:
		if text.contains(value + delimiter):
			return true
	return false


static func _uses_gltf_source(text: String, folder: String, path: String) -> bool:
	var document: Variant = JSON.parse_string(text)
	if not document is Dictionary:
		return false
	var sources := GltfReferences.collect(document)
	for uri in sources.paths:
		if GltfReferences.local_path(folder, uri) == path:
			return true
	return false


static func _uses_record_paths(value: Variant, folder: String, path: String, field := "") -> bool:
	if value is Dictionary:
		for key: String in value:
			if _uses_record_paths(value[key], folder, path, key):
				return true
	elif value is Array:
		for item: Variant in value:
			if _uses_record_paths(item, folder, path, field):
				return true
	elif value is String and field in ["path", "relativePath", "sourceRelativePath", "binRelativePath", "textures"]:
		var candidate := String(value)
		if not candidate.contains(":") and folder.path_join(candidate).simplify_path() == path:
			return true
	return false

static func _scan_native(folder: String, label: String, path: String, owners: Array[String]) -> void:
	var directory := DirAccess.open(folder)
	if directory == null:
		return
	for name: String in directory.get_files():
		if name.get_extension() in ["cpp", "h"] and not name.ends_with(".gen.h") and not directory.is_link(name):
			if _uses_text(FileAccess.get_file_as_string(folder.path_join(name)), path):
				owners.append("Dread Engine: " + label.path_join(name))
	for name: String in directory.get_directories():
		if not name.begins_with(".") and name not in SKIP and not directory.is_link(name):
			_scan_native(folder.path_join(name), label.path_join(name), path, owners)
