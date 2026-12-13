extends "prop_gizmo_probe.gd"

# Use the same guarded fixture and serial edit / reopen / cleanup processes as
# prop_gizmo_probe. The two partitions and generated resources exist in memory.
const Generated := preload("res://scripts/world/region_generated_objects.gd")
const LEFT := "res://data/landscape/in_memory_object_edit_west"
const RIGHT := "res://data/landscape/in_memory_object_edit_east"
const ASSET := "res://models/vegetation/fixture_palm.tres"
const A := Vector3(-4, 1, 0)
const B := Vector3(-10, 1, 0)
const MOVED := Vector3(4, 2, 1)

class EditorObjects extends Generated:
	func _cell_source(_world: StreamingWorld, terrain: Terrain) -> Node3D:
		return terrain

var _renderer: Generated
var _map: Node3D
var _worlds: Array[StreamingWorld] = []
var _edit_mode := false


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var step := args[0] if args.size() == 1 else ""
	_edit_mode = step == "edit"
	var ok := false
	if not Engine.is_editor_hint() and step in ["edit", "reopen", "cleanup"] and _paths(_edit_mode):
		if step == "cleanup":
			ok = _cleanup()
		elif (_create() if _edit_mode else true) and change_scene_to_file(_scene) == OK:
			await scene_changed
			_open_preview()
			for i in 8:
				await physics_frame
			ok = _edit() if _edit_mode else _reopen()
	print("Generated object edits ", step, " ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _data(reverse: bool) -> Resource:
	var plant := FoliageType.new()
	plant.source = BoxMesh.new()
	plant.auto_ground_contact = false
	plant.collision_radius = 0.25
	plant.collision_height = 1.8
	var a := Transform3D(Basis.IDENTITY, A)
	var b := Transform3D(Basis.IDENTITY, B)
	if reverse:
		a.origin.y += 0.2
	var data := Resource.new()
	data.set_meta(&"object_assets", {ASSET: plant})
	data.set_meta(&"object_batches", {ASSET: [b, a] if reverse else [a, b]})
	data.set_meta(&"object_coatings", {ASSET: [{"start": 1 if reverse else 0, "count": 1,
			"settings": {"texture_set": StandardMaterial3D.new(), "profile": "sand", "coverage": 0.6, "variation": 0.1}}]})
	return data


func _open_preview() -> void:
	super()
	_props.brush_committed.connect(_record_prop_edit)
	for side in 2:
		var world := StreamingWorld.new()
		world.position = Vector3(-16 if side == 0 else 0, 0, -8)
		world.set_cell_size(16)
		world.set_world_size(Vector2i(16, 16))
		world.set_load_distance(16)
		world.fill_test_cells(Rect2i(0, 0, 1, 1))
		world.set_meta(&"cell_offset", Vector2i(side, 0))
		if _edit_mode:
			world.set_meta(&"creation_kit_preview", true)
		var terrain := Terrain.new()
		var heights := PackedFloat32Array()
		heights.resize(128 * 128)
		if _edit_mode and not terrain._create_landscape_from_data(Vector2i.ONE, 16, 127, heights, {}, true):
			push_error("Cannot initialize the brush fixture.")
		terrain.name = "Terrain"
		terrain.storage_path = LEFT if side == 0 else RIGHT
		world.add_child(terrain)
		var eye := Node3D.new()
		eye.name = "Eye"
		eye.position = Vector3(8, 3, 8)
		world.add_child(eye)
		world.streaming_source = ^"Eye"
		_worlds.append(world)
		current_scene.add_child(world)
	_map = Node3D.new()
	_map.name = "ClimateRegions"
	current_scene.add_child(_map)
	_map.set_meta(&"terrain_generated_objects", {LEFT: _data(not _edit_mode)})
	_renderer = Generated.new()
	_renderer.name = "GeneratedObjects"
	_map.add_child(_renderer)


func _group(side: int) -> Node3D:
	return _worlds[side].get_node_or_null(^"LiveCells/Cell_0_0/GeneratedObjects") as Node3D


func _count(side: int) -> int:
	var group := _group(side)
	var n := 0
	if group:
		for node in group.get_children():
			if node is MultiMeshInstance3D:
				n += node.multimesh.instance_count
	return n


func _hit(point: Vector3) -> bool:
	_camera.global_position = point + Vector3(0, 3, 6)
	_camera.look_at(point)
	var pixel := _camera.unproject_position(point)
	_click(pixel, true)
	_click(pixel, false)
	return _props.status().generated_selected


func _stroke(mode: String, point: Vector3, cancel := false) -> bool:
	var settings := {"command": "brush", "mode": mode, "radius": 1.5, "density": 1.0, "asset": BENCH}
	if not _props.command(settings).ok:
		return _fail("Cannot start the " + mode + " brush.")
	_camera.global_position = point + Vector3(0, 6, 4)
	_camera.look_at(point)
	var pixel := _camera.unproject_position(point)
	var cursor := _history._cursor
	_click(pixel, true)
	_motion(pixel, pixel + Vector2(30, 0))
	if not _props.is_dragging() or cursor != _history._cursor:
		return _fail("A brush sample entered history before release.")
	if cancel:
		_key(KEY_ESCAPE)
	_click(pixel + Vector2(30, 0), false)
	_props.cancel_placement()
	return _history._cursor == cursor + (0 if cancel else 1)


func _edit() -> bool:
	var first := Generated.edit_id(LEFT, ASSET, Generated.source_key(A))
	var second := Generated.edit_id(LEFT, ASSET, Generated.source_key(B))
	var original := FileAccess.get_sha256(_objects)
	var legacy := Node3D.new()
	var readonly := PropPreview.new(legacy, _camera)
	var rejected: bool = not readonly.command({"command": "brush", "mode": "add", "asset": BENCH}).ok \
			and not readonly.command({"command": "restore_generated", "edit_id": first}).ok
	legacy.free()
	if not rejected:
		return _fail("A level without WorldObjects accepted a persistent edit.")
	var sample := _data(false)
	var poses: Array[Transform3D] = []
	for i in 64:
		poses.append(Transform3D(Basis.IDENTITY, Vector3(-8.0 + (i % 8) * 0.1, 0, (i >> 3) * 0.1)))
	sample.set_meta(&"object_batches", {ASSET: poses})
	_renderer.set_partition(LEFT, sample)
	var tools := _props._generated
	var center := Vector3(-8, 0, 0)
	if not tools.brush(center, 2, 0.5, false, {}) or tools.edits.size() >= 64 or tools.brush(center, 2, 0.5, false, {}):
		return _fail("A repeated thinning stroke accumulated or removed every object.")
	if not tools.brush(center, 2, 1.0, true, {}) or not tools.edits.is_empty():
		return _fail("Restore did not clear the thinning mask.")
	_renderer.set_partition(LEFT, _data(false))
	if _count(0) != 2 or not _hit(A) or _props.status().selected != first or _count(0) != 1:
		return _fail("Picking did not extract exactly one generated member from its batch.")
	if _props.status().objects_dirty or not _props.snapshot().is_empty():
		return _fail("Picking a generated member created an authoring edit.")
	_bench = _props._placements[first].root
	_frame_bench()
	var start := _project(Vector3.RIGHT * _span() * 0.7)
	var end := _project(Vector3.RIGHT * (_span() * 0.7 + 0.81))
	if not _drag(start, end) or not _history.apply("undo").ok or _props.status().objects_dirty:
		return _fail("Gizmo edits should undo all the way to the generated pose.")
	var before := _props.snapshot()
	var fields := {"x": MOVED.x, "y": MOVED.y, "z": MOVED.z, "ry": 45.0, "scale": 1.5}
	if not _props.command({"command": "transform", "fields": fields}).ok or not _history.record_props(before):
		return _fail("Generated transform did not enter history.")
	_props.command({"command": "select", "prop_id": ""})
	if _count(0) != 1 or _count(1) != 1 or not _history.apply("undo").ok or _count(0) != 2 or _count(1) != 0:
		return _fail("A cross-partition edit did not undo both cells.")
	if not _history.apply("redo").ok or not _hit(MOVED) or _props.status().selected != first:
		return _fail("Picking the moved batch member lost its source identity.")
	_props.command({"command": "select", "prop_id": ""})
	if not tools.brush(MOVED, 1, 1.0, false, {}) or not tools.brush(MOVED, 1, 1.0, true, {}) \
			or not tools.edits[first].pose.origin.is_equal_approx(MOVED):
		return _fail("Brush restore lost a prior manual transform.")
	if not _hit(B):
		return _fail("Cannot pick the second generated member.")
	_key(KEY_DELETE)
	if _count(0) != 0 or not _history.apply("undo").ok or _count(0) != 1 or not _history.apply("redo").ok:
		return _fail("Delete or its history changed the wrong member.")
	if not _props.command({"command": "restore_generated", "edit_id": second}).ok or _count(0) != 1:
		return _fail("Explicit restore failed.")
	var ground := Vector3(B.x, 0, B.z)
	if not _stroke("exclude", ground, true) or _count(0) != 1:
		return _fail("Cancelled exclusion changed the batch.")
	if not _stroke("exclude", ground) or _count(0) != 0 or not _stroke("restore", ground) or _count(0) != 1:
		return _fail("Exclude and restore strokes did not release in a single undo step.")
	if not _history.apply("undo").ok or _count(0) != 0:
		return _fail("Undoing restore did not recover the exclusion.")
	if not _stroke("add", Vector3(-5, 0, 5)) or _props._records().is_empty():
		return _fail("The Add brush did not create manual references.")
	if not _history.apply("undo").ok or not _props._records().is_empty() or not _history.apply("redo").ok:
		return _fail("The Add brush did not undo/redo as one gesture.")
	if FileAccess.get_sha256(_objects) != original:
		return _fail("A preview gesture published data before Save Objects.")
	_renderer.set_partition(LEFT, _data(true))
	if _count(0) != 0 or _count(1) != 1:
		return _fail("Regeneration with a new height or order lost the edits.")
	_renderer.set_partition(LEFT, null)
	if _count(1) != 0:
		return _fail("A missing source rule left an orphaned placement.")
	_renderer.set_partition(LEFT, _data(false))
	var revision := _props._store._revision
	_props._store._revision = "stale"
	if _props.command({"command": "save"}).ok:
		return _fail("Save accepted a stale object revision.")
	_props._store._revision = revision
	return _count(1) == 1 and _save()


func _reopen() -> bool:
	var status := _props.status()
	if status.objects_dirty or status.generated_changes.size() != 2 or _props._records().is_empty():
		return _fail("Reopening lost edited or manual records.")
	if _count(0) != 0 or _count(1) != 1:
		return _fail("Fresh game process did not move/exclude the requested instances.")
	var group := _group(1)
	var batch := group.get_child(0) as MultiMeshInstance3D
	var material := batch.multimesh.mesh.surface_get_material(0) as WeatherMaterial3D
	var expected := 0.6 + (posmod(hash(Generated.source_key(A)), 5) - 2) * 0.05
	if not batch.has_meta(&"_crimson_directional_batch") or not material \
			or not material.authored_snow_projection is DirectionalMaterial \
			or not is_equal_approx(material.authored_snow_projection.coverage, expected):
		return _fail("Moved object lost its original directional finish after reorder and rebase.")
	var buffer := batch.multimesh.buffer
	var pos := batch.global_transform * Vector3(buffer[3], buffer[7], buffer[11])
	if not pos.is_equal_approx(MOVED) or not is_equal_approx(buffer[0], cos(PI / 4.0) * 1.5):
		return _fail("Runtime position, rotation or scale is incorrect.")
	if not group.get_child(1) is StaticBody3D:
		return _fail("Runtime did not move the generated collider.")
	_renderer.free()
	for world in _worlds:
		var tile := MeshInstance3D.new()
		tile.name = "PreviewCell_0_0"
		world.get_node("Terrain").add_child(tile, false, Node.INTERNAL_MODE_BACK)
	_renderer = EditorObjects.new()
	_renderer.name = "GeneratedObjects"
	_map.add_child(_renderer)
	if _worlds[0].has_node(^"Terrain/PreviewCell_0_0/GeneratedObjects") \
			or not _worlds[1].has_node(^"Terrain/PreviewCell_0_0/GeneratedObjects"):
		return _fail("Editor cell preview differs from the game.")
	var removed := Generated.edit_id(LEFT, ASSET, Generated.source_key(B))
	var before := _props.snapshot()
	if not _props.command({"command": "restore_generated", "edit_id": removed}).ok or not _history.record_props(before):
		return _fail("Restore after reopen failed.")
	if not _worlds[0].has_node(^"Terrain/PreviewCell_0_0/GeneratedObjects") or not _history.apply("undo").ok:
		return _fail("Restoring a deleted member did not refresh the editor tile.")
	return not _props.status().objects_dirty and _history.apply("redo").ok and _save()
