@tool
extends EditorScenePostImport
## Preserves imported PBR surfaces and adds weather and authored plant wind.

func _post_import(scene: Node) -> Object:
	if not ClassDB.class_exists(&"WeatherMaterial3D"):
		return scene

	var lod_path := get_source_file().get_basename() + "_lod.res"
	if not ResourceLoader.exists(lod_path):
		lod_path = get_source_file().get_basename() + ".lod.res"
	if ResourceLoader.exists(lod_path):
		var authored_lods := ResourceLoader.load(lod_path)
		if not _apply_authored_lods(scene, authored_lods):
			push_warning("Vegetation LODs could not be applied to %s" % get_source_file())

	var profile := _find_wind_profile(scene)
	if profile.is_empty():
		return scene
	var category: String = profile.get("category", "")
	if category != "trees" and category != "plants":
		return scene
	var wind: Dictionary = profile.get("wind", {})
	var authored_strength := float(wind.get("windStrength", 0.0))
	# Preserve the catalog's relative stiffness and convert the reference 10 m/s bend to metres per m/s.
	var strength := authored_strength * (0.12 if category == "trees" else 0.2857142857)
	var height := maxf(float(profile.get("height", 1.0)), 0.01)
	var speed := float(wind.get("windSpeed", 1.0))
	var flutter := float(wind.get("windFlutter", 0.0))
	var lighting: Dictionary = profile.get("vegetationLighting", {})
	if lighting.get("mask") is String:
		lighting = lighting.duplicate()
		lighting["mask"] = load(_source_dependency(lighting["mask"])) as Texture2D
	_assign_materials(scene, Vector4(0.0, height, maxf(0.0, strength) * height * 0.1, flutter), speed, lighting, {})
	var shadow_name: String = profile.get("castShadowMesh", "")
	var shadow_alpha_name: String = profile.get("castShadowAlpha", "")
	var shadow_material_name: String = profile.get("castShadowMaterial", "")
	if not shadow_name.is_empty() or not shadow_alpha_name.is_empty() or not shadow_material_name.is_empty():
		var shadow := ResourceLoader.load(_source_dependency(shadow_name)) as ArrayMesh if not shadow_name.is_empty() else null
		var shadow_alpha := ResourceLoader.load(_source_dependency(shadow_alpha_name)) as Texture2D if not shadow_alpha_name.is_empty() else null
		var shadow_material_path := _source_dependency(shadow_material_name)
		var has_shadow_material := not shadow_material_name.is_empty() and ResourceLoader.exists(shadow_material_path)
		var shadow_material := ResourceLoader.load(shadow_material_path) as WeatherMaterial3D if has_shadow_material else null
		var role: String = profile.get("castShadowRole", "")
		var missing_asset := (not shadow_name.is_empty() and shadow == null) or (not shadow_alpha_name.is_empty() and shadow_alpha == null) or (not shadow_material_name.is_empty() and shadow_material == null)
		if missing_asset or not _apply_cast_shadow(scene, scene, role, shadow, shadow_alpha, shadow_material):
			push_warning("Vegetation cast shadow could not be applied to %s" % get_source_file())
	return scene


func _source_dependency(path: String) -> String:
	if path.begins_with("res://"):
		return path.simplify_path()
	return get_source_file().get_base_dir().path_join(path).simplify_path()

func _apply_cast_shadow(node: Node, scene: Node, role: String, mesh: ArrayMesh, alpha: Texture2D, authored_material: WeatherMaterial3D) -> bool:
	if (mesh == null and alpha == null and authored_material == null) or (mesh != null and mesh.get_surface_count() != 1):
		return false
	var source := node as MeshInstance3D
	var extras: Dictionary = node.get_meta(&"extras", {})
	var matches_role: bool = role.is_empty() or extras.get("role", "") == role
	if matches_role and source != null and source.mesh != null and source.mesh.get_surface_count() == 1:
		var casts := source.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_ON or source.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_DOUBLE_SIDED
		var material := source.get_active_material(0) as WeatherMaterial3D if casts else null
		if material == null:
			return false
		if authored_material != null:
			var override := authored_material.duplicate() as WeatherMaterial3D
			override.set_foliage_wind(material.get_foliage_wind())
			override.set_foliage_wind_speed(material.get_foliage_wind_speed())
			material = override
		elif alpha != null or material.has_meta(&"_crimson_foliage_soft_lighting"):
			material = material.duplicate() as WeatherMaterial3D
		if alpha != null or material.has_meta(&"_crimson_foliage_soft_lighting"):
			if material.has_meta(&"_crimson_foliage_soft_lighting"):
				material.remove_meta(&"_crimson_foliage_soft_lighting")
			if alpha != null:
				material.albedo_texture = alpha
		var caster := MeshInstance3D.new()
		caster.name = &"CastShadow"
		caster.mesh = mesh if mesh != null else source.mesh
		caster.material_override = material
		caster.layers = source.layers
		caster.extra_cull_margin = source.extra_cull_margin
		caster.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
		if not extras.is_empty():
			caster.set_meta(&"extras", extras)
		source.add_child(caster)
		caster.owner = scene
		source.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		return true
	for child in node.get_children():
		if _apply_cast_shadow(child, scene, role, mesh, alpha, authored_material):
			return true
	return false


func _find_wind_profile(node: Node) -> Dictionary:
	var profile: Dictionary = node.get_meta(&"extras", {})
	if profile.get("wind") is Dictionary:
		return profile
	for child in node.get_children():
		var child_profile := _find_wind_profile(child)
		if not child_profile.is_empty():
			return child_profile
	return {}


func _assign_materials(node: Node, wind: Vector4, speed: float, lighting: Dictionary, converted: Dictionary) -> void:
	var instance := node as MeshInstance3D
	if instance != null and instance.mesh != null:
		var margin := instance.extra_cull_margin
		var override := instance.material_override
		if override != null:
			instance.material_override = _weather_material(override, wind, speed, lighting, converted)
		for surface in instance.mesh.get_surface_count():
			var surface_override := instance.get_surface_override_material(surface)
			if surface_override != null:
				var material := _weather_material(surface_override, wind, speed, lighting, converted)
				instance.set_surface_override_material(surface, material)
			else:
				var material := _weather_material(instance.mesh.surface_get_material(surface), wind, speed, lighting, converted)
				if material != null:
					instance.mesh.surface_set_material(surface, material)
		instance.extra_cull_margin = maxf(margin, wind.z * 35.0 * (1.0 + wind.w))
	for child in node.get_children():
		_assign_materials(child, wind, speed, lighting, converted)


func _weather_material(source: Material, wind: Vector4, speed: float, lighting: Dictionary, converted: Dictionary) -> Material:
	if not source is StandardMaterial3D:
		return source
	if converted.has(source):
		return converted[source]
	var material := DreadMaterial3D.new()
	material.set_meta(&"dread_material_type", "Foliage")
	material.resource_name = source.resource_name
	for property in source.get_property_list():
		var property_name: StringName = property.name
		if (int(property.usage) & PROPERTY_USAGE_STORAGE) != 0 and not String(property_name).begins_with("resource_"):
			if property_name != &"script":
				material.set(property_name, source.get(property_name))
	if not lighting.is_empty() and material.transparency == BaseMaterial3D.TRANSPARENCY_ALPHA_SCISSOR:
		material.set_meta(&"_crimson_foliage_soft_lighting", lighting)
	if material.has_method(&"set_foliage_wind"):
		material.call(&"set_foliage_wind", wind)
		material.call(&"set_foliage_wind_speed", speed)
	# Keep authored changes on reimport. The source folder separates families
	# whose GLTF materials have the same generic surface names.
	var base := get_source_file().get_basename().replace("res://models/", "res://materials/")
	var slot := material.resource_name.to_snake_case().validate_filename().replace(" ", "_")
	if slot.is_empty():
		slot = "surface_%d" % converted.size()
	var path := base + "_" + slot + ".tres"
	if not FileAccess.file_exists(path):
		var error := DirAccess.make_dir_recursive_absolute(base.get_base_dir())
		if error == OK:
			error = ResourceSaver.save(material, path)
		if error != OK:
			push_error("Cannot extract plant material %s: %s" % [path, error_string(error)])
	var linked := load(path) as Material if FileAccess.file_exists(path) else null
	converted[source] = linked if linked else material
	return converted[source]


func _apply_authored_lods(node: Node, data: Resource) -> bool:
	if node is MeshInstance3D and node.mesh is ArrayMesh and node.mesh.get_surface_count() == 1:
		var authored_mesh := _build_authored_lod_mesh(node.mesh, data)
		if authored_mesh != null:
			node.mesh = authored_mesh
			return true
	for child in node.get_children():
		if _apply_authored_lods(child, data):
			return true
	return false


func _build_authored_lod_mesh(source: ArrayMesh, data: Resource) -> ArrayMesh:
	if data == null or source.surface_get_primitive_type(0) != Mesh.PRIMITIVE_TRIANGLES:
		return null
	var arrays := source.surface_get_arrays(0)
	var additional_vertices: PackedVector3Array = data.get_meta(&"vertices", PackedVector3Array())
	var additional_normals: PackedVector3Array = data.get_meta(&"normals", PackedVector3Array())
	var additional_uv: PackedVector2Array = data.get_meta(&"uv", PackedVector2Array())
	var additional_tangents: PackedFloat32Array = data.get_meta(&"tangents", PackedFloat32Array())
	# Keep LOD 0 from the glTF. Additional index levels share its vertex streams.
	var imported_vertex_count: int = arrays[Mesh.ARRAY_VERTEX].size()
	var added_vertex_count := additional_vertices.size()
	if added_vertex_count == 0 or additional_normals.size() != added_vertex_count or additional_uv.size() != added_vertex_count or additional_tangents.size() != added_vertex_count * 4:
		return null
	var attributes := {
		Mesh.ARRAY_VERTEX: additional_vertices,
		Mesh.ARRAY_NORMAL: additional_normals,
		Mesh.ARRAY_TEX_UV: additional_uv,
		Mesh.ARRAY_TANGENT: additional_tangents,
	}
	for slot in Mesh.ARRAY_INDEX:
		if attributes.has(slot):
			var attribute: Variant = arrays[slot]
			if attribute == null:
				return null
			attribute.append_array(attributes[slot])
			arrays[slot] = attribute
		elif arrays[slot] != null:
			return null

	var source_lods: Dictionary = data.get_meta(&"lods", {})
	if source_lods.is_empty():
		return null
	var lods: Dictionary = {}
	for error in source_lods:
		var indices: PackedInt32Array = source_lods[error].duplicate()
		if float(error) <= 0.0 or indices.is_empty() or indices.size() % 3 != 0:
			return null
		for i in indices.size():
			if indices[i] < 0 or indices[i] >= added_vertex_count:
				return null
			indices[i] += imported_vertex_count
		lods[error] = indices

	var result := ArrayMesh.new()
	result.resource_name = source.resource_name
	var format := source.surface_get_format(0) & Mesh.ARRAY_FLAG_COMPRESS_ATTRIBUTES
	result.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], lods, format)
	result.surface_set_name(0, source.surface_get_name(0))
	result.surface_set_material(0, source.surface_get_material(0))
	if source.shadow_mesh != null:
		var shadow_arrays := []
		shadow_arrays.resize(Mesh.ARRAY_MAX)
		shadow_arrays[Mesh.ARRAY_VERTEX] = arrays[Mesh.ARRAY_VERTEX]
		shadow_arrays[Mesh.ARRAY_INDEX] = arrays[Mesh.ARRAY_INDEX]
		var shadow_mesh := ArrayMesh.new()
		shadow_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shadow_arrays, [], lods)
		result.shadow_mesh = shadow_mesh
	return result
