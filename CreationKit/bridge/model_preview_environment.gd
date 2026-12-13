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
var _stage: Node3D
var _studio: Node3D
var _studio_environment: Environment
var _studio_key: DirectionalLight3D
var _studio_angles := Vector2.ZERO
var _lighting := "weather"
var _lighting_drag := false
var _weather_drag := ""
var _drag_direction := Vector3.ZERO
var _shadow_range := 120.0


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


func setup(stage: Node3D) -> bool:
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
	var changes := DynamicSkyMaterialWeatherSettings.new() if sky.material_weather_settings == null else sky.material_weather_settings.duplicate() as DynamicSkyMaterialWeatherSettings
	changes.maximum_wetness = 0.0
	changes.simulate_material_changes = false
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
	if changes_time or changes_sun:
		_weather_drag = ""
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
	if not manual[0] and _weather_drag.is_empty():
		if sky.celestial_settings != _celestial_defaults:
			sky.celestial_settings = _celestial_defaults
		return
	var settings := _celestial_defaults.duplicate() as DynamicSkyCelestialSettings if _celestial_defaults != null else DynamicSkyCelestialSettings.new()
	if manual[0] or _weather_drag == "sun":
		settings.use_manual_sun_direction = true
		settings.sun_path_yaw = 0.0
		settings.sun_path_pitch = 0.0
		settings.sun_vertical_offset = 0.0
		settings.manual_sun_direction = _drag_direction if _weather_drag == "sun" else _direction(Vector2(manual[1], manual[2]))
	if _weather_drag == "moon":
		settings.moon_path = DynamicSkyCelestialSettings.MANUAL
		settings.moon_path_yaw = 0.0
		settings.moon_path_pitch = 0.0
		settings.manual_moon_direction = _drag_direction
	_celestial_override = settings
	sky.celestial_settings = _celestial_override


func _select_lighting(mode: String) -> void:
	if mode == "studio":
		if _studio == null:
			_create_studio()
		if sky.get_parent() == _stage:
			_stage.remove_child(sky)
		_stage.add_child(_studio)
	else:
		if _studio != null and _studio.get_parent() == _stage:
			_stage.remove_child(_studio)
		_stage.add_child(sky)
	_lighting = mode


func _create_studio() -> void:
	_studio = Node3D.new()
	var world := WorldEnvironment.new()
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
	world.environment = _studio_environment
	_studio.add_child(world)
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


func handle_input(event: InputEvent) -> bool:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT:
		if event.pressed and event.shift_pressed:
			_lighting_drag = true
			return true
		if not event.pressed and _lighting_drag:
			_lighting_drag = false
			return true
	if event is InputEventMouseMotion:
		if not event.button_mask & MOUSE_BUTTON_MASK_RIGHT:
			_lighting_drag = false
			return false
		if event.shift_pressed or _lighting_drag:
			_lighting_drag = true
			_rotate_light(Vector2(-event.relative.x, event.relative.y) * 0.5)
			return true
	return false


func _rotate_light(delta: Vector2) -> void:
	if _lighting == "studio":
		_set_studio_angles(_studio_angles + delta)
		return
	var daylight := sky.get_sun_direction().y > -0.02
	var next := ("sun" if daylight else "moon") if _weather_drag.is_empty() else _weather_drag
	if _weather_drag != next:
		_drag_direction = sky.get_sun_direction() if daylight else sky.get_moon_direction()
	_weather_drag = next
	var angles := _angles(_drag_direction) + delta
	angles.y = clampf(angles.y, -85.0, 85.0)
	_drag_direction = _direction(angles)
	_apply_celestial()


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
	var selected := _weather_drag
	if selected.is_empty():
		selected = "sun" if sky.get_sun_direction().y > -0.02 else "moon"
	var angles := _angles(sky.get_sun_direction() if selected == "sun" else sky.get_moon_direction())
	if selected == "moon":
		return {"lighting": "weather", "light_source": "moon", "moon_azimuth": angles.x, "moon_elevation": angles.y}
	var manual: Array = _environment.get("sun", [false])
	return {"lighting": "weather", "light_source": "sun", "manual_sun": _weather_drag == "sun" or manual[0],
			"sun_azimuth": angles.x, "sun_elevation": angles.y}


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
