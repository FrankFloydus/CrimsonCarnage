@tool
class_name DynamicSkyVolumetricCloudLayer
extends Resource
## A separate visible cloud volume using the sky's formation and erosion textures.

## Includes this volume in the visible Volumetric sky. It does not project ground shadows.
@export var enabled: bool = true:
	set(value):
		enabled = value
		emit_changed()

## Layer base in kilometers above the sky rig. Layers can sit above or below the main deck.
@export_range(0.1, 16.0, 0.05, "suffix:km") var base_km: float = 2.0:
	set(value):
		base_km = maxf(value, 0.1)
		emit_changed()

## Vertical thickness of this volume in kilometers.
@export_range(0.1, 6.0, 0.05, "suffix:km") var thickness_km: float = 0.55:
	set(value):
		thickness_km = maxf(value, 0.1)
		emit_changed()

## Horizontal size of this layer's formations relative to the main layer.
@export_range(0.1, 8.0, 0.05) var formation_scale: float = 1.15:
	set(value):
		formation_scale = maxf(value, 0.1)
		emit_changed()

## Extinction multiplier for this layer. Higher values make clouds more opaque.
@export_range(0.0, 4.0, 0.01) var extinction_scale: float = 0.60:
	set(value):
		extinction_scale = maxf(value, 0.0)
		emit_changed()

## Samples this layer at an offset along the repeating formation sequence.
@export_range(0.0, 1.0, 0.01) var formation_phase_offset: float = 0.28:
	set(value):
		formation_phase_offset = fposmod(value, 1.0)
		emit_changed()

## Multiplies the resolved weather coverage when on. Off uses this layer's coverage directly.
@export var inherit_weather_coverage: bool = true:
	set(value):
		inherit_weather_coverage = value
		emit_changed()

## Independent coverage or multiplier applied to the weather coverage, from clear to overcast.
@export_range(0.0, 1.0, 0.01) var coverage: float = 0.55:
	set(value):
		coverage = clampf(value, 0.0, 1.0)
		emit_changed()
