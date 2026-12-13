uniform vec3 authored_snow_direction = vec3(0.0, 1.0, 0.0);
// Coverage, slope cosine, edge softness and base fade in meters.
uniform vec4 authored_snow_coverage;
uniform sampler2D authored_snow_noise : filter_linear_mipmap_anisotropic, repeat_enable;
uniform bool authored_snow_has_noise = false;
uniform vec2 authored_snow_noise_settings;
uniform sampler2D authored_snow_albedo : source_color, hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec4 authored_snow_color : source_color = vec4(1.0);
uniform sampler2D authored_snow_normal : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D authored_snow_detail : hint_normal, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 authored_snow_has_normals;
// Surface repeat, surface normal strength, detail repeat and detail normal strength.
uniform vec4 authored_snow_relief;
uniform sampler2D authored_snow_roughness : hint_default_white, filter_linear_mipmap_anisotropic, repeat_enable;
uniform vec2 authored_snow_optics;
uniform int authored_snow_roughness_channel = 0;
uniform bool authored_snow_cliff = false;

varying vec3 authored_snow_world_offset;
varying vec3 authored_snow_object_metres;

float authored_snow_cell(vec3 point) {
	vec3 value = fract(point * 0.1031);
	value += dot(value, value.yzx + 33.33);
	return fract((value.x + value.y) * value.z);
}

float authored_snow_grain(vec3 point) {
	vec3 cell = floor(point);
	vec3 part = fract(point);
	vec3 weights = part * part * (3.0 - 2.0 * part);
	vec4 lower = vec4(authored_snow_cell(cell), authored_snow_cell(cell + vec3(1.0, 0.0, 0.0)),
		authored_snow_cell(cell + vec3(0.0, 1.0, 0.0)), authored_snow_cell(cell + vec3(1.0, 1.0, 0.0)));
	cell.z += 1.0;
	vec4 upper = vec4(authored_snow_cell(cell), authored_snow_cell(cell + vec3(1.0, 0.0, 0.0)),
		authored_snow_cell(cell + vec3(0.0, 1.0, 0.0)), authored_snow_cell(cell + vec3(1.0, 1.0, 0.0)));
	vec4 layer = mix(lower, upper, weights.z);
	return mix(mix(layer.x, layer.y, weights.x), mix(layer.z, layer.w, weights.x), weights.y);
}

vec2 authored_snow_gradient(vec2 packed_normal, float strength) {
	vec2 xy = packed_normal * 2.0 - 1.0;
	return xy * strength / sqrt(max(1.0 - dot(xy, xy), 0.0001));
}

void apply_authored_snow_projection(
	vec3 world_normal, mat3 view_from_world, float vertex_alpha,
	inout vec3 r_color, inout vec3 r_normal_view, inout float r_roughness, inout float r_metallic, inout float r_specular
) {
	vec3 direction = authored_snow_direction;
	vec3 axis = abs(direction.z) < 0.999 ? vec3(0.0, 0.0, 1.0) : vec3(0.0, 1.0, 0.0);
	vec3 tangent = normalize(cross(direction, axis));
	vec3 bitangent = cross(direction, tangent);
	vec2 coordinates = vec2(dot(tangent, authored_snow_world_offset), dot(bitangent, authored_snow_world_offset));
	vec2 noise_uv = coordinates / max(authored_snow_noise_settings.x, 0.001);
	float grain = authored_snow_has_noise ? texture(authored_snow_noise, noise_uv).r
		: mix(authored_snow_grain(vec3(noise_uv, 5.0)),
			authored_snow_grain(vec3(noise_uv * 2.07 + vec2(17.4, 12.6), 5.0)), 0.33);
	float support = dot(world_normal, direction);
	vec3 material_normal = normalize(transpose(view_from_world) * r_normal_view);
	float alignment = dot(material_normal, direction);
	float exposure = smoothstep(0.0, 0.15, support);
	if (authored_snow_cliff) {
		alignment = support + clamp(alignment - support, -0.28, 0.28) * 0.65;
		exposure = smoothstep(0.08, 0.38, support);
	} else {
		alignment *= vertex_alpha;
	}
	float edge = max(authored_snow_coverage.z, 0.0001);
	float threshold = mix(1.0 + edge, authored_snow_coverage.y, authored_snow_coverage.x);
	float margin = alignment - threshold - grain * authored_snow_noise_settings.y;
	if (authored_snow_cliff) {
		float pockets = authored_snow_grain(authored_snow_object_metres * vec3(1.16, 1.38, 1.16) + vec3(17.3, 19.4, 11.7));
		float details = authored_snow_grain(authored_snow_object_metres * 4.27 + vec3(12.8, 4.2, 28.1));
		float snow_line = mix(0.64, 0.36, authored_snow_coverage.x) + 0.12 * (1.0 - exposure);
		margin = min(margin, 2.4 * (mix(pockets, details, 0.32) - snow_line) - 0.42 * (1.0 - vertex_alpha));
	}
	edge = clamp(fwidth(margin), edge, 2.0 * edge);
	float coverage = smoothstep(-edge, edge, margin) * exposure;
	float fade = authored_snow_coverage.w;
	if (fade > 0.0) {
		coverage *= smoothstep(0.35 * fade, fade, authored_snow_object_metres.y);
	}
	vec2 dx = dFdx(coordinates);
	vec2 dy = dFdy(coordinates);
	if (coverage <= 0.0 || authored_snow_coverage.x <= 0.0) {
		return;
	}
	float repeat_metres = max(authored_snow_relief.x, 0.001);
	vec2 uv = coordinates / repeat_metres;
	vec2 uv_dx = dx / repeat_metres;
	vec2 uv_dy = dy / repeat_metres;
	vec3 color = textureGrad(authored_snow_albedo, uv, uv_dx, uv_dy).rgb * authored_snow_color.rgb;
	r_color = mix(r_color, color, coverage);
	vec4 roughness_map = textureGrad(authored_snow_roughness, uv, uv_dx, uv_dy);
	float roughness_value = authored_snow_roughness_channel == 4 ? dot(roughness_map.rgb, vec3(1.0 / 3.0))
		: roughness_map[clamp(authored_snow_roughness_channel, 0, 3)];
	r_roughness = mix(r_roughness, authored_snow_optics.x * roughness_value, coverage);
	r_specular = mix(r_specular, authored_snow_optics.y, coverage);
	r_metallic = mix(r_metallic, 0.0, coverage);
	vec2 relief = vec2(0.0);
	if (authored_snow_has_normals.x > 0.5) {
		vec2 sample_normal = textureGrad(authored_snow_normal, uv, uv_dx, uv_dy).rg;
		relief += authored_snow_gradient(sample_normal, authored_snow_relief.y);
	}
	if (authored_snow_has_normals.y > 0.5) {
		float detail_repeat = max(authored_snow_relief.z, 0.001);
		vec2 sample_normal = textureGrad(authored_snow_detail, coordinates / detail_repeat, dx / detail_repeat, dy / detail_repeat).rg;
		relief += authored_snow_gradient(sample_normal, authored_snow_relief.w);
	}
	vec3 displacement = tangent * relief.x + bitangent * relief.y;
	displacement -= world_normal * dot(displacement, world_normal);
	vec3 snow_normal = normalize(world_normal + displacement);
	r_normal_view = normalize(view_from_world * mix(material_normal, snow_normal, coverage));
}
