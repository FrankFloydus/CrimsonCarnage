extends RefCounted

# JSON is the Kit transport. Saved regions keep native materials and weather
# resources, and world X/Z outlines use the same precision as Curve3D.
const ArtCatalog := preload("art_catalog.gd")
const Directional := preload("res://scripts/world/directional_material.gd")
const MaterialStore := preload("material_store.gd")
const ObjectGeneration := preload("region_object_generation.gd")
const PublishedModels := preload("published_models.gd")
const RECORDS := &"_creation_kit_regions"
const OWNER := &"_creation_kit_region_owner"
const AREA := &"_creation_kit_region_area"
const GENERATED := &"terrain_generated_paint"
const GENERATED_OBJECTS := &"terrain_generated_objects"
const MAX_OBJECTS := 32
const MAX_AREAS := 128
const MAX_TEXTURES := 16
const LIMIT := 1000000.0
static var _object_filename := RegEx.create_from_string(r"^object_[0-9a-f]{64}\.res$")


static func texture_sets() -> Array[Dictionary]:
	var sets: Array[Dictionary] = []
	for entry: Dictionary in ArtCatalog.collect_entries():
		if entry.kind == "material" and ClassDB.is_parent_class(entry.type, &"BaseMaterial3D"):
			var path: String = entry.path
			sets.append({"path": path, "name": path.get_file().get_basename().capitalize()})
	return sets


static func _failure(reason: String) -> Dictionary:
	return {"ok": false, "error": reason}


static func _range(value: Variant, low: float, high: float) -> bool:
	return (value is float or value is int) and is_finite(value) and value >= low and value <= high


static func _integer(value: Variant, low: int, high: int) -> bool:
	return _range(value, low, high) and value == int(value)


static func _points(polygon: PackedVector2Array) -> Array:
	var result := []
	for p in polygon:
		result.append([p.x, p.y])
	return result


static func _path(resource: Variant) -> Variant:
	if resource == null:
		return ""
	if resource is Resource and not resource.is_built_in() and not resource.resource_path.is_empty():
		return resource.resource_path
	return null


static func _material(path: String, cache: Dictionary) -> BaseMaterial3D:
	if not cache.has(path):
		if not MaterialStore._material_path(path) or ArtCatalog.is_preview_asset(path) \
				or not FileAccess.file_exists(path) or not ClassDB.is_parent_class(ResourceLoader.get_resource_type(path), &"BaseMaterial3D"):
			return null
		var material := ResourceLoader.load(path, "BaseMaterial3D") as BaseMaterial3D
		if not material or material.resource_path != path:
			return null
		cache[path] = material
	return cache[path]


# Advanced records are optional. Never inject defaults when opening legacy maps.
static func _conditions(raw: Dictionary, row: Dictionary, label: String, cache: Dictionary) -> String:
	for key: String in ["rule_id","conditions","influences","distribution"]:
		if raw.has(key):
			row[key] = raw[key]
	var pending := [row.get("conditions",[]),row.get("influences",[])]
	var remaining := 256
	while not pending.is_empty():
		var terms: Variant = pending.pop_back()
		if not terms is Array or terms.size() > remaining:
			return label + ": invalid or excessive condition list."
		remaining -= terms.size()
		for term: Variant in terms:
			if not term is Dictionary or not term.get("args",{}) is Dictionary:
				return label + ": invalid condition parameters."
			if term.has("items"):
				pending.append(term.items)
			if term.get("function") == "GetLandscapeTextureWeight":
				var path: Variant = term.get("args",{}).get("texture")
				if not path is String or not _material(path,cache):
					return label + ": choose a valid Texture Set in Conditions."
	return ""


static func _textures(title: String, values: Variant, reading: bool, cache: Dictionary) -> Dictionary:
	if not values is Array or values.size() > MAX_TEXTURES:
		return _failure("%s can have at most %d Texture Sets." % [title, MAX_TEXTURES])
	var encoded: Array[Dictionary] = []
	var stored: Array[Dictionary] = []
	for raw: Variant in values:
		var label := "%s, texture %d" % [title, encoded.size() + 1]
		if not raw is Dictionary:
			return _failure("Invalid Texture Set entry in %s." % title)
		var parent: Variant = raw.get("parent")
		if not _integer(parent, -1, encoded.size() - 1) or (parent >= 0 and encoded[int(parent)].parent != -1):
			return _failure("%s needs an earlier parent texture or no parent." % label)
		var path: Variant = _path(raw.get("material")) if reading else raw.get("material")
		if not path is String or path.is_empty():
			return _failure("%s needs a saved Texture Set." % label)
		if not _material(path, cache):
			return _failure("%s needs a valid project Texture Set." % label)
		if not _range(raw.get("density"), 0, 100) or not _range(raw.get("clustering"), 0, 100):
			return _failure("%s needs density and clustering between 0 and 100 percent." % label)
		if not _range(raw.get("slope_min"), 0, 90) or not _range(raw.get("slope_max"), raw.slope_min, 90):
			return _failure("%s needs an ordered slope range from 0 to 90 degrees." % label)
		if not _range(raw.get("height_min"), -LIMIT, LIMIT) or not _range(raw.get("height_max"), raw.height_min, LIMIT):
			return _failure("%s needs an ordered elevation range within the world limits." % label)
		var row := {"parent": int(parent), "material": path}
		for key: String in ["density", "clustering", "slope_min", "slope_max", "height_min", "height_max"]:
			row[key] = float(raw[key])
		for key: String in ["slope_falloff", "height_falloff"]:
			if raw.has(key):
				if not _range(raw[key], 0.0, INF):
					return _failure("%s needs a finite, non-negative %s." % [label, key.replace("_", " ")])
				row[key] = float(raw[key])
		for key: String in ["slope_falloff_mode", "height_falloff_mode"]:
			if raw.has(key):
				if not raw[key] is String or raw[key] not in ["inside", "centered", "outside"]:
					return _failure("%s needs Inside, Centered or Outside for %s." % [label, key.replace("_", " ")])
				row[key] = raw[key]
		if raw.has("edge_softness"):
			if not _range(raw.edge_softness, 0.0, 10.0):
				return _failure("%s needs Edge Softness between 0 and 10 metres." % label)
			row.edge_softness = float(raw.edge_softness)
		var issue := _conditions(raw, row, label, cache)
		if not issue.is_empty():
			return _failure(issue)
		encoded.append(row)
		var native := row.duplicate()
		native.material = cache[path]
		stored.append(native)
	return {"ok": true, "rows": encoded, "stored": stored}


# Numeric fields are [default, minimum, maximum]. The same constraints apply
# to drafts over JSON and to native resources reopened from a saved scene.
const OBJECT_FIELDS := {
	"ground_radius": [1.0, 0.1, 64.0], "radius": [4.0, 0.1, 128.0], "parent_radius": [6.0, 0.1, 256.0],
	"density": [30.0, 0.0, 100.0], "clustering": [0.0, 0.0, 100.0],
	"slope_min": [0.0, 0.0, 90.0], "slope_max": [90.0, 0.0, 90.0],
	"height_min": [-LIMIT, -LIMIT, LIMIT], "height_max": [LIMIT, -LIMIT, LIMIT],
	"yaw": [180.0, 0.0, 180.0], "scale_variance": [15.0, 0.0, 90.0],
	"sink": [0.0, -50.0, 50.0], "sink_variance": [0.0, 0.0, 50.0],
}


static func prepare_objects(title: String, values: Variant, reading := false, models: Dictionary = {}, textures: Dictionary = {}) -> Dictionary:
	if not values is Array or values.size() > MAX_OBJECTS:
		return _failure("%s can have at most %d object rules." % [title, MAX_OBJECTS])
	var encoded: Array[Dictionary] = []
	var stored: Array[Dictionary] = []
	for raw: Variant in values:
		var label := "%s, object %d" % [title, encoded.size() + 1]
		if not raw is Dictionary:
			return _failure("Invalid object rule in %s." % title)
		var parent: Variant = raw.get("parent", -1)
		if not _integer(parent, -1, encoded.size() - 1):
			return _failure("%s needs an earlier parent object or no parent." % label)
		var asset: Variant = _path(raw.get("asset")) if reading else raw.get("asset")
		if not asset is String or asset.is_empty():
			return _failure("Choose a published model for %s." % label)
		if not models.has(asset):
			if PublishedModels.entry_type(asset).is_empty():
				return _failure("%s needs a model from the project's published models." % label)
			var model := ResourceLoader.load(asset)
			if not _valid_asset(model, asset):
				return _failure("Could not load the published model for %s." % label)
			models[asset] = model
		var row := {"asset": asset, "parent": int(parent), "align": raw.get("align", false), "enabled": raw.get("enabled", true)}
		if not row.align is bool or not row.enabled is bool:
			return _failure("%s needs valid enabled and alignment settings." % label)
		for key: String in OBJECT_FIELDS:
			var field: Array = OBJECT_FIELDS[key]
			var value: Variant = raw.get(key, field[0])
			if not _range(value, field[1], field[2]):
				return _failure("%s needs %s between %s and %s." % [label, key.replace("_", " "), field[1], field[2]])
			row[key] = float(value)
		var ground_issue := ObjectGeneration.Scatter.ground_error(raw)
		if not ground_issue.is_empty():
			return _failure("%s. %s" % [label, ground_issue])
		# Omit absent controls to preserve the shape of legacy records.
		for key: String in ObjectGeneration.GROUND_FIELDS:
			if raw.has(key):
				row[key] = float(raw[key])
		if row.slope_min > row.slope_max or row.height_min > row.height_max:
			return _failure("%s needs ordered slope and elevation ranges." % label)
		for key: String in ["surface", "ground"]:
			var path: Variant = _path(raw.get(key)) if reading else raw.get(key, "")
			if not path is String or (not path.is_empty() and not _material(path, textures)):
				return _failure("%s needs a valid Texture Set for %s." % [label, key])
			row[key] = path
		if raw.has("directional_material"):
			if not raw.directional_material is Dictionary:
				return _failure(label + ": invalid directional material.")
			var settings: Dictionary = raw.directional_material.duplicate()
			if reading:
				settings.texture_set = _path(settings.get("texture_set"))
			if not settings.get("texture_set") is String or not _material(settings.texture_set, textures):
				return _failure(label + ": choose a valid directional Texture Set.")
			var reason := Directional.validate(settings)
			if not reason.is_empty():
				return _failure(label + ": " + reason)
			row.directional_material = settings
		var issue := _conditions(raw, row, label, textures)
		if not issue.is_empty():
			return _failure(issue)
		encoded.append(row)
		var native := row.duplicate()
		native.asset = models[asset]
		native.surface = textures.get(row.surface)
		native.ground = textures.get(row.ground)
		if row.has("directional_material"):
			native.directional_material = row.directional_material.duplicate()
			native.directional_material.texture_set = textures[row.directional_material.texture_set]
		stored.append(native)
	return {"ok": true, "rows": encoded, "stored": stored}


# RegionStore owns the common polygon, identity, preset and path checks.
static func prepare(values: Variant, ids: Dictionary, store: Object, reading: bool) -> Dictionary:
	if not values is Array or values.size() > store.MAX_REGIONS:
		return _failure("A world can have at most %d regions." % store.MAX_REGIONS)
	var rows: Array[Dictionary] = []
	var stored: Array[Dictionary] = []
	var textures := {}
	var models := {}
	var zones := {}
	for raw: Variant in values:
		if not raw is Dictionary:
			return _failure("Expected a region record.")
		var row := {"areas": [], "terrain_enabled": false, "seed": 0, "textures": [],
				"objects_enabled": false, "objects": [],
				"climate_enabled": false, "climate": "", "weather": "", "min_height": -10000.0, "max_height": 10000.0}
		for key: String in ["id", "name", "color", "points", "enabled", "priority", "falloff",
				"areas", "terrain_enabled", "seed", "textures", "objects_enabled", "objects", "climate_enabled", "climate", "weather", "min_height", "max_height"]:
			if raw.has(key):
				row[key] = raw[key]
		if reading:
			if not row.get("points") is PackedVector2Array:
				return _failure("A saved region is missing its X/Z boundary.")
			row.points = _points(row.points)
			row.climate = _path(raw.get("climate"))
			row.weather = _path(raw.get("weather"))
		var shape: Dictionary = store._validate(row, ids, false, true)
		if not shape.ok:
			return shape
		var title: String = row.name
		if not row.has("color") or not row.get("enabled") is bool or not row.terrain_enabled is bool or not row.climate_enabled is bool:
			return _failure("%s needs a map color and valid enabled settings." % title)
		if not _integer(row.seed, -2147483648, 2147483647):
			return _failure("%s needs a signed 32-bit integer seed." % title)
		if not row.areas is Array or row.areas.size() >= MAX_AREAS:
			return _failure("%s can contain up to %d areas including its first outline." % [title, MAX_AREAS])
		# Optional editor grouping over the existing flat polygon order. Keep
		# zone indices, source geometry and runtime paint inputs unchanged.
		if raw.has("area_groups"):
			var remaining: int = row.areas.size() + 1
			var groups: Array[int] = []
			if not raw.area_groups is Array or raw.area_groups.size() > remaining:
				return _failure("%s needs one polygon count per area." % title)
			for count: Variant in raw.area_groups:
				if not _integer(count, 1, remaining):
					return _failure("%s has an invalid polygon count for area %d." % [title, groups.size() + 1])
				groups.append(int(count))
				remaining -= int(count)
			if remaining != 0:
				return _failure("%s needs an area for every polygon." % title)
			# One polygon per area is the original format.
			if groups.size() < row.areas.size() + 1:
				row.area_groups = groups
		var polygons: Array[PackedVector2Array] = []
		var encoded_areas := []
		for area: Variant in row.areas:
			if reading and not area is PackedVector2Array:
				return _failure("%s has a damaged area boundary." % title)
			var polygon: PackedVector2Array = store._polygon(_points(area) if reading else area)
			if polygon.is_empty():
				return _failure("%s needs a simple polygon for area %d." % [title, polygons.size() + 2])
			polygons.append(polygon)
			encoded_areas.append(_points(polygon))
		if not _range(row.min_height, -LIMIT, LIMIT) or not _range(row.max_height, -LIMIT, LIMIT) \
				or Vector2(row.min_height, row.max_height).x >= Vector2(row.min_height, row.max_height).y:
			return _failure("%s needs a climate ceiling above its floor." % title)
		var climate: Dictionary = store._preset(row.climate, "DynamicSkyClimate")
		var weather: Dictionary = store._preset(row.weather, "DynamicSkyWeather")
		if not climate.ok or not weather.ok or (row.climate_enabled and not climate.asset and not weather.asset):
			return _failure("%s needs a valid climate or weather preset for its climate settings." % title)
		var palette := _textures(title, row.textures, reading, textures)
		if not palette.ok:
			return palette
		if row.terrain_enabled and palette.rows.is_empty():
			return _failure("Add at least one Texture Set or turn off landscape generation for %s." % title)
		if not row.objects_enabled is bool:
			return _failure("%s needs a valid object generation setting." % title)
		var objects := prepare_objects(title, row.objects, reading, models, textures)
		if not objects.ok:
			return objects
		if row.objects_enabled and objects.rows.is_empty():
			return _failure("Add at least one object or turn off object generation for %s." % title)
		row.objects = objects.rows
		row.priority = int(row.priority)
		row.seed = int(row.seed)
		row.falloff = float(row.falloff)
		row.min_height = float(row.min_height)
		row.max_height = float(row.max_height)
		row.points = _points(shape.polygon)
		row.areas = encoded_areas
		row.textures = palette.rows
		rows.append(row)
		var native := row.duplicate()
		native.points = shape.polygon
		native.areas = polygons
		native.climate = climate.asset
		native.weather = weather.asset
		native.textures = palette.stored
		native.objects = objects.stored
		stored.append(native)
		if row.climate_enabled:
			for i in polygons.size() + 1:
				var footprint := row.duplicate()
				footprint.points = row.points if i == 0 else row.areas[i - 1]
				zones["%s/%d" % [row.id, i]] = footprint
	for i in rows.size():
		for channel: String in ["textures","objects"]:
			var rules: Array = rows[i][channel]
			var ids_seen := {}
			for j in rules.size():
				var rule: Dictionary = rules[j]
				var label := "%s, %s %d: " % [rows[i].name,channel,j + 1]
				if rule.has("rule_id"):
					if not rule.rule_id is String or rule.rule_id.is_empty() or ids_seen.has(rule.rule_id):
						return _failure(label + "invalid or duplicate rule ID.")
					ids_seen[rule.rule_id] = true
				if rule.has("conditions") or rule.has("influences") or rule.has("distribution"):
					var compiled: Dictionary = ClassDB.class_call_static("StreamingWorld","region_condition_plan", rows,i,j,channel=="objects",Rect2(0,0,1,1),{},{})
					if not compiled.ok:
						return _failure(label + compiled.error)
	return {"ok": true, "rows": rows, "stored": stored, "zones": zones}


static func verify_zone(zone: DynamicSkyWeatherZone, record: Dictionary, expected: Dictionary) -> bool:
	var owner: Variant = zone.get_meta(OWNER, "")
	var area: Variant = zone.get_meta(AREA, -1)
	if not owner is String or not area is int or area < 0:
		return false
	var key := "%s/%d" % [owner, area]
	if not expected.has(key):
		return false
	var data: Dictionary = expected[key]
	for field: String in record:
		if not same(record[field], data.get(field)):
			return false
	return record.has("color") and expected.erase(key)


static func same(a: Variant, b: Variant) -> bool:
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size():
			return false
		for field: Variant in a:
			if not b.has(field) or not same(a[field], b[field]):
				return false
		return true
	if a is Array and b is Array:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not same(a[i], b[i]):
				return false
		return true
	if a is float and b is float:
		return is_equal_approx(a, b)
	return typeof(a) == typeof(b) and a == b


static func generated_paths(level: String, paint: Variant) -> Dictionary:
	if not paint is Dictionary:
		return _failure("Invalid generated landscape references.")
	var world := level.get_file().get_basename()
	var folder := "res://world/%s/generated" % world
	var storage := "res://data/landscape/%s/" % world
	var paths := {}
	for key: Variant in paint:
		var resource := paint[key] as Resource
		if not key is String or not key.begins_with(storage) or not MaterialStore._project_path(key) \
				or not resource or resource.get_script() != null or resource.is_built_in() \
				or resource.resource_path.get_base_dir() != folder or resource.resource_path.get_extension() != "res" \
				or not MaterialStore._project_path(resource.resource_path) or not FileAccess.file_exists(resource.resource_path):
			return _failure("A generated landscape resource is missing or belongs to a different world.")
		paths[key] = resource.resource_path
	return {"ok": true, "paths": paths}


static func _valid_asset(asset: Variant, path: String) -> bool:
	return (asset is FoliageType or asset is PackedScene or asset is Mesh) and asset.resource_path == path


static func _valid_transforms(transforms: Variant) -> bool:
	if not transforms is Array or transforms.is_empty():
		return false
	for pose: Variant in transforms:
		if not pose is Transform3D or not pose.is_finite() or not (pose.basis.determinant() > 0):
			return false
	return true


# Bind only explicitly published models. Scene, Mesh and FoliageType resources
# stay external to this batch, shared across every instance and partition.
static func object_resource(batches: Dictionary, coatings := {}) -> Resource:
	if batches.is_empty():
		return null
	var assets := {}
	for path: Variant in batches:
		if not path is String or PublishedModels.entry_type(path).is_empty() or not _valid_transforms(batches[path]):
			return null
		var asset := ResourceLoader.load(path)
		if not _valid_asset(asset, path):
			return null
		assets[path] = asset
	var resource := Resource.new()
	resource.set_meta(&"object_batches", batches)
	resource.set_meta(&"object_assets", assets)
	if not coatings.is_empty():
		resource.set_meta(&"object_coatings", coatings)
	return resource


static func valid_object_resource(resource: Resource) -> bool:
	if not resource or resource.get_script() != null or resource.get_class() != "Resource":
		return false
	var batches: Variant = resource.get_meta(&"object_batches", false)
	var assets: Variant = resource.get_meta(&"object_assets", false)
	if not batches is Dictionary or not assets is Dictionary or batches.is_empty() or batches.size() != assets.size():
		return false
	var coatings: Variant = resource.get_meta(&"object_coatings", {})
	if not coatings is Dictionary:
		return false
	for path: Variant in coatings:
		if not batches.get(path) is Array or not coatings[path] is Array:
			return false
		var end := 0
		for run: Variant in coatings[path]:
			if not run is Dictionary or not run.get("start") is int or not run.get("count") is int \
					or run.start < end or run.count <= 0 or run.count > batches[path].size() - run.start \
					or not run.get("settings") is Dictionary or not Directional.validate(run.settings).is_empty():
				return false
			end = run.start + run.count
	for path: Variant in batches:
		if not path is String or not _valid_asset(assets.get(path), path) or PublishedModels.entry_type(path).is_empty():
			return false
		if not _valid_transforms(batches[path]):
			return false
	return true


static func valid_object_path(level: String, path: String) -> bool:
	var folder := "res://world/%s/generated" % level.get_file().get_basename()
	return path.get_base_dir() == folder and _object_filename.search(path.get_file()) != null \
			and MaterialStore._project_path(path) and FileAccess.file_exists(path)


static func generated_object_paths(level: String, objects: Variant) -> Dictionary:
	if not objects is Dictionary:
		return _failure("Invalid generated object references.")
	var storage := "res://data/landscape/%s/" % level.get_file().get_basename()
	var paths := {}
	for key: Variant in objects:
		var resource := objects[key] as Resource
		if not key is String or not key.begins_with(storage) or not MaterialStore._project_path(key) \
				or not resource or resource.is_built_in() or not valid_object_path(level, resource.resource_path) \
				or not valid_object_resource(resource):
			return _failure("A generated object resource is invalid, missing or belongs to a different world.")
		paths[key] = resource.resource_path
	return {"ok": true, "paths": paths}
