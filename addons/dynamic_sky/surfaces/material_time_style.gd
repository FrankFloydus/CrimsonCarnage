@tool
class_name DynamicSkyMaterialTimeStyle
extends Resource
## Adjusts a WeatherMaterial3D's base material during selected clock intervals.

## Enables the authored bands for the attached material.
@export var enabled: bool = true:
	set(value):
		enabled = value
		emit_changed()

## Time intervals in priority order. When intervals overlap, the last matching band wins.
@export var bands: Array[DynamicSkyMaterialTimeBand] = []:
	set(value):
		for band in bands:
			if band != null and band.changed.is_connected(emit_changed):
				band.changed.disconnect(emit_changed)
		bands = value.duplicate()
		for band in bands:
			if band != null and not band.changed.is_connected(emit_changed):
				band.changed.connect(emit_changed)
		emit_changed()


## Gets the active band at a clock hour, using the base material when nothing matches.
func band_at(hour: float) -> DynamicSkyMaterialTimeBand:
	if not enabled:
		return null
	hour = fposmod(hour, 24.0)
	for index in range(bands.size() - 1, -1, -1):
		var band := bands[index]
		if band != null and band.includes_hour(hour):
			return band
	return null


## Updates the material variant used by the active rig without changing the saved native material.
static func apply_to(source: Material, render_material: ShaderMaterial, hour: float) -> void:
	var style := source.get(&"time_of_day_style") as DynamicSkyMaterialTimeStyle
	var band := style.band_at(hour) if style != null else null
	var tint := Vector3.ONE
	var pbr := Vector4(0.0, 0.0, 0.0, 1.0)
	if band != null:
		var linear := band.albedo_tint.srgb_to_linear()
		tint = Vector3(linear.r, linear.g, linear.b)
		pbr = Vector4(band.roughness_offset, band.metallic_offset, band.specular_offset, band.emission_scale)
	if render_material.get_shader_parameter(&"dynamic_sky_material_style_tint") != tint:
		render_material.set_shader_parameter(&"dynamic_sky_material_style_tint", tint)
	if render_material.get_shader_parameter(&"dynamic_sky_material_style_pbr") != pbr:
		render_material.set_shader_parameter(&"dynamic_sky_material_style_pbr", pbr)
