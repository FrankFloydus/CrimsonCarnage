extends Node3D
## Mixes centered weather layers and the four Cardinal Rain and Wind pairs.

const WeatherAudioBuses := preload("res://addons/dynamic_sky/audio/weather_audio_buses.gd")
const SILENT_GAIN := 0.0001
const AUDIBLE_INTENSITY := 0.001
const CLOSE_RAIN_FULL_GAIN := 0.09
const CLOSE_RAIN_SATURATION := 0.4
const SOURCE_WIND_LEAN_DIVISOR := 25.0
const WHISTLE_START_STRENGTH := 6.0
const WHISTLE_FULL_STRENGTH := 10.0
const WHISTLE_MAX_SOURCE_GAIN := 0.7
const WHISTLE_PITCH_OFFSET := -2.0
const SEMITONES_PER_OCTAVE := 12.0
const DIRECTIONS: Array[String] = ["East", "West", "South", "North"]

## Start phases of the east, west, south, and north Rain loops, as fractions of clip duration.
@export var rain_start_phases := Vector4(0.0, 0.25, 0.5, 0.75)

## Start phases of the east, west, south, and north Wind loops, as fractions of clip duration.
@export var wind_start_phases := Vector4(0.0, 0.25, 0.5, 0.75)


class Pair:
	var open
	var sheltered
	var gains: Vector2
	var phase: float
	var _saved_open: AudioStream
	var _saved_sheltered: AudioStream
	var _bypass_sheltered_filter := false
	var indoor_gain := 1.0
	var _buses: WeatherAudioBuses
	var _layer: int

	func _init(emitter: Node, start_phase: float) -> void:
		open = emitter.get_node(^"Open")
		sheltered = emitter.get_node(^"Sheltered")
		_saved_open = open.stream
		_saved_sheltered = sheltered.stream
		gains = Vector2(open.volume_linear, sheltered.volume_linear)
		phase = clampf(start_phase, 0.0, 0.99)

	func route(buses: WeatherAudioBuses, layer: int) -> void:
		_buses = buses
		_layer = layer
		open.bus = _buses.route(_layer)
		_route_sheltered()

	func set_clips(open_clip: AudioStream, sheltered_clip: AudioStream, configured: bool) -> void:
		var next_open := open_clip if open_clip != null else _saved_open
		var next_sheltered := sheltered_clip
		if next_sheltered == null:
			next_sheltered = open_clip if open_clip != null else _saved_sheltered
		_bypass_sheltered_filter = configured and next_open != next_sheltered
		_route_sheltered()
		var open_changed: bool = open.stream != next_open
		var sheltered_changed: bool = sheltered.stream != next_sheltered
		if not open_changed and not sheltered_changed:
			return
		var was_playing: bool = open.playing or sheltered.playing
		var position := _playback_phase() if open_changed else _playback_phase(open)
		if open_changed and not sheltered_changed:
			position = _playback_phase(sheltered)
		if open_changed:
			open.stream = next_open
		if sheltered_changed:
			sheltered.stream = next_sheltered
		if was_playing:
			_start_missing(position)

	func _route_sheltered() -> void:
		if _buses != null:
			# Distinct sheltered recordings already carry their own timbre.
			var bus := _buses.route(_layer, not _bypass_sheltered_filter)
			if sheltered.bus != bus:
				sheltered.bus = bus

	func update(level: float, cover: float, threshold: float = AUDIBLE_INTENSITY, gain_floor: float = SILENT_GAIN) -> void:
		if level <= threshold:
			stop()
			return
		mix(level, cover, gain_floor)
		start_if_missing()

	func mix(level: float, cover: float, gain_floor: float = SILENT_GAIN) -> void:
		open.volume_linear = maxf(level * (1.0 - cover) * gains.x, gain_floor)
		var sheltered_gain := gains.y * indoor_gain if _bypass_sheltered_filter else gains.y
		sheltered.volume_linear = maxf(level * cover * sheltered_gain, gain_floor)

	func start_if_missing() -> void:
		if not open.playing or not sheltered.playing:
			_start_missing(_playback_phase())

	func _start_missing(position: float) -> void:
		if not open.playing and open.stream != null:
			open.play(position * open.stream.get_length())
		if not sheltered.playing and sheltered.stream != null:
			sheltered.play(position * sheltered.stream.get_length())

	func _playback_phase(preferred = null) -> float:
		var player = preferred
		if player == null or not player.playing:
			player = open if open.playing else sheltered
		if not player.playing or player.stream == null:
			return phase
		var duration: float = player.stream.get_length()
		return fposmod(player.get_playback_position() / duration, 1.0) if duration > 0.0 else phase

	func stop() -> void:
		if open.playing:
			open.stop()
		if sheltered.playing:
			sheltered.stop()


var _rain: Array[Pair] = []
var _wind: Array[Pair] = []
var _close_rain: Pair
var _whistle: Pair
var _whistle_random := RandomNumberGenerator.new()


func _ready() -> void:
	_close_rain = Pair.new($CloseRain, 0.0)
	_whistle = Pair.new($WindWhistle, 0.0)
	for index in DIRECTIONS.size():
		var direction := DIRECTIONS[index]
		_rain.append(Pair.new(get_node("Rain" + direction), rain_start_phases[index]))
		_wind.append(Pair.new(get_node("Wind" + direction), wind_start_phases[index]))


## Shares the rig's Rain and Wind buses, with a separate bus for the centered whistle.
func route_buses(buses: WeatherAudioBuses) -> void:
	_close_rain.route(buses, WeatherAudioBuses.Layer.RAIN)
	_whistle.route(buses, WeatherAudioBuses.Layer.WHISTLE)
	for index in DIRECTIONS.size():
		_rain[index].route(buses, WeatherAudioBuses.Layer.RAIN)
		_wind[index].route(buses, WeatherAudioBuses.Layer.WIND)


## Applies replacement clips without recreating the directional emitters or their saved playback offsets.
func set_clips(streams: Dictionary[StringName, AudioStream], configured: bool) -> void:
	_close_rain.set_clips(streams.get(&"close_rain"), streams.get(&"close_rain_sheltered"), configured)
	_whistle.set_clips(streams.get(&"whistle"), streams.get(&"whistle_sheltered"), configured)
	for index in DIRECTIONS.size():
		_rain[index].set_clips(streams.get(&"rain"), streams.get(&"rain_sheltered"), configured)
		_wind[index].set_clips(streams.get(&"wind"), streams.get(&"wind_sheltered"), configured)


## Applies indoor gain to the same buses' distinct recordings without adding a second filter.
func set_baked_indoor_gain(gain: float) -> void:
	_close_rain.indoor_gain = gain
	_whistle.indoor_gain = gain
	for index in DIRECTIONS.size():
		_rain[index].indoor_gain = gain
		_wind[index].indoor_gain = gain


## Plays the optionally assigned close rain and whistle over the Basic weather beds.
func apply_basic_center_mix(
	rain: float, cover: Vector2, close_rain_enabled: bool, whistle_enabled: bool, source_wind_strength: float, gust: float,
) -> float:
	_stop_directional_beds()
	var close_rain := _close_rain_gain(rain) if close_rain_enabled else 0.0
	_close_rain.update(close_rain, cover.x)
	_update_whistle(source_wind_strength, gust, cover.y, whistle_enabled)
	return _rain_without_close(rain, close_rain)


func apply_mix(
	rain: float,
	wind: float,
	rain_cover: Vector4,
	wind_cover: Vector4,
	close_rain_cover: float,
	wind_velocity: Vector2,
	global_audio_enabled: bool,
	source_wind_strength: float,
	gust: float,
) -> void:
	var close_rain := _close_rain_gain(rain)
	_close_rain.update(close_rain if global_audio_enabled else 0.0, close_rain_cover)
	_update_whistle(source_wind_strength, gust, close_rain_cover, global_audio_enabled)
	var directional_rain := _rain_without_close(rain, close_rain)
	_mix_layer(_rain, directional_rain, rain_cover, Vector4.ONE * 0.5)
	# Normalize the four source-shaped directional gains to keep total power stable.
	var lean := -wind_velocity.normalized() * (source_wind_strength / SOURCE_WIND_LEAN_DIVISOR)
	var weights := (Vector4.ONE + Vector4(lean.x, -lean.x, lean.y, -lean.y)).normalized()
	_mix_layer(_wind, wind, wind_cover, weights)


func _close_rain_gain(rain: float) -> float:
	return CLOSE_RAIN_FULL_GAIN * minf(rain / CLOSE_RAIN_SATURATION, 1.0)


func _rain_without_close(rain: float, close_rain: float) -> float:
	return sqrt(maxf(rain * rain - close_rain * close_rain, 0.0))


func _update_whistle(source_wind_strength: float, gust: float, cover: float, enabled: bool) -> void:
	var strength := clampf(inverse_lerp(WHISTLE_START_STRENGTH, WHISTLE_FULL_STRENGTH, source_wind_strength), 0.0, 1.0)
	var level := WHISTLE_MAX_SOURCE_GAIN * strength * strength * gust
	if not enabled or level <= 0.0 or is_equal_approx(source_wind_strength, WHISTLE_START_STRENGTH):
		_whistle.stop()
		return
	if not _whistle.open.playing and not _whistle.sheltered.playing and _whistle.open.stream != null:
		var duration: float = _whistle.open.stream.get_length()
		if duration > 0.0:
			_whistle.phase = _whistle_random.randf_range(0.0, minf(15.0, duration * 0.99)) / duration
	var pitch := pow(2.0, gust - 1.0 + WHISTLE_PITCH_OFFSET / SEMITONES_PER_OCTAVE)
	_whistle.open.pitch_scale = pitch
	_whistle.sheltered.pitch_scale = pitch
	_whistle.update(level, cover, 0.0, 0.0000001)


func stop_beds() -> void:
	_close_rain.stop()
	_whistle.stop()
	_stop_directional_beds()


func _stop_directional_beds() -> void:
	for index in DIRECTIONS.size():
		_rain[index].stop()
		_wind[index].stop()


func _mix_layer(pairs: Array[Pair], intensity: float, cover: Vector4, weights: Vector4) -> void:
	for index in DIRECTIONS.size():
		pairs[index].update(intensity * weights[index], cover[index])
