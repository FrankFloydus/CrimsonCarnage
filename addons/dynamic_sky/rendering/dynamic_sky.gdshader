shader_type sky;
render_mode use_half_res_pass;

group_uniforms Runtime;
// Normalized world-space directions from the observer toward the sun and moon.
uniform vec3 sun_direction = vec3(0.0, 0.7071068, -0.7071068);
uniform vec3 moon_direction = vec3(0.0, -0.7071068, 0.7071068);
// Lunar synodic phase. 0 and 1 are new moon, 0.5 is full moon.
uniform float moon_phase : hint_range(0.0, 1.0) = 0.5;
uniform bool celestial_moon_light_enabled = true;
// Rotation from world directions into the coordinates of the star field.
uniform mat3 star_rotation = mat3(1.0);
// Observer position relative to the rig's sea-level origin, in kilometers.
uniform vec3 cloud_observer_position_km = vec3(0.0);
// Nighttime Storm scales only the lighting cubemap.
uniform float night_storm_irradiance : hint_range(0.0, 1.0) = 1.0;
// Weather-profile weight and isotropic atmosphere light for the visible volume.
uniform float daylight_cloud_transport : hint_range(0.0, 1.0) = 0.0;
uniform vec3 daylight_cloud_distant_sky = vec3(0.0);
// Brief lightning illumination of the visible sky and cloud cover.
uniform float lightning_flash : hint_range(0.0, 1.0) = 0.0;
// Normalized direction toward a nearby bolt. Zero uses broad cloud lightning.
uniform vec3 lightning_direction = vec3(0.0);
// Position of a visible strike relative to the observer, in kilometers. Zero uses angular lighting.
uniform vec3 lightning_position_km = vec3(0.0);
// Distance in kilometers at which the local cloud flash decays to about a third.
uniform float lightning_radius_km : hint_range(0.05, 2.0, 0.01) = 0.41;
// Multiplier on scattered lightning light inside the cloud volume.
uniform float lightning_cloud_strength : hint_range(0.0, 1.5, 0.01) = 0.78;
// Strength of the suspended mineral haze.
uniform float dust_density : hint_range(0.0, 1.0) = 0.0;
// Daylight scattering in the visible dust sky, separate from the lighting cubemap.
uniform float daylight_dust_scattering_scale = 1.0;
// Visible radiance of distant mineral haze under a high moon.
uniform vec3 moonlit_dust_fog_radiance = vec3(0.0);
uniform float moonlit_dust_fog_weight : hint_range(0.0, 1.0, 0.01) = 0.0;
// Native distance-fog radiance and visible blend for severe terrestrial weather.
uniform vec3 horizon_fog_radiance = vec3(0.0);
uniform float horizon_fog_strength : hint_range(0.0, 1.0) = 0.0;
// Vertical ray components where the distance-fog blend begins and finishes fading out.
uniform vec2 horizon_fog_direction_y_range = vec2(0.13, 0.54);
// Visible daytime haze can scatter light without increasing reflected or indirect sky light.
uniform float daylight_visibility_haze_weight : hint_range(0.0, 1.0, 0.01) = 0.0;
uniform vec3 daylight_visibility_horizon_radiance = vec3(0.30, 0.39, 0.57);
uniform vec3 daylight_visibility_zenith_radiance = vec3(0.28, 0.36, 0.54);

group_uniforms Atmosphere;
// Baked RGB single-scattered radiance and approximate multiple-scattering fill.
uniform sampler3D atmosphere_view : filter_linear, repeat_disable;
// Baked RGB transmittance from a given altitude and direction to space.
uniform sampler2D atmosphere_transmittance : filter_linear, repeat_disable;
// Exposure multiplier for the scattered sky background.
uniform float atmosphere_exposure : hint_range(0.1, 4.0, 0.01) = 0.52;
// Art tint for daylight overhead and at the horizon.
uniform vec3 sky_zenith : source_color = vec3(0.16, 0.39, 0.68);
uniform vec3 sky_horizon : source_color = vec3(0.68, 0.79, 0.91);
// Ground reflection color below the horizon where no geometry covers the sky.
uniform vec3 sky_ground : source_color = vec3(0.29, 0.33, 0.39);

group_uniforms Celestials;
// Angular radii of the disks in degrees.
uniform float sun_angular_radius : hint_range(0.1, 4.0, 0.05) = 0.27;
uniform float moon_angular_radius : hint_range(0.1, 4.0, 0.05) = 0.95;
// Brightness multiplier for the fixed star field. Zero hides stars.
uniform float star_brightness : hint_range(0.0, 4.0, 0.05) = 1.0;

group_uniforms Cloud_Volume;
// Balanced traces at half resolution. High traces denser rays at full resolution.
uniform int volumetric_quality : hint_enum("Balanced", "High") = 0;
// Albedo tint of directly lit clouds and ambient tint inside their shadows.
uniform vec3 cloud_light : source_color = vec3(0.93, 0.95, 0.98);
uniform vec3 cloud_shadow : source_color = vec3(0.34, 0.40, 0.48);
// Balanced ray sample budget. High permits up to three times as many view samples.
uniform int cloud_steps : hint_range(12, 96, 1) = 64;
// Horizontal frequency of the upper cloud wisps.
uniform float high_cloud_scale : hint_range(0.5, 16.0, 0.1) = 3.0;
// Peak opacity of the cirrus layer before its local density and weather fades.
uniform float high_cloud_amount : hint_range(0.0, 0.75, 0.01) = 0.0;
group_uniforms;

group_uniforms Cloud_Fill;
uniform vec3 cloud_fill_day : source_color = vec3(1.0);
uniform vec3 cloud_fill_twilight : source_color = vec3(1.0);
uniform vec3 cloud_fill_night : source_color = vec3(1.0);
group_uniforms;

// Visual only. The ground shadow and in-cloud fog passes continue to use the main volume.
const int MAX_EXTRA_CLOUD_LAYERS = 4;
uniform int extra_cloud_layer_count = 0;
uniform vec4 extra_cloud_layer_shapes[4]; // Base and thickness (km), formation size, extinction multiplier.
uniform vec4 extra_cloud_layer_styles[4]; // Phase offset, fixed coverage (-1 inherits), inherited coverage multiplier.

group_uniforms Planet_Weather_Lighting;
const int MAX_PLANET_WEATHER_LIGHTS = 4;
uniform int planet_weather_light_count = 0;
uniform vec4 planet_weather_light_directions[4];
uniform vec4 planet_weather_light_colors[4];
group_uniforms;

#include "res://addons/dynamic_sky/rendering/cloud_density.gdshaderinc"
#include "res://addons/dynamic_sky/rendering/sky_look.gdshaderinc"
#include "res://addons/dynamic_sky/rendering/optional_sky_layers.gdshaderinc"
#include "res://addons/dynamic_sky/rendering/color_modes/simplified_color.gdshaderinc"
#include "res://addons/dynamic_sky/rendering/atmospheric_optics/rainbow.gdshaderinc"

float hash_point(vec3 point) {
	vec3 phase = fract(point * vec3(0.1031, 0.1137, 0.1379));
	phase += dot(phase, phase.yzx + 19.19);
	return fract((phase.x + phase.y) * phase.z);
}

vec3 transmission_to_space(float cosine, float altitude) {
	float u = (sign(cosine) * sqrt(abs(cosine)) + 0.5) / 1.5;
	float v = sqrt(clamp(altitude * 0.01, 0.0, 1.0));
	vec2 uv = (clamp(vec2(u, v), vec2(0.0), vec2(1.0)) * vec2(191.0, 95.0) + 0.5) / vec2(192.0, 96.0);
	return pow(textureLod(atmosphere_transmittance, uv, 0.0).rgb, vec3(2.2));
}

float moon_illumination() {
	return celestial_moon_light_enabled ? 0.5 * (1.0 - cos(TAU * moon_phase)) : 0.0;
}

vec3 planet_weather_scattering(vec3 direction) {
	vec3 radiance = vec3(0.0);
	int count = min(planet_weather_light_count, MAX_PLANET_WEATHER_LIGHTS);
	for (int index = 0; index < count; index++) {
		float lightward = max(dot(direction, planet_weather_light_directions[index].xyz), 0.0);
		float phase = 0.15 + 0.85 * pow(lightward, 6.0);
		radiance += planet_weather_light_colors[index].rgb * phase;
	}
	return radiance;
}

vec3 planet_atmosphere_scattering(vec3 direction) {
	vec3 scattering = planet_weather_scattering(direction)
		* (0.008 + 0.032 * (1.0 - sqrt(max(direction.y, 0.0))));
	return sky_color_mode == 1 ? scattering * smoothstep(0.0, 0.03, direction.y) : scattering;
}

float flash_in_direction(vec3 direction) {
	if (dot(lightning_direction, lightning_direction) < 0.001) {
		return lightning_flash * 0.45;
	}
	float alignment = max(dot(direction, lightning_direction), 0.0);
	return lightning_flash * (0.045 + 0.76 * pow(alignment, 13.0));
}

vec3 cloud_flash_radiance(vec3 position, vec3 light, float density, float angular_flash) {
	if (lightning_flash <= 0.0 || lightning_cloud_strength <= 0.0) {
		return vec3(0.0);
	}
	float strength = angular_flash * 0.62;
	if (dot(lightning_position_km, lightning_position_km) >= 0.001) {
		vec3 displacement = position - lightning_position_km;
		float inverse_radius = 1.0 / lightning_radius_km;
		float local_falloff = exp(-dot(displacement, displacement) * inverse_radius * inverse_radius);
		strength = angular_flash * 0.07;
		if (local_falloff > 0.012) {
			vec3 midpoint = cloud_observer_position_km + (position + lightning_position_km) * 0.5;
			float blocking = cloud_density_at(midpoint, altitude_at(midpoint), cloud_coverage_at(midpoint), false);
			float transmission = exp(-blocking * cloud_extinction * length(displacement) * 0.63);
			strength += lightning_flash * local_falloff * (0.28 + 0.72 * transmission);
		}
	}
	float scatter = 0.52 + 0.48 * sqrt(clamp(density, 0.0, 1.0));
	vec3 addition = vec3(0.21, 0.29, 0.43) * strength * scatter * lightning_cloud_strength;
	float headroom = max(0.74 - max(light.r, max(light.g, light.b)), 0.0);
	return addition * min(1.0, headroom / max(addition.b, 0.0001));
}

float low_sun_strength() {
	float sun_y = sun_direction.y;
	return smoothstep(-0.052, 0.011, sun_y) * (1.0 - smoothstep(0.043, 0.24, sun_y));
}

vec3 atmosphere(vec3 direction) {
	vec3 planet_scatter = planet_atmosphere_scattering(direction);
	if (sky_color_mode == 1) {
		float coverage = cloud_mode == 2 ? 0.0 : cloud_coverage;
		return simple_sky_color(direction, sun_direction, moon_direction, moon_illumination(), coverage, dust_density)
			+ planet_scatter;
	}
	float view_y = max(direction.y, 0.0);
	float sun_y = clamp(sun_direction.y, -1.0, 1.0);
	float horizontal = length(direction.xz) * length(sun_direction.xz);
	float azimuth = acos(clamp(dot(direction.xz, sun_direction.xz) / max(horizontal, 0.00001), -1.0, 1.0));
	float u = azimuth / PI;
	float v = sqrt(view_y);
	float w = clamp((sign(sun_y) * sqrt(abs(sun_y)) + 0.6) / 1.6, 0.0, 1.0);
	vec3 uvw = (vec3(u, v, w) * vec3(127.0, 79.0, 63.0) + 0.5) / vec3(128.0, 80.0, 64.0);
	vec3 encoded = textureLod(atmosphere_view, uvw, 0.0).rgb;
	vec3 radiance = (pow(vec3(97.0), encoded) - 1.0) * (atmosphere_exposure / 24.0);
	vec3 palette = mix(sky_horizon, sky_zenith, v);
	vec3 tint = palette / max(dot(palette, vec3(0.2126, 0.7152, 0.0722)), 0.08);
	radiance *= mix(vec3(1.0), tint, 0.15) * vec3(1.06, 0.91, 0.73);
	float sunward = max(dot(direction, sun_direction), 0.0);
	float daylight = smoothstep(-0.075, 0.085, sun_y);
	float horizon_reduction = mix(0.51, 1.0, smoothstep(0.0, 0.39, view_y));
	radiance *= mix(mix(0.22, 1.0, pow(sunward, 4.0)), 1.0, daylight) * horizon_reduction;
	// Aerosols close to the horizon spread low-angle sunlight into a broad warm glow.
	radiance += vec3(1.41, 0.72, 0.27) * (pow(sunward, 20.0) + 0.28 * pow(sunward, 5.0)) * exp(-view_y * 3.5) * low_sun_strength();

	float night = 1.0 - smoothstep(-0.18, 0.02, sun_y);
	float blue_hour = smoothstep(-0.20, -0.10, sun_y) * (1.0 - smoothstep(-0.065, 0.025, sun_y));
	radiance += vec3(0.026, 0.019, 0.064) * (0.61 + 0.52 * (1.0 - v)) * blue_hour;
	float moon_high = smoothstep(0.0, 0.35, moon_direction.y);
	float moonward = max(dot(direction, moon_direction), 0.0);
	radiance += night * (vec3(0.0055, 0.0098, 0.031)
		+ vec3(0.0045, 0.0078, 0.019) * (1.0 - v)
		+ vec3(0.018, 0.027, 0.048) * pow(moonward, 52.0) * moon_high * moon_illumination());

	float day = smoothstep(-0.18, 0.15, sun_y);
	float storm_haze = cloud_mode == 2 ? 0.0 : smoothstep(0.76, 1.0, cloud_coverage) * (1.0 - smoothstep(0.015, 0.38, view_y));
	vec3 storm_light = mix(vec3(0.006, 0.012, 0.027), vec3(0.105, 0.151, 0.237), day);
	radiance = mix(radiance, storm_light, storm_haze * 0.89);
	float dust_scattering_scale = AT_CUBEMAP_PASS ? 1.0 : daylight_dust_scattering_scale;
	vec3 dust_scatter = mix(vec3(0.012, 0.008, 0.005), vec3(0.190, 0.153, 0.116) * dust_scattering_scale, day);
	float dusty_air = dust_density * mix(0.98, 0.90, smoothstep(0.0, 0.65, view_y));
	radiance = mix(radiance, dust_scatter, dusty_air);
	radiance += planet_scatter;
	vec3 ground = sky_ground * mix(0.004, 0.34, day);
	return mix(radiance, ground, smoothstep(0.0, 0.085, -direction.y));
}

float star_field(vec3 direction) {
	vec3 point = direction * 176.0;
	vec3 cell = floor(point);
	float brightness = hash_point(cell);
	float stellar_band = 1.0 - smoothstep(0.0, 0.42, abs(dot(direction, vec3(0.74, 0.41, 0.53))));
	float threshold = mix(0.979, 0.947, stellar_band);
	if (brightness < threshold) {
		return 0.0;
	}
	vec3 center = vec3(
		hash_point(cell + vec3(7.0, 0.0, 0.0)),
		hash_point(cell + vec3(0.0, 13.0, 0.0)),
		hash_point(cell + vec3(0.0, 0.0, 23.0))
	);
	center = mix(vec3(0.23), vec3(0.77), center);
	float strength = (brightness - threshold) / (1.0 - threshold);
	float radius = mix(0.11, 0.23, strength);
	float distance_to_center = length(fract(point) - center);
	return (1.0 - smoothstep(radius * 0.18, radius, distance_to_center)) * mix(0.06, 1.0, strength * strength);
}

#include "res://addons/dynamic_sky/rendering/celestial_appearance.gdshaderinc"

float cloud_layer_distance(vec3 direction, float altitude) {
	vec2 layer = cloud_shell_hits(cloud_observer_position_km, direction, altitude);
	float distance = layer.x >= 0.0 ? layer.x : layer.y;
	vec2 ground = cloud_shell_hits(cloud_observer_position_km, direction, 0.0);
	if (ground.x >= 0.0 && ground.x < ground.y && ground.x < distance) {
		return -1.0;
	}
	return distance;
}

float light_through_cloud(vec3 position, vec3 light_dir, vec2 weather, float source_coverage) {
	float optical_depth = 0.0;
	float coverage_weight = pow(clamp((source_coverage - 1.3) / 0.7, 0.0, 1.0), 2.0);
	float altitude_weight = clamp((abs(light_dir.y) - 0.15) / 0.60, 0.0, 1.0);
	float reach = 0.5 * (2.4 / low_cloud_scale) * mix(mix(1.0, 0.25, altitude_weight), mix(3.0, 0.35, altitude_weight), coverage_weight);
	float previous = 0.0;
	for (int index = 0; index < 12; index++) {
		float edge = float(index + 1) / 12.0;
		edge *= edge;
		float segment = (edge - previous) * reach;
		float distance = (previous + (edge - previous) * 0.5) * reach;
		vec3 point = position + light_dir * distance;
		float height = altitude_at(point);
		if (height >= cloud_base_km + cloud_thickness_km) {
			break;
		}
		float density = cloud_density_at(point, height, weather, false);
		optical_depth += density * segment;
		previous = edge;
	}
	return optical_depth * cloud_extinction;
}

float phase_lobe(float cosine, float eccentricity) {
	float denominator = 1.0 + eccentricity * eccentricity - 2.0 * eccentricity * cosine;
	return (1.0 - eccentricity * eccentricity) / pow(max(denominator, 0.02), 1.5);
}

vec4 upper_clouds(vec3 direction, float distance, vec3 sky_color, vec3 light_color, float daylight) {
	if (distance < 0.0 || high_cloud_amount <= 0.0) {
		return vec4(0.0);
	}
	vec2 point = cloud_observer_position_km.xz + direction.xz * distance;
	vec2 drift = cloud_offset / 128.0;
	vec2 streak_uv = vec2(point.x + point.y * 0.62, point.y - point.x * 0.62);
	streak_uv *= vec2(0.0032, 0.011) * high_cloud_scale;
	streak_uv += drift + vec2(0.19, 0.44);
	float mask = textureLod(cloud_weather, streak_uv, 0.0).b;
	float streak = textureLod(cloud_weather, streak_uv * 2.0 + vec2(0.38, 0.21), 0.0).b;
	float region = textureLod(cloud_weather, point / 176.0 + drift + vec2(0.21, 0.60), 0.0).r;
	float density = smoothstep(0.44, 0.64, mask * 0.81 + streak * 0.19);
	float coverage_fade = smoothstep(0.30, 0.66, cloud_coverage);
	density *= smoothstep(0.48, 0.65, region) * smoothstep(0.025, 0.19, abs(direction.y)) * coverage_fade * high_cloud_amount;
	vec3 radiance = mix(vec3(0.003, 0.005, 0.009), cloud_shadow * 0.84, daylight) + light_color * 0.40;
	radiance = mix(radiance, sky_color, 1.0 - exp(-distance * 0.005));
	return vec4(radiance * density, density);
}

vec3 cloud_fill_at(float elevation) {
	float above_night = smoothstep(-0.15, -0.035, elevation);
	float at_day = smoothstep(0.035, 0.30, elevation);
	return mix(mix(cloud_fill_night, cloud_fill_twilight, above_night), cloud_fill_day, at_day);
}

vec4 trace_main_cloud_layer(vec3 direction, bool high_quality, out float first_distance) {
	vec3 sky_color = atmosphere(direction);
	float sunlight = smoothstep(-0.075, 0.045, sun_direction.y);
	float daylight = smoothstep(-0.10, 0.14, sun_direction.y);
	float global_overcast = smoothstep(0.63, 1.0, cloud_coverage);
	vec3 light_dir = sunlight > 0.025 ? sun_direction : moon_direction;
	float light_cosine = dot(direction, light_dir);
	float forward_phase = phase_lobe(light_cosine, mix(0.68, 0.85, sunlight));
	float broad_phase = phase_lobe(light_cosine, 0.4);
	float light_elevation_weight = clamp((abs(light_dir.y) - 0.1) / 0.2, 0.0, 1.0);
	vec3 solar = transmission_to_space(sun_direction.y, cloud_base_km + cloud_thickness_km) * sunlight;
	solar *= exp(-dust_density * vec3(1.49, 1.72, 2.01));
	vec3 lunar = vec3(0.065, 0.103, 0.18) * (1.0 - sunlight)
		* smoothstep(0.0, 0.20, moon_direction.y) * moon_illumination();
	vec3 light_color = cloud_light * (solar * 0.089524655 + lunar * 0.10);
	float shadow_luma = dot(cloud_shadow, vec3(0.2126, 0.7152, 0.0722));
	vec3 ambient = mix(vec3(0.0022, 0.004, 0.009), mix(cloud_shadow, vec3(shadow_luma), 0.55) * mix(0.85, 0.96, global_overcast), daylight);
	ambient += vec3(0.018, 0.025, 0.036) * daylight;
	float forward_twilight = pow(max(dot(direction, sun_direction), 0.0), 6.0) * low_sun_strength();
	ambient += vec3(0.37, 0.182, 0.071) * forward_twilight * (1.0 - dust_density * 0.69);
	if (sky_color_mode == 1) {
		float lunar_strength = moon_illumination();
		light_color = cloud_light * simple_cloud_direct_color(sun_direction, moon_direction, lunar_strength)
			* 0.089524655 * exp(-dust_density * vec3(1.49, 1.72, 2.01));
		ambient = simple_cloud_ambient_color(sun_direction, moon_direction, lunar_strength) * mix(0.54, 0.61, global_overcast);
	}
	if (sky_color_mode == 0) {
		// Noon base derived from the resolved source top/bottom emission, before their height scale.
		vec3 noon_ambient = vec3(0.06061865, 0.09131417, 0.15987535);
		float day_mix = clamp(sun_direction.y / 0.30, 0.0, 1.0);
		float twilight_mix = smoothstep(-0.11, 0.035, sun_direction.y);
		float twilight_facing = mix(0.43, 1.0, pow(dot(direction, sun_direction) * 0.5 + 0.5, 2.0));
		vec3 night_ambient = vec3(0.0024, 0.0031, 0.0046) * (0.28 + 0.72 * moon_illumination());
		vec3 twilight_ambient = vec3(0.076, 0.038, 0.027) * twilight_facing;
		ambient = mix(mix(night_ambient, twilight_ambient, twilight_mix), noon_ambient, day_mix);
	}

	// The source cloud material has its own emission and uses distant atmosphere light in order zero.
	// Scale the measured noon material colors with the daylight approximation, retaining stock twilight.
	vec3 source_bottom = vec3(0.03277370, 0.04892615, 0.09433382);
	vec3 source_top = vec3(0.04916054, 0.04886687, 0.05778253);
	vec3 source_day_ratio = daylight_cloud_distant_sky / vec3(0.06781279, 0.12444532, 0.23523293);
	vec3 cloud_fill = cloud_fill_at(sun_direction.y);
	ambient *= cloud_fill;
	ambient += planet_weather_scattering(direction) * 0.06;
	vec3 distant_light = daylight_cloud_distant_sky * (0.25 * 0.7125 * daylight_cloud_transport) * cloud_fill;
	float direct_transport = mix(1.0, 1.1083333, daylight_cloud_transport);
	vec2 segment = cloud_shell_interval(cloud_observer_position_km, direction, CLOUD_MAX_TRACE_DISTANCE_KM);
	float start = segment.x;
	float end = segment.y;
	first_distance = start;
	if (start >= end) {
		return vec4(0.0);
	}
	float trace_length = end - start;
	int budget = high_quality ? cloud_steps * 3 : cloud_steps;
	float minimum_step = high_quality ? 0.010 : 0.030;
	float step_length = max(trace_length / float(budget), minimum_step);
	float distance = start;
	float flash = flash_in_direction(direction);
	float view_transmittance = 1.0;
	vec3 scattered = vec3(0.0);
	for (int index = 0; index < budget; index++) {
		if (distance >= end || view_transmittance < 0.012) {
			break;
		}
		// Clip the last segment without rescaling the preceding samples.
		float segment_length = min(step_length, end - distance);
		float sample_distance = distance + segment_length * 0.5;
		vec3 observer_relative_position = direction * sample_distance;
		vec3 position = cloud_observer_position_km + observer_relative_position;
		float height = altitude_at(position);
		vec2 weather = cloud_coverage_at(position);
		float visible_detail = min(0.75 / max(sample_distance, 0.001), 1.0);
		float local_coverage = cloud_coverage_for_position(position.xz);
		vec4 source_sample = cloud_source_field_at_coverage(position, height, true, visible_detail * 2.0, local_coverage);
		float density = source_sample.r * 1000.0 / max(cloud_extinction, 0.0001);
		if (density > 0.001) {
			float segment_transmittance = exp(-density * cloud_extinction * segment_length);
			float source_coverage = local_coverage * 3.0;
			float overcast = smoothstep(0.63, 1.0, local_coverage);
			float phase_blend = mix(0.65, 0.90, clamp((source_coverage - 1.7) / 0.4, 0.0, 1.0));
			float phase = mix(forward_phase, broad_phase, phase_blend);
			float scattering_contribution = 0.85 * mix(1.0, 0.85, clamp((source_coverage - 1.3) / 0.5, 0.0, 1.0));
			float scattering_occlusion = 0.5 * mix(0.8, mix(1.0, 0.75, clamp((source_coverage - 1.3) / 0.55, 0.0, 1.0)), light_elevation_weight);
			float light_optical_depth = light_through_cloud(position, light_dir, weather, source_coverage);
			float height_light = source_sample.g;
			float ambient_scale = mix(0.6375, 0.425, pow(1.0 - height_light, 3.0));
			float inner_emit_limit = mix(0.2, 0.08, clamp((source_coverage - 1.6) / 0.5, 0.0, 1.0));
			float emit_limit = mix(inner_emit_limit, 0.07, clamp(sample_distance / 6.872235, 0.0, 1.0));
			float norm_altitude = clamp((height-cloud_base_km)/cloud_thickness_km,0.0,1.0);
			float camera_layer_height = clamp((cloud_observer_position_km.y-cloud_base_km)/cloud_thickness_km,0.0,1.0);
			float sun_height = abs(sun_direction.y);
			float floor_color_strength = 0.96*(1.0-camera_layer_height)*mix(clamp((sun_height-0.07)/0.28,0.0,1.0),1.0,overcast);
			float cloudy_floor_variation = cloud_overcast_base_variation*0.8*mix(0.15,1.0,clamp((sun_height-0.07)/0.13,0.0,1.0));
			float floor_luminance = mix(1.0,clamp(pow(norm_altitude/(max(cloudy_floor_variation,0.72)*0.5),2.0),0.0,1.0),floor_color_strength*clamp(source_sample.a-1.65,0.0,1.0));
			vec2 projected_bottom = cloud_observer_position_km.xz + direction.xz * max(cloud_base_km-cloud_observer_position_km.y,0.0)/max(abs(direction.y),0.001);
			float turbulence = textureLod(cloud_weather,projected_bottom/7.123931875+cloud_offset*(18.0/128.0),0.0).r;
			float turbulence_strength = 0.48*clamp((source_coverage-1.8)/0.25,0.0,1.0)*clamp((cloud_base_km-cloud_observer_position_km.y)*100000.0,0.0,1.0);
			float turbulence_luminance = 1.0+(turbulence-0.5)*turbulence_strength;
			// Diffuse sky transport through the local cloud approximates a broad cone
			// with a lower effective optical depth than the direct light ray.
			float ambient_visibility = mix(0.53, 1.0, exp(-0.14 * light_optical_depth));
			vec3 emissive_per_meter = ambient * ambient_scale * min(source_sample.r, emit_limit)*floor_luminance*turbulence_luminance*ambient_visibility;
			if (daylight_cloud_transport > 0.0) {
				vec3 source_emission = mix(source_top, source_bottom, pow(1.0 - height_light, 3.0)) * source_day_ratio;
				source_emission *= min(source_sample.r, emit_limit) * floor_luminance * turbulence_luminance * cloud_fill;
				emissive_per_meter = mix(emissive_per_meter, source_emission, daylight_cloud_transport);
			}
			float single_alpha = 1.0 - segment_transmittance;
			float scattering_weight = 1.0;
			float extinction_weight = 1.0;
			float phase_weight = 1.0;
			float contribution_factor = scattering_contribution;
			float occlusion_factor = scattering_occlusion;
			float phase_factor = 0.4;
			float direct_integral = 0.0;
			vec3 emission_integral = vec3(0.0);
			for (int order = 0; order < 3; order++) {
				float order_phase = mix(1.0, phase, phase_weight);
				float alpha = 1.0 - exp(-density * cloud_extinction * segment_length * extinction_weight);
				direct_integral += scattering_weight * order_phase * exp(-light_optical_depth * extinction_weight) * alpha / max(extinction_weight, 0.0001);
				emission_integral += emissive_per_meter * alpha / max(source_sample.r * extinction_weight, 0.000001);
				scattering_weight *= contribution_factor;
				extinction_weight *= occlusion_factor;
				phase_weight = phase_factor;
				contribution_factor *= contribution_factor;
				occlusion_factor *= occlusion_factor;
				phase_factor *= phase_factor;
			}
			vec3 lighting = (emission_integral + light_color * direct_integral * direct_transport + distant_light * single_alpha) / max(single_alpha, 0.000001);
			lighting += cloud_flash_radiance(observer_relative_position, lighting, density, flash);
			float mean_altitude = max((cloud_observer_position_km.y+height)*0.5,0.0);
			vec3 air_extinction = vec3(0.005802,0.013558,0.033100)*exp(-mean_altitude/8.0)+vec3(0.0044*exp(-mean_altitude/1.2));
			air_extinction += vec3(0.030 + 0.043*dust_density);
			vec3 air_transmittance = exp(-sample_distance*air_extinction);
			lighting = lighting*air_transmittance+sky_color*(vec3(1.0)-air_transmittance);
			scattered += view_transmittance * (1.0 - segment_transmittance) * lighting;
			view_transmittance *= segment_transmittance;
		}
		distance += step_length;
	}
	float trace_fade = 1.0 - smoothstep(CLOUD_MAX_TRACE_DISTANCE_KM * 0.68, CLOUD_MAX_TRACE_DISTANCE_KM, start);
	return vec4(scattered, 1.0 - view_transmittance) * trace_fade;
}

vec4 trace_extra_cloud_layer(
	vec3 direction, vec3 sky_color, vec4 shape, vec4 style, bool high_quality, out float first_distance
) {
	vec2 interval = cloud_layer_interval(cloud_observer_position_km, direction, CLOUD_MAX_TRACE_DISTANCE_KM, shape.xy);
	first_distance = interval.x;
	if (interval.x >= interval.y) {
		return vec4(0.0);
	}
	float sunlight = smoothstep(-0.075, 0.045, sun_direction.y);
	float daylight = smoothstep(-0.10, 0.14, sun_direction.y);
	vec3 light_direction = sunlight > 0.025 ? sun_direction : moon_direction;
	vec3 solar = transmission_to_space(sun_direction.y, shape.x + shape.y) * sunlight;
	solar *= exp(-dust_density * vec3(1.49, 1.72, 2.01));
	vec3 lunar = vec3(0.065, 0.103, 0.18) * (1.0 - sunlight)
		* smoothstep(0.0, 0.20, moon_direction.y) * moon_illumination();
	vec3 ambient = mix(vec3(0.0024, 0.0031, 0.0046), cloud_shadow * 0.75, daylight);
	float forward_scatter = pow(max(dot(direction, light_direction), 0.0), 7.0);
	vec3 direct = cloud_light * (solar + lunar) * mix(0.11, 0.30, forward_scatter);
	direct += planet_weather_scattering(direction) * 0.06;
	ambient *= cloud_fill_at(sun_direction.y);
	shape.z *= cloud_formation_texture_scale;
	shape.w *= cloud_extinction;
	int budget = high_quality ? 40 : 20;
	float step_length = (interval.y - interval.x) / float(budget);
	float transmittance = 1.0;
	vec3 light = vec3(0.0);
	for (int index = 0; index < budget; index++) {
		if (transmittance < 0.012) {
			break;
		}
		float distance = interval.x + (float(index) + 0.5) * step_length;
		vec3 point = cloud_observer_position_km + direction * distance;
		float coverage = style.y >= 0.0 ? style.y : cloud_coverage_for_position(point.xz) * style.z;
		vec4 field = cloud_source_layer_field(point, altitude_at(point), false, 0.0, coverage, shape, style.x);
		float alpha = 1.0 - exp(-field.r * step_length * 1000.0);
		vec3 radiance = ambient * mix(0.65, 1.15, field.g) + direct * mix(0.55, 1.0, field.g);
		float haze = 1.0 - exp(-distance * (0.030 + 0.043 * dust_density));
		light += transmittance * alpha * mix(radiance, sky_color, haze);
		transmittance *= 1.0 - alpha;
	}
	float trace_fade = 1.0 - smoothstep(CLOUD_MAX_TRACE_DISTANCE_KM * 0.68, CLOUD_MAX_TRACE_DISTANCE_KM, interval.x);
	return vec4(light, 1.0 - transmittance) * trace_fade;
}

bool visible_cloud_volumes(vec3 direction) {
	float observer_altitude = altitude_at(cloud_observer_position_km);
	if (cloud_volume_may_exist() && (direction.y > 0.0 || observer_altitude >= cloud_base_km)) {
		return true;
	}
	int count = min(extra_cloud_layer_count, MAX_EXTRA_CLOUD_LAYERS);
	for (int index = 0; index < count; index++) {
		if (direction.y > 0.0 || observer_altitude >= extra_cloud_layer_shapes[index].x) {
			return true;
		}
	}
	return false;
}

vec4 trace_clouds(vec3 direction, bool high_quality) {
	float primary_distance = CLOUD_MAX_TRACE_DISTANCE_KM;
	vec4 primary = vec4(0.0);
	float observer_altitude = altitude_at(cloud_observer_position_km);
	if (cloud_volume_may_exist() && (direction.y > 0.0 || observer_altitude >= cloud_base_km)) {
		primary = trace_main_cloud_layer(direction, high_quality, primary_distance);
	}

	float upper_distance = CLOUD_MAX_TRACE_DISTANCE_KM;
	vec4 upper = vec4(0.0);
	if (high_cloud_amount > 0.0 && cloud_coverage > 0.0) {
		upper_distance = cloud_layer_distance(direction, 7.2);
		float daylight = smoothstep(-0.10, 0.14, sun_direction.y);
		float sunlight = smoothstep(-0.075, 0.045, sun_direction.y);
		vec3 solar = transmission_to_space(sun_direction.y, cloud_base_km + cloud_thickness_km) * sunlight;
		solar *= exp(-dust_density * vec3(1.49, 1.72, 2.01));
		float moon_strength = moon_illumination();
		vec3 lunar = vec3(0.065, 0.103, 0.18) * (1.0 - sunlight)
			* smoothstep(0.0, 0.20, moon_direction.y) * moon_strength;
		vec3 light_color = cloud_light * (solar * 0.089524655 + lunar * 0.10);
		if (sky_color_mode == 1) {
			light_color = cloud_light * simple_cloud_direct_color(sun_direction, moon_direction, moon_strength)
				* 0.089524655 * exp(-dust_density * vec3(1.49, 1.72, 2.01));
		}
		light_color += planet_weather_scattering(direction) * 0.06;
		upper = upper_clouds(direction, upper_distance, atmosphere(direction), light_color, daylight);
	}

	int count = min(extra_cloud_layer_count, MAX_EXTRA_CLOUD_LAYERS);
	if (count == 0) {
		return upper_distance >= 0.0 && upper_distance < primary_distance
			? upper + primary * (1.0 - upper.a)
			: primary + upper * (1.0 - primary.a);
	}

	// Sort the cloud shells by hit distance, front to back. Additional volumes have no projector footprint.
	vec4 layers[6];
	float distances[6];
	layers[0] = primary;
	layers[1] = upper;
	distances[0] = primary_distance;
	distances[1] = upper_distance;
	vec3 sky_color = atmosphere(direction);
	for (int index = 0; index < count; index++) {
		layers[index + 2] = trace_extra_cloud_layer(
			direction, sky_color, extra_cloud_layer_shapes[index], extra_cloud_layer_styles[index],
			high_quality, distances[index + 2]
		);
	}
	int layer_count = count + 2;
	for (int index = 1; index < layer_count; index++) {
		vec4 layer = layers[index];
		float distance = distances[index];
		int position = index;
		while (position > 0 && distances[position - 1] > distance) {
			layers[position] = layers[position - 1];
			distances[position] = distances[position - 1];
			position--;
		}
		layers[position] = layer;
		distances[position] = distance;
	}
	vec4 result = vec4(0.0);
	for (int index = 0; index < layer_count; index++) {
		result += layers[index] * (1.0 - result.a);
	}
	return result;
}

#include "res://addons/dynamic_sky/rendering/cloud_modes/layered_cloud_modes.gdshaderinc"
#include "res://addons/dynamic_sky/rendering/cloud_modes/clear_wisps.gdshaderinc"

void sky() {
	bool from_space = celestial_mode == 1 || cloud_mode == 4;
	bool high_volume = cloud_mode == 0 && volumetric_quality == 1;
	if (from_space) {
		COLOR = vec3(0.0);
		ALPHA = 0.0;
		if (!AT_HALF_RES_PASS) {
			if (AT_CUBEMAP_PASS) {
				COLOR = apply_ambient_sky_look(space_backdrop(EYEDIR, true), sun_direction.y);
			} else {
				COLOR = draw_celestials(vec3(0.0), EYEDIR, true);
				COLOR = apply_visible_sky_look(COLOR, sun_direction.y);
			}
		}
	} else if (AT_CUBEMAP_PASS) {
		// The reflection pass captures slow sky and weather color without tracing the moving volume.
		COLOR = atmosphere(EYEDIR);
		if (!AT_HALF_RES_PASS && cloud_mode != 2) {
			float daylight = smoothstep(-0.18, 0.16, sun_direction.y);
			float sky_weight = smoothstep(-0.07, 0.29, EYEDIR.y);
			vec3 cloud_tint = mix(vec3(0.004, 0.007, 0.016), mix(cloud_shadow, cloud_light, 0.26), daylight);
			cloud_tint *= cloud_fill_at(sun_direction.y);
			COLOR = mix(COLOR, cloud_tint, cloud_coverage * cloud_coverage * sky_weight * 0.75);
		}
		COLOR = apply_ambient_sky_look(COLOR * night_storm_irradiance, sun_direction.y);
	} else if (AT_HALF_RES_PASS) {
		vec4 clouds = vec4(0.0);
		float visible_base = cloud_mode == 3 ? dynamic_2d_base_km : cloud_base_km;
		bool has_clouds = cloud_mode == 0 ? visible_cloud_volumes(EYEDIR)
			: cloud_coverage > 0.0 && (EYEDIR.y > 0.0 || altitude_at(cloud_observer_position_km) >= visible_base);
		if (!high_volume && has_clouds) {
			if (cloud_mode == 0) {
				clouds = trace_clouds(EYEDIR, false);
			} else if (cloud_mode == 1) {
				clouds = shade_static_cloud_layer(
					EYEDIR, atmosphere(EYEDIR), sun_direction, moon_direction, cloud_coverage, moon_illumination()
				);
			} else if (cloud_mode == 3) {
				clouds = shade_dynamic_2d_clouds(
					EYEDIR, atmosphere(EYEDIR), sun_direction, moon_direction, cloud_offset,
					cloud_coverage, moon_illumination()
				);
			}
		}
		COLOR = clouds.rgb;
		ALPHA = clouds.a;
	} else {
		vec3 color = atmosphere(EYEDIR);
		vec3 atmospheric_flash = vec3(0.0);
		if (EYEDIR.y > 0.0) {
			color = draw_celestials(color, EYEDIR, false);
			color += aurora_emission(EYEDIR);
			atmospheric_flash = flash_in_direction(EYEDIR) * vec3(0.014, 0.023, 0.042);
			color += atmospheric_flash;
		}
		vec4 clouds = HALF_RES_COLOR;
		if (high_volume && visible_cloud_volumes(EYEDIR)) {
			clouds = trace_clouds(EYEDIR, true);
		}
		COLOR = color * (1.0 - clouds.a) + clouds.rgb;
		if (cloud_mode == 0 && cloud_coverage < 0.18 && clear_wisp_amount > 0.0) {
			vec4 wisps = clear_wisps(EYEDIR);
			float wisp_visibility = extra_cloud_layer_count > 0 ? 1.0 - clouds.a : 1.0;
			COLOR = mix(COLOR, wisps.rgb, wisps.a * wisp_visibility);
		}
		COLOR += atmospheric_rainbow(EYEDIR, sun_direction);
		if (horizon_fog_strength > 0.0) {
			float horizon_weight = 1.0 - smoothstep(
				horizon_fog_direction_y_range.x, horizon_fog_direction_y_range.y, EYEDIR.y
			);
			// The intervening haze scatters the localized flash even where it obscures the cloud.
			vec3 lit_fog = horizon_fog_radiance + atmospheric_flash * 2.0;
			COLOR = mix(COLOR, lit_fog, horizon_fog_strength * horizon_weight);
		}
		COLOR = apply_visible_sky_look(COLOR, sun_direction.y);
		if (moonlit_dust_fog_weight > 0.0) {
			float sky_weight = smoothstep(-0.025, 0.22, EYEDIR.y);
			vec3 radiance = moonlit_dust_fog_radiance * mix(1.12, 1.32, sky_weight);
			FOG = vec4(radiance, moonlit_dust_fog_weight * 0.72);
		}
		float daylight_haze = daylight_visibility_haze_weight * smoothstep(0.03, 0.35, sun_direction.y);
		if (daylight_haze > 0.0) {
			vec3 radiance = mix(daylight_visibility_horizon_radiance, daylight_visibility_zenith_radiance,
				smoothstep(0.0, 0.6, EYEDIR.y));
			FOG = vec4(radiance + atmospheric_flash * 2.0, daylight_haze);
		}
	}
}

