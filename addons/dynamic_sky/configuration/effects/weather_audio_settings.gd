@tool
class_name DynamicSkyWeatherAudioSettings
extends Resource
## Authored spatial weather mix, cover sampling, and thunder propagation settings.

@export_group("Sound Effects")
## Enables the weather audio mix, including delayed strikes and distant storm thunder.
@export var enabled := true:
	set(value):
		if enabled != value:
			enabled = value
			emit_changed()

## Level of the whole weather mix in decibels. Zero keeps the authored levels.
@export_range(-80.0, 12.0, 0.5, "suffix:dB") var master_gain_db := 0.0:
	set(value):
		if master_gain_db != value:
			master_gain_db = value
			emit_changed()

## Level of Rain, including an active close rain layer.
@export_range(-80.0, 12.0, 0.5, "suffix:dB") var rain_gain_db := 0.0:
	set(value):
		if rain_gain_db != value:
			rain_gain_db = value
			emit_changed()

## Level of the Snow bed.
@export_range(-80.0, 12.0, 0.5, "suffix:dB") var snow_gain_db := 0.0:
	set(value):
		if snow_gain_db != value:
			snow_gain_db = value
			emit_changed()

## Level of the Wind bed in Basic and Cardinal modes.
@export_range(-80.0, 12.0, 0.5, "suffix:dB") var wind_gain_db := 0.0:
	set(value):
		if wind_gain_db != value:
			wind_gain_db = value
			emit_changed()

## Level of the windborne Dust bed.
@export_range(-80.0, 12.0, 0.5, "suffix:dB") var dust_gain_db := 0.0:
	set(value):
		if dust_gain_db != value:
			dust_gain_db = value
			emit_changed()

## Level of the separate Wind Whistle cue. Basic uses it when replacement Wind and Whistle clips are assigned.
@export_range(-80.0, 12.0, 0.5, "suffix:dB") var whistle_gain_db := 0.0:
	set(value):
		if whistle_gain_db != value:
			whistle_gain_db = value
			emit_changed()

## Level of delayed lightning strikes and distant Radial Storm thunder.
@export_range(-80.0, 12.0, 0.5, "suffix:dB") var thunder_gain_db := 0.0:
	set(value):
		if thunder_gain_db != value:
			thunder_gain_db = value
			emit_changed()

## Real seconds for weather and shelter changes to settle in the mix.
@export_range(0.05, 2.0, 0.01, "suffix:s") var mix_response_seconds: float = 0.32:
	set(value):
		mix_response_seconds = value
		emit_changed()

## Wind speed in meters per second at which the wind bed reaches its authored volume.
@export_range(1.0, 60.0, 0.5, "suffix:m/s") var full_wind_speed: float = 12.0:
	set(value):
		full_wind_speed = value
		emit_changed()

@export_group("Recordings")
## Audio clips for rain, wind, snow, dust, the near-listener layers, and lightning strikes.
## Empty uses the recordings saved on the weather audio component.
@export var clips: DynamicSkyWeatherAudioClips:
	set(value):
		if clips != value:
			clips = value
			emit_changed()

@export_group("Sound Occlusion")
## Lets colliders and audio portals blend between outdoor and sheltered recordings. Underwater muffling is independent.
@export var occlusion_enabled := true:
	set(value):
		if occlusion_enabled != value:
			occlusion_enabled = value
			emit_changed()

## Physics layers that can block outdoor sound. Zero bypasses geometry probes.
@export_flags_3d_physics var occlusion_mask: int = 1:
	set(value):
		occlusion_mask = value
		emit_changed()

## Gives Rain and Wind separate emitters facing four directions. Off uses the Basic mix.
@export var use_cardinal_occlusion: bool = false:
	set(value):
		use_cardinal_occlusion = value
		emit_changed()

## Extra attenuation of geometrically sheltered recordings. Zero keeps the authored sheltered levels.
@export_range(-36.0, 0.0, 0.5, "suffix:dB") var indoor_gain_db := 0.0:
	set(value):
		if indoor_gain_db != value:
			indoor_gain_db = value
			emit_changed()

## Low-pass cutoff for an outdoor clip reused under cover. Distinct sheltered clips in Clips keep their own timbre.
## Without a Clips resource this also supports the legacy extra sheltered filter. 20000 Hz bypasses it.
@export_range(80.0, 20000.0, 10.0, "suffix:Hz") var indoor_cutoff_hz := 20000.0:
	set(value):
		if indoor_cutoff_hz != value:
			indoor_cutoff_hz = value
			emit_changed()

## Spacing in meters between thunder occlusion rays and between the Basic mix's overhead rays.
@export_range(0.1, 3.0, 0.05, "suffix:m") var cover_probe_spread: float = 0.55:
	set(value):
		cover_probe_spread = value
		emit_changed()

@export_subgroup("Basic")
## Search distance in meters for the overhead and surrounding probes in the default mix.
@export_range(1.0, 100.0, 0.5, "suffix:m") var cover_probe_distance: float = 24.0:
	set(value):
		cover_probe_distance = value
		emit_changed()

## Real seconds between shelter samples in the Basic mix.
@export_range(0.05, 1.0, 0.01, "suffix:s") var cover_sample_interval: float = 0.55:
	set(value):
		cover_sample_interval = value
		emit_changed()

@export_subgroup("Cardinal")
## Search distance in meters for the directional shelter probes in Cardinal mode.
@export_range(1.0, 100.0, 0.5, "suffix:m") var cardinal_probe_distance := 45.0:
	set(value):
		cardinal_probe_distance = value
		emit_changed()

## Real seconds between directional shelter samples in Cardinal mode.
@export_range(0.05, 1.0, 0.01, "suffix:s") var cardinal_sample_interval := 0.55:
	set(value):
		cardinal_sample_interval = value
		emit_changed()

@export_group("Thunder")
## Sound propagation speed in meters per second. Used to delay thunder after a strike.
@export_range(200.0, 450.0, 1.0, "suffix:m/s") var speed_of_sound: float = 343.0:
	set(value):
		speed_of_sound = value
		emit_changed()

## Maximum distance from which thunder can be heard, in meters.
@export_range(50.0, 10000.0, 10.0, "or_greater", "suffix:m") var thunder_range: float = 6400.0:
	set(value):
		thunder_range = value
		emit_changed()


func _init() -> void:
	resource_local_to_scene = true
