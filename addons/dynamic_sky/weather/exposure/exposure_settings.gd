@tool
class_name DynamicSkyExposureSettings
extends Resource
## Local observer response to cloud height, water surfaces, and weather exposure.

const NightStormSettings := preload("res://addons/dynamic_sky/weather/exposure/night_storm_settings.gd")

## Enables the local exposure rules on the component using this resource.
@export var enabled: bool = true
## Scales native fog extinction inside volumetric clouds. Zero disables local cloud fog.
@export_range(0.0, 1.0, 0.01) var cloud_interior_fog_strength: float = 0.06

@export_group("Exposure Bias")
## Daytime exposure offset in stops. One stop doubles the scene's exposure.
@export_range(-8.0, 8.0, 0.1, "suffix:EV") var exposure_bias_day: float = 0.0:
	set(value):
		exposure_bias_day = clampf(value, -8.0, 8.0)
		emit_changed()

## Exposure offset in stops when the sun is near the horizon at dawn or dusk.
@export_range(-8.0, 8.0, 0.1, "suffix:EV") var exposure_bias_dusk: float = 0.0:
	set(value):
		exposure_bias_dusk = clampf(value, -8.0, 8.0)
		emit_changed()

## Nighttime exposure offset in stops, blended in after sunset.
@export_range(-8.0, 8.0, 0.1, "suffix:EV") var exposure_bias_night: float = 0.0:
	set(value):
		exposure_bias_night = clampf(value, -8.0, 8.0)
		emit_changed()

## Adds this many stops to the time-of-day exposure as clouds become overcast.
@export_range(-8.0, 8.0, 0.1, "suffix:EV") var exposure_bias_cloudy: float = 0.0:
	set(value):
		exposure_bias_cloudy = clampf(value, -8.0, 8.0)
		emit_changed()

## Adds this many stops at high Fog Amount, including when a weather profile blends into fog.
@export_range(-8.0, 8.0, 0.1, "suffix:EV") var exposure_bias_foggy: float = 0.0:
	set(value):
		exposure_bias_foggy = clampf(value, -8.0, 8.0)
		emit_changed()

## Adds this many stops at high airborne dust concentration.
@export_range(-8.0, 8.0, 0.1, "suffix:EV") var exposure_bias_dusty: float = 0.0:
	set(value):
		exposure_bias_dusty = clampf(value, -8.0, 8.0)
		emit_changed()

@export_group("Nighttime Dust")
## Bounded auto exposure for heavy dust after sunset. An empty resource disables it.
## Authored camera and world exposure take precedence.
@export var dust_night_exposure: CameraAttributesPractical

@export_group("Nighttime Storm")
## Optional lighting and fallback camera exposure for heavy rain after sunset.
@export var night_storm: NightStormSettings

@export_group("Above Volumetric Clouds")
## Suppresses local weather within and above the volumetric cloud layer.
@export var above_clouds_enabled: bool = true
## Fraction of layer thickness at which above-cloud suppression begins.
@export_range(0.0, 1.0, 0.01) var suppression_start: float = 0.10
## Fraction of layer thickness at which the above-cloud multipliers apply fully.
@export_range(0.0, 1.0, 0.01) var suppression_end: float = 0.65
## Rain intensity remaining above the cloud layer.
@export_range(0.0, 1.0, 0.01) var rain_multiplier: float = 0.0
## Snow intensity remaining above the cloud layer.
@export_range(0.0, 1.0, 0.01) var snow_multiplier: float = 0.0
## Airborne dust remaining above the cloud layer.
@export_range(0.0, 1.0, 0.01) var dust_multiplier: float = 0.0
## Distance fog remaining above the cloud layer.
@export_range(0.0, 1.0, 0.01) var fog_multiplier: float = 0.0
## Visible and obscured thunderstorm event rates remaining above the cloud layer.
@export_range(0.0, 1.0, 0.01) var thunder_multiplier: float = 0.0
## Local observer wind remaining above the cloud layer.
@export_range(0.0, 1.0, 0.01) var wind_multiplier: float = 0.5

@export_group("Water Surfaces")
## Enables a constant global surface height. Higher local water regions take precedence.
@export var global_water_enabled: bool = false
## Absolute world Y of the global water plane, in meters.
@export_range(-1000000.0, 1000000.0, 0.1, "suffix:m") var global_water_level: float = 0.0
## Includes enabled Box and Sphere water regions in this World3D.
@export var local_water_regions_enabled: bool = true
## Clears lens droplets, frost, and heat while the observer is submerged.
@export var suppress_screen_underwater: bool = true
## Requests the muffled ambience route while submerged.
@export var force_underwater_audio_occlusion: bool = true
## Wets the lens when the camera emerges after the startup delay.
@export var wet_screen_on_emerge: bool = true
## Minimum runtime before an emerging observer wets the lens. This excludes startup teleports.
@export_range(0.0, 30.0, 0.1, "suffix:s") var emerging_runtime_delay_seconds: float = 1.0


## Blends the three time-of-day exposure offsets, then adds independent weather offsets.
func get_exposure_bias(sun_elevation: float, cloud_coverage: float, fog_amount: float, dust: float) -> float:
	var daylight := smoothstep(0.0, 0.35, sun_elevation)
	var night := 1.0 - smoothstep(-0.25, 0.0, sun_elevation)
	var twilight := 1.0 - daylight - night
	return (
		exposure_bias_day * daylight + exposure_bias_dusk * twilight + exposure_bias_night * night
		+ exposure_bias_cloudy * smoothstep(0.55, 1.0, cloud_coverage)
		+ exposure_bias_foggy * smoothstep(0.10, 1.0, fog_amount)
		+ exposure_bias_dusty * smoothstep(0.30, 1.0, dust)
	)
