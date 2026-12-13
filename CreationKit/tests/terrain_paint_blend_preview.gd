extends SceneTree

# Use --headless --path DreadOrigin --script res://CreationKit/tests/terrain_paint_blend_preview.gd
# -- res://scenes/levels/<world>.tscn. Only the local, unsaved instance is edited.
# The scene supplies streaming and an existing terrain source. The paint is synthetic.
signal preview_flushed

const A := &"layer_1"
const B := &"layer_2"
const PITCH := 1024
const RADIUS := 1.9
const BLOCK := 64
const MODES := ["explicit independent", "legacy", "advanced"]

var _terrain: Terrain
var _world: StreamingWorld
var _corner: Vector2i
var _origin: Vector3


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if Engine.is_editor_hint() or DisplayServer.get_name() != "headless" or args.size() != 1 \
			or not args[0].begins_with("res://scenes/levels/") or not args[0].ends_with(".tscn"):
		printerr("Choose a saved worldspace in --headless game mode.")
		quit(2)
		return
	var before := FileAccess.get_sha256(args[0])
	var ok := await _open(args[0], before)
	if ok:
		for mode in MODES.size():
			if not await _case(mode):
				printerr("Unexpected paint data or history in ", MODES[mode])
				ok = false
				break
		_terrain.sculpt_command(&"discard")
		await _flush()
		ok = _terrain.sculpt_command(&"close").ok and ok
	ok = ok and before == FileAccess.get_sha256(args[0])
	print("Terrain paint blend preview ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _open(path: String, revision: String) -> bool:
	var packed := ResourceLoader.load(path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if packed == null:
		return false
	var level := packed.instantiate() as Node3D
	for child: Node in level.get_children():
		if child is StreamingWorld and _world == null:
			_world = child as StreamingWorld
		else:
			child.free()
	if _world == null:
		level.free()
		return false
	_terrain = _world.get_node_or_null("Terrain") as Terrain
	if _terrain == null or _terrain.paint_resolution != PITCH or _terrain.cell_count.x < 2 or _terrain.cell_count.y < 2:
		level.free()
		printerr("Expected a terrain of at least two by two cells with 1024 paint intervals.")
		return false
	_corner = _terrain.cell_count / 2
	var source := Node3D.new()
	source.name = "PaintProbe"
	source.position = Vector3(_corner.x, 0, _corner.y) * _world.cell_size
	_world.add_child(source)
	_world.streaming_source = NodePath(source.name)
	_world.set_meta(&"creation_kit_preview", true)
	_world.load_distance = _world.cell_size
	root.add_child(level)
	for tick in 180:
		await physics_frame
		if _world.get_diagnostics().active_cells >= 4:
			break
	var opened := _terrain.open_sculpt_session(level, revision)
	if not opened.ok or _world.get_diagnostics().active_cells < 4:
		printerr("Could not prepare streamed terrain ", opened, " ", _world.get_diagnostics())
		return false
	_origin = _world.to_global(Vector3(_corner.x, 0, _corner.y) * _world.cell_size - _world.get_origin_offset()) + Vector3.UP * 1000
	# Clear only this process's paint source. Never save or request publication.
	_terrain.set_paint_weights({})
	for key: StringName in [A, B]:
		_terrain.set_paint_target_material(key, StandardMaterial3D.new())
	_terrain.sculpt_command(&"discard")
	await _flush()
	return true


func _flush() -> void:
	# The native refresh is call_deferred. Queue a sentinel behind it, without
	# measuring a frame limiter or an unrelated wait for the next physics step.
	emit_signal.call_deferred(&"preview_flushed")
	await preview_flushed


func _weight(key: StringName) -> int:
	var state := _terrain.get_paint_weights()
	var maps: Dictionary = state.get("target_state", {}).get("maps", {})
	var block: PackedByteArray = maps.get(key, {}).get(_corner * PITCH / BLOCK, PackedByteArray())
	return block[0] if not block.is_empty() else 0


func _dab(mode: int, key: StringName, strength: float) -> bool:
	var start := Time.get_ticks_usec()
	var accepted := _terrain.paint_sample(_origin, Vector3.DOWN, RADIUS, strength, false, 0.016,
			true, key, 0.0, 1.0, &"paint", {"gamma": 1.0, "exclusive_mode": 3})
	var sampled := Time.get_ticks_usec()
	var state := _terrain.sculpt_command(&"end")
	var ended := Time.get_ticks_usec()
	await _flush()
	var finished := Time.get_ticks_usec()
	print("%s %s sample %.2f ms, end %.2f ms, deferred %.2f ms, total %.2f ms, cells %d" % [
			MODES[mode], key, (sampled - start) * 0.001, (ended - sampled) * 0.001,
			(finished - ended) * 0.001, (finished - start) * 0.001, state.dirty_cells])
	return accepted and state.ok and state.dirty and state.dirty_cells == 4


func _case(mode: int) -> bool:
	# Explicit zero is distinct from an absent setting in the mask fast path.
	_terrain.paint_target_blend_modes = {&"layer_1": mode} if mode == 0 else {&"layer_1": mode, &"layer_2": mode}
	if mode == 2:
		for key: StringName in [A, B]:
			_terrain.set_paint_target_blend_group(key, &"probe")
	await _flush()
	var original := _terrain.get_paint_weights()
	if not await _dab(mode, A, 0.4):
		return false
	var first := _terrain.get_paint_weights()
	# Legacy normalizes a lone 40% overlay to 100%. The other modes retain 60% base.
	var picked := _terrain.pick_paint_target(_origin, Vector3.DOWN, RADIUS)
	if _weight(A) != 102 or picked != (A if mode == 1 else &"base"):
		printerr("First weight ", _weight(A), " picked ", picked)
		return false
	if not await _dab(mode, B, 0.8):
		return false
	# With an edit stack Advanced normalizes 102:204 during composition.
	# Legacy and independent retain both weights until rendering.
	var normalized: bool = mode == 2 and _terrain.kit_layers_status().enabled
	if _weight(A) != (85 if normalized else 102) or _weight(B) != (170 if normalized else 204) \
			or _terrain.pick_paint_target(_origin, Vector3.DOWN, RADIUS) != B:
		printerr("Unexpected composed weights ", _weight(A), " ", _weight(B))
		return false
	var both := _terrain.get_paint_weights()
	for action: StringName in [&"undo", &"redo", &"discard"]:
		var start := Time.get_ticks_usec()
		var result := _terrain.sculpt_command(action)
		await _flush()
		print("%s %s including deferred %.2f ms" % [MODES[mode], action, (Time.get_ticks_usec() - start) * 0.001])
		var expected := first if action == &"undo" else (both if action == &"redo" else original)
		if not result.ok or _terrain.get_paint_weights() != expected or result.dirty != (action != &"discard"):
			return false
	return true
