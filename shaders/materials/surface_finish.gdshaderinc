#include "res://addons/dynamic_sky/surfaces/deposits/weather_deposits.gdshaderinc"

// Include after dread_surface. Use the geometric normal for deposition and
// the authored surface normal for lighting, so small ripples do not change slope.
void fragment() {
	vec3 point = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 facing = normalize(mat3(INV_VIEW_MATRIX) * NORMAL);
	vec3 shading = facing;
	vec3 color = vec3(1.0);
	vec3 glow = vec3(0.0);
	float roughness = 0.7;
	float metallic = 0.0;
	float specular = 0.4;
	dread_surface(point, UV, color, shading, roughness, metallic, specular, glow);
	ALBEDO = color;
	ROUGHNESS = roughness;
	METALLIC = metallic;
	SPECULAR = specular;
	EMISSION = glow;
	NORMAL = normalize(mat3(VIEW_MATRIX) * shading);
	AO = 1.0;
	vec4 coating = dynamic_sky_radial_weather_at(point, dynamic_sky_weather);
	APPLY_DYNAMIC_SKY_DEPOSITS(point, facing, coating);
}
