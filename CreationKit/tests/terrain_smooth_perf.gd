extends SceneTree

# --headless --path DreadOrigin --script res://CreationKit/tests/terrain_smooth_perf.gd
# -- res://scenes/levels/frontiera.tscn [radius_m] [clicks] [sculpt|paint|both]
# All strokes are discarded. Timings are wall-clock CPU/queue probes, not GPU timings.
signal preview_flushed

const TARGET := &"layer_1"
const SMOOTH := {"kernel": 4}
const SEEDS := 6
const LABELS := ["sample", "press_queue", "end", "release_queue", "work", "next_frame"]

var _terrain: Terrain
var _center: Vector3
var _radius := 2.34
var _clicks := 20


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := "sculpt"
	if args.size() > 1:
		_radius = args[1].to_float()
	if args.size() > 2:
		_clicks = args[2].to_int()
	if args.size() > 3:
		mode = args[3]
	if Engine.is_editor_hint() or DisplayServer.get_name() != "headless" or args.is_empty() \
			or not args[0].begins_with("res://scenes/levels/") or not args[0].ends_with(".tscn") \
			or _radius < 1 or _radius > 12 or _clicks < 1 or _clicks > 100 or mode not in ["sculpt", "paint", "both"]:
		printerr("Expected --headless game mode and a saved worldspace, radius 1..12, clicks 1..100, sculpt|paint|both.")
		quit(2)
		return
	var before := FileAccess.get_sha256(args[0])
	if before.is_empty() or not await _open(args[0], before):
		quit(1)
		return
	var ok := true
	for kind in ["sculpt", "paint"]:
		if mode != "both" and mode != kind:
			continue
		ok = await _case(kind == "paint")
		await process_frame
		var reset := _terrain.sculpt_command(&"discard")
		await _flush()
		await process_frame
		if not ok or not reset.ok or reset.dirty:
			ok = false
			break
	var closed := _terrain.sculpt_command(&"close")
	# Flush the last restored meshes before freeing their materials. The dummy
	# renderer also resolves instance shader parameters on pending instances.
	await process_frame
	unload_current_scene()
	await process_frame
	ok = ok and closed.ok and before == FileAccess.get_sha256(args[0])
	print("Terrain smooth perf ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _open(path: String, revision: String) -> bool:
	var packed := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		return false
	var level := packed.instantiate() as Node3D
	var world: StreamingWorld
	for child: Node in level.get_children():
		if child is StreamingWorld and world == null:
			world = child as StreamingWorld
		elif child.name != &"ClimateRegions":
			child.free()
	if world != null:
		_terrain = world.get_node_or_null("Terrain") as Terrain
	if _terrain == null or _terrain.cell_count.x < 2 or _terrain.cell_count.y < 2:
		level.free()
		printerr("Expected a terrain of at least two by two cells.")
		return false
	var source := Node3D.new()
	source.name = "SmoothProbe"
	source.position = Vector3(1, 0, 1) * world.cell_size
	world.add_child(source)
	world.streaming_source = NodePath(source.name)
	world.set_meta(&"creation_kit_preview", true)
	world.load_distance = world.cell_size
	root.add_child(level)
	current_scene = level
	for tick in 180:
		await physics_frame
		if world.get_diagnostics().active_cells >= 4:
			break
	var opened := _terrain.open_sculpt_session(level, revision)
	if not opened.ok or world.get_diagnostics().active_cells < 4:
		printerr("Could not prepare streamed terrain ", opened, " ", world.get_diagnostics())
		return false
	# Aim at the middle of a shared edge, away from the four-cell junction.
	_center = world.to_global(Vector3(1, 0, 0.5) * world.cell_size - world.get_origin_offset()) + Vector3.UP * 1000
	print(path, " cell_m=", world.cell_size, " sculpt=", _terrain.sculpt_resolution,
			" paint=", _terrain.paint_resolution, " radius=", _radius, " clicks=", _clicks,
			" layers=", _terrain.get_height_edit_layers().size(), " combined=", _terrain.get_height_edit_layers_combined())
	return true


func _flush() -> void:
	# Fence native call_deferred work separately from the next rendered frame.
	emit_signal.call_deferred(&"preview_flushed")
	await preview_flushed


func _sample(paint: bool, at: Vector3, seed: bool) -> bool:
	var radius := _radius * 0.6 if seed else _radius
	var strength := 1.0 if seed else 0.45
	if paint:
		return _terrain.paint_sample(at, Vector3.DOWN, radius, strength, false, 0.0, true,
				TARGET, 0.5, 1.0, &"paint" if seed else &"smooth", {} if seed else SMOOTH)
	return _terrain.sculpt_sample(at, Vector3.DOWN, radius, strength, false, 0.0, true,
			0.5, &"raise" if seed else &"smooth", {} if seed else SMOOTH)


func _case(paint: bool) -> bool:
	var kind := "paint" if paint else "sculpt"
	if paint and _terrain.get_paint_target_material(TARGET) == null:
		_terrain.set_paint_target_material(TARGET, StandardMaterial3D.new())
		await _flush()
	# Six undoable clicks create a ridge or paint edge even on a flat new world.
	for i in SEEDS:
		var at := _center + Vector3(0.18 if i % 2 else -0.18, 0, (i - 2.5) * 0.65) * _radius
		if not _sample(paint, at, true) or not _terrain.sculpt_command(&"end").ok:
			printerr("Failed to prepare ", kind, " at ", at)
			return false
		await _flush()
		await process_frame
	var initial := _terrain.sculpt_command(&"status")
	print(kind, " seed history=", initial.history_cursor, " dirty_cells=", initial.dirty_cells)
	if initial.history_cursor != SEEDS or initial.dirty_cells != 2:
		printerr("Expected six changes across a seam ", initial)
		return false
	var rows: Array[PackedFloat64Array] = []
	var unchanged := PackedInt32Array()
	var state := initial
	for i in _clicks:
		# Alternate just to either side of the same seam. Release on the following
		# frame so delayed preview work cannot collapse into one synthetic batch.
		var at := _center + Vector3.RIGHT * _radius * (0.12 if i % 2 else -0.12)
		var cursor: int = state.history_cursor
		var start := Time.get_ticks_usec()
		var accepted := _sample(paint, at, false)
		var sampled := Time.get_ticks_usec()
		await _flush()
		var pressed := Time.get_ticks_usec()
		await process_frame
		var release := Time.get_ticks_usec()
		state = _terrain.sculpt_command(&"end")
		var ended := Time.get_ticks_usec()
		await _flush()
		var flushed := Time.get_ticks_usec()
		await process_frame
		var next := Time.get_ticks_usec()
		if not accepted or not state.ok or state.active or not state.dirty or state.dirty_cells != 2:
			printerr("Invalid ", kind, " click ", i + 1, " ", state)
			return false
		if state.history_cursor == cursor:
			unchanged.append(i + 1)
		rows.append(PackedFloat64Array([sampled - start, pressed - sampled, ended - release,
				flushed - ended, pressed - start + flushed - release, maxi(release - pressed, next - flushed)]))
	# Watch for delayed rebuilds after the user stops clicking. Do not mix idle
	# wait time (OS scheduling, frame limiter) with native sample/end cost.
	var last := Time.get_ticks_usec()
	var until := last + 750000
	var worst := 0
	var stalls := 0
	while last < until:
		await process_frame
		var now := Time.get_ticks_usec()
		worst = maxi(worst, now - last)
		if now - last > 16667:
			stalls += 1
		last = now
	print(kind, " changed=", state.history_cursor - initial.history_cursor, "/", _clicks, " unchanged=", unchanged,
			" post_click_750ms max_ms=%.3f gaps_over_16.67ms=%d" % [worst * 0.001, stalls])
	for column in LABELS.size():
		var values: Array[float] = []
		for row in rows:
			values.append(row[column] * 0.001)
		var peak := values.find(values.max()) + 1
		values.sort()
		print("%s %s ms p50=%.3f p95=%.3f max=%.3f peak_click=%d" % [
				kind, LABELS[column], values[ceili(_clicks * 0.5) - 1],
				values[ceili(_clicks * 0.95) - 1], values[-1], peak])
	if state.history_cursor <= initial.history_cursor:
		printerr("Smooth made no undoable changes.")
		return false
	var undo := _terrain.sculpt_command(&"undo")
	var redo := _terrain.sculpt_command(&"redo")
	return undo.ok and redo.ok and undo.history_cursor == state.history_cursor - 1 \
			and redo.history_cursor == state.history_cursor
