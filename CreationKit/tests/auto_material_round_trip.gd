extends "res://CreationKit/bridge/region_store.gd"

# --headless --path DreadOrigin --script res://CreationKit/tests/auto_material_round_trip.gd
# The owner waits for both game processes to exit before removing the disposable world.
const Preview := preload("../bridge/terrain_preview.gd")
const MaterialFixture := preload("terrain_material_fixture.gd")
const PITCH := 128
const TARGET := &"layer_1"

var _desert: String
var _frozen: String
var _gravel: String
var _level_path: String
var _map_path: String
var _snapshot: String


func _initialize() -> void:
	_test.call_deferred()


func _test() -> void:
	if Engine.is_editor_hint() or DisplayServer.get_name() != "headless":
		quit(2)
		return
	var args := OS.get_cmdline_user_args()
	var key := "auto_trip_" + Crypto.new().generate_random_bytes(12).hex_encode()
	if not args.is_empty():
		if args.size() != 2 or args[0] not in ["paint", "verify"] \
				or not RegEx.create_from_string("^auto_trip_[a-f0-9]{24}$").search(args[1]):
			quit(2)
			return
		key = args[1]
	var assets := MaterialFixture.new(key)
	_desert = assets.profile_path("desert")
	_frozen = assets.profile_path("frozen")
	_gravel = assets.surface_path("desert_gravel")
	_level_path = "res://scenes/levels/" + key + ".tscn"
	_map_path = "res://world/" + key + "/regions.tscn"
	_snapshot = _map_path.get_base_dir().path_join(".paint")
	var ok := false
	if args.is_empty():
		ok = assets.create_pair() and _fixture(key)
		if not assets.cleanup():
			ok = false
		print("Auto Material round trip ", "PASS" if ok else "FAIL")
	else:
		ok = await _game(args[0] == "verify")
		print("Auto Material ", args[0], " ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _publish_level(source: String, target: String, revision: String) -> String:
	# Never allow first-world creation to choose the game's main scene.
	if target != _level_path or not revision.is_empty():
		return "The test leaves project settings untouched."
	return _commit(source, target, revision)


func _fixture(key: String) -> bool:
	var before := FileAccess.get_sha256("res://project.godot")
	var store := WorldspaceStore.new()
	var created := store.create({
		"id": key, "name": "Auto Material test", "origin_x": -64, "origin_z": -32,
		"cell_size": 64, "region_size": 1, "cells_x": 2, "cells_z": 1,
		"sculpt_resolution": 63, "paint_resolution": PITCH, "profile": _desert, "materials": [_gravel],
	}, _publish_level)
	if not created.ok:
		printerr(created)
		return false
	var zone := {
		"id": "snow", "name": "Snow", "profile": _frozen, "priority": 1, "falloff": 10.0,
		"points": [[-20, -25], [20, -25], [20, 25], [-20, 25]],
	}
	var saved := _save(_level_path, _map_path, FileAccess.get_sha256(_map_path), [], [zone])
	if not saved.ok:
		printerr(saved)
	var ok: bool = saved.ok and _worker("paint", key) and _worker("verify", key)
	for subscene: String in ["", _map_path]:
		var event := Publication.DIRECTORY.path_join((_level_path + "\n" + subscene).sha256_text() + ".event")
		if FileAccess.file_exists(event) and DirAccess.remove_absolute(event) != OK:
			ok = false
	if DirAccess.remove_absolute(_level_path) != OK:
		ok = false
	for folder: String in [store._storage, store._folder]:
		WorldspaceStore._remove_created_tree(folder)
		if DirAccess.dir_exists_absolute(folder):
			printerr("Cleanup failed ", folder)
			ok = false
	ok = ok and before == FileAccess.get_sha256("res://project.godot")
	return ok


func _worker(step: String, key: String) -> bool:
	var output: Array = []
	var status := OS.execute(OS.get_executable_path(), [
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--quit-after", "300", "--script", get_script().resource_path, "--", step, key,
	], output, true)
	var transcript := "".join(output)
	print(transcript)
	return status == 0 and transcript.contains("Auto Material " + step + " PASS")


func _game(verify: bool) -> bool:
	var reopened := _read(_level_path, _map_path)
	if not reopened.ok or reopened.auto_default != _desert or reopened.auto_regions.size() != 1 \
			or reopened.auto_regions[0].profile != _frozen or reopened.auto_regions[0].falloff != 10.0:
		printerr("Unexpected region map ", reopened)
		return false
	if change_scene_to_file(_level_path) != OK:
		return false
	await scene_changed
	current_scene.get_node("Player").set_physics_process(false)
	for tick in 6:
		await physics_frame
	var worlds := TerrainCatalog._partitions(current_scene)
	if worlds.size() != 2:
		return false
	worlds.sort_custom(func(a: StreamingWorld, b: StreamingWorld) -> bool: return a.position.x < b.position.x)
	var expected: Array = []
	if verify:
		var file := FileAccess.open(_snapshot, FileAccess.READ)
		if not file:
			return false
		expected = file.get_var()
		if expected.size() != 2:
			return false
	var terrains: Array[Terrain] = []
	for index in 2:
		var world := worlds[index]
		var terrain := TerrainCatalog._terrain(world)
		var inherited := TerrainCatalog.effective_profile(current_scene, terrain)
		if not inherited or inherited.resource_path != _desert or terrain.auto_terrain_material != null \
				or terrain.get_paint_target_material(TARGET) != load(_gravel):
			return false
		terrains.append(terrain)
		if not _streamed(world, expected[index] if verify else PackedByteArray()):
			printerr("Unexpected streamed terrain on ", world.name)
			return false
	if verify:
		for terrain in terrains:
			if not terrain.open_sculpt_session(current_scene, FileAccess.get_sha256(_level_path)).ok:
				return false
		return _masks(terrains) == expected
	return _paint(worlds[0], terrains)


func _streamed(world: StreamingWorld, expected: PackedByteArray) -> bool:
	var cells := world.get_node_or_null("LiveCells")
	if not cells or cells.get_child_count() != 1:
		return false
	var mesh := cells.get_child(0).get_node_or_null("Terrain") as MeshInstance3D
	var shader := mesh.get_active_material(0) as ShaderMaterial if mesh else null
	if not shader or shader.get_shader_parameter("terrain_profile_count") != 2 \
			or shader.get_shader_parameter("terrain_region_count") != 1:
		printerr("Expected Desert and Frozen on the live mesh")
		return false
	# Force shader parsing even on a headless server, where there are no draws.
	var uniforms := shader.shader.get_shader_uniform_list()
	for parameter in ["terrain_profile_rules", "terrain_profile_albedo", "terrain_region_weights"]:
		if not uniforms.any(func(field: Dictionary) -> bool: return field.name == parameter):
			printerr("Missing compiled terrain parameter ", parameter)
			return false
	var weights := shader.get_shader_parameter("terrain_region_weights") as Texture2DArray
	var albedo := shader.get_shader_parameter("terrain_profile_albedo") as Texture2DArray
	var uv: Variant = shader.get_shader_parameter("terrain_region_uv")
	# Both endpoints of the 64 m partition must address texel centres.
	if not weights or weights.get_layers() != 1 or weights.get_format() != Image.FORMAT_R8 \
			or weights.get_width() != 65 or weights.get_height() != 65 \
			or not albedo or albedo.get_layers() < MaterialFixture.ALBEDOS.size() or not uv is Vector4 \
			or not uv.is_equal_approx(Vector4(1, 1, 0.5, 0.5) / 65.0):
		printerr("Unexpected profile arrays or UVs ", weights, " ", albedo, " ", uv)
		return false
	# The ordinary 2D rules table is readable even without a graphics device.
	var rules := shader.get_shader_parameter("terrain_profile_rules") as Texture2D
	var table := rules.get_image() if rules else null
	if not table or table.get_height() != 2 or table.get_width() < 8:
		return false
	for row in 2:
		var profile := load(_frozen if row == 0 else _desert) as TerrainAutoMaterial
		var slope := table.get_pixel(0, row)
		if not Vector2(slope.r, slope.g).is_equal_approx(profile.slope_degrees) \
				or not is_equal_approx(table.get_pixel(7, row).a, profile.details.snow_cover):
			printerr("Wrong profile rules on row ", row)
			return false
	# The dummy rendering server currently does not support layered texture readback.
	var region := weights.get_layer_data(0)
	if region and not _falloff(region, uv, world.position.x):
		return false
	print(world.name, " profiles 2, region ", weights.get_width(), "x", weights.get_height(),
			", albedo layers ", albedo.get_layers(), ", region pixels ", "checked" if region else "unavailable")
	if expected.is_empty():
		return true
	var mask := mesh.mesh.get_meta(&"terrain_fine_paint_mask", null) as Image
	if not shader.get_shader_parameter("fine_paint_enabled") or not mask \
			or mask.get_size() != Vector2i.ONE * (PITCH + 3) or expected.size() != (PITCH + 1) * (PITCH + 1):
		return false
	for z in PITCH + 1:
		for x in PITCH + 1:
			if mask.get_pixel(x + 1, z + 1).r8 != expected[z * (PITCH + 1) + x]:
				printerr("Runtime mask differs from saved paint at ", Vector2i(x, z))
				return false
	return true


func _falloff(image: Image, uv: Vector4, origin_x: float) -> bool:
	# Walk from the fully frozen seam towards the desert on both partitions.
	for distance: int in [0, 20, 25, 30, 40]:
		var x := 64 - distance if origin_x < 0 else distance
		var u := clampi(floori((x * uv.x + uv.z) * image.get_width()), 0, image.get_width() - 1)
		var v := clampi(floori((32 * uv.y + uv.w) * image.get_height()), 0, image.get_height() - 1)
		var value := image.get_pixel(u, v).r8
		var expected := 255 if distance <= 20 else (128 if distance == 25 else 0)
		if absi(value - expected) > 1:
			return false
	return true


func _masks(terrains: Array[Terrain]) -> Array:
	var masks := []
	for terrain in terrains:
		var image := terrain.get_paint_target_image(TARGET)
		if not image or image.get_size() != Vector2i.ONE * (PITCH + 1):
			return []
		masks.append(image.get_data())
	return masks


func _paint(left: StreamingWorld, terrains: Array[Terrain]) -> bool:
	var camera := Camera3D.new()
	root.add_child(camera)
	var view := Preview.new(current_scene, FileAccess.get_sha256(_level_path), camera)
	if not view.select(left, Vector2i.ZERO).ok or not view.sculpt({"command": "brush", "target": "layer_1"}).ok \
			or not view._partitions:
		return false
	for x in range(-3, 4):
		if not view._partitions.sample(Vector3(x, 30, 0), Vector3.DOWN, 6, 1, false,
				0.1, x == -3, "layer_1", 0.5, 1, "paint", {}):
			printerr("Cross-border stroke failed ", view._partitions.failure())
			return false
	var ended := view._command("end")
	var painted := _masks(terrains)
	if not ended.ok or ended.dirty_cells != 2 or painted.size() != 2:
		printerr(ended)
		return false
	var middle := (PITCH >> 1) * (PITCH + 1)
	if painted[0][middle + PITCH - 4] == 0 or painted[1][middle + 4] == 0:
		return false
	for z in PITCH + 1:
		if painted[0][z * (PITCH + 1) + PITCH] != painted[1][z * (PITCH + 1)]:
			printerr("Mismatched painted seam at ", z)
			return false
	var blank := PackedByteArray()
	blank.resize((PITCH + 1) * (PITCH + 1))
	if not view.sculpt({"command": "undo"}).ok or _masks(terrains) != [blank, blank] \
			or not view.sculpt({"command": "redo"}).ok or _masks(terrains) != painted:
		printerr("Grouped paint history did not restore both masks")
		return false
	var saved := view.sculpt({"command": "save"})
	if not saved.ok or saved.dirty or saved.baked_cells != 2:
		printerr("Grouped bake failed ", saved)
		return false
	var file := FileAccess.open(_snapshot, FileAccess.WRITE)
	return file != null and file.store_var(painted)
