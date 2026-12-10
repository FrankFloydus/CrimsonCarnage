shader_type texture_blit;
render_mode blend_disabled;

uniform vec3 sun_direction = vec3(0.0, 0.7071068, -0.7071068);

#define CLOUD_WORLD_SHADOW
#include "res://addons/dynamic_sky/rendering/cloud_density.gdshaderinc"
#include "res://addons/dynamic_sky/rendering/cloud_modes/dynamic_2d_cloud_field.gdshaderinc"

uniform vec3 projector_center_km = vec3(0.0);
uniform vec3 projector_right = vec3(1.0, 0.0, 0.0);
uniform vec3 projector_up = vec3(0.0, 1.0, 0.0);
uniform float projector_size_km = 6.0;
uniform int samples_per_ray = 12;
uniform float shadow_strength = 1.0;
uniform int shadow_cloud_mode = 0;

uniform float static_cloud_altitude_km = 1.25;
uniform float static_cloud_scale = 1.0;
uniform float static_cloud_yaw_degrees = 0.0;
uniform float static_cloud_opacity = 1.0;

float volume_optical_depth(vec3 origin) {
	vec2 interval = cloud_shell_interval(origin, sun_direction, CLOUD_MAX_TRACE_DISTANCE_KM);
	float optical_depth = 0.0;
	if (interval.y > interval.x) {
		float step_length = (interval.y - interval.x) / float(samples_per_ray);
		for (int index = 0; index < samples_per_ray; index++) {
			float distance = interval.x + (float(index) + 0.5) * step_length;
			vec3 point = origin + sun_direction * distance;
			vec2 weather = cloud_coverage_at(point);
			float density = cloud_density_at(point, altitude_at(point), weather, false);
			optical_depth += density * cloud_extinction * step_length;
			if (optical_depth >= 7.0) {
				break;
			}
		}
	}
	return optical_depth;
}

float packed_dynamic_2d_transmission(vec3 origin) {
	float coverage = clamp(cloud_coverage, 0.0, 1.0);
	float projector_weight = 1.0 - smoothstep(0.675, 0.688, coverage);
	if (projector_weight <= 0.0) {
		return 1.0;
	}

	// The ground light function projects to a lower sheet than the visible cloud dome.
	float height = dynamic_2d_base_km * (0.7009 / 1.25);
	vec2 point = origin.xz + sun_direction.xz * (height / sun_direction.y);
	// The ground light function pans independently of the visible cloud dome.
	vec2 uv = point * dynamic_2d_scale * (0.7 / (4.5 * 1.25));
	uv += cloud_offset * (1.4 / 24.43162) + dynamic_2d_pattern_phase;
	float primary = texture(dynamic_2d_cloud_map, uv).r;
	float secondary = texture(dynamic_2d_cloud_map, uv * 0.5).g;
	// Match the footprint of the stock packed art at sparse and intermediate coverage.
	float atlas_normalization = mix(0.135, 0.116, smoothstep(0.30, 0.50, coverage));
	float mass = primary * secondary * dynamic_2d_density_gain + atlas_normalization;

	float shadow_density = coverage * mix(4.05, 5.67, clamp((coverage - 0.4) / 0.3, 0.0, 1.0));
	float overcast = clamp((shadow_density - 1.55) / 1.65, 0.0, 1.0);
	float width = mix(0.1, 0.2, overcast) * dynamic_2d_lower_edge_softness;
	float threshold = pow(1.0 - shadow_density / 6.5, 3.0) - 0.65 * width;
	float density = clamp((mass - threshold) / max(width, 0.005), 0.0, 1.0);
	float strength = mix(0.7, 1.0, overcast) * dynamic_2d_opacity;
	return 1.0 - density * strength * projector_weight;
}

float layer_transmission(vec3 origin) {
	bool static_layer = shadow_cloud_mode == 1;
	if (!static_layer && dynamic_2d_packed_density) {
		return packed_dynamic_2d_transmission(origin);
	}
	float altitude = static_layer ? static_cloud_altitude_km : dynamic_2d_base_km;
	float distance = cloud_shell_hits(origin, sun_direction, altitude).y;
	if (distance <= 0.0 || distance >= CLOUD_MAX_TRACE_DISTANCE_KM) {
		return 1.0;
	}

	vec2 point = origin.xz + sun_direction.xz * distance;
	float horizon_fade = 1.0 - smoothstep(
		CLOUD_MAX_TRACE_DISTANCE_KM * 0.72, CLOUD_MAX_TRACE_DISTANCE_KM, distance
	);
	if (static_layer) {
		// The baked dome stays centered on the view. Its ground projector has a fixed world layout.
		float yaw = radians(-static_cloud_yaw_degrees);
		mat2 rotation = mat2(vec2(cos(yaw), -sin(yaw)), vec2(sin(yaw), cos(yaw)));
		vec2 coordinates = rotation * point * (2.0 * static_cloud_scale / DYNAMIC_CLOUD_TILE_KM)
			+ vec2(0.38, 0.19);
		float mass = dynamic_2d_cloud_density(coordinates);
		float thickness = smoothstep(0.31, 0.75, mass) * smoothstep(0.015, 0.39, cloud_coverage);
		float opacity = mix(thickness, 0.965, smoothstep(0.73, 1.0, cloud_coverage)) * static_cloud_opacity;
		float slant = min(1.0 / sun_direction.y, 1.75);
		return exp(-1.65 * opacity * horizon_fade * slant);
	}
	// The lower sheet supplies the formation. The reference light function uses its own coverage response.
	float coverage = clamp(cloud_coverage, 0.0, 1.0);
	float coverage_ramp = clamp((coverage - 0.4) / 0.3, 0.0, 1.0);
	float shadow_density = coverage * mix(4.05, 5.67, coverage_ramp);
	float overcast = clamp((shadow_density - 1.55) / 1.65, 0.0, 1.0);
	float width = mix(0.1, 0.2, overcast) * dynamic_2d_lower_edge_softness;
	float threshold = pow(1.0 - shadow_density / 6.5, 3.0) - 0.65 * width;
	vec2 coordinates = dynamic_2d_cloud_coordinates(point, cloud_offset, false);
	float mass = dynamic_2d_cloud_formation(coordinates) + 0.12;
	float shadow = mix(0.7, 1.0, overcast) * clamp((mass - threshold) / max(width, 0.005), 0.0, 1.0);
	// Give established banks more optical depth, including the longer path of low sunlight.
	float extra_slant = max(min(1.0 / sun_direction.y, 4.5) - 1.25, 0.0);
	float slant_depth = 1.4 * (1.0 - exp(-1.35 * extra_slant));
	float depth_scale = mix(1.0, 1.6 + slant_depth, smoothstep(1.55, 2.295, shadow_density));
	float transmission = pow(1.0 - shadow, depth_scale);
	return mix(1.0, transmission, dynamic_2d_opacity * horizon_fade);
}

void blit() {
	vec2 plane = (UV - vec2(0.5)) * projector_size_km;
	vec3 origin = projector_center_km + projector_right * plane.x + projector_up * plane.y;
	float fade = smoothstep(0.035, 0.13, sun_direction.y) * shadow_strength;
	float transmission = 1.0;
	bool has_clouds = shadow_cloud_mode == 0 ? cloud_volume_may_exist() : cloud_coverage > 0.0;
	if (fade > 0.0 && has_clouds) {
		// Points along this sunlight ray share one texel. Start at the rig's sea-level plane.
		origin -= sun_direction * (origin.y / sun_direction.y);
		float beam = shadow_cloud_mode == 0 ? exp(-volume_optical_depth(origin)) : layer_transmission(origin);
		transmission = mix(1.0, beam, fade);
	}
	COLOR0 = vec4(vec3(transmission), 1.0);
}
