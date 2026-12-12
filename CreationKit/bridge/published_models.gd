extends RefCounted

const MaterialStore := preload("material_store.gd")
const MODEL_EXTENSIONS := ["tscn", "scn", "glb", "gltf", "fbx", "obj", "dae", "blend", "mesh", "res", "tres"]
const MODEL_ROOT_SETTING := "dread/creation_kit/model_root"
const DEFAULT_MODEL_ROOT := "res://models"


static func root() -> String:
	var setting: Variant = ProjectSettings.get_setting(MODEL_ROOT_SETTING, DEFAULT_MODEL_ROOT)
	if not setting is String:
		return ""
	var path: String = setting.strip_edges().rstrip("/").simplify_path()
	if not MaterialStore._project_path(path) or not DirAccess.dir_exists_absolute(path):
		return ""
	return path


static func entry_type(path: String) -> String:
	var folder := root()
	if folder.is_empty() or not path.begins_with(folder + "/") or not MaterialStore._project_path(path):
		return ""
	var directory := path.get_base_dir()
	while directory.length() >= folder.length():
		if FileAccess.file_exists(directory.path_join(".gdignore")):
			return ""
		directory = directory.get_base_dir()
	return _resource_type(path)


static func collect(include_vegetation := true) -> Array[Dictionary]:
	var files: Array[Dictionary] = []
	var folder := root()
	if not folder.is_empty():
		_collect(folder, folder.path_join("vegetation") if not include_vegetation else "", files)
	files.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.name == b.name:
			return String(a.path).naturalnocasecmp_to(b.path) < 0
		return String(a.name).naturalnocasecmp_to(b.name) < 0)
	return files


static func _resource_type(path: String) -> String:
	if path.get_extension().to_lower() not in MODEL_EXTENSIONS:
		return ""
	var type := ResourceLoader.get_resource_type(path)
	return type if type in ["PackedScene", "FoliageType"] or (not type.is_empty() and ClassDB.is_parent_class(type, &"Mesh")) else ""


static func _collect(folder: String, exclude: String, files: Array[Dictionary]) -> void:
	if folder == exclude:
		return
	var directory := DirAccess.open(folder)
	if directory == null or directory.file_exists(".gdignore"):
		return
	for name in directory.get_files():
		if name.begins_with(".") or directory.is_link(name):
			continue
		var path := folder.path_join(name)
		var type := _resource_type(path)
		if not type.is_empty():
			files.append({"name": name.get_basename().capitalize(), "path": path, "type": type})
	for name in directory.get_directories():
		if not name.begins_with(".") and not directory.is_link(name):
			_collect(folder.path_join(name), exclude, files)
