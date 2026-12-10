extends Node3D
## Mixes spatial weather beds and propagating thunder for the local listener.

const THUNDER_VOICE := preload("res://addons/dynamic_sky/audio/thunder_voice.tscn")
const CARDINAL_WEATHER_BEDS := preload("res://addons/dynamic_sky/audio/cardinal_weather_beds.tscn")
const WeatherAudioPortal := preload("res://addons/dynamic_sky/audio/weather_audio_portal.gd")
const WeatherState := preload("res://addons/dynamic_sky/weather/weather_state.gd")
const CardinalOcclusion := preload("res://addons/dynamic_sky/audio/cardinal_occlusion.gd")
const CardinalWeatherBeds := preload("res://addons/dynamic_sky/audio/cardinal_weather_beds.gd")
const WeatherAudioBuses := preload("res://addons/dynamic_sky/audio/weather_audio_buses.gd")
const SILENT_GAIN := 0.0001
const AUDIBLE_INTENSITY := 0.001
const RAY_SAMPLES: Array[float] = [0.0, -1.0, 1.0]
const BED_NAMES: Array[StringName] = [&"rain", &"snow", &"wind", &"dust"]
const LOOP_FIELDS: Array[StringName] = [
	&"rain", &"rain_sheltered", &"snow", &"snow_sheltered", &"wind", &"wind_sheltered",
	&"dust", &"dust_sheltered", &"close_rain", &"close_rain_sheltered", &"whistle", &"whistle_sheltered",
]

## Overrides where weather audio is sampled. Empty uses the viewport's audio listener or camera.
@export var listener_override: Node3D

## Optional clip replacements. Empty pickers keep the recordings in the Weather Audio scene.
@export var clips: DynamicSkyWeatherAudioClips:
	set(value):
		if clips == value:
			return
		if clips != null:
			clips.changed.disconnect(_refresh_clips)
		clips = value
		if clips != null:
			clips.changed.connect(_refresh_clips)
		_refresh_clips()
		_refresh_indoor_mix()

## Physics layers that can block outdoor sound. Zero bypasses geometry probes.
@export_flags_3d_physics var occlusion_mask: int = 1

## Enables the four directional Rain and Wind pairs and close Rain and whistle cues.
@export var use_cardinal_occlusion: bool = false:
	set(value):
		if use_cardinal_occlusion == value:
			return
		use_cardinal_occlusion = value
		_probe_remaining = 0.0
		_cardinal_mix_initialized = false

## Search distance in meters for the overhead and surrounding probes in the default mix.
@export_range(1.0, 100.0, 0.5, "suffix:m") var cover_probe_distance: float = 24.0

## Spacing of neighboring overhead and thunder rays. Larger values soften transitions at edges.
@export_range(0.1, 3.0, 0.05, "suffix:m") var cover_probe_spread: float = 0.55

## Real seconds between shelter samples in the default mix.
@export_range(0.05, 1.0, 0.01, "suffix:s") var cover_sample_interval: float = CardinalOcclusion.UPDATE_PERIOD

## Real seconds for weather and shelter changes to settle in the mix.
@export_range(0.05, 2.0, 0.01, "suffix:s") var mix_response_seconds: float = 0.32

## Wind speed in meters per second at which the wind layer reaches its authored volume.
@export_range(1.0, 60.0, 0.5, "suffix:m/s") var full_wind_speed: float = 12.0

## Sound propagation speed in meters per second. Used to delay thunder after a strike.
@export_range(200.0, 450.0, 1.0, "suffix:m/s") var speed_of_sound: float = 343.0

## Maximum distance from which thunder can be heard, in meters.
@export_range(50.0, 10000.0, 10.0, "or_greater", "suffix:m") var thunder_range: float = 6400.0

var enabled := true:
	set(value):
		if enabled == value:
			return
		enabled = value
		if _buses != null:
			_buses.set_enabled(value)
		if is_node_ready():
			set_physics_process(value)
			if not value:
				_stop_audio()

var master_gain_db := 0.0:
	set(value):
		master_gain_db = value
		if _buses != null:
			_buses.set_master_gain(value)
var rain_gain_db := 0.0:
	set(value):
		rain_gain_db = value
		_set_layer_gain(WeatherAudioBuses.Layer.RAIN, value)
var snow_gain_db := 0.0:
	set(value):
		snow_gain_db = value
		_set_layer_gain(WeatherAudioBuses.Layer.SNOW, value)
var wind_gain_db := 0.0:
	set(value):
		wind_gain_db = value
		_set_layer_gain(WeatherAudioBuses.Layer.WIND, value)
var dust_gain_db := 0.0:
	set(value):
		dust_gain_db = value
		_set_layer_gain(WeatherAudioBuses.Layer.DUST, value)
var whistle_gain_db := 0.0:
	set(value):
		whistle_gain_db = value
		_set_layer_gain(WeatherAudioBuses.Layer.WHISTLE, value)
var thunder_gain_db := 0.0:
	set(value):
		thunder_gain_db = value
		_set_layer_gain(WeatherAudioBuses.Layer.THUNDER, value)

var occlusion_enabled := true:
	set(value):
		if occlusion_enabled == value:
			return
		occlusion_enabled = value
		_probe_remaining = 0.0
		_listener_id = 0
		_refresh_indoor_mix()
var indoor_gain_db := 0.0:
	set(value):
		indoor_gain_db = value
		_refresh_indoor_mix()
var indoor_cutoff_hz := WeatherAudioBuses.FILTER_BYPASS_HZ:
	set(value):
		indoor_cutoff_hz = value
		_refresh_indoor_mix()
var cardinal_probe_distance := CardinalOcclusion.TRACE_DISTANCE
var cardinal_sample_interval := CardinalOcclusion.UPDATE_PERIOD


class PortalOpenings:
	var legacy: Vector2 = Vector2.ZERO
	var cardinal: Vector4 = Vector4.ZERO


var _wind: Vector2 = Vector2.ZERO
var _shelter_wind: Vector2 = Vector2.ZERO
var _source_wind_strength: float = 0.0
var _wind_gust: float = 1.0
var _intensity: Vector4 = Vector4.ZERO
var _mixed_intensity: Vector4 = Vector4.ZERO
var _cover: Vector2 = Vector2.ZERO
var _target_cover: Vector2 = Vector2.ZERO
var _cardinal_cover: Vector4 = Vector4.ZERO
var _target_cardinal_cover: Vector4 = Vector4.ZERO
var _rain_portal_openness: float = 0.0
var _target_rain_portal_openness: float = 0.0
var _close_rain_cover: float = 0.0
var _target_close_rain_cover: float = 0.0
var _cardinal_mix_initialized: bool = false
var _probe_remaining: float = 0.0
var _listener_id: int = 0
var _tree_generation: int = 0
var _underwater: bool = false
var _cardinal_sampler: CardinalOcclusion
var _cardinal_beds: CardinalWeatherBeds
var _buses: WeatherAudioBuses
var _beds: Array[CardinalWeatherBeds.Pair] = []
var _loop_cache: Dictionary[AudioStream, AudioStream] = {}
var _loop_clips: Dictionary[StringName, AudioStream] = {}
var _thunder_open: AudioStream
var _thunder_sheltered: AudioStream
var _baked_indoor_gain := 1.0
var _upwind_offset: Array[Vector3] = []
var _rng := RandomNumberGenerator.new()

@onready var _ambience: Node3D = $Ambience
@onready var _emitters: Array[Node3D] = [$Ambience/Rain, $Ambience/Snow, $Ambience/Wind, $Ambience/Dust]


func _enter_tree() -> void:
	_buses = WeatherAudioBuses.new(get_instance_id())
	_buses.set_enabled(enabled)
	_buses.set_master_gain(master_gain_db)
	var gains: Array[float] = [rain_gain_db, snow_gain_db, wind_gain_db, dust_gain_db, whistle_gain_db, thunder_gain_db]
	for index in gains.size():
		_buses.set_layer_gain(index, gains[index])
	_refresh_indoor_mix()
	_route_beds()
	_refresh_clips()
	set_physics_process(enabled)


func _ready() -> void:
	for emitter in _emitters:
		var bed := CardinalWeatherBeds.Pair.new(emitter, 0.0)
		bed.indoor_gain = _baked_indoor_gain
		_beds.append(bed)
		_upwind_offset.append(emitter.position)
	_route_beds()
	_refresh_clips()
	set_physics_process(enabled)


func _exit_tree() -> void:
	_stop_audio()
	_buses.release()
	_buses = null


func _route_beds() -> void:
	for index in _beds.size():
		_beds[index].route(_buses, index)
	if is_instance_valid(_cardinal_beds):
		_cardinal_beds.route_buses(_buses)


func _refresh_clips() -> void:
	if _buses == null:
		return
	var next_cache: Dictionary[AudioStream, AudioStream] = {}
	_loop_clips.clear()
	_thunder_open = null
	_thunder_sheltered = null
	if clips != null:
		for field in LOOP_FIELDS:
			var stream := clips.get(field) as AudioStream
			if stream == null:
				continue
			if not next_cache.has(stream):
				next_cache[stream] = _loop_cache[stream] if _loop_cache.has(stream) else _with_loop(stream, true)
			_loop_clips[field] = next_cache[stream]
		_thunder_open = _with_loop(clips.thunder, false)
		_thunder_sheltered = _thunder_open if clips.thunder_sheltered == null or clips.thunder_sheltered == clips.thunder else _with_loop(clips.thunder_sheltered, false)
	_loop_cache = next_cache
	for index in _beds.size():
		var name := BED_NAMES[index]
		var sheltered_name := StringName(String(name) + "_sheltered")
		_beds[index].set_clips(_loop_clips.get(name), _loop_clips.get(sheltered_name), clips != null)
	if is_instance_valid(_cardinal_beds):
		_cardinal_beds.set_clips(_loop_clips, clips != null)


func _with_loop(stream: AudioStream, loop: bool) -> AudioStream:
	if stream is AudioStreamWAV:
		if (stream.loop_mode != AudioStreamWAV.LOOP_DISABLED) != loop:
			var wave := stream.duplicate() as AudioStreamWAV
			wave.loop_mode = AudioStreamWAV.LOOP_FORWARD if loop else AudioStreamWAV.LOOP_DISABLED
			if loop:
				wave.loop_begin = 0
				wave.loop_end = roundi(wave.get_length() * wave.mix_rate)
			return wave
	elif stream != null and &"loop" in stream and bool(stream.get(&"loop")) != loop:
		var copy := stream.duplicate() as AudioStream
		copy.set(&"loop", loop)
		return copy
	return stream


func _set_layer_gain(layer: int, gain_db: float) -> void:
	if _buses != null:
		_buses.set_layer_gain(layer, gain_db)


func _refresh_indoor_mix() -> void:
	if _buses == null:
		return
	var active := occlusion_enabled and not _underwater
	var mix_gain := indoor_gain_db if active else 0.0
	# Shared replacement recordings still need their sheltered timbre underwater.
	var filter_active := active or (_underwater and clips != null)
	_buses.set_indoor_mix(mix_gain, indoor_cutoff_hz if filter_active else WeatherAudioBuses.FILTER_BYPASS_HZ)
	_baked_indoor_gain = db_to_linear(mix_gain)
	for bed in _beds:
		bed.indoor_gain = _baked_indoor_gain
	if is_instance_valid(_cardinal_beds):
		_cardinal_beds.set_baked_indoor_gain(_baked_indoor_gain)


func _stop_audio() -> void:
	_tree_generation += 1
	_listener_id = 0
	_mixed_intensity = Vector4.ZERO
	_cardinal_mix_initialized = false
	for bed in _beds:
		bed.stop()
	if is_instance_valid(_cardinal_beds):
		_cardinal_beds.stop_beds()
	for voice in get_children():
		if voice.scene_file_path != THUNDER_VOICE.resource_path:
			continue
		(voice.get_node(^"Open") as AudioStreamPlayer3D).stop()
		(voice.get_node(^"Sheltered") as AudioStreamPlayer3D).stop()
		voice.queue_free()


func _physics_process(delta: float) -> void:
	var listener := _get_listener()
	if listener == null:
		_listener_id = 0
		_mixed_intensity = Vector4.ZERO
		_cardinal_mix_initialized = false
		_update_beds()
		return

	var upwind := Vector3(-_wind.x, 0.0, -_wind.y).normalized()
	var shelter_upwind := Vector3(-_shelter_wind.x, 0.0, -_shelter_wind.y).normalized()
	_ambience.global_position = listener.global_position
	_emitters[2].position = _directional_position(_upwind_offset[2], upwind)
	_emitters[3].position = _directional_position(_upwind_offset[3], upwind)

	var new_listener := listener.get_instance_id() != _listener_id
	if _underwater:
		_target_cover = Vector2.ONE
		_target_cardinal_cover = Vector4.ONE
		_target_rain_portal_openness = 0.0
		_target_close_rain_cover = 1.0
	elif not occlusion_enabled:
		_target_cover = Vector2.ZERO
		_target_cardinal_cover = Vector4.ZERO
		_target_rain_portal_openness = 0.0
		_target_close_rain_cover = 0.0
	elif _intensity != Vector4.ZERO or _mixed_intensity.length_squared() > AUDIBLE_INTENSITY:
		_probe_remaining -= delta
		if _probe_remaining <= 0.0 or new_listener:
			_target_cover = _sample_cover(listener, shelter_upwind)
			var snap := new_listener or _mixed_intensity.is_zero_approx()
			if snap:
				_cover = _target_cover
			if use_cardinal_occlusion and (snap or not _cardinal_mix_initialized):
				_cardinal_cover = _target_cardinal_cover
				_rain_portal_openness = _target_rain_portal_openness
				_close_rain_cover = _target_close_rain_cover
				_cardinal_mix_initialized = true
			_probe_remaining = cardinal_sample_interval if use_cardinal_occlusion else cover_sample_interval
	else:
		_probe_remaining = 0.0
	_listener_id = listener.get_instance_id()

	var blend := minf(delta / maxf(mix_response_seconds, 0.001), 1.0)
	_cover = _cover.move_toward(_target_cover, blend)
	_mixed_intensity = _mixed_intensity.lerp(_intensity, blend)
	if use_cardinal_occlusion:
		_cardinal_cover = _cardinal_cover.lerp(_target_cardinal_cover, blend)
		_rain_portal_openness = lerpf(_rain_portal_openness, _target_rain_portal_openness, blend)
		_close_rain_cover = lerpf(_close_rain_cover, _target_close_rain_cover, blend)
	_update_beds(listener.get_viewport().is_audio_listener_3d())


## Sets rain, snow and dust intensity from zero to one, and horizontal wind velocity in m/s.
## The mean wind sets shelter direction when supplied. Gusts still drive the audible wind.
func apply_weather(
	rain: float, snow: float, dust: float, wind: Vector2, source_strength: float = -1.0, gust: float = 1.0,
	mean_wind: Vector2 = Vector2.INF,
) -> void:
	_wind = wind
	_shelter_wind = mean_wind if mean_wind.is_finite() else wind
	_source_wind_strength = clampf(source_strength, 0.0, 10.0) if source_strength >= 0.0 else WeatherState.source_wind_strength(wind)
	_wind_gust = maxf(gust, 0.0)
	_intensity = Vector4(
		clampf(rain, 0.0, 1.0),
		clampf(snow, 0.0, 1.0),
		clampf(wind.length() / maxf(full_wind_speed, 0.001), 0.0, 1.0),
		clampf(dust, 0.0, 1.0),
	)


## Forces the sheltered mix underwater without changing authored ray masks or mix settings.
## Delayed thunder uses the listener's underwater state when the sound arrives.
func set_underwater(underwater: bool) -> void:
	if _underwater == underwater:
		return
	_underwater = underwater
	_probe_remaining = 0.0
	_refresh_indoor_mix()
	if underwater:
		_target_cover = Vector2.ONE
		_cover = Vector2.ONE
		_target_cardinal_cover = Vector4.ONE
		_cardinal_cover = Vector4.ONE
		_target_rain_portal_openness = 0.0
		_rain_portal_openness = 0.0
		_target_close_rain_cover = 1.0
		_close_rain_cover = 1.0
	elif is_inside_tree():
		# Re-sample the current observer immediately on the next physics update.
		_listener_id = 0
	if is_node_ready() and enabled:
		var listener := _get_listener()
		_update_beds(listener != null and listener.get_viewport().is_audio_listener_3d())


## Runtime route used by the independent Radial Storm thunder bed.
func get_thunder_bus() -> StringName:
	return _buses.route(WeatherAudioBuses.Layer.THUNDER) if _buses != null else &"Master"


## Schedules a spatial thunder roll from a strike. Intensity is normalized from zero to one.
func play_thunder(world_position: Vector3, intensity: float = 1.0) -> void:
	if not enabled or not is_inside_tree() or intensity <= 0.0:
		return
	var listener := _get_listener()
	if listener == null:
		return
	var distance := listener.global_position.distance_to(world_position)
	if distance >= thunder_range:
		return
	var delay := distance / maxf(speed_of_sound, 1.0)
	var arrival := get_tree().create_timer(delay, false, true)
	arrival.timeout.connect(_play_arrived_thunder.bind(world_position, intensity, _tree_generation), CONNECT_ONE_SHOT)


func _get_listener() -> Node3D:
	if is_instance_valid(listener_override) and listener_override.is_inside_tree():
		if listener_override.get_world_3d() == get_world_3d():
			return listener_override
	var viewport := get_viewport()
	var listener := viewport.get_audio_listener_3d()
	if listener != null:
		return listener
	return viewport.get_camera_3d()


func _directional_position(authored_offset: Vector3, upwind: Vector3) -> Vector3:
	var horizontal_distance := Vector2(authored_offset.x, authored_offset.z).length()
	return upwind * horizontal_distance + Vector3.UP * authored_offset.y


func _sample_cover(listener: Node3D, upwind: Vector3) -> Vector2:
	if not occlusion_enabled or occlusion_mask == 0:
		_target_cardinal_cover = Vector4.ZERO
		_target_rain_portal_openness = 0.0
		_target_close_rain_cover = 0.0
		return Vector2.ZERO
	var origin := listener.global_position
	var exclude := _listener_colliders(listener)
	if _cardinal_sampler == null:
		_cardinal_sampler = CardinalOcclusion.new()
	var distance := cardinal_probe_distance if use_cardinal_occlusion else cover_probe_distance
	var openness := _cardinal_sampler.sample(get_world_3d().direct_space_state, origin, occlusion_mask, exclude, distance)
	var cover := Vector2(1.0 - openness.upward, 1.0 - openness.in_direction(upwind))
	if use_cardinal_occlusion:
		var openings := _sample_portal_openings(origin, upwind, exclude)
		_target_cardinal_cover = (Vector4.ONE - openness.cardinal - openings.cardinal).clamp(Vector4.ZERO, Vector4.ONE)
		_target_rain_portal_openness = minf(openings.legacy.x, 1.0)
		var global_openness := maxf(openness.global_open + openings.legacy.x, minf(openness.upward, 0.7))
		_target_close_rain_cover = 1.0 - minf(global_openness, 1.0)
		return (cover - openings.legacy).clamp(Vector2.ZERO, Vector2.ONE)
	# Keep narrow overhangs effective even when most of the hemisphere remains open.
	var roof := _blocked_fraction(origin, origin + Vector3.UP * cover_probe_distance, exclude)
	cover.x = maxf(cover.x, roof)
	cover.y = maxf(cover.y, roof * 0.5)
	if not cover.is_zero_approx():
		cover -= _sample_portal_openings(origin, upwind, exclude).legacy
	return cover.clamp(Vector2.ZERO, Vector2.ONE)


func _sample_portal_openings(origin: Vector3, upwind: Vector3, exclude: Array[RID]) -> PortalOpenings:
	var openings := PortalOpenings.new()
	var world := get_world_3d()
	for node in get_tree().get_nodes_in_group(WeatherAudioPortal.GROUP):
		var portal := node as WeatherAudioPortal
		if portal == null or portal.get_world_3d() != world:
			continue
		var offset := portal.global_position - origin
		var openness := portal.openness_at(offset.length())
		if openness.is_zero_approx():
			continue
		var heading := Vector3(offset.x, 0.0, offset.z).normalized()
		var upwind_openness := openness.y * maxf(upwind.dot(heading), 0.0)
		if not use_cardinal_occlusion and is_zero_approx(openness.x) and is_zero_approx(upwind_openness):
			continue
		if not offset.is_zero_approx():
			var query := PhysicsRayQueryParameters3D.create(portal.global_position, origin, occlusion_mask, exclude)
			query.hit_from_inside = true
			if not world.direct_space_state.intersect_ray(query).is_empty():
				continue
		openings.legacy += Vector2(openness.x, upwind_openness)
		if use_cardinal_occlusion:
			var projection := Vector4(heading.x, -heading.x, heading.z, -heading.z)
			openings.cardinal += openness.y * projection.max(Vector4.ZERO)
	return openings


func _blocked_fraction(from: Vector3, to: Vector3, exclude: Array[RID]) -> float:
	var direction := to - from
	if not occlusion_enabled or occlusion_mask == 0 or direction.length_squared() < 0.01:
		return 0.0
	var across := direction.cross(Vector3.UP).normalized()
	if across.is_zero_approx():
		across = Vector3.RIGHT
	var state := get_world_3d().direct_space_state
	var blocked := 0.0
	for sample in RAY_SAMPLES:
		var offset := across * (sample * cover_probe_spread)
		var query := PhysicsRayQueryParameters3D.create(from + offset, to + offset, occlusion_mask, exclude)
		query.hit_from_inside = true
		if not state.intersect_ray(query).is_empty():
			blocked += 1.0
	return blocked / RAY_SAMPLES.size()


func _listener_colliders(listener: Node3D) -> Array[RID]:
	var exclude: Array[RID] = []
	var ancestor: Node = listener
	while ancestor != null:
		if ancestor is CollisionObject3D:
			exclude.append(ancestor.get_rid())
		ancestor = ancestor.get_parent()
	return exclude


func _update_beds(centered_audio_enabled: bool = false) -> void:
	var basic_rain := _update_directional_and_center_beds(centered_audio_enabled)
	for index in _beds.size():
		var intensity := basic_rain if index == 0 else _mixed_intensity[index]
		var shelter := _cover.x if index < 2 else _cover.y
		var bed := _beds[index]
		var replaced_by_cardinal := use_cardinal_occlusion and (index == 0 or index == 2)
		var dry := intensity <= AUDIBLE_INTENSITY and _intensity[index] <= AUDIBLE_INTENSITY
		if _listener_id == 0 or replaced_by_cardinal or dry:
			bed.stop()
			continue
		bed.mix(intensity, shelter)
		if intensity > AUDIBLE_INTENSITY:
			bed.start_if_missing()


func _update_directional_and_center_beds(centered_audio_enabled: bool) -> float:
	var rain := _mixed_intensity.x
	var basic_close_rain := _loop_clips.has(&"rain") and _loop_clips.has(&"close_rain")
	var basic_whistle := _loop_clips.has(&"wind") and _loop_clips.has(&"whistle")
	if _listener_id == 0 or not (use_cardinal_occlusion or basic_close_rain or basic_whistle):
		if is_instance_valid(_cardinal_beds):
			_cardinal_beds.stop_beds()
		return rain
	if not is_instance_valid(_cardinal_beds):
		if maxf(rain, _mixed_intensity.z) <= AUDIBLE_INTENSITY:
			return rain
		_cardinal_beds = CARDINAL_WEATHER_BEDS.instantiate() as CardinalWeatherBeds
		add_child(_cardinal_beds)
		_cardinal_beds.route_buses(_buses)
		_cardinal_beds.set_clips(_loop_clips, clips != null)
		_cardinal_beds.set_baked_indoor_gain(_baked_indoor_gain)
		_cardinal_beds.global_basis = Basis.IDENTITY
	_cardinal_beds.global_position = _ambience.global_position
	if not use_cardinal_occlusion:
		return _cardinal_beds.apply_basic_center_mix(
			rain, _cover, centered_audio_enabled and basic_close_rain, centered_audio_enabled and basic_whistle,
			_source_wind_strength, _wind_gust,
		)
	var rain_cover := (_cardinal_cover - Vector4.ONE * _rain_portal_openness).max(Vector4.ZERO)
	_cardinal_beds.apply_mix(
		rain, _mixed_intensity.z, rain_cover, _cardinal_cover, _close_rain_cover, _wind,
		centered_audio_enabled, _source_wind_strength, _wind_gust,
	)
	return rain


func _play_arrived_thunder(world_position: Vector3, intensity: float, generation: int) -> void:
	if not enabled or not is_inside_tree() or generation != _tree_generation:
		return
	var listener := _get_listener()
	if listener == null or listener.global_position.distance_to(world_position) >= thunder_range:
		return
	# Raise the emitter and ray endpoint away from the struck ground surface.
	var source_position := world_position + Vector3.UP * 2.0
	var origin := listener.global_position
	var cover := 1.0 if _underwater else _blocked_fraction(origin, source_position, _listener_colliders(listener))
	var source := THUNDER_VOICE.instantiate() as Node3D
	add_child(source)
	source.global_position = source_position
	var open := source.get_node(^"Open") as AudioStreamPlayer3D
	var sheltered := source.get_node(^"Sheltered") as AudioStreamPlayer3D
	if _thunder_open != null:
		open.stream = _thunder_open
	if _thunder_sheltered != null:
		sheltered.stream = _thunder_sheltered
	var baked_sheltered := clips != null and open.stream != sheltered.stream
	open.bus = get_thunder_bus()
	sheltered.bus = _buses.route(WeatherAudioBuses.Layer.THUNDER, not baked_sheltered)
	var level := clampf(intensity, 0.0, 1.0)
	var pitch := _rng.randf_range(0.89, 1.10)
	open.max_distance = thunder_range
	sheltered.max_distance = thunder_range
	open.pitch_scale = pitch
	sheltered.pitch_scale = pitch
	open.volume_linear = maxf(open.volume_linear * level * (1.0 - cover), SILENT_GAIN)
	var gain := _baked_indoor_gain if baked_sheltered else 1.0
	sheltered.volume_linear = maxf(sheltered.volume_linear * gain * level * cover, SILENT_GAIN)
	open.finished.connect(_release_finished_thunder.bind(source), CONNECT_ONE_SHOT)
	sheltered.finished.connect(_release_finished_thunder.bind(source), CONNECT_ONE_SHOT)
	open.play()
	sheltered.play()


func _release_finished_thunder(source: Node3D) -> void:
	var open := source.get_node(^"Open") as AudioStreamPlayer3D
	var sheltered := source.get_node(^"Sheltered") as AudioStreamPlayer3D
	if not open.playing and not sheltered.playing:
		source.queue_free()
