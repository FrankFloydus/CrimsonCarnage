// The projected source stores UV, strength, and an exposure-referred brightness threshold.
uniform vec4 sun_shaft_source = vec4(0.0);
uniform vec4 moon_shaft_source = vec4(0.0);
uniform float sun_shaft_limit = 0.35;
uniform float moon_shaft_limit = 0.15;
uniform vec4 sun_shaft_tint : source_color = vec4(1.0);
uniform vec4 moon_shaft_tint : source_color = vec4(1.0);
uniform vec4 sun_flare_source = vec4(0.0);
uniform vec4 sun_flare_tint : source_color = vec4(1.0, 0.79, 0.56, 1.0);
uniform float sun_flare_scale = 1.0;
uniform int sun_flare_style = 0;

const vec3 OPTICS_LUMA = vec3(0.2126, 0.7152, 0.0722);
const float OPTICS_SECTOR = 1.04719755;
const int SHAFT_SAMPLES = 12;

float optics_in_frame(vec2 uv) {
	vec2 margin = min(uv, 1.0 - uv);
	return smoothstep(0.0, 0.022, min(margin.x, margin.y));
}

vec3 optics_display_color(vec3 color) {
	return night_grade_linear_buffer ? encode_display_rgb(color) : color;
}

vec3 celestial_shaft(vec2 uv, vec2 aspect, vec4 source, vec3 tint, float max_brightness) {
	vec2 to_light = source.xy - uv;
	float radius = length(to_light * aspect);
	float falloff = 1.0 - smoothstep(0.14, 0.80, radius);
	if (source.z <= 0.001 || falloff <= 0.001 || max_brightness <= 0.001) {
		return vec3(0.0);
	}

	vec3 bloom = vec3(0.0);
	for (int index = 0; index < SHAFT_SAMPLES; index++) {
		// Less spacing near the light preserves the thin silhouettes that shape the rays.
		float step = (float(index) + 0.50) / float(SHAFT_SAMPLES);
		vec2 tap = uv + to_light * (1.0 - (1.0 - step) * (1.0 - step));
		vec3 sample_color = textureLod(scene_color, tap, 1.5).rgb;
		float brightness = dot(optics_display_color(sample_color), OPTICS_LUMA);
		float highlight = clamp(brightness - source.w, 0.0, max_brightness);
		vec3 scene_hue = sample_color / max(dot(sample_color, OPTICS_LUMA), 0.02);
		bloom += min(scene_hue, vec3(3.0)) * highlight * optics_in_frame(tap);
	}
	return bloom * tint * (source.z * falloff * falloff * 1.32 / float(SHAFT_SAMPLES));
}

float flare_source_visibility(vec2 uv, vec2 pixel) {
	float visible_frame = optics_in_frame(uv);
	if (visible_frame <= 0.001) {
		return 0.0;
	}
	vec3 core = textureLod(scene_color, uv, 0.0).rgb;
	vec3 neighbors = (textureLod(scene_color, uv + vec2(pixel.x, 0.0), 0.0).rgb
		+ textureLod(scene_color, uv - vec2(pixel.x, 0.0), 0.0).rgb
		+ textureLod(scene_color, uv + vec2(0.0, pixel.y), 0.0).rgb
		+ textureLod(scene_color, uv - vec2(0.0, pixel.y), 0.0).rgb) * 0.25;
	float brightness = dot(optics_display_color(mix(core, neighbors, 0.60)), OPTICS_LUMA);
	return smoothstep(sun_flare_source.w - 0.025, sun_flare_source.w + 0.035, brightness) * visible_frame;
}

float flare_hexagonal_radius(vec2 p) {
	float angle = atan(p.y, p.x + 0.000001);
	return length(p) * cos(mod(angle + OPTICS_SECTOR * 0.5, OPTICS_SECTOR) - OPTICS_SECTOR * 0.5);
}

vec3 flare_ghost(vec2 p, float radius, bool chromatic, bool hexagonal) {
	float distance = (hexagonal ? flare_hexagonal_radius(p) : length(p)) / max(radius, 0.0001);
	float interior = (1.0 - smoothstep(0.10, 0.96, distance)) * 0.22;
	vec3 border_distance = abs(vec3(distance) - (chromatic ? vec3(0.78, 0.86, 0.94) : vec3(0.88)));
	vec3 border = 1.0 - smoothstep(vec3(0.015), vec3(0.14), border_distance);
	return border * 0.55 + interior;
}

vec3 celestial_flare(vec2 uv, vec2 pixel, vec2 aspect) {
	if (sun_flare_source.z <= 0.001) {
		return vec3(0.0);
	}
	float visibility = flare_source_visibility(sun_flare_source.xy, pixel);
	if (visibility <= 0.001) {
		return vec3(0.0);
	}
	vec2 center = (uv - vec2(0.5)) * aspect;
	vec2 sun = (sun_flare_source.xy - vec2(0.5)) * aspect;
	vec2 local = (center - sun) / sun_flare_scale;
	bool chromatic = sun_flare_style == 0;
	bool hexagonal = sun_flare_style == 2;
	float radial = length(local);
	vec3 optics = vec3(0.20 * exp(-radial * 37.0) + 0.19 * exp(-radial * 130.0));
	if (sun_flare_style == 1) {
		float streak = exp(-abs(local.x) * 5.0 - abs(local.y) * 272.0);
		optics += vec3(0.25, 0.38, 0.78) * streak;
	}
	optics += flare_ghost(center - sun * 0.49, 0.036 * sun_flare_scale, chromatic, hexagonal) * vec3(0.24, 0.21, 0.17);
	optics += flare_ghost(center - sun * 0.21, 0.017 * sun_flare_scale, chromatic, hexagonal) * vec3(0.24, 0.32, 0.41);
	optics += flare_ghost(center + sun * 0.30, 0.055 * sun_flare_scale, chromatic, hexagonal) * vec3(0.18, 0.26, 0.29);
	optics += flare_ghost(center + sun * 0.66, 0.022 * sun_flare_scale, chromatic, hexagonal) * vec3(0.42, 0.36, 0.21);
	optics += flare_ghost(center + sun * 1.10, 0.086 * sun_flare_scale, chromatic, hexagonal) * vec3(0.18, 0.19, 0.29);
	return optics * visibility * sun_flare_source.z * sun_flare_tint.rgb;
}

vec3 celestial_screen_optics(vec2 uv, vec2 pixel, float aspect) {
	vec2 metric = vec2(aspect, 1.0);
	return celestial_shaft(uv, metric, sun_shaft_source, sun_shaft_tint.rgb, sun_shaft_limit)
		+ celestial_shaft(uv, metric, moon_shaft_source, moon_shaft_tint.rgb, moon_shaft_limit)
		+ celestial_flare(uv, pixel, metric);
}
