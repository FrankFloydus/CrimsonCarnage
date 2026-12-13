extends RefCounted

const ArtCatalog := preload("art_catalog.gd")
const GltfReferences := preload("gltf_references.gd")
const PublishedModels := preload("published_models.gd")

const CHECKS := ["all", "naming", "dependencies", "catalogue"]
const IGNORED_FOLDERS := ["node_modules", "__pycache__", "build", "sources"]
const RESOURCE_FILES := ["tres", "res", "material", "tscn", "scn", "glb", "gltf", "fbx", "blend", "obj", "dae", "gd", "gdshader", "gdshaderinc"]
const TEXTURE_SUFFIXES := ["A", "N", "R", "AO", "M", "ORM", "H", "E", "Opacity"]
const TOOL_FILES := ["AGENTS.md", "README.md", "LICENSE.md", "LICENSE", "COPYING", "CMakeLists.txt"]
const RECORD_FOLDERS := {
	"TerrainAutoMaterial": "res://world/auto_materials/",
	"DynamicSkyWeather": "res://addons/dynamic_sky/presets/",
	"DynamicSkyClimate": "res://addons/dynamic_sky/presets/",
	"WorldSoundDescriptor": "res://data/audio/sound_descriptors/",
	"WorldMusicType": "res://data/audio/music_types/",
	"WorldReverbProfile": "res://data/audio/reverb_profiles/",
	"WorldAcousticSpaceProfile": "res://data/audio/acoustic_spaces/",
	"WorldWeatherSoundLayer": "res://data/audio/weather_layers/",
}
const CATALOGUE_TYPES := {
	"TerrainAutoMaterial": "TerrainAutoMaterial",
	"Weather": "DynamicSkyWeather",
	"Climate": "DynamicSkyClimate",
	"Vegetation": "FoliageType",
	"Texture": "Texture",
	"Image": "Texture2D",
	"Texture Set": "BaseMaterial3D",
	"Material": "Material",
	"Sound Clip": "AudioStream",
	"Sound Set": "AudioStreamRandomizer",
	"World Sound Descriptor": "WorldSoundDescriptor",
	"Music Type": "WorldMusicType",
	"Reverb Profile": "WorldReverbProfile",
	"Acoustic Space": "WorldAcousticSpaceProfile",
	"Weather Sound Layer": "WorldWeatherSoundLayer",
}

var _files: Dictionary = {}
var _folders: Array[String] = []
var _ignored: Dictionary = {}
var _issues: Array[Dictionary] = []
var _seen_issues: Dictionary = {}
var _checked := 0
var _snake_case := RegEx.create_from_string("^[a-z0-9]+(?:_[a-z0-9]+)*$")
var _image_name := RegEx.create_from_string("^[a-z0-9]+(?:_[a-z0-9]+)*(?:_(" + "|".join(TEXTURE_SUFFIXES) + "))?$")


func run(check: Variant, catalogue: Callable) -> Dictionary:
	if not check is String or check not in CHECKS:
		return {"ok": false, "error": "Choose a supported project check."}
	_inventory("res://")
	if check in ["all", "naming"]:
		_check_names_and_locations()
	if check in ["all", "dependencies"]:
		_check_dependencies()
	if check in ["all", "catalogue"]:
		_check_catalogue(catalogue.call())
	_issues.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		if a.severity != b.severity:
			return a.severity == "error"
		if a.check != b.check:
			return a.check < b.check
		return a.path.naturalnocasecmp_to(b.path) < 0)
	var errors := 0
	for issue in _issues:
		if issue.severity == "error":
			errors += 1
	return {
		"ok": true,
		"checked": _checked,
		"issues": _issues,
		"summary": "Checked %d items. %d errors, %d warnings." % [_checked, errors, _issues.size() - errors],
	}


func _inventory(folder: String) -> void:
	var directory := DirAccess.open(folder)
	if directory == null:
		_add("error", "Project files", folder, "Godot could not read this folder.")
		return
	if directory.file_exists(".gdignore"):
		_ignored[folder] = true
		return
	if folder != "res://":
		_folders.append(folder)
	for name in directory.get_files():
		if not name.begins_with(".") and not directory.is_link(name):
			var path := folder.path_join(name)
			_files[path.to_lower()] = path
	for name in directory.get_directories():
		var path := folder.path_join(name)
		if name.begins_with(".") or name.to_lower() in IGNORED_FOLDERS or directory.is_link(name):
			_ignored[path] = true
		else:
			_inventory(path)


func _check_names_and_locations() -> void:
	for folder in _folders:
		if _first_party(folder):
			_checked += 1
			if folder != "res://vegetation/_shared" and _snake_case.search(folder.get_file()) == null:
				_add("warning", "Names and Locations", folder, "Use lowercase snake_case for first-party folders.")
	for path: String in _files.values():
		var extension := path.get_extension()
		if extension in ["uid", "import"] or path.get_file() in TOOL_FILES:
			continue
		_checked += 1
		if _first_party(path):
			var stem := path.get_file().get_basename()
			var naming := _image_name if extension.to_lower() in ArtCatalog.IMAGE_TYPES else _snake_case
			if naming.search(stem) == null or extension != extension.to_lower():
				_add("warning", "Names and Locations", path, "Use lowercase snake_case and a lowercase extension. Texture maps use the exact suffix _A, _N, _R, _AO, _M, _ORM, _H, _E or _Opacity.")
			elif path.begins_with("res://textures/") and extension in ArtCatalog.IMAGE_TYPES:
				var suffix := stem.get_slice("_", stem.get_slice_count("_") - 1)
				for canonical in TEXTURE_SUFFIXES:
					if suffix == canonical.to_lower() and suffix != canonical and stem.contains("_"):
						_add("warning", "Names and Locations", path, "If this is a texture map, use the canonical suffix _%s." % canonical)
						break
		if extension.to_lower() in ["tres", "res"]:
			var type := ResourceLoader.get_resource_type(path)
			var folder: String = RECORD_FOLDERS.get(type, "")
			if not folder.is_empty() and not path.begins_with(folder) and not _is_support_record(path):
				_add("warning", "Names and Locations", path, "Publish %s records under %s." % [type, folder])
	var model_root := String(ProjectSettings.get_setting("dread/creation_kit/model_root", "res://models"))
	if not model_root.begins_with("res://") or model_root.simplify_path() != model_root or _is_ignored(model_root) or not DirAccess.dir_exists_absolute(model_root):
		_add("error", "Names and Locations", "res://project.godot", "The Creation Kit model root must be a readable folder in the Godot project.")


func _first_party(path: String) -> bool:
	return path != "res://addons" and not path.begins_with("res://addons/")


func _is_support_record(path: String) -> bool:
	return (path.begins_with("res://tests/") or ArtCatalog.is_preview_asset(path) or
			path == "res://addons/dynamic_sky/configuration/factory_weather.tres")


func _check_dependencies() -> void:
	for path: String in _files.values():
		var extension := path.get_extension().to_lower()
		if extension == "import":
			_checked += 1
			_check_import(path)
			continue
		if extension not in RESOURCE_FILES:
			continue
		_checked += 1
		for dependency in ResourceLoader.get_dependencies(path):
			_check_dependency(path, dependency)
		if extension == "gltf":
			_check_gltf(path)
	var main := String(ProjectSettings.get_setting("application/run/main_scene", ""))
	if not main.is_empty():
		_check_dependency("res://project.godot", main)
	for property in ProjectSettings.get_property_list():
		var name: String = property.name
		if name.begins_with("autoload/"):
			_check_dependency("res://project.godot", String(ProjectSettings.get_setting(name, "")).trim_prefix("*"))


func _check_dependency(owner: String, dependency: String) -> void:
	var parts := dependency.split("::", false)
	var uid := ""
	var fallback := ""
	for part in parts:
		if part.begins_with("uid://"):
			uid = part
		elif part.begins_with("res://"):
			fallback = part
	var path := fallback
	if not uid.is_empty():
		var id := ResourceUID.text_to_id(uid)
		if ResourceUID.has_id(id):
			path = ResourceUID.get_id_path(id)
		elif not fallback.is_empty() and FileAccess.file_exists(fallback):
			_add("warning", "Missing Dependencies", owner, "Unresolved UID %s. Godot can use the saved path %s." % [uid, fallback])
	if path.is_empty():
		if not uid.is_empty():
			_add("error", "Missing Dependencies", owner, "Unresolved resource UID %s." % uid)
		return
	if _is_ignored(path):
		_add("error", "Missing Dependencies", owner, "The reference %s points outside the published project files." % path)
		return
	var actual: String = _files.get(path.to_lower(), "")
	if actual.is_empty():
		_add("error", "Missing Dependencies", owner, "Missing file %s." % path)
	elif actual != path:
		_add("warning", "Missing Dependencies", owner, "The saved path %s differs in case from %s." % [path, actual])
	if not uid.is_empty() and not fallback.is_empty() and path != fallback and _files.has(path.to_lower()):
		_add("warning", "Missing Dependencies", owner, "Saved path %s differs from the UID's current file %s." % [fallback, path])


func _check_import(path: String) -> void:
	var settings := ConfigFile.new()
	if settings.load(path) != OK:
		_add("error", "Missing Dependencies", path, "Godot could not read this import configuration.")
		return
	var asset := path.trim_suffix(".import")
	var source: String = settings.get_value("deps", "source_file", "")
	if not source.is_empty() and source != asset:
		_add("warning", "Missing Dependencies", asset, "The import sidecar still points to %s. Reimport to refresh it." % source)
	if not _files.has(asset.to_lower()):
		_add("error", "Missing Dependencies", path, "The import sidecar has no source file at %s." % asset)
	var script: Variant = settings.get_value("params", "import_script/path", "")
	if script is String and not script.is_empty():
		_check_dependency(path, script)


func _check_gltf(path: String) -> void:
	var document: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not document is Dictionary:
		_add("error", "Missing Dependencies", path, "The glTF document is not valid JSON.")
		return
	var sources := GltfReferences.collect(document)
	for collection in sources.invalid_sections:
		_add("error", "Missing Dependencies", path, "The glTF %s section must be an array." % collection)
	for uri in sources.paths:
		var link := GltfReferences.local_path(path.get_base_dir(), uri)
		if link.is_empty():
			_add("error", "Missing Dependencies", path, "The glTF document references the external file %s." % uri)
		else:
			_check_dependency(path, link)


func _check_catalogue(catalogue: Dictionary) -> void:
	if not catalogue.get("ok", false):
		_add("error", "Catalogue Integrity", "res://", String(catalogue.get("error", "Could not read the Object Window catalogue.")))
		return
	var seen: Dictionary = {}
	for record: Dictionary in catalogue.records:
		_checked += 1
		var path: String = record.get("path", "")
		var kind: String = record.get("type", "")
		var expected: String = CATALOGUE_TYPES.get(kind, "")
		if String(record.get("name", "")).strip_edges().is_empty():
			_add("warning", "Catalogue Integrity", path, "%s has no display name." % kind)
		if path.is_empty() or _is_ignored(path) or not _files.has(path.to_lower()):
			_add("error", "Catalogue Integrity", path, "The %s entry refers to an unavailable published file." % kind)
			continue
		if seen.has(path):
			_add("warning", "Catalogue Integrity", path, "The same path appears twice in the Object Window catalogue.")
			continue
		seen[path] = true
		if kind == "Vegetation" and path.get_extension().to_lower() == "tscn":
			expected = "PackedScene"
		elif kind == "Static":
			expected = PublishedModels.entry_type(path)
			if expected.is_empty():
				_add("error", "Catalogue Integrity", path, "The Static entry is outside the published model library or has no supported model resource.")
				continue
		if not expected.is_empty():
			var asset := ResourceLoader.load(path, expected)
			if asset == null:
				_add("error", "Catalogue Integrity", path, "Godot could not load this %s as %s. Verify the file and its import." % [kind, expected])
			elif asset is TerrainAutoMaterial and not asset.base_material:
				_add("error", "Catalogue Integrity", path, "The Auto Material needs a base texture set.")
			elif asset is FoliageType and asset.source == null:
				_add("error", "Catalogue Integrity", path, "The FoliageType needs a source scene or mesh.")


func _is_ignored(path: String) -> bool:
	for folder in _ignored:
		if path == folder or path.begins_with(folder + "/"):
			return true
	return false


func _add(severity: String, check: String, path: String, message: String) -> void:
	var key := [check, path, message]
	if not _seen_issues.has(key):
		_seen_issues[key] = true
		_issues.append({"severity": severity, "check": check, "path": path, "message": message})
