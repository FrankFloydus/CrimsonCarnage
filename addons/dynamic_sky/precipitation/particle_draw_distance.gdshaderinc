instance uniform vec2 weather_particle_distance_range = vec2(0.0);

float weather_particle_distance_alpha(float camera_distance) {
	float end = weather_particle_distance_range.y;
	if (end <= 0.0) {
		return 1.0;
	}
	float start = weather_particle_distance_range.x;
	return 1.0 - (start < end ? smoothstep(start, end, camera_distance) : step(end, camera_distance));
}
