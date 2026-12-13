@tool
extends SceneTree

# Use separate --headless processes for create (with --editor), paint, verify and cleanup.
# The hidden fixture never enters the world catalogue. Pass 2048 after create for ultra.
# The optional probe mode checks every pitch in memory with the public script brush.
# The optional partitions mode (with --editor) checks gutters across two stores.
const STORE := "res://.terrain_paint_resolution_test"
const SCENE := STORE + "/grid.tscn"
const OWNER := STORE + "/.test"
const SIZE := 125
const GRID := Vector2i(2, 1)
const SCULPT := 127
const TARGET := &"layer_1"
const FILES := [
	"cell_0_0.scn", "cell_1_0.scn", "ground_material.res", "heightfield.res",
	"heightfield_lod.res", "grid.tscn",
]


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := args[0] if not args.is_empty() else ""
	var ok := false
	if mode == "probe":
		ok = _probe()
	elif mode == "partitions" and Engine.is_editor_hint():
		ok = _partitions()
	elif mode == "create_dense" and Engine.is_editor_hint():
		ok = _create(128, 510)
	elif mode == "create" and Engine.is_editor_hint():
		var pitch := args[1].to_int() if args.size() > 1 else 1024
		ok = _create(pitch)
	elif FileAccess.file_exists(OWNER) and FileAccess.get_file_as_string(OWNER) == SCENE:
		if mode == "cleanup":
			ok = _cleanup()
		elif mode == "startup" and not Engine.is_editor_hint():
			ok = await _check_dense_startup()
		elif mode in ["paint", "verify"] and not Engine.is_editor_hint():
			ok = await _exercise(mode == "verify")
	print("Paint resolution %s %s" % [mode, "PASS" if ok else "FAIL"])
	quit(0 if ok else 1)


func _probe() -> bool:
	for pitch: int in [128, 256, 512, 1024, 2048]:
		var terrain := Terrain.new()
		terrain.paint_resolution = pitch
		var ok := _script_brush(terrain, pitch)
		terrain.free()
		if not ok:
			printerr("Paint probe failed for ", pitch)
			return false
	return true


func _script_brush(terrain: Terrain, pitch: int) -> bool:
	# Check both finer and coarser masks on the same detailed geometry.
	if not terrain.create_flat(GRID, SIZE, 510):
		return false
	var original := terrain.get_heights()
	var position := Vector3(SIZE, 0, SIZE * 0.5)
	var center := Vector2i(pitch, pitch >> 1)
	var radius := 1.5 * SIZE / pitch
	terrain.apply_paint_brush(position, radius, 1, 0, 1, 1)
	var image := terrain.get_paint_target_image(TARGET)
	if image.get_size() != GRID * pitch + Vector2i.ONE or image.get_pixelv(center).r8 != 255:
		return false
	if image.get_pixelv(center + Vector2i.RIGHT).r8 != 255 or image.get_pixelv(center + Vector2i(2, 0)).r8 != 0:
		return false
	terrain.apply_paint_brush(position, radius, 1, 0, 1, 0)
	if terrain.get_paint_target_image(TARGET).get_pixelv(center).r8 != 0:
		return false
	if not terrain.set_paint_target_image(TARGET, image):
		return false
	return terrain.get_paint_target_image(TARGET).get_data() == image.get_data() and terrain.get_heights() == original


func _partitions() -> bool:
	if DirAccess.dir_exists_absolute(STORE) or DirAccess.make_dir_absolute(STORE) != OK:
		return false
	var level := Node3D.new()
	var ok := _check_partition_masks(level)
	level.free()
	for side in ["left", "right"]:
		var path := STORE.path_join(side)
		var folder := DirAccess.open(path)
		if folder:
			for file in FILES:
				if folder.file_exists(file) and folder.remove(file) != OK:
					return false
			folder = null
			if DirAccess.remove_absolute(path) != OK:
				return false
	return DirAccess.remove_absolute(STORE) == OK and ok


func _check_partition_masks(level: Node3D) -> bool:
	var terrains: Array[Terrain] = []
	for x in 2:
		var region := StreamingWorld.new()
		level.add_child(region)
		region.set_meta(&"cell_offset", Vector2i(x, 0))
		region.cell_size = SIZE
		region.world_size = Vector2i.ONE * SIZE
		region.position.x = x * SIZE
		var terrain := Terrain.new()
		region.add_child(terrain)
		terrain.storage_path = STORE.path_join("left" if x == 0 else "right")
		terrain.paint_resolution = 128
		if not terrain.create_flat(Vector2i.ONE, SIZE, SCULPT):
			return false
		# Three distinct adjacent values distinguish real gutters from a clamped edge.
		var image := Image.create_empty(129, 129, false, Image.FORMAT_L8)
		for z in 129:
			image.set_pixel(128 if x == 0 else 0, z, Color8(100, 0, 0))
			image.set_pixel(127 if x == 0 else 1, z, Color8(20 if x == 0 else 200, 0, 0))
		if not terrain.set_paint_target_image(TARGET, image):
			return false
		terrains.append(terrain)
	for terrain in terrains:
		if terrain.save_terrain() != OK:
			return false
	if not _check_gutters():
		return false
	# Re-bake the left tile while the adjacent source is unloaded.
	var packed := PackedScene.new()
	if packed.pack(terrains[1]) != OK:
		return false
	var parent := terrains[1].get_parent()
	terrains[1].free()
	var unloaded := packed.instantiate() as Terrain
	parent.add_child(unloaded)
	if not unloaded.get_heights().is_empty():
		return false
	terrains[0].apply_paint_brush(Vector3(50, 0, 50), 8, 1, 0, 1, 1)
	return terrains[0].has_unsaved_changes() and terrains[0].save_terrain() == OK and _check_gutters()


func _check_gutters() -> bool:
	for side in ["left", "right"]:
		# Hidden stores are skipped by the editor's UID scan.
		var material_path := STORE.path_join(side + "/ground_material.res")
		var uid := ResourceLoader.get_resource_uid(material_path)
		var register_uid := uid != ResourceUID.INVALID_ID and not ResourceUID.has_id(uid)
		if register_uid:
			ResourceUID.add_id(uid, material_path)
		var scene := ResourceLoader.load(STORE.path_join(side + "/cell_0_0.scn"), "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
		if register_uid:
			ResourceUID.remove_id(uid)
		if scene == null:
			return false
		var tile := scene.instantiate()
		var mesh := tile.get_node("Terrain") as MeshInstance3D
		var mask := mesh.mesh.get_meta("terrain_fine_paint_mask") as Image
		tile.free()
		if not mask or mask.get_size() != Vector2i(131, 131):
			return false
		for z in 131:
			for x in 3:
				var sample := mask.get_pixel(x + (128 if side == "left" else 0), z).r8
				if sample != [20, 100, 200][x]:
					printerr("Incorrect gutter at ", side, " ", Vector2i(x, z), " value ", sample)
					return false
	return true


func _check_dense_startup() -> bool:
	# Two 510-segment cells exceed the moving prefetch limit. Check the
	# actual Jolt path rather than relying on a machine-specific time limit.
	if change_scene_to_file(SCENE) != OK:
		return false
	await scene_changed
	await physics_frame
	var world := current_scene.get_node("World") as StreamingWorld
	var stats := world.get_diagnostics()
	print("Dense startup cells ", stats.active_cells, " cached ", stats.get("startup_collision_prebuilds", 0))
	if stats.active_cells != 2 or stats.get("startup_collision_prebuilds", 0) != 2:
		return false
	for x in 2:
		var body := world.get_node("LiveCells/Cell_%d_0/TerrainBody" % x) as StaticBody3D
		var shape := body.get_node("TerrainCollision").shape as ConcavePolygonShape3D
		if shape.get_faces().size() != 6 * 510 * 510:
			return false
		var center := body.to_global(Vector3(0.5, 0, 0.5) * SIZE)
		var ray := PhysicsRayQueryParameters3D.create(center + Vector3.UP, center - Vector3.UP)
		if world.get_world_3d().direct_space_state.intersect_ray(ray).get("collider") != body:
			return false
	return true


func _create(pitch: int, segments := SCULPT) -> bool:
	if pitch not in [128, 256, 512, 1024, 2048] or DirAccess.dir_exists_absolute(STORE):
		return false
	if DirAccess.make_dir_absolute(STORE) != OK:
		return false
	var marker := FileAccess.open(OWNER, FileAccess.WRITE)
	if not marker:
		return false
	marker.store_string(SCENE)
	marker.close()
	var level := Node3D.new()
	level.name = "PaintGrid"
	var source := Node3D.new()
	source.name = "Source"
	level.add_child(source)
	source.owner = level
	var world := StreamingWorld.new()
	world.name = "World"
	world.cell_size = SIZE
	world.world_size = GRID * SIZE
	world.load_distance = SIZE
	world.position = Vector3(-SIZE, 0, -SIZE * 0.5)
	world.streaming_source = ^"../Source"
	level.add_child(world)
	world.owner = level
	var terrain := Terrain.new()
	terrain.name = "Terrain"
	world.add_child(terrain)
	terrain.owner = level
	terrain.storage_path = STORE
	terrain.paint_resolution = pitch
	terrain.sculpt_resolution = segments
	var ok := terrain._create_landscape_from_data(GRID, SIZE, segments, PackedFloat32Array(), {}, true)
	terrain.set_paint_target_material(&"base", WeatherMaterial3D.new())
	terrain.set_paint_target_material(TARGET, WeatherMaterial3D.new())
	var scene := PackedScene.new()
	ok = ok and terrain.save_terrain() == OK and scene.pack(level) == OK and ResourceSaver.save(scene, SCENE) == OK
	level.free()
	return ok


func _exercise(verify: bool) -> bool:
	if change_scene_to_file(SCENE) != OK:
		return false
	await scene_changed
	for tick in 5:
		await physics_frame
	var world := current_scene.get_node("World") as StreamingWorld
	var terrain := world.get_node("Terrain") as Terrain
	var pitch := terrain.paint_resolution
	if pitch <= 0 or world.get_diagnostics().active_cells != 2:
		return false
	var state := terrain.open_sculpt_session(current_scene)
	if not state.ok:
		printerr(state.error)
		return false
	var heights := terrain.get_heights()
	if heights.size() != (2 * SCULPT + 1) * (SCULPT + 1):
		return false
	var image := terrain.get_paint_target_image(TARGET)
	if image.get_size() != GRID * pitch + Vector2i.ONE:
		return false
	var center := Vector2i(pitch, pitch >> 1)
	print("Height pitch ", SCULPT, " paint pitch ", pitch, " grid ", image.get_size())
	if verify:
		return _verify(world, image, pitch)
	var before := terrain.get_paint_weights()
	var radius := 2.5 * SIZE / pitch
	# At 1024 samples the brush diameter is smaller than one height interval.
	var ray := Vector3(0, 40, 0) - world.get_origin_offset()
	if not terrain.paint_sample(ray, Vector3.DOWN, radius, 1.0, false, 0.1, true, TARGET, 0.0):
		return false
	state = terrain.sculpt_command(&"end")
	var after := terrain.get_paint_weights()
	if not state.ok or state.dirty_cells != 2 or before == after or heights != terrain.get_heights():
		printerr(state)
		return false
	image = terrain.get_paint_target_image(TARGET)
	for offset in [-1, 0, 1]:
		if image.get_pixelv(center + Vector2i(offset, 0)).r8 != 255:
			return false
	if image.get_pixelv(center + Vector2i(4, 0)).r8 != 0:
		return false
	if not terrain.sculpt_command(&"undo").ok or terrain.get_paint_weights() != before:
		return false
	if not terrain.sculpt_command(&"redo").ok or terrain.get_paint_weights() != after:
		return false
	for tool: StringName in [&"smooth", &"flatten", &"noise"]:
		var settings := {&"target_weight": 0.4} if tool == &"flatten" else {&"direction": 2, &"noise_scale": 8.0}
		if not terrain.paint_sample(ray, Vector3.DOWN, radius * 2, 1.0, false, 0.1, true, TARGET, 0.0, 1, tool, settings):
			return false
		var changed := terrain.get_paint_target_image(TARGET).get_pixelv(center).r8
		if changed >= 255 or (tool == &"flatten" and changed != 102) or terrain.get_heights() != heights:
			printerr(tool, " mask center ", changed)
			return false
		if not terrain.sculpt_command(&"cancel").ok or terrain.get_paint_weights() != after:
			return false
	state = terrain.sculpt_command(&"save")
	print("Paint radius ", radius, " m, bake ", state)
	return state.ok and not state.dirty and state.baked_cells == 2


func _verify(world: StreamingWorld, image: Image, pitch: int) -> bool:
	var masks: Array[Image] = [null, null]
	for tile: Node3D in world.get_node("LiveCells").get_children():
		var index := 0 if tile.global_position.x + world.get_origin_offset().x < 0 else 1
		var mesh := tile.get_node("Terrain") as MeshInstance3D
		masks[index] = mesh.mesh.get_meta("terrain_fine_paint_mask") as Image
		var shader := mesh.get_active_material(0) as ShaderMaterial
		if not masks[index] or masks[index].get_size() != Vector2i.ONE * (pitch + 3):
			return false
		if not shader or not shader.get_shader_parameter("fine_paint_enabled"):
			return false
	if not masks[0] or not masks[1] or image.get_pixel(pitch, pitch >> 1).r8 != 255:
		return false
	for z in pitch + 3:
		for x in 3:
			var shared := masks[0].get_pixel(pitch + x, z)
			if shared != masks[1].get_pixel(x, z):
				return false
			if shared.r8 != image.get_pixel(pitch + x - 1, clampi(z - 1, 0, pitch)).r8:
				return false
	print("Matched ", 3 * (pitch + 3), " shared texels including both gutters")
	return true


func _cleanup() -> bool:
	var folder := DirAccess.open(STORE)
	if not folder or not folder.get_directories().is_empty():
		return false
	for name in folder.get_files():
		if name not in FILES and name != OWNER.get_file():
			return false
	for name in FILES:
		if folder.file_exists(name) and folder.remove(name) != OK:
			return false
	folder = null
	return DirAccess.remove_absolute(OWNER) == OK and DirAccess.remove_absolute(STORE) == OK
