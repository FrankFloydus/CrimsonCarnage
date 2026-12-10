@tool
class_name DynamicSkyWeatherAudioClips
extends Resource
## Assigns optional recordings to the weather mix and its shelter routes.

@export_group("Rain and Snow")
## Loop for the rain bed in Basic and Cardinal modes. Empty uses the saved rain recording.
@export var rain: AudioStream:
	set(value):
		if rain != value:
			rain = value
			emit_changed()

## Optional covered rain recording. Empty follows a custom Rain clip through the indoor filter.
@export var rain_sheltered: AudioStream:
	set(value):
		if rain_sheltered != value:
			rain_sheltered = value
			emit_changed()

## Loop for our airborne snow bed. Empty uses the saved snow recording.
@export var snow: AudioStream:
	set(value):
		if snow != value:
			snow = value
			emit_changed()

## Optional covered snow recording. Empty follows a custom Snow clip through the indoor filter.
@export var snow_sheltered: AudioStream:
	set(value):
		if snow_sheltered != value:
			snow_sheltered = value
			emit_changed()


@export_group("Wind and Dust")
## Loop for the wind bed in Basic and Cardinal modes. Empty uses the saved recording for each mode.
@export var wind: AudioStream:
	set(value):
		if wind != value:
			wind = value
			emit_changed()

## Optional covered wind recording. Empty follows a custom Wind clip through the indoor filter.
@export var wind_sheltered: AudioStream:
	set(value):
		if wind_sheltered != value:
			wind_sheltered = value
			emit_changed()

## Loop for our windborne dust bed. Empty uses the saved dust recording.
@export var dust: AudioStream:
	set(value):
		if dust != value:
			dust = value
			emit_changed()

## Optional covered dust recording. Empty follows a custom Dust clip through the indoor filter.
@export var dust_sheltered: AudioStream:
	set(value):
		if dust_sheltered != value:
			dust_sheltered = value
			emit_changed()


@export_group("Close Rain and Wind Whistle")
## Loop for a centered rain cue. Basic requires a custom Rain clip. Cardinal defaults to its saved clip.
@export var close_rain: AudioStream:
	set(value):
		if close_rain != value:
			close_rain = value
			emit_changed()

## Optional covered close rain recording. Empty follows a custom Close Rain clip through the indoor filter.
@export var close_rain_sheltered: AudioStream:
	set(value):
		if close_rain_sheltered != value:
			close_rain_sheltered = value
			emit_changed()

## Loop for a centered wind whistle at higher wind speeds. Basic requires a custom Wind clip. Cardinal defaults to its saved clip.
@export var whistle: AudioStream:
	set(value):
		if whistle != value:
			whistle = value
			emit_changed()

## Optional covered whistle recording. Empty follows a custom Whistle through the indoor filter.
@export var whistle_sheltered: AudioStream:
	set(value):
		if whistle_sheltered != value:
			whistle_sheltered = value
			emit_changed()


@export_group("Lightning Strike")
## One-shot recording for a nearby lightning strike.
@export var thunder: AudioStream:
	set(value):
		if thunder != value:
			thunder = value
			emit_changed()

## Optional covered lightning-strike recording. Empty follows a custom Thunder clip through the indoor filter.
@export var thunder_sheltered: AudioStream:
	set(value):
		if thunder_sheltered != value:
			thunder_sheltered = value
			emit_changed()


func _init() -> void:
	resource_local_to_scene = true
