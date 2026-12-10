@tool
class_name DynamicSkyParticleSettings
extends Resource
## Shared visibility limits for weather particles across the rain, snow, dust, and debris emitters.

## Shows the particle emitters. Sky, fog, audio, and material accumulation remain driven by the weather.
@export var enabled := true:
	set(value):
		enabled = value
		notify_property_list_changed()
		emit_changed()

## Distance at which airborne particles become invisible. Zero uses each emitter's native range.
@export_range(0.0, 100.0, 0.1, "or_greater", "suffix:m") var maximum_distance := 0.0:
	set(value):
		maximum_distance = maxf(value, 0.0)
		notify_property_list_changed()
		emit_changed()

## Length of the soft fade before Maximum Distance. Zero gives a hard cutoff.
@export_range(0.0, 25.0, 0.1, "or_greater", "suffix:m") var fade_distance := 3.0:
	set(value):
		fade_distance = maxf(value, 0.0)
		emit_changed()


func _validate_property(property: Dictionary) -> void:
	if (
		(property.name == &"maximum_distance" and not enabled)
		or (property.name == &"fade_distance" and (not enabled or maximum_distance == 0.0))
	):
		property.usage &= ~PROPERTY_USAGE_EDITOR


## Returns the start/end radii for the optional shared draw-distance fade.
func get_distance_range() -> Vector2:
	return Vector2(maxf(maximum_distance - fade_distance, 0.0), maximum_distance)
