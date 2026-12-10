@tool
class_name DynamicSkyStartWeatherOverrides
extends DynamicSkyWeather
## Selected property values layered over the scene's starting preset.

const FIELDS: Array[StringName] = [
	&"cloud_coverage", &"daylight_cloud_transport", &"fog_density", &"fog_height_falloff",
	&"fog_start_distance", &"fog_amount", &"rain", &"snow", &"snow_coverage_limit", &"dust",
	&"wind", &"gustiness", &"lightning_rate", &"sheet_lightning_rate", &"temperature_offset",
	&"sky_modifier", &"rain_dust_wash",
]

## Select the properties this scene should override. Every other value comes from Start Weather.
@export_flags(
	"Cloud Coverage", "Daylight Cloud Transport", "Fog Density", "Fog Height Falloff",
	"Fog Start Distance", "Fog Amount", "Rain", "Snow", "Snow Coverage Limit", "Dust",
	"Wind", "Gustiness", "Lightning Rate", "Sheet Lightning Rate", "Temperature Offset",
	"Sky Modifier", "Rain Dust Wash"
) var override_fields: int = 0:
	set(value):
		override_fields = value
		notify_property_list_changed()
		emit_changed()


func initialize_from(profile: DynamicSkyWeather) -> void:
	for field in FIELDS:
		var value: Variant = profile.get(field)
		# Modifier targets can also be saved resources shared with the preset.
		if value is DynamicSkyModifier:
			value = value.duplicate_deep(Resource.DEEP_DUPLICATE_ALL)
		set(field, value)


func resolve(profile: DynamicSkyWeather) -> DynamicSkyWeather:
	if override_fields == 0:
		return profile
	var resolved := profile.duplicate() as DynamicSkyWeather
	for index in FIELDS.size():
		if override_fields & (1 << index):
			var field := FIELDS[index]
			var value: Variant = get(field)
			if value is DynamicSkyModifier:
				value = value.duplicate_deep(Resource.DEEP_DUPLICATE_ALL)
			resolved.set(field, value)
	return resolved


func _validate_property(property: Dictionary) -> void:
	super._validate_property(property)
	if property.name in MODULE_SLOTS:
		property.usage &= ~PROPERTY_USAGE_EDITOR
	var index := FIELDS.find(property.name)
	if index < 0:
		return
	if override_fields & (1 << index):
		property.usage |= PROPERTY_USAGE_EDITOR
	else:
		property.usage &= ~PROPERTY_USAGE_EDITOR
