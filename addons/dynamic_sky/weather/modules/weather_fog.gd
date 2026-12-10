@tool
class_name DynamicSkyWeatherFog
extends Resource
## Physical distance fog and normalized atmospheric fog strength.

## Exponential distance fog density. Zero disables distance fog.
@export_range(0.0, 0.1, 0.0001, "or_greater") var fog_density: float = 0.0:
	set(value):
		fog_density = maxf(value, 0.0)
		emit_changed()

## Integrated fog's vertical extinction falloff in inverse meters. Zero gives uniform density with altitude.
## Used when the DynamicSky rig drives native height fog from this weather profile.
@export_range(0.0, 0.1, 0.000001, "or_greater", "suffix:m⁻¹") var fog_height_falloff: float = 0.0:
	set(value):
		fog_height_falloff = maxf(value, 0.0) if is_finite(value) else 0.0
		emit_changed()

## Fog-free distance along each camera ray, in meters, before native integrated fog begins.
## Used when the DynamicSky rig drives native height fog from this weather profile.
@export_range(0.0, 4000.0, 0.01, "or_greater", "suffix:m") var fog_start_distance: float = 0.0:
	set(value):
		fog_start_distance = maxf(value, 0.0) if is_finite(value) else 0.0
		emit_changed()

## Normalized weather fog strength for atmospheric effects, from zero to source Fog 10.
## Independent of physical exponential fog density; it does not change distance visibility.
@export_range(0.0, 1.0, 0.01) var fog_amount: float = 0.0:
	set(value):
		fog_amount = clampf(value, 0.0, 1.0)
		emit_changed()
