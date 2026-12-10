group_uniforms Clear_Wisps;
// Linear opacity mask for the Volumetric sky and legacy Dynamic 2D materials.
uniform sampler2D clear_wisp_texture : hint_default_black, filter_linear_mipmap, repeat_enable;
// Centered stereographic opacity mask for Dynamic 2D. Empty uses Clear Wisp Texture.
uniform sampler2D dynamic_2d_wisp_texture : hint_default_black, filter_linear_mipmap, repeat_enable;
// Peak opacity of the high cirrus layer in clear weather.
uniform float clear_wisp_amount : hint_range(0.0, 0.5, 0.01) = 0.0;
group_uniforms Runtime;
uniform vec3 dynamic_2d_wisp_motion = vec3(0.0);
group_uniforms;

const float DYNAMIC_2D_WISPS_OVERCAST_CUTOFF = 0.72;
const float DYNAMIC_2D_WISPS_DUST_CUTOFF = 0.27;

float clear_wisp_density(vec3 direction, mat2 orientation, vec2 origin, vec2 mirrored_offset, float blend, float mip_bias) {
	if (direction.y <= 0.0 || clear_wisp_amount <= 0.0) {
		return 0.0;
	}
	vec2 dome = direction.xz / (1.0 + direction.y);
	vec2 drift = cloud_offset / 128.0;
	vec2 coordinates = (orientation * dome) * (0.54 * high_cloud_scale / 3.0) + origin;
	float morph = blend + 0.22 * sin(TAU * (drift.x + drift.y));
	float a = texture(clear_wisp_texture, coordinates + drift, mip_bias).r;
	float b = texture(clear_wisp_texture, vec2(1.0) - coordinates + drift + mirrored_offset, mip_bias).r;
	float mask = clamp((mix(a, b, morph) - 0.005) * 2.5, 0.0, 1.0);
	return mask * smoothstep(0.045, 0.25, direction.y);
}

vec4 clear_wisps(vec3 direction) {
	const mat2 orientation = mat2(vec2(0.974370, 0.224951), vec2(-0.224951, 0.974370));
	float density = clear_wisp_density(direction, orientation, vec2(0.75, 0.60), vec2(0.13, 0.23), 0.47, 0.0);
	float opacity = density * clear_wisp_amount * (1.0 - smoothstep(0.0, 0.18, cloud_coverage));
	float daylight = smoothstep(-0.025, 0.24, sun_direction.y);
	float twilight = smoothstep(-0.18, -0.035, sun_direction.y);
	float sunward = pow(max(dot(direction, sun_direction), 0.0), 15.0);
	float moonward = pow(max(dot(direction, moon_direction), 0.0), 14.0) * moon_illumination();
	vec3 night = vec3(0.367187, 0.428386, 0.489583) * (0.016 + 0.033 * moonward);
	vec3 dusk = vec3(1.0, 0.587119, 0.395833) * mix(0.12, 0.52, sunward);
	vec3 noon = vec3(0.476966, 0.473985, 0.526042) * (1.0 + 0.24 * sunward);
	return vec4(mix(mix(night, dusk, twilight), noon, daylight), opacity);
}

float dynamic_2d_wisp_morph_mask(float elevation) {
	// This mask is local to the wisp pass so it can also reload independently of the cloud sheets.
	float dome_red = 0.384 * clamp(elevation / 0.174, 0.0, 1.0);
	dome_red += 0.224 * clamp((elevation - 0.174) / 0.085, 0.0, 1.0);
	dome_red += 0.108 * clamp((elevation - 0.259) / 0.083, 0.0, 1.0);
	dome_red += 0.106 * clamp((elevation - 0.342) / 0.158, 0.0, 1.0);
	dome_red += 0.107 * clamp((elevation - 0.5) / 0.207, 0.0, 1.0);
	dome_red += 0.046 * clamp((elevation - 0.707) / 0.159, 0.0, 1.0);
	dome_red += 0.017 * clamp((elevation - 0.866) / 0.134, 0.0, 1.0);
	return pow(dome_red, 5.0);
}

float dynamic_2d_wisp_density(vec3 direction) {
	if (textureSize(dynamic_2d_wisp_texture, 0).x > 4) {
		vec2 polar = direction.zx / (1.0 + direction.y);
		const mat2 dome_uv = mat2(vec2(0.499666, -0.003570), vec2(0.003567, 0.499667));
		vec2 coordinates = vec2(0.500942, 0.500422) + dome_uv * polar;
		vec2 motion = dynamic_2d_wisp_motion.xy * (0.4 * dynamic_2d_wisp_morph_mask(direction.y));
		float phase = dynamic_2d_wisp_motion.z;
		vec2 a = coordinates + motion * (fract(phase + 0.5) - 0.5);
		vec2 b = vec2(1.0) - coordinates - motion * (fract(phase) - 0.5);
		float blend = 0.5 + 0.5 * sin(TAU * (phase + 0.75));
		float mask = mix(texture(dynamic_2d_wisp_texture, a, 1.0).r, texture(dynamic_2d_wisp_texture, b, 1.0).r, blend);
		return mask * smoothstep(0.0, 0.055, direction.y);
	}
	// Keep the authored footprint of existing rectangular masks.
	const mat2 orientation = mat2(vec2(0.777146, -0.629320), vec2(0.629320, 0.777146));
	float density = clear_wisp_density(direction, orientation, vec2(0.55, 0.96), vec2(-0.05, 0.44), 0.33, 1.0);
	return 0.57 * pow(density, 0.62);
}

vec3 dynamic_2d_wisp_illumination(float solar_elevation, float sunward, float moonward, float moonlight) {
	// Linear clear-air wisp colors measured across the source's solar-elevation transition.
	vec3 night = vec3(0.002330, 0.003647, 0.006346);
	vec3 below_horizon = vec3(0.001860, 0.002736, 0.004321);
	vec3 sunset = vec3(0.020577, 0.008931, 0.006047);
	vec3 low_day = vec3(0.260259, 0.212174, 0.182300);
	vec3 day = vec3(0.355900, 0.399502, 0.469850);
	vec3 color = mix(night, below_horizon, smoothstep(-0.433, -0.224, solar_elevation));
	color = mix(color, sunset, smoothstep(-0.224, 0.0, solar_elevation));
	color = mix(color, low_day, smoothstep(0.0, 0.224, solar_elevation));
	color = mix(color, day, smoothstep(0.224, 0.866, solar_elevation));
	float solar_gradient = mix(2.5, 5.0, smoothstep(0.0, 0.224, solar_elevation));
	float sunlight = smoothstep(-0.224, 0.0, solar_elevation);
	vec3 lunar_gradient = vec3(1.2, 0.92498, 0.648) * (3.0 * moonward * moonlight);
	return color * (vec3(1.0 + solar_gradient * sunward * sunlight) + lunar_gradient);
}

vec3 dynamic_2d_wisp_scattering(vec3 direction, vec3 air, float cloud_opacity) {
	if (direction.y <= 0.0) {
		return vec3(0.0);
	}
	float density = dynamic_2d_wisp_density(direction);
	if (density <= 0.0) {
		return vec3(0.0);
	}
	float weather_opacity = mix(1.0, 2.5, clamp(3.0 * cloud_coverage, 0.0, 1.0));
	float opacity = clamp(density * clear_wisp_amount * weather_opacity, 0.0, 1.0);
	float daylight = smoothstep(-0.09, 0.035, sun_direction.y);
	float moonlight = moon_illumination() * smoothstep(0.0, 0.28, moon_direction.y) * (1.0 - daylight);
	float sunward = pow(max(dot(direction, sun_direction), 0.0), 12.0);
	float moonward = pow(max(dot(direction, moon_direction), 0.0), 12.0);
	float high_sun = smoothstep(0.06, 0.59, sun_direction.y);
	vec3 daylight_tint = mix(vec3(1.0, 0.81, 0.70), vec3(0.86, 0.90, 1.0), high_sun);
	float solar_scattering = mix(0.22, 0.25, high_sun) + sunward * mix(0.87, 0.12, high_sun);
	vec3 scattering = daylight_tint * solar_scattering * daylight;
	scattering += vec3(0.33, 0.46, 0.69) * moonward * moonlight * 0.055;

	// The lower cloud sheets obscure the high wisps, leaving illuminated gaps at intermediate coverage.
	float clear_air = 1.0 - smoothstep(0.015, DYNAMIC_2D_WISPS_DUST_CUTOFF, dust_density);
	float transmittance_exponent = mix(1.0, 3.4, smoothstep(0.22, 0.45, cloud_coverage));
	float cloud_visibility = pow(clamp(1.0 - cloud_opacity, 0.0, 1.0), transmittance_exponent);
	cloud_visibility *= (1.0 - 0.33 * smoothstep(0.08, 0.51, cloud_coverage))
		* (1.0 - smoothstep(0.59, DYNAMIC_2D_WISPS_OVERCAST_CUTOFF, cloud_coverage));
	if (sky_color_mode == 0) {
		// The high sheet replaces part of the background light along the ray.
		vec3 illumination = dynamic_2d_wisp_illumination(sun_direction.y, sunward, moonward, moonlight);
		return (illumination - air) * opacity * clear_air * cloud_visibility;
	}
	return scattering * opacity * clear_air * cloud_visibility;
}


