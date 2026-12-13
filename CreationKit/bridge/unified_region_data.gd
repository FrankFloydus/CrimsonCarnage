extends RefCounted

# JSON is the Kit transport. Saved regions keep native materials and weather
# resources, and world X/Z outlines use the same precision as Curve3D.
const ArtCatalog := preload("art_catalog.gd")
const MaterialStore := preload("material_store.gd")
const RECORDS := &"_creation_kit_regions"
const OWNER := &"_creation_kit_region_owner"
const AREA := &"_creation_kit_region_area"
const GENERATED := &"terrain_generated_paint"
const MAX_AREAS := 128
const MAX_TEXTURES := 16
const LIMIT := 1000000.0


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
		if not cache.has(path):
			if not MaterialStore._material_path(path) or ArtCatalog.is_preview_asset(path) \
					or not FileAccess.file_exists(path) or not ClassDB.is_parent_class(ResourceLoader.get_resource_type(path), &"BaseMaterial3D"):
				return _failure("%s needs a valid project Texture Set." % label)
			var material := ResourceLoader.load(path, "BaseMaterial3D") as BaseMaterial3D
			if not material or material.resource_path != path:
				return _failure("Could not load the Texture Set for %s." % label)
			cache[path] = material
		if not _range(raw.get("density"), 0, 100) or not _range(raw.get("clustering"), 0, 100):
			return _failure("%s needs density and clustering between 0 and 100 percent." % label)
		if not _range(raw.get("slope_min"), 0, 90) or not _range(raw.get("slope_max"), raw.slope_min, 90):
			return _failure("%s needs an ordered slope range from 0 to 90 degrees." % label)
		if not _range(raw.get("height_min"), -LIMIT, LIMIT) or not _range(raw.get("height_max"), raw.height_min, LIMIT):
			return _failure("%s needs an ordered elevation range within the world limits." % label)
		var row := {"parent": int(parent), "material": path}
		for key: String in ["density", "clustering", "slope_min", "slope_max", "height_min", "height_max"]:
			row[key] = float(raw[key])
		encoded.append(row)
		var native := row.duplicate()
		native.material = cache[path]
		stored.append(native)
	return {"ok": true, "rows": encoded, "stored": stored}


# RegionStore owns the common polygon, identity, preset and path checks.
static func prepare(values: Variant, ids: Dictionary, store: Object, reading: bool) -> Dictionary:
	if not values is Array or values.size() > store.MAX_REGIONS:
		return _failure("A world can have at most %d regions." % store.MAX_REGIONS)
	var rows: Array[Dictionary] = []
	var stored: Array[Dictionary] = []
	var textures := {}
	var zones := {}
	for raw: Variant in values:
		if not raw is Dictionary:
			return _failure("Expected a region record.")
		var row := {"areas": [], "terrain_enabled": false, "seed": 0, "textures": [],
				"climate_enabled": false, "climate": "", "weather": "", "min_height": -10000.0, "max_height": 10000.0}
		for key: String in ["id", "name", "color", "points", "enabled", "priority", "falloff",
				"areas", "terrain_enabled", "seed", "textures", "climate_enabled", "climate", "weather", "min_height", "max_height"]:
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
		stored.append(native)
		if row.climate_enabled:
			for i in polygons.size() + 1:
				var footprint := row.duplicate()
				footprint.points = row.points if i == 0 else row.areas[i - 1]
				zones["%s/%d" % [row.id, i]] = footprint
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
