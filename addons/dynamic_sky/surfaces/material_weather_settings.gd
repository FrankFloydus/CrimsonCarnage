@tool
class_name DynamicSkyMaterialWeatherSettings
extends Resource
## Response shared by compatible custom shaders discovered by the DynamicSky root.

const DEFAULT_DEPOSIT_CATALOG = preload("res://addons/dynamic_sky/surfaces/deposits/deposit_catalog.tres")

## Automatically drives geometry whose shader includes the Dynamic Sky weather layer.
@export var enabled: bool = true:
	set(value):
		enabled = value
		emit_changed()

## Shared appearance of settled snow, dust, wet surfaces, and puddles for Weather Standard materials.
## Empty uses the stock catalog. Individual materials can replace any one of its four layers.
@export var deposit_catalog: DynamicSkyDepositCatalog:
	set(value):
		if deposit_catalog == value:
			return
		if deposit_catalog != null and deposit_catalog.changed.is_connected(emit_changed):
			deposit_catalog.changed.disconnect(emit_changed)
		deposit_catalog = value
		if deposit_catalog != null:
			deposit_catalog.changed.connect(emit_changed)
		emit_changed()

## Fraction of precipitation reaching automatically managed surfaces.
@export_range(0.0, 1.0, 0.01) var exposure: float = 1.0:
	set(value):
		exposure = clampf(value, 0.0, 1.0)
		emit_changed()

@export_group("Response Times")
## Seconds of full rain required to saturate a dry surface.
@export_range(0.1, 600.0, 0.1, "suffix:s") var wetting_seconds: float = 12.0:
	set(value):
		wetting_seconds = maxf(value, 0.1)
		emit_changed()

## Seconds required to dry a saturated surface in temperate clear weather.
@export_range(0.1, 1200.0, 0.1, "suffix:s") var drying_seconds: float = 65.0:
	set(value):
		drying_seconds = maxf(value, 0.1)
		emit_changed()

## How much temperature changes the drying rate. Zero removes the temperature multiplier.
@export_range(0.0, 1.0, 0.01) var drying_temperature_influence: float = 1.0:
	set(value):
		drying_temperature_influence = clampf(value, 0.0, 1.0)
		emit_changed()

## Drying speed multiplier in daylight with little cloud cover. Two dries twice as fast.
@export_range(0.0, 4.0, 0.05, "or_greater") var drying_speed_sunlit: float = 1.0:
	set(value):
		drying_speed_sunlit = maxf(value, 0.0)
		emit_changed()

## Drying speed multiplier at night or under overcast. Zero stops evaporation in those conditions.
@export_range(0.0, 4.0, 0.05, "or_greater") var drying_speed_shaded: float = 1.0:
	set(value):
		drying_speed_shaded = maxf(value, 0.0)
		emit_changed()

## Seconds of full snowfall required to cover a surface below freezing.
@export_range(0.1, 600.0, 0.1, "suffix:s") var snow_seconds: float = 22.0:
	set(value):
		snow_seconds = maxf(value, 0.1)
		emit_changed()

## Seconds for full snow cover to melt at eight degrees Celsius without rain.
@export_range(0.1, 1200.0, 0.1, "suffix:s") var thaw_seconds: float = 120.0:
	set(value):
		thaw_seconds = maxf(value, 0.1)
		emit_changed()

## Seconds of full dust intensity required to coat a surface.
@export_range(0.1, 600.0, 0.1, "suffix:s") var dust_seconds: float = 19.0:
	set(value):
		dust_seconds = maxf(value, 0.1)
		emit_changed()

## Seconds of full rain required to wash away a complete dust coating.
@export_range(0.1, 1200.0, 0.1, "suffix:s") var wash_seconds: float = 16.0:
	set(value):
		wash_seconds = maxf(value, 0.1)
		emit_changed()

## Seconds to clear a full dust coating after rain and airborne dust stop. Zero disables dry clearing.
@export_range(0.0, 1200.0, 0.1, "or_greater", "suffix:s") var clear_dust_seconds: float = 0.0:
	set(value):
		clear_dust_seconds = maxf(value, 0.0)
		emit_changed()

## Dry clearing speed multiplier with no wind. This only applies when Clear Dust Seconds is above zero.
@export_range(0.0, 4.0, 0.05, "or_greater") var dust_clear_speed_calm: float = 1.0:
	set(value):
		dust_clear_speed_calm = maxf(value, 0.0)
		emit_changed()

## Dry clearing speed multiplier at or above the configured wind speed. Rain still uses Wash Seconds.
@export_range(0.0, 4.0, 0.05, "or_greater") var dust_clear_speed_windy: float = 1.0:
	set(value):
		dust_clear_speed_windy = maxf(value, 0.0)
		emit_changed()

## Local wind in meters per second that reaches the full windy dust-clearing multiplier.
@export_range(0.1, 50.0, 0.1, "or_greater", "suffix:m/s") var dust_clear_windy_mps: float = 12.0:
	set(value):
		dust_clear_windy_mps = maxf(value, 0.1)
		emit_changed()

@export_group("Editor Preview")
## Simulated seconds of the selected weather shown in the 3D editor. Zero shows the initial coatings.
@export_range(0, 300, 1, "suffix:s") var preview_seconds: int = 30:
	set(value):
		preview_seconds = clampi(value, 0, 300)
		emit_changed()

## Starting coverage for the editor preview. X is wetness, Y is snow, and Z is dust, each from zero to one.
@export var preview_starting_coating: Vector3 = Vector3.ZERO:
	set(value):
		preview_starting_coating = value.clamp(Vector3.ZERO, Vector3.ONE)
		emit_changed()


## Returns the authored shared deposit appearance, with the stock catalog as fallback.
func get_deposit_catalog() -> DynamicSkyDepositCatalog:
	return deposit_catalog if deposit_catalog != null else DEFAULT_DEPOSIT_CATALOG


## Returns evaporation and dry dust clearing multipliers from local weather conditions.
func sample_rate_multipliers(sun_elevation: float, cloud_coverage: float, wind_speed: float) -> Vector2:
	var sunlight := smoothstep(0.0, 0.24, sun_elevation) * (1.0 - smoothstep(0.40, 0.70, cloud_coverage))
	var wind := clampf(wind_speed / dust_clear_windy_mps, 0.0, 1.0)
	return Vector2(lerpf(drying_speed_shaded, drying_speed_sunlit, sunlight), lerpf(dust_clear_speed_calm, dust_clear_speed_windy, wind))
