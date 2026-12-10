@tool
class_name DynamicSkyAirborneSettings
extends Resource
## Editable local airborne weather tuning, applied to the rig's AirborneWeather component.

@export_group("Weather Density")
## Peak near-ground mist density in heavy rain.
@export_range(0.0, 0.12, 0.001) var rain_density: float = 0.019:
	set(value):
		if rain_density == value:
			return
		rain_density = value
		emit_changed()

## Peak near-ground mist density from blowing snow.
@export_range(0.0, 0.12, 0.001) var snow_density: float = 0.033:
	set(value):
		if snow_density == value:
			return
		snow_density = value
		emit_changed()

## Peak near-ground haze density from moving sand and dust.
@export_range(0.0, 0.16, 0.001) var dust_density: float = 0.052:
	set(value):
		if dust_density == value:
			return
		dust_density = value
		emit_changed()

## Scattered ambient sky energy in airborne dust. Higher values soften dark dust pockets.
@export_range(0.0, 0.6, 0.01) var dust_ambient_scattering: float = 0.26:
	set(value):
		if dust_ambient_scattering == value:
			return
		dust_ambient_scattering = value
		emit_changed()

## Maximum low haze stirred up by strong dry wind.
@export_range(0.0, 0.04, 0.001) var dry_wind_density: float = 0.008:
	set(value):
		if dry_wind_density == value:
			return
		dry_wind_density = value
		emit_changed()

@export_group("Dust Particles")
## Enables airborne dust cards and grains. Fog, wind and settled dust keep their normal behavior.
@export var dust_particles_enabled: bool = true:
	set(value):
		if dust_particles_enabled == value:
			return
		dust_particles_enabled = value
		emit_changed()

## Scales the number of broad dust cards and fine grains independently of fog. Zero stops dust emission.
@export_range(0.0, 1.0, 0.01) var dust_particle_density_scale: float = 1.0:
	set(value):
		var density := clampf(value, 0.0, 1.0)
		if dust_particle_density_scale == density:
			return
		dust_particle_density_scale = density
		emit_changed()

## Opacity of airborne dust particles. Zero hides them while preserving wind fog and dust deposits.
@export_range(0.0, 1.0, 0.01) var dust_particle_alpha: float = 0.60:
	set(value):
		var opacity := clampf(value, 0.0, 1.0)
		if dust_particle_alpha == opacity:
			return
		dust_particle_alpha = opacity
		emit_changed()

## Additional opacity multiplier for large dust swirls after dusk. Fine dust and daylight are unaffected.
@export_range(0.0, 1.0, 0.01) var night_billow_opacity: float = 0.35:
	set(value):
		var opacity := clampf(value, 0.0, 1.0)
		if night_billow_opacity == opacity:
			return
		night_billow_opacity = opacity
		emit_changed()

## Tint multiplied into the light scattered by dust sprites. White keeps the resolved scene color.
@export_color_no_alpha var dust_particle_tint: Color = Color.WHITE:
	set(value):
		if dust_particle_tint == value:
			return
		dust_particle_tint = value
		emit_changed()

## Scales the width and height of broad dust swirls. One keeps the original size.
@export_range(0.1, 3.0, 0.01, "suffix:×") var dust_card_size: float = 1.0:
	set(value):
		if dust_card_size == value:
			return
		dust_card_size = value
		emit_changed()

## Scales suspended grains and fine spots. One keeps the original size.
@export_range(0.1, 3.0, 0.01, "suffix:×") var dust_grain_size: float = 1.0:
	set(value):
		if dust_grain_size == value:
			return
		dust_grain_size = value
		emit_changed()

## Nominal dust travel speed at the strongest wind, before gusts. Other dust rendering modes scale relative to 14 m/s.
@export_range(0.0, 28.0, 0.1, "suffix:m/s") var dust_wind_velocity: float = 14.0:
	set(value):
		if dust_wind_velocity == value:
			return
		dust_wind_velocity = value
		emit_changed()

## Controls variation around the mean dust path. Zero makes drift more uniform without changing the shared wind gusts.
@export_range(0.0, 2.0, 0.01, "suffix:×") var dust_velocity_randomization: float = 1.0:
	set(value):
		if dust_velocity_randomization == value:
			return
		dust_velocity_randomization = value
		emit_changed()

## Scales the lifetime clock and motion of dust particles. One runs at normal speed and leaves fog motion independent.
@export_range(0.1, 2.0, 0.01, "suffix:×") var dust_particle_time_scale: float = 1.0:
	set(value):
		if dust_particle_time_scale == value:
			return
		dust_particle_time_scale = value
		emit_changed()

@export_group("Shelter")
## Surfaces on these physics layers place the haze at ground level and shelter the camera.
@export_flags_3d_physics var shelter_mask: int = 1:
	set(value):
		if shelter_mask == value:
			return
		shelter_mask = value
		emit_changed()

## Distance to check above the camera for a roof, in meters.
@export_range(0.0, 40.0, 0.1, "suffix:m") var roof_probe_height: float = 12.0:
	set(value):
		if roof_probe_height == value:
			return
		roof_probe_height = value
		emit_changed()

## Distance to search below the camera for the ground, in meters.
@export_range(0.0, 100.0, 1.0, "suffix:m") var ground_probe_depth: float = 35.0:
	set(value):
		if ground_probe_depth == value:
			return
		ground_probe_depth = value
		emit_changed()

@export_group("Weather Color")
## Neutral mist tint in rain.
@export var rain_color: Color = Color(0.76, 0.82, 0.88):
	set(value):
		if rain_color == value:
			return
		rain_color = value
		emit_changed()

## Tint of wind-driven snow under an overcast sky.
@export var snow_color: Color = Color(0.84, 0.88, 0.93):
	set(value):
		if snow_color == value:
			return
		snow_color = value
		emit_changed()

## Warm mineral tint for airborne dust.
@export var dust_color: Color = Color(0.67, 0.56, 0.43):
	set(value):
		if dust_color == value:
			return
		dust_color = value
		emit_changed()
