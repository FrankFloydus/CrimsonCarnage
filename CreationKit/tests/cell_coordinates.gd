extends "../bridge/region_preview.gd"

# A fresh session with preview_environment.json and a 2x2 level. No authoring writes.
var _failed := false


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not FileAccess.file_exists(args[0].path_join("preview_environment.json")):
		printerr("Provide an isolated preview session and cell.")
		quit(2)
		return
	for entry in ["request.json", "ready.json", "landscape.json", "response.json"]:
		if FileAccess.file_exists(args[0].path_join(entry)):
			printerr("Preview session is already in use.")
			quit(2)
			return
	if DisplayServer.get_name() == "headless":
		root.size = Vector2i(1280, 720)
		root.content_scale_size = Vector2i(1280, 720)
		root.content_scale_mode = Window.CONTENT_SCALE_MODE_VIEWPORT
	super()
	if not is_instance_valid(_cell_world):
		quit(3)
		return
	_exercise.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failed = true
		printerr(message)


func _snapshot(name: String) -> Image:
	if DisplayServer.get_name() == "headless":
		return null
	await RenderingServer.frame_post_draw
	var pic := root.get_texture().get_image()
	_check(pic.save_png(_directory.path_join(name + ".png")) == OK, "Could not capture preview.")
	return pic


func _exercise() -> void:
	var grid := TerrainCatalog.grid(_level_path, false)
	if grid.get("authored_cells", []).size() != 4:
		printerr("Expected a complete 2x2 level.")
		quit(3)
		return
	var midpoint := Vector2(grid.origin[0], grid.origin[1]) + Vector2(grid.extent[0], grid.extent[1]) * 0.5
	var target := Vector3(midpoint.x, 0, midpoint.y)
	var step := float(grid.cell_size)
	_place_scene_camera(target, step * 2.4, Vector3.UP)
	for i in 12:
		await process_frame
	_check(_cell_borders and _cell_labels.visible, "Initial B state not applied")
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_B
	_preview_input(key)
	key.echo = true
	_preview_input(key)
	var keys: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("landscape_toggle.json")))
	_check(keys.get("borders") == 1, "B lost or repeated")
	var labels := _cell_labels._labels.duplicate()
	print("Cell View ", grid.authored_cells, " labels ", labels)
	for pair: Array in grid.authored_cells:
		var cell := Vector2i(pair[0], pair[1])
		_check(labels.has(cell), "Missing label %s" % cell)
		if labels.has(cell):
			_check(_cell_labels._pick(labels[cell].get_center()) == cell, "Ray hits a different cell %s" % cell)
			for other in labels:
				_check(cell == other or not labels[cell].intersects(labels[other]), "Overlapping labels")
	var shown := await _snapshot("cells_on")
	for enabled in [false, true]:
		_write("request.json", {"action":"cell_borders", "id":_last_request + 1, "enabled":enabled})
		_poll()
		for i in 4:
			await process_frame
		_check(_cell_labels.visible == enabled, "Label toggle lost")
		for world in _grid_worlds:
			_check(world.get_show_cell_grid() == enabled, "Border toggle lost")
		if not enabled and shown:
			var hidden := await _snapshot("cells_off")
			for cell in labels:
				var rect := Rect2i(labels[cell]).grow(-2)
				var ink := 0
				var changed := 0
				for y in range(rect.position.y, rect.end.y):
					for x in range(rect.position.x, rect.end.x):
						var color := shown.get_pixel(x, y)
						if color.r > 0.75 and color.g > 0.60 and color.b < 0.95:
							ink += 1
						if absf(color.r - hidden.get_pixel(x, y).r) > 0.1:
							changed += 1
				_check(ink > 12 and changed > 0.25 * rect.get_area(), "Missing text or background %s" % cell)
	var close := target - Vector3(step * 0.2, 0, step * 0.5)
	close.y = _ground_height(close, 0.0)
	_place_scene_camera(close, step * 0.12, Vector3.UP)
	for i in 12:
		await process_frame
	var cursor := root.get_visible_rect().get_center()
	_check(_cell_labels._pose == _camera.get_camera_transform() and _cell_labels._labels.is_empty(), "Labels left behind at the previous camera position")
	_cell_labels._last_sample = 0
	_cell_labels.update_view(close, cursor, false)
	_check(_cell_labels._hover == Vector2i.ZERO and not _cell_labels._labels.has(Vector2i.ZERO), "Missing offscreen indicator")
	var detail := await _snapshot("cells_close")
	if detail:
		var size := CellCoordinates._label_size("Cell 0, 0")
		var sample := Vector2i(root.get_visible_rect().end - size - Vector2(8, 8))
		_check(detail.get_pixelv(sample).get_luminance() < 0.3, "Offscreen badge was not drawn")
	_benchmark(close, cursor)
	await _large_grid(target)
	print("CELL_COORDINATES ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)


func _benchmark(pivot: Vector3, cursor: Vector2) -> void:
	const COUNT := 500
	var start := Time.get_ticks_usec()
	for i in COUNT:
		_cell_labels._layout(pivot)
	var layout := Time.get_ticks_usec() - start
	start = Time.get_ticks_usec()
	for i in COUNT:
		_cell_labels._pick(cursor)
	var pick := Time.get_ticks_usec() - start
	start = Time.get_ticks_usec()
	for i in COUNT:
		_cell_labels.update_view(pivot, cursor, false)
	print("Average usec for 2x2 layout, pick, cached ", Vector3(layout, pick, Time.get_ticks_usec() - start) / COUNT)


func _large_grid(target: Vector3) -> void:
	var holder := Node3D.new()
	holder.set_meta(&"region_size", 128)
	var worlds: Array[StreamingWorld] = []
	for x in [-128, 0]:
		var world := StreamingWorld.new()
		world.set_meta(&"cell_offset", Vector2i(x, 0))
		world.set_cell_size(16)
		world.set_world_size(Vector2i(2048, 2048))
		world.position = Vector3(x * 16, 0, 0)
		world.fill_test_cells(Rect2i(0, 0, 128, 128))
		holder.add_child(world)
		worlds.append(world)
	root.add_child(holder)
	var labels := CellCoordinates.new(_camera, worlds)
	root.add_child(labels)
	_place_scene_camera(target, 16 * 10, Vector3.UP)
	for i in 3:
		await process_frame
	labels.update_view(target, Vector2.INF, false)
	_check(labels._labels.has(Vector2i(-1, 1)) and labels._labels.has(Vector2i(0, 1)), "Partition offsets lost")
	_check(labels._index(Vector3(-8, 0, 24)) == Vector2i(-1, 1), "Incorrect signed index")
	_check(labels._labels.size() <= CellCoordinates.LABEL_LIMIT, "Label count exceeded limit")
	var start := Time.get_ticks_usec()
	for i in 100:
		labels._layout(target)
	print("32768 cells, ", labels._candidates.size(), " candidates, ", labels._labels.size(), " labels, average layout usec ", (Time.get_ticks_usec() - start) * 0.01)
	labels.free()
	holder.free()
