#ifndef DYNAMIC_SKY_MATERIAL_TIME_STYLE
#define DYNAMIC_SKY_MATERIAL_TIME_STYLE

uniform vec3 dynamic_sky_material_style_tint = vec3(1.0);
// Roughness, metallic and specular offsets, then an emission multiplier.
uniform vec4 dynamic_sky_material_style_pbr = vec4(0.0, 0.0, 0.0, 1.0);

void dynamic_sky_apply_time_style(
	inout vec3 style_albedo, inout float style_roughness, inout float style_metallic,
	inout float style_specular, inout vec3 style_emission
) {
	style_albedo *= dynamic_sky_material_style_tint;
	if (dynamic_sky_material_style_pbr.x != 0.0) {
		style_roughness = clamp(style_roughness + dynamic_sky_material_style_pbr.x, 0.0, 1.0);
	}
	if (dynamic_sky_material_style_pbr.y != 0.0) {
		style_metallic = clamp(style_metallic + dynamic_sky_material_style_pbr.y, 0.0, 1.0);
	}
	if (dynamic_sky_material_style_pbr.z != 0.0) {
		style_specular = clamp(style_specular + dynamic_sky_material_style_pbr.z, 0.0, 1.0);
	}
	style_emission *= dynamic_sky_material_style_pbr.w;
}

#endif
