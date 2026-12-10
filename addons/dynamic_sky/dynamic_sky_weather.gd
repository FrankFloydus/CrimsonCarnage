@tool
class_name DynamicSkyWeather
extends Resource
## Editable targets for one weather condition, organized into optional weather modules.

const MODULE_SLOTS: Array[StringName] = [
	&"clouds", &"fog", &"rain_module", &"snow_module", &"dust_module", &"wind_module", &"lightning",
]
const LEGACY_MODULE_FIELDS: Array[StringName] = [
	&"cloud_coverage", &"daylight_cloud_transport", &"fog_density", &"fog_height_falloff",
	&"fog_start_distance", &"fog_amount", &"rain", &"snow", &"snow_coverage_limit",
	&"dust", &"wind", &"gustiness", &"lightning_rate", &"sheet_lightning_rate", &"rain_dust_wash",
]

@export_group("Base")
## Air-temperature change from the clear-condition cycle, in degrees Celsius.
@export_range(-70.0, 70.0, 0.1, "suffix:°C") var temperature_offset: float = 0.0:
	set(value):
		temperature_offset = clampf(value, -70.0, 70.0)
		emit_changed()

@export_group("Modules")
## Cloud coverage and daylight cloud lighting for this weather.
@export var clouds: DynamicSkyWeatherClouds:
	set(value):
		if clouds == value:
			return
		_watch_module(clouds, value)
		clouds = value
		_module_changed()

## Distance fog and normalized atmospheric fog for this weather.
@export var fog: DynamicSkyWeatherFog:
	set(value):
		if fog == value:
			return
		_watch_module(fog, value)
		fog = value
		_module_changed()

## Rainfall intensity for this weather.
@export var rain_module: DynamicSkyWeatherRain:
	set(value):
		if rain_module == value:
			return
		_watch_module(rain_module, value)
		rain_module = value
		_module_changed()

## Snowfall and surface accumulation for this weather.
@export var snow_module: DynamicSkyWeatherSnow:
	set(value):
		if snow_module == value:
			return
		_watch_module(snow_module, value)
		snow_module = value
		_module_changed()

## Airborne dust intensity for this weather.
@export var dust_module: DynamicSkyWeatherDust:
	set(value):
		if dust_module == value:
			return
		_watch_module(dust_module, value)
		dust_module = value
		_module_changed()

## Horizontal wind and gustiness for this weather.
@export var wind_module: DynamicSkyWeatherWind:
	set(value):
		if wind_module == value:
			return
		_watch_module(wind_module, value)
		wind_module = value
		_module_changed()

## Automatic lightning and distant cloud flashes for this weather.
@export var lightning: DynamicSkyWeatherLightning:
	set(value):
		if lightning == value:
			return
		_watch_module(lightning, value)
		lightning = value
		_module_changed()

@export_group("Advanced")
## Optional sky adjustments blended by this preset's global or local weather influence.
@export var sky_modifier: DynamicSkyModifier:
	set(value):
		if sky_modifier == value:
			return
		_watch_module(sky_modifier, value)
		sky_modifier = value
		_module_changed()

@export_group("")
## Accumulation limit for older presets that set a limit without enabling snowfall.
@export_storage var snow_coverage_without_module: float = 1.0:
	set(value):
		snow_coverage_without_module = clampf(value, 0.0, 1.0)
		if snow_module == null:
			emit_changed()

# Preserve legacy flat serialization input and direct property access.
## Cloud coverage, from a clear sky to a continuous cloud layer.
@export_range(0.0, 1.0, 0.01) var cloud_coverage: float = 0.0:
	get:
		return clouds.cloud_coverage if clouds != null else 0.0
	set(value):
		_set_module_field(&"clouds", &"cloud_coverage", DynamicSkyWeatherClouds, value)

## Blends in source-calibrated atmosphere scattering and material emission inside daylight volumetric clouds.
## Zero retains the sky material's ordinary cloud lighting. Camera exposure and scene lights remain authored separately.
@export_range(0.0, 1.0, 0.01) var daylight_cloud_transport: float = 0.0:
	get:
		return clouds.daylight_cloud_transport if clouds != null else 0.0
	set(value):
		_set_module_field(&"clouds", &"daylight_cloud_transport", DynamicSkyWeatherClouds, value)

## Exponential distance fog density. Zero disables distance fog.
@export_range(0.0, 0.1, 0.0001, "or_greater") var fog_density: float = 0.0:
	get:
		return fog.fog_density if fog != null else 0.0
	set(value):
		_set_module_field(&"fog", &"fog_density", DynamicSkyWeatherFog, value)

## Integrated fog's vertical extinction falloff in inverse meters. Zero gives uniform density with altitude.
## Used when the DynamicSky rig drives native height fog from this weather profile.
@export_range(0.0, 0.1, 0.000001, "or_greater", "suffix:m⁻¹") var fog_height_falloff: float = 0.0:
	get:
		return fog.fog_height_falloff if fog != null else 0.0
	set(value):
		_set_module_field(&"fog", &"fog_height_falloff", DynamicSkyWeatherFog, value)

## Fog-free distance along each camera ray, in meters, before native integrated fog begins.
## Used when the DynamicSky rig drives native height fog from this weather profile.
@export_range(0.0, 4000.0, 0.01, "or_greater", "suffix:m") var fog_start_distance: float = 0.0:
	get:
		return fog.fog_start_distance if fog != null else 0.0
	set(value):
		_set_module_field(&"fog", &"fog_start_distance", DynamicSkyWeatherFog, value)

## Normalized weather fog strength for atmospheric effects, from zero to source Fog 10.
## Independent of physical exponential fog density; it does not change distance visibility.
@export_range(0.0, 1.0, 0.01) var fog_amount: float = 0.0:
	get:
		return fog.fog_amount if fog != null else 0.0
	set(value):
		_set_module_field(&"fog", &"fog_amount", DynamicSkyWeatherFog, value)

## Rain emission as a fraction of the saved rain emitter's maximum.
@export_range(0.0, 1.0, 0.01) var rain: float = 0.0:
	get:
		return rain_module.rain if rain_module != null else 0.0
	set(value):
		_set_module_field(&"rain_module", &"rain", DynamicSkyWeatherRain, value)

## Multiplier for rain's removal of deposited dust.
@export_range(0.0, 2.0, 0.01) var rain_dust_wash: float = 1.0:
	get:
		return rain_module.rain_dust_wash if rain_module != null else 1.0
	set(value):
		_set_module_field(&"rain_module", &"rain_dust_wash", DynamicSkyWeatherRain, value, 1.0)

## Snow emission as a fraction of the saved snow emitter's maximum.
@export_range(0.0, 1.0, 0.01) var snow: float = 0.0:
	get:
		return snow_module.snow if snow_module != null else 0.0
	set(value):
		_set_module_field(&"snow_module", &"snow", DynamicSkyWeatherSnow, value)

## Coverage this weather can build on a bare surface. Existing snow melts through temperature.
@export_range(0.0, 1.0, 0.01) var snow_coverage_limit: float = 1.0:
	get:
		return snow_module.snow_coverage_limit if snow_module != null else snow_coverage_without_module
	set(value):
		if snow_module != null:
			snow_module.snow_coverage_limit = value
		else:
			snow_coverage_without_module = value

## Airborne dust concentration as a fraction of the dust emitter's maximum.
@export_range(0.0, 1.0, 0.01) var dust: float = 0.0:
	get:
		return dust_module.dust if dust_module != null else 0.0
	set(value):
		_set_module_field(&"dust_module", &"dust", DynamicSkyWeatherDust, value)

## Horizontal wind in meters per second along world X and Z.
@export var wind: Vector2 = Vector2.ZERO:
	get:
		return wind_module.wind if wind_module != null else Vector2.ZERO
	set(value):
		_set_module_field(&"wind_module", &"wind", DynamicSkyWeatherWind, value, Vector2.ZERO)

## Amount of local variation around the horizontal wind velocity.
@export_range(0.0, 1.0, 0.01) var gustiness: float = 0.0:
	get:
		return wind_module.gustiness if wind_module != null else 0.0
	set(value):
		_set_module_field(&"wind_module", &"gustiness", DynamicSkyWeatherWind, value)

## Mean number of automatic lightning events with a visible channel per real minute.
@export_range(0.0, 12.0, 0.1) var lightning_rate: float = 0.0:
	get:
		return lightning.lightning_rate if lightning != null else 0.0
	set(value):
		_set_module_field(&"lightning", &"lightning_rate", DynamicSkyWeatherLightning, value)

## Mean number of obscured cloud flashes with delayed thunder per real minute.
@export_range(0.0, 12.0, 0.1) var sheet_lightning_rate: float = 0.0:
	get:
		return lightning.sheet_lightning_rate if lightning != null else 0.0
	set(value):
		_set_module_field(&"lightning", &"sheet_lightning_rate", DynamicSkyWeatherLightning, value)


func _validate_property(property: Dictionary) -> void:
	var field: StringName = property.name
	if field in LEGACY_MODULE_FIELDS:
		property.usage &= ~(PROPERTY_USAGE_EDITOR | PROPERTY_USAGE_STORAGE)
	elif field in MODULE_SLOTS:
		# Legacy weather copies need independent editable module values.
		property.usage |= PROPERTY_USAGE_ALWAYS_DUPLICATE
		if get(field) == null:
			property.usage &= ~PROPERTY_USAGE_EDITOR
	elif field == &"sky_modifier" and sky_modifier == null:
		property.usage &= ~PROPERTY_USAGE_EDITOR


func _watch_module(previous: Resource, next: Resource) -> void:
	if previous != null:
		previous.changed.disconnect(emit_changed)
	if next != null:
		next.changed.connect(emit_changed)


func _module_changed() -> void:
	notify_property_list_changed()
	emit_changed()


func _set_module_field(
	slot: StringName, field: StringName, module_script: GDScript, value: Variant, fallback: Variant = 0.0,
) -> void:
	var module := get(slot) as Resource
	if module != null:
		module.set(field, value)
		return
	if value != fallback:
		module = module_script.new()
		module.set(field, value)
		if module.get(field) != fallback:
			if module is DynamicSkyWeatherSnow:
				module.snow_coverage_limit = snow_coverage_without_module
			set(slot, module)
			return
	emit_changed()


## Returns the effective channels used by weather transitions and zones.
func sample() -> Dictionary[StringName, Variant]:
	return {
		&"cloud_coverage": cloud_coverage,
		&"daylight_cloud_transport": daylight_cloud_transport,
		&"fog_density": fog_density,
		&"fog_height_falloff": fog_height_falloff,
		&"fog_start_distance": fog_start_distance,
		&"fog_amount": fog_amount,
		&"rain": rain,
		&"snow": snow,
		&"snow_coverage_limit": snow_coverage_limit,
		&"dust": dust,
		&"wind": wind,
		&"gustiness": gustiness,
		&"lightning_rate": lightning_rate,
		&"sheet_lightning_rate": sheet_lightning_rate,
		&"temperature_offset": temperature_offset,
		&"rain_dust_wash": rain_dust_wash,
	}
