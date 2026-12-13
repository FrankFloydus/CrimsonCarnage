extends SceneTree

# Run headless without --editor. Reject publication after inspecting a real
# two-partition bake, preserving the project's world list and launch scene.
const Store := preload("../bridge/worldspace_store.gd")
const Catalog := preload("../bridge/terrain_catalog.gd")
const MaterialFixture := preload("terrain_material_fixture.gd")
const ROLLBACK := "Profile test finished before publication."

var _key: String
var _base: String
var _snow: String
var _path: String
var _inspected := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if Engine.is_editor_hint() or DisplayServer.get_name() != "headless":
		quit(2)
		return
	_key = "profile_test_" + Crypto.new().generate_random_bytes(10).hex_encode()
	var assets := MaterialFixture.new(_key)
	_base = assets.surface_path("dune_sand")
	_snow = assets.surface_path("powder_snow")
	_path = assets.profile_path("test")
	var before := FileAccess.get_sha256("res://project.godot")
	var ok := assets.create(["dune_sand", "powder_snow"]) and _exercise(assets)
	if not assets.cleanup():
		ok = false
	ok = ok and before == FileAccess.get_sha256("res://project.godot")
	print("World default profile ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _exercise(assets: MaterialFixture) -> bool:
	var profile := TerrainAutoMaterial.new()
	profile.base_material = load(_base)
	profile.snow_material = load(_snow)
	var details: Dictionary = profile.details
	details.snow_cover = 0.5
	profile.details = details
	if not assets.store_profile("test", profile):
		return false
	var request := {
		"id": _key, "name": "Default profile test", "origin_x": -64, "origin_z": -32,
		"cell_size": 64, "region_size": 1, "cells_x": 2, "cells_z": 1,
		"sculpt_resolution": 63, "paint_resolution": 128, "material": _base, "materials": [_snow],
	}
	var store := Store.new()
	if not store._validate(request).is_empty():
		return false
	request.erase("material")
	request.profile = _snow
	if store._validate(request).is_empty():
		return false
	request.profile = _path
	request.materials = [_base]
	if store._validate(request).is_empty():
		return false
	request.materials = [_snow]
	var result := store.create(request, _inspect)
	if result.ok or result.get("error", "") != ROLLBACK:
		printerr(result)
		return false
	return _inspected and not FileAccess.file_exists(store._level_path) and not FileAccess.file_exists(store._stage) \
			and not DirAccess.dir_exists_absolute(store._storage) and not DirAccess.dir_exists_absolute(store._folder)


func _inspect(stage: String, _target: String, _revision: String) -> String:
	var scene := ResourceLoader.load(stage, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var level := scene.instantiate() if scene != null else null
	if level != null:
		_inspected = _check_level(level)
		level.free()
	return ROLLBACK


func _check_level(level: Node) -> bool:
	var worlds := Catalog._partitions(level)
	if worlds.size() != 2:
		return false
	for world in worlds:
		var terrain := Catalog._terrain(world)
		if not terrain or terrain.auto_terrain_material != null:
			return false
		var inherited := Catalog.effective_profile(level, terrain)
		if inherited == null or inherited.resource_path != _path:
			return false
		var base := terrain.get_paint_target_material(&"base")
		var paint := terrain.get_paint_target_material(&"layer_1")
		if not base or base.resource_path != _base or not paint or paint.resource_path != _snow:
			return false
		# Make the local fallback disagree with the profile. The catalogue
		# should still report the shared base without offering direct edits.
		terrain.set_paint_target_material(&"base", load(_snow))
		var rows := Catalog._assignments(terrain, inherited)
		if rows.is_empty() or rows[0].target != "base" or rows[0].path != _base or rows[0].editable:
			return false
		if not rows.any(func(row: Dictionary) -> bool: return row.target == "auto_snow" and row.path == _snow and not row.editable):
			return false
		var explicit := TerrainAutoMaterial.new()
		explicit.base_material = load(_snow)
		terrain.auto_terrain_material = explicit
		if Catalog.effective_profile(level, terrain) != explicit:
			return false
		terrain.auto_terrain_material = null
		if Catalog.effective_profile(level, terrain) != inherited:
			return false
	return true
