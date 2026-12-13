extends SceneTree

const CONTENT_BRIDGE := preload("content_bridge.gd")
const TerrainCatalog := preload("terrain_catalog.gd")
const Unified := preload("unified_region_data.gd")
const RegionGeneration := preload("region_generation.gd")
const GeneratedRuntime := preload("res://scripts/world/region_generated_objects.gd")
const GENERATED_NODE := &"GeneratedObjects"
const AutoMaterialStore := preload("auto_material_store.gd")
const PRESETS := "res://addons/dynamic_sky/presets/"
const WorldspaceStore := preload("worldspace_store.gd")
const Publication := preload("res://addons/creation_kit_sync/publication.gd")
const MAP_NAME := &"ClimateRegions"
const AUTO_REGIONS := &"terrain_auto_regions"
const AUTO_DEFAULT := &"terrain_auto_default"
const REGION_COLOR := &"_creation_kit_region_color"
const CELL_NAMES := &"_creation_kit_cell_names"
const STAGING := "res://.godot/creation_kit"
const MAX_REGIONS := 512
const MAX_VERTICES := 512
const MAX_EXPORTED_CELLS := TerrainCatalog.MAX_EXPORTED_CELLS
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
	if request.get("action") == "create_worldspace":
		return WorldspaceStore.new().create(request, _commit)
	var registry := {}
	var levels := TerrainCatalog.levels()
	for entry in levels:
		var path := "res://world/".path_join(entry.path.get_file().get_basename()).path_join("regions.tscn")
		if entry.get("managed", false) and _is_project_file(path) and FileAccess.file_exists(path):
			registry[entry.path] = {"name": entry.name, "regions": path}
	if request.get("action") == "cell_catalog":
		for entry: Dictionary in levels:
			entry["has_regions"] = registry.has(entry.path)
		return {"ok": true, "levels": levels, "max_regions": MAX_REGIONS, "max_areas": Unified.MAX_AREAS,
				"profiles": AutoMaterialStore.catalog()}
	if request.get("action") == "catalog":
		var available: Array[Dictionary] = []
		for path: String in registry:
			available.append({"name": registry[path].name, "path": path})
		return {"ok": true, "levels": available, "max_regions": MAX_REGIONS, "max_areas": Unified.MAX_AREAS}
	var level: Variant = request.get("level")
	if request.get("action") in ["cell_read", "cell_layers"]:
		if not level is String or not TerrainCatalog.valid_level(level):
			return _failure("Choose a saved terrain level.")
		if request.action == "cell_layers":
			if not _is_cell_axis(request.get("x")) or not _is_cell_axis(request.get("z")):
				return _failure("Choose an authored cell by its grid coordinates.")
			return TerrainCatalog.layers(level, Vector2i(request.x, request.z))
		if not registry.has(level):
			var grid := TerrainCatalog.grid(level)
			if grid.is_empty():
				return _failure("This level has no supported streaming grid.")
			return {"ok": true, "level": level, "grid": grid, "has_regions": false,
					"max_regions": MAX_REGIONS, "max_areas": Unified.MAX_AREAS,
					"revision": "", "regions": [], "auto_regions": [], "auto_default": "", "cell_names": [],
					"unified_regions": [], "generated_paths": {}, "generated_object_paths": {}}
	if not level is String or not registry.has(level) or not _is_project_file(level) or not FileAccess.file_exists(level):
		return _failure("Choose a level that supports regions.")
	var path: String = registry[level].regions
	if not _is_project_file(path):
		return _failure("The region map is outside its expected project folder.")
	var response: Dictionary
	match request.get("action"):
		"read", "cell_read":
			response = _read(level, path)
		"save":
			if request.has("unified_regions"):
				response = _save_unified(level, path, request)
			else:
				response = _save(level, path, request.get("revision"), request.get("regions"),
						request.get("auto_regions"), request.get("auto_default"))
		"region_generate", "region_publish":
			response = _save_unified(level, path, request)
		"rename_cell":
			var grid := TerrainCatalog.grid(level)
			response = _rename_cell(level, path, request, grid)
			if response.ok:
				response["grid"] = grid
				response["has_regions"] = true
			return response
		_:
			return _failure("Unknown Creation Kit region action.")
	if response.ok:
		response["max_regions"] = MAX_REGIONS
		response["max_areas"] = Unified.MAX_AREAS
		if request.action in ["read", "save", "region_generate", "region_publish"]:
			response["profiles"] = AutoMaterialStore.catalog()
			response["texture_sets"] = Unified.texture_sets()
			if ClassDB.class_has_method("StreamingWorld","region_condition_catalog"):
				response["condition_catalog"] = ClassDB.class_call_static("StreamingWorld","region_condition_catalog")
		if request.action == "read" and request.get("object_catalogue", true):
			response["object_assets"] = Unified.PublishedModels.collect()
		response["grid"] = TerrainCatalog.grid(level)
		response["has_regions"] = true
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


func _read(level: String, path: String, extra_meta: Dictionary = {}) -> Dictionary:
	if not FileAccess.file_exists(path):
		return {"ok": true, "level": level, "path": path, "revision": "", "regions": [], "auto_regions": [], "auto_default": "", "cell_names": [],
					"unified_regions": [], "generated_paths": {}, "generated_object_paths": {}}
	var revision := FileAccess.get_sha256(path)
	var scene := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if scene == null or revision.is_empty():
		return _failure("Godot could not load the saved region map.")
	var map := scene.instantiate() as Node3D
	if map == null:
		return _failure("The saved region map is missing its Node3D root.")
	var extracted := _read_regions(map)
	var generated := Unified.generated_paths(level, map.get_meta(Unified.GENERATED, {}))
	var generated_objects := Unified.generated_object_paths(level, map.get_meta(Unified.GENERATED_OBJECTS, {}))
	var names := _read_cell_names(map.get_meta(CELL_NAMES, {}))
	# Keep any other scene metadata native and out of the JSON bridge.
	for key: StringName in map.get_meta_list():
		if key not in [&"_creation_kit_region_map", CELL_NAMES, AUTO_DEFAULT, AUTO_REGIONS, Unified.RECORDS]:
			extra_meta[key] = map.get_meta(key)
	map.free()
	if not extracted.ok:
		return extracted
	if not generated.ok:
		return generated
	if not generated_objects.ok:
		return generated_objects
	if not names.ok:
		return names
	if FileAccess.get_sha256(path) != revision:
		return _failure("The region map changed while loading. Reload it and try again.")
	return {"ok": true, "level": level, "path": path, "revision": revision, "regions": extracted.regions,
			"auto_regions": extracted.auto_regions, "auto_default": extracted.auto_default, "cell_names": names.cells,
			"unified_regions": extracted.unified_regions, "generated_paths": generated.paths,
			"generated_object_paths": generated_objects.paths}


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
	if map.get_class() != "Node3D" or map.name != MAP_NAME or map.get_script() != null or map.get_meta("_creation_kit_region_map", false) != true or not map.transform.is_equal_approx(Transform3D.IDENTITY) or map.get_child_count() > MAX_REGIONS * (Unified.MAX_AREAS + 1) + 1:
		return _failure("The saved scene is not an editable Creation Kit region map.")
	var records: Array[Dictionary] = []
	var ids: Dictionary = {}
	var unified := Unified.prepare(map.get_meta(Unified.RECORDS, []), ids, self, true)
	if not unified.ok:
		return unified
	var objects: Variant = map.get_meta(Unified.GENERATED_OBJECTS, {})
	if not objects is Dictionary:
		return _failure("Invalid generated object references.")
	var needs_runtime: bool = not objects.is_empty()
	for child: Node in map.get_children():
		if child.get_class() == "Node3D" and child.name == GENERATED_NODE:
			if not needs_runtime or child.get_script() != GeneratedRuntime or child.get_child_count() != 0 \
					or not (child as Node3D).transform.is_equal_approx(Transform3D.IDENTITY):
				return _failure("The generated object node does not match the saved region map.")
			needs_runtime = false
			continue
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
		if zone.has_meta(REGION_COLOR):
			row["color"] = zone.get_meta(REGION_COLOR)
		if zone.has_meta(Unified.OWNER) or zone.has_meta(Unified.AREA):
			if not Unified.verify_zone(zone, row, unified.zones):
				return _failure("A climate zone differs from its saved region area.")
			continue
		if records.size() >= MAX_REGIONS:
			return _failure("The map exceeds the supported number of climate zones.")
		var validation := _validate(row, ids)
		if not validation.ok:
			return validation
		records.append(row)
	if needs_runtime:
		return _failure("The generated object node is missing from the saved region map.")
	if not unified.zones.is_empty():
		return _failure("A saved climate region is missing one or more areas.")
	var auto_default := ""
	if map.has_meta(AUTO_DEFAULT):
		var default_profile := map.get_meta(AUTO_DEFAULT) as TerrainAutoMaterial
		if default_profile == null or not AutoMaterialStore.is_record_path(default_profile.resource_path):
			return _failure("The world default needs a saved Auto Material.")
		auto_default = default_profile.resource_path
	var assignments: Variant = map.get_meta(AUTO_REGIONS, [])
	if not assignments is Array or assignments.size() > MAX_REGIONS:
		return _failure("The saved Auto Material region list is invalid.")
	var auto_regions: Array[Dictionary] = []
	for assignment: Variant in assignments:
		if not assignment is Dictionary or not assignment.get("polygon") is PackedVector2Array:
			return _failure("An Auto Material region is missing its world X/Z polygon.")
		var profile := assignment.get("profile") as TerrainAutoMaterial
		if profile == null or profile.resource_path.is_empty() or profile.is_built_in():
			return _failure("An Auto Material region needs a saved profile.")
		var points: Array = []
		for point: Vector2 in assignment.polygon:
			points.append([point.x, point.y])
		var row := {
			"id": assignment.get("id", "terrain-region-%d" % auto_regions.size()),
			"name": assignment.get("name"),
			"profile": profile.resource_path,
			"points": points,
			"falloff": assignment.get("falloff"),
			"priority": assignment.get("priority"),
		}
		if assignment.has("color"):
			row["color"] = assignment.color
		var validation := _validate(row, ids, true)
		if not validation.ok:
			return validation
		auto_regions.append(row)
	return {"ok": true, "regions": records, "auto_regions": auto_regions, "auto_default": auto_default,
			"unified_regions": unified.rows}


func _save_unified(level: String, path: String, request: Dictionary) -> Dictionary:
	var revision: Variant = request.get("revision")
	var from_disk: bool = request.action == "region_generate"
	if not revision is String:
		return _failure("Reload the region map before saving or generating.")
	if from_disk and request.has("unified_regions"):
		return _failure("Generate Now requires saved regions. Publish the draft to generate its textures.")
	if (not from_disk and not request.get("unified_regions") is Array) or request.has("regions") or request.has("auto_regions"):
		return _failure("Save only the unified region list with this request.")
	var extra_meta := {}
	var saved := _read(level, path, extra_meta)
	if not saved.ok:
		return saved
	if saved.revision != revision:
		return _failure("The region map has changed on disk. Reload it before saving or generating.")
	var records: Array = saved.unified_regions if from_disk else request.unified_regions
	return _save_map(level, path, revision, saved.regions, saved.cell_names,
			saved.auto_regions, saved.auto_default, extra_meta, records, request.action != "save")


# Another writer may adopt the same immutable output before this job fails,
# even if the failure occurred during generation of a later partition.
func _rollback_generated(level: String, path: String, created: Array) -> void:
	if not created.is_empty():
		var current := _read(level, path)
		if current.ok:
			_retire_generated(path, current.revision, created, current)


# Only consider hashes owned by the prior revision or created by our failed
# request. Partitions can share a hash. Never enumerate or clear the folder.
func _retire_generated(path: String, revision: String, candidates: Array, current: Dictionary) -> void:
	var folder := path.get_base_dir().path_join("generated")
	var key := RegEx.create_from_string(r"^(paint|object)_[0-9a-f]{64}\.res$")
	var retained: Array = current.generated_paths.values() + current.generated_object_paths.values()
	for file: String in candidates:
		if file in retained or file.get_base_dir() != folder or key.search(file.get_file()) == null \
				or not _is_project_file(file) or not FileAccess.file_exists(file):
			continue
		if FileAccess.get_sha256(path) != revision:
			return
		if DirAccess.remove_absolute(file) != OK:
			push_warning("Could not remove the previous generated region resource " + file)


func _save(level: String, path: String, revision: Variant, records: Variant,
		auto_regions: Variant = null, auto_default: Variant = null) -> Dictionary:
	if not revision is String or not records is Array or records.size() > MAX_REGIONS:
		return _failure("Saving requires a revision and at most %d regions." % MAX_REGIONS)
	var extra_meta := {}
	var previous := _read(level, path, extra_meta)
	if not previous.ok:
		return previous
	if previous.revision != revision:
		return _failure("The region map has changed on disk. Reload it before saving.")
	# Legacy climate-only edits do not own terrain assignments.
	if auto_regions == null:
		auto_regions = previous.auto_regions
	if not auto_regions is Array or auto_regions.size() > MAX_REGIONS:
		return _failure("Saving supports up to %d Auto Material regions." % MAX_REGIONS)
	if auto_default == null:
		auto_default = previous.auto_default
	if not auto_default is String:
		return _failure("Choose a saved Auto Material as the world default or leave it empty.")
	return _save_map(level, path, revision, records, previous.cell_names, auto_regions, auto_default, extra_meta, previous.unified_regions)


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
	var extra_meta := {}
	var current := _read(level, path, extra_meta)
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
	return _save_map(level, path, revision, current.regions, names, current.auto_regions, current.auto_default, extra_meta, current.unified_regions)


func _save_map(level: String, path: String, revision: String, records: Array, cell_names: Array,
		auto_regions: Array, auto_default: String, extra_meta: Dictionary, unified_regions: Array = [],
		generate := false) -> Dictionary:
	var ids: Dictionary = {}
	var unified := Unified.prepare(unified_regions, ids, self, false)
	if not unified.ok:
		return unified
	var previous := Unified.generated_paths(level, extra_meta.get(Unified.GENERATED, {}))
	if not previous.ok:
		return previous
	var previous_objects := Unified.generated_object_paths(level, extra_meta.get(Unified.GENERATED_OBJECTS, {}))
	if not previous_objects.ok:
		return previous_objects
	var map := Node3D.new()
	map.name = MAP_NAME
	for key: StringName in extra_meta:
		map.set_meta(key, extra_meta[key])
	map.set_meta("_creation_kit_region_map", true)
	if not cell_names.is_empty():
		var names := {}
		for cell: Dictionary in cell_names:
			names[Vector2i(cell.x, cell.z)] = cell.name
		map.set_meta(CELL_NAMES, names)
	if not unified.stored.is_empty():
		map.set_meta(Unified.RECORDS, unified.stored)
	for data: Dictionary in unified.stored:
		if not data.climate_enabled:
			continue
		for i in data.areas.size() + 1:
			var polygon: PackedVector2Array = data.points if i == 0 else data.areas[i - 1]
			var zone := _add_zone(map, data, {"polygon": polygon, "climate": data.climate, "weather": data.weather})
			zone.set_meta(Unified.OWNER, data.id)
			zone.set_meta(Unified.AREA, i)
	for record: Variant in records:
		var validated := _validate(record, ids)
		if not validated.ok:
			map.free()
			return validated
		_add_zone(map, record, validated)
	var assignments: Array[Dictionary] = []
	var profiles := {}
	if not auto_default.is_empty():
		var default_profile := AutoMaterialStore.load_profile(auto_default)
		if default_profile == null:
			map.free()
			return _failure("Choose a valid saved Auto Material as the world default or leave it empty.")
		profiles[auto_default] = default_profile
		map.set_meta(AUTO_DEFAULT, default_profile)
	for record: Variant in auto_regions:
		var validated := _validate(record, ids, true)
		if not validated.ok:
			map.free()
			return validated
		if not profiles.has(record.profile):
			profiles[record.profile] = AutoMaterialStore.load_profile(record.profile)
		if profiles[record.profile] == null:
			map.free()
			return _failure("%s needs a saved Auto Material. Reload the list and choose a profile." % record.name)
		var assignment := {
			"id": record.id,
			"name": record.name,
			"profile": profiles[record.profile],
			"polygon": validated.polygon,
			"falloff": float(record.falloff),
			"priority": int(record.priority),
		}
		if record.has("color"):
			assignment["color"] = record.color
		assignments.append(assignment)
	if not assignments.is_empty():
		map.set_meta(AUTO_REGIONS, assignments)
	# Generate only after validating the complete map. The native generator and the
	# saved weather zones use the same normalized polygons, rule order and materials.
	var generated := {}
	if generate:
		generated = RegionGeneration.generate(level, unified.rows)
		if not generated.ok:
			map.free()
			_rollback_generated(level, path, generated.created)
			return _failure(generated.error).merged({"failure":generated.get("failure",{})})
		map.set_meta(Unified.GENERATED, generated.paint)
		if generated.objects.is_empty():
			if map.has_meta(Unified.GENERATED_OBJECTS):
				map.remove_meta(Unified.GENERATED_OBJECTS)
		else:
			map.set_meta(Unified.GENERATED_OBJECTS, generated.objects)
	# Cell renames and rule-only saves also rebuild the scene. Bind their
	# existing batches again, without regenerating or copying any placements.
	if not map.get_meta(Unified.GENERATED_OBJECTS, {}).is_empty():
		var runtime := Node3D.new()
		runtime.name = GENERATED_NODE
		runtime.set_script(GeneratedRuntime)
		map.add_child(runtime)
		runtime.owner = map
	var response := _publish_map(level, path, revision, map, records, auto_regions, auto_default, unified.rows)
	if generate:
		if not response.ok:
			_rollback_generated(level, path, generated.created)
		else:
			_retire_generated(path, response.revision, previous.paths.values() + previous_objects.paths.values(), response)
			response.generated = true
			response.stats = generated.stats
	return response


func _publish_map(level: String, path: String, revision: String, map: Node3D, records: Array,
		auto_regions: Array, auto_default: String, unified_rows: Array) -> Dictionary:
	var generated := Unified.generated_paths(level, map.get_meta(Unified.GENERATED, {}))
	if not generated.ok:
		map.free()
		return generated
	var objects := Unified.generated_object_paths(level, map.get_meta(Unified.GENERATED_OBJECTS, {}))
	if not objects.ok:
		map.free()
		return objects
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
	if response.auto_default != auto_default or response.auto_regions.size() != auto_regions.size():
		DirAccess.remove_absolute(staged)
		return _failure("The saved Auto Material assignments could not be verified.")
	if not _same_region_colors(records, response.regions) or not _same_region_colors(auto_regions, response.auto_regions):
		DirAccess.remove_absolute(staged)
		return _failure("The saved region colors could not be verified.")
	if not Unified.same(unified_rows, response.unified_regions) or response.generated_paths != generated.paths \
			or response.generated_object_paths != objects.paths:
		DirAccess.remove_absolute(staged)
		return _failure("The saved regions, generated textures or objects could not be verified.")
	var commit_error := _commit(staged, path, revision)
	if not commit_error.is_empty():
		DirAccess.remove_absolute(staged)
		return _failure(commit_error)
	response.path = path
	Publication.notify_saved(level, path)
	return response


func _same_region_colors(expected: Array, saved: Array) -> bool:
	if expected.size() != saved.size():
		return false
	for index in expected.size():
		if expected[index].id != saved[index].id or expected[index].get("color") != saved[index].get("color"):
			return false
	return true


func _validate(record: Variant, ids: Dictionary, terrain: bool = false, geography: bool = false) -> Dictionary:
	if not record is Dictionary:
		return _failure("Expected a region record object.")
	var id: Variant = record.get("id")
	var title: Variant = record.get("name")
	if not id is String or RegEx.create_from_string("^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$").search(id) == null or ids.has(id.to_lower()):
		return _failure("Each region needs a unique identifier.")
	if not title is String or title.strip_edges().is_empty() or title.length() > 128 or title.contains("\n") or title.contains("\r"):
		return _failure("Enter a single-line region name of up to 128 characters.")
	if record.has("color"):
		var color: Variant = record.color
		if not color is String or color.length() != 7 or not color.begins_with("#") or not Color.html_is_valid(color):
			return _failure("%s needs a map color in #RRGGBB format." % title)
	var falloff: Variant = record.get("falloff")
	if not _metres(falloff) or falloff < 0.0:
		return _failure("%s needs a nonnegative falloff within the supported distance range." % title)
	var priority: Variant = record.get("priority")
	if not (priority is int or priority is float) or not is_finite(float(priority)) or priority < -2_147_483_648 or priority > 2_147_483_647 or priority != int(priority):
		return _failure("%s needs a whole-number priority." % title)
	var polygon := _polygon(record.get("points"))
	if polygon.is_empty():
		return _failure("%s needs a simple polygon with 3 to %d distinct points and no crossing or overlapping edges." % [title, MAX_VERTICES])
	ids[id.to_lower()] = true
	if geography:
		return {"ok": true, "polygon": polygon}
	if terrain:
		var profile: Variant = record.get("profile")
		if not profile is String or not AutoMaterialStore.is_record_path(profile):
			return _failure("%s needs a saved Auto Material." % title)
		return {"ok": true, "polygon": polygon}
	var lower: Variant = record.get("min_height")
	var upper: Variant = record.get("max_height")
	if not _metres(lower) or not _metres(upper) or Vector2(lower, upper).x >= Vector2(lower, upper).y:
		return _failure("%s needs a ceiling above the floor within the supported elevation range." % title)
	if not record.get("enabled") is bool:
		return _failure("%s needs an enabled setting." % title)
	var climate := _preset(record.get("climate"), "DynamicSkyClimate")
	var weather := _preset(record.get("weather"), "DynamicSkyWeather")
	if not climate.ok or not weather.ok or (climate.asset == null and weather.asset == null):
		return _failure("%s needs a valid climate, a valid weather preset, or both." % title)
	return {"ok": true, "climate": climate.asset, "weather": weather.asset, "polygon": polygon}


static func _metres(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value)) and absf(value) <= MAX_METRES


func _preset(path: Variant, kind: String) -> Dictionary:
	if path == "":
		return {"ok": true, "asset": null}
	if not path is String or not path.begins_with(PRESETS) or not path.ends_with(".tres") or not _is_project_file(path) or not ResourceLoader.exists(path):
		return {"ok": false}
	var asset := ResourceLoader.load(path)
	return {"ok": asset != null and asset.get_class() == kind, "asset": asset}


static func _polygon(values: Variant) -> PackedVector2Array:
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


func _add_zone(map: Node3D, record: Dictionary, validated: Dictionary) -> DynamicSkyWeatherZone:
	var zone := DynamicSkyWeatherZone.new()
	zone.name = String(record.name).validate_node_name()
	if zone.name == GENERATED_NODE:
		zone.name = "GeneratedObjectsZone"
	map.add_child(zone, true)
	zone.owner = map
	zone.set_meta("_creation_kit_region_id", record.id)
	zone.set_meta("_creation_kit_region_name", record.name)
	if record.has("color"):
		zone.set_meta(REGION_COLOR, record.color)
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
	return zone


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
