extends "../bridge/region_preview.gd"

# Rendered benchmark for a flat Kit world with one 8x8 partition, 125 m cells,
# and layer_1 assigned. Use a fresh scratch directory with preview_environment.json
# selecting cell (0, 0). All strokes belong to this process and are discarded.
var _view: RID
var _previous_us := 0
var _log: FileAccess
var _failed := false


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() == 1 and args[0] == "--streaming":
		_check_streaming()
		print("PREVIEW STREAMING ", "FAIL" if _failed else "PASS")
		quit(1 if _failed else 0)
		return
	if args.is_empty() or FileAccess.file_exists(args[0].path_join("ready.json")) or FileAccess.file_exists(args[0].path_join("request.json")):
		printerr("Provide an unused session directory.")
		quit(2)
		return
	var started := Time.get_ticks_usec()
	super()
	if not is_instance_valid(_cell_world) or _cell_world.get_world_size() != Vector2i(1000, 1000) or _cell_world.get_cell_size() != 125:
		printerr("Select the first cell of an 8x8 test grid with 125 m cells.")
		quit(3)
		return
	_log = FileAccess.open(_directory.path_join("frames.txt"), FileAccess.WRITE)
	if not _log:
		quit(3)
		return
	_view = root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(_view, true)
	_log.store_line("READY %.0f %s %s" % [(Time.get_ticks_usec() - started) * 0.001, root.size, _cell_world.get_diagnostics()])
	_exercise.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failed = true
		push_error(message)


# Headless variant: --script res://CreationKit/tests/preview_motion_probe.gd -- --streaming
# Two adjacent partitions. No project level, session or GPU is required.
func _check_streaming() -> void:
	_bounds = AABB(Vector3(-125, 0, -125), Vector3(500, 0, 250))
	for index in 2:
		var world := StreamingWorld.new()
		world.set_meta(&"cell_offset", Vector2i(index * 2, 0))
		world.set_cell_size(125)
		world.set_world_size(Vector2i(250, 250))
		world.position = Vector3(index * 250 - 125, 0, -125)
		_prepare_streaming(world, false, Vector2.INF)
		root.add_child(world)
	_camera = Camera3D.new()
	root.add_child(_camera)
	_navigation = PREVIEW_CAMERA.new()
	root.add_child(_navigation)
	_navigation.attach(_camera, root)
	_navigation.set_landscape(Rect2(-125, -125, 500, 250), func(_point: Vector3, _fallback: float) -> float: return 0.0)

	_cell_world = _preview_sources[0].get_parent() as StreamingWorld
	_frame_scene_cell([125.0, 0.0, 250.0, 250.0])
	_check(_navigation.pivot().is_equal_approx(Vector3(125, 1, 0)), "Selection focus missed the partition seam.")
	for x in [0, 250]:
		for z in [-125, 125]:
			_check(_camera.is_position_in_frustum(Vector3(x, 0, z)), "Selection corner outside the camera.")
	_check(not _focus_cell({"frame": [0, 0, -1, 50]}).ok, "Invalid frame accepted.")

	var target := Vector3(62.5, 0.0, -62.5)
	_place_scene_camera(target, 168.75, Vector3(0, 0.8, 0.6))
	_navigation._rotate(Vector2(50, 0), false)
	_update_streaming_focus()
	for source in _preview_sources:
		_check(source.global_position.is_equal_approx(target), "Orbit lost the target or clamped a distant partition.")

	# Turn through a full circle with the old orbit distance. The synthetic
	# pivot crosses the world edge repeatedly, but the eye never changes cell.
	var outside := false
	for i in 48:
		_navigation._rotate(Vector2(22, -150 if i == 0 else 0), true)
		outside = outside or absf(_navigation.pivot().z) > 125.0
		_update_streaming_focus()
		for source in _preview_sources:
			_check(source.global_position.is_equal_approx(_camera.global_position), "Free look streamed the view ray.")
	_check(outside, "Failed to exercise a pivot beyond the terrain.")

	_navigation._translate(Vector3(124.8, 5, 15) - _camera.global_position)
	_update_streaming_focus()
	for i in 8:
		_navigation._translate(Vector3(0.4 if i % 2 == 0 else -0.4, 0, 2))
		_update_streaming_focus()
		_check(_preview_sources[1].position.x < 0, "Travel along the seam toggled partitions.")
	_navigation._translate(Vector3(3, 0, 0))
	_update_streaming_focus()
	_check(_preview_sources[1].position.x > 0, "Crossing the seam did not stream the next partition.")

	# Returning to orbit picks a fresh target on the flat surface.
	_navigation._rotate(Vector2(0, 82), true)
	_navigation._rotate(Vector2(14, 0), false)
	_update_streaming_focus()
	var anchored := _navigation.pivot()
	_check(absf(anchored.y) < 0.01 and anchored.distance_to(_camera.global_position) > 4, "No ground target.")
	_check(_preview_sources[0].global_position.distance_to(anchored) < 1.5, "Orbit remained attached to the eye.")

	# Explicit refocus always wins, including beyond a half-open world edge.
	_place_scene_camera(Vector3(390, 0, -145), 50, Vector3.UP)
	for source in _preview_sources:
		var pos := source.global_position
		_check(pos.x < 375 and pos.x > 374 and pos.z >= -125 and pos.z < -124, "Incorrect global clamp.")


func _exercise() -> void:
	await _measure("idle", 20)
	var at := Time.get_ticks_usec()
	var result := _authoring.sculpt({"command": "brush", "enabled": true, "height_tool": "raise",
			"radius": 8.0, "strength": 0.3, "falloff": 0.5, "paint_latched": false, "target": "layer_1"})
	_log.store_line("SCULPT OPEN %.1f %s" % [(Time.get_ticks_usec() - at) * 0.001, result])
	if not result.ok:
		quit(4)
		return
	await process_frame
	_previous_us = Time.get_ticks_usec()
	await _measure("orbit", 142)
	_frame_scene_cell()
	await _measure("turn", 305)
	_frame_scene_cell()
	await _measure("travel", 320)
	var corner := _cell_world.to_global(Vector3(500, 0, 500))
	_check(_focus_scene_cell(Vector2(corner.x, corner.z) - Vector2.ONE * 62.5).ok, "Could not focus the central cell.")
	await _measure("center", 90)
	await _measure("hover", 20)
	_place_scene_camera(corner, 42, Vector3(0, 0.8, 0.6))
	await _measure("settle", 90)
	var pos := Vector2(root.size) / 2.0
	var ground := _props._surface(pos)
	if not ground.is_finite():
		printerr("Could not locate ground before the first stroke.")
		quit(5)
		return
	_check_props(ground, pos)
	await _capture("before")
	await _measure("sculpt", 125)
	var hit := _props._surface(pos)
	_check(hit.is_finite() and hit.y > ground.y, "Sculpt did not raise the visible terrain.")
	_check_stroke(1)
	await _capture("after_sculpt")
	var tab := InputEventKey.new()
	tab.keycode = KEY_TAB
	tab.pressed = true
	_check(_authoring.handle_input(tab) and _authoring.landscape_state().paint_active, "Tab did not enter temporary Paint.")
	await _measure("paint", 125)
	tab.pressed = false
	_check(_authoring.handle_input(tab) and not _authoring.landscape_state().paint_active, "Tab did not restore Sculpt.")
	_check_stroke(2)
	await _capture("after_paint")
	for action in ["undo", "undo", "redo", "redo", "discard"]:
		var begin := Time.get_ticks_usec()
		var state := _authoring.sculpt({"command": action})
		_check(state.ok, "Command failed " + action)
		await RenderingServer.frame_post_draw
		_log.store_line("COMMAND %s %.1f %s" % [action, (Time.get_ticks_usec() - begin) * 0.001, state])
		await process_frame
	_previous_us = Time.get_ticks_usec()
	await _measure("finish", 10)
	_check(_props._surface(pos).is_equal_approx(ground), "Discard left changed heights.")
	_check(not _authoring.sculpt({"command": "status"}).dirty, "Discard left a dirty session.")
	await _capture("restored")
	_log.store_line("DONE %s %s" % ["FAIL" if _failed else "PASS", _cell_world.get_diagnostics()])
	_log.close()
	quit(1 if _failed else 0)


func _check_stroke(expected: int) -> void:
	var report := _authoring.sculpt({"command": "status"})
	_log.store_line("STROKE %s" % report)
	_check(report.dirty and report.history_cursor == expected and report.dirty_cells >= 4, "Expected a cross-cell stroke.")


func _check_props(ground: Vector3, pos: Vector2) -> void:
	var box := MeshInstance3D.new()
	box.mesh = BoxMesh.new()
	_cell_world.add_child(box)
	_props._placements["probe"] = PropPreview.Placement.new(box)
	box.global_position = ground - _camera.global_basis.z * 3.0
	_check(_props._pick(pos).is_empty(), "Selected a buried prop.")
	box.global_position = ground + _camera.global_basis.z * 3.0
	_check(_props._pick(pos) == "probe", "Could not select the visible prop.")
	_props._placements.erase("probe")
	box.free()


func _capture(label: String) -> void:
	await RenderingServer.frame_post_draw
	var pic := root.get_texture().get_image()
	pic.resize(900, 450)
	_check(pic.save_png(_directory.path_join(label + ".png")) == OK, "Could not write preview.")
	await process_frame
	_previous_us = Time.get_ticks_usec()


func _measure(phase: String, frames: int) -> void:
	var mouse := InputEventMouseMotion.new()
	var press := InputEventMouseButton.new()
	mouse.position = Vector2(root.size) / 2.0
	press.position = mouse.position
	press.button_index = MOUSE_BUTTON_LEFT
	if phase in ["sculpt", "paint"]:
		mouse.button_mask = MOUSE_BUTTON_MASK_LEFT
	for i in frames:
		var started := Time.get_ticks_usec()
		match phase:
			"orbit": _navigation._rotate(Vector2(24, 0), false)
			"turn": _navigation._rotate(Vector2(14, 0), true)
			"travel": _navigation._translate(Vector3(2.5, 0, 1.8))
			"hover", "sculpt", "paint":
				if phase != "hover" and (i == 0 or i == frames - 1):
					press.pressed = i == 0
					_authoring.handle_input(press)
				else:
					mouse.position.x = root.size.x * 0.5 + 150.0 * sin(i * 0.07)
					_authoring.handle_input(mouse)
		var sampled := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		var now := Time.get_ticks_usec()
		var diag := _cell_world.get_diagnostics()
		_log.store_line("%s %d %.3f %.3f %.3f %.3f %d %d %d %d %d" % [phase, i,
				(now - _previous_us) * 0.001 if _previous_us else 0.0, (sampled - started) * 0.001,
				RenderingServer.viewport_get_measured_render_time_cpu(_view),
				RenderingServer.viewport_get_measured_render_time_gpu(_view),
				diag.loads, diag.active_cells, diag.cell.x, diag.cell.y,
				RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)])
		_previous_us = now
		await process_frame
	_log.flush()
