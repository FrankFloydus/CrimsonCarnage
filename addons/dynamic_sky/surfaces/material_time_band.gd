@tool
class_name DynamicSkyMaterialTimeBand
extends Resource
## Art direction for one interval on the Dynamic Sky clock.

## Hour at which this band starts. A start later than the end wraps across midnight.
@export_range(0.0, 23.99, 0.01, "suffix:h") var start_hour: float = 6.0:
	set(value):
		start_hour = clampf(value, 0.0, 23.99)
		emit_changed()

## Hour at which this band ends. Use 24 for the end of the day.
@export_range(0.0, 24.0, 0.01, "suffix:h") var end_hour: float = 18.0:
	set(value):
		end_hour = clampf(value, 0.0, 24.0)
		emit_changed()

## Tint multiplied by the material's existing albedo and albedo texture.
@export_color_no_alpha var albedo_tint: Color = Color.WHITE:
	set(value):
		albedo_tint = value
		emit_changed()

## Amount added to the native roughness after its texture and scalar are sampled.
@export_range(-1.0, 1.0, 0.01) var roughness_offset: float = 0.0:
	set(value):
		roughness_offset = clampf(value, -1.0, 1.0)
		emit_changed()

## Amount added to the native metallic value after its texture is sampled.
@export_range(-1.0, 1.0, 0.01) var metallic_offset: float = 0.0:
	set(value):
		metallic_offset = clampf(value, -1.0, 1.0)
		emit_changed()

## Amount added to the native material's specular value.
@export_range(-1.0, 1.0, 0.01) var specular_offset: float = 0.0:
	set(value):
		specular_offset = clampf(value, -1.0, 1.0)
		emit_changed()

## Multiplies the material's authored emission. Zero turns it off during this band.
@export_range(0.0, 8.0, 0.01, "or_greater") var emission_scale: float = 1.0:
	set(value):
		emission_scale = maxf(value, 0.0)
		emit_changed()


func includes_hour(hour: float) -> bool:
	if start_hour <= end_hour:
		return hour >= start_hour and hour < end_hour
	return hour >= start_hour or hour < end_hour
