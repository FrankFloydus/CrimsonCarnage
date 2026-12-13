#include "res://addons/dynamic_sky/rendering/cloud_modes/dynamic_2d_cloud_field.gdshaderinc"

group_uniforms Clouds_Static;
// Angular dome with three directional relief samples in RGB and cloud opacity in alpha.
// Zenith is the center and the horizon is the rim of the inscribed disk.
uniform sampler2D static_cloud_dome_map : hint_default_black, filter_linear_mipmap, repeat_disable;
uniform float static_cloud_yaw_degrees : hint_range(-180.0, 180.0, 1.0) = 0.0;
uniform float static_cloud_opacity : hint_range(0.0, 1.0, 0.01) = 1.0;
uniform sampler2D static_overcast_texture : hint_default_white, filter_linear_mipmap, repeat_disable;
uniform float static_overcast_strength : hint_range(0.0, 1.0, 0.01) = 0.0;
group_uniforms;

vec3 layered_cloud_lighting(
	vec3 direction, vec3 sky_color, vec3 sun_dir, vec3 moon_dir, float lunar_illumination,
	float altitude, float distance, float density, float directional_light, float ambient_scale
) {
	float daylight = smoothstep(-0.10, 0.15, sun_dir.y);
	float sun_visible = smoothstep(-0.08, 0.06, sun_dir.y);
	vec3 solar = transmission_to_space(sun_dir.y, altitude) * sun_visible;
	solar *= exp(-dust_density * vec3(1.49, 1.72, 2.01));
	vec3 lunar = vec3(0.051, 0.088, 0.155) * lunar_illumination
		* (1.0 - sun_visible) * smoothstep(0.0, 0.25, moon_dir.y);
	vec3 ambient = mix(vec3(0.003, 0.006, 0.012), cloud_shadow * 0.73, daylight);
	vec3 direct = cloud_light * (solar + lunar);
	if (sky_color_mode == 1) {
		ambient = simple_cloud_ambient_color(sun_dir, moon_dir, lunar_illumination);
		direct = cloud_light * simple_cloud_direct_color(sun_dir, moon_dir, lunar_illumination);
	}
	ambient *= cloud_fill_at(sun_dir.y);
	vec3 light_dir = sun_visible > 0.025 ? sun_dir : moon_dir;
	float forward_scatter = pow(clamp(dot(direction, light_dir), 0.0, 1.0), 20.0);
	float thin_edge = (1.0 - density) * forward_scatter * 0.29;
	vec3 radiance = ambient * ambient_scale + direct * (directional_light + thin_edge);
	radiance += planet_weather_scattering(direction) * 0.06;
	radiance += cloud_flash_radiance(
		direction * distance, radiance, density, flash_in_direction(direction)
	);
	float haze = 1.0 - exp(-distance * (0.009 + 0.041 * dust_density));
	return mix(radiance, sky_color, haze);
}

vec3 shade_dynamic_2d_cloud_bank(
	vec2 coordinates, vec3 direction, vec3 light_dir, vec3 sky_color, vec3 ambient, vec3 direct
) {
	// Trace the lightward mass independently of the visible edge. The wider samples spread
	// occlusion across the underside without turning each texture fleck into a shadow.
	vec2 lightward = light_dir.xz - direction.xz * max(light_dir.y, 0.20);
	vec2 shift = lightward * (0.036 / max(length(lightward), 0.45));
	float local_mass = dynamic_2d_cloud_density(coordinates, 3.2);
	float near_mass = dynamic_2d_cloud_density(coordinates + shift * 0.65, 3.7);
	float far_mass = dynamic_2d_cloud_density(coordinates + shift * 1.65, 4.7);
	float detail = dynamic_2d_cloud_density(dynamic_2d_cloud_detail_coordinates(coordinates + shift * 0.45), 2.3);
	float detail_weight = mix(0.06, 0.18, smoothstep(0.075, 0.42, direction.y));
	float blocker = mix(dot(vec3(local_mass, near_mass, far_mass), vec3(0.27, 0.47, 0.26)), detail, detail_weight);
	blocker *= dynamic_2d_density_gain;
	float optical_depth = smoothstep(0.12, 0.81, blocker);
	float transmission = exp(-2.20 * optical_depth);
	float forward = pow(max(dot(direction, light_dir), 0.0), 9.0);
	float illumination = clamp(0.10 + 0.90 * transmission + forward * optical_depth * 0.12, 0.0, 1.0);
	vec3 underside = ambient * mix(0.64, 0.84, clamp(direction.y, 0.0, 1.0)) + sky_color * vec3(0.10, 0.135, 0.20);
	vec3 lit = ambient * 0.91 + direct * vec3(0.58, 0.61, 0.66);
	return mix(underside, lit, illumination);
}

vec2 dynamic_2d_sky_dome_offset(vec3 direction, float radius_km) {
	// Space nearby rays evenly over the dome to avoid the grazing plane's radial streaks.
	float angle = acos(clamp(direction.y, -1.0, 1.0));
	return direction.xz * (radius_km * angle / max(length(direction.xz), 0.0001));
}

vec2 dynamic_2d_horizon_uv(vec3 ray, float height, vec2 horizontal_motion, float horizon_gain) {
	float authored_height = min(height / 2.5, 1.8);
	float tiling = 0.7 * 3.5 * (dynamic_2d_scale / 1.25);
	float horizon = 1.0 - clamp(abs(ray.y), 0.0, 1.0);
	// The horizontal radius grows toward the horizon with a finite, non-linear slope.
	float radial_scale = (1.0 + horizon_gain * (7.0 - 3.0 * authored_height) * pow(horizon, 4.0))
		/ (14.0 - 5.0 * authored_height);
	vec2 radial = vec2(-ray.z, ray.x) * radial_scale;
	vec2 drift = vec2(-horizontal_motion.y, horizontal_motion.x) * (0.6 / 24.43162);
	return (radial + drift) * tiling + dynamic_2d_pattern_phase;
}

float dynamic_2d_dome_visibility(float elevation) {
	// The sky dome fades the finished cloud sheets toward the horizon.
	float visibility = 0.384 * clamp(elevation / 0.147, 0.0, 1.0);
	visibility += 0.192 * clamp((elevation - 0.147) / 0.096, 0.0, 1.0);
	visibility += 0.118 * clamp((elevation - 0.243) / 0.094, 0.0, 1.0);
	visibility += 0.114 * clamp((elevation - 0.337) / 0.135, 0.0, 1.0);
	visibility += 0.121 * clamp((elevation - 0.472) / 0.235, 0.0, 1.0);
	visibility += 0.046 * clamp((elevation - 0.707) / 0.159, 0.0, 1.0);
	visibility += 0.025 * clamp((elevation - 0.866) / 0.134, 0.0, 1.0);
	return visibility;
}

vec3 dynamic_2d_projected_density(vec2 uv, bool upper_sheet, float mip_bias) {
	vec4 primary = texture(dynamic_2d_cloud_map, uv, mip_bias);
	vec4 secondary = texture(dynamic_2d_cloud_map, uv * 0.35, mip_bias);
	float mass = upper_sheet ? secondary.r * primary.g : primary.r * secondary.g;
	float broad_bank = 1.0 - mix(primary.a, secondary.a, 0.65);
	return vec3(mass * dynamic_2d_density_gain, upper_sheet ? secondary.g : primary.g, broad_bank);
}

float dynamic_2d_projected_threshold(float coverage, float elevation, float dome_visibility) {
	float distribution = mix(1.1, 0.9, clamp(2.0 * (dome_visibility - 0.25), 0.0, 1.0));
	float threshold = pow(1.0 - 4.2 * coverage * distribution / 6.5, 3.0) - 0.15;
	// Sparse clouds in the packed art need a higher cutoff overhead to preserve the open sky.
	float scattered_clouds = smoothstep(0.15, 0.26, coverage) * (1.0 - smoothstep(0.34, 0.46, coverage));
	return threshold + 0.037 * scattered_clouds * smoothstep(0.12, 0.43, elevation);
}

float dynamic_2d_overcast_pattern(vec3 ray, float height, vec2 displacement, float mip_bias) {
	// The stock overcast veil uses the connected radial term at unit gain.
	vec2 deck_uv = dynamic_2d_horizon_uv(ray, height, cloud_observer_position_km.xz + displacement, 1.0);
	float mass = dynamic_2d_cloud_density(deck_uv, 1.2 + mip_bias);
	float swirl = texture(dynamic_2d_overcast_map, deck_uv, mip_bias).b;
	float transmission = 1.0 - mass;
	float modulation = 1.1 + (transmission * transmission - 0.70) * 0.4 + (swirl - 0.25) * 0.153846;
	return modulation / 1.065;
}

float dynamic_2d_grayscale_overcast(vec2 coordinates, float mass, float elevation) {
	float variation;
	if (textureSize(dynamic_2d_overcast_map, 0).x > 4) {
		float billow = dynamic_2d_cloud_density(coordinates * 0.61 + vec2(0.37, 0.14), 3.4) - 0.34;
		vec2 first_uv = coordinates * 1.38 + vec2(billow, mass - 0.35) * 0.32;
		vec2 second_uv = mat2(vec2(-0.39, 0.92), vec2(-0.92, -0.39)) * first_uv * 0.71 + vec2(0.31, 0.59);
		float first = texture(dynamic_2d_overcast_map, first_uv, 3.4).r;
		float second = texture(dynamic_2d_overcast_map, second_uv, 3.0).r;
		variation = (mix(first, second, 0.45) - 0.47) * 3.2 + billow * 0.48;
	} else {
		variation = dynamic_2d_cloud_formation(coordinates, 1.25) - 0.45;
	}
	float horizon_detail = mix(0.22, 1.0, smoothstep(0.02, 0.23, elevation));
	return 1.0 + 0.86 * variation * horizon_detail;
}

vec3 dynamic_2d_moon_radiance(vec3 sun_dir, vec3 moon_dir, float lunar_illumination) {
	float daylight = smoothstep(0.015, 0.31, sun_dir.y);
	return vec3(0.014, 0.025, 0.047) * lunar_illumination * (1.0 - daylight)
		* smoothstep(0.03, 0.32, moon_dir.y);
}

vec3 dynamic_2d_deck_illumination(vec3 direction, vec3 sun_dir, vec3 lunar, vec3 ambient) {
	float sunlight = pow(clamp(sun_dir.y / 0.86, 0.0, 1.0), 0.55) * smoothstep(0.0, 0.075, sun_dir.y);
	vec3 deck_tint = cloud_shadow * vec3(0.52, 0.54, 0.75) + vec3(0.006, 0.009, 0.017);
	vec3 deck = deck_tint * sunlight + lunar * 0.045;
	if (sky_color_mode == 1) {
		deck = ambient * mix(0.18, 0.48, sunlight);
	}
	float grazing_light = mix(0.77, 1.08, smoothstep(-0.02, 0.58, direction.y));
	return deck * mix(1.0, grazing_light, smoothstep(0.22, 0.75, sun_dir.y));
}

vec2 dynamic_2d_grazing_bank_offset(vec3 direction, vec2 plane_offset, float height, float bank_weight) {
	const float GRAZING_ELEVATION = 0.36;
	if (direction.y >= GRAZING_ELEVATION || bank_weight <= 0.0) {
		return plane_offset;
	}
	// Continue the near sheet's angular slope at low elevations. The radius stays monotonic
	// through the transition so the visible cloud field does not fold back on itself.
	float angle = acos(clamp(direction.y, -1.0, 1.0));
	float anchor_angle = acos(GRAZING_ELEVATION);
	float anchor_radius = tan(anchor_angle);
	float radial_slope = 1.0 / (GRAZING_ELEVATION * GRAZING_ELEVATION);
	float radius = (anchor_radius + (angle - anchor_angle) * radial_slope) * height;
	vec2 bank_offset = normalize(direction.xz) * radius;
	return mix(plane_offset, bank_offset, bank_weight);
}

vec3 dynamic_2d_forward_scatter(vec3 direction, vec3 sun_dir, vec3 sunlight, float optical_mask, vec2 coordinates) {
	float angular_distance = 1.0 - clamp(dot(direction, sun_dir), 0.0, 1.0);
	if (angular_distance >= 0.08 || sunlight == vec3(0.0)) {
		return vec3(0.0);
	}
	float phase = 0.80 * exp(-78.0 * angular_distance) + 0.20 * exp(-185.0 * angular_distance);
	phase *= 1.0 - smoothstep(0.05, 0.08, angular_distance);

	// Fine thickness variation breaks up the transmitted light along the thin part of the sheet.
	vec2 detail_coordinates = mat2(vec2(0.87, 0.49), vec2(-0.49, 0.87)) * coordinates * 8.3 + vec2(0.39, 0.78);
	float detail = dynamic_2d_cloud_density(detail_coordinates, 1.0) * dynamic_2d_density_gain;
	float depth = clamp(optical_mask + (detail - 0.37) * 0.53, 0.0, 1.0);
	float thin_cloud = smoothstep(0.035, 0.30, depth) * (1.0 - smoothstep(0.33, 0.87, depth));
	thin_cloud *= mix(0.20, 1.16, smoothstep(0.14, 0.83, detail));
	return sunlight * (2.55 * phase * thin_cloud);
}

float dynamic_2d_sun_alignment(vec3 direction, vec3 sun_dir) {
	// Near the horizon the solar scattering stretches along the sheet and narrows vertically.
	vec3 warped_ray = direction;
	float stretch = 3.0 - 2.0 * clamp(sun_dir.y, 0.0, 1.0);
	warped_ray.y = sun_dir.y + (direction.y - sun_dir.y) * stretch;
	return 0.5 + 0.5 * dot(normalize(warped_ray), sun_dir);
}

vec3 dynamic_2d_projected_sun_shine(
	vec3 direction, vec3 sun_dir, vec3 sky_color, vec3 direct,
	float depth, float dome_visibility, float coverage
) {
	float alignment = dynamic_2d_sun_alignment(direction, sun_dir);
	float radius = 0.0375 + 0.2625 * pow(clamp((sun_dir.y + 0.16) / 1.02, 0.0, 1.0), 0.35);
	float phase = pow(clamp(1.0 - (1.0 - alignment) / radius, 0.0, 1.0), 15.0);

	// The highlight is emitted by thin cloud edges and is extinguished in the denser interior.
	float edge = pow(clamp(1.0708 - 2.0 * depth, 0.0, 1.0), 16.0);
	float horizon = min(3.0 * dome_visibility, 1.0);
	float directional_fill = 0.8 * (2.3 + 1.8 * alignment);
	float lit_gain = mix(0.65, 3.0, clamp(4.2 * coverage - 2.0, 0.0, 1.0));
	vec3 illuminated_cloud = sky_color + direct * lit_gain * vec3(0.375, 0.427083, 0.5);
	return illuminated_cloud * (0.71 * directional_fill * horizon * phase * edge);
}

vec3 dynamic_2d_projected_diffuse(
	vec3 direction, vec3 sun_dir, vec3 sky_color, vec2 coordinates,
	float depth, float dome_visibility, float coverage, bool upper_sheet
) {
	// Both maps are displaced together in their own UV spaces before sampling the underside.
	vec2 offset = vec2(direction.z - sun_dir.z, sun_dir.x - direction.x);
	offset *= 0.028 / max(1.0, length(offset));
	vec2 primary = upper_sheet ? coordinates * 0.35 : coordinates;
	vec2 secondary = upper_sheet ? coordinates : coordinates * 0.35;
	float shifted_density = texture(dynamic_2d_cloud_map, primary + offset, 3.0).r
		* texture(dynamic_2d_cloud_map, secondary + offset, 3.0).g * dynamic_2d_density_gain;
	float distribution = mix(1.1, 0.9, clamp(2.0 * (dome_visibility - 0.25), 0.0, 1.0));
	float source_density = 4.2 * coverage * distribution;
	float threshold = pow(1.0 - source_density / 6.5, 3.0) - 0.15;
	float underside = clamp((shifted_density + 0.10 - threshold) / 0.75, 0.0, 1.0);
	float shine = mix(0.95, 1.0, smoothstep(0.0, 0.48, sun_dir.y));
	float edge = pow(clamp(1.0708 - 2.0 * depth, 0.0, 1.0), 0.70);
	float rejection = clamp(pow(source_density / 2.6, 2.864421), 0.3, 0.8);
	float edge_weight = 1.0 - (1.0 - edge) * (rejection + 1.0 - shine);
	float alignment = dynamic_2d_sun_alignment(direction, sun_dir);
	float broad_light = 0.35 * clamp((alignment + 0.5) / 1.5, 0.0, 1.0);
	float optical_weight = 0.5 * pow(1.0 - underside, 2.15) + 0.10;
	float lit_weight = clamp(3.0 * shine * optical_weight * broad_light * edge_weight, 0.0, 1.0);

	// Map this atmosphere's irradiance to the observed hue and strength at matching solar elevations.
	float high_sun = smoothstep(0.22414, 0.86603, sun_dir.y);
	vec3 irradiance_scale = mix(vec3(3.556, 3.470, 2.741), vec3(4.237, 4.216, 3.966), high_sun);
	vec3 irradiance = transmission_to_space(max(sun_dir.y, 0.0), 0.6) * irradiance_scale * cloud_light;
	irradiance *= smoothstep(0.015, 0.15, sun_dir.y) * exp(-dust_density * vec3(1.49, 1.72, 2.01));
	float density_gain = mix(0.65, 3.0, clamp(4.2 * coverage - 2.0, 0.0, 1.0));
	vec3 direct_fill = irradiance * density_gain * vec3(0.375, 0.427083, 0.5) * (0.8 * (2.3 + 1.8 * alignment));
	vec3 tint = mix(vec3(0.809564, 0.852780, 0.905231), vec3(1.0), high_sun);
	vec3 dark_side = sky_color * mix(0.5, 1.2, dome_visibility);
	return 0.7 * tint * mix(dark_side, sky_color + direct_fill, lit_weight);
}

vec4 shade_dynamic_2d_cloud_sheet(
	vec3 direction, vec3 sky_color, vec3 sun_dir, vec3 moon_dir, float lunar_illumination,
	vec2 displacement, float coverage, float altitude, float distance, bool upper_sheet,
	vec3 night_background, float night_banks, float bank_filter
) {
	float overcast = upper_sheet || dynamic_2d_packed_overcast ? 0.0 : dynamic_2d_overcast_weight(coverage);
	float height = altitude - altitude_at(cloud_observer_position_km);
	bool overcast_horizon = overcast > 0.0 && direction.y <= 0.0 && direction.y > DYNAMIC_2D_OVERCAST_HORIZON_CUTOFF
		&& height > 0.0;
	// The projected sheets are sampled by angle even where a world-space ray exceeds its trace range.
	bool angular_dome = dynamic_2d_packed_density && height > 0.0 && direction.y > 0.0;
	if ((distance < 0.0 && !overcast_horizon)
		|| (distance >= CLOUD_MAX_TRACE_DISTANCE_KM && overcast <= 0.0 && !angular_dome)) {
		return vec4(0.0);
	}
	float sample_distance = distance < 0.0 ? CLOUD_MAX_TRACE_DISTANCE_KM : min(distance, CLOUD_MAX_TRACE_DISTANCE_KM);
	float cloud_banks = smoothstep(0.32, 0.50, coverage);
	float view_from_below = smoothstep(0.0, 0.3, height);
	vec2 plane_offset = direction.xz * sample_distance;
	vec2 bank_offset = dynamic_2d_grazing_bank_offset(direction, plane_offset, height, cloud_banks * view_from_below);
	vec2 point = cloud_observer_position_km.xz + bank_offset;
	vec2 coordinates = dynamic_2d_cloud_coordinates(point, displacement, upper_sheet);
	// The sky is rendered at full resolution. Soften broad visible banks without changing the projector footprint.
	float bank_mip_bias = smoothstep(0.32, 0.50, coverage) * 0.66;
	float projected = dynamic_2d_packed_density ? view_from_below : 0.0;
	float mass = 0.0;
	float density = 0.0;
	float projected_depth = 0.0;
	float dome_visibility = 0.0;
	if (projected < 1.0) {
		mass = dynamic_2d_cloud_formation(coordinates, bank_mip_bias);
		density = dynamic_2d_cloud_thickness(mass, coverage, upper_sheet);
	}
	if (projected > 0.0) {
		// Blend the two projections uniformly across each broken deck. A local
		// blend around the sun compresses features into artificial arcs as it moves.
		float broad_banks = cloud_banks * (1.0 - smoothstep(0.53, 0.72, coverage))
			* (1.0 - smoothstep(0.03, 0.13, dust_density));
		vec2 projected_uv = dynamic_2d_horizon_uv(
			direction, dynamic_2d_base_km, cloud_observer_position_km.xz + displacement, 4.0
		);
		float map_scale = dynamic_2d_scale / 1.25;
		vec2 angular_bank = dynamic_2d_sky_dome_offset(direction, 0.67 * map_scale);
		vec2 movement = cloud_observer_position_km.xz + displacement;
		vec2 bank_drift = vec2(-movement.y, movement.x) * (1.47 * map_scale / 24.43162);
		vec2 rounded_bank_uv = vec2(-angular_bank.y, angular_bank.x) + bank_drift + dynamic_2d_pattern_phase;
		projected_uv = mix(projected_uv, rounded_bank_uv, 0.66 * broad_banks);
		vec3 formation = dynamic_2d_projected_density(projected_uv, upper_sheet, 2.0 * bank_filter);
		formation.x += broad_banks * formation.z * 0.14;
		dome_visibility = dynamic_2d_dome_visibility(direction.y);
		float threshold = dynamic_2d_projected_threshold(coverage, direction.y, dome_visibility);
		float edge_softness = upper_sheet ? dynamic_2d_upper_edge_softness : dynamic_2d_lower_edge_softness;
		float horizon_softness = 2.0 * dynamic_2d_horizon_softness * pow(1.0 - dome_visibility, 3.0);
		float depth = (formation.x - threshold) / (edge_softness + horizon_softness);
		projected_depth = clamp(depth, 0.0, 1.0);
		float edge_width = 0.04 + 0.06 * formation.y;
		float mask = clamp(depth / edge_width, 0.0, 1.0);
		if (bank_filter > 0.0) {
			// Widen the transition about the original half-opacity contour. The terrain
			// projector continues to use the independent world-space formation.
			float edge_center = edge_width * 0.5;
			float filtered_mask = smoothstep(edge_center - 0.19, edge_center + 0.19, depth);
			mask = mix(mask, filtered_mask, bank_filter);
		}
		mass = mix(mass, formation.x, projected);
		density = mix(density, mask, projected);
		coordinates = projected_uv;
	}
	float horizon_fade = 1.0 - smoothstep(
		CLOUD_MAX_TRACE_DISTANCE_KM * max(0.03, 1.0 - 0.64 * dynamic_2d_horizon_softness),
		CLOUD_MAX_TRACE_DISTANCE_KM, sample_distance
	);
	float alpha = density * mix(mix(horizon_fade, 1.0, overcast), 1.0, projected) * dynamic_2d_opacity;
	if (overcast_horizon) {
		alpha *= smoothstep(DYNAMIC_2D_OVERCAST_HORIZON_CUTOFF, -0.003, direction.y);
	}
	if (upper_sheet) {
		float legacy_opacity = mix(1.0, 0.5, smoothstep(0.22, 0.50, coverage));
		alpha *= dynamic_2d_upper_opacity * mix(legacy_opacity, 1.0, projected);
	}
	if (alpha <= 0.001) {
		return vec4(0.0);
	}

	float daylight = smoothstep(0.015, 0.31, sun_dir.y);
	vec3 solar = transmission_to_space(max(sun_dir.y, 0.0), altitude) * daylight;
	solar *= exp(-dust_density * vec3(1.49, 1.72, 2.01));
	vec3 lunar = dynamic_2d_moon_radiance(sun_dir, moon_dir, lunar_illumination);
	vec3 direct = cloud_light * (solar + lunar);
	vec3 ambient = mix(sky_color * 0.20, cloud_shadow * 0.80 + sky_color * 0.055, daylight);
	if (sky_color_mode == 1) {
		direct = cloud_light * simple_cloud_direct_color(sun_dir, moon_dir, lunar_illumination);
		ambient = simple_cloud_ambient_color(sun_dir, moon_dir, lunar_illumination) * 0.78;
	}
	vec3 light_dir = daylight > 0.005 ? sun_dir : moon_dir;
	vec3 radiance = vec3(0.0);
	if (cloud_banks < 1.0) {
		vec2 light_offset = light_dir.xz * 0.033;
		float light_side = dynamic_2d_cloud_density(coordinates + light_offset, 3.0);
		float shade_side = dynamic_2d_cloud_density(coordinates - light_offset, 3.0);
		float relief = clamp((shade_side - light_side) * dynamic_2d_density_gain, -0.30, 0.30);
		float silver = pow(max(dot(direction, light_dir), 0.0), 16.0) * (1.0 - density) * 0.11;
		radiance = ambient * mix(0.87, 1.02, mass) + direct * (0.34 + relief * 0.36 + silver);
	}
	if (cloud_banks > 0.0 && overcast < 1.0) {
		vec3 bank = shade_dynamic_2d_cloud_bank(coordinates, direction, light_dir, sky_color, ambient, direct);
		radiance = mix(radiance, bank, cloud_banks);
	}
	if (sky_color_mode == 0) {
		// Low light scatters farther through the cloud before reaching the antisolar side.
		float solar_facing = sky_horizontal_alignment(direction, sun_dir);
		float low_backlight = smoothstep(0.16, 0.74, -solar_facing) * (1.0 - smoothstep(0.48, 0.82, sun_dir.y));
		float daytime_fill = mix(0.85, 0.93, smoothstep(0.15, 0.80, sun_dir.y));
		float bank_fill = mix(daytime_fill, 0.39, low_backlight);
		if (dynamic_2d_packed_density) {
			bank_fill *= mix(0.87, 0.81, low_backlight);
		}
		radiance *= mix(1.0, bank_fill, cloud_banks * smoothstep(0.025, 0.22, sun_dir.y));
	}
	// Diffuse sky fill is most visible opposite a low sun. Sky Atmosphere
	// already provides the local air color along this ray.
	float bank_fill_weight = bank_filter * smoothstep(0.045, 0.30, sun_dir.y);
	float low_sun_away = sky_color_mode == 0 ? smoothstep(0.18, 0.74, -sky_horizontal_alignment(direction, sun_dir))
		* (1.0 - smoothstep(0.22, 0.48, sun_dir.y)) : 0.0;
	radiance += sky_color * ((0.25 + 0.48 * low_sun_away) * bank_fill_weight);
	if (projected > 0.0 && sky_color_mode == 0) {
		float low_daylight = smoothstep(0.02, 0.15, sun_dir.y) * (1.0 - smoothstep(0.285, 0.475, sun_dir.y));
		float middle_bank = smoothstep(0.07, 0.27, direction.y) * (1.0 - smoothstep(0.42, 0.52, direction.y));
		float low_bank_diffuse = 0.78 * smoothstep(0.009, 0.07, direction.y)
			* (1.0 - smoothstep(0.12, 0.174, direction.y));
		float below_zenith = max(middle_bank, low_bank_diffuse);
		float broken_banks = cloud_banks * (1.0 - smoothstep(0.52, 0.66, coverage));
		float dust_visibility = 1.0 - smoothstep(0.03, 0.12, dust_density);
		float blend = 0.82 * projected * low_daylight * below_zenith * broken_banks * dust_visibility;
		if (blend > 0.001) {
			vec3 diffuse = dynamic_2d_projected_diffuse(direction, sun_dir, sky_color, coordinates,
				projected_depth, dome_visibility, coverage, upper_sheet);
			radiance = mix(radiance, diffuse, blend);
		}
	}
	float low_bank = cloud_banks * (1.0 - smoothstep(0.025, 0.31, direction.y));
	float air_extinction = mix(0.015, 0.033, cloud_banks) + 0.052 * dust_density + 0.036 * low_bank;
	float haze = (1.0 - projected) * (1.0 - exp(-sample_distance * air_extinction));
	radiance = mix(radiance, sky_color, haze);
	if (projected < 1.0) {
		radiance += dynamic_2d_forward_scatter(direction, sun_dir, solar, density, coordinates)
			* (1.0 - projected) * mix(1.0, 0.62, haze);
	}
	if (projected > 0.0 && daylight > 0.0) {
		radiance += dynamic_2d_projected_sun_shine(
			direction, sun_dir, sky_color, direct, projected_depth, dome_visibility, coverage
		) * projected;
	}

	if (overcast > 0.0) {
		vec2 dome_offset = dynamic_2d_sky_dome_offset(direction, 9.0);
		vec2 deck_point = cloud_observer_position_km.xz + mix(plane_offset, dome_offset, view_from_below);
		vec2 deck_uv = dynamic_2d_cloud_coordinates(deck_point, displacement, false);
		vec3 blanket = dynamic_2d_deck_illumination(direction, sun_dir, lunar, ambient);
		blanket *= dynamic_2d_grayscale_overcast(deck_uv, mass, direction.y);
		radiance = mix(radiance, blanket, overcast);
	}
	if (night_banks > 0.0 && projected > 0.0) {
		// At night the projected banks scatter the same directional sky light visible
		// through their gaps. Vary their response across the depth of the sheet.
		float scattered_fraction = 1.0 - exp(-1.6 * projected_depth);
		vec3 scattered = night_background * (1.0 - 0.32 * scattered_fraction);
		radiance = mix(radiance, scattered, night_banks * projected);
	}
	radiance *= cloud_fill_at(sun_dir.y);
	radiance += planet_weather_scattering(direction) * 0.06;
	radiance += cloud_flash_radiance(direction * sample_distance, radiance, density, flash_in_direction(direction));
	return vec4(radiance * alpha, alpha);
}

vec4 dynamic_2d_ambient_deck(
	vec3 direction, vec3 sun_dir, vec3 moon_dir, vec2 displacement,
	float coverage, float lunar_illumination, float base_distance, vec3 night_background, float night_banks
) {
	float overcast = dynamic_2d_overcast_weight(coverage) * dynamic_2d_opacity;
	float horizon = smoothstep(DYNAMIC_2D_OVERCAST_HORIZON_CUTOFF, -0.003, direction.y);
	float height = dynamic_2d_base_km - altitude_at(cloud_observer_position_km);
	if (overcast <= 0.0 || (base_distance <= 0.0 && height <= 0.0)) {
		return vec4(0.0);
	}
	float below = smoothstep(0.0, 0.3, height);
	float deck_modulation = 1.0;
	if (below < 1.0) {
		vec2 point = cloud_observer_position_km.xz + direction.xz * max(base_distance, 0.0);
		vec2 uv = dynamic_2d_cloud_coordinates(point, displacement, false);
		deck_modulation += (texture(dynamic_2d_overcast_map, uv, 2.5).b - 0.396) * 0.6;
	}
	if (below > 0.0) {
		float projected = dynamic_2d_overcast_pattern(direction, dynamic_2d_base_km, displacement, 1.5 * night_banks);
		deck_modulation = mix(deck_modulation, projected, below);
		overcast *= horizon;
	}

	vec3 lunar = dynamic_2d_moon_radiance(sun_dir, moon_dir, lunar_illumination);
	vec3 ambient = vec3(0.0);
	if (sky_color_mode == 1) {
		ambient = simple_cloud_ambient_color(sun_dir, moon_dir, lunar_illumination) * 0.78;
	}
	vec3 radiance = dynamic_2d_deck_illumination(direction, sun_dir, lunar, ambient);
	if (sky_color_mode == 0) {
		float antisolar = smoothstep(0.12, 0.75, -sky_horizontal_alignment(direction, sun_dir));
		float low_sun = 1.0 - smoothstep(0.48, 0.82, sun_dir.y);
		radiance *= mix(1.0, 0.73, antisolar * low_sun);

		// The first veil admits more colored atmosphere than the fully closed deck.
		float open_deck = 1.0 - clamp((coverage - 0.5) / 0.2, 0.0, 1.0);
		radiance *= mix(vec3(1.0), vec3(1.80, 2.12, 2.17), open_deck);
		float scattered_daylight = smoothstep(0.06, 0.20, sun_dir.y) * (1.0 - smoothstep(0.27, 0.48, sun_dir.y));
		radiance *= 1.0 + 0.56 * open_deck * antisolar * scattered_daylight;
		float twilight = smoothstep(-0.13, 0.0, sun_dir.y) * (1.0 - smoothstep(0.0, 0.13, sun_dir.y));
		radiance += vec3(0.0027, 0.0027, 0.0038) * twilight * open_deck;

		// Near-horizontal rays cross a longer path through a continuous bank.
		float grazing = 1.0 - smoothstep(0.03, 0.20, direction.y);
		float dense_deck = smoothstep(0.56, 0.70, coverage);
		float dust_visibility = 1.0 - smoothstep(0.02, 0.12, dust_density);
		float sunlight = smoothstep(0.035, 0.18, sun_dir.y);
		float low_sun_grazing = 1.0 - smoothstep(0.25, 0.68, sun_dir.y);
		float partial_deck = 1.0 - smoothstep(0.70, 0.90, coverage);
		float attenuation = mix(0.14, 0.28, low_sun_grazing) + 0.10 * partial_deck;
		radiance *= 1.0 - attenuation * dense_deck * grazing * sunlight * dust_visibility;
	}
	radiance *= deck_modulation;
	if (night_banks > 0.0) {
		// The separate veil carries broad, softly filtered variations across both sheets and gaps.
		float veil_light = 0.96 + (deck_modulation - 1.0) * 2.4;
		vec3 veil = night_background * max(veil_light, 0.0);
		radiance = mix(radiance, veil, night_banks);
	}
	radiance *= cloud_fill_at(sun_dir.y);
	radiance += planet_weather_scattering(direction) * 0.06;
	float fog_distance = base_distance <= 0.0 ? CLOUD_MAX_TRACE_DISTANCE_KM : min(base_distance, CLOUD_MAX_TRACE_DISTANCE_KM);
	radiance += cloud_flash_radiance(direction * fog_distance, radiance, 1.0, flash_in_direction(direction));
	return vec4(radiance * overcast, overcast);
}

// Two advected maps projected onto separate curved sheets in world space.
vec4 shade_dynamic_2d_clouds(
	vec3 direction, vec3 sky_color, vec3 sun_dir, vec3 moon_dir, vec2 displacement,
	float coverage, float lunar_illumination, bool radiance_bake, out float sun_cloud_mask
) {
	sun_cloud_mask = 0.0;
	if (coverage <= 0.0 || dynamic_2d_opacity <= 0.0) {
		return vec4(0.0);
	}
	float latitude = smoothstep(0.025, 0.9, max(direction.y, 0.0));
	coverage = clamp(coverage * mix(dynamic_2d_horizon_density, dynamic_2d_zenith_density, latitude), 0.0, 1.0);
	if (coverage <= 0.0) {
		return vec4(0.0);
	}
	float base_distance = cloud_layer_distance(direction, dynamic_2d_base_km);
	float night_banks = 0.0;
	float bank_filter = 0.0;
	if (!radiance_bake && sky_color_mode == 0 && dynamic_2d_packed_density) {
		float clear_air = 1.0 - smoothstep(0.035, 0.27, dust_density);
		float broken_banks = smoothstep(0.28, 0.45, coverage) * (1.0 - smoothstep(0.62, 0.78, coverage));
		float deep_night = smoothstep(0.22, 0.49, -sun_dir.y);
		float twilight = 0.54 * (1.0 - smoothstep(-0.02, 0.08, sun_dir.y));
		night_banks = max(deep_night, twilight) * broken_banks * clear_air;
		// Distant banks already fade into the horizon. Keep the angular sampling at the
		// solar disk so visible-sheet filtering does not change its occultation.
		float overhead_banks = mix(0.65, 1.0, smoothstep(0.08, 0.34, direction.y));
		float solar_disk_region = smoothstep(0.94, 0.98, dot(direction, sun_dir));
		bank_filter = broken_banks * (1.0 - deep_night) * clear_air * overhead_banks * (1.0 - solar_disk_region);
	}
	vec3 night_background = vec3(0.0);
	if (night_banks > 0.0) {
		night_background = sky_color + night_sky_glow(direction, sun_dir.y, cloud_coverage, dust_density);
	}
	vec4 deck = vec4(0.0);
	if (dynamic_2d_packed_overcast) {
		deck = dynamic_2d_ambient_deck(direction, sun_dir, moon_dir, displacement,
			coverage, lunar_illumination, base_distance, night_background, night_banks);
		if (deck.a >= 1.0) {
			return deck;
		}
	}
	vec4 base = shade_dynamic_2d_cloud_sheet(
		direction, sky_color, sun_dir, moon_dir, lunar_illumination, displacement, coverage,
		dynamic_2d_base_km, base_distance, false, night_background, night_banks, bank_filter
	);
	vec4 layers = base;
	float sheet_alpha = base.a;
	if (dynamic_2d_upper_opacity > 0.0) {
		float upper_altitude = dynamic_2d_base_km + dynamic_2d_upper_separation_km;
		float upper_distance = cloud_layer_distance(direction, upper_altitude);
		vec4 upper = shade_dynamic_2d_cloud_sheet(
			direction, sky_color, sun_dir, moon_dir, lunar_illumination, displacement, coverage,
			upper_altitude, upper_distance, true, night_background, night_banks, bank_filter
		);
		sheet_alpha = max(sheet_alpha, upper.a);
		bool below_projected_sheets = dynamic_2d_packed_density
			&& altitude_at(cloud_observer_position_km) < dynamic_2d_base_km - 0.3;
		if (below_projected_sheets || (upper_distance > 0.0 && (base_distance <= 0.0 || upper_distance < base_distance))) {
			layers = upper + base * (1.0 - upper.a);
		} else {
			layers = base + upper * (1.0 - base.a);
		}
	}

	if (dynamic_2d_packed_density) {
		float layer_height = dynamic_2d_base_km - altitude_at(cloud_observer_position_km);
		float visibility = mix(1.0, dynamic_2d_dome_visibility(direction.y), smoothstep(0.0, 0.3, layer_height));
		layers *= visibility;
		sun_cloud_mask = sheet_alpha * visibility;
	}
	return deck + layers * (1.0 - deck.a);
}

mat2 static_cloud_yaw() {
	float yaw = radians(-static_cloud_yaw_degrees);
	float sine = sin(yaw);
	float cosine = cos(yaw);
	return mat2(vec2(cosine, -sine), vec2(sine, cosine));
}

vec2 static_cloud_dome_uv(vec3 direction, mat2 yaw) {
	vec2 horizontal = yaw * direction.xz;
	float radius = acos(clamp(direction.y, 0.0, 1.0)) / (0.5 * PI);
	float scaled_radius = pow(radius, 1.0 / max(static_cloud_scale, 0.20));
	return vec2(0.5) + 0.5 * horizontal * (scaled_radius / max(length(horizontal), 0.0001));
}

vec3 static_cloud_light_weights(vec3 light_dir, mat2 yaw) {
	vec2 horizontal = yaw * light_dir.xz;
	if (length(horizontal) < 0.001) {
		return vec3(1.0 / 3.0);
	}
	float azimuth = fract(atan(horizontal.y, horizontal.x) / TAU + 1.0);
	vec3 channels = vec3(0.0, 1.0 / 3.0, 2.0 / 3.0);
	vec3 angular_distance = abs(fract(vec3(azimuth) - channels + 0.5) - 0.5);
	vec3 directional_weights = max(vec3(1.0) - angular_distance * 3.0, vec3(0.0));
	float strength = smoothstep(-0.02, 0.15, light_dir.y)
		* smoothstep(0.10, 0.48, length(horizontal));
	return mix(vec3(1.0 / 3.0), directional_weights, strength);
}

// A baked cloud layout in sky directions. Only rotation, coverage, and illumination change it.
vec4 shade_static_cloud_layer(
	vec3 direction, vec3 sky_color, vec3 sun_dir, vec3 moon_dir, float coverage,
	float lunar_illumination
) {
	if (
		coverage <= 0.0 || static_cloud_opacity <= 0.0 || direction.y <= 0.0
		|| textureSize(static_cloud_dome_map, 0).x < 8
	) {
		return vec4(0.0);
	}
	mat2 yaw = static_cloud_yaw();
	vec2 coordinates = static_cloud_dome_uv(direction, yaw);
	vec4 packed_cloud = texture(static_cloud_dome_map, coordinates);
	float density = packed_cloud.a;
	float overcast = smoothstep(0.73, 1.0, coverage);
	float coverage_fade = smoothstep(0.015, 0.39, coverage);
	float opacity = mix(density * coverage_fade, 0.965, overcast);
	opacity *= smoothstep(0.004, 0.075, direction.y) * static_cloud_opacity;

	vec3 light_dir = sun_dir.y > -0.04 ? sun_dir : moon_dir;
	vec3 weights = static_cloud_light_weights(light_dir, yaw);
	float relief = dot(packed_cloud.rgb, weights);
	float shading = 0.038 + relief * relief * 0.83;
	float ambient_scale = mix(0.39, 0.93, relief);
	if (overcast > 0.0) {
		vec3 smoothed = textureLod(static_cloud_dome_map, coordinates, 5.5).rgb;
		shading = mix(shading, 0.16 + dot(smoothed, weights) * 0.28, overcast);
		ambient_scale = mix(ambient_scale, 0.79, overcast);
		if (static_overcast_strength > 0.0) {
			float texture_light = texture(static_overcast_texture, coordinates).r;
			float variation = mix(1.0, texture_light, overcast * static_overcast_strength);
			shading *= variation;
			ambient_scale *= variation;
		}
	}
	float distance = min(static_cloud_altitude_km / max(direction.y, 0.04), 50.0);
	vec3 radiance = layered_cloud_lighting(
		direction, sky_color, sun_dir, moon_dir, lunar_illumination, static_cloud_altitude_km,
		distance, density, shading, ambient_scale
	);
	return vec4(radiance * opacity, opacity);
}
