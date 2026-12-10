@tool
class_name DynamicSkyPuddleDeposit
extends Resource
## Pattern and water response for pools that form on saturated surfaces.

@export_group("Water Maps")
## Optional grayscale pool placement map. High red-channel areas form pools first. Empty uses the procedural pattern.
@export var coverage_texture: Texture2D:
	set(value):
		coverage_texture = value
		emit_changed()

## Optional tangent normal map for fine water surface detail. Animated rain ripples are layered over it.
@export var normal_texture: Texture2D:
	set(value):
		normal_texture = value
		emit_changed()


@export_group("Appearance")
## Albedo multiplier in deep parts of a puddle. White retains the substrate color.
@export var tint: Color = Color(0.916, 0.916, 0.916, 1.0):
	set(value):
		tint = value
		emit_changed()

## Perceptual roughness of still water before rain ripple filtering.
@export_range(0.0, 1.0, 0.01) var roughness: float = 0.055:
	set(value):
		roughness = clampf(value, 0.0, 1.0)
		emit_changed()

## Dielectric water specular response. The default models water's approximate reflectance.
@export_range(0.0, 1.0, 0.01) var specular: float = 0.357:
	set(value):
		specular = clampf(value, 0.0, 1.0)
		emit_changed()

## Strength of the optional water normal texture.
@export_range(0.0, 2.0, 0.01) var normal_strength: float = 0.5:
	set(value):
		normal_strength = clampf(value, 0.0, 2.0)
		emit_changed()

## Texture repeats per meter for fine water normal detail.
@export_range(0.01, 12.0, 0.01, "suffix:repeats/m") var normal_scale: float = 2.0:
	set(value):
		normal_scale = clampf(value, 0.01, 12.0)
		emit_changed()

## Normal strength of animated rain ripple rings on the water.
@export_range(0.0, 2.0, 0.01) var ripple_strength: float = 1.0:
	set(value):
		ripple_strength = clampf(value, 0.0, 2.0)
		emit_changed()

## Spacing of procedural rain impacts across the puddle surface, in cells per meter.
@export_range(0.5, 12.0, 0.05, "suffix:cells/m") var ripple_scale: float = 6.0:
	set(value):
		ripple_scale = clampf(value, 0.5, 12.0)
		emit_changed()


@export_group("Coverage")
## Coverage multiplier for pools on saturated ground. Zero hides pools and leaves the wet film visible.
@export_range(0.0, 2.0, 0.01) var coverage_scale: float = 1.0:
	set(value):
		coverage_scale = clampf(value, 0.0, 2.0)
		emit_changed()

## Repeats per meter of the placement pattern or optional coverage map.
@export_range(0.01, 12.0, 0.01, "suffix:repeats/m") var pattern_scale: float = 1.20:
	set(value):
		pattern_scale = clampf(value, 0.01, 12.0)
		emit_changed()

## Minimum pattern value needed for a pool. A lower threshold opens more pools.
@export_range(0.0, 1.0, 0.01) var coverage_threshold: float = 0.60:
	set(value):
		coverage_threshold = clampf(value, 0.0, 1.0)
		emit_changed()

## Bias toward recesses based on the base material's occlusion.
@export_range(0.0, 1.0, 0.01) var cavity_bias: float = 0.22:
	set(value):
		cavity_bias = clampf(value, 0.0, 1.0)
		emit_changed()


## Returns the shader properties for the puddle slot.
func get_shader_parameters() -> Dictionary[StringName, Variant]:
	return {
		&"deposit_puddle_coverage": coverage_texture,
		&"deposit_puddle_normal": normal_texture,
		&"deposit_puddle_has_coverage": coverage_texture != null,
		&"deposit_puddle_has_normal": normal_texture != null,
		&"deposit_puddle_tint": tint,
		&"deposit_puddle_optics": Vector4(roughness, specular, normal_strength, normal_scale),
		&"deposit_puddle_placement": Vector4(pattern_scale, coverage_threshold, cavity_bias, coverage_scale),
		&"deposit_puddle_ripples": Vector2(ripple_strength, ripple_scale),
	}
