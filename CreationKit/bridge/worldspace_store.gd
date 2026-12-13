extends RefCounted

const Materials := preload("material_store.gd")
const Environments := preload("environment_store.gd")
const AutoMaterialStore := preload("auto_material_store.gd")
const Catalog := preload("terrain_catalog.gd")
const Publication := preload("res://addons/creation_kit_sync/publication.gd")
const STAGING := "res://.godot/creation_kit"
const SKY := "res://addons/dynamic_sky/dynamic_sky.tscn"
const PLAYER := "res://scenes/player/player.tscn"

var _environment: DynamicSkyConfiguration
var _profile: TerrainAutoMaterial
var _materials: Array[BaseMaterial3D] = []
var _level_path: String
var _folder: String
var _storage: String
var _stage: String
var _grid: Vector2i
var _origin: Vector2
var _size: int
var _region: int
var _sculpt: int
var _paint: int


static func _failure(message: String) -> Dictionary:
	return {"ok": false, "error": message}


func _validate(request: Dictionary) -> String:
	var id: Variant = request.get("id")
	var title: Variant = request.get("name")
	var pattern := RegEx.create_from_string("^[a-z][a-z0-9_]{0,47}$")
	if not id is String or pattern.search(id) == null or not id.is_valid_filename() or id != id.strip_edges():
		return "Choose a lower-case world ID starting with a letter."
	if not title is String or title.strip_edges().is_empty() or title.length() > 128 or "\n" in title or "\r" in title:
		return "Enter a display name of up to 128 characters."
	_level_path = Catalog.LEVELS_FOLDER.path_join(id + ".tscn")
	_folder = "res://world/".path_join(id)
	_storage = "res://data/landscape/".path_join(id)
	for path in [_level_path, _folder, _storage]:
		if not Materials._project_path(path) or DirAccess.dir_exists_absolute(path) or FileAccess.file_exists(path):
			return "This world ID or one of its folders is already in use. Choose another ID."
	for key in ["cell_size", "cells_x", "cells_z", "sculpt_resolution", "paint_resolution", "region_size", "origin_x", "origin_z"]:
		var value: Variant = request.get(key)
		if not (value is int or value is float) or not is_finite(value) or absf(value) > 1000000.0 or (not key.begins_with("origin") and value != int(value)):
			return "Invalid world setting for %s." % key
	_size = int(request.cell_size)
	_grid = Vector2i(request.cells_x, request.cells_z)
	_region = int(request.region_size)
	_origin = Vector2(request.origin_x, request.origin_z)
	_sculpt = int(request.sculpt_resolution)
	_paint = int(request.paint_resolution)
	if _size < 8 or _size > 2048 or _region < 1 or _region > 8 or _grid.x < 1 or _grid.y < 1 or _grid.x * _grid.y > Catalog.MAX_EXPORTED_CELLS:
		return "Choose 1 to 16384 cells, 8 to 2048 metres per cell and up to 8 cells per region edge."
	if ceili(float(_grid.x) / _region) * ceili(float(_grid.y) / _region) > 256:
		return "Choose at most 256 streaming regions."
	var far := (_origin + Vector2(_grid) * _size).abs()
	if maxf(far.x, far.y) > 1000000.0:
		return "Keep world coordinates within one million metres."
	if _sculpt not in [63, 127, 254, 255, 510] or _paint not in [128, 256, 512, 1024, 2048]:
		return "Choose a supported sculpt and paint resolution."
	var environment_path: Variant = request.get("environment", "")
	_environment = null
	if not environment_path is String:
		return "Choose a saved Environment or use the world default."
	if not environment_path.is_empty():
		_environment = Environments.load_profile(environment_path)
		if _environment == null:
			return "The selected Environment is no longer available."
	var profile_path: Variant = request.get("profile", "")
	if not profile_path is String:
		return "Choose a saved automatic material profile or use a local base."
	var used := {}
	_profile = null
	_materials.clear()
	if not profile_path.is_empty():
		_profile = AutoMaterialStore.load_profile(profile_path)
		if _profile == null or _profile.resource_path != profile_path or _profile.base_material == null:
			return "Choose a saved automatic material profile with a valid base texture set."
		_materials.append(_profile.base_material)
		used[_profile.base_material.resource_path] = true
	else:
		var base_path: Variant = request.get("material")
		if not base_path is String or not Materials._material_path(base_path):
			return "Choose a local base texture set or a saved automatic material profile."
		var base := Materials._load_material(base_path) as BaseMaterial3D
		if base == null:
			return "Choose a terrain-compatible base texture set."
		_materials.append(base)
		used[base_path] = true
	var extra: Variant = request.get("materials", [])
	if not extra is Array or extra.size() > 3:
		return "Choose up to three paint materials in addition to the base."
	for path: Variant in extra:
		if not path is String or path.is_empty() or used.has(path) or not Materials._material_path(path):
			return "Choose distinct project materials."
		var material := Materials._load_material(path) as BaseMaterial3D
		if material == null:
			return "Choose terrain-compatible materials from the texture sets."
		used[path] = true
		_materials.append(material)
	return ""


func create(request: Dictionary, commit: Callable) -> Dictionary:
	var reason := _validate(request)
	if not reason.is_empty():
		return _failure(reason)
	var project := "res://project.godot"
	var revision := FileAccess.get_sha256(project)
	var first := String(ProjectSettings.get_setting("application/run/main_scene", "")).is_empty()
	var root := DirAccess.open("res://")
	if root == null or root.is_link(".godot") or root.is_link(".godot/creation_kit"):
		return _failure("Unsafe staging directory.")
	for folder: String in [Catalog.LEVELS_FOLDER, STAGING, _storage.get_base_dir(), _folder.get_base_dir()]:
		if DirAccess.make_dir_recursive_absolute(folder) != OK:
			return _failure("Cannot create the world folder %s." % folder)
	_stage = STAGING.path_join(Crypto.new().generate_random_bytes(12).hex_encode() + ".tscn")
	# Reserve brand new folders. The level remains invisible until its final publication.
	if DirAccess.make_dir_absolute(_folder) != OK:
		return _failure("The world folder is already in use.")
	if DirAccess.make_dir_absolute(_storage) != OK:
		DirAccess.remove_absolute(_folder)
		return _failure("The landscape folder is already in use.")
	var level := Node3D.new()
	level.name = request.id
	level.set_meta(&"worldspace_name", request.name.strip_edges())
	level.set_meta(&"region_size", _region)
	reason = _assemble(level)
	if reason.is_empty():
		reason = _pack(level, _stage)
	level.free()
	if reason.is_empty():
		var grid := Catalog.grid(_stage, false)
		if grid.get("authored_cells", []).size() != _grid.x * _grid.y:
			reason = "The staged world did not contain every baked cell."
	if reason.is_empty():
		reason = commit.call(_stage, _level_path, "")
	if not reason.is_empty():
		if FileAccess.file_exists(_stage):
			DirAccess.remove_absolute(_stage)
		_remove_created_tree(_storage)
		_remove_created_tree(_folder)
		return _failure(reason)
	# Only the first successful creation may supply a missing default scene.
	var warning := ""
	if first:
		var text := FileAccess.get_file_as_string(project)
		var heading := "[application]"
		var config := _stage.get_basename() + ".cfg"
		var file := FileAccess.open(config, FileAccess.WRITE)
		if file != null and text.contains(heading) and not text.contains("run/main_scene="):
			var saved := file.store_string(text.replace(heading, heading + "\n\nrun/main_scene=\"" + _level_path + "\""))
			file.close()
			if saved:
				warning = commit.call(config, project, revision)
		if FileAccess.file_exists(config):
			DirAccess.remove_absolute(config)
		if String(ProjectSettings.get_setting("application/run/main_scene", "")).is_empty() and not FileAccess.get_file_as_string(project).contains(_level_path):
			warning = "World saved. The project configuration changed, so the launch scene was left untouched."
	Publication.notify_saved(_level_path)
	return {"ok": true, "level": _level_path, "warning": warning}


func _assemble(level: Node3D) -> String:
	for entry in [["WorldObjects", "world_objects.tscn"], ["ClimateRegions", "regions.tscn"]]:
		var child := Node3D.new()
		child.name = entry[0]
		if child.name == &"ClimateRegions":
			child.set_meta(&"_creation_kit_region_map", true)
			if _profile != null:
				child.set_meta(&"terrain_auto_default", _profile)
		var path := _folder.path_join(entry[1])
		var problem := _pack(child, path)
		child.free()
		var saved := _instance(level, path) if problem.is_empty() else null
		if saved == null:
			return "Could not create %s." % path
		if _profile != null and saved.name == &"ClimateRegions":
			var restored := saved.get_meta(&"terrain_auto_default", null) as TerrainAutoMaterial
			if restored == null or restored.resource_path != _profile.resource_path:
				return "The region map did not retain the default automatic material."
	var player := _instance(level, PLAYER) as CharacterBody3D
	var sky := _instance(level, SKY) as DynamicSky
	if player == null or sky == null:
		return "The player or sky scene could not be instantiated."
	player.name = "Player"
	var spawn := _origin + (Vector2((_grid - Vector2i.ONE) / 2) + Vector2(0.5, 0.5)) * _size
	player.position = Vector3(spawn.x, 0.25, spawn.y)
	if _environment != null:
		sky.configuration = _environment
	else:
		sky.time_of_day = 11.0
		sky.start_weather = load("res://addons/dynamic_sky/presets/clear.tres")
	for z in range(0, _grid.y, _region):
		for x in range(0, _grid.x, _region):
			var error := _partition(level, Vector2i(x, z))
			if not error.is_empty():
				return error
	return ""


func _partition(level: Node3D, offset: Vector2i) -> String:
	var cells := (_grid - offset).min(Vector2i.ONE * _region)
	var store := _storage.path_join("region_%d_%d" % [offset.x, offset.y])
	if DirAccess.make_dir_absolute(store) != OK:
		return "Could not reserve %s." % store
	var world := StreamingWorld.new()
	world.name = "Region_%d_%d" % [offset.x, offset.y]
	world.set_meta(&"cell_offset", offset)
	world.position = Vector3(_origin.x + offset.x * _size, 0.0, _origin.y + offset.y * _size)
	world.cell_size = _size
	world.world_size = cells * _size
	world.load_distance = _size
	world.show_cell_grid = false
	world.show_cell_coordinates = false
	world.show_runtime_debug = false
	world.streaming_source = ^"../Player"
	level.add_child(world)
	world.owner = level
	var terrain := Terrain.new()
	terrain.name = "Terrain"
	world.add_child(terrain)
	terrain.owner = level
	terrain.storage_path = store
	terrain.set("paint_resolution", _paint)
	if terrain.get("paint_resolution") != _paint:
		return "Install the Dread editor build with independent painting resolution."
	if not terrain._create_landscape_from_data(cells, _size, _sculpt, PackedFloat32Array(), {}, true):
		return "Cannot initialise the requested landscape at %s." % offset
	terrain.sculpt_resolution = _sculpt
	terrain.show_terrain_overview = true
	# Link the profile once on ClimateRegions. Partitions retain a fallback for
	# local rules when the author removes the shared world assignment.
	for index in _materials.size():
		var key := "base" if index == 0 else "layer_%d" % index
		terrain.set_paint_target_material(StringName(key), _materials[index])
	var result := terrain.save_terrain()
	if result != OK:
		return "Could not bake region %s (%s)." % [offset, error_string(result)]
	# Retain the saved properties only. A large flat world must never hold all
	# of its full-resolution authoring buffers at once during creation.
	var saved := PackedScene.new()
	if saved.pack(terrain) != OK:
		return "Failed to serialize terrain settings."
	terrain.free()
	var settings := saved.instantiate() as Terrain
	if settings == null:
		return "Failed to reopen terrain settings."
	world.add_child(settings)
	settings.owner = level
	return ""


static func _pack(node: Node, path: String) -> String:
	var scene := PackedScene.new()
	var result := scene.pack(node)
	if result == OK:
		result = ResourceSaver.save(scene, path)
	return "" if result == OK else "Failed to write %s (%s)." % [path, error_string(result)]


static func _instance(level: Node3D, path: String) -> Node:
	var scene := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if scene == null:
		return null
	var node := scene.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE)
	if node != null:
		level.add_child(node)
		node.owner = level
	return node


static func _remove_created_tree(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.include_hidden = true
	for file in dir.get_files():
		dir.remove(file)
	for child in dir.get_directories():
		if not dir.is_link(child):
			_remove_created_tree(path.path_join(child))
	DirAccess.remove_absolute(path)
