extends "prop_gizmo_probe.gd"

# Uses the same guarded disposable level and publication cleanup as the gizmo
# probe. Run edit, reopen and cleanup in separate processes, sequentially.
const SECOND := ID + "2"


func _open_preview() -> void:
	super()
	_props.group_committed.connect(_on_group_transform)


func _edit() -> bool:
	var terrain := Terrain.new()
	var heights := PackedFloat32Array()
	for z in 128:
		for x in 128:
			heights.append((x - 63.5) * 0.1)
	if not terrain._create_landscape_from_data(Vector2i.ONE, 125, 127, heights, {}, true):
		terrain.free()
		return _fail("Cannot create the ground fixture.")
	var world := StreamingWorld.new()
	world.set_meta("creation_kit_preview", true)
	world.world_size = Vector2i.ONE * 125
	world.cell_size = 125
	world.position = Vector3(-62.5, 0, -62.5)
	world.add_child(terrain)
	current_scene.add_child(world)
	_camera.position = Vector3(3, 10, 10)
	_camera.look_at(Vector3.ZERO)
	var req := {"asset": BENCH, "u": 0.5, "v": 0.5, "repeat": true, "align": true}
	var hover := _directory.path_join("prop_drag.json")
	_write("prop_drag.json", req)
	if not _props.poll_asset_drag(_directory, true) or _props._ghost == null or not _props._ghost.root.visible \
			or _props.status().objects_dirty or FileAccess.file_exists(hover):
		return _fail("Drag preview did not follow the cursor or dirtied the scene.")
	for mesh in _props._ghost.meshes:
		if not is_equal_approx(mesh.transparency, 0.18):
			return _fail("The cursor ghost should retain 82% opacity.")
	var pose := _props._ghost.root.global_transform
	_write("prop_drag.json", {})
	_props.poll_asset_drag(_directory, true)
	if _props._ghost != null or not _props.snapshot().is_empty():
		return _fail("Cancelled drop left a placement.")
	if _props.command({"command": "drop", "asset": BENCH, "u": 2.0, "v": 1.0}).ok:
		return _fail("Dropped a reference outside the viewport.")
	var before := _props.snapshot()
	var result := _props.command(req.merged({"command": "drop"}))
	_record_prop_edit(before)
	_bench = current_scene.get_node_or_null(ID)
	if not result.ok or not _bench or not _props.is_placing() or not _bench.global_transform.is_equal_approx(pose):
		return _fail("Drop did not commit the ghost pose or did not repeat.")
	var placed := _props._placements[ID]
	for mesh in placed.meshes:
		if not is_zero_approx(mesh.transparency):
			return _fail("The placed bench retained cursor transparency.")
	placed.cycle_visibility()
	for mesh in placed.meshes:
		if not is_equal_approx(mesh.transparency, 0.7):
			return _fail("Explicit ghost mode should still reveal the terrain behind an object.")
	placed.set_hidden(false)
	var normal: Vector3 = terrain.sample_foliage_ground(Vector2(62.5, 62.5)).normal
	if normal.is_equal_approx(Vector3.UP) or not normal.is_equal_approx(_bench.global_basis.y):
		return _fail("Align to slope did not use the terrain normal.")
	var second := Vector3(4, 0.4064, 0)
	var screen := _camera.unproject_position(second)
	_click(screen, true)
	_click(screen, false)
	_key(KEY_ESCAPE)
	if _props.is_placing() or _history._entries.size() != 2 or not current_scene.has_node(SECOND):
		return _fail("A repeated click must place an independent object and Esc must stop.")
	var other := current_scene.get_node(SECOND) as Node3D
	if not _history.apply("undo").ok or _props.snapshot().has(SECOND) or not _history.apply("redo").ok:
		return _fail("Repeated placements should undo and redo individually.")
	var pixel := _camera.unproject_position(_bench.to_global(Vector3(0, 0.29, 0)))
	_click(pixel, true, true)
	_click(pixel, false)
	if _props.status().selection.size() != 2 or _props.status().selected != ID:
		return _fail("Ctrl-click must add the other reference as the pivot.")
	var baseline := _props._selection_poses()
	_frame_bench()
	var start := _project(Vector3.RIGHT * _span() * 0.7)
	var end := _project(Vector3.RIGHT * (_span() * 0.7 + 0.81))
	_click(start, true)
	_motion(start, end)
	_key(KEY_ESCAPE)
	if baseline != _props._selection_poses():
		return _fail("Esc must restore every member.")
	_click(start, true)
	_motion(start, end)
	_click(end, false, true)
	if not (_bench.transform.origin - baseline[ID].origin).is_equal_approx(Vector3.RIGHT) \
			or not (other.transform.origin - baseline[SECOND].origin).is_equal_approx(Vector3.RIGHT):
		return _fail("The gizmo must move both members.")
	if not _history.apply("undo").ok or _props._selection_poses() != baseline or not _history.apply("redo").ok:
		return _fail("Group history should restore the full selection in one step.")
	var separation := _bench.position.distance_to(other.position)
	if not _props.command({"command": "transform", "fields": {"scale": 1.5, "ry": 90.0, "y": 65.0}}).ok \
			or not is_equal_approx(_bench.position.distance_to(other.position), separation * 1.5):
		return _fail("Group rotation and scale should preserve relative geometry.")
	_key(KEY_F)
	for node: Node3D in [_bench, other]:
		var ground := _props._ground_at(node.global_position)
		if ground.is_empty() or not Vector3(ground.position).is_equal_approx(node.global_position):
			return _fail("F must project each member on the terrain.")
	var key := InputEventKey.new()
	key.pressed = true
	key.keycode = KEY_D
	key.ctrl_pressed = true
	_preview_input(key)
	if _props.snapshot().size() != 4 or _props.status().selection.size() != 2 or ID in _props.status().selection:
		return _fail("Ctrl+D must select two new copies.")
	if not _history.apply("undo").ok or _props.snapshot().size() != 2 or not _history.apply("redo").ok:
		return _fail("Duplication should be a single undo entry.")
	_key(KEY_DELETE)
	if _props.snapshot().size() != 2 or not _history.apply("undo").ok or _props.snapshot().size() != 4:
		return _fail("Group deletion should also undo in one step.")
	return _save()


func _reopen() -> bool:
	if _props.status().objects_dirty or _props.snapshot().size() != 4:
		return _fail("Reload must find exactly four saved references.")
	for id in [ID, SECOND]:
		var prop := current_scene.get_node_or_null(id) as Node3D
		if not prop or not is_equal_approx(prop.scale.x, 1.5) or absf(prop.position.y) > 2:
			return _fail("Lost a placed transform.")
	return true
