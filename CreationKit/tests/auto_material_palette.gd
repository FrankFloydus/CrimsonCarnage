extends SceneTree

# Run in a single --headless process, without --editor. This uses the Kit's
# initial bake path and keeps the disposable scene outside the world catalogue.
const Worlds := preload("../bridge/worldspace_store.gd")
const Profiles := preload("../bridge/auto_material_store.gd")

var _storage: String
var _scene: String
var _default: String
var _override: String
var _sand: String
var _ice: String


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if Engine.is_editor_hint() or DisplayServer.get_name() != "headless":
		quit(2)
		return
	var key := "palette_test_" + Crypto.new().generate_random_bytes(12).hex_encode()
	_storage = "res://data/landscape/" + key
	_scene = _storage.path_join("level.tscn")
	_default = Profiles.FOLDER + key + "_default.tres"
	_override = Profiles.FOLDER + key + "_override.tres"
	_sand = "res://world/materials/" + key + "_sand.tres"
	_ice = "res://world/materials/" + key + "_ice.tres"
	var paths := [_default, _override, _sand, _ice]
	for path: String in paths:
		if FileAccess.file_exists(path) or DirAccess.make_dir_recursive_absolute(path.get_base_dir()) != OK:
			quit(2)
			return
	if DirAccess.make_dir_recursive_absolute(_storage.get_base_dir()) != OK or DirAccess.make_dir_absolute(_storage) != OK:
		quit(2)
		return
	var level := Node3D.new()
	var ok := _build(level)
	level.free()
	if ok:
		ok = await _exercise()
	if current_scene:
		current_scene.free()
	Worlds._remove_created_tree(_storage)
	for path: String in paths:
		if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK:
			ok = false
	ok = ok and not DirAccess.dir_exists_absolute(_storage)
	print("Auto material palette ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _build(level: Node3D) -> bool:
	for entry: Array in [[_sand, _default, 0.1], [_ice, _override, 0.8]]:
		var material := StandardMaterial3D.new()
		material.roughness = entry[2]
		if ResourceSaver.save(material, entry[0]) != OK:
			return false
		var profile := TerrainAutoMaterial.new()
		profile.base_material = load(entry[0])
		profile.snow_material = profile.base_material
		profile.details = {"snow_cover": entry[2]}
		if ResourceSaver.save(profile, entry[1]) != OK:
			return false
	level.name = "PaletteFixture"
	level.set_meta(&"worldspace_name", "Palette Fixture")
	var regions := Node3D.new()
	regions.name = "ClimateRegions"
	regions.set_meta(&"terrain_auto_default", load(_default))
	level.add_child(regions)
	regions.owner = level
	var source := Node3D.new()
	source.name = "Player"
	level.add_child(source)
	source.owner = level
	var builder := Worlds.new()
	builder._grid = Vector2i(2, 1)
	builder._size = 64
	builder._region = 2
	builder._sculpt = 63
	builder._paint = 128
	builder._storage = _storage
	builder._profile = load(_default)
	builder._materials.append(builder._profile.base_material)
	builder._origin = Vector2(-64, -32)
	var error := builder._partition(level, Vector2i.ZERO)
	if not error.is_empty():
		printerr(error)
		return false
	# Exercise an older terrain with no local base to restore on unlink.
	var terrain := level.get_node("Region_0_0/Terrain") as Terrain
	terrain.set_paint_target_material(&"base", null)
	return Worlds._pack(level, _scene).is_empty()


func _assign(terrain: Terrain, path: String) -> Dictionary:
	return terrain.kit_terrain_edit({"command": "palette", "op": "profile", "profile": path})


func _matches(terrain: Terrain, path: String, surface: String) -> bool:
	var status := terrain.kit_palette_status()
	return status.auto.profile == path and status.auto.world_profile == _default \
			and status.targets[0].key == "base" and status.targets[0].material == surface


func _exercise() -> bool:
	if change_scene_to_file(_scene) != OK:
		return false
	await scene_changed
	for tick in 5:
		await physics_frame
	var terrain := current_scene.get_node("Region_0_0/Terrain") as Terrain
	var opened := terrain.open_sculpt_session(current_scene)
	if not opened.ok or not _matches(terrain, "", _sand):
		printerr(opened, terrain.kit_palette_status())
		return false
	if _assign(terrain, _sand).ok or _assign(terrain, _override.replace(".tres", "/../file.tres")).ok:
		return false
	if terrain.sculpt_command(&"status").dirty or not _assign(terrain, _override).ok or not _matches(terrain, _override, _ice):
		return false
	if terrain.kit_terrain_edit({"command": "palette", "op": "auto", "enabled": false}).ok:
		return false
	if terrain.kit_terrain_edit({"command": "palette", "op": "replace", "key": "base", "material": _sand}).ok:
		return false
	if not terrain.sculpt_command(&"undo").ok or not _matches(terrain, "", _sand):
		return false
	if not terrain.sculpt_command(&"redo").ok or not _matches(terrain, _override, _ice):
		return false
	var saved := terrain.sculpt_command(&"save_group")
	if not saved.ok or saved.dirty:
		printerr(saved)
		return false
	var packed := ResourceLoader.load(_scene, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if not packed:
		return false
	var reopened := packed.instantiate()
	var copy := reopened.get_node("Region_0_0/Terrain") as Terrain
	var profile := copy.auto_terrain_material
	var valid := _matches(copy, _override, _ice) and profile != null and profile.snow_material == profile.base_material \
			and is_equal_approx(profile.details.snow_cover, 0.8) and is_equal_approx(profile.details.soil_angle, 24.0)
	reopened.free()
	if not valid or not _assign(terrain, "").ok or not _matches(terrain, "", _sand):
		return false
	if terrain.get_paint_target_material(&"base") != load(_ice):
		return false
	if not terrain.sculpt_command(&"undo").ok or terrain.get_paint_target_material(&"base") != null:
		return false
	if not terrain.sculpt_command(&"redo").ok:
		return false
	saved = terrain.sculpt_command(&"save_group")
	return saved.ok and not saved.dirty and _matches(terrain, "", _sand) \
			and not FileAccess.get_file_as_string(_scene).contains(_override)
