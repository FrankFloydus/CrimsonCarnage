extends SceneTree

const PREVIEW_CAMERA := preload("preview_camera_navigation.gd")
const MAX_POINTS := 512
const MIN_EDGE_SQUARED := 0.0001
const MIN_HANDLE_PIXELS := 12.0
const TRACE_STEP_PIXELS := 14.0
const SAVE_LIMIT := 1000000.0
const SCENE_DISTANCE := 34.0
const SCENE_ELEVATION := 0.39
const DRAG_BUTTONS := MOUSE_BUTTON_MASK_LEFT | MOUSE_BUTTON_MASK_MIDDLE | MOUSE_BUTTON_MASK_RIGHT

class RegionOverlay extends Node2D:
	var render: Callable

	func _draw() -> void:
		render.call(self)

var _directory: String
var _last_request := -1
var _camera: Camera3D
var _navigation: PREVIEW_CAMERA
var _overlay: RegionOverlay
var _sky: DynamicSky
var _level_weather: DynamicSkyWeather
var _active_weather: DynamicSkyWeather
var _level_hour := 12.0
var _weather_override := ""
var _bounds: AABB
var _terrains: Array[Terrain] = []
var _preview_sources: Array[Node3D] = []
var _grid_worlds: Array[StreamingWorld] = []
var _map_view := false
var _focus: Vector2
var _zoom := 1.0
var _scene_start: Vector3
var _scene_start_azimuth := 0.0
var _cell_world: StreamingWorld
var _cell_coordinate: Vector2i
var _cell_local_centre: Vector2
var _cell_size: Vector2
var _cell_origin_offset: Vector3
var _regions: Array[Dictionary] = []
var _selected := ""
var _draft_region := ""
var _points := PackedVector2Array()
var _closed := false
var _finished := false
var _draft_revision := 0
var _selection_revision := 0
var _focus_revision := 0
var _pointer := Vector2(-1, -1)
var _trace := false
var _move_point := -1
var _draft_dirty := false
var _ignore_drag := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() < 2 or args.size() > 3 or not args[0].is_absolute_path() or not DirAccess.dir_exists_absolute(args[0]):
		printerr("Usage: region_preview.gd -- <session directory> <res://level.tscn> [scene|map]")
		quit(2)
		return
	_directory = args[0]
	var mode := args[2] if args.size() == 3 else "scene"
	if mode != "scene" and mode != "map":
		_startup_failure("Choose Scene or Region Map.")
		return
	_map_view = mode == "map"
	var path := args[1]
	if not path.begins_with("res://scenes/levels/") or path.simplify_path() != path or path.get_extension() != "tscn":
		_startup_failure("Choose a project level scene.")
		return
	var packed := ResourceLoader.load(path, "PackedScene") as PackedScene
	if packed == null:
		_startup_failure("The saved level could not be opened.")
		return
	var level := packed.instantiate() as Node3D
	if level == null:
		_startup_failure("The map requires a 3D level.")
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
	if not _map_view and FileAccess.file_exists(initial_path):
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(initial_path))
		if data is Dictionary:
			initial = data
	var opening_cell: Variant = initial.get("cell", {})
	if not opening_cell is Dictionary or (not opening_cell.is_empty() and not _requested_cell_point(opening_cell).is_finite()):
		level.free()
		_startup_failure("Choose an authored cell from Cell View.")
		return
	var opening_point := _requested_cell_point(opening_cell)

	Engine.max_fps = 40
	root.title = "Dread Creation Kit — Region Map" if _map_view else "Dread Creation Kit — Render Window"
	root.set_flag(Window.FLAG_NO_FOCUS, _map_view)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.window_input.connect(_preview_input)
	root.size_changed.connect(_place_camera)
	root.focus_exited.connect(_release_input)
	if _map_view:
		root.mouse_exited.connect(_release_input)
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
	if not _map_view:
		_sky = level.find_child("DynamicSky", true, false) as DynamicSky
		if _sky == null:
			var skies := level.find_children("*", "DynamicSky", true, false)
			if not skies.is_empty():
				_sky = skies[0] as DynamicSky
	if _sky != null:
		_prepare_sky()
	_remove_gameplay(level)
	for world: StreamingWorld in level.find_children("*", "StreamingWorld", true, false):
		_prepare_streaming(world, has_spawn, opening_point)
	if level is StreamingWorld:
		_prepare_streaming(level, has_spawn, opening_point)
	_create_view()
	root.add_child(level)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	for terrain: Terrain in terrains:
		_terrains.append(terrain)
		var size := Vector2(terrain.get_cell_count()) * terrain.get_cell_size()
		var local := AABB(Vector3(0, -128, 0), Vector3(size.x, 256, size.y))
		var authored := terrain.get_region_bounds(Rect2i(Vector2i.ZERO, terrain.get_cell_count()))
		if authored.has_surface():
			local = authored
		var area := terrain.global_transform * local
		_bounds = _bounds.merge(area) if _bounds.has_surface() else area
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
	if not _map_view:
		for world in _grid_worlds:
			world.origin_shifted.connect(_rebase_preview_camera.bind(world))
		if _sky != null and not initial.is_empty():
			_environment(initial)
	var timer := Timer.new()
	timer.wait_time = 0.08
	timer.timeout.connect(_poll)
	root.add_child(timer)
	timer.start()
	var ready := {
		"ok": true, "level": path,
		"renderer": RenderingServer.get_current_rendering_driver_name(),
		"window": str(DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)),
		"bounds": [_bounds.position.x, _bounds.position.z, _bounds.end.x, _bounds.end.z],
		"time_minutes": roundi(_level_hour * 60.0) % 1440,
		"view": mode,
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
		if Rect2(Vector2.ZERO, Vector2(size)).has_point(Vector2(point.x, point.z)):
			source.position = point
	world.add_child(source)
	_preview_sources.append(source)
	_grid_worlds.append(world)
	world.set_streaming_source(NodePath(source.name))
	world.set_load_distance(world.get_cell_size())
	world.set_show_cell_grid(false)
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


func _prepare_sky() -> void:
	_level_hour = _sky.time_of_day
	_level_weather = _sky.start_weather
	_sky.use_system_time = false
	_sky.day_length_seconds = 0.0
	if _sky.clock_settings != null:
		_sky.clock_settings = _sky.clock_settings.duplicate() as DynamicSkyClockSettings
		_sky.clock_settings.time_speed = 0.0
	if _sky.climate != null:
		_sky.climate = _sky.climate.duplicate() as DynamicSkyClimate
		_sky.climate.automatic_weather_enabled = false
	_sky.radial_storm_spawning = null
	_sky.wind_shake_enabled = false
	# Preserve the real lighting and weather rig while keeping the map silent.
	var audio := _sky.get_node_or_null("WeatherAudio")
	if audio != null:
		_sky.remove_child(audio)
		audio.free()


func _create_view() -> void:
	if _sky == null:
		_create_fallback_light()
	_camera = Camera3D.new()
	_camera.fov = 58.0
	root.add_child(_camera)
	_camera.make_current()
	if not _map_view:
		_navigation = PREVIEW_CAMERA.new()
		root.add_child(_navigation)
		_navigation.attach(_camera, root)
	var canvas := CanvasLayer.new()
	canvas.layer = 20
	root.add_child(canvas)
	_overlay = RegionOverlay.new()
	_overlay.render = _draw_overlay
	canvas.add_child(_overlay)


func _create_fallback_light() -> void:
	var environment := Environment.new()
	environment.background_mode = Environment.BG_COLOR
	environment.background_color = Color("#292829")
	environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	environment.ambient_light_color = Color("#edeaf4") if not _map_view else Color.WHITE
	environment.ambient_light_energy = 0.62 if _map_view else 0.55
	var lighting := WorldEnvironment.new()
	lighting.environment = environment
	root.add_child(lighting)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-58.0, -25.0, 0.0) if _map_view else Vector3(-39.0, -22.0, 0.0)
	sun.light_color = Color.WHITE if _map_view else Color("#fff0dc")
	sun.light_energy = 0.95
	root.add_child(sun)


func _reset_camera() -> void:
	if _map_view:
		var center := _bounds.get_center()
		_focus = Vector2(center.x, center.z)
		_zoom = 1.0
		_place_camera()
	elif is_instance_valid(_cell_world):
		_frame_scene_cell()
	else:
		_place_scene_camera(_scene_start, SCENE_DISTANCE, _initial_camera_direction())


func _initial_camera_direction() -> Vector3:
	var horizontal := cos(SCENE_ELEVATION)
	return Vector3(sin(_scene_start_azimuth) * horizontal, sin(SCENE_ELEVATION), cos(_scene_start_azimuth) * horizontal)


func _place_camera() -> void:
	if not _map_view or not is_instance_valid(_camera) or not _bounds.has_surface():
		return
	var view := root.get_visible_rect().size
	var aspect := view.x / maxf(view.y, 1.0)
	_camera.projection = Camera3D.PROJECTION_ORTHOGONAL
	_camera.size = maxf(_bounds.size.z, _bounds.size.x / maxf(aspect, 0.01)) * 1.10 * _zoom
	var from := Vector3(_focus.x, _bounds.end.y + 240.0, _focus.y)
	_camera.far = maxf(_bounds.size.y + 480.0, 500.0)
	_camera.look_at_from_position(from, from + Vector3.DOWN, Vector3.FORWARD)
	_update_streaming_focus(Vector3(_focus.x, 0.0, _focus.y))
	_overlay.queue_redraw()


func _place_scene_camera(target: Vector3, distance: float, backward: Vector3) -> void:
	_navigation.cancel_input()
	_camera.projection = Camera3D.PROJECTION_PERSPECTIVE
	_camera.far = maxf(_bounds.size.length() * 2.0, 1024.0)
	var eye := target + backward * distance
	eye.y = maxf(eye.y, _ground_height(eye, eye.y - 0.6) + 0.6)
	var up := Vector3.FORWARD if absf(eye.direction_to(target).dot(Vector3.UP)) > 0.999 else Vector3.UP
	_camera.look_at_from_position(eye, target, up)
	_navigation.adopt_view(target, distance)
	_update_streaming_focus(target)


func _update_streaming_focus(position: Vector3) -> void:
	for source in _preview_sources:
		var world := source.get_parent() as StreamingWorld
		var offset := world.get_origin_offset()
		var observer := world.to_local(position) + offset
		var size := world.get_world_size()
		observer.x = clampf(observer.x, 0.0, size.x - 0.01)
		observer.z = clampf(observer.z, 0.0, size.y - 0.01)
		var local := observer - offset
		if source.position.distance_squared_to(local) > 1.0:
			source.position = local


func _ground_height(point: Vector3, fallback: float) -> float:
	for terrain in _terrains:
		var offset := Vector3.ZERO
		if not _map_view and terrain.get_parent() is StreamingWorld:
			var world := terrain.get_parent() as StreamingWorld
			offset = world.global_basis * world.get_origin_offset()
		var local := terrain.to_local(point + offset)
		var sample := terrain.sample_foliage_ground(Vector2(local.x, local.z))
		if not sample.is_empty():
			return (terrain.to_global(sample.position) - offset).y
	return fallback


func _poll() -> void:
	if _map_view and Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif not _map_view:
		_update_streaming_focus(_navigation.pivot())
	if _draft_dirty:
		_publish_draft()
	var source := _directory.path_join("request.json")
	if not FileAccess.file_exists(source):
		return
	var request: Variant = JSON.parse_string(FileAccess.get_file_as_string(source))
	if not request is Dictionary:
		return
	var id := int(request.get("id", -1))
	if id <= _last_request:
		return
	_last_request = id
	var action := str(request.get("action", ""))
	if not _map_view and action in ["show", "draw", "undo", "clear", "finish", "cancel", "focus_region"]:
		_write("response.json", {"id": id, "ok": false, "error": "Open World → Regions to edit climate boundaries."})
		return
	var result := {"ok": true}
	match action:
		"show":
			_regions.clear()
			for entry: Variant in request.get("regions", []):
				if entry is Dictionary:
					entry.geometry = _decode_points(entry.get("points", []))
					_regions.append(entry)
			_regions.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return int(a.get("priority", 0)) < int(b.get("priority", 0)))
			_selected = str(request.get("selected", ""))
			_cancel()
		"draw":
			_release_input()
			_draft_region = str(request.get("region", ""))
			_selected = _draft_region
			_points = _decode_points(request.get("points", []))
			_closed = _valid_polygon(_points)
			_finished = false
			_publish_draft()
		"undo":
			_undo_point()
		"clear":
			_points.clear()
			_closed = false
			_finished = false
			_publish_draft()
		"finish":
			result = _finish()
		"cancel":
			_cancel()
		"reset_camera":
			_reset_camera()
		"release_input":
			_release_input()
		"visibility":
			var visible := bool(request.get("visible", true))
			if not visible:
				_release_input()
			RenderingServer.set_render_loop_enabled(visible)
			Engine.max_fps = 40 if visible else 12
		"environment":
			result = _environment(request)
		"focus_cell":
			result = _focus_cell(request)
		"focus_region":
			result = _focus_region(str(request.get("region", "")))
		"close":
			quit()
		_:
			result = _failure("Unknown region map action.")
	result.id = id
	_overlay.queue_redraw()
	_write("response.json", result)


func _environment(request: Dictionary) -> Dictionary:
	if _sky == null:
		return _failure("The level has no Dynamic Sky rig.")
	var path := str(request.get("weather", ""))
	var weather := _level_weather
	if not path.is_empty():
		if not path.begins_with("res://") or path.simplify_path() != path or path.get_extension() != "tres":
			return _failure("Choose a project weather preset.")
		weather = ResourceLoader.load(path, "DynamicSkyWeather") as DynamicSkyWeather
		if weather == null:
			return _failure("The weather preset could not be opened.")
	_weather_override = path
	if weather != null and weather != _active_weather:
		_sky.set_weather(weather)
		_active_weather = weather
	if request.get("time_default", false):
		_sky.time_of_day = _level_hour
	elif request.has("time_minutes"):
		_sky.time_of_day = clampi(int(request.time_minutes), 0, 1439) / 60.0
	var sun := _sky.get_sun_direction()
	return {"ok": true, "time_minutes": roundi(_sky.time_of_day * 60.0) % 1440,
		"weather": _weather_override, "sun": [sun.x, sun.y, sun.z]}


func _requested_cell_point(request: Dictionary) -> Vector2:
	var x: Variant = request.get("world_x")
	var z: Variant = request.get("world_z")
	if not (x is int or x is float) or not (z is int or z is float):
		return Vector2.INF
	if not is_finite(float(x)) or not is_finite(float(z)) or maxf(absf(float(x)), absf(float(z))) > SAVE_LIMIT:
		return Vector2.INF
	return Vector2(float(x), float(z))


func _focus_cell(request: Dictionary) -> Dictionary:
	if not _map_view:
		return _focus_scene_cell(_requested_cell_point(request))
	var size := clampf(float(request.get("cell_size", 64.0)), 1.0, SAVE_LIMIT)
	var x := float(request.get("world_x", (float(request.get("x", 0)) + 0.5) * size))
	var z := float(request.get("world_z", (float(request.get("z", 0)) + 0.5) * size))
	if not is_finite(x) or not is_finite(z) or maxf(absf(x), absf(z)) > SAVE_LIMIT:
		return _failure("Invalid map cell.")
	_focus_bounds(Rect2(Vector2(x - size / 2.0, z - size / 2.0), Vector2(size, size)))
	return {"ok": true}


func _focus_scene_cell(point: Vector2) -> Dictionary:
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
		_cell_world = world
		_cell_coordinate = cell
		_cell_size = (size - minimum).min(Vector2.ONE * step)
		_cell_local_centre = minimum + _cell_size * 0.5
		_cell_origin_offset = world.get_origin_offset()
		_frame_scene_cell()
		return _cell_status()
	return _failure("This level has no authored terrain cell at the requested coordinates.")


func _frame_scene_cell() -> void:
	var local := Vector3(_cell_local_centre.x, 0.0, _cell_local_centre.y) - _cell_world.get_origin_offset()
	var target := _cell_world.to_global(local)
	target.y = _ground_height(target, target.y) + 1.0
	var distance := maxf(maxf(_cell_size.x, _cell_size.y) * 1.35, 7.0)
	_place_scene_camera(target, distance, _initial_camera_direction())


func _cell_status() -> Dictionary:
	var point := _cell_world.to_global(Vector3(_cell_local_centre.x, 0.0, _cell_local_centre.y))
	var pivot := _navigation.pivot()
	return {"ok": true, "cell": [_cell_coordinate.x, _cell_coordinate.y], "world_centre": [point.x, point.z],
		"camera_pivot": [pivot.x, pivot.y, pivot.z]}


func _rebase_preview_camera(offset: Vector3, world: StreamingWorld) -> void:
	if world == _cell_world:
		_navigation.shift_origin(world.global_basis * (_cell_origin_offset - offset))
		_cell_origin_offset = offset


func _focus_region(id: String) -> Dictionary:
	for region: Dictionary in _regions:
		var points: PackedVector2Array = region.geometry
		if str(region.get("id", "")) == id and not points.is_empty():
			var area := Rect2(points[0], Vector2.ZERO)
			for point in points:
				area = area.expand(point)
			_focus_bounds(area)
			return {"ok": true}
	return _failure("This region has no mapped footprint yet.")


func _focus_bounds(area: Rect2) -> void:
	_focus = area.get_center()
	var level_size := Vector2(_bounds.size.x, _bounds.size.z)
	_zoom = clampf(maxf(area.size.x / level_size.x, area.size.y / level_size.y) * 1.4, 0.025, 5.0)
	_place_camera()


func _preview_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
		_release_input()
		_focus_revision += 1
		_write("focus.json", {"revision": _focus_revision})
		return
	if not _map_view:
		if _navigation.handle_input(event):
			root.set_input_as_handled()
		return
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_LEFT, MOUSE_BUTTON_MIDDLE, MOUSE_BUTTON_RIGHT]:
		_ignore_drag = false
	elif event is InputEventMouseMotion and _ignore_drag:
		if event.button_mask & DRAG_BUTTONS:
			return
		_ignore_drag = false
	if event is InputEventMouse:
		_pointer = event.position
	if event is InputEventMouseMotion:
		if event.button_mask & (MOUSE_BUTTON_MASK_MIDDLE | MOUSE_BUTTON_MASK_RIGHT):
			_focus -= event.relative * _camera.size / maxf(root.get_visible_rect().size.y, 1.0)
			_place_camera()
		elif event.button_mask & MOUSE_BUTTON_MASK_LEFT and _move_point >= 0:
			_points[_move_point] = _world_point(event.position)
			_draft_dirty = true
		elif event.button_mask & MOUSE_BUTTON_MASK_LEFT and _trace and not _points.is_empty() and _screen(_points[-1]).distance_to(event.position) >= TRACE_STEP_PIXELS:
			_append(_world_point(event.position))
		elif not event.button_mask & MOUSE_BUTTON_MASK_LEFT and (_trace or _move_point >= 0):
			_release_input()
	elif event is InputEventMouseButton:
		_mouse_button(event)
	elif event is InputEventKey and event.pressed and not event.echo and not _draft_region.is_empty():
		if event.keycode == KEY_ENTER or event.keycode == KEY_KP_ENTER:
			_finish()
		elif event.keycode == KEY_BACKSPACE:
			_undo_point()
	_overlay.queue_redraw()


func _release_input() -> void:
	if not _map_view:
		if is_instance_valid(_navigation):
			_navigation.cancel_input()
		return
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_ignore_drag = bool(Input.get_mouse_button_mask() & DRAG_BUTTONS)
	_pointer = Vector2(-1, -1)
	_trace = false
	if _move_point >= 0:
		_move_point = -1
		_closed = _valid_polygon(_points)
		_finished = false
		_publish_draft()
	if is_instance_valid(_overlay) and _map_view:
		_overlay.queue_redraw()


func _mouse_button(event: InputEventMouseButton) -> void:
	if event.pressed and (event.button_index == MOUSE_BUTTON_WHEEL_UP or event.button_index == MOUSE_BUTTON_WHEEL_DOWN):
		var factor := 0.84 if event.button_index == MOUSE_BUTTON_WHEEL_UP else 1.0 / 0.84
		var before := _world_point(event.position)
		_zoom = clampf(_zoom * factor, 0.025, 5.0)
		_place_camera()
		_focus += before - _world_point(event.position)
		_place_camera()
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	if not event.pressed:
		_release_input()
		return
	if _draft_region.is_empty():
		_select(_world_point(event.position))
		return
	if _closed:
		for i in _points.size():
			if _screen(_points[i]).distance_to(event.position) <= MIN_HANDLE_PIXELS:
				_move_point = i
				break
		return
	if _points.size() >= 3 and _screen(_points[0]).distance_to(event.position) <= MIN_HANDLE_PIXELS:
		_finish()
		return
	_trace = true
	_append(_world_point(event.position))


func _select(point: Vector2) -> void:
	_selected = ""
	for i in range(_regions.size() - 1, -1, -1):
		var region := _regions[i]
		if region.geometry.size() >= 3 and Geometry2D.is_point_in_polygon(point, region.geometry):
			_selected = str(region.get("id", ""))
			break
	_selection_revision += 1
	_write("selection.json", {"id": _selected, "revision": _selection_revision})


func _append(point: Vector2) -> void:
	if _points.size() < MAX_POINTS and point.is_finite() and maxf(absf(point.x), absf(point.y)) <= SAVE_LIMIT:
		if _points.is_empty() or _points[-1].distance_squared_to(point) >= MIN_EDGE_SQUARED:
			_points.append(point)
			_draft_dirty = true


func _undo_point() -> void:
	if not _points.is_empty():
		_points.resize(_points.size() - 1)
		_closed = false
		_finished = false
		_publish_draft()


func _cancel() -> void:
	_draft_region = ""
	_points.clear()
	_closed = false
	_finished = false
	_trace = false
	_move_point = -1
	_publish_draft()


func _finish() -> Dictionary:
	if _draft_region.is_empty() or not _valid_polygon(_points):
		return _failure("Draw a closed region with at least three points and no crossing edges.")
	_closed = true
	_finished = true
	_trace = false
	_publish_draft()
	return {"ok": true, "draft": _draft()}


func _valid_polygon(points: PackedVector2Array) -> bool:
	if points.size() < 3 or Geometry2D.triangulate_polygon(points).is_empty():
		return false
	for a in points.size():
		var next := (a + 1) % points.size()
		if points[a].distance_squared_to(points[next]) < MIN_EDGE_SQUARED:
			return false
		for b in range(a + 2, points.size()):
			var end := (b + 1) % points.size()
			if end != a and Geometry2D.segment_intersects_segment(points[a], points[next], points[b], points[end]) != null:
				return false
	return true


func _decode_points(data: Variant) -> PackedVector2Array:
	var result := PackedVector2Array()
	if data is Array and data.size() <= MAX_POINTS:
		for pair: Variant in data:
			if pair is Array and pair.size() == 2 and (pair[0] is float or pair[0] is int) and (pair[1] is float or pair[1] is int):
				var point := Vector2(float(pair[0]), float(pair[1]))
				if point.is_finite() and maxf(absf(point.x), absf(point.y)) <= SAVE_LIMIT:
					result.append(point)
	return result


func _screen(point: Vector2) -> Vector2:
	return _camera.unproject_position(Vector3(point.x, 0.0, point.y))


func _world_point(position: Vector2) -> Vector2:
	var point := _camera.project_position(position, _camera.position.y)
	return Vector2(point.x, point.z)


func _draw_overlay(canvas: Node2D) -> void:
	if not _map_view or not is_instance_valid(_camera):
		return
	_draw_cell_grid(canvas)
	for region: Dictionary in _regions:
		if str(region.get("id", "")) == _draft_region:
			continue
		var points: PackedVector2Array = region.geometry
		if points.size() >= 3:
			_draw_region(canvas, region, points)
	if not _draft_region.is_empty():
		var highlight := Color("#ffdb83")
		_draw_polygon(canvas, _points, highlight, _closed, 2.5)
		for i in _points.size():
			var pixel := _screen(_points[i])
			canvas.draw_circle(pixel, 6.0 if i == 0 else 4.0, Color("#292829"), true, -1, true)
			canvas.draw_circle(pixel, 6.0 if i == 0 else 4.0, highlight, false, 1.5, true)
		if not _closed and not _points.is_empty() and _pointer.x >= 0:
			canvas.draw_dashed_line(_screen(_points[-1]), _pointer, highlight, 1.0, 7.0, true, true)
	var step := _camera.size / maxf(root.get_visible_rect().size.y, 1.0)
	var meters := maxf(1.0, snappedf(step * 100.0, pow(10.0, floorf(log(maxf(step * 100.0, 1.0)) / log(10.0)))))
	var scale := Vector2(18.0, root.get_visible_rect().size.y - 20.0)
	canvas.draw_line(scale, scale + Vector2(meters / step, 0.0), Color.WHITE, 2.0)
	canvas.draw_string(ThemeDB.fallback_font, scale + Vector2(0, -5), "%d m" % roundi(meters), HORIZONTAL_ALIGNMENT_LEFT, -1, 13)


func _draw_cell_grid(canvas: Node2D) -> void:
	const GRID_COLOR := Color(0.82, 0.88, 0.95, 0.30)
	for world in _grid_worlds:
		var count := world.get_cell_count()
		var size := world.get_world_size()
		var step := float(world.get_cell_size())
		var origin := world.to_global(Vector3.ZERO)
		var next := world.to_global(Vector3(step, 0.0, 0.0))
		var pixels := _screen(Vector2(origin.x, origin.z)).distance_to(_screen(Vector2(next.x, next.z)))
		var stride := maxi(1, ceili(12.0 / maxf(pixels, 0.01)))
		for i in range(0, count.x, stride):
			_draw_grid_edge(canvas, world, Vector3(i * step, 0.0, 0.0), Vector3(i * step, 0.0, size.y), GRID_COLOR)
		for i in range(0, count.y, stride):
			_draw_grid_edge(canvas, world, Vector3(0.0, 0.0, i * step), Vector3(size.x, 0.0, i * step), GRID_COLOR)
		_draw_grid_edge(canvas, world, Vector3(size.x, 0.0, 0.0), Vector3(size.x, 0.0, size.y), GRID_COLOR)
		_draw_grid_edge(canvas, world, Vector3(0.0, 0.0, size.y), Vector3(size.x, 0.0, size.y), GRID_COLOR)


func _draw_grid_edge(canvas: Node2D, world: StreamingWorld, local_start: Vector3, local_end: Vector3, color: Color) -> void:
	var first := world.to_global(local_start)
	var last := world.to_global(local_end)
	canvas.draw_line(_screen(Vector2(first.x, first.z)), _screen(Vector2(last.x, last.z)), color, 1.0, true)


func _draw_region(canvas: Node2D, region: Dictionary, points: PackedVector2Array) -> void:
	var id := str(region.get("id", ""))
	var selected := id == _selected
	var color := Color("#ffdb83") if selected else Color.from_hsv(float(absi(id.hash()) % 360) / 360.0, 0.52, 0.95)
	if not region.get("enabled", true):
		color = Color("#aaa9aa")
	_draw_polygon(canvas, points, color, true, 2.25 if selected else 1.5)
	if selected:
		var falloff: float = region.get("falloff", 0.0)
		if falloff > 0.0:
			for outline: PackedVector2Array in Geometry2D.offset_polygon(points, falloff, Geometry2D.JOIN_ROUND):
				for i in outline.size():
					var first := _screen(outline[i])
					var last := _screen(outline[(i + 1) % outline.size()])
					canvas.draw_dashed_line(first, last, Color(0.13, 0.12, 0.11, 0.78), 3.0, 6.0, true, true)
					canvas.draw_dashed_line(first, last, color, 1.3, 6.0, true, true)
	var center := Vector2.ZERO
	for point in points:
		center += point
	var label := str(region.get("name", id))
	var location := _screen(center / points.size())
	var font := ThemeDB.fallback_font
	location.x -= font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x * 0.5
	canvas.draw_string_outline(font, location, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, 4, Color("#292829"))
	canvas.draw_string(font, location, label, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, color)


func _draw_polygon(canvas: Node2D, points: PackedVector2Array, color: Color, closed: bool, width: float) -> void:
	if points.size() < 2:
		return
	var pixels := PackedVector2Array()
	for point in points:
		pixels.append(_screen(point))
	if closed:
		if not Geometry2D.triangulate_polygon(pixels).is_empty():
			canvas.draw_colored_polygon(pixels, Color(color, 0.22))
		pixels.append(pixels[0])
	canvas.draw_polyline(pixels, Color(0.13, 0.12, 0.11, 0.78), width + 2.0, true)
	canvas.draw_polyline(pixels, color, width, true)


func _draft() -> Dictionary:
	var result: Array = []
	for point in _points:
		result.append([point.x, point.y])
	return {"region": _draft_region, "points": result, "closed": _finished, "revision": _draft_revision}


func _publish_draft() -> void:
	_draft_revision += 1
	_draft_dirty = false
	_write("draft.json", _draft())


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
		printerr("Could not write region map response: ", path)
		return
	file.store_string(JSON.stringify(data))
	file.close()
	if DirAccess.rename_absolute(temporary, path) != OK:
		printerr("Could not publish region map response: ", path)
