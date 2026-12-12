extends SceneTree

const IMAGE_TYPES := ["png", "jpg", "jpeg", "webp", "bmp", "tga", "dds", "exr", "hdr", "ktx", "ktx2", "svg"]
const RESOURCE_TYPES := ["tres", "res", "material", "tex", "texture", "ctex", "ctex3d", "ctexarray"]
const TEXTURE_ROOT := "res://textures"
const REFERENCE_ROOT := "res://data/art/references"
const EXCLUDED := [".git", ".godot", ".import", "node_modules", "__pycache__", "build", "docs", "tests", "sources"]


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		quit(2)
		return
	var request: Variant = JSON.parse_string(FileAccess.get_file_as_string(args[0]))
	var response := {"ok": false, "error": "Unsupported Art Library request."}
	if request is Dictionary and request.get("action") == "catalog":
		response = {"ok": true, "entries": collect_entries()}
	var output := FileAccess.open(args[1], FileAccess.WRITE)
	if output == null:
		quit(2)
		return
	output.store_string(JSON.stringify(response))
	output.close()
	quit(0 if response.ok else 1)


static func collect_entries() -> Array[Dictionary]:
	var entries: Array[Dictionary] = []
	_collect("res://", entries)
	return entries


static func is_preview_asset(path: String) -> bool:
	return path == "res://addons/dynamic_sky/demo" or path.begins_with("res://addons/dynamic_sky/demo/")


static func _collect(path: String, entries: Array[Dictionary]) -> void:
	if is_preview_asset(path):
		return
	var directory := DirAccess.open(path)
	if directory == null or (path != "res://" and directory.file_exists(".gdignore")):
		return
	var texture_directory := path == TEXTURE_ROOT or path.begins_with(TEXTURE_ROOT + "/")
	var reference_directory := path == REFERENCE_ROOT or path.begins_with(REFERENCE_ROOT + "/")
	for name in directory.get_files():
		if directory.is_link(name) or name.begins_with("."):
			continue
		var extension := name.get_extension().to_lower()
		var image := extension in IMAGE_TYPES
		var imported := directory.file_exists(name + ".import")
		if extension not in RESOURCE_TYPES and not ((texture_directory or reference_directory) and (image or imported)):
			continue
		var resource := path.path_join(name)
		var type := ResourceLoader.get_resource_type(resource)
		if not type.is_empty() and ClassDB.is_parent_class(type, &"Material"):
			entries.append({"path": resource, "kind": "material", "type": type})
		elif (texture_directory or reference_directory) and (image or
				(not type.is_empty() and ClassDB.is_parent_class(type, &"Texture"))):
			entries.append({"path": resource, "kind": "texture", "type": type, "image": image or imported,
					"map": not type.is_empty() and ClassDB.is_parent_class(type, &"Texture2D")})
	for name in directory.get_directories():
		if not name.begins_with(".") and name.to_lower() not in EXCLUDED and not directory.is_link(name):
			_collect(path.path_join(name), entries)
