extends RefCounted

const SKY_SCENE := "res://addons/dynamic_sky/dynamic_sky.tscn"
const PRESET_ROOT := "res://addons/dynamic_sky/presets/"
const CLEAR_PRESET := PRESET_ROOT + "clear.tres"
const DEFAULT_MINUTES := 660

var sky: DynamicSky
var _celestial_defaults: DynamicSkyCelestialSettings
var _celestial_override: DynamicSkyCelestialSettings
var _weather_presets: Dictionary
var _environment: Dictionary
var _camera: Camera3D
var _stage: Node3D
var _screen_visible := true
var _studio: Node3D
var _studio_environment: Environment
var _studio_key: DirectionalLight3D
var _studio_angles := Vector2.ZERO
var _lighting := "weather"
var _lighting_drag := false
var _drag_minutes := 0.0
var _shadow_range := 120.0
var _startup_mode: int
var _startup_coating: Vector3


func _collect_weather_presets(directory: String) -> void:
	for entry: String in ResourceLoader.list_directory(directory):
		var path := directory.path_join(entry)
		if entry.ends_with("/"):
			_collect_weather_presets(path)
		elif entry.ends_with(".tres") or entry.ends_with(".res"):
			var profile := load(path) as DynamicSkyWeather
			if profile != null:
				_weather_presets[path] = profile


func catalogue() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	for path: String in _weather_presets:
		var profile: DynamicSkyWeather = _weather_presets[path]
		var label: String = profile.resource_name
		result.append({"id": path, "name": label if not label.is_empty() else path.get_file().get_basename().capitalize()})
	result.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.name.naturalnocasecmp_to(b.name) < 0)
	return result


func setup(stage: Node3D, camera: Camera3D) -> bool:
	_camera = camera
	var scene := load(SKY_SCENE) as PackedScene
	if scene == null:
		return false
	sky = scene.instantiate() as DynamicSky
	if sky == null:
		return false
	_collect_weather_presets(PRESET_ROOT)
	sky.climate = null
	sky.use_system_time = false
	sky.day_length_seconds = 0.0
	sky.time_of_day = DEFAULT_MINUTES / 60.0
	sky.radial_storm_spawning = null
	sky.wind_shake_enabled = false
	if sky.clock_settings != null:
		sky.clock_settings = sky.clock_settings.duplicate() as DynamicSkyClockSettings
		sky.clock_settings.time_speed = 0.0
	var changes := preload("preview_accumulation.gd").create(sky.material_weather_settings)
	_startup_mode = changes.startup_coating_mode
	_startup_coating = changes.startup_coating
	sky.material_weather_settings = changes
	if _weather_presets.has(CLEAR_PRESET):
		sky.start_weather = _weather_presets[CLEAR_PRESET]
	_celestial_defaults = sky.celestial_settings
	var audio := sky.get_node_or_null("WeatherAudio")
	if audio != null:
		sky.remove_child(audio)
		audio.free()
	_stage = stage
	_stage.add_child(sky)
	return true


# The binding stores accumulation by geometry ID. A mask edit installs a new
# mesh under the same uniform preview climate. Seed it from the previous one.
func prepare_model(previous: Node3D) -> void:
	var settings := sky.material_weather_settings
	var seed := _startup_coating
	var mode := _startup_mode
	if is_instance_valid(previous) and settings.simulate_material_changes and settings.exposure > 0.0:
		var meshes := previous.find_children("*", "GeometryInstance3D", true, false)
		if previous is GeometryInstance3D:
			meshes.push_front(previous)
		for mesh in meshes:
			var state: Variant = mesh.get_instance_shader_parameter(&"dynamic_sky_weather")
			if state is Vector4:
				# The engine multiplies an explicit starting coat by exposure on first bind.
				seed = Vector3(state.x, state.y, state.z) / settings.exposure
				mode = 2
				break
	settings.startup_coating = seed
	settings.startup_coating_mode = mode


func apply_startup(directory: String) -> Dictionary:
	var path := directory.path_join("initial_environment.json")
	if not FileAccess.file_exists(path):
		return {"ok": true}
	var snapshot: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
	if not snapshot is Dictionary:
		return {"ok": false, "error": "Invalid starting preview weather and time."}
	var weather := str(snapshot.get("weather", CLEAR_PRESET))
	if not _has_weather(weather):
		snapshot["weather"] = CLEAR_PRESET
	return apply(snapshot)


func _has_weather(path: String) -> bool:
	if _weather_presets.has(path):
		return true
	if not path.begins_with(PRESET_ROOT) or path.simplify_path() != path or path.contains("\\") or path.contains("::"):
		return false
	if not ResourceLoader.exists(path, "DynamicSkyWeather"):
		return false
	var profile := ResourceLoader.load(path, "DynamicSkyWeather") as DynamicSkyWeather
	if profile == null:
		return false
	_weather_presets[path] = profile
	return true


func apply(data: Dictionary) -> Dictionary:
	var lighting := str(data.get("lighting", _lighting))
	if lighting not in ["weather", "studio"]:
		return {"ok": false, "error": "Choose Weather System or Studio Lighting."}
	var weather := str(data.get("weather", CLEAR_PRESET))
	if weather.is_empty():
		weather = CLEAR_PRESET
	if not _has_weather(weather):
		return {"ok": false, "error": "The selected weather preset is no longer available."}
	var minutes := clampi(int(data.get("time_minutes", DEFAULT_MINUTES)), 0, 1439)
	var sun_heading := clampf(float(data.get("sun_azimuth", 135.0)), 0.0, 360.0)
	var sun_elevation := clampf(float(data.get("sun_elevation", 45.0)), -90.0, 90.0)
	var wind_heading := clampf(float(data.get("wind_heading", 90.0)), 0.0, 360.0)
	var wind_speed := clampf(float(data.get("wind_speed", 10.0)), 0.0, 60.0)
	var sun := [bool(data.get("manual_sun", false)), sun_heading, sun_elevation]
	var wind := [weather, bool(data.get("manual_wind", false)), wind_heading, wind_speed]
	var changes_lighting := lighting != _lighting
	var changes_time: bool = minutes != _environment.get("time", -1)
	var changes_sun: bool = sun != _environment.get("sun")
	if changes_lighting:
		_select_lighting(lighting)
	_environment["time"] = minutes
	_environment["sun"] = sun
	if lighting == "weather":
		if changes_time or changes_lighting:
			sky.time_of_day = minutes / 60.0
		if changes_sun or changes_time or changes_lighting:
			_apply_celestial()
		if wind != _environment.get("wind") or changes_lighting:
			var profile: DynamicSkyWeather = _weather_presets[weather]
			if wind[1]:
				profile = profile.duplicate() as DynamicSkyWeather
				var module := DynamicSkyWeatherWind.new() if profile.wind_module == null else profile.wind_module.duplicate() as DynamicSkyWeatherWind
				var heading := deg_to_rad(wind_heading)
				module.wind = Vector2(sin(heading), -cos(heading)) * wind_speed
				if is_zero_approx(wind_speed):
					module.gustiness = 0.0
				profile.wind_module = module
			sky.set_weather(profile)
	_environment["wind"] = wind
	if lighting == "studio":
		_set_studio_angles(Vector2(float(data.get("studio_azimuth", _studio_angles.x)),
				float(data.get("studio_elevation", _studio_angles.y))))
	return {"ok": true, "lighting": lighting_snapshot()}


func _apply_celestial() -> void:
	var manual: Array = _environment.get("sun", [false, 0.0, 0.0])
	if not manual[0]:
		if sky.celestial_settings != _celestial_defaults:
			sky.celestial_settings = _celestial_defaults
		return
	var settings := _celestial_defaults.duplicate() as DynamicSkyCelestialSettings if _celestial_defaults != null else DynamicSkyCelestialSettings.new()
	settings.use_manual_sun_direction = true
	settings.sun_path_yaw = 0.0
	settings.sun_path_pitch = 0.0
	settings.sun_vertical_offset = 0.0
	settings.manual_sun_direction = _direction(Vector2(manual[1], manual[2]))
	_celestial_override = settings
	sky.celestial_settings = _celestial_override


func _select_lighting(mode: String) -> void:
	# DynamicSky.exit_rig unbinds material shaders. Keep it in the tree so
	# both lighting modes can display layers and accept new material drafts.
	var studio := mode == "studio"
	if studio and _studio == null:
		_create_studio()
		_stage.add_child(_studio)
	_camera.environment = _studio_environment if studio else null
	sky.visible = not studio
	# CanvasLayer does not inherit the 3D parent's visibility.
	var screen := sky.get_node_or_null("ScreenWeather") as CanvasLayer
	if screen:
		if studio:
			_screen_visible = screen.visible
		screen.visible = false if studio else _screen_visible
	_studio.visible = studio
	cancel_drag()
	_lighting = mode


func _create_studio() -> void:
	_studio = Node3D.new()
	_studio_environment = Environment.new()
	_studio_environment.background_mode = Environment.BG_COLOR
	_studio_environment.background_color = Color("#353a40")
	_studio_environment.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	_studio_environment.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	_studio_environment.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var panorama := PanoramaSkyMaterial.new()
	var image := Image.create_empty(128, 64, false, Image.FORMAT_RGBF)
	for y in image.get_height():
		for x in image.get_width():
			var uv := Vector2(x, y) / Vector2(image.get_size())
			var softbox := exp(-uv.distance_squared_to(Vector2(0.35, 0.31)) * 100.0)
			var fill := exp(-uv.distance_squared_to(Vector2(0.78, 0.44)) * 60.0)
			var base := Color(0.17, 0.19, 0.23) * (1.0 - 0.45 * uv.y)
			image.set_pixel(x, y, base + Color(1.0, 0.91, 0.80) * softbox * 3.0 + Color(0.49, 0.66, 0.96) * fill)
	panorama.panorama = ImageTexture.create_from_image(image)
	var reflection := Sky.new()
	reflection.sky_material = panorama
	_studio_environment.sky = reflection
	_studio_key = _add_studio_light(Vector3(-48.0, -30.0, 0.0), Color("#fff9f0"), 1.65)
	_studio_key.shadow_enabled = true
	_studio_key.directional_shadow_max_distance = _shadow_range
	_add_studio_light(Vector3(-32.0, 145.0, 0.0), Color("#dae6ff"), 0.42)
	_set_studio_angles(_studio_angles)


func _add_studio_light(rotation: Vector3, color: Color, energy: float) -> DirectionalLight3D:
	var light := DirectionalLight3D.new()
	light.rotation_degrees = rotation
	light.light_color = color
	light.light_energy = energy
	light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
	_studio.add_child(light)
	return light


func _set_studio_angles(angles: Vector2) -> void:
	_studio_angles = Vector2(fposmod(angles.x, 360.0), clampf(angles.y, -85.0, 85.0))
	if _studio != null:
		_studio.rotation_degrees = Vector3(_studio_angles.y, _studio_angles.x, 0.0)
		_studio_environment.sky_rotation = _studio.rotation


func cancel_drag() -> void:
	_lighting_drag = false


func handle_input(event: InputEvent, navigating := false) -> bool:
	# Ownership is chosen once on press. Shift during flight changes speed only.
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		var previous := _lighting_drag
		_lighting_drag = event.pressed and event.shift_pressed and not navigating
		if _lighting_drag:
			_drag_minutes = time_minutes()
		return _lighting_drag if event.pressed else previous
	if not _lighting_drag:
		return false
	if event is InputEventKey:
		if event.pressed and event.keycode == KEY_ESCAPE:
			cancel_drag()
		return event.pressed
	if not event is InputEventMouseMotion:
		return false
	if not event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
		cancel_drag()
		return false
	if _lighting == "studio":
		_set_studio_angles(_studio_angles + Vector2(-event.relative.x, event.relative.y) * 0.5)
	else:
		# Scrub the actual clock. Dynamic Sky resolves season, latitude, sun and moon.
		_drag_minutes = fposmod(_drag_minutes + event.relative.x * 2.0 - event.relative.y * 0.25, 1440.0)
		var minutes := roundi(_drag_minutes) % 1440
		var manual: Array = _environment.get("sun", [false,135.0,45.0])
		if manual[0]:
			manual[0] = false
			_environment["sun"] = manual
			_apply_celestial()
		_environment["time"] = minutes
		sky.time_of_day = minutes / 60.0
	return true


func _direction(angles: Vector2) -> Vector3:
	var azimuth := deg_to_rad(angles.x)
	var elevation := deg_to_rad(angles.y)
	return Vector3(sin(azimuth) * cos(elevation), sin(elevation), -cos(azimuth) * cos(elevation))


func _angles(direction: Vector3) -> Vector2:
	if direction.length_squared() < 0.01:
		return Vector2(135.0, 30.0)
	return Vector2(fposmod(rad_to_deg(atan2(direction.x, -direction.z)), 360.0),
			rad_to_deg(asin(clampf(direction.normalized().y, -1.0, 1.0))))


func lighting_snapshot() -> Dictionary:
	if _lighting == "studio":
		return {"lighting": "studio", "light_source": "studio", "studio_azimuth": _studio_angles.x, "studio_elevation": _studio_angles.y}
	var sun_angles := _angles(sky.get_sun_direction())
	var moon_angles := _angles(sky.get_moon_direction())
	return {"lighting":"weather", "light_source":"sun" if sky.get_sun_direction().y > -0.02 else "moon",
			"time_minutes":time_minutes(), "manual_sun":_environment.get("sun",[false])[0],
			"sun_azimuth":sun_angles.x, "sun_elevation":sun_angles.y,
			"moon_azimuth":moon_angles.x, "moon_elevation":moon_angles.y}


func sun() -> DirectionalLight3D:
	return sky.get_node_or_null("Sun") as DirectionalLight3D


func set_shadow_range(metres: float) -> void:
	_shadow_range = metres
	if sun() != null:
		sun().directional_shadow_max_distance = metres
	if _studio_key != null:
		_studio_key.directional_shadow_max_distance = metres


func weather_path() -> String:
	return _environment.get("wind", [CLEAR_PRESET])[0]


func time_minutes() -> int:
	return _environment.get("time", DEFAULT_MINUTES)


func cleanup() -> void:
	if is_instance_valid(sky) and not sky.is_inside_tree():
		sky.free()
	if is_instance_valid(_studio) and not _studio.is_inside_tree():
		_studio.free()
