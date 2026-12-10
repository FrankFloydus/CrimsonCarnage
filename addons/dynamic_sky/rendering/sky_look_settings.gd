@tool
class_name DynamicSkyLookSettings
extends Resource
## Art direction for the sky, celestial lighting, and the weather fog palette.

@export_group("Sky")
## Brightness multiplier for the visible sky and clouds. One preserves their base intensity.
@export_range(0.0, 4.0, 0.01, "or_greater") var sky_intensity: float = 1.0:
	set(value):
		sky_intensity = maxf(value, 0.0)
		emit_changed()

## Contrast around middle gray in the visible sky and clouds. Above one deepens shadows and raises highlights.
@export_range(0.25, 3.0, 0.01) var sky_contrast: float = 1.0:
	set(value):
		sky_contrast = clampf(value, 0.25, 3.0)
		emit_changed()

## Color saturation of the visible sky, sky lighting and celestial lights. Zero produces grayscale.
@export_range(0.0, 2.0, 0.01) var saturation: float = 1.0:
	set(value):
		saturation = clampf(value, 0.0, 2.0)
		emit_changed()

@export_group("Skylight")
## Brightness of the captured sky used for ambient illumination and reflections.
@export_range(0.0, 4.0, 0.01, "or_greater") var skylight_energy: float = 1.0:
	set(value):
		skylight_energy = maxf(value, 0.0)
		emit_changed()

## Uses a fixed color for the direction below the horizon in the lighting capture.
@export var override_lower_hemisphere: bool = false:
	set(value):
		override_lower_hemisphere = value
		notify_property_list_changed()
		emit_changed()

## Color contributed from below the horizon. Black removes reflected light from below.
@export_color_no_alpha var lower_hemisphere_color: Color = Color.BLACK:
	set(value):
		lower_hemisphere_color = value
		emit_changed()

@export_group("Night")
## Brightness multiplier for the visible sky and celestial lighting after sunset.
@export_range(0.0, 4.0, 0.01, "or_greater") var night_brightness: float = 1.0:
	set(value):
		night_brightness = maxf(value, 0.0)
		emit_changed()

## Additional lighting-only multiplier after sunset. This changes scene illumination without changing the visible sky.
@export_range(0.0, 4.0, 0.01, "or_greater") var night_lighting_scale: float = 1.0:
	set(value):
		night_lighting_scale = maxf(value, 0.0)
		emit_changed()

## Amount added to Night Brightness as clouds become overcast. Negative values darken an overcast night.
@export_range(-1.0, 4.0, 0.01) var extra_cloudy_night_brightness: float = 0.0:
	set(value):
		extra_cloudy_night_brightness = clampf(value, -1.0, 4.0)
		emit_changed()

## Color of the atmospheric glow near the horizon on a clear night.
@export_color_no_alpha var night_sky_horizon: Color = Color(0.16, 0.24, 0.43):
	set(value):
		night_sky_horizon = value
		emit_changed()

## Color of the atmospheric glow overhead on a clear night.
@export_color_no_alpha var night_sky_zenith: Color = Color(0.115, 0.18, 0.34):
	set(value):
		night_sky_zenith = value
		emit_changed()

## Strength of the clear-night background glow, independent of the stars and the Moon.
@export_range(0.0, 4.0, 0.01, "or_greater") var night_sky_glow: float = 1.0:
	set(value):
		night_sky_glow = maxf(value, 0.0)
		emit_changed()

## Fraction of the background glow captured in ambient light and reflections.
@export_range(0.0, 1.0, 0.01) var night_sky_glow_lighting: float = 0.0:
	set(value):
		night_sky_glow_lighting = clampf(value, 0.0, 1.0)
		emit_changed()

@export_group("Fog")
## Brightness multiplier for the weather fog color. Fog density and visibility distance stay independent.
@export_range(0.0, 4.0, 0.01, "or_greater") var fog_brightness: float = 1.0:
	set(value):
		fog_brightness = maxf(value, 0.0)
		emit_changed()

## Multiplies the resolved fog color as clouds become overcast in daylight.
@export_range(0.0, 4.0, 0.01, "or_greater") var overcast_fog_brightness_day: float = 1.0:
	set(value):
		overcast_fog_brightness_day = maxf(value, 0.0)
		emit_changed()

## Multiplies the resolved fog color as clouds become overcast after sunset.
@export_range(0.0, 4.0, 0.01, "or_greater") var overcast_fog_brightness_night: float = 1.0:
	set(value):
		overcast_fog_brightness_night = maxf(value, 0.0)
		emit_changed()

## Blends the distance fog color toward grayscale as the weather profile's Fog Amount rises.
@export_range(0.0, 1.0, 0.01) var fog_desaturation: float = 0.0:
	set(value):
		fog_desaturation = clampf(value, 0.0, 1.0)
		emit_changed()

## Adds fog desaturation as the cloud layer becomes overcast.
@export_range(0.0, 1.0, 0.01) var overcast_fog_desaturation: float = 0.0:
	set(value):
		overcast_fog_desaturation = clampf(value, 0.0, 1.0)
		emit_changed()

## Optional tint multiplied over the weather fog color from 00:00 at the left through 24:00 at the right.
## White retains the base fog color. Use matching endpoints for a seamless midnight transition.
@export var ambient_fog_tint_by_hour: Gradient:
	set(value):
		if ambient_fog_tint_by_hour == value:
			return
		if ambient_fog_tint_by_hour != null:
			ambient_fog_tint_by_hour.changed.disconnect(emit_changed)
		ambient_fog_tint_by_hour = value
		if ambient_fog_tint_by_hour != null:
			ambient_fog_tint_by_hour.changed.connect(emit_changed)
		emit_changed()


## Returns the look inputs for the visible sky and lighting cubemap.
func get_shader_parameters(cloud_coverage: float) -> Dictionary[StringName, Variant]:
	var lower_color := lower_hemisphere_color
	lower_color.a = 1.0 if override_lower_hemisphere else 0.0
	return {
		&"sky_look_intensity": sky_intensity,
		&"sky_look_contrast": sky_contrast,
		&"sky_look_saturation": saturation,
		&"sky_look_night_brightness": _get_night_brightness(cloud_coverage),
		&"sky_look_night_lighting_scale": night_lighting_scale,
		&"sky_look_night_horizon": night_sky_horizon,
		&"sky_look_night_zenith": night_sky_zenith,
		&"sky_look_night_glow": night_sky_glow,
		&"sky_look_night_glow_lighting": night_sky_glow_lighting,
		&"sky_look_skylight_energy": skylight_energy,
		&"sky_look_lower_hemisphere": lower_color,
	}


func _validate_property(property: Dictionary) -> void:
	if property.name == &"lower_hemisphere_color" and not override_lower_hemisphere:
		property.usage &= ~PROPERTY_USAGE_EDITOR


## Returns the same night multiplier used for the lighting cubemap.
func get_lighting_brightness(sun_elevation: float, cloud_coverage: float) -> float:
	var night := 1.0 - smoothstep(-0.18, 0.12, sun_elevation)
	return lerpf(1.0, _get_night_brightness(cloud_coverage) * night_lighting_scale, night)


## Adjusts an authored celestial light color in linear light.
func get_lighting_color(color: Color) -> Color:
	return color if saturation == 1.0 else _adjust_saturation(color.srgb_to_linear(), saturation).linear_to_srgb()


## Grades the resolved weather fog palette before Environment and shader overrides.
func adjust_fog_color(
	color: Color, time_of_day: float, sun_elevation: float, cloud_coverage: float, fog_amount: float = 0.0,
) -> Color:
	var overcast := _get_overcast_weight(cloud_coverage)
	var daylight := smoothstep(-0.15, 0.27, sun_elevation)
	var overcast_brightness := lerpf(overcast_fog_brightness_night, overcast_fog_brightness_day, daylight)
	var brightness := fog_brightness * lerpf(1.0, overcast_brightness, overcast)
	var fog_saturation := 1.0 - fog_desaturation * clampf(fog_amount, 0.0, 1.0)
	fog_saturation *= 1.0 - overcast_fog_desaturation * overcast
	if brightness == 1.0 and fog_saturation == 1.0 and ambient_fog_tint_by_hour == null:
		return color
	var linear := color.srgb_to_linear()
	if ambient_fog_tint_by_hour != null:
		linear *= ambient_fog_tint_by_hour.sample(fposmod(time_of_day, 24.0) / 24.0).srgb_to_linear()
	linear = _adjust_saturation(linear, fog_saturation) * brightness
	linear.a = color.a
	return linear.linear_to_srgb()


func _get_night_brightness(cloud_coverage: float) -> float:
	return maxf(0.0, night_brightness + extra_cloudy_night_brightness * _get_overcast_weight(cloud_coverage))


func _get_overcast_weight(cloud_coverage: float) -> float:
	return smoothstep(0.55, 1.0, cloud_coverage)


func _adjust_saturation(color: Color, amount: float) -> Color:
	var luma := color.get_luminance()
	var saturated := Color(luma, luma, luma, color.a).lerp(color, amount)
	return Color(maxf(0.0, saturated.r), maxf(0.0, saturated.g), maxf(0.0, saturated.b), color.a)
