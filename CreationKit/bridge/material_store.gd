extends RefCounted

const MAPS := preload("material_maps.gd")

const MATERIAL_ROOT := "res://materials"
const MATERIAL_TYPES := ["Standard", "Foliage", "Landscape", "Water", "Ice", "Emissive", "Custom Surface", "Custom Shader"]
const BUILT_IN_SHADERS := {
	"Water": "res://shaders/materials/water.gdshader",
	"Ice": "res://shaders/materials/ice.gdshader",
	"Custom Surface": "res://shaders/materials/custom_surface.gdshader",
}
const MATERIAL_TYPE := &"dread_material_type"
const WEATHER_FIELDS := {
	"dread_snow_response": ["Snow retention", 1.0, 1.0],
	"dread_dust_response": ["Dust retention", 1.0, 1.0],
	"dread_snow_max_slope": ["Snow maximum slope", 55.0, 90.0],
	"dread_dust_max_slope": ["Dust maximum slope", 35.0, 90.0],
}
const TEXTURE_FIELDS := {
	"albedo_texture": ["Albedo", "Base color texture. It multiplies the material’s base color."],
	"normal_texture": ["Normal", "Tangent-space normal texture for small-scale surface relief."],
	"roughness_texture": ["Roughness map", "Controls the variation in how broadly the surface reflects light."],
	"metallic_texture": ["Metallic map", "Controls which parts of the surface behave like metal."],
	"ao_texture": ["Ambient occlusion", "Darkens cavities and indirect light on the material."],
	"heightmap_texture": ["Height", "Height map used for parallax on mesh materials and relief on compatible surfaces."],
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
	if ClassDB.class_exists("DreadMaterial3D"):
		return ClassDB.instantiate("DreadMaterial3D") as BaseMaterial3D
	if ClassDB.class_exists("WeatherMaterial3D"):
		return ClassDB.instantiate("WeatherMaterial3D") as BaseMaterial3D
	return StandardMaterial3D.new()


static func preview_base(path: String) -> Material:
	return _new_material() if path.is_empty() else _load_material(path)


static func preview_draft(base: Material, fields: Variant, surface: Dictionary = {}, saving := false) -> Dictionary:
	var settings: Variant = surface.get("map_settings", base.get_meta(MAPS.SETTINGS, {}))
	var map_error := MAPS.validate(settings)
	if not map_error.is_empty():
		return _failure(map_error)
	# Keep saved full-resolution maps for unrelated changes such as adjusting
	# normal strength. Only a source or generator edit needs the live proxy.
	var reuse_maps: bool = not saving and not settings.is_empty() and not surface.has("preview_map") \
			and base.get_meta(MAPS.SETTINGS, {}) == settings and fields is Array \
			and not fields.any(func(field: Variant) -> bool: return field is Dictionary and TEXTURE_FIELDS.has(field.get("key")))
	var prepared := _prepare_surface(base if reuse_maps else MAPS.sources(base), surface)
	if not prepared.ok:
		return prepared
	var material: Material = prepared.material
	var field_error := _write_fields(material, fields)
	if not field_error.is_empty():
		return _failure(field_error)
	if not settings.is_empty() and not reuse_maps:
		if not material is BaseMaterial3D:
			return _failure("Map generation requires a Standard, Landscape, Emissive or Foliage material.")
		return MAPS.generate(material, settings, saving)
	return {"ok": true, "material": material}


static func _material_type(material: Material) -> String:
	var stored := str(material.get_meta(MATERIAL_TYPE, ""))
	if stored in MATERIAL_TYPES:
		return stored
	if material is ShaderMaterial:
		return "Custom Shader"
	if material is WeatherMaterial3D and not material.foliage_wind.is_zero_approx():
		return "Foliage"
	return "Standard"


static func _load_shader(path: String) -> Shader:
	if not _project_path(path) or path.get_extension().to_lower() != "gdshader" or not ResourceLoader.exists(path, "Shader"):
		return null
	var shader := ResourceLoader.load(path, "Shader") as Shader
	return shader if shader and shader.get_mode() == Shader.MODE_SPATIAL else null


static func _prepare_surface(base: Material, surface: Dictionary) -> Dictionary:
	var kind: Variant = surface.get("material_type", _material_type(base))
	if not kind is String or kind not in MATERIAL_TYPES:
		return _failure("Choose a supported material type.")
	var shader_path: Variant = surface.get("shader", "")
	if not shader_path is String:
		return _failure("Choose a spatial shader from the project.")
	var result: Material
	if kind in ["Standard", "Foliage", "Landscape", "Emissive"]:
		if base is BaseMaterial3D and (not ClassDB.class_exists("DreadMaterial3D") or base.is_class("DreadMaterial3D")):
			result = base.duplicate() as Material
		else:
			result = _new_material()
			var supported := {}
			for property: Dictionary in result.get_property_list():
				if property.usage & PROPERTY_USAGE_STORAGE:
					supported[property.name] = true
			for property: Dictionary in base.get_property_list():
				if supported.has(property.name) and not str(property.name).begins_with("resource_") \
						and not str(property.name).begins_with("metadata/"):
					result.set(property.name, base.get(property.name))
		if kind != _material_type(base):
			if kind == "Landscape":
				result.set("uv1_triplanar", true)
			elif kind == "Foliage" and result is WeatherMaterial3D:
				if result.foliage_wind.is_zero_approx():
					result.foliage_wind = Vector4(0.1, 0.6, 0.15, 0.1)
				if result.get("transparency") == BaseMaterial3D.TRANSPARENCY_DISABLED:
					result.set("transparency", BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR)
				result.set("cull_mode", BaseMaterial3D.CULL_DISABLED)
			elif kind == "Emissive":
				result.set("emission_enabled", true)
	else:
		var builtin: String = BUILT_IN_SHADERS.get(kind, "")
		if not builtin.is_empty() and (kind != "Custom Surface" or shader_path.is_empty()):
			shader_path = builtin
		elif shader_path.is_empty() and base is ShaderMaterial and base.shader:
			shader_path = base.shader.resource_path
		if base is ShaderMaterial and base.shader and (shader_path == base.shader.resource_path or shader_path.is_empty()):
			result = base.duplicate() as Material
		else:
			if shader_path.is_empty():
				shader_path = BUILT_IN_SHADERS["Custom Surface"]
			var shader := _load_shader(shader_path)
			if not shader:
				return _failure("Choose an existing spatial shader from inside the project.")
			var custom := ShaderMaterial.new()
			custom.shader = shader
			result = custom
		if kind == "Custom Surface" and not "surface_finish.gdshaderinc" in result.shader.code:
			return _failure("Custom Surface shaders must include the shared surface finish.")
	if not result:
		return _failure("Godot could not prepare the material.")
	result.resource_name = base.resource_name
	for key: StringName in base.get_meta_list():
		result.set_meta(key, base.get_meta(key))
	result.set_meta(MATERIAL_TYPE, kind)
	return {"ok": true, "material": result}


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


static func _supports_weather(material: Material) -> bool:
	if material is WeatherMaterial3D:
		return true
	return material is ShaderMaterial and material.shader != null and (
			"surface_finish.gdshaderinc" in material.shader.code or "weather_deposits.gdshaderinc" in material.shader.code
			or "APPLY_DYNAMIC_SKY_DEPOSITS" in material.shader.code)


static func _vector_values(value: Variant) -> Array:
	if value is Color:
		return [value.r, value.g, value.b, value.a]
	var values := []
	var size := 4
	if value is Vector2 or value is Vector2i:
		size = 2
	elif value is Vector3 or value is Vector3i:
		size = 3
	for i in size:
		values.append(value[i])
	return values


static func _shader_initial(shader: Shader, key: String, kind: String, literal: String) -> Variant:
	var initial: Variant = RenderingServer.shader_get_parameter_default(shader.get_rid(), key)
	if initial != null:
		return initial
	literal = literal.strip_edges()
	if kind == "bool":
		return literal == "true"
	if kind == "float":
		return literal.to_float() if literal.is_valid_float() else 0.0
	if kind == "int" or kind == "uint":
		return literal.to_int() if literal.is_valid_int() else 0
	# Source defaults are needed in the headless bridge, which has no compiled shader.
	var size := kind.right(1).to_int()
	var components: PackedStringArray = literal.get_slice("(", 1).get_slice(")", 0).split(",", false)
	var values := []
	for i in size:
		var part := components[0 if components.size() == 1 else i].strip_edges() if i < components.size() or components.size() == 1 else ""
		values.append(part.to_float() if part.is_valid_float() else 0.0)
	match size:
		2: return Vector2(values[0], values[1])
		3: return Vector3(values[0], values[1], values[2])
		4: return Vector4(values[0], values[1], values[2], values[3])
	return null


static func _shader_fields(material: ShaderMaterial) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not material.shader:
		return result
	var comments := RegEx.create_from_string("(?s)/\\*.*?\\*/|//[^\\r\\n]*")
	var declaration := RegEx.create_from_string("(?m)(?:^|(?<=[;{}]))\\s*(?:(?:group_uniforms\\s*([\\w.]*)\\s*;)|(?:uniform\\s+(float|int|uint|bool|[iub]?vec[234]|sampler2D)\\s+(\\w+)\\s*(?::\\s*([^;=]*?))?\\s*(?:=\\s*([^;]*?))?\\s*;))")
	var numeric_range := RegEx.create_from_string("hint_range\\s*\\(\\s*([^,)]+),\\s*([^,)]+)(?:,\\s*([^,)]+))?\\)")
	var code := comments.sub(material.shader.code, "", true)
	var group := ""
	for entry: RegExMatch in declaration.search_all(code):
		var key := entry.get_string(3)
		if key.is_empty():
			group = entry.get_string(1).replace(".", " / ").capitalize()
			continue
		if key.begins_with("dynamic_sky_") or key.begins_with("deposit_") or key.begins_with("authored_snow_") or key == "dread_deposit_response":
			continue
		var shader_type := entry.get_string(2)
		if shader_type.begins_with("bvec"):
			continue
		var hint := entry.get_string(4)
		var label := key.capitalize()
		var value: Variant = material.get_shader_parameter(key)
		var field: Dictionary
		if shader_type == "sampler2D":
			if "hint_screen_texture" in hint or "hint_depth_texture" in hint or "hint_normal_roughness_texture" in hint:
				continue
			field = _field(key, label, "texture", _texture_value(value as Texture2D), "Texture assigned to this shader slot.")
		else:
			if value == null:
				value = _shader_initial(material.shader, key, shader_type, entry.get_string(5))
			if shader_type == "bool":
				field = _field(key, label, "bool", value, "Boolean value declared by the shader.")
			elif shader_type in ["float", "int", "uint"]:
				var range_hint := numeric_range.search(hint)
				var min_value := 0.0 if shader_type == "uint" else -1000000.0
				var max_value := 1000000.0
				var step := 0.01 if shader_type == "float" else 1.0
				if range_hint:
					min_value = range_hint.get_string(1).to_float()
					max_value = range_hint.get_string(2).to_float()
					if not range_hint.get_string(3).is_empty():
						step = maxf(step if shader_type != "float" else 0.000001, range_hint.get_string(3).to_float())
				field = _number(key, label, value, min_value, max_value, step, "Numeric value declared by the shader.")
			else:
				var components := _vector_values(value)
				var is_color := "source_color" in hint and shader_type in ["vec3", "vec4"]
				if is_color and components.size() == 3:
					components.append(1.0)
				field = _field(key, label, "color" if is_color else "vector%d" % components.size(), components,
						"Vector or color declared by the shader.")
		field["shader_type"] = shader_type
		field["group"] = group
		result.append(field)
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
		result.append(_number("heightmap_scale", "Height scale", material.get("heightmap_scale"), -16.0, 100.0, 0.01, "Parallax depth when a height texture is assigned."))
		match _material_type(material):
			"Foliage":
				result.append(_number("alpha_scissor_threshold", "Alpha cutoff", material.get("alpha_scissor_threshold"), 0.0, 1.0, 0.01, "Alpha threshold for leaf silhouettes."))
				if material is WeatherMaterial3D:
					result.append(_field("foliage_wind", "Foliage wind", "vector4", _vector_values(material.foliage_wind), "Wind coefficients used by the vegetation renderer."))
					result.append(_number("foliage_wind_speed", "Wind speed", material.foliage_wind_speed, 0.0, 10.0, 0.01, "Speed multiplier for foliage wind."))
			"Landscape":
				result.append(_field("uv1_triplanar", "Triplanar mapping", "bool", material.get("uv1_triplanar"), "Project textures along the surface axes."))
				result.append(_number("uv1_triplanar_sharpness", "Triplanar blend", material.get("uv1_triplanar_sharpness"), 0.0, 150.0, 0.1, "Sharpness of the blend between projection directions."))
			"Emissive":
				var emission: Color = material.get("emission")
				result.append(_field("emission", "Emission color", "color", [emission.r, emission.g, emission.b, 1.0], "Color emitted from the material."))
				result.append(_field("emission_texture", "Emission map", "texture", _texture_value(material.get("emission_texture")), "Texture multiplied into the emitted light."))
				result.append(_number("emission_energy_multiplier", "Emission intensity", material.get("emission_energy_multiplier"), 0.0, 100.0, 0.01, "Multiplier for emission brightness."))
	elif material is ShaderMaterial:
		result.append_array(_shader_fields(material))
	if _supports_weather(material):
		if material is WeatherMaterial3D:
			result.append(_field("weather_enabled", "Receive weather", "bool", material.weather_enabled, "Allow snow and dust deposits on this material."))
		elif material is ShaderMaterial:
			var enabled: Variant = material.get_shader_parameter(&"dynamic_sky_weather_enabled")
			var weather := _field("dynamic_sky_weather_enabled", "Receive weather", "bool", enabled != false, "Allow snow and dust deposits on this material.")
			weather["shader_type"] = "bool"
			result.append(weather)
		for key: String in WEATHER_FIELDS:
			var setting: Array = WEATHER_FIELDS[key]
			var weather := _number(key, setting[0], material.get_meta(key, setting[1]), 0.0, setting[2], 0.01 if setting[2] == 1.0 else 0.1,
					"Adjust this material's response to dynamic weather. Preview the result at different amounts.")
			weather["metadata"] = true
			weather["group"] = "Weather"
			result.append(weather)
	return result


static func _summary(path: String, revision: String, material: Material) -> Dictionary:
	var name := material.resource_name.strip_edges()
	if name.is_empty() and not path.is_empty():
		name = path.get_file().get_basename().capitalize()
	# Preview coordinates are read-only context. Keep them out of the editable fields.
	var base := material as BaseMaterial3D
	var offset := base.uv1_offset if base else Vector3.ZERO
	var data := {"name": name, "type": material.get_class(), "fields": _fields(MAPS.sources(material)),
			"map_settings": material.get_meta(MAPS.SETTINGS, {}) if base else {},
			"material_type": _material_type(material), "material_types": MATERIAL_TYPES,
			"shader": material.shader.resource_path if material is ShaderMaterial and material.shader else "",
			"weather_supported": _supports_weather(material),
			"uv_triplanar": base != null and base.uv1_triplanar, "uv_offset": [offset.x, offset.y, offset.z],
			"uv_rotation": material.call("get_uv1_rotation") if material.has_method("get_uv1_rotation") else 0.0}
	return {"ok": true, "path": path, "revision": revision, "data": data}


func read(path: Variant, initial_albedo: Variant = "", surface: Variant = {}) -> Dictionary:
	if not path is String or not initial_albedo is String or not surface is Dictionary:
		return _failure("Choose a project material.")
	if path.is_empty():
		var created := _new_material()
		if not initial_albedo.is_empty():
			var texture := _load_texture(initial_albedo)
			if texture == null:
				return _failure("Import the selected texture in Godot before creating a material from it.")
			created.albedo_texture = texture
			created.resource_name = initial_albedo.get_file().get_basename().capitalize()
		return _describe_surface("", "", created, surface)
	var changed := FileAccess.get_sha256(path) if _material_path(path) else ""
	var asset := _load_material(path)
	if asset == null or changed.is_empty():
		return _failure("Godot could not load the selected material.")
	if FileAccess.get_sha256(path) != changed:
		return _failure("The material changed on disk. Reload it before editing.")
	return _describe_surface(path, changed, asset, surface)


static func _describe_surface(path: String, revision: String, base: Material, surface: Dictionary) -> Dictionary:
	if surface.is_empty():
		return _summary(path, revision, base)
	var prepared := _prepare_surface(base, surface)
	return _summary(path, revision, prepared.material) if prepared.ok else prepared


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
		var shader_type: String = field.get("shader_type", "")
		match field.kind:
			"texture":
				if value == null:
					continue
				if not value is String:
					return "Choose a project texture for %s." % field.label
				var texture := _load_texture(value) if not value.is_empty() else null
				if texture == null and not value.is_empty():
					return "Import the texture before assigning it to %s." % field.label
				_assign(asset, field, texture)
				if asset is BaseMaterial3D:
					if key == "normal_texture":
						asset.set("normal_enabled", texture != null)
					elif key == "ao_texture":
						asset.set("ao_enabled", texture != null)
					elif key == "heightmap_texture":
						asset.set("heightmap_enabled", texture != null)
			"number":
				if not _numeric(value) or value < field.min or value > field.max:
					return "%s is outside its supported range." % field.label
				if shader_type in ["int", "uint"]:
					if not is_equal_approx(value, roundf(value)):
						return "%s requires a whole number." % field.label
					_assign(asset, field, int(value))
				else:
					_assign(asset, field, float(value))
			"bool":
				if not value is bool:
					return "Choose whether to enable %s." % field.label
				_assign(asset, field, value)
			"color", "vector2", "vector3", "vector4":
				var expected := 4 if field.kind == "color" else str(field.kind).right(1).to_int()
				if not value is Array or value.size() != expected:
					return "Enter valid components for %s." % field.label
				for component: Variant in value:
					if not _numeric(component) or absf(float(component)) > 1.0e6:
						return "Enter finite components for %s." % field.label
				match field.kind:
					"color":
						var color := Color(value[0], value[1], value[2], value[3])
						_assign(asset, field, Vector3(color.r, color.g, color.b) if shader_type == "vec3" else color)
					"vector2":
						_assign(asset, field, Vector2i(int(value[0]), int(value[1])) if shader_type in ["ivec2", "uvec2"] else Vector2(value[0], value[1]))
					"vector3":
						_assign(asset, field, Vector3i(int(value[0]), int(value[1]), int(value[2])) if shader_type in ["ivec3", "uvec3"] else Vector3(value[0], value[1], value[2]))
					"vector4":
						_assign(asset, field, Vector4i(int(value[0]), int(value[1]), int(value[2]), int(value[3])) if shader_type in ["ivec4", "uvec4"] else Vector4(value[0], value[1], value[2], value[3]))
	return ""


static func _assign(asset: Material, field: Dictionary, value: Variant) -> void:
	if field.get("metadata", false):
		asset.set_meta(field.key, value)
	elif asset is ShaderMaterial:
		asset.set_shader_parameter(field.key, value)
	else:
		asset.set(field.key, value)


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
	var draft := preview_draft(asset, data.get("fields", []), data, true)
	if not draft.ok:
		return draft
	asset = draft.material
	asset.resource_name = name.strip_edges()
	var staged: Dictionary = _stage.call(asset, target)
	if not staged.ok:
		return staged
	var check := ResourceLoader.load(staged.path, "Material", ResourceLoader.CACHE_MODE_IGNORE) as Material
	if check == null or check.get_class() != asset.get_class() or not MAPS.matches(asset, check):
		DirAccess.remove_absolute(staged.path)
		return _failure("Godot could not read back the staged material.")
	var commit_error: String = _commit.call(staged.path, target, revision)
	if not commit_error.is_empty():
		DirAccess.remove_absolute(staged.path)
		return _failure(commit_error)
	return _summary(target, FileAccess.get_sha256(target), asset)
