@tool
class_name DynamicSkyWeatherLightning
extends Resource
## Automatic lightning strikes and obscured cloud flashes.

## Mean number of automatic lightning events with a visible channel per real minute.
@export_range(0.0, 12.0, 0.1) var lightning_rate: float = 0.0:
	set(value):
		lightning_rate = clampf(value, 0.0, 12.0)
		emit_changed()

## Mean number of obscured cloud flashes with delayed thunder per real minute.
@export_range(0.0, 12.0, 0.1) var sheet_lightning_rate: float = 0.0:
	set(value):
		sheet_lightning_rate = clampf(value, 0.0, 12.0)
		emit_changed()
