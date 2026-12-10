#ifndef DYNAMIC_SKY_CELESTIAL_APPEARANCE
#define DYNAMIC_SKY_CELESTIAL_APPEARANCE

group_uniforms Celestial_Appearance;
uniform bool celestial_sun_disk_enabled = true;
// Zero keeps the radius authored on the sky material.
uniform float celestial_sun_radius_override = 0.0;
uniform float celestial_sun_disk_softness = 0.10;
uniform float celestial_sun_glow_strength = 1.0;
uniform float celestial_sun_glow_scale = 1.0;
uniform vec4 celestial_sun_disk_tint : source_color = vec4(1.0);
uniform vec4 celestial_sun_disk_curve_color : source_color = vec4(1.0);
uniform float celestial_sun_disk_intensity = 1.0;
uniform bool celestial_moon_disk_enabled = true;
uniform float celestial_moon_radius_override = 0.0;
uniform float celestial_moon_disk_softness = 0.04;
uniform bool celestial_render_moon_phases = true;
uniform float celestial_moon_phase_contrast = 1.6;
uniform float celestial_moon_phase_rotation = 0.2967;
uniform float celestial_moon_dark_side_brightness = 0.005;
uniform bool celestial_has_moon_texture = false;
uniform sampler2D celestial_moon_texture : source_color, filter_linear_mipmap, repeat_disable;
uniform vec3 celestial_moon_texture_region = vec3(0.5, 0.5, 1.0);
uniform float celestial_moon_texture_rotation = 0.0;
uniform vec4 celestial_moon_disk_tint : source_color = vec4(1.0);
uniform float celestial_moon_day_intensity = 1.0;
uniform float celestial_moon_night_intensity = 1.0;
uniform float celestial_moon_glow_strength = 0.0;
uniform float celestial_moon_glow_scale = 1.0;

group_uniforms Additional_Planets;
const int MAX_ADDITIONAL_PLANETS = 4;
uniform int additional_planet_count = 0;
uniform vec4 additional_planet_shapes[4]; // Direction XYZ and angular radius in degrees.
uniform vec4 additional_planet_appearances[4]; // Linear tint RGB and texture rotation in radians.
uniform vec4 additional_planet_optics[4]; // Edge softness, halo strength, and halo scale.
uniform vec4 additional_planet_glow_colors[4]; // Linear halo tint RGB.
uniform sampler2D additional_planet_texture_0 : source_color, hint_default_white, filter_linear_mipmap, repeat_disable;
uniform sampler2D additional_planet_texture_1 : source_color, hint_default_white, filter_linear_mipmap, repeat_disable;
uniform sampler2D additional_planet_texture_2 : source_color, hint_default_white, filter_linear_mipmap, repeat_disable;
uniform sampler2D additional_planet_texture_3 : source_color, hint_default_white, filter_linear_mipmap, repeat_disable;
group_uniforms;

float celestial_disk_mask(float chord, float radius, float softness) {
	if (softness <= 0.0) {
		return step(chord, radius);
	}
	return 1.0 - smoothstep(radius * (1.0 - softness), radius * (1.0 + softness), chord);
}

float celestial_glow_falloff(float chord, float radius) {
	float angular_distance = chord / max(radius, 0.00001);
	return exp(-angular_distance * angular_distance / 7.0) * (1.0 - smoothstep(7.0, 12.0, angular_distance));
}

vec2 project_celestial_disk(vec3 direction, vec3 center, float radius) {
	vec3 pole = abs(center.y) < 0.95 ? vec3(0.0, 1.0, 0.0) : vec3(1.0, 0.0, 0.0);
	vec3 right = normalize(cross(center, pole));
	vec3 up = cross(right, center);
	return vec2(dot(direction, right), dot(direction, up)) / radius;
}

vec2 rotate_celestial_disk(vec2 surface, float angle) {
	if (angle != 0.0) {
		float angle_sine = sin(angle);
		float angle_cosine = cos(angle);
		surface = vec2(angle_cosine * surface.x - angle_sine * surface.y,
			angle_sine * surface.x + angle_cosine * surface.y);
	}
	return surface;
}

vec4 lunar_disk_albedo(vec2 surface) {
	surface = rotate_celestial_disk(surface, celestial_moon_texture_rotation);
	if (celestial_has_moon_texture) {
		vec2 uv = vec2(surface.x, -surface.y) * (0.5 * celestial_moon_texture_region.z) + celestial_moon_texture_region.xy;
		return texture(celestial_moon_texture, uv);
	}
	vec3 pattern = textureLod(cloud_noise, vec3(surface * 0.21 + 0.5, 0.43), 0.0).rgb;
	return vec4(vec3(mix(0.34, 0.98, smoothstep(0.43, 0.77, pattern.r * 0.87 + pattern.g * 0.13))), 1.0);
}

vec4 sample_planet_disk(int index, vec2 uv) {
	if (index == 0) {
		return texture(additional_planet_texture_0, uv);
	}
	if (index == 1) {
		return texture(additional_planet_texture_1, uv);
	}
	if (index == 2) {
		return texture(additional_planet_texture_2, uv);
	}
	return texture(additional_planet_texture_3, uv);
}

vec3 draw_textured_planets(vec3 background, vec3 direction, bool from_space) {
	int count = min(additional_planet_count, MAX_ADDITIONAL_PLANETS);
	for (int index = 0; index < count; index++) {
		vec4 shape = additional_planet_shapes[index];
		vec4 optics = additional_planet_optics[index];
		float radius = radians(shape.w);
		float chord_radius = 2.0 * sin(radius * 0.5);
		float chord = length(direction - shape.xyz);
		float disk = celestial_disk_mask(chord, chord_radius, optics.x);
		float glow_radius = chord_radius * optics.z;
		bool has_glow = optics.y > 0.0 && chord < glow_radius * 12.0;
		if (disk <= 0.0 && !has_glow) {
			continue;
		}
		vec4 appearance = additional_planet_appearances[index];
		vec3 transmission = vec3(1.0);
		if (!from_space && sky_color_mode != 1) {
			transmission = transmission_to_space(max(shape.y, 0.0), 0.0);
		}
		if (has_glow) {
			vec3 halo = transmission * additional_planet_glow_colors[index].rgb * optics.y;
			background += halo * celestial_glow_falloff(chord, glow_radius);
		}
		if (disk > 0.0) {
			vec2 surface = project_celestial_disk(direction, shape.xyz, sin(radius));
			surface = rotate_celestial_disk(surface, -appearance.w);
			vec4 albedo = sample_planet_disk(index, vec2(surface.x, -surface.y) * 0.5 + 0.5);
			background = mix(background, albedo.rgb * appearance.rgb * transmission, disk * albedo.a);
		}
	}
	return background;
}

vec3 draw_celestials(vec3 color, vec3 direction, bool from_space) {
	float night = from_space ? 1.0 : 1.0 - smoothstep(-0.12, 0.015, sun_direction.y);
	float moon_radius = radians(celestial_moon_radius_override > 0.0 ? celestial_moon_radius_override : moon_angular_radius);
	float moon_chord = length(direction - moon_direction);
	bool moon_in_view = celestial_moon_disk_enabled && (from_space || moon_direction.y > -0.01);
	float moon_silhouette = moon_in_view ? celestial_disk_mask(moon_chord, moon_radius, celestial_moon_disk_softness) : 0.0;
	float moon_disk = moon_silhouette;
	vec2 moon_surface = vec2(0.0);
	vec3 moon_albedo = vec3(0.0);
	if (moon_disk > 0.0) {
		moon_surface = project_celestial_disk(direction, moon_direction, moon_radius);
		vec4 albedo = lunar_disk_albedo(moon_surface);
		moon_albedo = albedo.rgb;
		moon_disk *= albedo.a;
	}
	// A bright body behind the Moon cannot light its face. Its atmosphere remains visible around the limb.
	if (!from_space && moon_silhouette > 0.0 && planet_weather_light_count > 0) {
		color = max(color - planet_atmosphere_scattering(direction) * moon_silhouette, vec3(0.0));
	}
	vec3 backdrop = vec3(0.0);
	if (from_space || celestial_mode != 2) {
		backdrop = space_backdrop(direction, from_space);
	}
	if (celestial_mode != 2 && night > 0.0 && star_brightness > 0.0) {
		float horizon_fade = from_space ? 1.0 : smoothstep(0.004, 0.21, direction.y) * (1.0 - dust_density);
		vec3 sky_with_backdrop = color + backdrop * (1.0 - moon_silhouette);
		float background_light = 1.0 - smoothstep(0.02, 0.16, max(sky_with_backdrop.r, max(sky_with_backdrop.g, sky_with_backdrop.b)));
		backdrop += vec3(0.78, 0.87, 1.0) * star_field(star_rotation * direction)
			* night * horizon_fade * background_light * star_brightness;
	}
	backdrop = draw_space_planet(backdrop, direction);
	color += draw_textured_planets(backdrop, direction, from_space) * (1.0 - moon_silhouette);

	if (from_space || sun_direction.y > -0.01) {
		float alignment = max(dot(direction, sun_direction), 0.0);
		float glow_falloff = 1.0 / max(celestial_sun_glow_scale * celestial_sun_glow_scale, 0.01);
		float halo = from_space ? pow(alignment, 620.0 * glow_falloff) * 0.027
			: pow(alignment, 270.0 * glow_falloff) * 0.44 + pow(alignment, 28.0 * glow_falloff) * 0.022;
		halo *= celestial_sun_glow_strength;
		vec3 solar = vec3(1.0, 0.95, 0.88);
		if (!from_space) {
			if (sky_color_mode == 1) {
				float horizon = smoothstep(-0.015, 0.14, sun_direction.y);
				solar = mix(simple_cloud_twilight_tint, simple_cloud_day_tint, horizon) * mix(0.45, 1.0, horizon);
			} else {
				solar = transmission_to_space(max(sun_direction.y, 0.0), 0.0);
			}
			solar *= exp(-dust_density * vec3(1.12, 1.45, 1.86));
		}
		vec3 solar_disk = vec3(0.0);
		if (celestial_sun_disk_enabled) {
			float radius = radians(celestial_sun_radius_override > 0.0 ? celestial_sun_radius_override : sun_angular_radius);
			float disk = celestial_disk_mask(length(direction - sun_direction), radius, celestial_sun_disk_softness);
			solar_disk = pow(solar, vec3(0.78)) * (16.0 * disk) * celestial_sun_disk_intensity
				* celestial_sun_disk_tint.rgb * celestial_sun_disk_curve_color.rgb;
		}
		color += solar * halo + solar_disk * (1.0 - moon_silhouette);
	}
	if (moon_in_view) {
		float glow_radius = moon_radius * celestial_moon_glow_scale;
		bool has_glow = celestial_moon_glow_strength > 0.0 && moon_chord < glow_radius * 12.0;
		if (moon_disk > 0.0 || has_glow) {
			vec3 lunar = celestial_has_moon_texture ? vec3(0.486328, 0.574971, 0.864583) : vec3(0.80, 0.90, 1.0);
			if (!from_space) {
				if (sky_color_mode == 1) {
					float horizon = smoothstep(-0.012, 0.30, moon_direction.y);
					lunar *= mix(vec3(0.72, 0.48, 0.35), vec3(1.0), horizon) * simple_moon_strength;
				} else {
					lunar *= transmission_to_space(max(moon_direction.y, 0.0), 0.0);
				}
			}
			lunar *= celestial_moon_disk_tint.rgb * mix(celestial_moon_day_intensity, celestial_moon_night_intensity, night);
			float phase_angle = TAU * moon_phase;
			if (has_glow) {
				float illuminated_fraction = celestial_render_moon_phases ? 0.5 * (1.0 - cos(phase_angle)) : 1.0;
				float angular_distance = moon_chord / max(glow_radius, 0.00001);
				float falloff = exp(-angular_distance * angular_distance / 14.0)
					* (1.0 - smoothstep(7.0, 12.0, angular_distance));
				color += lunar * illuminated_fraction * falloff * celestial_moon_glow_strength;
			}
			if (moon_disk > 0.0) {
				float illuminated = 1.0;
				if (celestial_render_moon_phases) {
					float surface_depth = sqrt(max(1.0 - dot(moon_surface, moon_surface), 0.0));
					vec2 phase_axis = -vec2(cos(celestial_moon_phase_rotation), sin(celestial_moon_phase_rotation));
					float relief = celestial_has_moon_texture ? (dot(moon_albedo, vec3(0.2126, 0.7152, 0.0722)) - 0.23) * 0.12 : 0.0;
					float terminator = dot(moon_surface, phase_axis) * sin(phase_angle) - surface_depth * cos(phase_angle);
					terminator += relief * abs(sin(phase_angle));
					float lambert = sqrt(max(terminator, 0.0));
					float transition = 0.104 / max(celestial_moon_phase_contrast, 0.1);
					float phase_mask = smoothstep(0.0, transition, terminator);
					// The reference material is brighter along the illuminated limb at quarter phase.
					float phase_gain = celestial_has_moon_texture ? mix(1.0, 1.35, abs(sin(phase_angle))) : 1.0;
					illuminated = mix(celestial_moon_dark_side_brightness, (0.48 + 0.52 * lambert) * phase_gain, phase_mask);
				}
				float disk_intensity = celestial_has_moon_texture ? mix(0.60, 0.375, night) : (0.70 + 1.25 * night);
				color += lunar * moon_disk * moon_albedo * illuminated * disk_intensity;
			}
		}
	}
	return color;
}

#endif
