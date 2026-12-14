shader_type spatial;

group_uniforms Water;
uniform vec4 deep_color : source_color = vec4(0.035, 0.19, 0.23, 1.0);
uniform vec4 crest_color : source_color = vec4(0.12, 0.42, 0.43, 1.0);
uniform float wave_length : hint_range(0.08, 12.0, 0.01) = 1.6;
uniform float wave_speed : hint_range(0.0, 4.0, 0.01) = 0.55;
uniform float wave_strength : hint_range(0.0, 0.6, 0.005) = 0.105;
uniform float material_roughness : hint_range(0.02, 0.8, 0.01) = 0.14;

void dread_surface(vec3 point, vec2 uv, inout vec3 albedo, inout vec3 normal_world,
		inout float roughness, inout float metallic, inout float specular, inout vec3 emission) {
	vec2 p = point.xz * (6.283185 / max(wave_length, 0.08));
	float t = TIME * wave_speed;
	vec2 h = vec2(sin(dot(p, vec2(0.85, 0.36)) + t), sin(dot(p, vec2(-0.74, 1.26)) - t * 1.43));
	h += 0.32 * sin(p.yx * 3.13 + t * 2.8 + h);
	vec3 tilt = vec3(h.x, 0.0, h.y);
	normal_world = normalize(normal_world + wave_strength * (tilt - dot(tilt, normal_world) * normal_world));
	albedo = mix(deep_color.rgb, crest_color.rgb, smoothstep(-1.9, 2.4, h.x + h.y));
	roughness = material_roughness;
	specular = 0.55;
}

#include "res://shaders/materials/surface_finish.gdshaderinc"
