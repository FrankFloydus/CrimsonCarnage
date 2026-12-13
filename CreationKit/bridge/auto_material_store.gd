extends RefCounted

const MaterialStore := preload("material_store.gd")
const TerrainCatalog := preload("terrain_catalog.gd")
const Publication := preload("res://addons/creation_kit_sync/publication.gd")
const TYPE_NAME := "TerrainAutoMaterial"
const FOLDER := "res://world/auto_materials/"
const SLOTS := ["base", "rock", "mud", "ground_cover", "soil", "scree", "rock_b", "snow"]
const DETAILS := {
	# Default, minimum and maximum. Heights, pattern scale and noise amplitude use metres.
	"soil_angle": [24.0, 0.0, 90.0], "soil_fade": [8.0, 0.0, 90.0],
	"soil_patches": [0.15, 0.0, 1.0], "shore_fade": [0.9, 0.01, 1000.0],
	"shore_noise": [1.4, 0.0, 1000.0], "shore_max_angle": [16.0, 0.0, 90.0],
	"scree_amount": [0.6, 0.0, 1.0], "scree_angle": [33.0, 0.0, 90.0],
	"scree_width": [9.0, 0.0, 90.0], "rock_b_amount": [0.4, 0.0, 1.0],
	"strata_amount": [0.0, 0.0, 1.0], "strata_scale": [2.5, 0.01, 1000.0],
	"strata_warp": [3.0, 0.0, 1000.0], "snow_line": [100.0, -10000.0, 10000.0],
	"snow_fade": [12.0, 0.01, 1000.0], "snow_noise": [25.0, 0.0, 1000.0],
	"snow_max_angle": [48.0, 0.0, 90.0], "snow_cover": [1.0, 0.0, 1.0],
	"wetness": [0.0, 0.0, 1.0],
}
const COEFFICIENTS := {
	"ground_cover_amount": [0.0, 1.0], "pattern_scale": [1.0, 10000.0],
	"transition_breakup": [0.0, 1.0], "macro_variation": [0.0, 1.0],
	"height_blend": [0.0, 1.0], "shore_height": [0.0, 1.0e30],
}
const BANDS := {
	"slope": ["slope_degrees", 0.0, 90.0],
	"elevation": ["rock_elevation", -1.0e30, 1.0e30],
	"far": ["far_blend", 0.0, 1.0e30],
}


static func is_record_path(path: String) -> bool:
	return path.get_base_dir() == FOLDER.trim_suffix("/") and path.ends_with(".tres") \
			and MaterialStore._project_path(path) and not path.get_file().get_basename().is_empty()


static func _valid_material(path: String) -> bool:
	return MaterialStore._material_path(path) and FileAccess.file_exists(path) \
			and ClassDB.is_parent_class(ResourceLoader.get_resource_type(path), "BaseMaterial3D")


static func valid_profile(profile: TerrainAutoMaterial) -> bool:
	if not profile or not profile.base_material:
		return false
	for slot: String in SLOTS:
		var texture := profile.get(slot + "_material") as BaseMaterial3D
		if texture and not _valid_material(texture.resource_path):
			return false
	return true


static func load_profile(path: String) -> TerrainAutoMaterial:
	if not is_record_path(path) or not FileAccess.file_exists(path) or ResourceLoader.get_resource_type(path) != TYPE_NAME:
		return null
	# Keep the external resource identity for assignments to new or existing levels.
	var profile := ResourceLoader.load(path, TYPE_NAME) as TerrainAutoMaterial
	return profile if valid_profile(profile) else null


static func _name(asset: Resource, path: String) -> String:
	return asset.resource_name if asset and not asset.resource_name.is_empty() else path.get_file().get_basename().capitalize()


static func catalog() -> Array[Dictionary]:
	var records: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(FOLDER) or not MaterialStore._project_path(FOLDER.trim_suffix("/")):
		return records
	for file: String in DirAccess.get_files_at(FOLDER):
		var path := FOLDER.path_join(file)
		var profile := load_profile(path)
		if not profile:
			continue
		var metadata := {"base": _name(profile.base_material, profile.base_material.resource_path),
				"base_path": profile.base_material.resource_path, "rock": ""}
		if profile.rock_material:
			metadata.rock = _name(profile.rock_material, profile.rock_material.resource_path)
		records.append({"name": _name(profile, path), "path": path, "metadata": metadata})
	return records


static func fields(profile: TerrainAutoMaterial) -> Dictionary:
	var details := {}
	var stored: Dictionary = profile.get("details")
	for key: String in DETAILS:
		details[key] = stored.get(key, DETAILS[key][0])
	var result := {"elevation_enabled": profile.rock_elevation_enabled, "details": details}
	for slot: String in SLOTS:
		var material := profile.get(slot + "_material") as BaseMaterial3D
		result[slot] = material.resource_path if material else ""
	for key: String in COEFFICIENTS:
		result[key] = profile.get(key)
	for key: String in BANDS:
		var band: Vector2 = profile.get(BANDS[key][0])
		result[key + "_start"] = band.x
		result[key + "_end"] = band.y
	return result


static func new_record() -> Dictionary:
	var data := fields(TerrainAutoMaterial.new())
	data.name = ""
	return {"ok": true, "type": TYPE_NAME, "path": "", "revision": "", "data": data}


static func _in_range(value: Variant, low: float, high: float) -> bool:
	return (value is float or value is int) and is_finite(value) and value >= low and value <= high


# Modify a detached draft. Never mutate the resource cached by a live terrain.
static func apply_data(profile: TerrainAutoMaterial, data: Dictionary, demo_base: BaseMaterial3D = null,
		previous_preview: TerrainAutoMaterial = null) -> String:
	if not data.get("name") is String or data.name.strip_edges().is_empty() or "\n" in data.name or "\r" in data.name:
		return "Enter a name for the Auto Material."
	var values := fields(profile)
	for key in data:
		if key != "name" and not values.has(key):
			return "Unknown Auto Material setting %s." % key
	values.merge(data, true)
	if not values.details is Dictionary:
		return "Choose valid advanced material settings."
	for key in values.details:
		if not DETAILS.has(key) or not _in_range(values.details[key], DETAILS[key][1], DETAILS[key][2]):
			return "Invalid advanced setting %s." % key
	if not values.elevation_enabled is bool:
		return "Choose whether rock elevation is enabled."
	for key: String in COEFFICIENTS:
		if not _in_range(values[key], COEFFICIENTS[key][0], COEFFICIENTS[key][1]):
			return "The %s value is outside its supported range." % key.capitalize()
	for key: String in BANDS:
		var start: Variant = values[key + "_start"]
		var end: Variant = values[key + "_end"]
		if not _in_range(start, BANDS[key][1], BANDS[key][2]) or not _in_range(end, start, BANDS[key][2]):
			return "Choose an ordered %s range within the supported limits." % key
	for slot: String in SLOTS:
		var path: Variant = values[slot]
		if not path is String or (path.is_empty() and slot == "base" and not demo_base):
			return "Choose a base texture set and valid material assignments."
		var material: BaseMaterial3D = demo_base if slot == "base" else null
		if not path.is_empty():
			# During a drag, unchanged slots have already been validated and
			# loaded by this preview. The save path always validates from disk.
			var cached := previous_preview.get(slot + "_material") as BaseMaterial3D if previous_preview else null
			if cached and cached.resource_path == path:
				material = cached
			elif _valid_material(path):
				material = ResourceLoader.load(path, "BaseMaterial3D") as BaseMaterial3D
			else:
				material = null
			if not material:
				return "Choose an existing project texture set for %s." % slot.capitalize()
		profile.set(slot + "_material", material)
	for key: String in COEFFICIENTS:
		profile.set(key, values[key])
	for key: String in BANDS:
		profile.set(BANDS[key][0], Vector2(values[key + "_start"], values[key + "_end"]))
	var details: Dictionary = profile.get("details").duplicate()
	details.merge(values.details, true)
	profile.set("details", details)
	profile.rock_elevation_enabled = values.elevation_enabled
	profile.resource_name = data.name.strip_edges()
	return ""


static func matches(profile: TerrainAutoMaterial, saved: Dictionary) -> bool:
	var original := fields(profile)
	original.name = profile.resource_name
	for key: String in original:
		if not saved.has(key):
			return false
		if key == "details":
			for option: String in DETAILS:
				if not is_equal_approx(original.details[option], saved.details[option]):
					return false
		elif original[key] is float:
			if not is_equal_approx(original[key], saved[key]):
				return false
		elif original[key] != saved[key]:
			return false
	return true


static func notify_users(path: String) -> void:
	for entry: Dictionary in TerrainCatalog.levels():
		var level: String = entry.path
		var source := FileAccess.get_file_as_string(level)
		if source.contains(path + '"'):
			Publication.notify_saved(level)
		var regions := "res://world/".path_join(level.get_file().get_basename()).path_join("regions.tscn")
		if source.contains(regions + '"') and MaterialStore._project_path(regions) and FileAccess.file_exists(regions) \
				and FileAccess.get_file_as_string(regions).contains(path + '"'):
			Publication.notify_saved(level, regions)
