extends SceneTree

# --headless --fixed-fps 30 --path DreadOrigin --script res://CreationKit/tests/game_launch_environment.gd
# For rendered frames replace --headless with --rendering-driver d3d12 and append -- <empty session directory>.
const KEY := "CRIMSON_PLAY_ENVIRONMENT"
const SKY := "res://addons/dynamic_sky/dynamic_sky.tscn"
const ZONE := "res://addons/dynamic_sky/weather/weather_zone.tscn"
const PRESETS := "res://addons/dynamic_sky/presets/"
const CLEAR := PRESETS + "clear.tres"
const RAIN := PRESETS + "rain.tres"
const SAND := PRESETS + "sandstorm.tres"

var _failed := false
var _configuration := DynamicSkyConfiguration.new()
var _sky: DynamicSky
var _camera: Camera3D


func _initialize() -> void:
	_run.call_deferred()


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failed = true
		push_error(message)


func _launch(options: Dictionary, expected_hour: float, expected_weather: String, x := 0.0) -> void:
	if _sky:
		_sky.free()
	if options.is_empty():
		OS.unset_environment(KEY)
	else:
		OS.set_environment(KEY, JSON.stringify(options))
	_camera.position.x = x
	_sky = (load(SKY) as PackedScene).instantiate() as DynamicSky
	_sky.configuration = _configuration
	root.add_child(_sky)
	_check(is_equal_approx(_sky.time_of_day, expected_hour), "Wrong starting hour for %s" % options)
	_check_weather(expected_weather)
	_check(_configuration.time_of_day == 11.0 and _configuration.start_weather == load(CLEAR),
			"Play changed the shared Environment")


func _check_weather(path: String) -> void:
	var sample := _sky.get_weather_snapshot_at(_camera.global_position)
	_check(sample.profile == load(path), "Expected %s at %s, got %s" % [path, _camera.position, sample.profile])
	var channels := (load(path) as DynamicSkyWeather).sample()
	for key in [&"rain", &"cloud_coverage"]:
		_check(is_equal_approx(sample.conditions[key], channels[key]), "Wrong %s for %s" % [key, path])


func _move(x: float, path: String) -> void:
	_camera.position.x = x
	for frame in 3:
		await process_frame
	_check_weather(path)


func _capture(label: String) -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var format := image.get_format()
	var linear := format in [Image.FORMAT_RGBAH, Image.FORMAT_RGBH]
	if linear:
		image.linear_to_srgb()
	_check(image.save_png(args[0].path_join(label + ".png")) == OK, "Could not capture " + label)
	print(label, " readback format=", format, " linear_to_srgb=", linear)


func _run() -> void:
	var hashes := {}
	for path in [SKY, ZONE, CLEAR, RAIN, SAND]:
		hashes[path] = FileAccess.get_sha256(path)
	_configuration.time_of_day = 11.0
	_configuration.day_length_seconds = 120.0
	_configuration.start_weather = load(CLEAR)
	var zone := (load(ZONE) as PackedScene).instantiate() as DynamicSkyWeatherZone
	zone.weather = load(RAIN)
	zone.falloff = 10.0
	root.add_child(zone)
	_camera = Camera3D.new()
	root.add_child(_camera)
	_camera.make_current()

	_launch({"weather": "", "time": 5.5, "lock_time": true}, 5.5, RAIN)
	await _move(30.0, CLEAR)
	await _capture("dawn_clear")
	await _move(0.0, RAIN)
	await _capture("dawn_rain")
	_check(is_equal_approx(_sky.time_of_day, 5.5), "Time lock advanced at dawn")

	# Final spawn can be placed by a sibling's ready callback after the sky enters.
	_launch({"weather": "", "lock_weather": true}, 11.0, CLEAR, 30.0)
	await _move(0.0, RAIN)
	await _move(30.0, RAIN)
	_check(_sky.time_of_day > 11.0, "Weather lock paused the scene clock")

	_launch({"lock_weather": true}, 11.0, CLEAR, 30.0)
	_camera.position.x = 15.0
	for frame in 3:
		await process_frame
	for x in [0.0, 30.0]:
		_camera.position.x = x
		await process_frame
		var weights: Dictionary = _sky.get_weather_snapshot_at(_camera.position).profile_weights
		_check(is_equal_approx(weights.get(load(RAIN), 0.0), 0.5) and
				is_equal_approx(weights.get(load(CLEAR), 0.0), 0.5), "Weather lock lost the boundary blend")

	var restart := {"time": 23.0, "weather": SAND, "lock_time": true, "lock_weather": true}
	for launch in 2:
		_launch(restart, 23.0, SAND)
		await _move(30.0, SAND)
		await _move(0.0, SAND)
		await _capture("night_sandstorm_%d" % launch)
		_check(is_equal_approx(_sky.time_of_day, 23.0), "Night lock advanced")

	_launch({"weather": RAIN}, 11.0, RAIN, 30.0)
	_launch({"time": 4.0}, 4.0, CLEAR, 30.0)
	_launch({"time": 21.0, "weather": SAND}, 21.0, SAND)
	await create_timer(5.2).timeout
	_check_weather(RAIN)
	_check(_sky.time_of_day > 21.0, "Preset paused the simulated clock")
	_launch({}, 11.0, CLEAR, 30.0)
	await _move(0.0, RAIN)
	await _move(30.0, CLEAR)
	_check(_sky.time_of_day > 11.0, "Ordinary launch inherited a lock")
	for path in hashes:
		_check(FileAccess.get_sha256(path) == hashes[path], "Changed saved resource %s" % path)
	_sky.free()
	_camera.free()
	zone.free()
	print("Kit Play clock, weather, region crossings, restart and ordinary launch ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)
