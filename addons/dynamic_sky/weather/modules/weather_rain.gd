@tool
class_name DynamicSkyWeatherRain
extends Resource
## Rain intensity for a weather condition.

## Rain emission as a fraction of the saved rain emitter's maximum.
@export_range(0.0, 1.0, 0.01) var rain: float = 0.0:
	set(value):
		rain = clampf(value, 0.0, 1.0)
		emit_changed()

@export_group("Surface Interaction", "rain_")
## Scales how quickly rain removes deposited dust. Zero preserves deposited dust while rain still wets the surface.
@export_range(0.0, 2.0, 0.01) var rain_dust_wash: float = 1.0:
	set(value):
		rain_dust_wash = clampf(value, 0.0, 2.0) if is_finite(value) else 1.0
		emit_changed()
