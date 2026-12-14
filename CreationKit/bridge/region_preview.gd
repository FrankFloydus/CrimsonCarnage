extends SceneTree

const PREVIEW_CAMERA := preload("preview_camera_navigation.gd")
const TerrainPreview := preload("terrain_preview.gd")
const TerrainCatalog := preload("terrain_catalog.gd")
const CellCoordinates := preload("cell_coordinates.gd")
const PropPreview := preload("prop_preview.gd")
const ViewHistory := preload("terrain_view_history.gd")
const RegionEdit := preload("region_view_edit.gd")
const Unified := preload("unified_region_data.gd")
const RegionDraft := preload("region_draft_preview.gd")
const MaterialStore := preload("material_store.gd")
const WorldWeather := preload("world_weather_preview.gd")
const SAVE_LIMIT := 1000000.0
const SCENE_DISTANCE := 34.0
const SCENE_ELEVATION := 0.39

class SceneOverlay extends Node2D:
	var render: Callable

	func _draw() -> void:
		render.call(self)

var _level_path: String
var _play_sequence := 0
var _right_press: InputEventMouseButton
var _right_start := 0
var _region_edit: RegionEdit
var _rule_guides := preload("region_rule_guides.gd").new()
var _region_draft: RegionDraft
var _region_draft_id := -1
var _corner_sequence := 0
var _region_snapshot_id := -1
var _region_snapshot := []
var _open_regions := 0
var _authoring: TerrainPreview
var _props: PropPreview
var _asset_changes := preload("preview_asset_changes.gd").new()
var _history: ViewHistory
var _stroke_cursor := 0
var _prop_revision := 0
var _props_navigating := false
var _landscape_revision := 0
var _landscape_toggle := 0
var _border_toggle := 0
var _cell_borders := false
var _cell_labels: CellCoordinates
var _history_sequence := 0
var _history_commands: Array[String] = []
var _terrain_revision := 0
var _last_status_frame := -1
var _queued_status := {}
var _save_shortcut := 0
var _save_requested := false
var _pending_writes := {}
var _directory: String
var _last_request := -1
var _request_timer: Timer
var _fast_poll_until := 0
var _camera: Camera3D
var _navigation: PREVIEW_CAMERA
var _overlay: SceneOverlay
var _sky: DynamicSky
var _weather: WorldWeather
var _bounds: AABB
var _terrains: Array[Terrain] = []
var _preview_sources: Array[Node3D] = []
var _streaming_focus := Vector3.INF
var _grid_worlds: Array[StreamingWorld] = []
var _scene_start: Vector3
var _scene_start_azimuth := 0.0
var _cell_world: StreamingWorld
var _cell_coordinate: Vector2i
var _cell_local_centre: Vector2
var _cell_size: Vector2
var _cell_origin_offset: Vector3
var _focus_revision := 0


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args.size() > 3 or not args[0].is_absolute_path() or not DirAccess.dir_exists_absolute(args[0]):
		printerr("Usage: region_preview.gd -- <session directory> <res://level.tscn> [scene]")
		quit(2)
		return
	_directory = args[0]
	if args.size() == 3 and args[2] != "scene":
		_startup_failure("This preview supports only the 3D scene.")
		return
	var path := args[1]
	if not path.begins_with("res://scenes/levels/") or path.simplify_path() != path or path.get_extension() != "tscn":
		_startup_failure("Choose a project level scene.")
		return
	var scene_revision := FileAccess.get_sha256(path)
	# Match game startup on RenderingDevice. Scene dependencies can load in
	# parallel, while instantiation and preview setup stay on the main thread.
	var packed: PackedScene
	if RenderingServer.get_rendering_device() and ResourceLoader.load_threaded_request(path, "PackedScene", true) == OK:
		packed = ResourceLoader.load_threaded_get(path) as PackedScene
	if packed == null:
		packed = ResourceLoader.load(path, "PackedScene") as PackedScene
	if packed == null:
		_startup_failure("The saved level could not be opened.")
		return
	var level := packed.instantiate() as Node3D
	if level == null:
		_startup_failure("The preview requires a 3D level.")
		return
	var terrains := level.find_children("*", "Terrain", true, false)
	if level is Terrain:
		terrains.push_front(level)
	if terrains.is_empty():
		level.free()
		_startup_failure("The level has no authored terrain.")
		return

	var initial := {}
	var initial_path := _directory.path_join("preview_environment.json")
	if FileAccess.file_exists(initial_path):
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(initial_path))
		if data is Dictionary:
			initial = data
	_cell_borders = bool(initial.get("cell_borders", false))
	var opening_cell: Variant = initial.get("cell", {})
	if not opening_cell is Dictionary or (not opening_cell.is_empty() and not _requested_cell_point(opening_cell).is_finite()):
		level.free()
		_startup_failure("Choose an authored cell from Cell View.")
		return
	var opening_point := _requested_cell_point(opening_cell)

	Engine.max_fps = 120
	root.title = "Dread Creation Kit — Render Window"
	root.set_flag(Window.FLAG_NO_FOCUS, false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.window_input.connect(_preview_input)
	root.focus_exited.connect(_release_input)
	var explorer := level.find_child("Player", true, false) as CharacterBody3D
	var has_spawn := explorer != null
	if has_spawn:
		var spawn := _authored_transform(explorer)
		var backwards := spawn.basis.z.normalized()
		_scene_start = spawn.origin - backwards * 18.0
		_scene_start_azimuth = atan2(backwards.x, backwards.z)
		# The runtime explorer captures the pointer from its _ready callback.
		explorer.get_parent().remove_child(explorer)
		explorer.free()
	_sky = level.find_child("DynamicSky", true, false) as DynamicSky
	if _sky == null:
		var skies := level.find_children("*", "DynamicSky", true, false)
		if not skies.is_empty():
			_sky = skies[0] as DynamicSky
	if _sky != null:
		_weather = WorldWeather.new()
		_weather.prepare(level, _sky, initial)
	_remove_gameplay(level)
	for world: StreamingWorld in level.find_children("*", "StreamingWorld", true, false):
		_prepare_streaming(world, has_spawn, opening_point)
	if level is StreamingWorld:
		_prepare_streaming(level, has_spawn, opening_point)
	_create_view()
	_props = PropPreview.new(level, _camera)
	_props.status_changed.connect(_publish_prop_status)
	_props.redraw_requested.connect(_overlay.queue_redraw)
	_props.transform_committed.connect(_on_prop_transform)
	_props.group_committed.connect(_on_group_transform)
	_props.brush_committed.connect(_record_prop_edit)
	root.mouse_exited.connect(_props.cancel_transform)
	_props.focus_requested.connect(_focus_prop)
	root.add_child(level)
	_cell_labels = CellCoordinates.new(_camera, _grid_worlds)
	_cell_labels.visible = _cell_borders
	_overlay.add_child(_cell_labels)
	_authoring = TerrainPreview.new(level, scene_revision, _camera)
	_authoring.attach_overlay(_overlay)
	_authoring.set_overlay_mode(str(initial.get("brush_overlay", "compact")))
	process_frame.connect(_tick_brush_overlay)
	_history = ViewHistory.new(_authoring, _props)
	_authoring.status_changed.connect(_on_terrain_command)
	_authoring.status_changed.connect(_cell_labels.invalidate.unbind(1))
	_authoring.scene_published.connect(_props.terrain_published)
	_authoring.landscape_changed.connect(_publish_landscape)
	_authoring.redraw_requested.connect(_overlay.queue_redraw)
	_navigation.pose_changed.connect(_overlay.queue_redraw)
	root.mouse_exited.connect(_authoring.cancel_stroke)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	for terrain: Terrain in terrains:
		_terrains.append(terrain)
		# Framing and navigation need the actual surface before the first stroke.
		if not terrain.storage_path.is_empty():
			var partition := terrain.get_parent() as StreamingWorld
			if partition == null or not partition.has_meta(&"cell_offset"):
				terrain.hydrate_terrain_source()
		var size := Vector2(terrain.get_cell_count()) * terrain.get_cell_size()
		var local := AABB(Vector3(0, -128, 0), Vector3(size.x, 256, size.y))
		var authored := terrain.get_region_bounds(Rect2i(Vector2i.ZERO, terrain.get_cell_count()))
		if authored.has_surface():
			local = authored
		var area := terrain.global_transform * local
		_bounds = _bounds.merge(area) if _bounds.has_surface() else area
	_level_path = path
	_region_draft = RegionDraft.new(path, _grid_worlds)
	_region_draft.status.connect(func(_message: String) -> void:
		_authoring.refresh_generated_targets()
		_overlay.queue_redraw()
		var report := _region_draft.last_status.duplicate()
		report.id = _region_draft_id
		_write("region_draft_status.json", report))
	_region_edit = RegionEdit.new(path, _grid_worlds, _camera, _props)
	_region_draft.tint_changed.connect(_region_edit._overlay.tint)
	_region_edit.redraw.connect(_overlay.queue_redraw)
	_region_edit.changed.connect(func(data: Dictionary) -> void: _write("region_stroke.json", data))
	_authoring.open_regions.connect(_request_regions)
	if not has_spawn:
		_scene_start = _bounds.get_center()
	_scene_start.y = _ground_height(_scene_start, _scene_start.y) + 1.0
	if opening_cell.is_empty():
		_reset_camera()
	else:
		var focused := _focus_cell(opening_cell)
		if not focused.ok:
			_startup_failure(focused.error)
			return
	_publish_prop_status(_props.status())
	_publish_landscape(_authoring.landscape_state())
	for world in _grid_worlds:
		world.origin_shifted.connect(_rebase_preview_camera.bind(world))
	if _weather:
		var applied := _environment(initial)
		if not applied.ok:
			_startup_failure(applied.error)
			return
	_request_timer = Timer.new()
	_request_timer.timeout.connect(_poll)
	root.add_child(_request_timer)
	_request_timer.start(0.08)
	var ready := {
		"ok": true, "level": path,
		"renderer": RenderingServer.get_current_rendering_driver_name(),
		"window": str(DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)),
		"bounds": [_bounds.position.x, _bounds.position.z, _bounds.end.x, _bounds.end.z],
		"time_minutes": roundi(_weather.level_hour * 60.0) % 1440 if _weather else 720,
		"view": "scene",
	}
	if is_instance_valid(_cell_world):
		ready.merge(_cell_status())
	_write("ready.json", ready)


func _authored_transform(node: Node3D) -> Transform3D:
	var pose := node.transform
	var ancestor := node.get_parent() as Node3D
	while ancestor != null:
		pose = ancestor.transform * pose
		ancestor = ancestor.get_parent() as Node3D
	return pose


func _prepare_streaming(world: StreamingWorld, has_spawn: bool, opening: Vector2) -> void:
	var source := Node3D.new()
	source.name = "RenderPreviewStreamingSource"
	var size := world.get_world_size()
	var to_local := _authored_transform(world).affine_inverse()
	source.position = to_local * _scene_start if has_spawn else Vector3(size.x * 0.5, 0.0, size.y * 0.5)
	if opening.is_finite():
		var point := to_local * Vector3(opening.x, 0.0, opening.y)
		if world.has_meta(&"cell_offset") or Rect2(Vector2.ZERO, Vector2(size)).has_point(Vector2(point.x, point.z)):
			source.position = point
	world.add_child(source)
	_preview_sources.append(source)
	_grid_worlds.append(world)
	world.set_streaming_source(NodePath(source.name))
	world.set_meta(&"creation_kit_preview", true)
	world.set_load_distance(world.get_cell_size())
	world.set_show_cell_grid(_cell_borders)
	world.set_show_cell_coordinates(false)
	world.set_show_runtime_debug(false)


func _remove_gameplay(parent: Node) -> void:
	for child: Node in parent.get_children():
		if child == _sky:
			continue
		if (child is CanvasLayer or child is Control or child is Camera3D or child is CharacterBody3D
				or child is DynamicSky or child is WorldEnvironment
				or child is Light3D or child is AudioStreamPlayer or child is AudioStreamPlayer3D):
			parent.remove_child(child)
			child.free()
		else:
			_remove_gameplay(child)


func _create_view() -> void:
	if _sky == null:
		_create_fallback_light()
	_camera = Camera3D.new()
	_camera.fov = 58.0
	root.add_child(_camera)
	_camera.make_current()
	_navigation = PREVIEW_CAMERA.new()
	root.add_child(_navigation)
	_navigation.attach(_camera, root)
	var canvas := CanvasLayer.new()
	canvas.layer = 20
	root.add_child(canvas)
	_overlay = SceneOverlay.new()
	_overlay.render = _draw_overlay
	canvas.add_child(_overlay)


func _create_fallback_light() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("#292829")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("#edeaf4")
	environment.ambient_light_energy = 0.55
	var lighting := WorldEnvironment.new()
	lighting.environment = environment
	root.add_child(lighting)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-39.0, -22.0, 0.0)
	sun.light_color = Color("#fff0dc")
	sun.light_energy = 0.95
	root.add_child(sun)


func _reset_camera() -> void:
	if is_instance_valid(_cell_world):
		_frame_scene_cell()
	else:
		_place_scene_camera(_scene_start, SCENE_DISTANCE, _initial_camera_direction())


func _initial_camera_direction() -> Vector3:
	var horizontal := cos(SCENE_ELEVATION)
	return Vector3(sin(_scene_start_azimuth) * horizontal, sin(SCENE_ELEVATION), cos(_scene_start_azimuth) * horizontal)


func _place_scene_camera(target: Vector3, distance: float, backward: Vector3) -> void:
	_navigation.cancel_input()
	_camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	_camera.far = maxf(_bounds.size.length() * 2.0, 1024.0)
	var eye := target + backward * distance
	eye.y = maxf(eye.y, _ground_height(eye, eye.y - 0.6) + 0.6)
	var up := Vector3.FORWARD if absf(eye.direction_to(target).dot(Vector3.UP)) > 0.999 else Vector3.UP
	_camera.look_at_from_position(eye, target, up)
	_navigation.adopt_view(target, distance)
	_update_streaming_focus(true)


func _update_streaming_focus(force := false) -> void:
	var focus := _navigation.streaming_focus()
	if not force:
		# Filter axes separately so travel along a seam cannot toggle rows.
		if absf(focus.x - _streaming_focus.x) <= 1.0:
			focus.x = _streaming_focus.x
		if absf(focus.z - _streaming_focus.z) <= 1.0:
			focus.z = _streaming_focus.z
		if focus.x == _streaming_focus.x and focus.z == _streaming_focus.z:
			return
	_streaming_focus = focus
	# All partitions share one half-open world rectangle. Clamping to each
	# partition would load a near-detail cell even in every distant corner.
	var bounded := focus
	if _bounds.has_surface():
		# Keep the exclusive end representable even at the 1,000 km limit.
		bounded.x = clampf(focus.x, _bounds.position.x, _bounds.end.x - 0.125)
		bounded.z = clampf(focus.z, _bounds.position.z, _bounds.end.z - 0.125)
	for source in _preview_sources:
		var world := source.get_parent() as StreamingWorld
		if world.has_meta(&"cell_offset"):
			source.position = world.to_local(bounded)
		else:
			var offset := world.get_origin_offset()
			var observer := world.to_local(focus) + offset
			var size := world.get_world_size()
			observer.x = clampf(observer.x, 0.0, size.x - 0.01)
			observer.z = clampf(observer.z, 0.0, size.y - 0.01)
			source.position = observer - offset


func _ground_height(point: Vector3, fallback: float) -> float:
	for terrain in _terrains:
		var offset := Vector3.ZERO
		if terrain.get_parent() is StreamingWorld:
			var world := terrain.get_parent() as StreamingWorld
			offset = world.global_basis * world.get_origin_offset()
		var local := terrain.to_local(point + offset)
		var size := Vector2(terrain.get_cell_count()) * terrain.get_cell_size()
		if not Rect2(Vector2.ZERO, size).has_point(Vector2(local.x, local.z)):
			continue
		var sample := terrain.sample_foliage_ground(Vector2(local.x, local.z))
		if not sample.is_empty():
			return (terrain.to_global(sample.position) - offset).y
	return fallback


func _tick_brush_overlay() -> void:
	if _region_edit:
		_region_edit.tick()
	if _region_draft:
		_region_draft.tick()
	var navigating := _navigation.is_navigating()
	if _region_draft and _props:
		var origin := _cell_world.get_origin_offset() if is_instance_valid(_cell_world) else Vector3.ZERO
		if _rule_guides.tick(_region_draft,_camera,_props,Vector2(origin.x,origin.z),root.get_mouse_position(),navigating):
			_overlay.queue_redraw()
	_authoring.tick_overlay(navigating)
	if _cell_borders and RenderingServer.is_render_loop_enabled():
		var cursor := root.get_mouse_position() if Input.mouse_mode == Input.MOUSE_MODE_VISIBLE else root.get_visible_rect().get_center()
		_cell_labels.update_view(_navigation.pivot(), cursor, _authoring.is_dragging())
	if not _authoring.is_enabled() and navigating != _props_navigating:
		_props_navigating = navigating
		_overlay.queue_redraw()


func _poll() -> void:
	if _fast_poll_until and Time.get_ticks_msec() >= _fast_poll_until:
		_fast_poll_until = 0
		_request_timer.start(0.08)
	# A Windows reader can briefly block replacement. Retry the result,
	# never the command that produced it (especially a completed bake).
	for name: String in _pending_writes.keys():
		_write(name, _pending_writes[name])
	# Save All consumes the final stroke, including a region or prop gesture
	# that still owned the pointer when the shortcut was pressed.
	if _save_requested and not _props.is_dragging() and not _authoring.is_dragging() and not _region_edit.is_dragging():
		_flush_terrain_status()
		if not (_pending_writes.has("region_stroke.json") or _pending_writes.has("props.json") or _pending_writes.has("sculpt.json")):
			_save_requested = false
			_save_shortcut += 1
			_write("save_shortcut.json", {"sequence": _save_shortcut})
	_navigation.keep_above_ground()
	_update_streaming_focus()
	if _props and not _props.is_dragging() and not _authoring.is_dragging() and not _region_edit.is_dragging():
		var changes := _asset_changes.poll()
		if not changes.is_empty():
			_props.refresh_assets(changes)
	if _weather and RenderingServer.is_render_loop_enabled():
		var info := _weather.status(_camera)
		if not info.is_empty():
			_write("world_weather.json", info)
	if _props and _props.poll_asset_drag(_directory, not _authoring.is_enabled() and not _region_edit.painting()):
		_fast_poll_until = Time.get_ticks_msec() + 250
		_request_timer.start(0.016)
	var source := _directory.path_join("request.json")
	if not FileAccess.file_exists(source):
		return
	# Claim each command before reading. Reopening the previous request on
	# every tick can block Qt's next atomic replacement on Windows.
	var incoming := _directory.path_join("reading.json")
	if DirAccess.rename_absolute(source, incoming) != OK:
		return
	var payload := FileAccess.get_file_as_bytes(incoming)
	DirAccess.remove_absolute(incoming)
	var request: Variant = JSON.parse_string(payload.get_string_from_utf8())
	if not request is Dictionary:
		return
	var id := int(request.get("id", -1))
	if id <= _last_request:
		return
	_last_request = id
	var action := str(request.get("action", ""))
	var result := {"ok": true}
	match action:
		"reset_camera":
			if _props:
				_props.cancel_transform()
			_reset_camera()
		"release_input":
			_release_input()
		"visibility":
			var visible := bool(request.get("visible", true))
			if not visible:
				_release_input()
			RenderingServer.set_render_loop_enabled(visible)
			Engine.max_fps = 120 if visible else 12
		"cell_borders":
			_cell_borders = bool(request.get("enabled", false))
			_cell_labels.visible = _cell_borders
			_cell_labels.invalidate()
			for world in _grid_worlds:
				world.set_show_cell_grid(_cell_borders)
		"brush_overlay":
			var mode := str(request.get("mode", ""))
			if _authoring == null or mode not in ["compact", "full", "minimal", "off"]:
				result = _failure("Choose a brush overlay in the 3D Render Window.")
			else:
				_authoring.set_overlay_mode(mode)
		"environment":
			result = _environment(request)
		"focus_cell":
			if _props:
				_props.cancel_transform()
			result = _focus_cell(request)
			if result.get("ok", false):
				_publish_landscape(_authoring.landscape_state())
		"props":
			if _props == null:
				result = _failure("Open an authored cell in 3D Render Window.")
			elif _authoring.is_dragging():
				result = _failure("Finish the current stroke before changing objects.")
			elif (request.get("command") == "drop" or (request.get("command") == "brush" and not str(request.get("mode", "")).is_empty())) and (_authoring.is_enabled() or _region_edit.painting()):
				result = _failure("Turn off Landscape Editing and region painting before placing a model.")
			else:
				var record: bool = not _props.is_dragging() and request.get("command") not in ["gizmo", "save", "place", "move", "abort"]
				var before := _props.snapshot() if record else {}
				result = _props.command(request)
				if record and result.get("ok", false):
					_record_prop_edit(before)
				result["prop_sequence"] = _prop_revision
		"region_compare":
			if request.get("level") == _level_path:
				_region_draft.compare(request.get("enabled",false))
				result = {"ok":true}
			else:
				result = _failure("Wrong comparison world.")
		"region_draft":
			_region_draft_id = id
			result = _preview_draft(request, id)
			if not result.get("ok", false):
				# Synchronous validation never changes the displayed draft.
				result.restored = false
				_region_draft_id = -1
			_fast_poll_until = Time.get_ticks_msec() + 500
			_request_timer.start(0.016)
		"region_material_saved":
			if request.get("level") != _level_path:
				result = _failure("The active world changed before the texture update.")
			else:
				for path: String in request.get("paths", []):
					_region_draft.material_saved(path)
		"region_generated":
			result = _preview_generated(request)
		"region_overlay":
			result = _region_edit.configure(request)
			if result.get("paint", false):
				_props.cancel_placement()
				_props.cancel_transform()
				_authoring.cancel_stroke()
			_fast_poll_until = Time.get_ticks_msec() + 500
			_request_timer.start(0.016)
		"auto_material":
			# Poll at display cadence only while the user is adjusting a rule.
			if request.get("mode") == "draft":
				_fast_poll_until = Time.get_ticks_msec() + 500
				_request_timer.start(0.016)
			result = _authoring.preview_auto_material(request, _terrains)
		"terrain_material", "terrain_restore", "sculpt":
			if not is_instance_valid(_cell_world):
				result = _failure("Open an authored cell in 3D Render Window.")
			elif action == "terrain_material":
				result = _authoring.preview_material(request)
				if result.get("ok", false) and request.get("saved", false):
					_publish_landscape(_authoring.landscape_state())
			elif action == "terrain_restore":
				result = _authoring.restore_material()
			else:
				var command := str(request.get("command", ""))
				if command in ["undo", "redo"]:
					_props.cancel_transform()
					_authoring.cancel_stroke()
					result = _history.apply(command)
					_publish_terrain_status(result)
				else:
					if command == "brush" and request.get("enabled", true):
						_props.cancel_placement()
					result = _authoring.sculpt(request)
					if command == "save" and result.get("ok", false) and not result.get("dirty", true):
						_region_draft.terrain_saved()
					if command in ["palette", "layers"] and not result.get("ok", false):
						_publish_landscape(_authoring.landscape_state())
					if command == "discard" and result.ok:
						_history.clear()
						_publish_terrain_status(_history.status())
					result = _history.decorate(result)
				if result.has("dirty"):
					result["sculpt_sequence"] = _terrain_revision
		"close":
			quit()
		_:
			result = _failure("Unknown 3D preview action.")
	result.id = id
	_overlay.queue_redraw()
	_write("response.json", result)


func _preview_draft(request: Dictionary, id: int) -> Dictionary:
	# A slider update replaces only changed rows. A new list never mutates
	# records being read by a worker from the previous request.
	if request.get("level") != _level_path:
		return _failure("Open this world in the 3D Render Window.")
	if request.has("region_changes"):
		if not request.get("region_changes") is Array or _region_snapshot_id < 0 \
				or request.get("base_id") != _region_snapshot_id:
			return _failure("Outdated landscape preview. Adjust the rule to refresh it.")
		var rows := _region_snapshot.duplicate()
		for change: Variant in request.region_changes:
			if not change is Dictionary or not change.get("row") is Dictionary:
				return _failure("Invalid landscape preview change.")
			var index := int(change.get("index", -1))
			if index < 0 or index >= rows.size() or not rows[index] is Dictionary \
					or rows[index].get("id") != change.row.get("id"):
				return _failure("Landscape preview selection changed.")
			rows[index] = change.row
		request.unified_regions = rows
	var result := _region_draft.configure(request, _camera.global_position)
	if result.get("ok", false):
		_region_snapshot = request.unified_regions if request.active else []
		_region_snapshot_id = id if request.active else -1
	return result


func _preview_generated(request: Dictionary) -> Dictionary:
	var paths: Variant = request.get("generated_paths")
	if request.get("level") != _level_path or not paths is Dictionary:
		return _failure("Generate regions in the world open in the 3D Render Window.")
	var partitions := {}
	for terrain in _terrains:
		if terrain.get_parent() is StreamingWorld and not terrain.storage_path.is_empty():
			partitions[terrain.storage_path] = terrain
	var folder := "res://world/%s/generated" % _level_path.get_file().get_basename()
	var loaded := {}
	# Check all paths and resources before replacing any resident terrain.
	for key: Variant in paths:
		var path: Variant = paths[key]
		if not key is String or not partitions.has(key) or not path is String or path.get_base_dir() != folder \
				or path.get_extension() != "res" or not MaterialStore._project_path(path) or not FileAccess.file_exists(path):
			return _failure("A generated landscape resource is missing or belongs to a different world.")
		# Identical partitions can share a content-addressed file.
		if not loaded.has(path):
			var data := ResourceLoader.load(path, "Resource", ResourceLoader.CACHE_MODE_IGNORE)
			if not _valid_generated(data):
				return _failure("Invalid generated landscape resource " + path.get_file())
			loaded[path] = _region_draft.with_material_updates(data) if _region_draft else data
	var paths_by_partition: Variant = request.get("generated_object_paths", {})
	if not paths_by_partition is Dictionary:
		return _failure("Invalid generated object paths.")
	var objects := {}
	for key: Variant in paths_by_partition:
		var path: Variant = paths_by_partition[key]
		if not key is String or not partitions.has(key) or not path is String or not Unified.valid_object_path(_level_path, path):
			return _failure("A generated object resource is missing or belongs to a different world.")
		var data := ResourceLoader.load(path, "Resource", ResourceLoader.CACHE_MODE_IGNORE)
		if not Unified.valid_object_resource(data):
			return _failure("Invalid generated objects in " + path.get_file())
		objects[key] = data
	for key: String in partitions:
		var terrain: Terrain = partitions[key]
		# Missing partitions must forget their previous generation, even on a future stream-in.
		if not terrain.call("preview_generated_paint", loaded.get(paths.get(key, ""))):
			return _failure("Could not display generated paint on " + key)
	if _region_draft:
		_region_draft_id = -1
		_region_snapshot_id = -1
		_region_snapshot = []
		_region_draft.published(paths, loaded, objects)
	_authoring.refresh_generated_targets()
	return {"ok": true}


static func _valid_generated(data: Resource) -> bool:
	if not data or data.get_class() != "Resource" or data.get_script() != null:
		return false
	var uv: Variant = data.get_meta(&"uv", false)
	var weights: Variant = data.get_meta(&"weights", [])
	var materials: Variant = data.get_meta(&"materials", [])
	if not uv is Vector4 or not uv.is_finite() or not weights is Array or not materials is Array \
			or weights.is_empty() or weights.size() != materials.size():
		return false
	for i in weights.size():
		if not weights[i] is Image:
			return false
		var mask: Image = weights[i]
		if mask.is_empty() or mask.get_format() != Image.FORMAT_R8 or not materials[i] is BaseMaterial3D \
				or mask.get_size() != weights[0].get_size() or mask.has_mipmaps() != weights[0].has_mipmaps():
			return false
	return true


func _environment(request: Dictionary) -> Dictionary:
	if not _weather:
		return _failure("The level has no Dynamic Sky rig.")
	return _weather.apply(request)


func _requested_cell_point(request: Dictionary) -> Vector2:
	var x: Variant = request.get("world_x")
	var z: Variant = request.get("world_z")
	if not (x is int or x is float) or not (z is int or z is float):
		return Vector2.INF
	if not is_finite(float(x)) or not is_finite(float(z)) or maxf(absf(float(x)), absf(float(z))) > SAVE_LIMIT:
		return Vector2.INF
	return Vector2(float(x), float(z))


func _focus_cell(request: Dictionary) -> Dictionary:
	var frame: Variant = request.get("frame", [])
	if not frame is Array or (not frame.is_empty() and frame.size() != 4):
		return _failure("Invalid selection bounds.")
	for value in frame:
		if not (value is float or value is int) or not is_finite(value) or absf(value) > SAVE_LIMIT * 2.0:
			return _failure("Invalid selection bounds.")
	if not frame.is_empty() and (frame[2] <= 0 or frame[3] <= 0):
		return _failure("Invalid selection size.")
	return _focus_scene_cell(_requested_cell_point(request), frame)


func _focus_scene_cell(point: Vector2, frame: Array = []) -> Dictionary:
	if not point.is_finite():
		return _failure("Choose an authored cell from Cell View.")
	for world in _grid_worlds:
		var local := world.to_local(Vector3(point.x, world.global_position.y, point.y))
		var size := Vector2(world.get_world_size())
		var position := Vector2(local.x, local.z)
		if not Rect2(Vector2.ZERO, size).has_point(position):
			continue
		var step := world.get_cell_size()
		var cell := Vector2i((position / step).floor())
		if not world.has_authored_cell(cell):
			continue
		var minimum := Vector2(cell) * step
		var selection := _authoring.select(world, cell)
		if not selection.ok:
			return selection
		if world != _cell_world and world.has_meta(&"cell_offset"):
			# Load and revision-check once while opening the view. H then only
			# activates the brush. Keep read-only navigation for uneditable levels.
			var selected_terrain := TerrainCatalog._terrain(world)
			if not _authoring.prepare_session().ok and selected_terrain.hydrate_terrain_source() != OK:
				return _failure("Could not read the selected region's terrain.")
		if selection.get("reset_history", false):
			_history.clear()
			_stroke_cursor = 0
			_publish_terrain_status(_history.status())
		_cell_world = world
		_cell_coordinate = cell + Vector2i(world.get_meta(&"cell_offset", Vector2i.ZERO))
		_cell_size = (size - minimum).min(Vector2.ONE * step)
		_cell_local_centre = minimum + _cell_size * 0.5
		_cell_origin_offset = world.get_origin_offset()
		var origin := world.to_global(-_cell_origin_offset)
		var limits := Rect2(Vector2(origin.x, origin.z), size)
		if world.has_meta(&"cell_offset"):
			limits = Rect2(Vector2(_bounds.position.x, _bounds.position.z), Vector2(_bounds.size.x, _bounds.size.z))
		_navigation.set_landscape(limits, _ground_height)
		_frame_scene_cell(frame)
		return _cell_status()
	return _failure("This level has no authored terrain cell at the requested coordinates.")


func _frame_scene_cell(frame: Array = []) -> void:
	if not frame.is_empty():
		# The midpoint can lie in a gap. Keep the edit session on the chosen cell.
		var center := Vector3(frame[0], _cell_world.global_position.y, frame[1]) - _cell_world.global_basis * _cell_world.get_origin_offset()
		center.y = _ground_height(center, center.y) + 1.0
		_focus_prop(center, Vector2(frame[2], frame[3]).length() * 0.5)
		return
	var local := Vector3(_cell_local_centre.x, 0.0, _cell_local_centre.y) - _cell_world.get_origin_offset()
	var target := _cell_world.to_global(local)
	target.y = _ground_height(target, target.y) + 1.0
	var distance := maxf(maxf(_cell_size.x, _cell_size.y) * 1.35, 7.0)
	_place_scene_camera(target, distance, _initial_camera_direction())


func _focus_prop(center: Vector3, extent: float) -> void:
	var aspect := float(root.size.x) / maxf(root.size.y, 1)
	var half_fov := atan(tan(deg_to_rad(_camera.fov) * 0.5) * minf(aspect, 1.0))
	_place_scene_camera(center, maxf(2.0, extent * 1.12 / sin(half_fov)), _initial_camera_direction())


func _cell_status() -> Dictionary:
	var point := _cell_world.to_global(Vector3(_cell_local_centre.x, 0.0, _cell_local_centre.y))
	var pivot := _navigation.pivot()
	return {"ok": true, "cell": [_cell_coordinate.x, _cell_coordinate.y], "world_centre": [point.x, point.z],
		"camera_pivot": [pivot.x, pivot.y, pivot.z]}


func _rebase_preview_camera(offset: Vector3, world: StreamingWorld) -> void:
	if world == _cell_world:
		_navigation.shift_origin(world.global_basis * (_cell_origin_offset - offset))
		_cell_origin_offset = offset


func _request_regions(command := "open") -> void:
	_open_regions += 1
	_write("region_open.json", {"sequence": _open_regions, "command": command})


func _play_point(hit: Dictionary) -> Dictionary:
	var point: Vector3 = hit.position
	if not point.is_finite():
		return {"error": "No terrain or mesh at this point."}
	for world in _grid_worlds:
		var local := world.to_local(point) + world.get_origin_offset()
		if not Rect2(Vector2.ZERO, Vector2(world.get_world_size())).has_point(Vector2(local.x, local.z)):
			continue
		var cell := Vector2i((Vector2(local.x, local.z) / world.get_cell_size()).floor())
		var back := _camera.global_basis.z
		hit.absolute = world.to_global(local)
		return {
			"kit": true, "scene": _level_path, "world": str(_props._level.get_path_to(world)),
			"x": cell.x, "z": cell.y, "position": [local.x, local.y, local.z],
			"surface": hit.surface, "yaw": atan2(back.x, back.z),
		}
	return {"error": "The point is outside the saved world."}


func _play_menu(screen: Vector2) -> void:
	var hit := _props.play_contact(_camera.project_ray_origin(screen), _camera.project_ray_normal(screen))
	var here := _play_point(hit)
	var below := _props.play_contact(_camera.global_position, Vector3.DOWN)
	_play_sequence += 1
	_write("play.json", {
		"sequence": _play_sequence, "scene": _level_path, "here": here,
		"camera": _play_point(below), "coordinates": str(hit.get("absolute", "")),
	})


func _context_input(event: InputEvent) -> bool:
	# Leave modified clicks and tool-owned presses to their original handlers.
	if _right_press:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and not event.pressed:
			var start := _right_press.position
			_right_press = null
			if Time.get_ticks_msec() - _right_start <= 350 and start.distance_to(event.position) <= 4.0:
				_play_menu(start)
			return true
		if event is InputEventMouseMotion and event.position.distance_to(_right_press.position) <= 4.0:
			return true
		_navigation.handle_input(_right_press)
		_right_press = null
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and event.pressed \
			and not event.get_modifiers_mask() and event.button_mask == MOUSE_BUTTON_MASK_RIGHT \
			and not _navigation.is_navigating() and not _authoring.is_dragging() and not _props.is_placing():
		_right_press = event
		_right_start = Time.get_ticks_msec()
		return true
	return false


func _preview_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.alt_pressed and not event.shift_pressed \
			and not event.meta_pressed and event.keycode in [KEY_F5, KEY_F6, KEY_F8] \
			and (not event.ctrl_pressed or event.keycode == KEY_F5):
		if not event.echo:
			_play_sequence += 1
			var key: int = 105 if event.ctrl_pressed else 5 + event.keycode - KEY_F5
			_write("play.json", {"sequence": _play_sequence, "shortcut": key})
		root.set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and event.ctrl_pressed and event.keycode == KEY_S \
			and not event.echo and not event.alt_pressed and not event.shift_pressed and not event.meta_pressed:
		_save_requested = true
		root.set_input_as_handled()
		return
	if _region_edit and not _props.is_dragging() and not _authoring.is_dragging():
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.shift_pressed \
				and not _region_edit.painting() and not _authoring.is_enabled() and not _navigation.is_navigating() \
				and _region_draft_id >= 0 and not _region_draft.comparing and _region_draft._inspect.get("view","") in ["selected","combined"] \
				and not _rule_guides._corners.is_empty():
			var corner := _rule_guides.pick_corner(event.position)
			if event.pressed and corner.is_finite():
				_corner_sequence += 1
				_write("region_corner.json",{"id":_region_draft_id,"sequence":_corner_sequence,"x":corner.x,"z":corner.y})
			root.set_input_as_handled()
			return
		if _region_edit.handle_input(event, _navigation.is_navigating()):
			if event is InputEventKey and event.keycode == KEY_ESCAPE and event.pressed:
				_navigation.cancel_input()
			root.set_input_as_handled()
			return
		if event is InputEventKey and event.keycode == KEY_R and not event.ctrl_pressed and not event.meta_pressed \
				and not event.shift_pressed and not event.alt_pressed:
			if event.pressed and not event.echo:
				_request_regions("toggle")
			root.set_input_as_handled()
			return
	if _region_edit and _region_edit.painting():
		if not (event is InputEventKey and event.keycode in [KEY_B, KEY_ESCAPE]):
			if _navigation.handle_input(event):
				root.set_input_as_handled()
			return
	# A drag owns the pointer through release. Only the final transform
	# enters history. Camera movement starts after cancelling the preview.
	if _props != null and _props.is_dragging():
		if event is InputEventKey and event.pressed and event.ctrl_pressed and event.keycode == KEY_Z:
			_props.cancel_transform()
		elif not _props.handle_input(event):
			_navigation.handle_input(event)
		root.set_input_as_handled()
		return
	if event is InputEventKey and event.pressed and not event.alt_pressed and not event.shift_pressed:
		if event.ctrl_pressed and event.keycode in [KEY_Z, KEY_Y]:
			if not event.echo:
				_history_sequence += 1
				_history_commands.append("undo" if event.keycode == KEY_Z else "redo")
				if _history_commands.size() > 16:
					_history_commands.pop_front()
				_write("history_shortcut.json", {"sequence": _history_sequence, "commands": _history_commands})
			return
		if not event.ctrl_pressed and not event.meta_pressed and event.keycode in [KEY_H, KEY_B]:
			if not event.echo:
				if event.keycode == KEY_B:
					_border_toggle += 1
				else:
					_landscape_toggle += 1
				_write("landscape_toggle.json", {"sequence": _landscape_toggle, "borders": _border_toggle})
			return
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		_release_input()
		if _props != null:
			_props.cancel_placement()
		_focus_revision += 1
		_write("focus.json", {"revision": _focus_revision})
		return
	if _authoring == null:
		return
	if not _authoring.is_enabled():
		# Motion, picking and switching modes should not copy a world full of props.
		var record: bool = (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and _props.is_placing()) \
				or (event is InputEventKey and event.pressed and not event.echo and \
				(event.keycode in [KEY_DELETE, KEY_1, KEY_F] or event.physical_keycode in [KEY_DELETE, KEY_1, KEY_F] \
				or (event.ctrl_pressed and event.keycode == KEY_D)))
		var before := _props.snapshot() if record else {}
		if _props.handle_input(event):
			if _props.is_dragging():
				_navigation.cancel_input()
			elif record:
				_record_prop_edit(before)
			root.set_input_as_handled()
			return
	if _authoring.handle_input(event) or _context_input(event) or _navigation.handle_input(event):
		root.set_input_as_handled()


func _publish_prop_status(state: Dictionary) -> void:
	_prop_revision += 1
	_write("props.json", {"sequence": _prop_revision, "state": state})
	_overlay.queue_redraw()


func _on_prop_transform(id: String, before: Transform3D, after: Transform3D) -> void:
	_history.record_transform(id, before, after)
	_publish_terrain_status(_history.status())


func _on_group_transform(before: Dictionary, after: Dictionary) -> void:
	_history.record_group(before, after)
	_publish_terrain_status(_history.status())


func _record_prop_edit(before: Dictionary) -> void:
	if _history.record_props(before):
		_publish_terrain_status(_history.status())


func _publish_landscape(state: Dictionary) -> void:
	_landscape_revision += 1
	_write("landscape.json", {"sequence": _landscape_revision, "state": state})


func _on_terrain_command(state: Dictionary) -> void:
	var cursor := int(state.get("history_cursor", _stroke_cursor))
	if cursor > _stroke_cursor and not _history.is_applying():
		_history.record_stroke()
	_stroke_cursor = cursor
	if not _history.is_applying():
		var can_batch: bool = state.get("ok", false) and state.get("dirty", false) and not state.get("active", false)
		_publish_terrain_status(_history.decorate(state), can_batch)


func _publish_terrain_status(state: Dictionary, can_batch := false) -> void:
	# Record every command above. Only the latest status snapshot is consumed by Qt.
	# Send the first change immediately, then merge repeated clicks in this frame.
	_terrain_revision += 1
	var frame := Engine.get_process_frames()
	var snapshot := {"sequence": _terrain_revision, "state": state}
	if can_batch and frame == _last_status_frame:
		if _queued_status.is_empty():
			_flush_terrain_status.call_deferred()
		_queued_status = snapshot
		return
	_queued_status = {}
	_last_status_frame = frame if can_batch else -1
	_write("sculpt.json", snapshot)


func _flush_terrain_status() -> void:
	if not _queued_status.is_empty():
		_write("sculpt.json", _queued_status)
		_queued_status = {}


func _release_input() -> void:
	_right_press = null
	if _region_edit:
		_region_edit.cancel()
	if _props != null:
		_props.cancel_transform()
	if _authoring != null:
		_authoring.cancel_stroke()
	if is_instance_valid(_navigation):
		_navigation.cancel_input()


func _guide_ring(canvas: Node2D, at: Vector2, radius: float, color: Color) -> void:
	var path := PackedVector2Array()
	for i in 33:
		var point := at + Vector2.from_angle(i * TAU / 32.0) * radius
		var world := Vector3(point.x,0,point.y)
		world.y = _ground_height(world,0.0)
		if _camera.is_position_behind(world):
			return
		path.append(_camera.unproject_position(world))
	canvas.draw_polyline(path,color,1.6,true)


func _guides(canvas: Node2D) -> void:
	if not _region_draft or _region_draft.comparing or _region_draft._inspect.is_empty():
		return
	var pin: Array = _region_draft._inspect.get("pin",[])
	var target := Vector2(pin[0],pin[1]) if not pin.is_empty() else Vector2(_navigation.pivot().x,_navigation.pivot().z)
	var offset := _cell_world.get_origin_offset() if is_instance_valid(_cell_world) else Vector3.ZERO
	var shift := Vector2(offset.x,offset.z)
	if not pin.is_empty():
		_guide_ring(canvas,target-shift,0.35,Color.WHITE)
	if _region_draft._inspect.view == "result":
		return
	if not _authoring.is_enabled() and not _region_edit.painting():
		_rule_guides.draw(canvas,_camera,_ground_height,shift,Vector2(_navigation.pivot().x,_navigation.pivot().z),_region_draft._inspect)
		if not _rule_guides._parts.is_empty():
			return
	var chosen := {}
	var center := Vector2.ZERO
	var best := INF
	for data: Dictionary in _region_draft._diagnostics.values():
		for m: Array in data.get("points",[]):
			var point := Vector2(m[5],m[6]) if data.child else Vector2(m[0],m[1])
			var distance := point.distance_squared_to(target)
			if distance < best:
				best = distance
				chosen = data
				center = point
	if chosen.is_empty():
		return
	if chosen.child:
		_guide_ring(canvas,center-shift,chosen.reach,Color.CYAN)
	var drawn := 0
	for m: Array in chosen.points:
		var point := Vector2(m[0],m[1])
		if chosen.child and Vector2(m[5],m[6]) != center:
			continue
		if not chosen.child and point != center:
			continue
		_guide_ring(canvas,point-shift,m[2],Color.CYAN if m[3] == "Accepted" else Color.ORANGE)
		drawn += 1
		if drawn >= 32:
			break


func _draw_overlay(canvas: Node2D) -> void:
	_guides(canvas)
	if _region_edit and _region_edit.painting():
		_region_edit.draw(canvas, _ground_height)
		return
	if _authoring != null:
		if not _authoring.is_enabled():
			_props.draw(canvas, _props_navigating)
		_authoring.draw_brush(canvas)


func _finalize() -> void:
	if _region_draft:
		_region_draft.shutdown()
	if _region_edit:
		_region_edit.shutdown()


func _startup_failure(reason: String) -> void:
	_write("ready.json", _failure(reason))
	quit(1)


func _failure(reason: String) -> Dictionary:
	return {"ok": false, "error": reason}


func _write(name: String, data: Dictionary) -> void:
	var path := _directory.path_join(name)
	var temporary := path + ".tmp"
	var file := FileAccess.open(temporary, FileAccess.WRITE)
	if file == null:
		_retry_write(name, data)
		return
	file.store_string(JSON.stringify(data, "", true, name in ["region_stroke.json","region_corner.json","play.json"]))
	var error := file.get_error()
	file.close()
	if error != OK or DirAccess.rename_absolute(temporary, path) != OK:
		_retry_write(name, data)
		return
	_pending_writes.erase(name)


func _retry_write(name: String, data: Dictionary) -> void:
	if not _pending_writes.has(name):
		printerr("Retrying 3D preview response: ", _directory.path_join(name))
	_pending_writes[name] = data
