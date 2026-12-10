@tool
class_name DynamicSkyWeatherDust
extends Resource
## Airborne dust intensity for a weather condition.

## Airborne dust concentration as a fraction of the dust emitter's maximum.
@export_range(0.0, 1.0, 0.01) var dust: float = 0.0:
	set(value):
		dust = clampf(value, 0.0, 1.0)
		emit_changed()
