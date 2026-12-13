#ifndef CRIMSON_TERRAIN_WEATHER_INCLUDED
#define CRIMSON_TERRAIN_WEATHER_INCLUDED

#define DYNAMIC_SKY_TERRAIN_DEPOSITS
#include "res://addons/dynamic_sky/surfaces/deposits/weather_deposits.gdshaderinc"

// The terrain compositor supplies the blended opt-in weight of its visible materials.
#define APPLY_TERRAIN_WEATHER(position_world, normal_world, weight) APPLY_DYNAMIC_SKY_DEPOSITS(position_world, normal_world, dynamic_sky_radial_weather_at(position_world, dynamic_sky_weather) * clamp(weight, 0.0, 1.0))

#endif
