@tool
class_name DynamicSkyWeatherWind
extends Resource
## Horizontal wind and local variation for a weather condition.

## Horizontal wind in meters per second along world X and Z.
@export var wind: Vector2 = Vector2.ZERO:
	set(value):
		wind = value
		emit_changed()

## Amount of local variation around the horizontal wind velocity.
@export_range(0.0, 1.0, 0.01) var gustiness: float = 0.0:
	set(value):
		gustiness = clampf(value, 0.0, 1.0)
		emit_changed()
