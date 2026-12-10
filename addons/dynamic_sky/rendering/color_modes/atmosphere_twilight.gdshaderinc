#ifndef DYNAMIC_SKY_ATMOSPHERE_TWILIGHT
#define DYNAMIC_SKY_ATMOSPHERE_TWILIGHT

// Log2 radiance corrections from matched linear HDR samples of the complete Clear dawn sky.
// Each matrix stores RGB coefficients for the constant, first and second azimuth harmonics.
// The spline tangents are derivatives with respect to the vertical ray component.
const int TWILIGHT_KNOT_COUNT = 9;
const float TWILIGHT_MIN_SUN_Y = -0.14;
const float TWILIGHT_MAX_SUN_Y = 0.16;
const float TWILIGHT_HORIZON_MIN_SUN_Y = -0.20;
const float TWILIGHT_HORIZON_MAX_SUN_Y = 0.23;
const float TWILIGHT_OUTER_SAMPLE_SUN_Y = 0.113039;
const float twilight_elevations[TWILIGHT_KNOT_COUNT] = float[](0.0000000, 0.0122170, 0.0314108, 0.0697565, 0.1391731, 0.2588190, 0.4694716, 0.7660444, 1.0000000);

const mat3 twilight_coefficients[TWILIGHT_KNOT_COUNT] = mat3[](
	mat3(vec3(-1.3541659, -0.7405806, -0.8203978), vec3(-1.0588296, -0.6519080, -0.1813322), vec3(-0.3013349, -0.3497923, -0.1304506)),
	mat3(vec3(-1.4315631, -0.8169546, -0.8062500), vec3(-0.6015705, -0.6403946, -0.1791910), vec3(-0.2522028, -0.2794923, -0.1271380)),
	mat3(vec3(-0.8647830, -0.6647955, -0.9184155), vec3(-0.0916176, -0.2138611, -0.1356484), vec3(-0.2295035, -0.1480546, -0.1076987)),
	mat3(vec3(-0.1168052, -0.2420950, -0.8769858), vec3(0.1662689, 0.2356789, 0.2157384), vec3(-0.2100508, -0.0877545, -0.0240322)),
	mat3(vec3(0.1496071, 0.0400407, -0.5409541), vec3(0.2027789, 0.3011660, 0.4019290), vec3(-0.1604703, -0.0617495, 0.0368458)),
	mat3(vec3(-0.0231478, -0.0839904, -0.4421950), vec3(0.2024946, 0.2388473, 0.3095369), vec3(-0.0753644, -0.0132553, 0.0776447)),
	mat3(vec3(-0.1465320, -0.1725934, -0.4544989), vec3(0.1298792, 0.1380072, 0.2122471), vec3(-0.0049225, 0.0280696, 0.1527219)),
	mat3(vec3(-0.1934958, -0.1922302, -0.5758313), vec3(0.1395394, 0.1401325, 0.1685629), vec3(0.1024638, 0.1370349, 0.2686419)),
	mat3(vec3(-0.2759875, -0.2930630, -0.8011121), vec3(0.1399308, 0.1500927, 0.1862683), vec3(0.2422202, 0.2516814, 0.3473327))
);

const mat3 twilight_tangents[TWILIGHT_KNOT_COUNT] = mat3[](
	mat3(vec3(-13.9765829, -9.0128143, 2.8202137), vec3(38.9773161, -3.7455362, 0.0375346), vec3(4.5794083, 5.3446068, 0.1697742)),
	mat3(vec3(8.9475372, -0.7287206, -2.1663124), vec3(34.3296792, 10.3182809, 0.4507099), vec3(2.9060422, 6.5736019, 0.4738905)),
	mat3(vec3(34.6777330, 12.2251410, -5.3647577), vec3(18.3484439, 23.9357343, 5.2551994), vec3(0.3648035, 5.4657782, 1.6128012)),
	mat3(vec3(9.7110104, 8.7418645, 4.7094253), vec3(0.8190652, 4.2356700, 8.6788884), vec3(0.6170041, -0.1432355, 1.9992953)),
	mat3(vec3(0.0907756, 0.7944272, 3.6321167), vec3(0.2824779, -0.6394175, -0.4805836), vec3(0.7694838, 0.5745460, 0.3237624)),
	mat3(vec3(-1.7191544, -1.4887440, -0.3949858), vec3(-0.2379811, -0.5020576, -0.7885238), vec3(0.5721667, 0.2702471, 0.3481705)),
	mat3(vec3(-0.0515365, 0.0837357, -0.0294031), vec3(-0.2300831, -0.2894635, -0.2645167), vec3(0.2464212, 0.2256843, 0.3779517)),
	mat3(vec3(-0.2804016, -0.2824293, -0.7763504), vec3(0.0848353, 0.1004530, -0.0085798), vec3(0.5064039, 0.4635043, 0.3676057)),
	mat3(vec3(-0.3886926, -0.5052724, -1.0562065), vec3(-0.0399081, 0.0136331, 0.1178074), vec3(0.6428426, 0.5033006, 0.3207212))
);

vec3 twilight_azimuth_terms(vec3 ray, vec3 sun) {
	// Weight higher harmonics by the horizontal projection so that they vanish at the zenith.
	float heading = dot(ray.xz, normalize(sun.xz));
	return vec3(1.0, heading, 2.0 * heading * heading - dot(ray.xz, ray.xz));
}

vec3 twilight_atmosphere_gain(float elevation, vec3 azimuth_terms) {
	int upper = 1;
	while (upper < TWILIGHT_KNOT_COUNT - 1 && elevation > twilight_elevations[upper]) {
		upper++;
	}
	int lower = upper - 1;
	float interval = twilight_elevations[upper] - twilight_elevations[lower];
	float t = clamp((elevation - twilight_elevations[lower]) / interval, 0.0, 1.0);
	float t2 = t * t;
	float t3 = t2 * t;
	mat3 coefficients =
		twilight_coefficients[lower] * (2.0 * t3 - 3.0 * t2 + 1.0)
		+ twilight_coefficients[upper] * (3.0 * t2 - 2.0 * t3)
		+ twilight_tangents[lower] * interval * (t3 - 2.0 * t2 + t)
		+ twilight_tangents[upper] * interval * (t3 - t2);
	return exp2(coefficients * azimuth_terms);
}

vec3 twilight_solar_log_gain(float elevation, float sun_elevation, vec3 azimuth_terms) {
	// HDR measurements with the Sun at -3.25 and +3.25 degrees. The three
	// matrices per solar elevation describe broad, low and horizon corrections.
	const mat3 below_sun[3] = mat3[](
		mat3(vec3(-1.89826, -1.30834, -1.13256), vec3(-0.02303, -0.07445, -0.07947), vec3(0.23413, 0.20540, 0.13753)),
		mat3(vec3(0.76479, 0.87110, 0.49496), vec3(0.42536, 0.08912, 0.26535), vec3(0.86604, 0.55195, 0.33559)),
		mat3(vec3(-0.87638, -1.50605, -1.58660), vec3(-0.24329, 0.09510, -0.22678), vec3(-0.81887, -0.40236, -0.33696))
	);
	const mat3 above_sun[3] = mat3[](
		mat3(vec3(-0.42699, -0.55077, -0.88061), vec3(0.33123, 0.16805, 0.13662), vec3(0.11129, 0.03418, -0.01292)),
		mat3(vec3(0.25554, 0.34090, 1.14966), vec3(-0.19657, -0.04843, -0.42667), vec3(0.20288, 0.06956, -0.07480)),
		mat3(vec3(-0.21714, 0.11358, 0.52852), vec3(1.03604, 0.30361, 0.31043), vec3(-0.17061, -0.07808, 0.07443))
	);
	const float sample_sun_y = 0.056641;
	float sun_height = abs(sun_elevation);
	float outer_sample = sun_elevation < 0.0 ? TWILIGHT_OUTER_SAMPLE_SUN_Y : sample_sun_y;
	float transition_end = sun_elevation < 0.0 ? -TWILIGHT_HORIZON_MIN_SUN_Y : TWILIGHT_MAX_SUN_Y;
	float weight = smoothstep(0.0, sample_sun_y, sun_height)
		* (1.0 - smoothstep(outer_sample, transition_end, sun_height));
	float low = exp(-6.0 * elevation);
	float horizon = exp(-20.0 * elevation);
	mat3 correction = sun_elevation < 0.0
		? below_sun[0] + below_sun[1] * low + below_sun[2] * horizon
		: above_sun[0] + above_sun[1] * low + above_sun[2] * horizon;
	return (correction * azimuth_terms) * weight;
}

#endif
