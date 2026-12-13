extends "../bridge/region_preview.gd"

# Render the real Kit worker in a fresh session with preview_environment.json specifying a cell.
# Only in-memory edits. Never publish. Use a regular dense Kit partition of at least two cells
# across with a rock material and a spare paint slot. Set SMOOTH_PROBE_BASELINE=1 only
# when profiling an earlier engine whose fractional path cannot retain detail meshes.
var _view: RID
var _point: Vector2
var _frames: Array[String] = []
var _failed := false
var _last_us := 0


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
	super()
	if not is_instance_valid(_cell_world) or _cell_world.get_world_size().x < 2 * _cell_world.get_cell_size():
		quit(3)
		return
	_view = root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_view, true)
	_point = Vector2(root.size) / 2.0
	_exercise.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failed = true
		push_error(message)


func _brush(tool: String, radius: float) -> void:
	var result := _authoring.sculpt({"command": "brush", "enabled": true, "height_tool": tool,
		"radius": radius, "strength": 0.45, "falloff": 0.5, "paint_latched": false,
		"height_settings": {"kernel": 4, "shape": 0, "falloff_curve": 0, "detail_smooth": false}})
	_check(result.ok, "Cannot configure brush")


func _frame(phase: String, action: String = "") -> void:
	var start := Time.get_ticks_usec()
	if action == "drag":
		var move := InputEventMouseMotion.new()
		move.position = _point
		move.button_mask = MOUSE_BUTTON_MASK_LEFT
		if phase in ["raise", "stress_seed"]:
			# Raise integrates real time up to 100 ms. Force the cap only for this
			# seed, so slower previews cannot start Smooth on a taller hill.
			_authoring._last_tick = Time.get_ticks_usec() - 110000
		_authoring.handle_input(move)
	elif action != "":
		var button := InputEventMouseButton.new()
		button.button_index = MOUSE_BUTTON_LEFT
		button.position = _point
		button.pressed = action == "down"
		button.button_mask = MOUSE_BUTTON_MASK_LEFT if button.pressed else 0
		_authoring.handle_input(button)
	var handled := Time.get_ticks_usec()
	await RenderingServer.frame_post_draw
	var drawn := Time.get_ticks_usec()
	await process_frame
	var now := Time.get_ticks_usec()
	_frames.append("%s,%s,%d,%d,%d,%d,%d,%d" % [phase, action, now - _last_us, handled - start,
		drawn - handled, now - drawn, int(RenderingServer.viewport_get_measured_render_time_gpu(_view) * 1000),
		int(Performance.get_monitor(Performance.MEMORY_STATIC) / 1048576.0)])
	_last_us = now


func _grid_state() -> Dictionary:
	var result := {}
	for item in _cell_world.find_children("Terrain", "MeshInstance3D", true, false):
		var tile := item as MeshInstance3D
		if tile.mesh and tile.mesh.get_surface_count() and tile.mesh.surface_get_array_len(0) > 16000:
			result[str(tile.get_path())] = tile.mesh.get_rid().get_id()
	return result


func _capture(label: String) -> void:
	await RenderingServer.frame_post_draw
	var pic := root.get_texture().get_image()
	_check(pic != null and not pic.is_empty(), "Missing frame")
	if pic != null and not pic.is_empty():
		pic.resize(640, 320)
		pic.save_png(_directory.path_join(label + ".png"))
	await process_frame
	_last_us = Time.get_ticks_usec()


func _exercise_paint() -> void:
	# Use the level's rock material as a temporary manual layer in this process only.
	var state := _authoring.landscape_state()
	var rock := str(state.get("palette", {}).get("auto", {}).get("rock", ""))
	if rock.is_empty():
		print("Paint phase skipped, no shared rock texture")
		return
	var key := ""
	for target in state.targets:
		if target.material == rock:
			key = target.key
	if key.is_empty():
		var add := _authoring.sculpt({"command": "palette", "op": "add", "material": rock})
		_check(add.ok, "Cannot add the temporary manual target: " + str(add.get("error", "")))
		for target in _authoring.landscape_state().targets:
			if target.material == rock:
				key = target.key
	if key.is_empty() or key == "base":
		_check(false, "Missing manual paint layer")
		return
	var brush := {"command": "brush", "enabled": true, "radius": 1.4, "strength": 1.0,
		"target": key, "paint_latched": true, "paint_tool": "paint", "falloff": 0.5}
	_check(_authoring.sculpt(brush).ok, "Cannot enable paint")
	for i in 12:
		await _frame("paint_settle")
	await _frame("paint_seed", "down")
	await _frame("paint_seed", "up")
	await _capture("painted")
	brush.merge({"paint_tool": "smooth", "paint_settings": {"kernel": 4}, "radius": 2.34, "strength": 0.45}, true)
	_check(_authoring.sculpt(brush).ok, "Cannot enable paint smooth")
	var start_cursor := _stroke_cursor
	for i in 20:
		await _frame("paint", "down")
		await _frame("paint", "up")
		await _frame("paint")
		await _frame("paint")
	_check(_stroke_cursor > start_cursor, "Paint Smooth did not change weights")
	print("Paint Smooth edits ", _stroke_cursor - start_cursor)
	for i in 50:
		await _frame("after_paint")
	await _capture("paint_smoothed")


func _exercise_borders() -> void:
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = KEY_B
	_preview_input(event)
	event.echo = true
	_preview_input(event)
	event.echo = false
	event.ctrl_pressed = true
	_preview_input(event)
	event.ctrl_pressed = false
	event.keycode = KEY_H
	_preview_input(event)
	var keys: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("landscape_toggle.json")))
	_check(keys.get("borders") == 1 and keys.get("sequence") == 1, "B/H counters or key repeat mismatch")
	_check(_authoring.sculpt({"command":"brush", "enabled":false}).ok, "Cannot hide brush")
	var cell := float(_cell_world.get_cell_size())
	var target := _cell_world.to_global(Vector3(cell, 0, cell)) - _cell_world.global_basis * _cell_world.get_origin_offset()
	target.y = _ground_height(target, 0.0)
	_place_scene_camera(target, cell * 1.1, Vector3(0.45, 0.72, 0.53).normalized())
	for i in 35:
		await process_frame
	var cursor := _stroke_cursor
	var meshes := _grid_state()
	var hidden: Image
	for enabled in [false, true]:
		_write("request.json", {"action":"cell_borders", "id":_last_request + 1, "enabled":enabled})
		_poll()
		_check(_cell_world.get_show_cell_grid() == enabled, "Border command lost")
		for i in 6:
			await RenderingServer.frame_post_draw
		var pic := root.get_texture().get_image()
		pic.save_png(_directory.path_join("borders_on.png" if enabled else "borders_off.png"))
		if not enabled:
			hidden = pic
			continue
		var yellow := 0
		for y in range(0, pic.get_height(), 2):
			for x in range(0, pic.get_width(), 2):
				var color := pic.get_pixel(x, y)
				if color.r > 0.65 and color.g > 0.55 and color.g > color.b + 0.25 and color.g > hidden.get_pixel(x, y).g + 0.06:
					yellow += 1
		print("Cell borders changed yellow samples ", yellow)
		_check(yellow > 40 and yellow < pic.get_width() * pic.get_height() / 100.0, "Missing or excessive cell borders")
	_check(_stroke_cursor == cursor and _grid_state() == meshes, "Changing borders altered history or meshes")


func _exercise() -> void:
	_last_us = Time.get_ticks_usec()
	for i in 55:
		await _frame("startup")
	var cell := float(_cell_world.get_cell_size())
	var target := _cell_world.to_global(Vector3(cell, 0, cell * 0.5)) - _cell_world.global_basis * _cell_world.get_origin_offset()
	target.y = _ground_height(target, 0.0)
	_place_scene_camera(target, 22.0, Vector3.UP)
	_brush("raise", 3.2)
	for i in 35:
		await _frame("settle")
	print("Initial ", root.size, " ", _cell_world.get_diagnostics())
	var meshes := _grid_state()
	await _capture("before")
	var original := _props._surface(_point)
	_check(original.is_finite(), "Expected an authored terrain hit")
	for i in 26:
		await _frame("idle")
	await _frame("raise", "down")
	for i in 6:
		await _frame("raise", "drag")
	await _frame("raise", "up")
	for i in 12:
		await _frame("settle")
	var peak := _props._surface(_point)
	print("Seed elevation ", original.y, " -> ", peak.y)
	_check(peak.y > original.y, "Expected raised terrain")
	await _capture("raised")
	_brush("smooth", 2.34)
	for i in 10:
		await _frame("settle")
	for i in 20:
		await _frame("tap", "down")
		await _frame("tap", "up")
		await _frame("tap")
		await _frame("tap")
	for i in 30:
		await _frame("after_taps")
	var report := _authoring.sculpt({"command":"status"})
	print("After taps ", report)
	_check(report.dirty and report.dirty_cells >= 2 and report.history_cursor == 21, "Expected a new undo step for every click across the seam")
	print("Smoothed elevation ", _props._surface(_point).y)
	_check(_props._surface(_point).y < peak.y, "Smooth must lower the peak")
	await _frame("hold", "down")
	for i in 35:
		await _frame("hold", "drag")
	await _frame("hold", "up")
	for i in 60:
		await _frame("after_release")
	var smoothed := _props._surface(_point)
	for command in ["undo", "redo"]:
		var answer := _history.apply(command)
		_publish_terrain_status(answer)
		_check(answer.ok, "Failed " + command)
		for i in 5:
			await _frame(command)
	_check(is_equal_approx(_props._surface(_point).y, smoothed.y), "Unexpected redo height")
	await _capture("smoothed")
	print("Mesh count=", meshes.size(), " reused=", _grid_state() == meshes)
	if OS.get_environment("SMOOTH_PROBE_BASELINE") != "1":
		_check(not _cell_world.get_diagnostics().get("terrain_lod_fractional", true), "Expected live Kit geometry")
		_check(not meshes.is_empty() and _grid_state() == meshes, "Live sculpt replaced a detailed mesh")
	# Exercise a burst of 20 press/release pairs with no motion in between.
	_brush("raise", 3.2)
	await _frame("prime", "down")
	await _frame("prime", "up")
	_brush("smooth", 1.43)
	for i in 12:
		await _frame("settle")
	for i in 20:
		var button := InputEventMouseButton.new()
		button.button_index = MOUSE_BUTTON_LEFT
		button.position = _point
		button.pressed = true
		button.button_mask = MOUSE_BUTTON_MASK_LEFT
		_authoring.handle_input(button)
		button.pressed = false
		button.button_mask = 0
		_authoring.handle_input(button)
	await _frame("burst")
	for i in 75:
		await _frame("after_burst")
	var latest: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("sculpt.json")))
	# Reading through sculpt("status") would itself emit a new revision.
	_check(int(latest.sequence) == _terrain_revision and int(latest.state.history_cursor) == _stroke_cursor,
			"Qt did not receive the last stroke status")
	_check(latest.state.dirty and _stroke_cursor > 22 and latest.state.can_undo, "Lost burst strokes")
	print("Burst history cursor ", _stroke_cursor, ", status sequence ", _terrain_revision)
	# Re-seed between groups so quantization does not turn the entire stress
	# run into a no-op. Each group finishes with all buttons released.
	var cursor_before := _stroke_cursor
	for group in 10:
		_brush("raise", 3.2)
		await _frame("stress_seed", "down")
		await _frame("stress_seed", "drag")
		await _frame("stress_seed", "up")
		_brush("smooth", 2.34 if group % 2 == 0 else 1.43)
		for i in 20:
			await _frame("stress", "down")
			await _frame("stress", "up")
		for i in 5:
			await _frame("stress_idle")
	print("Stress edits ", _stroke_cursor - cursor_before)
	_check(_stroke_cursor - cursor_before > 20, "Smooth stress scenario did not modify the terrain")
	for i in 120:
		await _frame("after_stress")
	await _exercise_paint()
	for i in 90:
		_navigation._rotate(Vector2(5.0, 0), false)
		await _frame("navigate")
	print("Final ", _cell_world.get_diagnostics())
	var log_file := FileAccess.open(_directory.path_join("frames.csv"), FileAccess.WRITE)
	log_file.store_line("phase,action,us,input_us,draw_us,next_us,gpu_us,mem_mb")
	log_file.store_line("\n".join(_frames))
	log_file.close()
	# Keep pixel readbacks and the dedicated border test out of the timing sample.
	var config: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("preview_environment.json")))
	_check(_cell_world.get_show_cell_grid() == bool(config.get("cell_borders", false)), "Initial border setting lost")
	if config.get("cell_borders", false):
		await _exercise_borders()
	print("SMOOTH PREVIEW ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)
