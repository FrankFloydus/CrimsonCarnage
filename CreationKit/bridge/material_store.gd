extends RefCounted

const MATERIAL_ROOT := "res://materials"
const TEXTURE_FIELDS := {
	"albedo_texture": ["Albedo", "Base color texture. It multiplies the material’s base color."],
	"normal_texture": ["Normal", "Tangent-space normal texture for small-scale surface relief."],
	"roughness_texture": ["Roughness map", "Controls the variation in how broadly the surface reflects light."],
	"metallic_texture": ["Metallic map", "Controls which parts of the surface behave like metal."],
	"ao_texture": ["Ambient occlusion", "Darkens cavities and indirect light on the material."],
}

var _stage: Callable
var _commit: Callable


func _init(stage: Callable, commit: Callable) -> void:
	_stage = stage
	_commit = commit


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}


static func _project_path(path: String) -> bool:
	if not path.begins_with("res://") or path != path.simplify_path() or path.contains(String.chr(92)):
		return false
	var directory := DirAccess.open("res://")
	if directory == null:
		return false
	var partial := ""
	for part: String in path.trim_prefix("res://").split("/"):
		if part.is_empty() or part.begins_with(".") or part.ends_with(".") or part.ends_with(" ") or part != part.validate_filename():
			return false
		partial = partial.path_join(part)
		if directory.is_link(partial):
			return false
	return true


static func _material_path(path: String) -> bool:
	return _project_path(path) and path.get_extension().to_lower() in ["tres", "res", "material"]


static func _load_material(path: String) -> Material:
	if not _material_path(path) or not ResourceLoader.exists(path, "Material"):
		return null
	return ResourceLoader.load(path, "Material", ResourceLoader.CACHE_MODE_IGNORE) as Material


static func _new_material() -> BaseMaterial3D:
	return ClassDB.instantiate("WeatherMaterial3D") as BaseMaterial3D if ClassDB.class_exists("WeatherMaterial3D") else StandardMaterial3D.new()


static func preview_base(path: String) -> Material:
	return _new_material() if path.is_empty() else _load_material(path)


static func preview_draft(base: Material, fields: Variant) -> Dictionary:
	var material := base.duplicate() as Material
	if material == null:
		return _failure("Godot could not copy the material into the preview.")
	var field_error := _write_fields(material, fields)
	if not field_error.is_empty():
		return _failure(field_error)
	return {"ok": true, "material": material}


static func _load_texture(path: String) -> Texture2D:
	if not _project_path(path) or not ResourceLoader.exists(path, "Texture2D"):
		return null
	return ResourceLoader.load(path, "Texture2D") as Texture2D


static func _texture_value(texture: Texture2D) -> Variant:
	if texture == null:
		return ""
	var path := texture.resource_path
	return path if _project_path(path) else null


static func _field(key: String, label: String, kind: String, value: Variant, tooltip: String) -> Dictionary:
	return {"key": key, "label": label, "kind": kind, "value": value, "tooltip": tooltip}


static func _number(key: String, label: String, value: float, lower: float, upper: float, step: float, tooltip: String) -> Dictionary:
	var result := _field(key, label, "number", value, tooltip)
	result.merge({"min": lower, "max": upper, "step": step})
	return result


static func _fields(material: Material) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if material is BaseMaterial3D:
		var albedo: Color = material.get("albedo_color")
		result.append(_field("albedo_color", "Base color", "color", [albedo.r, albedo.g, albedo.b, albedo.a], "Color multiplied into the albedo texture."))
		for key: String in TEXTURE_FIELDS:
			var info: Array = TEXTURE_FIELDS[key]
			result.append(_field(key, info[0], "texture", _texture_value(material.get(key)), info[1]))
		result.append(_number("roughness", "Roughness", material.get("roughness"), 0.0, 1.0, 0.01, "Zero produces a smooth reflection. One produces a broad matte reflection."))
		result.append(_number("metallic", "Metallic", material.get("metallic"), 0.0, 1.0, 0.01, "Use one for bare metal and zero for stone, wood and other dielectrics."))
		result.append(_number("normal_scale", "Normal strength", material.get("normal_scale"), -16.0, 16.0, 0.05, "Strength of the assigned normal map. One uses its authored details."))
		var scale: Vector3 = material.get("uv1_scale")
		result.append(_field("uv1_scale", "UV scale", "vector3", [scale.x, scale.y, scale.z], "First UV scale. In triplanar mode all three axes control repetition."))
		if material.has_method("is_weather_enabled"):
			result.append(_field("weather_enabled", "Dynamic weather", "bool", material.call("is_weather_enabled"), "Let this material receive wetness, snow and dust from Dynamic Sky."))
	elif material is ShaderMaterial and material.shader != null:
		for uniform: Dictionary in material.shader.get_shader_uniform_list():
			var key: String = uniform.get("name", "")
			if key.is_empty() or uniform.get("type") != TYPE_OBJECT:
				continue
			var current: Variant = material.get_shader_parameter(key)
			var hint: String = uniform.get("hint_string", "")
			if current is Texture2D or hint == "Texture2D":
				result.append(_field(key, key.capitalize(), "texture", _texture_value(current), "Texture assigned to this shader slot."))
	return result


static func _summary(path: String, revision: String, material: Material) -> Dictionary:
	var name := material.resource_name.strip_edges()
	if name.is_empty() and not path.is_empty():
		name = path.get_file().get_basename().capitalize()
	# Preview coordinates are read-only context. Keep them out of the editable fields.
	var base := material as BaseMaterial3D
	var offset := base.uv1_offset if base else Vector3.ZERO
	var data := {"name": name, "type": material.get_class(), "fields": _fields(material),
			"uv_triplanar": base != null and base.uv1_triplanar, "uv_offset": [offset.x, offset.y, offset.z],
			"uv_rotation": material.call("get_uv1_rotation") if material.has_method("get_uv1_rotation") else 0.0}
	return {"ok": true, "path": path, "revision": revision, "data": data}


func read(path: Variant, initial_albedo: Variant = "") -> Dictionary:
	if not path is String or not initial_albedo is String:
		return _failure("Choose a project material.")
	if path.is_empty():
		var created := _new_material()
		if not initial_albedo.is_empty():
			var texture := _load_texture(initial_albedo)
			if texture == null:
				return _failure("Import the selected texture in Godot before creating a material from it.")
			created.albedo_texture = texture
			created.resource_name = initial_albedo.get_file().get_basename().capitalize()
		return _summary("", "", created)
	var changed := FileAccess.get_sha256(path) if _material_path(path) else ""
	var asset := _load_material(path)
	if asset == null or changed.is_empty():
		return _failure("Godot could not load the selected material.")
	if FileAccess.get_sha256(path) != changed:
		return _failure("The material changed on disk. Reload it before editing.")
	return _summary(path, changed, asset)


static func _numeric(value: Variant) -> bool:
	return (value is float or value is int) and is_finite(float(value))


static func _write_fields(asset: Material, incoming: Variant) -> String:
	if not incoming is Array:
		return "Material properties must be a list."
	var schema := {}
	for field: Dictionary in _fields(asset):
		schema[field.key] = field
	var seen := {}
	for response: Variant in incoming:
		if not response is Dictionary or not response.get("key") is String or not response.has("value"):
			return "Invalid material property."
		var key: String = response.key
		if not schema.has(key) or seen.has(key):
			return "Unknown or duplicate material property: %s." % key
		seen[key] = true
		var field: Dictionary = schema[key]
		var value: Variant = response.value
		match field.kind:
			"texture":
				if value == null:
					continue
				if not value is String:
					return "Choose a project texture for %s." % field.label
				var texture := _load_texture(value) if not value.is_empty() else null
				if texture == null and not value.is_empty():
					return "Import the texture before assigning it to %s." % field.label
				if asset is ShaderMaterial:
					asset.set_shader_parameter(key, texture)
				elif texture != asset.get(key):
					asset.set(key, texture)
					if key == "normal_texture":
						asset.set("normal_enabled", texture != null)
					elif key == "ao_texture":
						asset.set("ao_enabled", texture != null)
			"number":
				if not _numeric(value) or value < field.min or value > field.max:
					return "%s is outside its supported range." % field.label
				asset.set(key, float(value))
			"bool":
				if not value is bool:
					return "Choose whether to enable %s." % field.label
				asset.set(key, value)
			"color", "vector3":
				var expected := 4 if field.kind == "color" else 3
				if not value is Array or value.size() != expected:
					return "Enter valid components for %s." % field.label
				for component: Variant in value:
					if not _numeric(component) or absf(float(component)) > 1.0e6:
						return "Enter finite components for %s." % field.label
				if field.kind == "color":
					asset.set(key, Color(value[0], value[1], value[2], value[3]))
				else:
					asset.set(key, Vector3(value[0], value[1], value[2]))
	return ""


func save(path: Variant, revision: Variant, data: Variant) -> Dictionary:
	if not path is String or not revision is String or not data is Dictionary:
		return _failure("A material save needs a project path, a revision and a data object.")
	var name: Variant = data.get("name")
	if not name is String or name.strip_edges().is_empty():
		return _failure("Enter a material name.")
	var asset: Material
	var target: String = path
	if path.is_empty():
		var filename: Variant = data.get("file_name", "")
		if not filename is String:
			return _failure("Enter a valid material filename.")
		filename = filename.strip_edges().trim_suffix(".tres")
		if filename.is_empty():
			filename = name.to_snake_case().validate_filename()
		if filename.is_empty() or filename.contains("/") or filename.contains(String.chr(92)) or filename != filename.validate_filename():
			return _failure("Enter a filename without a directory.")
		target = MATERIAL_ROOT.path_join(filename + ".tres")
		if not _material_path(target) or not revision.is_empty() or FileAccess.file_exists(target):
			return _failure("Choose a new material filename inside the project.")
		if DirAccess.make_dir_recursive_absolute(MATERIAL_ROOT) != OK:
			return _failure("Godot could not create the materials directory.")
		asset = _new_material()
	else:
		if not _material_path(target) or revision.is_empty() or not FileAccess.file_exists(target) or FileAccess.get_sha256(target) != revision:
			return _failure("The material moved or changed on disk. Reload it before saving.")
		asset = _load_material(target)
	if asset == null:
		return _failure("Godot could not load the material for saving.")
	var field_error := _write_fields(asset, data.get("fields", []))
	if not field_error.is_empty():
		return _failure(field_error)
	asset.resource_name = name.strip_edges()
	var staged: Dictionary = _stage.call(asset, target)
	if not staged.ok:
		return staged
	var check := ResourceLoader.load(staged.path, "Material", ResourceLoader.CACHE_MODE_IGNORE) as Material
	if check == null or check.get_class() != asset.get_class():
		DirAccess.remove_absolute(staged.path)
		return _failure("Godot could not read back the staged material.")
	var commit_error: String = _commit.call(staged.path, target, revision)
	if not commit_error.is_empty():
		DirAccess.remove_absolute(staged.path)
		return _failure(commit_error)
	return _summary(target, FileAccess.get_sha256(target), asset)
