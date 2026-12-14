shader_type spatial;

group_uniforms Surface;
uniform sampler2D albedo_texture : source_color, hint_default_white, repeat_enable;
uniform vec4 material_tint : source_color = vec4(1.0, 1.0, 1.0, 1.0);
uniform float material_roughness : hint_range(0.0, 1.0, 0.01) = 0.72;
uniform float material_metalness : hint_range(0.0, 1.0, 0.01) = 0.0;
uniform float material_repeats : hint_range(0.01, 32.0, 0.01) = 1.0;

void dread_surface(vec3 point, vec2 uv, inout vec3 albedo, inout vec3 normal_world,
		inout float roughness, inout float metallic, inout float specular, inout vec3 emission) {
	albedo = texture(albedo_texture, uv * material_repeats).rgb * material_tint.rgb;
	roughness = material_roughness;
	metallic = material_metalness;
}

#include "res://shaders/materials/surface_finish.gdshaderinc"
