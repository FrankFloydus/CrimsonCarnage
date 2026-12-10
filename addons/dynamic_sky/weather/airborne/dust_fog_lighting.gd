@tool
class_name DynamicSkyDustFogLighting
extends Resource
## Supplies separate solar and lunar radiance curves for the height fog in dense dust.

const REFERENCE_DUST_TINT := Color(0.62, 0.53, 0.43)
const REFERENCE_SUN_ENERGY := 1.25
const REFERENCE_MOON_ENERGY := 0.0485

## Fog radiance from the Sun. The center is the horizon, with the highest elevation at the right.
@export var solar_scattering: Gradient:
	set(value):
		if solar_scattering == value:
			return
		_watch_gradient(solar_scattering, value)
		solar_scattering = value
		emit_changed()

## Fog radiance from a full Moon. The left edge is the horizon and the right edge is the zenith.
@export var lunar_scattering: Gradient:
	set(value):
		if lunar_scattering == value:
			return
		_watch_gradient(lunar_scattering, value)
		lunar_scattering = value
		emit_changed()

## Ambient fog color during darkness when the Moon contributes no light.
@export var night_ambient: Color = Color.BLACK:
	set(value):
		night_ambient = value
		emit_changed()


## Returns linear radiance so blending with the Environment fog preserves the authored light energy.
func sample_radiance(
	sun_elevation: float, moon_elevation: float, sun_energy: float, moon_energy: float, dust_tint: Color,
) -> Color:
	var night := 1.0 - smoothstep(-0.15, 0.0, sun_elevation)
	var radiance := night_ambient.srgb_to_linear() * night
	if solar_scattering != null:
		var solar := solar_scattering.sample(clampf(0.5 + 0.5 * sun_elevation, 0.0, 1.0))
		radiance += solar.srgb_to_linear() * (sun_energy / REFERENCE_SUN_ENERGY)
	if lunar_scattering != null and night > 0.0 and moon_elevation > 0.0:
		var lunar := lunar_scattering.sample(minf(moon_elevation, 1.0))
		radiance += lunar.srgb_to_linear() * (night * moon_energy / REFERENCE_MOON_ENERGY)

	var reference := REFERENCE_DUST_TINT.srgb_to_linear()
	radiance *= dust_tint.srgb_to_linear() / reference
	radiance.a = 1.0
	return radiance


func _watch_gradient(previous: Gradient, next: Gradient) -> void:
	if previous != null:
		previous.changed.disconnect(emit_changed)
	if next != null:
		next.changed.connect(emit_changed, CONNECT_REFERENCE_COUNTED)
