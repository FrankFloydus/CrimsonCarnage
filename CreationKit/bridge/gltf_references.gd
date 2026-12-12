extends RefCounted

static func collect(document: Dictionary) -> Dictionary:
	var paths: Array[String] = []
	var invalid_sections: Array[String] = []
	for section in ["images", "buffers", "nodes"]:
		var items: Variant = document.get(section, [])
		if not items is Array:
			invalid_sections.append(section)
			continue
		for item in items:
			if not item is Dictionary:
				continue
			if section != "nodes":
				_append(paths, item.get("uri"))
				continue
			var extras: Variant = item.get("extras")
			if not extras is Dictionary:
				continue
			for key in ["castShadowMesh", "castShadowMaterial", "castShadowAlpha"]:
				_append(paths, extras.get(key))
			var lighting: Variant = extras.get("vegetationLighting")
			if lighting is Dictionary:
				_append(paths, lighting.get("mask"))
	return {"paths": paths, "invalid_sections": invalid_sections}


static func local_path(folder: String, uri: String) -> String:
	if uri.begins_with("res://"):
		return uri.simplify_path()
	if uri.contains(":") or uri.begins_with("/"):
		return ""
	return folder.path_join(uri.uri_decode()).simplify_path()


static func _append(paths: Array[String], value: Variant) -> void:
	if value is String and not value.is_empty() and not value.begins_with("data:"):
		paths.append(value)
