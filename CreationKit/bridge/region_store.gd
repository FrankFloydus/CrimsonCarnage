extends SceneTree

const CONTENT_BRIDGE := preload("content_bridge.gd")
const PRESETS := "res://addons/dynamic_sky/presets/"
const LEVELS := {
	"res://scenes/levels/desert_dunes.tscn": {
		"name": "Desert Dunes",
		"regions": "res://scenes/levels/desert_dunes_regions.tscn",
	},
}
const MAP_NAME := &"ClimateRegions"
const CELL_NAMES := &"_creation_kit_cell_names"
const STAGING := "res://.godot/creation_kit"
const MAX_REGIONS := 128
const MAX_VERTICES := 512
const MAX_EXPORTED_CELLS := 16_384
const MAX_CELL_NAME := 128
const MAX_METRES := 1_000_000.0
const MIN_EDGE_SQUARED := 0.0001


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2:
		printerr("Usage: region_store.gd -- <request.json> <response.json>")
		quit(2)
		return
	var response := _dispatch(JSON.parse_string(FileAccess.get_file_as_string(args[0])))
	var file := FileAccess.open(args[1], FileAccess.WRITE)
	if file == null:
		printerr("Cannot open the Creation Kit region response file.")
		quit(2)
		return
	file.store_string(JSON.stringify(response))
	file.close()
	quit(0 if response.ok else 1)


func _dispatch(request: Variant) -> Dictionary:
	if not request is Dictionary:
		return _failure("Expected a JSON region request object.")
	if request.get("action") == "catalog":
		var available: Array[Dictionary] = []
		for path: String in LEVELS:
			if FileAccess.file_exists(path) and _is_project_file(path):
				available.append({"name": LEVELS[path].name, "path": path})
		return {"ok": true, "levels": available}
	var level: Variant = request.get("level")
	if not level is String or not LEVELS.has(level) or not _is_project_file(level) or not FileAccess.file_exists(level):
		return _failure("Choose a level that supports climate regions.")
	var path: String = LEVELS[level].regions
	if not _is_project_file(path):
		return _failure("The region map is outside its expected project folder.")
	var response: Dictionary
	match request.get("action"):
		"read":
			response = _read(level, path)
		"save":
			response = _save(level, path, request.get("revision"), request.get("regions"))
		"rename_cell":
			var grid := _grid(level)
			response = _rename_cell(level, path, request, grid)
			if response.ok:
				response["grid"] = grid
			return response
		_:
			return _failure("Unknown Creation Kit region action.")
	if response.ok:
		response["grid"] = _grid(level)
	return response


func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}


func _is_project_file(path: String) -> bool:
	if not path.begins_with("res://") or path != path.simplify_path():
		return false
	var directory := DirAccess.open("res://")
	if directory == null:
		return false
	var current := ""
	for part in path.trim_prefix("res://").split("/"):
		if part.is_empty() or part.begins_with(".") or part.ends_with(".") or part.ends_with(" ") or part != part.validate_filename():
			return false
		current = current.path_join(part)
		if directory.is_link(current):
			return false
	return true


func _grid(level_path: String) -> Dictionary:
	var scene := ResourceLoader.load(level_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if scene == null:
		return {}
	# Keep the world off-tree so reading Cell View cannot trigger streaming or run the level.
	var level := scene.instantiate()
	if level == null:
		return {}
	var world := level as StreamingWorld
	if world == null:
		var worlds := level.find_children("*", "StreamingWorld", true, false)
		if worlds.size() == 1:
			world = worlds[0] as StreamingWorld
	var grid := _grid_for_world(world) if world != null else {}
	level.free()
	return grid


func _grid_for_world(world: StreamingWorld) -> Dictionary:
	var pose := Transform3D.IDENTITY
	var ancestor: Node3D = world
	while ancestor != null:
		pose = ancestor.transform * pose
		if ancestor.is_set_as_top_level():
			break
		ancestor = ancestor.get_parent() as Node3D
	if not pose.is_finite() or not pose.basis.is_equal_approx(Basis.IDENTITY):
		return {}
	var result := {
		"origin": [pose.origin.x, pose.origin.z],
		"extent": [world.world_size.x, world.world_size.y],
		"cell_size": world.cell_size,
	}
	var world_cells := world.get_cell_count()
	if world_cells.x * world_cells.y <= MAX_EXPORTED_CELLS:
		result["authored_cells"] = _authored_cells(world, world_cells)
	return result


func _authored_cells(world: StreamingWorld, world_cells: Vector2i) -> Array:
	var terrain: Terrain
	for child: Node in world.get_children():
		if child is Terrain and child.get_cell_size() == world.cell_size:
			terrain = child
			break
	var authored_placeholders: Dictionary = {}
	var placeholder_root := world.get_node_or_null("TerrainCells")
	if placeholder_root != null:
		for child: Node in placeholder_root.get_children():
			var coordinate: Variant = child.get_meta("streaming_cell", null)
			if coordinate is Vector2i and child.get_scene_instance_load_placeholder():
				authored_placeholders[coordinate] = true
	var cells: Array = []
	for z in world_cells.y:
		for x in world_cells.x:
			var cell := Vector2i(x, z)
			var baked := terrain != null and terrain.has_terrain_component(cell) and FileAccess.file_exists(terrain.get_cell_scene_path(cell))
			if baked or authored_placeholders.has(cell) or world.has_test_cell(cell):
				cells.append([x, z])
	return cells


func _read(level: String, path: String) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": true, "level": level, "path": path, "revision": "", "regions": [], "cell_names": []}
	var revision := FileAccess.get_sha256(path)
	var scene := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if scene == null or revision.is_empty():
		return _failure("Godot could not load the saved region map.")
	var map := scene.instantiate() as Node3D
	if map == null:
		return _failure("The saved region map is missing its Node3D root.")
	var extracted := _read_regions(map)
	var names := _read_cell_names(map.get_meta(CELL_NAMES, {}))
	map.free()
	if not extracted.ok:
		return extracted
	if not names.ok:
		return names
	if FileAccess.get_sha256(path) != revision:
		return _failure("The region map changed while loading. Reload it and try again.")
	return {"ok": true, "level": level, "path": path, "revision": revision, "regions": extracted.regions, "cell_names": names.cells}


func _read_cell_names(metadata: Variant) -> Dictionary:
	if not metadata is Dictionary or metadata.size() > MAX_EXPORTED_CELLS:
		return _failure("The saved cell names are invalid.")
	var cells: Array[Dictionary] = []
	for cell: Variant in metadata:
		var title: Variant = metadata[cell]
		if not cell is Vector2i or cell.x < 0 or cell.y < 0 or not _is_cell_name(title) or title.strip_edges().is_empty():
			return _failure("The saved cell names contain an invalid coordinate or name.")
		cells.append({"x": cell.x, "z": cell.y, "name": title})
	return {"ok": true, "cells": cells}


func _is_cell_name(value: Variant) -> bool:
	return value is String and value.length() <= MAX_CELL_NAME and not value.contains("\n") and not value.contains("\r")


func _is_cell_axis(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and value >= 0 and value <= 2_147_483_647 and value == floorf(value)


func _read_regions(map: Node3D) -> Dictionary:
	if map.get_class() != "Node3D" or map.name != MAP_NAME or map.get_script() != null or map.get_meta("_creation_kit_region_map", false) != true or not map.transform.is_equal_approx(Transform3D.IDENTITY) or map.get_child_count() > MAX_REGIONS:
		return _failure("The saved scene is not an editable Creation Kit region map.")
	var records: Array[Dictionary] = []
	var ids: Dictionary = {}
	for child: Node in map.get_children():
		var zone := child as DynamicSkyWeatherZone
		if zone == null or zone.get_class() != "DynamicSkyWeatherZone" or zone.get_script() != null or zone.region_mode != DynamicSkyWeatherZone.SPLINE or zone.region != null or not zone.transform.is_equal_approx(Transform3D.IDENTITY):
			return _failure("The saved map contains an unsupported zone shape or transform.")
		var footprint := zone.spline_path as Path3D
		if footprint == null or footprint.get_parent() != zone or zone.get_child_count() != 1 or footprint.get_child_count() != 0 or footprint.get_script() != null or not footprint.transform.is_equal_approx(Transform3D.IDENTITY):
			return _failure("Each saved zone must use a single untransformed child footprint.")
		var curve := footprint.curve
		if curve == null or not curve.closed or curve.point_count < 3 or curve.point_count > MAX_VERTICES:
			return _failure("The saved map contains an invalid footprint.")
		var points: Array = []
		for index in curve.point_count:
			var position := curve.get_point_position(index)
			if not is_zero_approx(position.y) or not curve.get_point_in(index).is_zero_approx() or not curve.get_point_out(index).is_zero_approx() or not is_zero_approx(curve.get_point_tilt(index)):
				return _failure("Creation Kit regions require a straight polygon on the X/Z plane.")
			points.append([position.x, position.z])
		var row := {
			"id": zone.get_meta("_creation_kit_region_id", ""),
			"name": zone.get_meta("_creation_kit_region_name", String(zone.name)),
			"climate": zone.climate.resource_path if zone.climate else "",
			"weather": zone.weather.resource_path if zone.weather else "",
			"points": points,
			"min_height": zone.spline_height_range.x,
			"max_height": zone.spline_height_range.y,
			"falloff": zone.falloff,
			"priority": zone.priority,
			"enabled": zone.enabled,
		}
		var validation := _validate(row, ids)
		if not validation.ok:
			return validation
		records.append(row)
	return {"ok": true, "regions": records}


func _save(level: String, path: String, revision: Variant, records: Variant) -> Dictionary:
	if not revision is String or not records is Array or records.size() > MAX_REGIONS:
		return _failure("Saving requires a revision and at most %d regions." % MAX_REGIONS)
	var previous := _read(level, path)
	if not previous.ok:
		return previous
	if previous.revision != revision:
		return _failure("The region map has changed on disk. Reload it before saving.")
	return _save_map(level, path, revision, records, previous.cell_names)


func _rename_cell(level: String, path: String, request: Dictionary, grid: Dictionary) -> Dictionary:
	var revision: Variant = request.get("revision")
	var x: Variant = request.get("x")
	var z: Variant = request.get("z")
	var name: Variant = request.get("name")
	if not revision is String or not _is_cell_axis(x) or not _is_cell_axis(z) or not _is_cell_name(name):
		return _failure("Choose a cell and enter a single-line name of at most %d characters." % MAX_CELL_NAME)
	var coordinate := [int(x), int(z)]
	if coordinate not in grid.get("authored_cells", []):
		return _failure("Only an authored streaming cell can be named.")
	var current := _read(level, path)
	if not current.ok:
		return current
	if current.revision != revision:
		return _failure("The level's region or cell records have changed on disk. Reload them before renaming.")
	var names: Array = current.cell_names
	for index in names.size():
		if names[index].x == coordinate[0] and names[index].z == coordinate[1]:
			names.remove_at(index)
			break
	var title: String = name.strip_edges()
	if not title.is_empty():
		names.append({"x": coordinate[0], "z": coordinate[1], "name": title})
	return _save_map(level, path, revision, current.regions, names)


func _save_map(level: String, path: String, revision: String, records: Array, cell_names: Array) -> Dictionary:
	var map := Node3D.new()
	map.name = MAP_NAME
	map.set_meta("_creation_kit_region_map", true)
	if not cell_names.is_empty():
		var names := {}
		for cell: Dictionary in cell_names:
			names[Vector2i(cell.x, cell.z)] = cell.name
		map.set_meta(CELL_NAMES, names)
	var ids: Dictionary = {}
	for record: Variant in records:
		var validated := _validate(record, ids)
		if not validated.ok:
			map.free()
			return validated
		_add_zone(map, record, validated)
	var scene := PackedScene.new()
	var error := scene.pack(map)
	map.free()
	if error != OK:
		return _failure("Godot could not pack the region map: %s" % error_string(error))
	var directory := DirAccess.open("res://")
	if directory == null or directory.is_link(".godot") or directory.is_link(".godot/creation_kit") or DirAccess.make_dir_recursive_absolute(STAGING) != OK:
		return _failure("The Creation Kit staging directory is unavailable.")
	var staged := STAGING.path_join(Crypto.new().generate_random_bytes(12).hex_encode() + ".tscn")
	error = ResourceSaver.save(scene, staged)
	if error == OK:
		error = ResourceSaver.set_uid(staged, _scene_uid(path))
	if error != OK:
		if FileAccess.file_exists(staged):
			DirAccess.remove_absolute(staged)
		return _failure("Godot could not serialize the region map: %s" % error_string(error))
	var response := _read(level, staged)
	if not response.ok:
		DirAccess.remove_absolute(staged)
		return response
	var commit_error := _commit(staged, path, revision)
	if not commit_error.is_empty():
		DirAccess.remove_absolute(staged)
		return _failure(commit_error)
	response.path = path
	return response


func _validate(record: Variant, ids: Dictionary) -> Dictionary:
	if not record is Dictionary:
		return _failure("Expected a region record object.")
	var id: Variant = record.get("id")
	var title: Variant = record.get("name")
	if not id is String or RegEx.create_from_string("^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$").search(id) == null or ids.has(id.to_lower()):
		return _failure("Each region needs a unique identifier.")
	if not title is String or title.strip_edges().is_empty() or title.length() > 128 or title.contains("\n") or title.contains("\r"):
		return _failure("Enter a single-line region name of up to 128 characters.")
	var lower: Variant = record.get("min_height")
	var upper: Variant = record.get("max_height")
	var falloff: Variant = record.get("falloff")
	if not _metres(lower) or not _metres(upper) or Vector2(lower, upper).x >= Vector2(lower, upper).y:
		return _failure("%s needs a ceiling above the floor within the supported elevation range." % title)
	if not _metres(falloff) or falloff < 0.0:
		return _failure("%s needs a nonnegative falloff within the supported distance range." % title)
	var priority: Variant = record.get("priority")
	if not (priority is int or priority is float) or not is_finite(float(priority)) or priority < -2_147_483_648 or priority > 2_147_483_647 or priority != int(priority) or not record.get("enabled") is bool:
		return _failure("%s needs a whole-number priority and an enabled setting." % title)
	var climate := _preset(record.get("climate"), "DynamicSkyClimate")
	var weather := _preset(record.get("weather"), "DynamicSkyWeather")
	if not climate.ok or not weather.ok or (climate.asset == null and weather.asset == null):
		return _failure("%s needs a valid climate, a valid weather preset, or both." % title)
	var polygon := _polygon(record.get("points"))
	if polygon.is_empty():
		return _failure("%s needs a simple polygon with 3 to %d distinct points and no crossing or overlapping edges." % [title, MAX_VERTICES])
	ids[id.to_lower()] = true
	return {"ok": true, "climate": climate.asset, "weather": weather.asset, "polygon": polygon}


func _metres(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and absf(value) <= MAX_METRES


func _preset(path: Variant, kind: String) -> Dictionary:
	if path == "":
		return {"ok": true, "asset": null}
	if not path is String or not path.begins_with(PRESETS) or not path.ends_with(".tres") or not _is_project_file(path) or not ResourceLoader.exists(path):
		return {"ok": false}
	var asset := ResourceLoader.load(path)
	return {"ok": asset != null and asset.get_class() == kind, "asset": asset}


func _polygon(values: Variant) -> PackedVector2Array:
	if not values is Array or values.size() < 3 or values.size() > MAX_VERTICES:
		return PackedVector2Array()
	var points := PackedVector2Array()
	for coordinates: Variant in values:
		if not coordinates is Array or coordinates.size() != 2 or not _metres(coordinates[0]) or not _metres(coordinates[1]):
			return PackedVector2Array()
		points.append(Vector2(coordinates[0], coordinates[1]))
	if Geometry2D.triangulate_polygon(points).is_empty():
		return PackedVector2Array()
	var count := points.size()
	for first in count:
		var a := points[first]
		var b := points[(first + 1) % count]
		if a.distance_squared_to(b) < MIN_EDGE_SQUARED:
			return PackedVector2Array()
		var c := points[(first + 2) % count]
		if Geometry2D.get_closest_point_to_segment(c, a, b).distance_squared_to(c) < MIN_EDGE_SQUARED or Geometry2D.get_closest_point_to_segment(a, b, c).distance_squared_to(a) < MIN_EDGE_SQUARED:
			return PackedVector2Array()
		var bounds := Rect2(a, Vector2.ZERO).expand(b)
		for second in range(first + 2, count - int(first == 0)):
			c = points[second]
			var d := points[(second + 1) % count]
			if not bounds.grow(0.01).intersects(Rect2(c, Vector2.ZERO).expand(d), true):
				continue
			if Geometry2D.segment_intersects_segment(a, b, c, d) != null or Geometry2D.get_closest_point_to_segment(a, c, d).distance_squared_to(a) < MIN_EDGE_SQUARED or Geometry2D.get_closest_point_to_segment(b, c, d).distance_squared_to(b) < MIN_EDGE_SQUARED or Geometry2D.get_closest_point_to_segment(c, a, b).distance_squared_to(c) < MIN_EDGE_SQUARED or Geometry2D.get_closest_point_to_segment(d, a, b).distance_squared_to(d) < MIN_EDGE_SQUARED:
				return PackedVector2Array()
	return points


func _add_zone(map: Node3D, record: Dictionary, validated: Dictionary) -> void:
	var zone := DynamicSkyWeatherZone.new()
	zone.name = String(record.name).validate_node_name()
	map.add_child(zone, true)
	zone.owner = map
	zone.set_meta("_creation_kit_region_id", record.id)
	zone.set_meta("_creation_kit_region_name", record.name)
	zone.climate = validated.climate
	zone.weather = validated.weather
	zone.region_mode = DynamicSkyWeatherZone.SPLINE
	zone.spline_height_range = Vector2(record.min_height, record.max_height)
	zone.falloff = record.falloff
	zone.priority = int(record.priority)
	zone.enabled = record.enabled
	var footprint := Path3D.new()
	footprint.name = &"Footprint"
	var curve := Curve3D.new()
	for point: Vector2 in validated.polygon:
		curve.add_point(Vector3(point.x, 0.0, point.y))
	curve.closed = true
	footprint.curve = curve
	zone.add_child(footprint)
	footprint.owner = map
	zone.spline_path = footprint


func _scene_uid(path: String) -> int:
	var file := FileAccess.open(path, FileAccess.READ)
	if file != null:
		var header := file.get_line()
		file.close()
		var uid_match := RegEx.create_from_string("\\buid=\"(uid://[a-z0-9]+)\"").search(header)
		if uid_match != null:
			var uid := ResourceUID.text_to_id(uid_match.get_string(1))
			if uid != ResourceUID.INVALID_ID:
				return uid
	return ResourceUID.create_id()


func _commit(source: String, target: String, revision: String) -> String:
	if not _is_project_file(target):
		return "The region map moved outside its expected project folder."
	if OS.get_name() == "Windows":
		OS.set_environment("CREATION_KIT_COMMIT_SOURCE", ProjectSettings.globalize_path(source))
		OS.set_environment("CREATION_KIT_COMMIT_TARGET", ProjectSettings.globalize_path(target))
		OS.set_environment("CREATION_KIT_COMMIT_REVISION", revision)
		OS.set_environment("CREATION_KIT_COMMIT_REMOVE", "0")
		var output: Array = []
		var status := OS.execute("powershell.exe", ["-NoProfile", "-NonInteractive", "-Command", CONTENT_BRIDGE.COMMIT_WINDOWS], output, true)
		if status != 0:
			var reason := String(output[0]).strip_edges().replace("The preset", "The region map") if not output.is_empty() else ""
			return "Could not commit the region map. " + reason
		return ""
	var exists := FileAccess.file_exists(target)
	if exists != (not revision.is_empty()) or (exists and FileAccess.get_sha256(target) != revision):
		return "The region map has changed on disk. Reload it before saving."
	var error := DirAccess.rename_absolute(source, target)
	return "" if error == OK else "Could not commit the region map: %s" % error_string(error)
