shader_type spatial;

group_uniforms Ice;
uniform sampler2D ice_texture : source_color, hint_default_white, repeat_enable;
uniform vec4 ice_color : source_color = vec4(0.23, 0.51, 0.61, 1.0);
uniform vec4 frost_color : source_color = vec4(0.82, 0.91, 0.95, 1.0);
uniform float frost : hint_range(0.0, 1.0, 0.01) = 0.32;
uniform float grain_scale : hint_range(0.1, 25.0, 0.1) = 3.0;
uniform float material_roughness : hint_range(0.02, 0.65, 0.01) = 0.09;

void dread_surface(vec3 point, vec2 uv, inout vec3 albedo, inout vec3 normal_world,
		inout float roughness, inout float metallic, inout float specular, inout vec3 emission) {
	vec3 p = point * grain_scale;
	float grain = sin(p.x + sin(p.z * 1.8)) * cos(p.y + p.z + sin(p.x * 2.9));
	float mask = smoothstep(0.0, 1.0, frost + grain * frost * (1.0 - frost) * 2.0);
	albedo = texture(ice_texture, uv).rgb * mix(ice_color.rgb, frost_color.rgb, mask);
	roughness = mix(material_roughness, 0.78, mask);
	specular = 0.53;
}

#include "res://shaders/materials/surface_finish.gdshaderinc"
