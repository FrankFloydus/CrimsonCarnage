#ifndef DYNAMIC_SKY_LOOK
#define DYNAMIC_SKY_LOOK

uniform float sky_look_intensity = 1.0;
uniform float sky_look_contrast = 1.0;
uniform float sky_look_saturation = 1.0;
uniform float sky_look_night_brightness = 1.0;
uniform float sky_look_night_lighting_scale = 1.0;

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

vec3 apply_ambient_sky_look(vec3 radiance, float sun_elevation) {
	float night = 1.0 - smoothstep(-0.18, 0.12, sun_elevation);
	return apply_sky_look_saturation(radiance) * mix(1.0, sky_look_night_brightness * sky_look_night_lighting_scale, night);
}

#endif
