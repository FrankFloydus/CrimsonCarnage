extends RefCounted

# A preview has its own level instance and one native DynamicSky. Only the
# native observer computes the blend, cloud cover, particles and temperature.
const DAY_SECONDS := 240.0
const STATUS_MS := 250

var level_hour := 12.0
var _level: Node3D
var _sky: DynamicSky
var _map: Node3D
var _environment_path := ""
var _environment_revision := 0
var _region_revision := 0
var _weather_revisions := {}
var _level_climate: DynamicSkyClimate
var _particles: DynamicSkyParticleSettings
var _game_materials: DynamicSkyMaterialWeatherSettings
var _fast_materials: DynamicSkyMaterialWeatherSettings
var _game_accumulation := false
var _hidden_materials := DynamicSkyMaterialWeatherSettings.new()
var _hidden_particles := DynamicSkyParticleSettings.new()
var _calm := DynamicSkyWeather.new()
var _zone_defaults: Dictionary[DynamicSkyWeatherZone, bool] = {}
var _original_climates: Dictionary[DynamicSkyClimate, DynamicSkyClimate] = {}
var _playing := false
var _effects := true
var _forced := ""
var _active := false
var _next_status := 0
var _last_status := {}


func prepare(level: Node3D, sky: DynamicSky, initial: Dictionary) -> void:
	_level = level
	_sky = sky
	_map = level.get_node_or_null("ClimateRegions") as Node3D
	_hidden_particles.enabled = false
	_hidden_materials.enabled = false
	_calm.resource_name = "Clear"
	_calm.snow_coverage_without_module = 0.0
	# Startup always takes the level on disk as authoritative. Publication
	# counters from older preview processes are only a baseline.
	_environment_revision = int(initial.get("environment_revision", 0))
	_region_revision = int(initial.get("region_revision", 0))
	_weather_revisions = initial.get("weather_revisions", {})
	_game_accumulation = bool(initial.get("game_accumulation", false))
	_prepare_configuration(sky.configuration)
	var audio := sky.get_node_or_null("WeatherAudio")
	if audio:
		sky.remove_child(audio)
		audio.free()
	_capture_zones()


func _prepare_configuration(configuration: DynamicSkyConfiguration) -> void:
	# DynamicSky reapplies its configuration in _ready(). Freeze its clock
	# before entry into the tree too, without writing into a shared resource.
	if configuration:
		_environment_path = configuration.resource_path
		configuration = configuration.duplicate() as DynamicSkyConfiguration
	var source: Object = configuration if configuration else _sky
	level_hour = source.get("time_of_day")
	source.set("use_system_time", false)
	source.set("day_length_seconds", 0.0)
	var clock := source.get("clock_settings") as DynamicSkyClockSettings
	if clock:
		var paused := clock.duplicate() as DynamicSkyClockSettings
		paused.enabled = false
		source.set("clock_settings", paused)
	source.set("radial_storm_spawning", null)
	source.set("wind_shake_enabled", false)
	_level_climate = source.get("climate") as DynamicSkyClimate
	_particles = source.get("particle_settings") as DynamicSkyParticleSettings
	_game_materials = source.get("material_weather_settings") as DynamicSkyMaterialWeatherSettings
	_fast_materials = preload("preview_accumulation.gd").create(_game_materials)
	source.set("material_weather_settings", _game_materials if _game_accumulation else _fast_materials)
	if configuration:
		_sky.configuration = configuration


func _capture_zones() -> void:
	var previous := _zone_defaults
	_zone_defaults = {}
	for item: Node in _level.find_children("*", "DynamicSkyWeatherZone", true, false):
		var zone := item as DynamicSkyWeatherZone
		_zone_defaults[zone] = previous.get(zone, zone.enabled)


func _session_climate(source: DynamicSkyClimate) -> DynamicSkyClimate:
	if not source:
		return null
	# Keep the resource reference for the next save notification. The copy
	# lets us hold wall-clock schedules while maintaining a regional pick.
	var local := source.duplicate() as DynamicSkyClimate
	_original_climates[local] = source
	return local


func _refresh_climates() -> void:
	var previous := _original_climates
	_original_climates = {}
	_level_climate = _session_climate(previous.get(_level_climate, _level_climate) if _level_climate else null)
	for zone: DynamicSkyWeatherZone in _zone_defaults:
		if zone.climate:
			zone.climate = _session_climate(previous.get(zone.climate, zone.climate))


func _reload_regions() -> String:
	# The generated terrain, props, history and streaming grids stay resident.
	# Only swap the climate projection after validating the published scene.
	if not _map or _map.scene_file_path.is_empty():
		return "The current level has no saved climate map."
	var packed := ResourceLoader.load(_map.scene_file_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if not packed:
		return "Could not read the saved weather regions."
	var updated := packed.instantiate() as Node3D
	if not updated or not updated.get_meta("_creation_kit_region_map", false):
		if updated:
			updated.free()
		return "The saved weather map is not a Creation Kit region map."
	# Generated objects are refreshed independently by the draft renderer.
	# Keep its live tile connections and transfer only the weather projection.
	var generated := updated.get_node_or_null(^"GeneratedObjects")
	if generated and generated.get_script() == preload("res://scripts/world/region_generated_objects.gd"):
		generated.free()
	for child: Node in updated.get_children():
		if not child is DynamicSkyWeatherZone or child.get_script() or not child.get("spline_path"):
			updated.free()
			return "The saved weather region has no valid footprint."
	for child: Node in _map.get_children():
		if child is DynamicSkyWeatherZone:
			child.free()
	for child: Node in updated.get_children():
		child.owner = null
		child.get("spline_path").owner = null
		updated.remove_child(child)
		_map.add_child(child)
		child.owner = _map
		child.get("spline_path").owner = _map
	updated.free()
	_capture_zones()
	return ""


func _reload_presets(revisions: Dictionary) -> bool:
	var changed := false
	for path: String in revisions:
		if revisions[path] == _weather_revisions.get(path) or not path.begins_with("res://addons/dynamic_sky/presets/") \
				or path.simplify_path() != path or path.get_extension() != "tres" or not FileAccess.file_exists(path):
			continue
		# Updating an already loaded reference preserves all users in this
		# isolated process, including weather choices inside a climate table.
		if ResourceLoader.has_cached(path):
			var profile := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_REPLACE)
			changed = changed or profile is DynamicSkyClimate or profile is DynamicSkyWeather
	_weather_revisions = revisions
	return changed


func apply(request: Dictionary) -> Dictionary:
	var path := str(request.get("weather", ""))
	var effects := bool(request.get("weather_effects", true))
	var world := effects and path.is_empty()
	var play := bool(request.get("play_time", false))
	var override: DynamicSkyWeather
	if effects and not world:
		if not path.begins_with("res://") or path.simplify_path() != path or path.get_extension() != "tres":
			return _error("Choose a project weather preset.")
		override = ResourceLoader.load(path, "DynamicSkyWeather") as DynamicSkyWeather
		if not override:
			return _error("The weather preset could not be opened.")
	var changed := _reload_presets(request.get("weather_revisions", _weather_revisions))
	var environment_revision := int(request.get("environment_revision", _environment_revision))
	if environment_revision != _environment_revision:
		var profile_path := str(request.get("environment_path", ""))
		if profile_path.is_empty():
			profile_path = _environment_path
		if not profile_path.is_empty():
			if not profile_path.begins_with("res://") or profile_path.simplify_path() != profile_path or profile_path.get_extension() != "tres":
				return _error("Choose a saved environment from this project.")
			var config := ResourceLoader.load(profile_path, "DynamicSkyConfiguration", ResourceLoader.CACHE_MODE_IGNORE) as DynamicSkyConfiguration
			if not config:
				return _error("Could not reload the assigned Environment.")
			_prepare_configuration(config)
			_environment_path = profile_path
			changed = true
		_environment_revision = environment_revision
	var region_revision := int(request.get("region_revision", _region_revision))
	if region_revision != _region_revision:
		var reason := _reload_regions()
		if not reason.is_empty():
			return _error(reason)
		_region_revision = region_revision
		changed = true
	if not _active or changed:
		_refresh_climates()
	if not _active or play != _playing or changed:
		_sky.day_length_seconds = DAY_SECONDS if play else 0.0
		for climate: DynamicSkyClimate in _original_climates:
			if _original_climates[climate].schedule == DynamicSkyClimate.REAL_SECONDS:
				climate.schedule = DynamicSkyClimate.REAL_SECONDS if play else DynamicSkyClimate.SIMULATED_HOUR
	if request.get("time_default", false):
		_sky.time_of_day = level_hour
	elif request.has("time_minutes") and not (_playing and play and not changed):
		_sky.time_of_day = clampi(int(request.time_minutes), 0, 1439) / 60.0
	# Switch the response on the live binding. Reapplying the weather here
	# would restart the preset even when only the accumulation speed changed.
	_game_accumulation = bool(request.get("game_accumulation", _game_accumulation))
	var materials := _game_materials if _game_accumulation else _fast_materials
	if not effects:
		materials = _hidden_materials
	if _sky.material_weather_settings != materials:
		_sky.material_weather_settings = materials
	if not _active or changed or effects != _effects or path != _forced:
		for zone: DynamicSkyWeatherZone in _zone_defaults:
			zone.enabled = world and _zone_defaults[zone]
		_sky.climate = _level_climate if world else null
		_sky.particle_settings = _particles if effects else _hidden_particles
		var weather := _calm
		if world:
			weather = _sky.call("_starting_profile") as DynamicSkyWeather
		elif override:
			weather = override
		_sky.set_weather(weather)
	_active = true
	_forced = path
	_effects = effects
	_playing = play
	_next_status = 0
	var sun := _sky.get_sun_direction()
	return {"ok": true, "time_minutes": roundi(_sky.time_of_day * 60.0) % 1440, "weather": path,
		"weather_effects": effects, "play_time": play, "sun": [sun.x, sun.y, sun.z]}


func _region_description(point: Vector3) -> String:
	var name := ""
	var priority := -2147483648
	var influence := 0.0
	for zone: DynamicSkyWeatherZone in _zone_defaults:
		if not zone.enabled or zone.priority < priority:
			continue
		var weight := zone.get_weather_weight(point)
		if weight > 0.0 and (zone.priority > priority or weight >= influence):
			priority = zone.priority
			influence = weight
			name = zone.get_meta("_creation_kit_region_name", String(zone.name))
	if name.is_empty():
		return "World"
	return name if influence >= 0.995 else "%s %d%%" % [name, roundi(100.0 * influence)]


func status(camera: Camera3D) -> Dictionary:
	var now := Time.get_ticks_msec()
	if now < _next_status:
		return {}
	_next_status = now + STATUS_MS
	var minutes := roundi(_sky.time_of_day * 60.0) % 1440
	var message := "Weather off"
	if _effects:
		var sample := _sky.get_weather_snapshot_at(camera.global_position)
		var profile := sample.get("profile") as DynamicSkyWeather
		var title := "World"
		if profile:
			title = profile.resource_name
			if title.is_empty():
				title = profile.resource_path.get_file().get_basename().capitalize()
		var area := _region_description(camera.global_position) if _forced.is_empty() else "Override"
		message = "%s  |  %s  |  %.1f °C" % [area, title, float(sample.get("temperature_celsius", 0.0))]
	message += "  |  %02d:%02d" % [minutes / 60, minutes % 60]
	var info := {"description": message, "time_minutes": minutes, "playing": _playing}
	if info == _last_status:
		return {}
	_last_status = info
	return info


static func _error(message: String) -> Dictionary:
	return {"ok": false, "error": message}
