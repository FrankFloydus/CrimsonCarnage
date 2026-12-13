extends SceneTree

# After terrain_round_trip.gd -- create and before baseline, run this script
# without --editor twice, with -- edit then -- reopen. The fixture owns cleanup.
const Fixture := preload("terrain_round_trip.gd")
const TerrainPreview := preload("../bridge/terrain_preview.gd")
const TARGET := &"layer_1"
const CENTER := Vector2i(64, 64)
const HOLE := Vector2i(80, 90)
const STRIDE := Fixture.SEGMENTS * 2 + 1
const INDEX := CENTER.y * STRIDE + CENTER.x
const STEP := float(Fixture.SIZE) / Fixture.SEGMENTS
const PUBLISHED := "Layer metadata test"

var _terrain: Variant
var _preview: TerrainPreview
var _world: StreamingWorld
var _last := {}


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := args[0] if args.size() == 1 else ""
	var marker := FileAccess.open(Fixture.MARKER, FileAccess.READ)
	if mode not in ["edit", "reopen"] or Engine.is_editor_hint() or not marker \
			or marker.get_line() != Fixture.SCENE or marker.get_position() != marker.get_length():
		printerr("Run edit then reopen on a newly created terrain_seam_test before baseline.")
		quit(1)
		return
	marker.close()
	if change_scene_to_file(Fixture.SCENE) != OK:
		quit(1)
		return
	await scene_changed
	for tick in 5:
		await physics_frame
	_world = current_scene.get_node("Terrain") as StreamingWorld
	_terrain = _world.get_node("Terrain")
	_preview = TerrainPreview.new(current_scene, FileAccess.get_sha256(Fixture.SCENE), null)
	var ok: bool = _terrain.storage_path == Fixture.STORE and _terrain.owner == current_scene \
			and _world.get_diagnostics().active_cells == 2 and _terrain.has_method("kit_layers_status") \
			and _preview.select(_world, Vector2i.ZERO).ok and _command("brush") and not _last.dirty
	if ok and mode == "edit":
		for test in [_stack, _publish]:
			if not test.call():
				printerr("Failed ", test.get_method(), " ", _last, " ", _layers())
				ok = false
				break
			print("Passed ", test.get_method())
	elif ok:
		ok = _published() and not _last.can_undo and not _last.can_redo
	if ok:
		ok = _terrain.sculpt_command(&"close").ok
	print("Terrain edit layers %s %s" % [mode, "PASS" if ok else "FAIL"])
	quit(0 if ok else 1)


func _layers() -> Dictionary:
	return _preview.landscape_state().layers


func _command(action: String) -> bool:
	_last = _preview.sculpt({"command": action})
	return _last.ok


func _edit(op: String, id := 0, fields := {}, rejected := false) -> bool:
	var request := {"command": "layers", "op": op, "id": 999}
	if id > 0:
		request.layer_id = float(id)
	request.merge(fields)
	var cursor: int = _last.history_cursor
	_last = _preview.sculpt(request)
	if rejected:
		return not _last.ok and _last.history_cursor == cursor
	if not _last.ok:
		printerr("Layer operation failed ", request, " ", _last)
	return _last.ok


func _ray(sample: Vector2i) -> Vector3:
	return Fixture.OFFSET + Vector3(sample.x * STEP, 40, sample.y * STEP) - _world.get_origin_offset()


func _mask() -> PackedByteArray:
	return _terrain.get_paint_target_image(TARGET).get_data()


func _stamp(tool: StringName) -> bool:
	var accepted: bool
	if tool == &"paint":
		accepted = _terrain.paint_sample(_ray(CENTER), Vector3.DOWN, 6.0, 1.0, false, 0.1, true, TARGET)
	else:
		accepted = _terrain.sculpt_sample(_ray(HOLE if tool == &"visibility" else CENTER),
				Vector3.DOWN, 6.0, 1.0, false, 0.1, true, 0.5, tool, {})
	if not accepted:
		return false
	_last = _terrain.sculpt_command(&"end")
	return _last.ok and _last.can_undo and _last.dirty


func _stack() -> bool:
	var baseline: Dictionary = _terrain.get_height_edit_layer_state()
	var original: PackedFloat32Array = _terrain.get_heights()
	var mask := _mask()
	var initial := _layers()
	if not initial.enabled or initial.layers.size() != 1 or mask[INDEX] != 0:
		return false
	var base: int = initial.active
	if not _edit("enable") or _last.dirty or not _edit("create", 0, {"name": "First pass"}):
		return false
	var layer: int = _layers().active
	if layer == base or not _edit("rename", layer, {"name": initial.layers[0].name}, true) \
			or not _edit("rename", layer, {"name": "Earthworks"}) \
			or not _edit("combined", 0, {"value": false}) or _layers().combined \
			or not _edit("combined", 0, {"value": true}):
		return false
	if not _stamp(&"raise") or not _stamp(&"paint") or not _stamp(&"visibility"):
		return false
	var full: float = _terrain.get_heights()[INDEX]
	var weight := _mask()[INDEX]
	if full <= 0.0 or weight < 2 or not _terrain.is_height_quad_hidden(HOLE):
		return false
	if not _edit("alpha", layer, {"value": -0.5}) \
			or not is_equal_approx(_terrain.get_heights()[INDEX], -0.5 * full) \
			or not _edit("alpha", layer, {"value": 0.5}) \
			or not _edit("paint_alpha", layer, {"value": 0.5}):
		return false
	var weighted: PackedFloat32Array = _terrain.get_heights()
	var blended := _mask()
	if not is_equal_approx(weighted[INDEX], full * 0.5) or abs(2 * blended[INDEX] - weight) > 1:
		return false
	if not _edit("subtractive", layer, {"target": TARGET, "value": true}) or _mask()[INDEX] != 0 \
			or not _command("undo") or _mask() != blended or not _command("redo") or _mask()[INDEX] != 0 \
			or not _edit("subtractive", layer, {"target": TARGET, "value": false}):
		return false
	if not _edit("visible", layer, {"value": false}) or _terrain.get_heights() != original \
			or _mask() != mask or _terrain.is_height_quad_hidden(HOLE) \
			or not _edit("locked", layer, {"value": true}) or not _edit("select", base) \
			or not _edit("select", layer) or not _edit("delete", layer, {}, true) \
			or not _edit("collapse", 0, {}, true) or not _edit("visible", layer, {"value": true}) \
			or _terrain.sculpt_sample(_ray(CENTER), Vector3.DOWN, 6.0, 1.0, false, 0.1, true) \
			or not _edit("locked", layer, {"value": false}):
		return false
	if not _edit("create") or not _edit("move", layer, {"index": 2.0}) \
			or _layers().layers[2].id != layer or not _edit("delete", layer) \
			or _terrain.get_heights() != original or _mask() != mask or not _command("undo") \
			or _terrain.get_heights() != weighted or _mask() != blended or not _command("redo") \
			or not _command("undo"):
		return false
	var before: Dictionary = _terrain.get_height_edit_layer_state()
	if not _edit("collapse") or _layers().layers.size() != 1 or _layers().active != base \
			or _terrain.get_heights() != weighted or _mask() != blended or not _terrain.is_height_quad_hidden(HOLE) \
			or not _command("undo") or _terrain.get_height_edit_layer_state() != before \
			or not _command("redo") or not _command("undo") or not _edit("select", layer) or _last.can_redo:
		return false
	return _command("discard") and not _last.dirty and not _last.can_undo and not _last.can_redo \
			and _terrain.get_heights() == original and _mask() == mask and not _terrain.is_height_quad_hidden(HOLE) \
			and _terrain.get_height_edit_layer_state() == baseline


func _hashes() -> Dictionary:
	var hashes := {}
	for path in Fixture.LEVEL_FILES:
		hashes[path] = FileAccess.get_sha256(path)
	for file in Fixture.FILES:
		hashes[file] = FileAccess.get_sha256(Fixture.STORE.path_join(file))
	return hashes


func _publish() -> bool:
	var original := _hashes()
	var base: int = _layers().active
	if not _edit("create", 0, {"name": PUBLISHED}):
		return false
	var layer: int = _layers().active
	if not _edit("alpha", layer, {"value": 0.5}) or not _edit("paint_alpha", layer, {"value": 0.25}) \
			or not _edit("subtractive", layer, {"target": TARGET, "value": true}) \
			or not _edit("visible", layer, {"value": false}) or not _edit("locked", layer, {"value": true}) \
			or not _edit("select", base) or _last.dirty_cells != 0 or not _command("save") \
			or _last.dirty or _last.baked_cells != 0:
		return false
	var actual := _hashes()
	for file in original:
		if (actual[file] != original[file]) != (file == "heightfield.res"):
			printerr("Unexpected file change or unchanged metadata in ", file)
			return false
	return _published() and _command("undo") and _last.dirty and _command("redo") and not _last.dirty \
			and _edit("rename", base, {"name": "Transient"}) and _command("discard") and _published()


func _published() -> bool:
	var stack := _layers()
	if not stack.enabled or stack.layers.size() != 2 or stack.active != stack.layers[0].id:
		return false
	var row: Dictionary = stack.layers[1]
	return row.name == PUBLISHED and row.locked and not row.visible and row.alpha == 0.5 \
			and row.paint_alpha == 0.25 and row.subtractive.has(String(TARGET)) \
			and stack.layers[0].name != "Transient" and not _last.dirty \
			and _mask()[INDEX] == 0 and _mask()[20 * STRIDE + Fixture.SEGMENTS] == 255 \
			and is_zero_approx(_terrain.get_heights()[INDEX]) and not _terrain.is_height_quad_hidden(HOLE)
