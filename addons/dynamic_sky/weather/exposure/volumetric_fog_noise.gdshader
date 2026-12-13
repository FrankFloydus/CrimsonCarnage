shader_type fog;

uniform vec4 fog_tint : source_color = vec4(1.0);
uniform float fog_density = 0.0;
uniform float noise_scale_m = 20.0;
uniform float noise_distance = 40.0;
uniform vec3 noise_offset = vec3(0.0);
uniform vec3 noise_drift = vec3(0.0);
uniform vec3 observer_position = vec3(0.0);
uniform int noise_octaves = 3;

float fog_hash(vec3 point) {
	point = fract(point * vec3(0.1031, 0.1030, 0.0973));
	point += dot(point, point.yxz + 33.33);
	return fract((point.x + point.y) * point.z);
}

float fog_value_noise(vec3 point) {
	vec3 cell = floor(point);
	vec3 blend = fract(point);
	blend *= blend * (3.0 - 2.0 * blend);
	float bottom = mix(mix(fog_hash(cell), fog_hash(cell + vec3(1.0, 0.0, 0.0)), blend.x),
			mix(fog_hash(cell + vec3(0.0, 1.0, 0.0)), fog_hash(cell + vec3(1.0, 1.0, 0.0)), blend.x), blend.y);
	float top = mix(mix(fog_hash(cell + vec3(0.0, 0.0, 1.0)), fog_hash(cell + vec3(1.0, 0.0, 1.0)), blend.x),
			mix(fog_hash(cell + vec3(0.0, 1.0, 1.0)), fog_hash(cell + vec3(1.0, 1.0, 1.0)), blend.x), blend.y);
	return mix(bottom, top, blend.z);
}

void fog() {
	float camera_distance = distance(WORLD_POSITION, observer_position);
	float fade = 1.0 - smoothstep(noise_distance * 0.4, noise_distance, camera_distance);
	if (fade > 0.0) {
		vec3 position = (WORLD_POSITION + noise_offset - noise_drift * TIME) / noise_scale_m;
		float density = 0.0;
		float weight = 0.5;
		for (int octave = 0; octave < noise_octaves; octave++) {
			density += weight * fog_value_noise(position);
			position = position * 2.03 + vec3(19.2, 5.3, 11.6);
			weight *= 0.5;
		}
		DENSITY = fog_density * smoothstep(0.28, 0.72, density) * fade;
		ALBEDO = fog_tint.rgb;
	} else {
		DENSITY = 0.0;
	}
}
