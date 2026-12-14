extends SceneTree

# --headless --path DreadOrigin --script res://CreationKit/tests/world_weather_preview.gd
# For the D3D12 emitter check, replace --headless with --rendering-driver d3d12 and append -- --render.
const WorldWeather := preload("../bridge/world_weather_preview.gd")
const PRESETS := "res://addons/dynamic_sky/presets/"
const SKY := "res://addons/dynamic_sky/dynamic_sky.tscn"
const WORK := "res://.godot/creation_kit"

var _failed := false
var _camera: Camera3D
var _sky: DynamicSky
var _weather := WorldWeather.new()


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failed = true
		push_error(message)


func _save_map(path: String, x: float) -> bool:
	var map := Node3D.new()
	map.name = "ClimateRegions"
	map.set_meta("_creation_kit_region_map", true)
	var zone := DynamicSkyWeatherZone.new()
	zone.name = "Winter"
	map.add_child(zone)
	zone.owner = map
	zone.region_mode = DynamicSkyWeatherZone.SPLINE
	zone.spline_height_range = Vector2(-30, 30)
	zone.weather = load(PRESETS + "light_snow.tres")
	zone.falloff = 10.0
	var footprint := Path3D.new()
	footprint.name = "Footprint"
	zone.add_child(footprint)
	footprint.owner = map
	footprint.curve = Curve3D.new()
	for point in [Vector3(-10, 0, -10), Vector3(10, 0, -10), Vector3(10, 0, 10), Vector3(-10, 0, 10)]:
		footprint.curve.add_point(point + Vector3(x, 0, 0))
	footprint.curve.closed = true
	zone.spline_path = footprint
	var packed := PackedScene.new()
	var result := packed.pack(map) == OK and ResourceSaver.save(packed, path) == OK
	map.free()
	return result


func _save_environment(path: String, hour: float, sun: float) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if not file:
		return false
	file.store_line('[gd_resource type="DynamicSkyConfiguration" format=3]')
	file.store_line('[ext_resource type="DynamicSkyWeather" path="%sclear.tres" id="1"]' % PRESETS)
	file.store_line('[sub_resource type="DynamicSkyMaterialWeatherSettings" id="Response"]')
	file.store_line("snow_seconds = %f" % (hour + 20.0))
	file.store_line('[resource]')
	file.store_line('material_weather_settings = SubResource("Response")')
	file.store_line('start_weather = ExtResource("1")')
	file.store_line("use_system_time = true")
	file.store_line("day_length_seconds = 48.0")
	file.store_line("time_of_day = %f" % hour)
	file.store_line("sun_energy = %f" % sun)
	file.close()
	return true


func _move(x: float) -> Dictionary:
	_camera.position = Vector3(x, 2.0, 0)
	for frame in 3:
		await process_frame
	return _sky.get("_view_weather")


func _exercise(map_path: String, profile_path: String) -> void:
	var level := Node3D.new()
	var map := (load(map_path) as PackedScene).instantiate()
	level.add_child(map)
	_sky = (load(SKY) as PackedScene).instantiate() as DynamicSky
	_sky.time_of_day = 11.0
	_sky.start_weather = load(PRESETS + "clear.tres")
	level.add_child(_sky)
	var stair := preload("res://models/environment/caves/rock_hugging_stair.tscn").instantiate()
	level.add_child(stair)
	var stone := stair.get_node("DressedStone") as MeshInstance3D
	_camera = Camera3D.new()
	root.add_child(_camera)
	_camera.make_current()
	var source := _sky.material_weather_settings.duplicate() as DynamicSkyMaterialWeatherSettings
	source.snow_seconds = 42.0
	source.thaw_seconds = 78.0
	source.clear_dust_seconds = 66.0
	source.drying_seconds = 55.0
	_sky.material_weather_settings = source
	_weather.prepare(level, _sky, {})
	root.add_child(level)
	_check(_weather.apply({"time_default": true}).ok, "Could not start World")
	_check(_sky.material_weather_settings.snow_seconds == 1.5 and source.snow_seconds == 42.0,
			"Fast should be the default on a private copy")
	var initial := await _move(28)
	_check(is_zero_approx(initial.snow) and is_equal_approx(_sky.time_of_day, 11.0), "Expected Clear and the level's time")
	var transition := await _move(15)
	var inside := await _move(0)
	var light: Dictionary = (load(PRESETS + "light_snow.tres") as DynamicSkyWeather).sample()
	_check(transition.snow > 0.0 and transition.snow < inside.snow, "The camera missed the falloff")
	_check(is_equal_approx(inside.snow, light.snow) and is_equal_approx(inside.cloud_coverage, light.cloud_coverage),
			"The world lost its snow or clouds")
	if DisplayServer.get_name() != "headless":
		for tick in 10:
			await physics_frame
		var flakes := _sky.get_node_or_null("Precipitation/Snowfall/SnowParticles") as GPUParticles3D
		_check(flakes != null and flakes.emitting and flakes.is_visible_in_tree(), "Missing active snow in Winter")
		print("Snow across the region ", [initial.snow, transition.snow, inside.snow],
				" and clouds ", [initial.cloud_coverage, transition.cloud_coverage, inside.cloud_coverage])
	_weather.apply({"weather_effects": false})
	var disabled := await _move(0)
	_check(is_zero_approx(disabled.snow) and not _sky.particle_settings.enabled, "Snow still active with effects off")
	_weather.apply({"weather_effects": false, "game_accumulation": true})
	_check(not _sky.material_weather_settings.enabled, "Changing timing restored disabled effects")
	if DisplayServer.get_name() != "headless":
		for tick in 10:
			await physics_frame
		var particles := _sky.get_node_or_null("Precipitation/Snowfall/SnowParticles") as GPUParticles3D
		_check(particles == null or not particles.emitting or not particles.is_visible_in_tree(),
				"Snow particles stayed active after switching off weather")
	_weather.apply({"weather": PRESETS + "snow.tres"})
	var game := _sky.material_weather_settings
	_check(game.snow_seconds == 42.0 and game.thaw_seconds == 78.0 and game.clear_dust_seconds == 66.0
			and game.drying_seconds == 55.0, "Game must use the level response for every channel")
	var forced := await _move(0)
	var forced_outside := await _move(28)
	_check(forced.snow > 0.0 and is_equal_approx(forced.snow, forced_outside.snow), "The override followed a zone")
	var prior: Variant = stone.get_instance_shader_parameter(&"dynamic_sky_weather")
	_weather.apply({"weather": PRESETS + "snow.tres", "game_accumulation": false})
	_check(_sky.material_weather_settings.snow_seconds == 1.5 and game.snow_seconds == 42.0, "Fast damaged the Game response")
	await _move(28)
	var faster: Variant = stone.get_instance_shader_parameter(&"dynamic_sky_weather")
	_weather.apply({"weather": PRESETS + "snow.tres", "game_accumulation": true})
	await _move(28)
	var resumed: Variant = stone.get_instance_shader_parameter(&"dynamic_sky_weather")
	if DisplayServer.get_name() != "headless":
		print("Snow Game / Fast / Game ", prior, " ", faster, " ", resumed)
		_check(prior is Vector4 and faster is Vector4 and resumed is Vector4 and prior.y > 0.0
				and faster.y > prior.y and resumed.y >= faster.y, "Changing speed reset the live coating")
		var settings := _sky.material_weather_settings
		var channels := {"blizzard": 1, "sandstorm": 2, "rain": 0}
		for preset in channels:
			for enabled in [true, false, true, false]:
				_weather.apply({"weather": PRESETS + preset + ".tres", "weather_effects": enabled})
				await _move(0)
				var state: Variant = stone.get_instance_shader_parameter(&"dynamic_sky_weather")
				print("Coating ", preset, " enabled ", enabled, " ", state)
				if enabled:
					_check(state is Vector4 and state[channels[preset]] > 0,
							"Missing deposit after enabling " + preset)
				else:
					_check(state == null or (state is Vector4 and state.is_zero_approx()),
							"Residual deposit after disabling " + preset)
				_check(settings.enabled, "Preview changed the shared material settings")
	_check(_weather.apply({"weather": ""}).ok, "Cannot return to World")
	var again := await _move(0)
	_check(is_equal_approx(again.snow, light.snow), "World did not restore the region")
	_check(_save_map(map_path, 50.0), "Could not publish changed footprint")
	_check(_weather.apply({"region_revision": 1}).ok, "Could not reload changed map")
	var old_zone := await _move(0)
	var new_zone := await _move(50)
	_check(is_zero_approx(old_zone.snow) and is_equal_approx(new_zone.snow, light.snow), "Stale weather boundaries")
	_check(_save_environment(profile_path, 9.0, 1.1), "Could not save an Environment")
	_check(_weather.apply({"environment_path": profile_path, "environment_revision": 1, "time_default": true,
			"game_accumulation": true}).ok,
			"Could not assign Environment")
	await _move(0)
	_check(is_equal_approx(_sky.sun_energy, 1.1) and is_equal_approx(_sky.time_of_day, 9.0), "Wrong first Environment")
	_check(_sky.material_weather_settings.snow_seconds == 29.0, "Game missed the assigned Environment")
	_weather.apply({"game_accumulation": false})
	_check(_save_environment(profile_path, 15.0, 4.4), "Could not update Environment")
	_check(_weather.apply({"environment_revision": 2, "time_default": true}).ok, "Could not refresh shared Environment")
	await _move(0)
	_check(is_equal_approx(_sky.sun_energy, 4.4) and is_equal_approx(_sky.time_of_day, 15.0), "The profile stayed stale")
	_check(_sky.material_weather_settings.snow_seconds == 1.5, "Reload dropped Fast mode")
	_weather.apply({"game_accumulation": true})
	_check(_sky.material_weather_settings.snow_seconds == 35.0, "Game used stale settings after reload")
	_check(_weather.apply({"play_time": true}).ok, "Cannot start preview clock")
	await _move(0)
	_check(_sky.time_of_day > 15.0, "Clock did not move")
	_weather.apply({"play_time": false, "time_minutes": 660})
	await _move(0)
	_check(is_equal_approx(_sky.time_of_day, 11.0), "Clock did not pause")
	var saved := ResourceLoader.load(profile_path, "DynamicSkyConfiguration", ResourceLoader.CACHE_MODE_IGNORE) as DynamicSkyConfiguration
	_check(saved.use_system_time and saved.day_length_seconds == 48.0 and saved.time_of_day == 15.0,
			"Preview controls changed the saved profile")


func _run() -> void:
	if Engine.is_editor_hint() or (DisplayServer.get_name() != "headless" and not OS.get_cmdline_user_args().has("--render")):
		quit(2)
		return
	var key := WORK.path_join("preview_" + Crypto.new().generate_random_bytes(12).hex_encode())
	var map_path := key + ".tscn"
	var profile_path := key + ".tres"
	if DirAccess.make_dir_recursive_absolute(WORK) != OK or FileAccess.file_exists(map_path) or FileAccess.file_exists(profile_path):
		quit(2)
		return
	if _save_map(map_path, 0.0):
		await _exercise(map_path, profile_path)
	else:
		_check(false, "Cannot create the temporary map")
	for path in [map_path, profile_path]:
		if FileAccess.file_exists(path):
			_check(DirAccess.remove_absolute(path) == OK, "Could not clear the test file " + path)
	print("World weather, regional falloff, overrides, publication, Environment and clock ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)
