@tool
class_name DynamicSkyWeatherSnow
extends Resource
## Snowfall and surface accumulation limit for a weather condition.

## Snow emission as a fraction of the saved snow emitter's maximum.
@export_range(0.0, 1.0, 0.01) var snow: float = 0.0:
	set(value):
		snow = clampf(value, 0.0, 1.0)
		emit_changed()

## Coverage this weather can build on a bare surface. Existing snow melts through temperature.
@export_range(0.0, 1.0, 0.01) var snow_coverage_limit: float = 1.0:
	set(value):
		snow_coverage_limit = clampf(value, 0.0, 1.0)
		emit_changed()
