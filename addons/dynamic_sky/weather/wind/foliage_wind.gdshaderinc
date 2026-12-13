#ifndef DYNAMIC_SKY_WIND_BEND_ONLY
instance uniform vec3 dynamic_sky_wind_velocity = vec3(0.0);
instance uniform vec4 dynamic_sky_foliage_settings = vec4(0.0, 2.0, 0.018, 0.25);
#endif

// Model Y is the growth axis. The mask adds leaf and branch flutter over the trunk bend.
vec3 dynamic_sky_bend_foliage_with_envelope(vec3 vertex, mat4 model_matrix, float time, float flutter_mask,
		vec3 velocity, vec4 settings, float stem_weight) {
	vec3 wind = vec3(velocity.x, 0.0, velocity.z);
	float wind_speed = length(wind);
	float growth_direction = sign(settings.y);
	float height = clamp(
		(vertex.y - settings.x) * growth_direction / max(abs(settings.y), 0.001),
		0.0,
		1.0
	);
	if (wind_speed < 0.001 || height == 0.0) {
		return vertex;
	}

	float phase = dot(model_matrix[3].xz, vec2(0.093, 0.131));
	float sway = 0.81 + 0.13 * sin(time * 1.7 + phase) + 0.06 * sin(time * 3.3 + phase * 1.31);
	float flutter_phase = phase + dot(vertex.xz, vec2(4.1, -3.7));
	float flutter = sin(time * 8.2 + flutter_phase);
	float turbulence = smoothstep(5.0, 20.0, wind_speed);
	if (turbulence > 0.0) {
		// Blend phase-stable bands so a change in gust strength cannot jump the animation clock.
		float storm_sway = 0.81 + 0.21 * sin(time * 4.1 + phase) + 0.08 * sin(time * 7.3 - phase * 0.71);
		float storm_flutter = 1.2 * sin(time * 14.4 + flutter_phase) + 0.35 * sin(time * 21.3 - flutter_phase);
		sway = mix(sway, storm_sway, turbulence);
		flutter = mix(flutter, storm_flutter, turbulence);
	}
	flutter *= clamp(flutter_mask, 0.0, 1.0) * settings.w;
	vec3 crosswind = vec3(-wind.z, 0.0, wind.x);
	vec3 world_bend = (wind * sway + crosswind * flutter)
		* (height * height * settings.z);
	if (growth_direction > 0.0 && settings.y < 2.4) {
		// Short plants can flex along the stem. Keep the first few centimeters planted.
		float short_plant = 1.0 - smoothstep(0.95, 2.4, settings.y);
		float stem = smoothstep(0.0, 0.13, height) * height * (1.65 - 0.65 * height);
		if (stem_weight >= 0.0) {
			stem = clamp(stem_weight, 0.0, 1.0);
		}
		float stem_sway = 0.84 + 0.40 * sin(time * 4.1 + phase) + 0.18 * sin(time * 7.3 - phase * 0.71);
		float stem_crosswind = 0.24 * sin(time * 4.8 + phase + vertex.x * 0.85);
		vec3 flexible_bend = (wind * mix(sway * 1.25, stem_sway * 1.45, turbulence) +
			crosswind * (flutter + stem_crosswind * turbulence)) * (stem * settings.z);
		// Imported foliage pads its bounds for the authored 35 m/s deflection.
		float max_offset = 35.0 * settings.z * (1.0 + settings.w);
		flexible_bend *= min(1.0, max_offset / max(length(flexible_bend), 0.0001));
		world_bend = mix(world_bend, flexible_bend, short_plant);
	}
	return vertex + inverse(mat3(model_matrix)) * world_bend;
}

vec3 dynamic_sky_bend_foliage_with_settings(vec3 vertex, mat4 model_matrix, float time, float flutter_mask, vec3 velocity, vec4 settings) {
	return dynamic_sky_bend_foliage_with_envelope(vertex, model_matrix, time, flutter_mask, velocity, settings, -1.0);
}

// Branch motion is shared across neighboring vertices. The higher-frequency
// component is weighted separately so it can fade out at a branch joint.
vec3 dynamic_sky_weighted_foliage_displacement(
		vec3 vertex, float time, vec2 flexibility, vec3 velocity, vec4 settings, float phase) {
	vec3 wind = vec3(velocity.x, 0.0, velocity.z);
	float wind_speed = length(wind);
	float height = clamp((vertex.y - settings.x) * sign(settings.y) / max(abs(settings.y), 0.001), 0.0, 1.0);
	vec2 weights = clamp(flexibility, vec2(0.0), vec2(1.0));
	if (wind_speed < 0.001 || height == 0.0 || dot(weights, weights) == 0.0) {
		return vec3(0.0);
	}

	float branch_phase = phase + dot(vertex.xz, vec2(0.46, 0.37));
	float sway = 0.38 + 0.25 * sin(time * 1.4 + phase) + 0.09 * sin(time * 2.8 + phase * 1.31);
	float drift = 0.10 * sin(time * 1.1 + branch_phase);
	float flutter_phase = branch_phase + dot(vertex.xyz, vec3(3.21, 1.69, -2.57));
	float flutter = 0.12 * sin(time * 8.2 + flutter_phase) + 0.04 * sin(time * 12.7 - flutter_phase);
	float turbulence = smoothstep(5.0, 20.0, wind_speed);
	if (turbulence > 0.0) {
		float storm_sway = 0.46 + 0.29 * sin(time * 3.8 + phase) + 0.11 * sin(time * 6.7 - phase * 0.71);
		float storm_drift = 0.15 * sin(time * 4.2 + branch_phase);
		float storm_flutter = 0.28 * sin(time * 15.1 + flutter_phase) + 0.10 * sin(time * 21.3 - flutter_phase);
		sway = mix(sway, storm_sway, turbulence);
		drift = mix(drift, storm_drift, turbulence);
		flutter = mix(flutter, storm_flutter, turbulence);
	}
	drift *= weights.x;
	flutter *= weights.y * settings.w;
	vec3 crosswind = vec3(-wind.z, 0.0, wind.x);
	return (wind * (sway * weights.x) + crosswind * (drift + flutter))
		* (height * height * settings.z);
}

vec3 dynamic_sky_bend_weighted_foliage(vec3 vertex, mat4 model_matrix, float time, vec2 flexibility, vec3 velocity, vec4 settings) {
	float phase = dot(model_matrix[3].xz, vec2(0.093, 0.131));
	vec3 world_bend = dynamic_sky_weighted_foliage_displacement(vertex, time, flexibility, velocity, settings, phase);
	return vertex + inverse(mat3(model_matrix)) * world_bend;
}

float dynamic_sky_foliage_random(inout uint state) {
	state = state * 747796405u + 2891336453u;
	uint word = ((state >> ((state >> 28u) + 4u)) ^ state) * 277803737u;
	return float((word >> 22u) ^ word) / 4294967295.0;
}

uint dynamic_sky_foliage_seed(mat4 model_matrix, vec4 instance_custom, int instance_id) {
	// Painted parts share the saved placement seed even across separate mesh batches.
	uint state = uint(round(clamp(instance_custom.x, 0.0, 1.0) * 16777215.0));
	if (instance_custom.w < 0.5) {
		vec2 position = floor(model_matrix[3].xz * 8.0);
		state = uint(int(position.x)) * 374761393u ^ uint(int(position.y)) * 668265263u ^ uint(instance_id) * 2246822519u;
	}
	return state;
}

float dynamic_sky_seeded_foliage_time(mat4 model_matrix, float time, vec4 instance_custom, int instance_id) {
	uint state = dynamic_sky_foliage_seed(model_matrix, instance_custom, instance_id);
	return time + 2.5 * dynamic_sky_foliage_random(state);
}

vec3 dynamic_sky_bend_foliage_with_height_weight(vec3 vertex, mat4 model_matrix, float time, float flutter_mask,
		vec3 velocity, vec4 settings, float stem_weight, vec4 instance_custom, int instance_id) {
	float seeded_time = dynamic_sky_seeded_foliage_time(model_matrix, time, instance_custom, instance_id);
	return dynamic_sky_bend_foliage_with_envelope(vertex, model_matrix, seeded_time, flutter_mask, velocity, settings, stem_weight);
}

vec4 dynamic_sky_palm_variation(mat4 model_matrix, vec4 instance_custom, int instance_id) {
	uint state = dynamic_sky_foliage_seed(model_matrix, instance_custom, instance_id);
	float phase = dynamic_sky_foliage_random(state) * TAU;
	float response = mix(0.68, 1.43, dynamic_sky_foliage_random(state));
	float heading = mix(-0.59, 0.59, dynamic_sky_foliage_random(state));
	float tempo = mix(0.76, 1.33, dynamic_sky_foliage_random(state));
	return vec4(phase, response, heading, tempo);
}

vec3 dynamic_sky_palm_wind(vec3 wind, float time, vec4 variation) {
	float heading = variation.z + 0.20 * sin(time * 1.08 + variation.x * 0.83);
	vec3 crosswind = vec3(-wind.z, 0.0, wind.x);
	return wind * cos(heading) + crosswind * sin(heading);
}

// Every vertex attached at the crown receives the same slow trunk displacement.
vec3 dynamic_sky_palm_trunk_displacement(
		vec3 wind, float speed, float time, float weight, vec4 settings, vec4 variation, float maximum_offset) {
	float storm = smoothstep(5.0, 22.0, speed);
	float phase = variation.x;
	float calm_sway = 0.56 + 0.23 * sin(time * 0.98 + phase) + 0.11 * sin(time * 1.82 + phase * 0.81);
	float storm_sway = 0.54 + 0.32 * sin(time * 1.65 + phase) + 0.13 * sin(time * 3.04 - phase * 0.73);
	float sway = mix(calm_sway, storm_sway, storm);
	float tip_travel = speed * settings.z * variation.y * mix(0.88, 1.42, storm);
	float limit = min(abs(settings.y) * 0.19, maximum_offset * 0.86);
	float travel = min(tip_travel * sway, limit) * weight;
	return wind * (travel / speed);
}

vec3 dynamic_sky_bend_palm(vec3 vertex, mat4 model_matrix, float time, vec3 weights, vec3 velocity,
		vec4 settings, vec4 instance_custom, int instance_id) {
	vec3 wind = vec3(velocity.x, 0.0, velocity.z);
	if (IN_SHADOW_PASS) {
		// In light wind, the cast silhouette is more stable than the moving frond tips.
		// Bring back the full deformation as the wind strengthens.
		wind *= smoothstep(1.6, 6.0, length(wind));
	}
	float speed = length(wind);
	vec3 flexibility = clamp(weights, vec3(0.0), vec3(1.0));
	if (speed < 0.001 || settings.z <= 0.0 || dot(flexibility, flexibility) == 0.0) {
		return vertex;
	}
	if (flexibility.z == 0.0) {
		// Existing weighted foliage uses just bend and flutter. Preserve that response.
		float seeded_time = dynamic_sky_seeded_foliage_time(model_matrix, time, instance_custom, instance_id);
		return dynamic_sky_bend_weighted_foliage(vertex, model_matrix, seeded_time, flexibility.xy, wind, settings);
	}

	vec4 variation = dynamic_sky_palm_variation(model_matrix, instance_custom, instance_id);
	float palm_time = time * variation.w;
	vec3 oriented_wind = dynamic_sky_palm_wind(wind, palm_time, variation);
	float maximum_offset = 35.0 * settings.z * (1.0 + settings.w);
	vec3 trunk = dynamic_sky_palm_trunk_displacement(oriented_wind, speed, palm_time, flexibility.z, settings, variation, maximum_offset);
	vec3 crown = vec3(0.0);
	if (dot(flexibility.xy, flexibility.xy) > 0.0) {
		crown = dynamic_sky_weighted_foliage_displacement(vertex, palm_time, flexibility.xy,
			oriented_wind * variation.y, settings, variation.x);
		// Reserve the common trunk motion before fitting frond motion inside the culling bounds.
		float remaining = max(maximum_offset - length(trunk), 0.0);
		crown *= min(1.0, remaining / max(length(crown), 0.0001));
	}
	return vertex + inverse(mat3(model_matrix)) * (trunk + crown);
}

// Catalogue meshes with separate bark and foliage predate authored weights.
// Attenuate movement near the trunk axis and reserve flutter for the wider crown.
vec2 dynamic_sky_catalogue_crown_weights(vec3 vertex, float height) {
	float reach = length(vertex.xz) / max(abs(height), 0.01);
	return vec2(smoothstep(0.02, 0.18, reach), smoothstep(0.07, 0.24, reach));
}

#ifndef DYNAMIC_SKY_WIND_BEND_ONLY
vec3 dynamic_sky_bend_foliage(vec3 vertex, mat4 model_matrix, float time, float flutter_mask) {
	return dynamic_sky_bend_foliage_with_settings(vertex, model_matrix, time, flutter_mask, dynamic_sky_wind_velocity, dynamic_sky_foliage_settings);
}
#endif
