#ifndef DYNAMIC_SKY_LOOK
#define DYNAMIC_SKY_LOOK

uniform float sky_look_intensity = 1.0;
uniform float sky_look_contrast = 1.0;
uniform float sky_look_saturation = 1.0;
uniform float sky_look_night_brightness = 1.0;
uniform float sky_look_night_lighting_scale = 1.0;
uniform vec4 sky_look_night_horizon : source_color = vec4(0.16, 0.24, 0.43, 1.0);
uniform vec4 sky_look_night_zenith : source_color = vec4(0.115, 0.18, 0.34, 1.0);
uniform float sky_look_night_glow = 1.0;
uniform float sky_look_night_glow_lighting = 0.0;
uniform float sky_look_skylight_energy = 1.0;
uniform vec4 sky_look_lower_hemisphere : source_color = vec4(0.0);

const vec3 SKY_LOOK_LUMINANCE = vec3(0.2126, 0.7152, 0.0722);
const float SKY_LOOK_MIDDLE_GRAY = 0.18;

vec3 apply_sky_look_saturation(vec3 radiance) {
	if (sky_look_saturation == 1.0) {
		return radiance;
	}
	float luminance = dot(radiance, SKY_LOOK_LUMINANCE);
	return max(mix(vec3(luminance), radiance, sky_look_saturation), vec3(0.0));
}

vec3 apply_visible_sky_look(vec3 radiance, float sun_elevation) {
	float night = 1.0 - smoothstep(-0.18, 0.12, sun_elevation);
	vec3 color = apply_sky_look_saturation(radiance);
	if (sky_look_contrast != 1.0) {
		float luminance = dot(color, SKY_LOOK_LUMINANCE);
		if (luminance > 0.0) {
			// Adjust luminance about middle gray without shifting the hue.
			color *= pow(max(luminance / SKY_LOOK_MIDDLE_GRAY, 0.0001), sky_look_contrast - 1.0);
		}
	}
	return color * sky_look_intensity * mix(1.0, sky_look_night_brightness, night);
}

vec3 night_sky_glow(vec3 ray, float sun_elevation, float cloudiness, float dust) {
	float night = 1.0 - smoothstep(-0.255, -0.07, sun_elevation);
	float clear_air = (1.0 - smoothstep(0.28, 0.78, cloudiness)) * (1.0 - smoothstep(0.0, 0.45, dust));
	float altitude = sqrt(clamp(ray.y, 0.0, 1.0));
	vec3 tint = mix(sky_look_night_horizon.rgb, sky_look_night_zenith.rgb, altitude);
	float horizon = smoothstep(-0.09, 0.035, ray.y);
	return tint * (night * clear_air * horizon * sky_look_night_glow);
}

vec3 apply_ambient_sky_look(vec3 radiance, float sun_elevation, float view_elevation) {
	float night = 1.0 - smoothstep(-0.18, 0.12, sun_elevation);
	float lower_weight = sky_look_lower_hemisphere.a * (1.0 - smoothstep(-0.08, 0.0, view_elevation));
	vec3 color = mix(radiance, sky_look_lower_hemisphere.rgb, lower_weight);
	return apply_sky_look_saturation(color) * sky_look_skylight_energy
		* mix(1.0, sky_look_night_brightness * sky_look_night_lighting_scale, night);
}

#endif
