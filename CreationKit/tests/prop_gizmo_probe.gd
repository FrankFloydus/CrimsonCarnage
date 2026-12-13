extends "../bridge/region_preview.gd"

# Run -- edit, -- reopen, -- cleanup in separate game processes. Use the same
# level and object paths as the Kit so Save Objects exercises its real guards.
const Store := preload("../bridge/worldspace_store.gd")
const Publication := preload("res://addons/creation_kit_sync/publication.gd")
const ROOT := "res://.godot/creation_kit/prop_gizmo_probe"
const OWNER := ROOT + "/.test_scene"
const BENCH := "res://models/props/furniture/stone_bench.tscn"
const ID := "WorldObjects/StoneBench"

var _fixture: String
var _scene: String
var _objects: String
var _event: String
var _bench: Node3D


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var step := args[0] if args.size() == 1 else ""
	var ok := false
	if not Engine.is_editor_hint() and step in ["edit", "reopen", "cleanup"] and _paths(step == "edit"):
		if step == "cleanup":
			ok = _cleanup()
		elif (step == "reopen" or _create()) and change_scene_to_file(_scene) == OK:
			await scene_changed
			_open_preview()
			await physics_frame
			ok = _reopen() if step == "reopen" else _edit()
	print("Prop gizmo ", step, " ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _paths(create: bool) -> bool:
	var project := DirAccess.open("res://")
	for folder: String in [".godot", ".godot/creation_kit", ".godot/creation_kit/prop_gizmo_probe",
			".godot/creation_kit/publications", "world", "scenes", "scenes/levels"]:
		if project.is_link(folder):
			return _fail("Refusing to use a linked directory for the probe.")
	if create and DirAccess.dir_exists_absolute(ROOT):
		return _fail("A previous probe exists. Check it before running cleanup.")
	if not create and not FileAccess.file_exists(OWNER):
		return false
	var token := Crypto.new().generate_random_bytes(8).hex_encode() if create else FileAccess.get_file_as_string(OWNER)
	if token.length() != 16 or not token.is_valid_hex_number(false):
		return false
	_fixture = "ck_prop_gizmo_probe_" + token
	_scene = "res://scenes/levels/" + _fixture + ".tscn"
	_objects = "res://world/" + _fixture + "/world_objects.tscn"
	_event = Publication.DIRECTORY.path_join((_scene + "\n" + _objects).sha256_text() + ".event")
	if create:
		if FileAccess.file_exists(_scene) or DirAccess.dir_exists_absolute(_objects.get_base_dir()) or FileAccess.file_exists(_event):
			return false
		if DirAccess.make_dir_recursive_absolute(ROOT) != OK:
			return false
		var marker := FileAccess.open(OWNER, FileAccess.WRITE)
		if marker == null or not marker.store_string(token):
			return false
		marker.close()
	return true


func _create() -> bool:
	if DirAccess.make_dir_recursive_absolute(_scene.get_base_dir()) != OK or DirAccess.make_dir_absolute(_objects.get_base_dir()) != OK:
		return false
	var objects := Node3D.new()
	objects.name = "WorldObjects"
	objects.set_meta(&"prop_probe", _fixture)
	var reason := Store._pack(objects, _objects)
	objects.free()
	if not reason.is_empty():
		return _fail(reason)
	var level := Node3D.new()
	level.name = "GizmoProbe"
	level.set_meta(&"prop_probe", _fixture)
	if Store._instance(level, _objects) == null:
		level.free()
		return false
	reason = Store._pack(level, _scene)
	level.free()
	return reason.is_empty() or _fail(reason)


func _cleanup() -> bool:
	# Never recurse into project directories or remove an unrelated replacement.
	if DirAccess.open("res://world").is_link(_fixture):
		return false
	for path: String in [_scene, _objects]:
		if FileAccess.file_exists(path) and not FileAccess.get_file_as_string(path).contains('metadata/prop_probe = "' + _fixture + '"'):
			return _fail("Unrecognized fixture at " + path)
	if FileAccess.file_exists(_event) and not FileAccess.get_file_as_string(_event).begins_with(_scene + "\n" + _objects + "\n"):
		return false
	for path: String in [_event, _scene, _objects, ROOT + "/props.json", ROOT + "/sculpt.json", ROOT + "/focus.json"]:
		if FileAccess.file_exists(path) and DirAccess.remove_absolute(path) != OK:
			return false
	var folder := _objects.get_base_dir()
	if DirAccess.dir_exists_absolute(folder) and DirAccess.remove_absolute(folder) != OK:
		return false
	return DirAccess.remove_absolute(OWNER) == OK and DirAccess.remove_absolute(ROOT) == OK


func _open_preview() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.size = Vector2i(960, 640)
	_directory = ProjectSettings.globalize_path(ROOT)
	_create_view()
	_props = PropPreview.new(current_scene, _camera)
	_authoring = TerrainPreview.new(current_scene, FileAccess.get_sha256(_scene), _camera)
	_history = ViewHistory.new(_authoring, _props)
	_props.status_changed.connect(_publish_prop_status)
	_props.redraw_requested.connect(_overlay.queue_redraw)
	_props.transform_committed.connect(_on_prop_transform)
	root.focus_exited.connect(_release_input)


func _edit() -> bool:
	var level_revision := FileAccess.get_sha256(_scene)
	if not _props.command({"command": "place", "asset": BENCH}).ok or not _props._place_at(Vector3.ZERO).is_empty():
		return _fail("Cannot seed a managed stone bench.")
	if not _save() or not _props.command({"command": "select", "prop_id": ""}).ok:
		return false
	var baseline := FileAccess.get_sha256(_objects)
	_bench = current_scene.get_node_or_null(ID)
	if not _bench:
		return _fail("The seed placement is missing.")
	_frame_bench()
	if not _pick_bench() or not _props.command({"command": "gizmo", "mode": "scale"}).ok:
		return _fail("A visible mesh click did not select the managed reference.")

	_key(KEY_2)
	if _props.status().gizmo_mode != "move":
		return _fail("2 did not switch from Scale to Move.")
	var start := _project(Vector3.RIGHT * _span() * 0.7)
	var end := _project(Vector3.RIGHT * (_span() * 0.7 + 0.81))
	if not _drag(start, end, "escape") or not _drag(start, end, "focus"):
		return false
	# Exercise a real two-axis handle and a center drag viewed near the horizon.
	var xy := Vector3(0.30, 0.30, 0) * _span()
	var plane_start := _project(xy)
	var plane_end := _project(xy + Vector3(0.9, 0.45, 0))
	_click(plane_start, true)
	_motion(plane_start, plane_end)
	if not _bench.position.is_equal_approx(Vector3(1, 0.5, 0)):
		return _fail("The XY plane should constrain Z and snap X and Y independently.")
	_key(KEY_ESCAPE)
	_click(plane_end, false)
	_camera.position = Vector3(0, 0.01, 9)
	_camera.look_at(Vector3.ZERO)
	var pivot := _project(Vector3.ZERO)
	if not _drag(pivot, pivot + Vector2(70, 50), "escape"):
		return false
	_frame_bench()
	if not _props.command({"command": "lock", "prop_id": ID}).ok:
		return false
	_click(start, true)
	if _props.is_dragging():
		return _fail("A locked prop started a drag.")
	_motion(start, end)
	_click(end, false)
	if _props.is_dragging() or _props.status().objects_dirty or _history.status().can_undo or _pick_bench():
		return _fail("A locked prop remained editable in the viewport.")
	if not _props.command({"command": "unlock_all"}).ok or not _pick_bench():
		return _fail("Unlock failed.")
	if not _drag(start, end) or not _bench.transform.is_equal_approx(Transform3D(Basis.IDENTITY, Vector3.RIGHT)):
		return _fail("Expected a Ctrl-snapped 1 m translation on X.")

	_frame_bench()
	_key(KEY_3)
	var point := Vector3(0.7, 0, 0.3).normalized() * _span() * 0.8
	if not _drag(_project(point), _project(point.rotated(Vector3.UP, deg_to_rad(28.0)))) \
			or not _bench.transform.is_equal_approx(Transform3D(Basis(Vector3.UP, deg_to_rad(30.0)), Vector3.RIGHT)):
		return _fail("Expected a Ctrl-snapped 30 degree rotation about Y.")
	_key(KEY_4)
	var center := _project(Vector3.ZERO)
	if not _drag(center, center + Vector2(83, 0)) or not _bench.transform.is_equal_approx(_expected()):
		return _fail("Expected a Ctrl-snapped uniform scale of 1.8.")
	# A click without motion must leave both the selected prop and history intact.
	var entries := _history._entries.size()
	_click(center, true)
	_click(center, false)
	if _history._entries.size() != entries or not _bench.transform.is_equal_approx(_expected()):
		return _fail("A handle click with no movement added a history entry.")
	if not _props.status().objects_dirty or FileAccess.get_sha256(_objects) != baseline:
		return _fail("Transforms must stay in the preview until Save Objects.")
	# Invalidate the stored revision while a drag is active. The original
	# scene remains untouched and neither release nor history may bypass it.
	_click(center, true)
	_motion(center, center + Vector2(30, 0))
	var revision: String = _props._store._revision
	_props._store._revision = "stale"
	_click(center + Vector2(30, 0), false, true)
	if _props.is_dragging() or _history._entries.size() != entries or _history.apply("undo").ok \
			or not _bench.transform.is_equal_approx(_expected()) or _props.command({"command": "save"}).ok:
		return _fail("A stale drag, undo or save bypassed revision checks.")
	_props._store._revision = revision
	if not _props.command({"command": "lock"}).ok or not _save():
		return false
	if FileAccess.get_sha256(_objects) == baseline or FileAccess.get_sha256(_scene) != level_revision:
		return _fail("Save Objects should change only the object subscene.")
	return true


func _save() -> bool:
	var result := _props.command({"command": "save"})
	return (result.ok and not result.objects_dirty) or _fail(str(result))


func _reopen() -> bool:
	_bench = current_scene.get_node_or_null(ID)
	if not _bench or not _props.snapshot().has(ID) or not _bench.transform.is_equal_approx(_expected()):
		return _fail("The saved transform did not survive a fresh process.")
	_frame_bench()
	return not _props.status().objects_dirty and not _props.snapshot()[ID].locked and _pick_bench()


func _expected() -> Transform3D:
	return Transform3D(Basis(Vector3.UP, deg_to_rad(30.0)).scaled(Vector3.ONE * 1.8), Vector3.RIGHT)


func _frame_bench() -> void:
	_camera.global_position = _bench.global_position + Vector3(5, 6, 9)
	_camera.look_at(_bench.global_position)
	_navigation.adopt_view(_bench.global_position, 2.0)


func _span() -> float:
	var depth := -_camera.to_local(_bench.global_position).z
	return 200.0 * depth / (_camera.get_camera_projection().y.y * root.get_visible_rect().size.y)


func _project(offset: Vector3) -> Vector2:
	return _camera.unproject_position(_bench.global_position + offset)


func _pick_bench() -> bool:
	var pixel := _camera.unproject_position(_bench.to_global(Vector3(0, 0.29, 0)))
	_click(pixel, true)
	_click(pixel, false)
	return _props.status().selected == ID and not _props.is_dragging()


func _drag(start: Vector2, end: Vector2, cancel := "") -> bool:
	var before := _bench.transform
	var count := _history._entries.size()
	_click(start, true)
	if not _props.is_dragging():
		return _fail("No handle at " + str(start))
	for i in 4:
		_motion(start.lerp(end, i * 0.25), start.lerp(end, (i + 1) * 0.25))
	if _bench.transform.is_equal_approx(before) or _history._entries.size() != count:
		return _fail("A drag must update the reference live without recording individual events.")
	if cancel == "escape":
		_key(KEY_ESCAPE)
	elif cancel == "focus":
		root.focus_exited.emit()
	_click(end, false, true)
	if _props.is_dragging():
		return _fail("Unfinished drag after release.")
	if not cancel.is_empty():
		return (_history._entries.size() == count and _bench.transform.is_equal_approx(before) \
				and not _props.status().objects_dirty) or _fail(cancel + " failed to cancel the drag.")
	var after := _bench.transform
	print("Committed transform ", after)
	if _history._entries.size() != count + 1 or not _history.apply("undo").ok or not _bench.transform.is_equal_approx(before) \
			or not _history.apply("redo").ok or not _bench.transform.is_equal_approx(after):
		return _fail("Each drag must undo and redo in one step.")
	return true


func _key(code: Key) -> void:
	var event := InputEventKey.new()
	event.pressed = true
	event.keycode = code
	_preview_input(event)


func _click(pixel: Vector2, down: bool, ctrl := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = MOUSE_BUTTON_LEFT
	event.button_mask = MOUSE_BUTTON_MASK_LEFT if down else 0
	event.position = pixel
	event.pressed = down
	event.ctrl_pressed = ctrl
	_preview_input(event)


func _motion(from: Vector2, to: Vector2) -> void:
	var event := InputEventMouseMotion.new()
	event.position = to
	event.relative = to - from
	event.button_mask = MOUSE_BUTTON_MASK_LEFT
	event.ctrl_pressed = true
	_preview_input(event)


func _fail(reason: String) -> bool:
	printerr(reason)
	return false
