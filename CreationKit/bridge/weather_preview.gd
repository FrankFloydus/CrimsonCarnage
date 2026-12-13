extends SceneTree

const CONTENT_BRIDGE := preload("content_bridge.gd")
const EnvironmentStore := preload("environment_store.gd")
const VALLEY := preload("weather_valley_stage.gd")
const CELL_STAGE := preload("weather_cell_stage.gd")
const PREVIEW_CAMERA := preload("preview_camera_navigation.gd")
const CLEAR_PRESET := "res://addons/dynamic_sky/presets/clear.tres"
const PRESET_ROOT := "res://addons/dynamic_sky/presets/"
const DEFAULT_MINUTES := 660
# Compensate for the weaker night irradiance of the valley's Dynamic 2D atmosphere.
const VALLEY_NIGHT_LIGHTING_SCALE := 16.0

var _configuration_base: DynamicSkyConfiguration
var _configuration_key := ""
var _directory: String
var _last_request := -1
var _sky: DynamicSky
var _stage: Node3D
var _camera: Camera3D
var _navigation: PREVIEW_CAMERA
var _streaming_source: Marker3D
var _ground: MeshInstance3D
var _view_transform: Transform3D
var _view_fov := 57.0
var _base_path := ""
var _base_preset: DynamicSkyWeather
var _draft_profile: DynamicSkyWeather
var _authored_profile: DynamicSkyWeather
var _override_path := ""
var _override_profile: DynamicSkyWeather
var _visible_profile: DynamicSkyWeather
var _authored_camera_attributes: CameraAttributes
var _authored_night_lighting := 1.0
var _is_valley := true
var _match_game_exposure := true
var _busy := false
var _twilight_ranges: Dictionary


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 1 or not args[0].is_absolute_path() or not DirAccess.dir_exists_absolute(args[0]):
		printerr("Usage: weather_preview.gd -- <session directory>")
		quit(2)
		return
	_directory = args[0]
	Engine.max_fps = 35
	root.title = "Dread Creation Kit — Weather Preview"
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	root.window_input.connect(_preview_input)
	var stage := _build_valley()
	if stage.is_empty():
		_startup_failure("Could not load the project's Dynamic Sky Demo valley.")
		return
	var initial: Variant = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("preview_environment.json"))) if FileAccess.file_exists(_directory.path_join("preview_environment.json")) else {}
	if not initial is Dictionary:
		initial = {}
	var initial_minutes := clampi(int(initial.get("time_minutes", DEFAULT_MINUTES)), 0, 1439)
	_match_game_exposure = bool(initial.get("match_game_exposure", true))
	_set_visibility(initial)
	_read_preview_weather(initial)
	await _open_stage(stage, true, initial_minutes)
	var timer := Timer.new()
	timer.wait_time = 0.065
	timer.timeout.connect(_read_request)
	root.add_child(timer)
	timer.start()
	var ready := _status()
	ready.merge({
		"ok": true, "window": str(DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE)),
		"renderer": RenderingServer.get_current_rendering_driver_name(),
	})
	_write("ready.json", ready)


func _prepare_sky(minutes: int) -> void:
	if _sky.configuration != null:
		_sky._apply_configuration()
		_sky.configuration = null
	_sky.climate = null
	_sky.use_system_time = false
	_sky.day_length_seconds = 0.0
	_sky.time_of_day = minutes / 60.0
	_sky.radial_storm_spawning = null
	_sky.wind_shake_enabled = false
	if _sky.clock_settings != null:
		_sky.clock_settings = _sky.clock_settings.duplicate() as DynamicSkyClockSettings
		_sky.clock_settings.time_speed = 0.0
	var changes := DynamicSkyMaterialWeatherSettings.new() if _sky.material_weather_settings == null else _sky.material_weather_settings.duplicate() as DynamicSkyMaterialWeatherSettings
	# Show the native coating associated with the current controls immediately.
	changes.simulate_material_changes = false
	_sky.material_weather_settings = changes
	_authored_profile = _sky.start_weather
	if _is_valley and ResourceLoader.exists(CLEAR_PRESET, "DynamicSkyWeather"):
		_authored_profile = ResourceLoader.load(CLEAR_PRESET, "DynamicSkyWeather") as DynamicSkyWeather
	_visible_profile = _requested_profile()
	_sky.start_weather = _visible_profile
	var audio := _sky.get_node_or_null("WeatherAudio")
	if audio != null:
		_sky.remove_child(audio)
		audio.free()


func _build_valley() -> Dictionary:
	if not ResourceLoader.exists(VALLEY.DEMO, "PackedScene"):
		return {}
	var scene := load(VALLEY.DEMO) as PackedScene
	var stage := scene.instantiate() as Node3D
	if stage == null:
		return {}
	var sky := stage.get_node_or_null("DynamicSky") as DynamicSky
	var camera := stage.get_node_or_null("Lookout/Camera3D") as Camera3D
	var ground := stage.get_node_or_null("Lookout/Valley/Terrain") as MeshInstance3D
	var viewpoint := stage.get_node_or_null("Lookout/RidgeView") as Camera3D
	if sky == null or camera == null or ground == null or viewpoint == null:
		stage.free()
		return {}
	camera.fov = viewpoint.fov
	var controls := stage.get_node_or_null("Controls") as CanvasLayer
	if controls != null:
		controls.hide()
	return {"stage": stage, "sky": sky, "camera": camera, "view": viewpoint.transform, "ground": ground}


func _open_stage(next: Dictionary, valley: bool, minutes: int) -> void:
	if is_instance_valid(_stage):
		current_scene = null
		_stage.free()
	_stage = next.stage
	_sky = next.sky
	_camera = next.camera
	_ground = next.get("ground") as MeshInstance3D
	_view_transform = next.view
	_view_fov = _camera.fov
	_authored_camera_attributes = _camera.attributes
	_is_valley = valley
	if valley and _sky.look_settings != null:
		_sky.look_settings = _sky.look_settings.duplicate() as DynamicSkyLookSettings
		_authored_night_lighting = _sky.look_settings.night_lighting_scale
	_prepare_sky(minutes)
	_apply_exposure_mode()
	root.add_child(_stage)
	current_scene = _stage
	if valley:
		_stage.set_process(false)
		_stage.set_process_input(false)
		_stage.set_process_unhandled_input(false)
	_camera.make_current()
	_navigation = PREVIEW_CAMERA.new()
	_stage.add_child(_navigation)
	_navigation.attach(_camera, root)
	_streaming_source = _stage.find_child("WeatherPreviewStreamingSource", true, false) as Marker3D
	_reset_camera()
	if valley:
		var decorate := VALLEY.new()
		await decorate.add_wind_foliage(_stage)
	_twilight_ranges = _get_twilight_ranges()


func _change_scene(request: Dictionary) -> Dictionary:
	var level := str(request.get("level", ""))
	var valley := level.is_empty()
	var cell := Vector2i(int(request.get("x", -1)), int(request.get("z", -1)))
	var next := _build_valley() if valley else CELL_STAGE.create(level, cell)
	if next.is_empty() or next.has("error"):
		return _failure(next.get("error", "Could not open the preview location."))
	if not _read_preview_weather(request):
		next.stage.free()
		return _failure("The global preview weather could not be opened.")
	_match_game_exposure = bool(request.get("match_game_exposure", _match_game_exposure))
	var minutes := clampi(int(request.get("time_minutes", _sky.get_time_of_day_minutes())), 0, 1439)
	await _open_stage(next, valley, minutes)
	return _status()


func _apply_exposure_mode() -> void:
	if not _is_valley or _configuration_base != null:
		return
	# Desert Dunes inherits the rig's authored histogram exposure. Let the valley use
	# the same profile and preserve its 2D clouds with native night-only lighting.
	var exposure := null if _match_game_exposure else _authored_camera_attributes
	if _camera.attributes != exposure:
		_camera.attributes = exposure
	if _sky.look_settings != null:
		var lighting := _authored_night_lighting * (VALLEY_NIGHT_LIGHTING_SCALE if _match_game_exposure else 1.0)
		if not is_equal_approx(_sky.look_settings.night_lighting_scale, lighting):
			_sky.look_settings.night_lighting_scale = lighting


func _reset_camera() -> void:
	_navigation.cancel_input()
	_camera.transform = _view_transform
	_camera.fov = _view_fov
	var extent := 80.0 if _is_valley else 12.0
	_navigation.adopt_view(_camera.global_position - _camera.global_basis.z * extent, extent)


func _preview_input(event: InputEvent) -> void:
	if PREVIEW_CAMERA.forward_project_save(event, _write):
		root.set_input_as_handled()
		return
	if not _busy and is_instance_valid(_navigation):
		if _navigation.handle_input(event):
			root.set_input_as_handled()


func _update_streaming_source() -> void:
	if not is_instance_valid(_streaming_source):
		return
	var world := _streaming_source.get_parent() as StreamingWorld
	var offset := world.get_origin_offset()
	var observer := world.to_local(_camera.global_position) + offset
	var size := world.get_world_size()
	observer.x = clampf(observer.x, 0.0, size.x - 0.01)
	observer.z = clampf(observer.z, 0.0, size.y - 0.01)
	var local := observer - offset
	if _streaming_source.position.distance_squared_to(local) > 1.0:
		_streaming_source.position = local


func _read_request() -> void:
	if _busy:
		return
	_update_streaming_source()
	var path := _directory.path_join("request.json")
	if not FileAccess.file_exists(path):
		return
	var request: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not request is Dictionary:
		return
	var id := int(request.get("id", -1))
	if id <= _last_request:
		return
	_last_request = id
	var result: Dictionary
	match request.get("action", ""):
		"configuration":
			result = _apply_configuration(request)
		"preview":
			result = _apply(request.get("data"), str(request.get("path", "")), request)
		"environment":
			if _read_preview_weather(request):
				_set_time(request)
				_apply_requested_weather()
				result = _status()
			else:
				result = _failure("The global preview weather could not be opened.")
		"scene":
			_busy = true
			result = await _change_scene(request)
			_busy = false
		"reset_camera":
			_reset_camera()
			result = {"ok": true}
		"visibility":
			_set_visibility(request)
			result = {"ok": true}
		"close":
			result = {"ok": true}
			quit()
		_:
			result = _failure("Unknown weather preview action.")
	result.id = id
	_write("response.json", result)


func _apply_configuration(request: Dictionary) -> Dictionary:
	var data: Variant = request.get("data")
	if not data is Dictionary or not _read_preview_weather(request):
		return _failure("Choose an Environment and a valid weather source.")
	var path := str(data.get("source", ""))
	var key := path + ":" + str(data.get("revision", ""))
	if _configuration_base == null or _configuration_key != key:
		_configuration_base = EnvironmentStore.source(path)
		_configuration_key = key
	var draft := EnvironmentStore.Fields.draft(_configuration_base, data.get("changes", {}))
	if not draft.ok:
		return draft
	var configuration: DynamicSkyConfiguration = draft.profile
	# Keep the preview clock under the time control and never publish the draft.
	configuration.use_system_time = false
	configuration.day_length_seconds = 0.0
	configuration.wind_shake_enabled = false
	configuration.radial_storm_spawning = null
	configuration.climate = null
	if configuration.clock_settings:
		configuration.clock_settings = configuration.clock_settings.duplicate()
		configuration.clock_settings.time_speed = 0.0
	configuration.time_of_day = clampi(int(request.get("time_minutes", DEFAULT_MINUTES)), 0, 1439) / 60.0
	_sky.configuration = configuration
	_authored_profile = _sky.call("_starting_profile")
	_visible_profile = null
	_apply_requested_weather()
	_twilight_ranges = _get_twilight_ranges()
	var result := _status()
	result["sun_energy_setting"] = _sky.sun_energy
	return result


func _apply(data: Variant, path: String, request: Dictionary) -> Dictionary:
	if not data is Dictionary:
		return _failure("Choose weather settings to preview.")
	if not path.is_empty() and (not path.begins_with(PRESET_ROOT) or not CONTENT_BRIDGE._is_project_resource_path(path)):
		return _failure("Choose a weather preset in the project.")
	if path != _base_path or request.get("reload_baseline", false):
		_base_path = path
		_base_preset = null
		if not path.is_empty() and ResourceLoader.exists(path, "DynamicSkyWeather"):
			_base_preset = ResourceLoader.load(path, "DynamicSkyWeather", ResourceLoader.CACHE_MODE_IGNORE_DEEP) as DynamicSkyWeather
	var profile := _base_preset.duplicate() as DynamicSkyWeather if _base_preset != null else DynamicSkyWeather.new()
	var draft: Dictionary = data.duplicate()
	if not draft.get("name", "") is String or str(draft.get("name", "")).strip_edges().is_empty():
		draft.name = profile.resource_name if not profile.resource_name.is_empty() else "Weather Preview"
	var error := CONTENT_BRIDGE.apply_weather_data(profile, draft)
	if not error.is_empty():
		return _failure(error)
	if not _read_preview_weather(request):
		return _failure("The global preview weather could not be opened.")
	_set_visibility(request)
	_set_time(request)
	_draft_profile = profile
	_apply_requested_weather()
	var result := _status()
	if _base_preset != null:
		var current := _pack_live_weather(profile)
		var saved := _pack_live_weather(_base_preset)
		if not current.is_empty() and not saved.is_empty():
			# Renaming an asset without changing its weather need not override a running level.
			var display_name: Variant = current.get("name")
			current.erase("name")
			saved.erase("name")
			if current != saved:
				current["name"] = display_name
				result["live_weather"] = current
	return result


func _pack_live_weather(profile: DynamicSkyWeather) -> Dictionary:
	if ClassDB.class_has_method(&"SkyLiveWeatherNative", &"pack_json"):
		return ClassDB.class_call_static(&"SkyLiveWeatherNative", &"pack_json", profile)
	return _json_weather_value(SkyLiveWeatherNative.pack(profile))


func _json_weather_value(value: Variant) -> Variant:
	if value is Dictionary:
		var fields := {}
		for key: Variant in value:
			fields[str(key)] = _json_weather_value(value[key])
		return fields
	if value is Array:
		var elements: Array = []
		for element: Variant in value:
			elements.append(_json_weather_value(element))
		return elements
	if value is Vector2:
		return [value.x, value.y]
	if value is Vector3:
		return [value.x, value.y, value.z]
	if value is Color:
		return [value.r, value.g, value.b, value.a]
	if value is StringName or value is NodePath:
		return str(value)
	return value


func _read_preview_weather(request: Dictionary) -> bool:
	if not request.has("preview_weather"):
		return true
	var path := str(request.preview_weather)
	if path == _override_path:
		return true
	var profile: DynamicSkyWeather
	if not path.is_empty():
		if not CONTENT_BRIDGE._is_project_resource_path(path) or not ResourceLoader.exists(path, "DynamicSkyWeather"):
			return false
		profile = ResourceLoader.load(path, "DynamicSkyWeather") as DynamicSkyWeather
		if profile == null:
			return false
	_override_path = path
	_override_profile = profile
	return true


func _requested_profile() -> DynamicSkyWeather:
	if _override_profile != null:
		return _override_profile
	return _draft_profile if _draft_profile != null else _authored_profile


func _apply_requested_weather() -> void:
	var profile := _requested_profile()
	if profile != null and profile != _visible_profile:
		_visible_profile = profile
		_sky.set_weather(profile)


func _set_visibility(request: Dictionary) -> void:
	if request.has("visible"):
		var active: bool = request.visible
		if not active and is_instance_valid(_navigation):
			_navigation.cancel_input()
		RenderingServer.set_render_loop_enabled(active)
		Engine.max_fps = 35 if active else 12


func _set_time(request: Dictionary) -> void:
	if request.has("match_game_exposure"):
		_match_game_exposure = bool(request.match_game_exposure)
		_apply_exposure_mode()
	if request.has("time_minutes"):
		_sky.time_of_day = clampi(int(request.time_minutes), 0, 1439) / 60.0
	elif request.has("hour"):
		_sky.time_of_day = clampf(float(request.hour), 0.0, 23.999)


func _status() -> Dictionary:
	var sample := _sky.get_weather_snapshot_at(_camera.global_position)
	var conditions: Dictionary = sample.conditions
	var coat: Variant = _ground.get_instance_shader_parameter("dynamic_sky_weather") if _ground != null else null
	var sun := _sky.get_node_or_null("Sun") as DirectionalLight3D
	var tint := Color.WHITE if sun == null else sun.light_color
	var elevation := _sky.get_sun_direction().y
	var phase := "Night" if elevation <= -0.24 else ("Day" if elevation >= 0.25 else "Twilight")
	var world_environment := _sky.get_node_or_null("WorldEnvironment") as WorldEnvironment
	var exposure := _camera.attributes if _camera.attributes != null else (world_environment.camera_attributes if world_environment != null else null)
	return {"ok": true, "time_minutes": _sky.get_time_of_day_minutes(), "preview_weather": _override_path,
		"cloud_coverage": conditions.get(&"cloud_coverage", 0.0),
		"fog_density": conditions.get(&"fog_density", 0.0), "snow": conditions.get(&"snow", 0.0),
		"snow_coating": coat.y if coat is Vector4 else 0.0,
		"temperature_celsius": sample.temperature_celsius, "sun_color": [tint.r, tint.g, tint.b],
		"phase": phase, "twilight_ranges": _twilight_ranges, "exposure": exposure.resource_name if exposure != null else ""}


func _get_twilight_ranges() -> Dictionary:
	# Use the actual celestial settings and the native tint response's thresholds.
	# The ranges are half-open in civil minutes, including when a band wraps midnight.
	var day := _sky.get_calendar_day_offset() * 24.0
	var twilight: PackedByteArray = []
	var peak: PackedByteArray = []
	twilight.resize(1440)
	peak.resize(1440)
	for minute in 1440:
		var height: float = _sky.call("_sun_height_at", day + minute / 60.0)
		twilight[minute] = int(height > -0.24 and height < 0.25)
		peak[minute] = int(height >= -0.085 and height <= 0.02)
	return {"twilight": _minute_ranges(twilight), "peak": _minute_ranges(peak)}


func _minute_ranges(samples: PackedByteArray) -> Array:
	var ranges: Array = []
	var begin := -1
	for minute in range(samples.size() + 1):
		var active := minute < samples.size() and samples[minute] != 0
		if active and begin < 0:
			begin = minute
		elif not active and begin >= 0:
			ranges.append([begin, minute])
			begin = -1
	return ranges


func _startup_failure(error: String) -> void:
	_write("ready.json", _failure(error))
	quit(1)


func _failure(error: String) -> Dictionary:
	return {"ok": false, "error": error}


func _write(name: String, data: Dictionary) -> void:
	var path := _directory.path_join(name)
	var pending := path + ".tmp"
	var file := FileAccess.open(pending, FileAccess.WRITE)
	if file == null:
		printerr("Could not write weather preview response: ", path)
		return
	file.store_string(JSON.stringify(data))
	file.close()
	if DirAccess.rename_absolute(pending, path) != OK:
		printerr("Could not publish weather preview response: ", path)
