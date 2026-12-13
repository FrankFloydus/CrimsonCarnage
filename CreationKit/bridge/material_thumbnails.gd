extends SceneTree

# The catalogues return identities only. Qt submits visible material paths in
# small batches. Never enumerate the project or decode image pixels here.
const Materials := preload("material_store.gd")
const Channels := preload("surface_preview_channels.gd")
const MAX_PATHS := 64
const MAP_KEYS := Channels.MAP_NAMES.albedo + ["albedo", "base_texture", "diffuse_map"]
const TINT_KEYS := ["base_color", "albedo_color", "albedo_tint", "blade_tint", "tint", "albedo", "color"]

static var _attribute := RegEx.create_from_string(r'\b(path|uid|id)\s*=\s*(?:"([^"]+)"|(\d+))')

var _directory: String
var _last_id := -1


func _initialize() -> void:
	var args := OS.get_cmdline_user_args()
	if DisplayServer.get_name() != "headless" or args.size() != 1 or not args[0].is_absolute_path() \
			or not DirAccess.dir_exists_absolute(args[0]):
		printerr("Usage: --headless --script material_thumbnails.gd -- <session directory>")
		quit(2)
		return
	_directory = args[0]
	Engine.max_fps = 60


func _process(_delta: float) -> bool:
	if not DirAccess.dir_exists_absolute(_directory) or FileAccess.file_exists(_directory.path_join("close")):
		return true
	var path := _directory.path_join("request.json")
	if not FileAccess.file_exists(path):
		return false
	var session := DirAccess.open(_directory)
	if not session or session.is_link("request.json") or session.is_link("response.part") or session.is_link("response.json"):
		return true
	# QSaveFile publishes one complete request at a time. Consume it once,
	# before acknowledging it, so idle frames never reread the previous batch.
	var request: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if session.remove("request.json") != OK:
		return true
	if not request is Dictionary:
		return false
	var id: Variant = request.get("id")
	if not (id is int or id is float) or not is_finite(id) or id <= _last_id or id > 9007199254740991 or id != floorf(id):
		return false
	_last_id = int(id)
	var result := batch(request.get("paths"))
	result.id = _last_id
	var file := FileAccess.open(_directory.path_join("response.part"), FileAccess.WRITE)
	if not file:
		return true
	file.store_string(JSON.stringify(result))
	file.close()
	if session.rename("response.part", "response.json") != OK:
		printerr("Could not publish the material thumbnails response.")
		return true
	return false


static func batch(paths: Variant) -> Dictionary:
	if not paths is Array or paths.size() > MAX_PATHS or not paths.all(func(path: Variant) -> bool: return path is String):
		return {"ok": false, "items": [], "error": "Expected up to %d material paths." % MAX_PATHS}
	var items: Array[Dictionary] = []
	var seen := {}
	for path: String in paths:
		if not seen.has(path):
			seen[path] = thumbnail(path)
		items.append(seen[path])
	return {"ok": true, "items": items}


static func thumbnail(path: String) -> Dictionary:
	var item := {"path": path, "albedo": "", "albedo_color": []}
	if not Materials._material_path(path) or not FileAccess.file_exists(path):
		return item
	var type := ResourceLoader.get_resource_type(path)
	var shader := ClassDB.is_parent_class(type, &"ShaderMaterial")
	if not shader and not ClassDB.is_parent_class(type, &"BaseMaterial3D"):
		return item
	var data := _text(path, shader) if path.get_extension().to_lower() == "tres" else _binary(path)
	var source: String = data.get("source", "")
	if not source.is_empty() and Materials._project_path(source) and FileAccess.file_exists(source):
		item.albedo = source
	if data.get("tint") is Color:
		var color: Color = data.tint.clamp()
		item.albedo_color = [color.r, color.g, color.b, color.a]
	return item


# Parse just the root material's albedo bindings. The first dependency might
# be the normal map or belong to an entirely different embedded material.
static func _text(path: String, shader: bool) -> Dictionary:
	var file := FileAccess.open(path, FileAccess.READ)
	if not file:
		return {}
	var references := {}
	var root := false
	var maps := {}
	var tints := {}
	while not file.eof_reached():
		var line := file.get_line().strip_edges()
		if line.begins_with("[ext_resource "):
			var attrs := {}
			for part: RegExMatch in _attribute.search_all(line):
				attrs[part.get_string(1)] = part.get_string(2) + part.get_string(3)
			references[attrs.get("id", "")] = attrs
		elif line == "[resource]":
			root = true
		elif root and line.begins_with("shader_parameter/" if shader else "albedo_"):
			var key := line.get_slice("=", 0).strip_edges().trim_prefix("shader_parameter/")
			var value := line.get_slice("=", 1).strip_edges()
			if key in MAP_KEYS and value.begins_with("ExtResource("):
				maps[key] = value.get_slice("(", 1).get_slice(")", 0).strip_edges().trim_prefix('"').trim_suffix('"')
			elif key in TINT_KEYS and value.begins_with("Color("):
				var rgba := value.get_slice("(", 1).get_slice(")", 0).split_floats(",")
				if rgba.size() == 4:
					tints[key] = Color(rgba[0], rgba[1], rgba[2], rgba[3])
	if not root:
		return {}
	var data := {} if shader else {"tint": Color.WHITE}
	for key: String in TINT_KEYS:
		if tints.has(key):
			data.tint = tints[key]
			break
	for key: String in MAP_KEYS:
		if not maps.has(key) or not references.has(maps[key]):
			continue
		var reference: Dictionary = references[maps[key]]
		var source: String = reference.get("path", "")
		if reference.has("uid"):
			var uid := ResourceUID.text_to_id(reference.uid)
			if uid != ResourceUID.INVALID_ID and ResourceUID.has_id(uid):
				source = ResourceUID.get_id_path(uid)
		if not source.is_empty() and source.is_relative_path():
			source = path.get_base_dir().path_join(source).simplify_path()
		data.source = source
		break
	return data


# Only requested external binary materials require a native read. Ignore
# the material cache to see a changed assignment on the next Qt refresh.
static func _binary(path: String) -> Dictionary:
	var material := Materials._load_material(path)
	var texture: Texture2D
	var tint: Variant
	if material is BaseMaterial3D:
		texture = material.albedo_texture
		tint = material.albedo_color
	elif material is ShaderMaterial and material.shader:
		texture = Channels._texture_uniform(material, MAP_KEYS)
		tint = Channels._uniform(material, TINT_KEYS)
	return {"source": texture.resource_path if texture and not texture.is_built_in() else "", "tint": tint}
