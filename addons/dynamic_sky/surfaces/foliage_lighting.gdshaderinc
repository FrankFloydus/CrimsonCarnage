#ifndef CRIMSON_FOLIAGE_LIGHTING_INCLUDED
#define CRIMSON_FOLIAGE_LIGHTING_INCLUDED

uniform float vegetation_soft_rolloff : hint_range(0.0, 10.0, 0.01) = 5.0;
uniform float vegetation_soft_strength : hint_range(0.0, 1.0, 0.01) = 1.0;
uniform float vegetation_direct_strength : hint_range(0.0, 1.0, 0.01) = 1.0;
uniform float vegetation_specular_strength : hint_range(0.0, 1.0, 0.01) = 0.0;
uniform bool vegetation_has_soft_mask = false;
uniform sampler2D vegetation_soft_mask : source_color, hint_default_white, filter_linear_mipmap, repeat_disable;

varying vec3 vegetation_transmission_mask;
varying float vegetation_material_specular;

vec3 vegetation_mask_triplanar(vec3 position, vec3 weights, vec2 rotation) {
	mat2 transform = mat2(vec2(rotation.x, rotation.y), vec2(-rotation.y, rotation.x));
	vec2 xy = transform * (position.xy - vec2(0.5)) + vec2(0.5);
	vec2 xz = transform * (position.xz - vec2(0.5)) + vec2(0.5);
	vec2 zy = transform * (position.zy * vec2(-1.0, 1.0) - vec2(0.5)) + vec2(0.5);
	return texture(vegetation_soft_mask, xy).rgb * weights.z +
			texture(vegetation_soft_mask, xz).rgb * weights.y +
			texture(vegetation_soft_mask, zy).rgb * weights.x;
}

float vegetation_soft_response(float normal_light) {
	float diffuse_fill = smoothstep(-vegetation_soft_rolloff, 1.0, normal_light);
	float front_lobe = smoothstep(0.0, 1.0, normal_light);
	return max(diffuse_fill - front_lobe, 0.0);
}

vec3 vegetation_specular_response(vec3 normal, vec3 light_direction, vec3 view_direction,
		float normal_light, float surface_roughness, vec3 base_reflectance) {
	vec3 half_sum = light_direction + view_direction;
	vec3 halfway = half_sum * inversesqrt(max(dot(half_sum, half_sum), 1e-8));
	float normal_view = max(dot(normal, view_direction), 1e-4);
	float normal_half = max(dot(normal, halfway), 0.0);
	float view_half = clamp(dot(view_direction, halfway), 0.0, 1.0);
	float alpha = max(surface_roughness * surface_roughness, 0.0025);
	float alpha_squared = alpha * alpha;
	float d = normal_half * normal_half * (alpha_squared - 1.0) + 1.0;
	float distribution = alpha_squared / (PI * d * d);
	float lambda_view = normal_light * sqrt(mix(normal_view * normal_view, 1.0, alpha_squared));
	float lambda_light = normal_view * sqrt(mix(normal_light * normal_light, 1.0, alpha_squared));
	float visibility = 0.5 / max(lambda_view + lambda_light, 1e-4);
	float edge = 1.0 - view_half;
	float edge_squared = edge * edge;
	vec3 fresnel = mix(base_reflectance, vec3(1.0), edge_squared * edge_squared * edge);
	return fresnel * (distribution * visibility * normal_light);
}

void light() {
	vec3 incoming = LIGHT_COLOR * ATTENUATION;
	bool specular_enabled = vegetation_material_specular > 0.0 || METALLIC > 0.0;
	if (LIGHT_IS_AREA) {
		DIFFUSE_LIGHT += incoming * LIGHT_AREA_DIFFUSE_MULTIPLIER;
		if (specular_enabled) {
			SPECULAR_LIGHT += incoming * LIGHT_AREA_SPECULAR_MULTIPLIER * SPECULAR_AMOUNT;
		}
	} else {
		float signed_normal_light = clamp(dot(NORMAL, LIGHT), -1.0, 1.0);
		float normal_light = max(signed_normal_light, 0.0);
		vec3 diffuse = vec3(normal_light);
		if (LIGHT_IS_DIRECTIONAL) {
			// Limit the strongest sun-facing diffuse on thin cards while retaining the pigment-tinted fill.
			diffuse *= vegetation_direct_strength;
			diffuse += vegetation_transmission_mask * vegetation_soft_response(signed_normal_light);
		}
		DIFFUSE_LIGHT += incoming * (diffuse / PI);
		if (specular_enabled && normal_light > 0.0) {
			float dielectric_f0 = 0.16 * vegetation_material_specular * vegetation_material_specular;
			vec3 f0 = mix(vec3(dielectric_f0), ALBEDO, METALLIC);
			SPECULAR_LIGHT += incoming * SPECULAR_AMOUNT * vegetation_specular_response(
					NORMAL, LIGHT, VIEW, normal_light, ROUGHNESS, f0);
		}
	}
}

#endif
