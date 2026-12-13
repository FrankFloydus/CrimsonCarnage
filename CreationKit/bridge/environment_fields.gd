extends RefCounted

# A profile draft is a sparse tree of field changes. Derive the writable surface
# from the installed engine, so a hidden/unchanged field survives a Kit save.
const Materials := preload("material_store.gd")
const PRESETS := "res://addons/dynamic_sky/presets/"
const REFERENCE_TYPES := ["DynamicSkyWeather", "DynamicSkyClimate", "DynamicSkyModifier"]
const RESERVED := ["resource_local_to_scene", "resource_path", "resource_name", "resource_scene_unique_id", "script"]
const SIMPLE := [TYPE_BOOL, TYPE_INT, TYPE_FLOAT, TYPE_COLOR, TYPE_VECTOR2, TYPE_VECTOR3,
		TYPE_VECTOR4, TYPE_STRING_NAME, TYPE_NODE_PATH, TYPE_STRING]


static func _editable(field: Dictionary) -> bool:
	return (field.usage & PROPERTY_USAGE_STORAGE) != 0 and not field.name in RESERVED \
			and not String(field.name).contains("/") \
			and (field.type in SIMPLE or field.type == TYPE_OBJECT or field.type == TYPE_ARRAY)


static func _settings(kind: String) -> bool:
	return (kind.begins_with("DynamicSky") and kind not in REFERENCE_TYPES) \
			or kind in ["Environment", "CameraAttributesPractical", "Sky"]


static func _array_type(field: Dictionary) -> String:
	return String(field.hint_string).get_slice(":", String(field.hint_string).count(":"))


static func _json(value: Variant) -> Variant:
	if value is Color:
		return [value.r, value.g, value.b, value.a]
	if value is Vector2:
		return [value.x, value.y]
	if value is Vector3:
		return [value.x, value.y, value.z]
	if value is Vector4:
		return [value.x, value.y, value.z, value.w]
	if value is StringName or value is NodePath:
		return str(value)
	return value


static func _reference(value: Resource) -> String:
	if value == null:
		return ""
	return "@local" if value.is_built_in() else value.resource_path


static func describe(obj: Resource, depth := 0) -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	var group := ""
	var section := ""
	for field: Dictionary in obj.get_property_list():
		if field.usage & PROPERTY_USAGE_GROUP:
			group = field.name
			section = ""
		elif field.usage & PROPERTY_USAGE_SUBGROUP:
			section = field.name
		if not _editable(field):
			continue
		var value: Variant = obj.get(field.name)
		var entry := {"id": field.name, "group": group, "section": section, "kind": type_string(field.type)}
		if field.type == TYPE_OBJECT:
			var kind := String(field.hint_string)
			entry["class"] = kind
			if _settings(kind) and depth < 5 and ClassDB.can_instantiate(kind):
				entry.kind = "settings"
				entry["value"] = value != null
				entry["fields"] = describe(value if value != null else ClassDB.instantiate(kind), depth + 1)
			else:
				entry["value"] = _reference(value)
		elif field.type == TYPE_ARRAY:
			var kind := _array_type(field)
			if not ClassDB.class_exists(kind) or not ClassDB.can_instantiate(kind):
				continue
			entry["class"] = kind
			var nested := _settings(kind)
			var rows := []
			for item: Resource in value:
				if nested:
					rows.append(describe(item if item != null else ClassDB.instantiate(kind), depth + 1))
				else:
					rows.append(_reference(item))
			entry["rows"] = rows
			entry["value"] = rows.size()
			if nested:
				entry["template"] = describe(ClassDB.instantiate(kind), depth + 1)
		else:
			entry["value"] = _json(value)
			match field.hint:
				PROPERTY_HINT_RANGE:
					entry["range"] = field.hint_string
				PROPERTY_HINT_ENUM:
					entry["enum"] = field.hint_string
				PROPERTY_HINT_FLAGS:
					entry["flags"] = field.hint_string
		result.append(entry)
	return result


static func choices() -> Dictionary:
	var result := {}
	for kind in REFERENCE_TYPES:
		result[kind] = []
	for filename: String in DirAccess.get_files_at(PRESETS):
		var path := PRESETS + filename
		if path.get_extension() != "tres" or not Materials._project_path(path):
			continue
		var kind := ResourceLoader.get_resource_type(path)
		if result.has(kind):
			var item := ResourceLoader.load(path, kind)
			if item != null:
				result[kind].append({"path": path, "name": item.resource_name if not item.resource_name.is_empty() else filename.get_basename().capitalize()})
	return result


static func _number(x: Variant) -> bool:
	return (x is int or x is float) and is_finite(x) and absf(x) <= 1.0e12


static func _valid_number(field: Dictionary, x: Variant) -> bool:
	if not _number(x) or (field.type == TYPE_INT and x != int(x)):
		return false
	var options := String(field.hint_string).split(",")
	if field.hint == PROPERTY_HINT_RANGE and options.size() >= 2:
		return (x >= float(options[0]) or "or_less" in options) and (x <= float(options[1]) or "or_greater" in options)
	if field.hint == PROPERTY_HINT_ENUM:
		var index := 0
		for option in options:
			if ":" in option:
				index = option.get_slice(":", 1).to_int()
			if not option.is_empty() and x == index:
				return true
			index += 1
		return false
	if field.hint == PROPERTY_HINT_FLAGS and options.size() < 32:
		return x >= 0 and x < (1 << options.size())
	return true


static func _set_scalar(obj: Resource, field: Dictionary, value: Variant) -> bool:
	match field.type:
		TYPE_INT, TYPE_FLOAT:
			if not _valid_number(field, value):
				return false
			if field.type == TYPE_INT:
				value = int(value)
		TYPE_BOOL:
			if not value is bool:
				return false
		TYPE_STRING, TYPE_STRING_NAME, TYPE_NODE_PATH:
			if not value is String or value.length() > 512 or "\n" in value:
				return false
			if field.type == TYPE_NODE_PATH:
				value = NodePath(value)
			if field.type == TYPE_STRING_NAME:
				value = StringName(value)
		TYPE_VECTOR2, TYPE_VECTOR3, TYPE_VECTOR4, TYPE_COLOR:
			var count := 2 if field.type == TYPE_VECTOR2 else (3 if field.type == TYPE_VECTOR3 else 4)
			if not value is Array or value.size() != count:
				return false
			for component: Variant in value:
				if not _number(component):
					return false
			match field.type:
				TYPE_VECTOR2: value = Vector2(value[0], value[1])
				TYPE_VECTOR3: value = Vector3(value[0], value[1], value[2])
				TYPE_VECTOR4: value = Vector4(value[0], value[1], value[2], value[3])
				TYPE_COLOR: value = Color(value[0], value[1], value[2], value[3])
		_:
			return false
	obj.set(field.name, value)
	return true


static func _asset(path: Variant, kind: String) -> Resource:
	if not path is String or not Materials._project_path(path):
		return null
	var actual := ResourceLoader.get_resource_type(path)
	if actual.is_empty() or ClassDB.is_parent_class(actual, "Script"):
		return null
	for allowed in kind.split(","):
		if ClassDB.is_parent_class(actual, allowed) and ResourceLoader.exists(path, allowed):
			return ResourceLoader.load(path, allowed)
	return null


static func _children(changes: Dictionary, key: String) -> Dictionary:
	var nested := {}
	var prefix := key + "/"
	for name: String in changes:
		if name.begins_with(prefix):
			nested[name.trim_prefix(prefix)] = changes[name]
	return nested


static func _edit_array(obj: Resource, field: Dictionary, count: Variant, edits: Dictionary) -> String:
	var kind := _array_type(field)
	var values: Array = obj.get(field.name).duplicate()
	if not _number(count) or count != int(count) or count < 0 or count > maxi(128, values.size()) \
			or not ClassDB.can_instantiate(kind) or not ClassDB.is_parent_class(kind, "Resource"):
		return "Invalid list length or item type."
	values.resize(int(count))
	for i in values.size():
		var key := str(i)
		if _settings(kind):
			var nested := _children(edits, key)
			if values[i] != null and nested.is_empty():
				continue
			var child: Resource = values[i].duplicate() if values[i] != null else ClassDB.instantiate(kind)
			var reason := _apply(child, nested)
			if not reason.is_empty():
				return reason
			values[i] = child
		elif edits.has(key) or values[i] == null:
			var resource := _asset(edits.get(key), kind)
			if resource == null:
				return "Choose a project %s for item %d." % [kind, i + 1]
			values[i] = resource
	obj.set(field.name, values)
	if obj.get(field.name).size() != int(count):
		return "The engine rejected this list length."
	return ""


static func _apply(obj: Resource, changes: Dictionary) -> String:
	var keys := {}
	for key: String in changes:
		keys[key.get_slice("/", 0)] = true
	for field: Dictionary in obj.get_property_list():
		var key := str(field.name)
		if not keys.has(key) or not _editable(field):
			continue
		keys.erase(key)
		var raw: Variant = changes.get(key)
		var nested := _children(changes, key)
		if field.type == TYPE_ARRAY:
			var reason := _edit_array(obj, field, changes.get(key, obj.get(key).size()), nested)
			if not reason.is_empty():
				return key.capitalize() + ". " + reason
		elif field.type == TYPE_OBJECT:
			var kind := String(field.hint_string)
			if _settings(kind):
				if changes.has(key) and not raw is bool:
					return "Invalid control for %s." % key
				if changes.has(key) and not raw:
					obj.set(key, null)
					continue
				var previous := obj.get(key) as Resource
				var child: Resource = previous.duplicate() if previous != null else ClassDB.instantiate(kind)
				var reason := _apply(child, nested)
				if not reason.is_empty():
					return key.capitalize() + ". " + reason
				obj.set(key, child)
			elif raw == "" and nested.is_empty():
				obj.set(key, null)
			else:
				var resource := _asset(raw, kind)
				if resource == null or not nested.is_empty():
					return "Choose a valid project %s for %s." % [kind, key.capitalize()]
				obj.set(key, resource)
		elif not nested.is_empty() or not _set_scalar(obj, field, raw):
			return "Invalid value for %s." % key.capitalize()
	return "" if keys.is_empty() else "Unknown environment setting %s." % keys.keys()[0]


static func draft(source: DynamicSkyConfiguration, changes: Variant) -> Dictionary:
	if source == null or not changes is Dictionary:
		return {"ok": false, "error": "Select an Environment to edit."}
	for key: Variant in changes:
		if not key is String or key.count("/") > 12:
			return {"ok": false, "error": "Invalid Environment field."}
	var profile := source.duplicate() as DynamicSkyConfiguration
	var reason := _apply(profile, changes)
	if not reason.is_empty():
		return {"ok": false, "error": reason}
	return {"ok": true, "profile": profile}
