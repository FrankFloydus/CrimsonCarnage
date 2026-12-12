extends SceneTree

const STATUS_PREFIX := "KIT_WEATHER_LAYER "
const POLL_SECONDS := 0.065
const UPDATE_MSEC := 200
const MAX_COMMAND_BYTES := 16384
const MAX_LAYER_NUMBER := 3.402823466e38
const SHELTER_MASK := 1 << 19
const AUDIO_SETTINGS := "res://addons/dynamic_sky/configuration/effects/weather_audio_settings.tres"
const CONDITIONS := ["wind", "rain", "snow", "dust"]
const NUMBER_FIELDS := ["start_at", "full_at", "gain_db", "covered_gain_db", "interval_min_seconds", "interval_max_seconds", "distance_m"]

var _directory: String
var _command_id := 0
var _last_update := 0
var _playing := false
var _conditions := Vector4(12.0, 0.0, 0.0, 0.0)
var _saved_layer: WorldWeatherSoundLayer
var _layer := WorldWeatherSoundLayer.new()
var _weather := DynamicSkyWeather.new()
var _rig: DynamicSky
var _audio: SkyWeatherAudioNative
var _manager: WorldAudioManager
var _roof: StaticBody3D


func _initialize() -> void:
	_open.call_deferred()


func _open() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or args.size() > 2 or not DirAccess.dir_exists_absolute(args[0]):
		_publish("The Weather Sound Layer simulator needs a session directory.")
		quit(1)
		return
	_directory = args[0]
	if AudioServer.get_driver_name() == "Dummy":
		_publish("Godot could not open the system audio output.")
		quit(1)
		return
	if args.size() == 2 and not args[1].is_empty():
		_saved_layer = _load_resource(args[1], "WorldWeatherSoundLayer") as WorldWeatherSoundLayer
		if _saved_layer == null:
			_publish("Godot could not load the saved Weather Sound Layer.")
			quit(1)
			return
	_install_rig()
	var timer := Timer.new()
	timer.wait_time = POLL_SECONDS
	timer.timeout.connect(_poll)
	root.add_child(timer)
	timer.start()
	_publish()
	_poll()


func _install_rig() -> void:
	_manager = root.get_node_or_null("GameAudio") as WorldAudioManager
	if _manager == null:
		_manager = WorldAudioManager.new()
		_manager.name = "GameAudio"
		root.add_child(_manager)
	root.audio_listener_enable_3d = true
	var listener := Camera3D.new()
	root.add_child(listener)
	listener.make_current()

	_rig = DynamicSky.new()
	_rig.audio_listener = listener
	_rig.start_weather = _weather
	var clips := DynamicSkyWeatherAudioClips.new()
	var layers: Array[Resource] = [_layer]
	clips.layers = layers
	_weather.audio_clips = clips

	# Supply the sky rig's required nodes without loading any scene or placing emitters.
	var world_environment := WorldEnvironment.new()
	world_environment.name = "WorldEnvironment"
	world_environment.environment = Environment.new()
	world_environment.environment.sky = Sky.new()
	var material := ShaderMaterial.new()
	material.shader = Shader.new()
	material.shader.code = "shader_type sky; void sky() { COLOR = vec3(0.0); }"
	world_environment.environment.sky.sky_material = material
	_rig.add_child(world_environment)
	for light_name in ["Sun", "Moon", "Lightning"]:
		var light := DirectionalLight3D.new()
		light.name = light_name
		_rig.add_child(light)

	_audio = SkyWeatherAudioNative.new()
	_audio.name = "WeatherAudio"
	var ambience := Node3D.new()
	ambience.name = "Ambience"
	_audio.add_child(ambience)
	_audio.enabled = false
	_rig.add_child(_audio)
	root.add_child(_rig)
	# The native rig registers the layer. The simulator supplies weather input instead of the sky clock.
	_rig.set_process(false)
	_audio.clips = null
	var settings := _load_resource(AUDIO_SETTINGS, "DynamicSkyWeatherAudioSettings") as DynamicSkyWeatherAudioSettings
	if settings != null:
		_audio.indoor_cutoff_hz = settings.indoor_cutoff_hz
	_audio.occlusion_enabled = true
	_audio.use_cardinal_occlusion = false
	_audio.occlusion_mask = SHELTER_MASK

	# The native weather occlusion sampler detects this roof in Sheltered mode.
	_roof = StaticBody3D.new()
	_roof.collision_layer = 0
	_roof.collision_mask = 0
	_roof.position.y = 2.0
	var collision := CollisionShape3D.new()
	var shape := BoxShape3D.new()
	shape.size = Vector3(80.0, 0.25, 80.0)
	collision.shape = shape
	_roof.add_child(collision)
	root.add_child(_roof)


func _load_resource(path: String, expected_type: String) -> Resource:
	if not path.begins_with("res://") or path.simplify_path() != path or path.contains("\\") or path.contains("::"):
		return null
	if not ResourceLoader.exists(path, expected_type):
		return null
	return ResourceLoader.load(path, expected_type)


func _is_number(value: Variant) -> bool:
	return (value is int or value is float) and is_finite(float(value))


func _apply(request: Dictionary, start: bool) -> String:
	if not request.get("values") is Dictionary or not request.get("conditions") is Dictionary:
		return "Weather Sound Layer draft and conditions are required."
	var values: Dictionary = request["values"]
	var conditions: Dictionary = request["conditions"]
	var driver: Variant = values.get("driver", _layer.driver)
	if not _is_number(driver) or float(driver) != floorf(float(driver)) or float(driver) < 0.0 or float(driver) > CONDITIONS.size():
		return "Choose a valid Weather driver."
	for field in NUMBER_FIELDS:
		if values.has(field) and (not _is_number(values[field]) or absf(float(values[field])) > MAX_LAYER_NUMBER):
			return "Enter finite values for the Weather Sound Layer settings."
	for field in CONDITIONS:
		if not _is_number(conditions.get(field)):
			return "Enter valid wind, rain, snow, and dust values."
	if not conditions.get("sheltered") is bool:
		return "Choose open air or shelter for the simulation."

	var sound: WorldSoundDescriptor
	var source: Variant = values.get("sound", "")
	if source is String:
		if not source.is_empty():
			sound = _load_resource(source, "WorldSoundDescriptor") as WorldSoundDescriptor
			if sound == null:
				return "Godot could not load the selected Sound Descriptor."
	elif source is Dictionary and source.get("embedded") == -1 and _saved_layer != null:
		sound = _saved_layer.sound
	else:
		return "Choose a Sound Descriptor available in this project."
	var has_recording := _has_recording(sound)
	if start and not has_recording:
		return "Choose a Sound Descriptor with an audio clip or Sound Set."

	if not has_recording:
		sound = null
	var register_layer := start or sound != _layer.sound
	_layer.sound = sound
	_layer.driver = int(driver)
	for field in NUMBER_FIELDS:
		if values.has(field):
			_layer.set(field, values[field])
	_conditions = Vector4(clampf(conditions.wind, 0.0, 1000.0), clampf(conditions.rain, 0.0, 1.0),
			clampf(conditions.snow, 0.0, 1.0), clampf(conditions.dust, 0.0, 1.0))
	_roof.collision_layer = SHELTER_MASK if conditions.sheltered else 0
	if start:
		_playing = true
		_audio.enabled = true
	if _playing:
		if register_layer:
			_rig.set_weather(_weather)
		_audio.apply_weather(_conditions.y, _conditions.z, _conditions.w, Vector2(_conditions.x, 0.0))
	return ""


func _has_recording(sound: WorldSoundDescriptor) -> bool:
	if sound == null or sound.stream == null:
		return false
	var randomizer := sound.stream as AudioStreamRandomizer
	if randomizer == null:
		return true
	for index in randomizer.streams_count:
		if randomizer.get_stream(index) != null:
			return true
	return false


func _poll() -> void:
	while true:
		var command := _directory.path_join("command-%d" % (_command_id + 1))
		if not FileAccess.file_exists(command):
			break
		_command_id += 1
		var file := FileAccess.open(command, FileAccess.READ)
		var request: Variant
		if file != null:
			if file.get_length() <= MAX_COMMAND_BYTES:
				request = JSON.parse_string(file.get_as_text())
			file.close()
		DirAccess.remove_absolute(command)
		if not request is Dictionary:
			_publish("The Weather Sound Layer simulator received an invalid command.")
			continue
		match request.get("action"):
			"play", "update":
				_publish(_apply(request, request["action"] == "play"))
			"stop", "quit":
				_playing = false
				_audio.enabled = false
				_publish()
				if request["action"] == "quit":
					quit()
					return
			_:
				_publish("The Weather Sound Layer simulator received an unknown action.")
	if _playing and Time.get_ticks_msec() - _last_update >= UPDATE_MSEC:
		_publish()


func _publish(error := "") -> void:
	_last_update = Time.get_ticks_msec()
	var driver_value := 1.0 if _layer.driver == 0 else _conditions[_layer.driver - 1]
	var strength := 1.0
	if _layer.driver != 0:
		strength = smoothstep(_layer.start_at, _layer.full_at, driver_value) if _layer.full_at > _layer.start_at else float(driver_value > _layer.start_at)
	var status := {"id": _command_id, "playing": _playing,
		"voices": _manager.get_active_sound_count() if _manager != null else 0,
		"driver_value": driver_value, "target_strength": strength if _playing and _layer.sound != null else 0.0,
		"source_available": _layer.sound != null,
		"loop": _layer.sound != null and _layer.sound.loop}
	if not error.is_empty():
		status["error"] = error
	print(STATUS_PREFIX + JSON.stringify(status))
