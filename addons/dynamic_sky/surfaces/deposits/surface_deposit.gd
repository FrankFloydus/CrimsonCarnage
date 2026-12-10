@tool
class_name DynamicSkySurfaceDeposit
extends Resource
## PBR maps and coverage response for one solid weather coating.

@export_group("Surface Maps")
## Optional color texture for the deposit, projected in world space.
@export var albedo_texture: Texture2D:
	set(value):
		albedo_texture = value
		emit_changed()

## Optional tangent normal texture for surface detail on the deposit.
@export var normal_texture: Texture2D:
	set(value):
		normal_texture = value
		emit_changed()

## Optional packed map. Red is occlusion, green is roughness, and blue is metallic.
@export var orm_texture: Texture2D:
	set(value):
		orm_texture = value
		emit_changed()

## Optional grayscale relief map. High red-channel values receive the deposit first at patch edges.
@export var height_texture: Texture2D:
	set(value):
		height_texture = value
		emit_changed()


@export_group("Appearance")
## Multiplies the deposit albedo. When the albedo map is empty, the tint is the deposit color.
@export var tint: Color = Color.WHITE:
	set(value):
		tint = value
		emit_changed()

## Perceptual roughness. With an ORM map, this scales its green channel.
@export_range(0.0, 1.0, 0.01) var roughness: float = 1.0:
	set(value):
		roughness = clampf(value, 0.0, 1.0)
		emit_changed()

## Metallic response. With an ORM map, this scales its blue channel.
@export_range(0.0, 1.0, 0.01) var metallic: float = 0.0:
	set(value):
		metallic = clampf(value, 0.0, 1.0)
		emit_changed()

## Dielectric specular response of the layer. Zero removes dielectric specular.
@export_range(0.0, 1.0, 0.01) var specular: float = 0.35:
	set(value):
		specular = clampf(value, 0.0, 1.0)
		emit_changed()

## Strength of the red occlusion channel in the packed map.
@export_range(0.0, 1.0, 0.01) var occlusion_strength: float = 1.0:
	set(value):
		occlusion_strength = clampf(value, 0.0, 1.0)
		emit_changed()

## Normal-map relief strength. Zero shows a smooth coating.
@export_range(0.0, 2.0, 0.01) var normal_strength: float = 0.58:
	set(value):
		normal_strength = clampf(value, 0.0, 2.0)
		emit_changed()

## World-space texture repeats per meter for the coating maps.
@export_range(0.01, 12.0, 0.005, "suffix:repeats/m") var texture_scale: float = 0.625:
	set(value):
		texture_scale = clampf(value, 0.01, 12.0)
		emit_changed()


@export_group("Coverage")
## Repeats per meter of the larger patch pattern. Higher values make smaller deposits.
@export_range(0.01, 12.0, 0.005, "suffix:repeats/m") var pattern_scale: float = 0.61:
	set(value):
		pattern_scale = clampf(value, 0.01, 12.0)
		emit_changed()

## Multiplier for settling coverage. Zero hides this layer.
@export_range(0.0, 2.0, 0.01) var coverage_scale: float = 1.0:
	set(value):
		coverage_scale = clampf(value, 0.0, 2.0)
		emit_changed()

## How strongly the Height Texture shifts partial coverage toward raised areas. Zero ignores it.
@export_range(0.0, 1.0, 0.01) var height_influence: float = 0.20:
	set(value):
		height_influence = clampf(value, 0.0, 1.0)
		emit_changed()


## Returns the shader properties for a solid deposit slot.
func get_shader_parameters(prefix: String) -> Dictionary[StringName, Variant]:
	return {
		StringName(prefix + "_albedo"): albedo_texture,
		StringName(prefix + "_normal"): normal_texture,
		StringName(prefix + "_orm"): orm_texture,
		StringName(prefix + "_height"): height_texture,
		StringName(prefix + "_has_maps"): albedo_texture != null or normal_texture != null or orm_texture != null,
		StringName(prefix + "_tint"): tint,
		StringName(prefix + "_optics"): Vector4(roughness, metallic, specular, occlusion_strength),
		StringName(prefix + "_geometry"): Vector4(texture_scale, normal_strength, pattern_scale, coverage_scale),
		StringName(prefix + "_height_influence"): height_influence if height_texture != null else 0.0,
	}
