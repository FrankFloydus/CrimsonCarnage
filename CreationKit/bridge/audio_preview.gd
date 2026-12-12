extends SceneTree

const STATUS_PREFIX := "KIT_AUDIO "
const POLL_SECONDS := 0.065
const UPDATE_SECONDS := 0.2
const RIG_CHANNELS := [&"rain", &"snow", &"wind", &"dust", &"close_rain", &"whistle", &"thunder"]
const REVERB_FIELDS := ["predelay_msec", "predelay_feedback", "room_size", "damping", "spread", "hipass", "dry", "wet"]

var _directory: String
var _player: AudioStreamPlayer
var _command_id := 0
var _duration := 0.0
var _last_update := 0
var _bus := -1
var _filter: AudioEffectLowPassFilter
var _reverb: AudioEffectReverb
var _source_stream: AudioStream
var _descriptor: WorldSoundDescriptor
var _audition_set: AudioStreamRandomizer
var _audition_mode := false
var _loop := false
var _cutoff_hz := 20000.0
var _gain_db := 0.0


func _initialize() -> void:
	_open.call_deferred()


func _open() -> void:
	var args := OS.get_cmdline_user_args()
	if (args.size() != 2 and args.size() != 4) or not DirAccess.dir_exists_absolute(args[0]):
		_fail("Audio preview needs a session directory and a project resource.")
		return
	_directory = args[0]
	if AudioServer.get_driver_name() == "Dummy":
		_fail("Godot could not open the system audio output.")
		return
	var path := args[1]
	if not path.begins_with("res://") or not path.is_absolute_path() or path.simplify_path() != path or path.contains("\\"):
		_fail("Choose an audio resource inside the project.")
		return
	var stream := _load_stream(path)
	if stream == null:
		_fail("Godot could not load the recording. Check the clip, Sound Set, or Sound Descriptor source in this project.")
		return
	if stream is AudioStreamRandomizer and not _has_clips(stream):
		_fail("Add clips to the Sound Set before previewing it.")
		return
	var filter_arguments := args.slice(2)
	if args.size() == 4 and not _valid_filter(filter_arguments):
		_fail("Enter a valid audio preview cutoff and gain.")
		return
	var bus_name := StringName("Creation Kit Preview %d" % OS.get_process_id())
	AudioServer.add_bus()
	_bus = AudioServer.bus_count - 1
	AudioServer.set_bus_name(_bus, bus_name)
	AudioServer.set_bus_send(_bus, &"Weather" if AudioServer.get_bus_index(&"Weather") >= 0 else &"Master")
	_filter = AudioEffectLowPassFilter.new()
	AudioServer.add_bus_effect(_bus, _filter)
	_apply_filter(float(args[2]) if args.size() == 4 else 20000.0, float(args[3]) if args.size() == 4 else 0.0)
	_reverb = AudioEffectReverb.new()
	AudioServer.add_bus_effect(_bus, _reverb)
	AudioServer.set_bus_effect_enabled(_bus, 1, false)
	_player = AudioStreamPlayer.new()
	_player.bus = bus_name
	if _descriptor != null:
		_player.volume_db = _descriptor.gain_db
		_player.pitch_scale = _descriptor.pitch_scale
	_source_stream = stream
	_player.stream = stream.duplicate() as AudioStream if stream is AudioStreamWAV else stream
	_player.finished.connect(_finished)
	root.add_child(_player)
	var timer := Timer.new()
	timer.wait_time = POLL_SECONDS
	timer.timeout.connect(_poll)
	root.add_child(timer)
	timer.start()
	_poll()


func _load_stream(path: String) -> AudioStream:
	var separator := path.rfind("::")
	if separator < 0:
		if not ResourceLoader.exists(path):
			return null
		var source_resource := ResourceLoader.load(path)
		_descriptor = source_resource as WorldSoundDescriptor
		return _descriptor.stream if _descriptor != null else source_resource as AudioStream
	if ResourceLoader.exists(path, "AudioStream"):
		var embedded_stream := ResourceLoader.load(path, "AudioStream") as AudioStream
		if embedded_stream != null:
			return embedded_stream
	var channel := StringName(path.substr(separator + 2))
	var source := path.left(separator)
	if channel not in RIG_CHANNELS or not ResourceLoader.exists(source, "DynamicSkyWeatherAudioClips"):
		return null
	var clips := ResourceLoader.load(source, "DynamicSkyWeatherAudioClips")
	if clips == null or not clips.is_class("DynamicSkyWeatherAudioClips"):
		return null
	return clips.get(channel) as AudioStream


func _valid_filter(fields: PackedStringArray) -> bool:
	return fields.size() == 2 and fields[0].is_valid_float() and fields[1].is_valid_float() and \
			is_finite(float(fields[0])) and is_finite(float(fields[1]))


func _apply_filter(cutoff_hz: float, gain_db: float) -> void:
	_cutoff_hz = clampf(cutoff_hz, 20.0, 20000.0)
	_gain_db = clampf(gain_db, -80.0, 0.0)
	_filter.cutoff_hz = _cutoff_hz
	AudioServer.set_bus_effect_enabled(_bus, 0, _cutoff_hz < 20000.0)
	AudioServer.set_bus_volume_db(_bus, _gain_db)


func _apply_reverb(request: Variant) -> bool:
	if not request is Dictionary or not request.get("profile") is Dictionary or not request.get("loop") is bool:
		return false
	var values: Dictionary = request["profile"]
	var profile := WorldReverbProfile.new()
	for field in values:
		if field not in REVERB_FIELDS or not (values[field] is int or values[field] is float) or not is_finite(float(values[field])):
			return false
		profile.set(field, values[field])
	AudioServer.lock()
	for field in REVERB_FIELDS:
		_reverb.set(field, profile.get(field))
	AudioServer.unlock()
	var enabled := not values.is_empty()
	AudioServer.set_bus_effect_enabled(_bus, 1, enabled)
	var loop: bool = request["loop"]
	if _audition_mode != (enabled or loop) or _loop != loop:
		_audition_mode = enabled or loop
		_loop = loop
		_apply_loop()
	return true


func _apply_loop() -> void:
	# Override the playback parameter directly so the current compressed clip keeps playing.
	if _player.stream is AudioStreamOggVorbis or _player.stream is AudioStreamMP3:
		_player.set("parameters/looping", _loop if _audition_mode else null)
	elif _player.stream is AudioStreamWAV:
		var wav := _player.stream as AudioStreamWAV
		var source := _source_stream as AudioStreamWAV
		AudioServer.lock()
		wav.loop_begin = 0 if _audition_mode and _loop else source.loop_begin
		wav.loop_end = roundi(wav.get_length() * wav.mix_rate) if _audition_mode and _loop else source.loop_end
		wav.loop_mode = (AudioStreamWAV.LOOP_FORWARD if _loop else AudioStreamWAV.LOOP_DISABLED) if _audition_mode else source.loop_mode
		AudioServer.unlock()


func _repeatable_sound_set(source: AudioStreamRandomizer) -> AudioStreamRandomizer:
	var result := source.duplicate() as AudioStreamRandomizer
	for index in result.streams_count:
		var clip := result.get_stream(index)
		if clip is AudioStreamWAV and clip.loop_mode != AudioStreamWAV.LOOP_DISABLED:
			var wav := clip.duplicate() as AudioStreamWAV
			wav.loop_mode = AudioStreamWAV.LOOP_DISABLED
			result.set_stream(index, wav)
		elif (clip is AudioStreamOggVorbis or clip is AudioStreamMP3) and clip.get("loop"):
			var one_shot := clip.duplicate() as AudioStream
			one_shot.set("loop", false)
			result.set_stream(index, one_shot)
	return result


func _play() -> void:
	if _source_stream is AudioStreamRandomizer:
		if _audition_mode and _audition_set == null:
			_audition_set = _repeatable_sound_set(_source_stream)
		var stream: AudioStream = _audition_set if _audition_mode else _source_stream
		if _player.stream != stream:
			_player.stream = stream
	AudioServer.set_bus_mute(_bus, false)
	_player.play()
	_duration = _player.stream.get_length()
	_publish(_player.playing, 0.0)


func _has_clips(randomizer: AudioStreamRandomizer) -> bool:
	for index in randomizer.streams_count:
		if randomizer.get_stream(index) != null:
			return true
	return false


func _poll() -> void:
	var request := _directory.path_join("command-%d" % (_command_id + 1))
	while FileAccess.file_exists(request):
		var action := FileAccess.get_file_as_string(request)
		DirAccess.remove_absolute(request)
		_command_id += 1
		match action:
			"play":
				_play()
			"stop":
				_player.stop()
				AudioServer.set_bus_mute(_bus, true)
				_publish(false, 0.0)
			_:
				if action.begins_with("reverb "):
					if not _apply_reverb(JSON.parse_string(action.trim_prefix("reverb "))):
						_fail("The audio preview received invalid reverb parameters.")
						return
				elif action.begins_with("filter "):
					var fields := action.trim_prefix("filter ").split(" ", false)
					if not _valid_filter(fields):
						_fail("Enter a valid audio preview cutoff and gain.")
						return
					_apply_filter(float(fields[0]), float(fields[1]))
				else:
					_fail("The audio preview received an invalid command.")
					return
				_publish(_player.playing, _player.get_playback_position())
		request = _directory.path_join("command-%d" % (_command_id + 1))
	if _player.playing and Time.get_ticks_msec() - _last_update >= int(UPDATE_SECONDS * 1000):
		_publish(true, _player.get_playback_position())


func _finished() -> void:
	if _loop:
		_play()
	else:
		_publish(false, _duration)


func _publish(playing: bool, position: float) -> void:
	_last_update = Time.get_ticks_msec()
	print(STATUS_PREFIX + JSON.stringify({"id": _command_id, "playing": playing, "position": position, "duration": _duration,
			"cutoff_hz": _cutoff_hz, "gain_db": _gain_db}))


func _fail(message: String) -> void:
	print(STATUS_PREFIX + JSON.stringify({"error": message}))
	quit(1)
