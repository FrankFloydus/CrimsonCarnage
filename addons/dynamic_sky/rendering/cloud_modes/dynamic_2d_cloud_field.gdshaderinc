group_uniforms Clouds_Dynamic_2D;
// Tileable density. Packed maps use red and green at different spatial scales.
uniform sampler2D dynamic_2d_cloud_map : hint_default_black, filter_linear_mipmap, repeat_enable;
uniform bool dynamic_2d_packed_density = false;
uniform float dynamic_2d_density_gain : hint_range(0.1, 4.0, 0.01) = 1.0;
// Detail for the underside of overcast. Read blue from packed maps and red from grayscale maps.
uniform sampler2D dynamic_2d_overcast_map : hint_default_white, filter_linear_mipmap, repeat_enable;
uniform bool dynamic_2d_packed_overcast = false;
uniform float dynamic_2d_base_km : hint_range(0.25, 8.0, 0.05) = 1.25;
uniform float dynamic_2d_scale : hint_range(0.25, 4.0, 0.05) = 1.25;
// Starting position of the cloud pattern in UV space before wind moves it.
uniform vec2 dynamic_2d_pattern_phase = vec2(0.12, 0.756);
uniform float dynamic_2d_opacity : hint_range(0.0, 1.0, 0.01) = 1.0;
uniform float dynamic_2d_upper_separation_km : hint_range(0.1, 6.0, 0.05) = 1.6;
uniform float dynamic_2d_upper_opacity : hint_range(0.0, 1.0, 0.01) = 0.24;
uniform float dynamic_2d_lower_edge_softness : hint_range(0.05, 4.0, 0.05) = 1.0;
uniform float dynamic_2d_upper_edge_softness : hint_range(0.05, 4.0, 0.05) = 1.0;
uniform float dynamic_2d_horizon_softness : hint_range(0.05, 3.0, 0.05) = 1.0;
uniform float dynamic_2d_horizon_density : hint_range(0.0, 2.0, 0.01) = 1.0;
uniform float dynamic_2d_zenith_density : hint_range(0.0, 2.0, 0.01) = 1.0;
group_uniforms;

const float DYNAMIC_CLOUD_TILE_KM = 32.0;
const float DYNAMIC_CLOUD_FORMATION_TILE_KM = 11.0;
// Continuous cloud can still be seen behind finite geometry just below the mathematical horizon.
const float DYNAMIC_2D_OVERCAST_HORIZON_CUTOFF = -0.045;

vec2 dynamic_2d_cloud_coordinates(vec2 world_xz_km, vec2 displacement, bool upper_sheet) {
	vec2 coordinates = world_xz_km * dynamic_2d_scale / DYNAMIC_CLOUD_FORMATION_TILE_KM;
	vec2 drift = displacement / DYNAMIC_CLOUD_FORMATION_TILE_KM;
	if (upper_sheet) {
		return mat2(vec2(0.82, 0.46), vec2(-0.46, 0.82)) * coordinates * 0.68
			+ drift * 2.0 + dynamic_2d_pattern_phase + vec2(0.29, -0.45);
	}
	return coordinates + drift + dynamic_2d_pattern_phase;
}

float dynamic_2d_cloud_density(vec2 coordinates, float mip_bias) {
	if (dynamic_2d_packed_density) {
		vec2 secondary_coordinates = coordinates * 0.35;
		float primary_density = texture(dynamic_2d_cloud_map, coordinates, mip_bias).r;
		float secondary_density = texture(dynamic_2d_cloud_map, secondary_coordinates, mip_bias).g;
		return primary_density * secondary_density;
	}

	// Replace the seam region with an interior sample before the texture wraps.
	vec2 within_tile = fract(coordinates);
	vec2 edge_distance = min(within_tile, 1.0 - within_tile);
	vec2 interior = smoothstep(vec2(0.025), vec2(0.17), edge_distance);
	float density = texture(dynamic_2d_cloud_map, coordinates, mip_bias).r;
	float shifted_x = texture(dynamic_2d_cloud_map, coordinates + vec2(0.5, 0.0), mip_bias).r;
	float shifted_y = texture(dynamic_2d_cloud_map, coordinates + vec2(0.0, 0.5), mip_bias).r;
	float shifted_xy = texture(dynamic_2d_cloud_map, coordinates + vec2(0.5), mip_bias).r;
	return mix(
		mix(shifted_xy, shifted_y, interior.x),
		mix(shifted_x, density, interior.x),
		interior.y
	);
}

float dynamic_2d_cloud_density(vec2 coordinates) {
	return dynamic_2d_cloud_density(coordinates, 0.0);
}

vec2 dynamic_2d_cloud_detail_coordinates(vec2 coordinates) {
	return mat2(vec2(0.79, 0.61), vec2(-0.61, 0.79)) * coordinates * 2.85 + vec2(0.57, 0.16);
}

float dynamic_2d_cloud_formation(vec2 coordinates, float mip_bias) {
	// Filter dense banks more than isolated cloudlets so small opacity steps merge smoothly.
	float bank_filter = smoothstep(0.34, 0.52, cloud_coverage) * 1.65 + mip_bias;
	float mass = dynamic_2d_cloud_density(coordinates, bank_filter) * dynamic_2d_density_gain;
	if (dynamic_2d_packed_density) {
		return clamp(mass, 0.0, 1.0);
	}
	vec2 detail_uv = dynamic_2d_cloud_detail_coordinates(coordinates);
	float detail = dynamic_2d_cloud_density(detail_uv, 1.4 + bank_filter) * dynamic_2d_density_gain;
	return clamp(mass * mix(0.57, 1.20, clamp(detail, 0.0, 1.0)), 0.0, 1.0);
}

float dynamic_2d_cloud_formation(vec2 coordinates) {
	return dynamic_2d_cloud_formation(coordinates, 0.0);
}

float dynamic_2d_overcast_weight(float coverage) {
	if (dynamic_2d_packed_overcast) {
		float open_sky = 1.0 - clamp((3.0 * coverage - 1.3) / 1.2, 0.0, 1.0);
		return 1.0 - open_sky * open_sky * open_sky;
	}
	return smoothstep(0.53, 0.69, coverage);
}

float dynamic_2d_cloud_thickness(float mass, float coverage, bool upper_sheet) {
	float influence = clamp(coverage, 0.0, 1.0);
	float sparse_clouds = smoothstep(0.12, 0.30, influence) * (1.0 - smoothstep(0.30, 0.49, influence));
	float cloud_banks = smoothstep(0.32, 0.50, influence);
	float threshold = pow(1.0 - 4.2 * influence / 6.5, 3.0) - 0.15;
	if (dynamic_2d_packed_density) {
		threshold += 0.025 * sparse_clouds + 0.084 * cloud_banks;
	} else {
		threshold += 0.205 * sparse_clouds;
	}
	float softness = max(upper_sheet ? dynamic_2d_upper_edge_softness : dynamic_2d_lower_edge_softness, 0.05);
	float edge_start = threshold - mix(0.025, 0.16, cloud_banks) * softness;
	float edge_end = threshold + mix(0.145, 0.19, cloud_banks) * softness;
	float density = smoothstep(edge_start, edge_end, mass);
	// Sparse clouds grow out of optical fringes before opaque cores fill in.
	density *= smoothstep(0.025, 0.41, influence) * mix(1.0, 0.965, cloud_banks);
	if (!upper_sheet) {
		density = mix(density, 0.075 + 0.925 * density, cloud_banks);
		if (!dynamic_2d_packed_overcast) {
			density = mix(density, 0.985 + 0.015 * density, dynamic_2d_overcast_weight(influence));
		}
	}
	return density;
}
