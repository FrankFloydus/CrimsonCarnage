@tool
class_name DynamicSkyWetSurfaceDeposit
extends Resource
## PBR controls for rainwater films and damp dust.

@export_group("Surface Maps")
## Optional color multiplier texture for variation in the thin wet film.
@export var albedo_texture: Texture2D:
	set(value):
		albedo_texture = value
		emit_changed()

## Optional tangent normal texture for the wet film.
@export var normal_texture: Texture2D:
	set(value):
		normal_texture = value
		emit_changed()

## Optional packed film map. Red scales occlusion, green scales film roughness, and blue scales substrate metallic.
@export var orm_texture: Texture2D:
	set(value):
		orm_texture = value
		emit_changed()


@export_group("Appearance")
## Albedo multiplier of a fully wet surface. White retains the dry color.
@export var tint: Color = Color(0.754, 0.754, 0.754, 1.0):
	set(value):
		tint = value
		emit_changed()

## Perceptual roughness limit for a fully wet surface. Smoother substrates retain their polish.
@export_range(0.0, 1.0, 0.01) var roughness: float = 0.22:
	set(value):
		roughness = clampf(value, 0.0, 1.0)
		emit_changed()

## Fraction of the substrate's metallic response retained under saturated wetness.
@export_range(0.0, 1.0, 0.01) var metallic_scale: float = 1.0:
	set(value):
		metallic_scale = clampf(value, 0.0, 1.0)
		emit_changed()

## Multiplier for the substrate's specular response under saturated wetness.
@export_range(0.0, 2.0, 0.01) var specular_scale: float = 1.0:
	set(value):
		specular_scale = clampf(value, 0.0, 2.0)
		emit_changed()

## Strength of the film map's red occlusion channel.
@export_range(0.0, 1.0, 0.01) var occlusion_strength: float = 1.0:
	set(value):
		occlusion_strength = clampf(value, 0.0, 1.0)
		emit_changed()

## Normal detail strength of the optional film map.
@export_range(0.0, 2.0, 0.01) var normal_strength: float = 0.35:
	set(value):
		normal_strength = clampf(value, 0.0, 2.0)
		emit_changed()

## World-space texture repeats per meter for the film maps.
@export_range(0.01, 12.0, 0.005, "suffix:repeats/m") var texture_scale: float = 1.0:
	set(value):
		texture_scale = clampf(value, 0.01, 12.0)
		emit_changed()

## Maximum clearcoat amount supplied by the film outside pools.
@export_range(0.0, 1.0, 0.01) var clearcoat: float = 0.30:
	set(value):
		clearcoat = clampf(value, 0.0, 1.0)
		emit_changed()

## Strength of small animated rain ripples on the film. Zero also removes live rain impact normals from the film.
@export_range(0.0, 2.0, 0.01) var ripple_strength: float = 0.10:
	set(value):
		ripple_strength = clampf(value, 0.0, 2.0)
		emit_changed()


@export_group("Coverage")
## Multiplier for the weather wetness on this substrate. Zero hides the film.
@export_range(0.0, 2.0, 0.01) var coverage_scale: float = 1.0:
	set(value):
		coverage_scale = clampf(value, 0.0, 2.0)
		emit_changed()

## Fraction of the horizontal wet-film coverage retained on a vertical wall.
@export_range(0.0, 1.0, 0.01) var wall_coverage: float = 0.37:
	set(value):
		wall_coverage = clampf(value, 0.0, 1.0)
		emit_changed()

## How much a thick, exposed dust coating absorbs surface water. Absorbed water darkens the coat without adding gloss, ripples, or pools. Zero leaves the wet-film and puddle controls in effect.
@export_range(0.0, 1.0, 0.01) var dust_water_absorption: float = 1.0:
	set(value):
		dust_water_absorption = clampf(value, 0.0, 1.0)
		emit_changed()


## Returns the shader properties for the wet surface slot.
func get_shader_parameters() -> Dictionary[StringName, Variant]:
	return {
		&"deposit_wet_albedo": albedo_texture,
		&"deposit_wet_normal": normal_texture,
		&"deposit_wet_orm": orm_texture,
		&"deposit_wet_has_maps": albedo_texture != null or normal_texture != null or orm_texture != null,
		&"deposit_wet_tint": tint,
		&"deposit_wet_optics": Vector4(roughness, metallic_scale, specular_scale, occlusion_strength),
		&"deposit_wet_geometry": Vector4(texture_scale, normal_strength, coverage_scale, wall_coverage),
		&"deposit_wet_finish": Vector2(clearcoat, ripple_strength),
		&"deposit_dust_water_absorption": dust_water_absorption,
	}
