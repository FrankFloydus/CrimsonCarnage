@tool
extends SceneTree

# Use --headless --path DreadOrigin --script <this script> -- <mode>.
# Run create (with --editor), baseline, failure, corrupt, interrupted.
# Run controls for Tab and V on a clean fixture. It leaves no edits on disk.
# Use stroke or drag across world (0, 0, 0) in the Kit. Run verify, then
# inspect and optionally editor_save (both with --editor). After editor_save,
# run verify_editor in the game. Run paint and verify_paint in separate game
# processes after the height checks or directly after baseline. Finish with cleanup.
const MaterialFixture := preload("terrain_material_fixture.gd")
const BINARY_HEADER := preload("../bridge/material_binary_header.gd")
const TerrainPreview := preload("../bridge/terrain_preview.gd")
const SCENE := "res://scenes/levels/terrain_seam_test.tscn"
const MATERIAL := "res://materials/landscape/terrain_seam_test.tres"
const METAL := "res://materials/landscape/terrain_seam_test_metal.tres"
const SAND := "res://materials/landscape/terrain_seam_test_sand.tres"
const LEVEL_FILES := [SCENE, MATERIAL, METAL, SAND]
const STORE := "res://data/landscape/terrain_seam_test"
const MARKER := STORE + "/.terrain_seam_test"
const FILES := [
	"cell_0_0.scn", "cell_1_0.scn", "ground_material.res",
	"heightfield.res", "heightfield_lod.res", "foliage.res",
]
const SEGMENTS := 127
const SIDE := SEGMENTS + 1
const SIZE := 128
const GRID := Vector2i(2, 1)
const OFFSET := Vector3(-128, 0, -64)

var _blocked_file := ""


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := args[0] if args.size() == 1 else ""
	var ok := false
	if mode == "create" and Engine.is_editor_hint():
		ok = _create()
	elif not FileAccess.file_exists(MARKER):
		printerr("No owned fixture. Use --editor for create and omit it for runtime checks.")
	elif mode == "cleanup":
		ok = _cleanup()
	elif mode in ["paint", "verify_paint"] and not Engine.is_editor_hint():
		ok = await _paint(mode == "verify_paint")
	elif mode in ["stroke", "controls"] and not Engine.is_editor_hint():
		ok = await _stroke(mode == "controls")
	elif mode in ["inspect", "editor_save"] and Engine.is_editor_hint():
		ok = await _editor_round_trip(mode == "editor_save")
	elif mode in ["failure", "corrupt", "interrupted"] and not Engine.is_editor_hint():
		ok = await _failed_bake(mode)
	elif mode in ["baseline", "verify", "verify_editor"] and not Engine.is_editor_hint():
		ok = await _runtime(mode)
	print("Terrain round trip %s %s" % [mode, "PASS" if ok else "FAIL"])
	quit(0 if ok else 1)


func _create() -> bool:
	if LEVEL_FILES.any(FileAccess.file_exists) or DirAccess.dir_exists_absolute(STORE):
		printerr("Refusing to overwrite an existing level, material or terrain directory.")
		return false
	for folder: String in [SCENE.get_base_dir(), MATERIAL.get_base_dir(), STORE.get_base_dir()]:
		if DirAccess.make_dir_recursive_absolute(folder) != OK:
			return false
	if DirAccess.make_dir_absolute(STORE) != OK:
		return false
	var marker := FileAccess.open(MARKER, FileAccess.WRITE)
	if not marker:
		return false
	marker.store_line(SCENE)
	marker.close()
	var material := WeatherMaterial3D.new()
	material.resource_name = "Terrain Seam Test"
	material.albedo_color = Color(0.65, 0.53, 0.32)
	material.roughness = 0.92
	if ResourceSaver.save(material, MATERIAL) != OK:
		return false
	var metal := WeatherMaterial3D.new()
	metal.resource_name = "Terrain Seam Test Metal"
	metal.albedo_color = Color(0.13, 0.26, 0.41)
	metal.metallic = 0.88
	metal.roughness = 0.24
	if ResourceSaver.save(metal, METAL) != OK:
		return false
	if not MaterialFixture.save_surface(SAND, "dune_sand"):
		return false
	var level := Node3D.new()
	level.name = "TerrainSeamTest"
	var world := StreamingWorld.new()
	world.name = "Terrain"
	world.position = OFFSET
	world.cell_size = SIZE
	world.world_size = GRID * SIZE
	world.load_distance = SIZE
	world.show_cell_grid = false
	world.show_runtime_debug = false
	world.streaming_source = ^"../Player"
	level.add_child(world)
	world.owner = level
	var terrain := Terrain.new()
	terrain.name = "Terrain"
	world.add_child(terrain)
	terrain.owner = level
	terrain.storage_path = STORE
	var ok := _bake_flat(terrain, load(MATERIAL))
	if ok:
		var sky_scene := load("res://addons/dynamic_sky/dynamic_sky.tscn") as PackedScene
		var sky := sky_scene.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as DynamicSky
		sky.time_of_day = 11.0
		sky.start_weather = load("res://addons/dynamic_sky/presets/clear.tres")
		level.add_child(sky)
		sky.owner = level
		var player_scene := load("res://scenes/player/player.tscn") as PackedScene
		var player := player_scene.instantiate(PackedScene.GEN_EDIT_STATE_INSTANCE) as CharacterBody3D
		player.position = Vector3(-3.0, 0.25, 16.0)
		player.set("capture_pointer_on_boot", false)
		level.add_child(player)
		player.owner = level
		var packed := PackedScene.new()
		ok = packed.pack(level) == OK and ResourceSaver.save(packed, SCENE) == OK
	level.free()
	if ok:
		print("Created %s at %s" % [SCENE, STORE])
	return ok


func _bake_flat(terrain: Terrain, material: Material) -> bool:
	var mask := Image.create_empty(2 * SEGMENTS + 1, SIDE, false, Image.FORMAT_L8)
	mask.fill_rect(Rect2i(SEGMENTS - 4, 20, 9, 8), Color.WHITE)
	if not terrain._create_landscape_from_data(
		GRID, SIZE, SEGMENTS, PackedFloat32Array(), {&"layer_1": mask}, true
	):
		return false
	terrain.sculpt_resolution = SEGMENTS
	terrain.set_paint_target_material(&"base", material)
	terrain.set_paint_target_material(&"layer_1", load(METAL))
	# Off-tree native tools take terrain-local coordinates.
	terrain.apply_height_visibility_brush(Vector3(24, 0, 24), 6.0, true)
	var shrub := FoliageType.new()
	shrub.source = load("res://models/vegetation/plants/leafless_low_scrub/leafless_low_scrub_01.tscn")
	terrain.set_foliage_types([shrub])
	if terrain.apply_foliage_brush(Vector3(200, 0, 40), 2.0, 1.0, 1.0, 0, Terrain.FOLIAGE_SINGLE, 1) != 1:
		printerr("Failed to place the fixture shrub.")
		return false
	var started := Time.get_ticks_usec()
	var result := terrain.save_terrain()
	print("Initial bake in %.2f ms, status %s" % [(Time.get_ticks_usec() - started) / 1000.0, error_string(result)])
	return result == OK


func _unchanged_data() -> Dictionary:
	var source := load(STORE + "/heightfield.res") as Image
	var data := {
		"scene": FileAccess.get_sha256(SCENE),
		"references": ResourceLoader.get_dependencies(SCENE),
		"foliage": FileAccess.get_sha256(STORE + "/foliage.res"),
	}
	for path in LEVEL_FILES:
		var header := FileAccess.open(path, FileAccess.READ).get_line()
		data[path] = ResourceUID.text_to_id(header.get_slice('uid="', 1).get_slice('"', 0))
	for name in FILES:
		data[name] = BINARY_HEADER.uid(STORE.path_join(name))
	for key in source.get_meta_list():
		var value: Variant = source.get_meta(key)
		if key == &"terrain_height_edit_layers":
			value = value.duplicate(true)
			for layer: Dictionary in value.layers:
				layer.erase("blocks")
		data[key] = value
	return data


func _cleanup() -> bool:
	var marker := FileAccess.open(MARKER, FileAccess.READ)
	if not marker or marker.get_line() != SCENE:
		return false
	marker.close()
	var directory := DirAccess.open(STORE)
	if not directory or directory.get_directories().size() > 0:
		return false
	for name in directory.get_files():
		if name not in FILES and name != MARKER.get_file():
			printerr("Unexpected file in test storage, refusing cleanup: ", name)
			return false
	for path in LEVEL_FILES:
		if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK:
			return false
	for name in FILES:
		if directory.file_exists(name) and directory.remove(name) != OK:
			return false
	directory = null
	# The preview publishes a notification on palette saves. Leave no stale
	# refresh request pointing at this disposable level after teardown.
	var event := TerrainPreview.Publication.DIRECTORY.path_join((SCENE + "\n").sha256_text() + ".event")
	if FileAccess.file_exists(event):
		var notice := FileAccess.open(event, FileAccess.READ)
		if notice == null or notice.get_line() != SCENE or not notice.get_line().is_empty():
			return false
		notice.close()
		if DirAccess.remove_absolute(event) != OK:
			return false
	return DirAccess.remove_absolute(MARKER) == OK and DirAccess.remove_absolute(STORE) == OK


func _runtime(mode: String) -> bool:
	var edited := mode != "baseline"
	var marker := FileAccess.open(MARKER, FileAccess.READ)
	if marker.get_line() != SCENE:
		return false
	var current := _unchanged_data()
	for path in LEVEL_FILES + FILES:
		if current[path] == ResourceUID.INVALID_ID:
			printerr("No saved UID for ", path)
			return false
	if edited:
		var original: Dictionary = marker.get_var()
		if mode == "verify_editor":
			# Editor Ctrl+S serializes the live Sun and Moon transforms.
			original.erase("scene")
			current.erase("scene")
		if original != current:
			for key in original:
				if not current.has(key) or original[key] != current[key]:
					printerr("Changed fixture identity or unrelated data: ", key)
			return false
	marker.close()
	if change_scene_to_file(SCENE) != OK:
		return false
	await scene_changed
	for tick in 5:
		await physics_frame
	var world := current_scene.get_node("Terrain") as StreamingWorld
	var terrain := world.get_node("Terrain") as Terrain
	var player := current_scene.get_node("Player") as CharacterBody3D
	player.set_physics_process(false)
	var ready := world.get_diagnostics()
	print("Runtime %d active cells, LOD ready %s" % [ready.active_cells, ready.terrain_lod_ready])
	if ready.active_cells != 2 or not ready.terrain_lod_ready or terrain.get_foliage_instance_count(0) != 1:
		return false
	var source := load(STORE + "/heightfield.res") as Image
	if mode == "verify_editor":
		if source.get_pixel(32, 79).r < 0.24:
			return false
		var ground_uid := ResourceUID.id_to_text(current["ground_material.res"])
		var left := ResourceLoader.get_dependencies(STORE + "/cell_0_0.scn")
		print("Ground material UID ", ground_uid, ", editor tile references ", left)
		if left.is_empty() or left[0].get_slice("::", 0) != ground_uid:
			return false
	var index := _check_seam(source, edited)
	if index < 0:
		return false
	if not _check_collision(world, player, source, index):
		return false
	if not await _cross(world, player, source, index, 1):
		return false
	# Unload both tiles, force an origin shift and bring back the right one first.
	world.load_distance = 0
	player.global_position = Vector3(512, 10, 0)
	for tick in 5:
		await physics_frame
	if world.get_diagnostics().active_cells != 0:
		return false
	player.global_position = Vector3(64, 10, 0) - world.get_origin_offset()
	for tick in 5:
		await physics_frame
	var right := world.get_diagnostics()
	print("Only right tile loaded, %d distant cells and %d stitched edges" % [
		right.terrain_lod_cell_count, right.terrain_lod_stitched_edges,
	])
	if right.cell != Vector2i.RIGHT or right.active_cells != 1 or right.terrain_lod_cell_count < 1:
		return false
	if right.terrain_lod_stitched_edges < 1:
		return false
	world.load_distance = SIZE
	for tick in 5:
		await physics_frame
	var reopened := world.get_diagnostics()
	print("Rebased to %s, %d active cells" % [reopened.origin_cell, reopened.active_cells])
	if reopened.active_cells != 2 or reopened.origin_shifts < 1:
		return false
	if not _check_collision(world, player, source, index):
		return false
	if not await _cross(world, player, source, index, -1):
		return false
	if not edited:
		# Compare the actual on-disk UIDs. Runtime path caches can lag a new bake.
		marker = FileAccess.open(MARKER, FileAccess.WRITE)
		marker.store_line(SCENE)
		marker.store_var(current)
		marker.close()
	return true


func _check_seam(source: Image, edited: bool) -> int:
	var lod := load(STORE + "/heightfield_lod.res") as Image
	var lod_heights: PackedFloat32Array = lod.get_meta("terrain_edge_z")
	var lod_normals: PackedVector3Array = lod.get_meta("terrain_edge_normals_z")
	var surfaces: Array[Array] = []
	for tile in ["cell_0_0.scn", "cell_1_0.scn"]:
		var instance := load(STORE.path_join(tile)).instantiate() as Node3D
		var mesh := instance.get_node("Terrain") as MeshInstance3D
		surfaces.append(mesh.mesh.surface_get_arrays(0))
		instance.free()
	var high := 0.0
	var peak := SIDE >> 1
	var normal_delta := 0.0
	var lod_delta := 0.0
	for z in SIDE:
		var a := z * SIDE + SEGMENTS
		var b := z * SIDE
		var height := source.get_pixel(SEGMENTS, z).r
		if absf(height) > absf(high):
			peak = z
			high = height
		if height != surfaces[0][Mesh.ARRAY_VERTEX][a].y or height != surfaces[1][Mesh.ARRAY_VERTEX][b].y:
			printerr("Mesh and source diverge at ", z)
			return -1
		if height != lod_heights[SIDE + z] or surfaces[0][Mesh.ARRAY_TEX_UV][a] != surfaces[1][Mesh.ARRAY_TEX_UV][b]:
			printerr("LOD or UV mismatch at ", z)
			return -1
		var normal: Vector3 = surfaces[0][Mesh.ARRAY_NORMAL][a]
		normal_delta = maxf(normal_delta, normal.distance_to(surfaces[1][Mesh.ARRAY_NORMAL][b]))
		lod_delta = maxf(lod_delta, normal.distance_to(lod_normals[SIDE + z]))
	print("Shared samples %d, peak %.6f m at %d, maximum normal delta %.8f, LOD %.8f" % [
		SIDE, high, peak, normal_delta, lod_delta,
	])
	if normal_delta > 0.00001 or lod_delta > 0.0002 or edited == is_zero_approx(high):
		return -1
	return peak


func _ray(player: CharacterBody3D, at: Vector3) -> Dictionary:
	var query := PhysicsRayQueryParameters3D.create(at + Vector3.UP * 128, at + Vector3.DOWN * 128)
	query.exclude = [player.get_rid()]
	return player.get_world_3d().direct_space_state.intersect_ray(query)


func _sample_position(x: int, z: int) -> Vector3:
	return OFFSET + Vector3(x, 0, z) * (float(SIZE) / SEGMENTS)


func _check_collision(world: StreamingWorld, player: CharacterBody3D, source: Image, z: int) -> bool:
	var origin := world.get_origin_offset()
	var max_delta := 0.0
	for x in range(SEGMENTS - 3, SEGMENTS + 4):
		var hit := _ray(player, _sample_position(x, z) - origin)
		if hit.is_empty():
			printerr("Missing collision at ", x)
			return false
		max_delta = maxf(max_delta, absf(hit.position.y - source.get_pixel(x, z).r))
	var hole := OFFSET + Vector3(24, 0, 24) - origin
	var open := _ray(player, hole).is_empty() and not _ray(player, hole + Vector3.RIGHT * 10).is_empty()
	print("Jolt seam max height delta %.7f m, hole intact %s" % [max_delta, open])
	return open and max_delta < 0.003


func _cross(
	world: StreamingWorld, player: CharacterBody3D, source: Image, z: int, direction: int
) -> bool:
	var start := SEGMENTS - 2 * direction
	player.global_position = _sample_position(start, z) - world.get_origin_offset()
	player.global_position += Vector3.UP * (source.get_pixel(start, z).r + 0.1)
	player.reset_physics_interpolation()
	for tick in 100:
		player.velocity = Vector3(direction * 4.5, -1.0, 0.0)
		player.move_and_slide()
		await physics_frame
		if tick > 12 and not player.is_on_floor():
			printerr("Player lost ground at ", player.global_position)
			return false
		var position := player.global_position + world.get_origin_offset()
		if position.x * direction > 2.0:
			print("Player crossed in %d ticks to %s" % [tick + 1, position])
			return true
	return false


func _published_hashes() -> Dictionary:
	var hashes := {}
	for path in LEVEL_FILES:
		hashes[path] = FileAccess.get_sha256(path)
	for name in FILES:
		hashes[name] = FileAccess.get_sha256(STORE.path_join(name))
	return hashes


func _obstruct_staging(completed: int, total: int, corrupt: bool) -> void:
	if completed != (total if corrupt else 0):
		return
	var prefix := ".bake-%d-" % OS.get_process_id()
	for name in DirAccess.get_directories_at(STORE):
		if name.begins_with(prefix):
			var blocker := STORE.path_join(name).path_join("cell_1_0.scn")
			if corrupt and FileAccess.file_exists(blocker):
				var damaged := FileAccess.open(blocker, FileAccess.WRITE)
				if damaged:
					damaged.store_32(0)
					damaged.close()
					_blocked_file = blocker
			elif not corrupt and DirAccess.make_dir_absolute(blocker) == OK:
				_blocked_file = blocker
			return


func _interrupted(terrain: Variant, hashes: Dictionary) -> bool:
	var stage := STORE.path_join(".bake-test")
	if DirAccess.make_dir_absolute(stage) != OK:
		return false
	var previous := stage.path_join("previous_heightfield.res")
	var file := FileAccess.open(previous, FileAccess.WRITE)
	if not file:
		DirAccess.remove_absolute(stage)
		return false
	file.store_line("Test interruption")
	file.close()
	var result: Dictionary = terrain.open_sculpt_session(current_scene, hashes[SCENE])
	print("Interrupted publication ", result)
	if DirAccess.remove_absolute(previous) != OK or DirAccess.remove_absolute(stage) != OK:
		return false
	var clean: Dictionary = terrain.open_sculpt_session(current_scene, hashes[SCENE])
	return not result.ok and clean.ok and not clean.dirty and hashes == _published_hashes()


func _failed_bake(mode: String) -> bool:
	if change_scene_to_file(SCENE) != OK:
		return false
	await scene_changed
	var terrain: Variant = current_scene.get_node("Terrain/Terrain")
	if terrain.storage_path != STORE or not terrain.has_signal("sculpt_bake_progress"):
		return false
	var hashes := _published_hashes()
	if mode == "interrupted":
		return _interrupted(terrain, hashes)
	var opened: Dictionary = terrain.open_sculpt_session(current_scene, hashes[SCENE])
	if not opened.ok:
		printerr(opened.error)
		return false
	var before: PackedFloat32Array = terrain.get_heights()
	if not terrain.sculpt_sample(Vector3(0, 40, 0), Vector3.DOWN, 7.0, 0.5, false, 0.05, true):
		return false
	var stroke: Dictionary = terrain.sculpt_command(&"end")
	var draft: PackedFloat32Array = terrain.get_heights()
	if not stroke.dirty or stroke.dirty_cells != 2 or before == draft:
		return false
	if terrain.connect("sculpt_bake_progress", _obstruct_staging.bind(mode == "corrupt")) != OK:
		return false
	var result: Dictionary = terrain.sculpt_command(&"save")
	print("Staging failure ", result)
	if _blocked_file.is_empty():
		return false
	var staging := _blocked_file.get_base_dir()
	if DirAccess.dir_exists_absolute(_blocked_file):
		DirAccess.remove_absolute(_blocked_file)
	if DirAccess.dir_exists_absolute(staging):
		DirAccess.remove_absolute(staging)
	if result.ok or not result.dirty or result.revision != opened.revision or draft != terrain.get_heights():
		return false
	if _published_hashes() != hashes or DirAccess.dir_exists_absolute(staging):
		return false
	var discarded: Dictionary = terrain.sculpt_command(&"discard")
	return discarded.ok and not discarded.dirty and before == terrain.get_heights()


func _editor_round_trip(save: bool) -> bool:
	var editor := Engine.get_singleton("EditorInterface")
	editor.open_scene_from_path(SCENE)
	for frame in 30:
		var level := editor.get_edited_scene_root() as Node
		if level and level.scene_file_path == SCENE and level.is_node_ready():
			var terrain := level.get_node("Terrain/Terrain") as Terrain
			if terrain.storage_path != STORE or terrain.owner != level:
				return false
			var source := load(STORE + "/heightfield.res") as Image
			if terrain.get_heights().to_byte_array() != source.get_data():
				printerr("Editor hydrated a different heightfield.")
				return false
			print("Godot editor matched %d height samples" % terrain.get_heights().size())
			if not save:
				return true
			var hashes := _published_hashes()
			terrain.begin_height_stroke()
			terrain.apply_height_brush(_sample_position(32, 79), 5.0, 0.25)
			var stroke := terrain.finish_height_stroke()
			if stroke.after.is_empty() or editor.get_edited_scene_root() != level:
				return false
			editor.mark_scene_as_unsaved()
			# Same path and editor transaction as Ctrl+S. The headless renderer
			# cannot capture the optional viewport thumbnail.
			editor.save_scene_as(SCENE, false)
			if terrain.has_unsaved_changes():
				return false
			var changed := _published_hashes()
			for name in ["heightfield.res", "heightfield_lod.res", "cell_0_0.scn"]:
				if hashes[name] == changed[name]:
					printerr("Expected an updated ", name)
					return false
			for name in ["cell_1_0.scn", "foliage.res", MATERIAL, METAL]:
				if hashes[name] != changed[name]:
					printerr("Unexpected change in ", name)
					return false
			source = ResourceLoader.load(STORE + "/heightfield.res", "Image", ResourceLoader.CACHE_MODE_IGNORE)
			print("Godot editor saved left sample %s m" % source.get_pixel(32, 79).r)
			return terrain.get_heights().to_byte_array() == source.get_data()
		await process_frame
	printerr("Godot editor did not open the test scene.")
	return false


func _key(preview: TerrainPreview, code: Key, pressed: bool) -> bool:
	var key := InputEventKey.new()
	key.keycode = code
	key.pressed = pressed
	return preview.handle_input(key)


func _controls(preview: TerrainPreview, camera: Camera3D, terrain: Terrain) -> bool:
	var heights := terrain.get_heights()
	var weights := terrain.get_paint_weights()
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_RIGHT
	mouse.pressed = true
	mouse.position = camera.unproject_position(Vector3.ZERO)
	if preview.handle_input(mouse) or preview.is_dragging() or preview.landscape_state().target != "layer_1":
		printerr("The first assigned paint layer must leave right-drag free to navigate.")
		return false
	if _key(preview, KEY_P, true) or _key(preview, KEY_SPACE, true):
		return false
	mouse.button_index = MOUSE_BUTTON_LEFT
	for tab_first in [true, false]:
		if not _key(preview, KEY_TAB, true) or not preview.landscape_state().paint_active:
			return false
		mouse.pressed = true
		if not preview.handle_input(mouse) or not preview.is_dragging():
			return false
		if tab_first:
			_key(preview, KEY_TAB, false)
			var motion := InputEventMouseMotion.new()
			motion.button_mask = MOUSE_BUTTON_MASK_LEFT
			motion.position = mouse.position + Vector2(3, 0)
			preview.handle_input(motion)
			if preview.is_dragging():
				printerr("Tab release did not end the temporary stroke.")
				return false
		mouse.pressed = false
		preview.handle_input(mouse)
		if not tab_first:
			_key(preview, KEY_TAB, false)
		var state := preview.sculpt({"command": "status"})
		if state.active or state.history_cursor != 1 or preview.landscape_state().paint_active \
				or heights != terrain.get_heights() or weights == terrain.get_paint_weights():
			printerr("Temporary paint did not make exactly one stroke ", state)
			return false
		var undone := preview.sculpt({"command": "undo"})
		if not undone.ok or undone.dirty or terrain.get_paint_weights() != weights:
			return false
		if not preview.sculpt({"command": "redo"}).ok or terrain.get_paint_weights() == weights:
			return false
		if not preview.sculpt({"command": "discard"}).ok or terrain.get_paint_weights() != weights:
			return false

	_key(preview, KEY_TAB, true)
	_key(preview, KEY_TAB, false)
	if not preview.landscape_state().paint_latched:
		return false
	_key(preview, KEY_TAB, true)
	mouse.pressed = true
	preview.handle_input(mouse)
	if terrain.get_heights() == heights:
		printerr("Holding Tab from Paint did not sculpt.")
		return false
	preview.cancel_stroke() # Same path as lost viewport focus.
	_key(preview, KEY_TAB, false)
	mouse.pressed = false
	preview.handle_input(mouse)
	if not preview.landscape_state().paint_active or terrain.get_heights() != heights:
		return false
	if not preview.sculpt({"command": "brush", "target": ""}).ok:
		return false
	mouse.pressed = true
	preview.handle_input(mouse)
	if preview.is_dragging() or preview.sculpt({"command": "status"}).dirty:
		printerr("Paint without a target changed the terrain.")
		return false
	mouse.pressed = false
	preview.handle_input(mouse)
	var motion := InputEventMouseMotion.new()
	motion.position = mouse.position
	preview.handle_input(motion)
	_key(preview, KEY_V, true)
	if not preview._radial:
		return false
	# Base, the manual material and Restore occupy three equal sectors.
	if preview._radial._rows[0].size() != 3 or preview._radial._rows[0][2].key != "@restore":
		printerr("Restore must stay separate from the base material.")
		return false
	motion.position = preview._radial._center + Vector2.UP.rotated(TAU / 3.0) * 94.0 * preview._radial._scale
	preview.handle_input(motion)
	_key(preview, KEY_V, false)
	if preview.landscape_state().target != "layer_1":
		printerr("The material ring did not restore the second slot.")
		return false
	_key(preview, KEY_V, true)
	motion.position = preview._radial._center + Vector2.UP.rotated(PI / 6) * 239.0 * preview._radial._scale
	preview.handle_input(motion)
	_key(preview, KEY_V, false)
	if preview.landscape_state().height_tool != "lower" or preview.landscape_state().paint_active:
		return false
	_key(preview, KEY_V, true)
	motion.position = preview._radial._center + Vector2.UP * 165.0 * preview._radial._scale
	preview.handle_input(motion)
	_key(preview, KEY_ESCAPE, true)
	_key(preview, KEY_V, false)
	if preview.landscape_state().paint_active:
		return false
	var radius: float = preview.landscape_state().radius
	var strength: float = preview.landscape_state().strength
	mouse.pressed = true
	mouse.ctrl_pressed = true
	mouse.shift_pressed = true
	if not preview.handle_input(mouse) or preview.is_dragging():
		return false
	motion.relative = Vector2(100, 0)
	motion.button_mask = MOUSE_BUTTON_MASK_LEFT
	if not preview.handle_input(motion) or not is_equal_approx(preview.landscape_state().radius, radius * 2):
		return false
	motion.relative = Vector2(-100, 0)
	preview.handle_input(motion)
	mouse.pressed = false
	preview.handle_input(mouse)
	mouse.pressed = true
	mouse.shift_pressed = false
	mouse.button_index = MOUSE_BUTTON_WHEEL_UP
	if not preview.handle_input(mouse) or not is_equal_approx(preview.landscape_state().strength, strength + 0.1):
		return false
	mouse.button_index = MOUSE_BUTTON_WHEEL_DOWN
	if not preview.handle_input(mouse) or not is_equal_approx(preview.landscape_state().strength, strength) \
			or not is_equal_approx(preview.landscape_state().radius, radius):
		return false
	print("Tab tap, both release orders, undo, redo, focus, no target, radial choice, radius and strength matched.")
	return terrain.get_paint_weights() == weights and terrain.get_heights() == heights


func _stroke(controls_only: bool) -> bool:
	var hashes := _published_hashes()
	if change_scene_to_file(SCENE) != OK:
		return false
	await scene_changed
	var world := current_scene.get_node("Terrain") as StreamingWorld
	var terrain := world.get_node("Terrain") as Terrain
	if terrain.storage_path != STORE or terrain.owner != current_scene:
		return false
	var camera := Camera3D.new()
	camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	root.add_child(camera)
	camera.look_at_from_position(Vector3(0, 40, 0), Vector3.ZERO, Vector3.FORWARD)
	camera.make_current()
	await process_frame
	var preview := TerrainPreview.new(current_scene, hashes[SCENE], camera)
	if not preview.select(world, Vector2i.ZERO).ok:
		return false
	var opened := preview.sculpt({"command": "brush", "radius": 7.0, "strength": 0.16})
	if not opened.ok:
		printerr(opened.error)
		return false
	if controls_only:
		return _controls(preview, camera, terrain) and hashes == _published_hashes()
	var before := terrain.get_heights()
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.pressed = true
	mouse.position = camera.unproject_position(Vector3(-5, 0, 0))
	if not preview.handle_input(mouse) or terrain.get_heights() == before:
		printerr("No initial sample at ", mouse.position, " camera ", camera.global_position,
				" ray ", camera.project_ray_normal(mouse.position), " status ", preview.sculpt({"command": "status"}))
		return false
	var canceled := preview.sculpt({"command": "cancel"})
	if not canceled.ok or canceled.dirty or canceled.can_undo or terrain.get_heights() != before:
		printerr("Cancel did not restore the original state ", canceled)
		return false

	if not preview.handle_input(mouse):
		return false
	for x in range(-4, 6):
		var motion := InputEventMouseMotion.new()
		motion.position = camera.unproject_position(Vector3(x, 0, 0))
		motion.button_mask = MOUSE_BUTTON_MASK_LEFT
		# TerrainPreview uses real elapsed time even under --fixed-fps.
		OS.delay_msec(16)
		if not preview.handle_input(motion):
			return false
		await process_frame
	mouse.position = camera.unproject_position(Vector3(5, 0, 0))
	mouse.pressed = false
	if not preview.handle_input(mouse):
		return false
	var edited := terrain.get_heights()
	var ended := preview.sculpt({"command": "status"})
	if ended.active or not ended.can_undo or ended.dirty_cells != 2 or edited == before:
		printerr("Stroke did not touch both cells ", ended)
		return false
	var undo := preview.sculpt({"command": "undo"})
	if not undo.ok or undo.can_undo or not undo.can_redo or undo.dirty or terrain.get_heights() != before:
		printerr("Undo failed ", undo)
		return false
	var redo := preview.sculpt({"command": "redo"})
	if not redo.ok or redo.can_redo or redo.dirty_cells != 2 or terrain.get_heights() != edited:
		printerr("Redo failed ", redo)
		return false
	if hashes != _published_hashes():
		return false
	print("Cancel, undo, redo matched all %d samples" % edited.size())
	var progress: Array[int] = []
	preview.status_changed.connect(func(state: Dictionary) -> void:
		if state.get("baking", false):
			progress.append(state.completed)
	)
	var saved := preview.sculpt({"command": "save"})
	print("Sculpt save ", saved, " progress ", progress)
	var status := preview.sculpt({"command": "status"})
	return saved.ok and saved.baked_cells == 2 and progress == [0, 1, 2] \
			and status.ok and status.enabled and status.can_undo and not status.dirty \
			and status.revision != opened.revision and status.revision == saved.revision \
			and terrain.get_heights() == edited


func _live_paint(world: StreamingWorld, expected: PackedByteArray) -> bool:
	# Inspect the actual streamed meshes and their shader bindings before opening
	# an edit session. Each mask includes one texel of padding on every edge.
	var masks: Array[Image] = [null, null]
	for tile: Node3D in world.get_node("LiveCells").get_children():
		var mesh := tile.get_node("Terrain") as MeshInstance3D
		var shader := mesh.get_active_material(0) as ShaderMaterial
		if not shader or not shader.get_shader_parameter("fine_paint_enabled"):
			printerr("No paint shader on ", tile.name)
			return false
		var pbr: Vector4 = shader.get_shader_parameter("paint_layer_1_pbr")
		if not is_equal_approx(pbr.x, 0.24) or not is_equal_approx(pbr.y, 0.88):
			printerr("Unexpected assigned layer on ", tile.name, " ", pbr)
			return false
		var index := 0 if tile.global_position.x + world.get_origin_offset().x < 0 else 1
		masks[index] = mesh.mesh.get_meta("terrain_fine_paint_mask") as Image
	if not masks[0] or not masks[1] or masks[0].get_size() != masks[1].get_size():
		return false
	var side := masks[0].get_width()
	for z in side:
		for x in 3:
			if masks[0].get_pixel(side - 3 + x, z) != masks[1].get_pixel(x, z):
				printerr("Paint mask seam mismatch at ", Vector2i(x, z))
				return false
	if not expected.is_empty():
		if side != SIDE + 2 or expected.size() != SIDE * (2 * SEGMENTS + 1):
			return false
		for tile in 2:
			for z in SIDE:
				for x in SIDE:
					var index := z * (2 * SEGMENTS + 1) + tile * SEGMENTS + x
					if masks[tile].get_pixel(x + 1, z + 1).r8 != expected[index]:
						printerr("Runtime mask differs from saved paint at ", Vector3i(tile, x, z))
						return false
	var weight := masks[1].get_pixel(1, side >> 1).r
	print("Runtime layer_1 PBR and %d shared mask texels matched, center %.3f" % [side * 3, weight])
	return is_zero_approx(weight) if expected.is_empty() else weight > 0.5


func _paint_opacity(terrain: Variant, center: Vector3) -> bool:
	var original: Dictionary = terrain.get_paint_weights()
	var key := &"layer_1"
	# Maximum opacity limits additions. A zero limit must not create history.
	if not terrain.paint_sample(center, Vector3.DOWN, 6.0, 1.0, false, 0.1, true, key, 0.5, 0.0):
		return false
	var empty: Dictionary = terrain.sculpt_command(&"end")
	if not empty.ok or empty.dirty or empty.can_undo or terrain.get_paint_weights() != original:
		printerr("Zero-opacity paint changed the terrain ", empty)
		return false
	for limit in [0.25, 0.90]:
		if not terrain.paint_sample(center, Vector3.DOWN, 8.0, 1.0, false, 0.1, true, key, 0.5, limit):
			return false
		var added: Dictionary = terrain.sculpt_command(&"end")
		var image: Image = terrain.get_paint_target_image(key)
		var weight := image.get_pixel(SEGMENTS, SIDE >> 1).r8
		if not added.ok or added.dirty_cells != 2 or weight != int(limit * 255.0):
			printerr("Paint opacity ", limit, " produced ", weight, " / 255")
			return false
	# Keep this dab inside the solid center of the previous, wider stroke.
	var strong: Dictionary = terrain.get_paint_weights()
	if not terrain.paint_sample(center, Vector3.DOWN, 2.0, 1.0, false, 0.1, true, key, 0.5, 0.25):
		return false
	var capped: Dictionary = terrain.sculpt_command(&"end")
	if not capped.ok or capped.history_cursor != 2 or terrain.get_paint_weights() != strong:
		printerr("A lower maximum reduced the existing 90% paint ", capped)
		return false
	var reset: Dictionary = terrain.sculpt_command(&"discard")
	print("Paint limits 0%, 25%, 90% and 90% followed by 25% preserved expected weights")
	return reset.ok and not reset.dirty and terrain.get_paint_weights() == original


func _paint_history(terrain: Variant, center: Vector3) -> bool:
	if not _paint_opacity(terrain, center):
		return false
	var original: Dictionary = terrain.get_paint_weights()
	if terrain.pick_paint_target(center, Vector3.DOWN, 6.0) != &"base" \
			or terrain.pick_paint_target(center, Vector3.UP, 6.0) != &"" \
			or terrain.paint_sample(center, Vector3.DOWN, 6.0, 1.0, false, 0.1, true, &"unassigned"):
		return false
	if not terrain.paint_sample(center, Vector3.DOWN, 6.0, 1.0, false, 0.1, true, &"layer_1") \
			or terrain.get_paint_weights() == original:
		return false
	var cancel: Dictionary = terrain.sculpt_command(&"cancel")
	if not cancel.ok or cancel.dirty or cancel.can_undo or terrain.get_paint_weights() != original:
		printerr("Paint cancel failed ", cancel)
		return false
	for x in range(-5, 6):
		var ray := center + Vector3.RIGHT * x
		if not terrain.paint_sample(ray, Vector3.DOWN, 6.0, 1.0, false, 0.1, x == -5, &"layer_1"):
			printerr("Paint rejected at ", ray)
			return false
	var ended: Dictionary = terrain.sculpt_command(&"end")
	var painted: Dictionary = terrain.get_paint_weights()
	if not ended.ok or not ended.can_undo or ended.dirty_cells != 2 or painted == original:
		printerr("Paint stroke failed ", ended)
		return false
	var undo: Dictionary = terrain.sculpt_command(&"undo")
	if not undo.ok or undo.dirty or not undo.can_redo or terrain.get_paint_weights() != original:
		printerr("Paint undo failed ", undo)
		return false
	var redo: Dictionary = terrain.sculpt_command(&"redo")
	if not redo.ok or redo.dirty_cells != 2 or redo.can_redo or terrain.get_paint_weights() != painted:
		printerr("Paint redo failed ", redo)
		return false
	# Shift-erase and restore base ignore the maximum opacity, even at zero.
	for target in [&"layer_1", &"base"]:
		if not terrain.paint_sample(center, Vector3.DOWN, 6.0, 1.0, target != &"base", 0.1, true, target, 0.5, 0.0) \
				or terrain.pick_paint_target(center, Vector3.DOWN, 6.0) != &"base":
			printerr("Paint erasure failed for ", target)
			return false
		cancel = terrain.sculpt_command(&"cancel")
		if not cancel.ok or not cancel.dirty or terrain.get_paint_weights() != painted:
			return false
	print("Paint cancel, undo, redo, erase and restore base matched complete weight maps")
	return true


func _paint(verify: bool) -> bool:
	var marker := FileAccess.open(MARKER, FileAccess.READ if verify else FileAccess.READ_WRITE)
	if not marker or marker.get_line() != SCENE or marker.get_position() >= marker.get_length():
		return false
	marker.get_var() # Preserve the height test's baseline.
	if verify and marker.get_position() >= marker.get_length():
		printerr("Run paint before verify_paint.")
		return false
	var expected: Dictionary = marker.get_var() if verify else {}
	var hashes := _published_hashes()
	if change_scene_to_file(SCENE) != OK:
		return false
	await scene_changed
	for tick in 5:
		await physics_frame
	var world := current_scene.get_node("Terrain") as StreamingWorld
	var terrain: Variant = world.get_node("Terrain")
	if terrain.storage_path != STORE or terrain.owner != current_scene or current_scene.scene_file_path != SCENE:
		return false
	if world.get_diagnostics().active_cells != 2 or terrain.get_paint_target_material(&"base") != load(MATERIAL) \
			or terrain.get_paint_target_material(&"layer_1") != load(METAL) \
			or not _live_paint(world, expected.get("mask", PackedByteArray())):
		return false
	if not terrain.has_method("paint_sample"):
		printerr("This build lacks terrain paint support.")
		return false
	var opened: Dictionary = terrain.open_sculpt_session(current_scene, hashes[SCENE])
	if not opened.ok or opened.dirty:
		printerr(opened.error)
		return false
	var center := Vector3(0, 40, 0) - world.get_origin_offset()
	var heights: PackedFloat32Array = terrain.get_heights()
	if not verify and not _paint_history(terrain, center):
		return false
	for x in [-3, 0, 3]:
		if terrain.pick_paint_target(center + Vector3.RIGHT * x, Vector3.DOWN, 6.0) != &"layer_1":
			printerr("Unexpected material at ", x)
			return false
	var mask: Image = terrain.get_paint_target_image(&"layer_1")
	if mask.get_pixel(SEGMENTS, 23).r < 0.99 or mask.get_pixel(SEGMENTS, SIDE >> 1).r < 0.5:
		return false
	var snapshot := {"mask": mask.get_data(), "heights": heights}
	for path in LEVEL_FILES + FILES:
		snapshot[path] = BINARY_HEADER.uid(STORE.path_join(path)) if path in FILES else hashes[path]
	if verify:
		var source := load(STORE + "/heightfield.res") as Image
		var lod := load(STORE + "/heightfield_lod.res") as Image
		if not source.has_meta("terrain_paint_weights") \
				or source.get_meta("terrain_paint_weights") != lod.get_meta("terrain_paint_weights"):
			return false
		if snapshot != expected or _published_hashes() != hashes:
			printerr("Restored terrain, material, or file identities differ from the paint publication.")
			return false
		print("Reopened %d paint and height samples with both assigned materials" % mask.get_data().size())
		return true
	if _published_hashes() != hashes or heights != terrain.get_heights():
		return false
	var saved: Dictionary = terrain.sculpt_command(&"save")
	print("Paint save ", saved)
	if not saved.ok or saved.dirty or not saved.can_undo \
			or saved.baked_cells != 2 or saved.revision == opened.revision:
		return false
	var after := _published_hashes()
	for name in FILES:
		var changed: bool = name not in ["ground_material.res", "foliage.res"]
		if changed != (hashes[name] != after[name]):
			printerr("Unexpected publish state for ", name)
			return false
	marker.store_var(snapshot)
	return true
