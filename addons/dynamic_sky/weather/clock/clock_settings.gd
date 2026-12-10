@tool
class_name DynamicSkyClockSettings
extends Resource
## Authoring settings for the simple solar path and its simulated clock.

## Uses these settings for simulated time and the simple solar path when enabled.
@export var enabled: bool = false:
	set(value):
		enabled = value
		emit_changed()

## Real time from dawn to dusk at normal speed. Zero pauses the clock during daylight.
@export_range(0.0, 3600.0, 1.0, "or_greater", "suffix:s") var day_length_seconds: float = 1800.0:
	set(value):
		day_length_seconds = maxf(value, 0.0) if is_finite(value) else 0.0
		emit_changed()

## Real time from dusk to dawn at normal speed. Zero pauses the clock during darkness.
@export_range(0.0, 3600.0, 1.0, "or_greater", "suffix:s") var night_length_seconds: float = 900.0:
	set(value):
		night_length_seconds = maxf(value, 0.0) if is_finite(value) else 0.0
		emit_changed()

## Civil hour when the simple sun rises. Dawn and dusk must have different hours.
@export_range(0.0, 24.0, 0.01, "suffix:h") var dawn_hour: float = 6.0:
	set(value):
		dawn_hour = clampf(value, 0.0, 24.0) if is_finite(value) else 6.0
		emit_changed()

## Civil hour when the simple sun sets. A dusk earlier than dawn ends daylight on the following day.
@export_range(0.0, 24.0, 0.01, "suffix:h") var dusk_hour: float = 18.0:
	set(value):
		dusk_hour = clampf(value, 0.0, 24.0) if is_finite(value) else 18.0
		emit_changed()

## Multiplier for simulated time and visible cloud drift. Zero pauses both.
@export_range(0.0, 20.0, 0.01, "or_greater", "suffix:×") var time_speed: float = 1.0:
	set(value):
		time_speed = maxf(value, 0.0) if is_finite(value) else 1.0
		emit_changed()
