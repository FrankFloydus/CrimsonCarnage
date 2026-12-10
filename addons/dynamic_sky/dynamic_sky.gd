@tool
class_name DynamicSky
extends Node3D
## Owns the clock, atmosphere, directional lights, and global weather for one world.

signal weather_transition_finished(profile: DynamicSkyWeather)
signal editor_weather_authored(profile: DynamicSkyWeather)
signal editor_hour_authored(hour: float)
## Reports each civil hour crossed during normal runtime advancement.
signal civil_hour_changed(hour: int, day_offset: int)
## Reports a new Gregorian date at runtime midnight.
signal civil_date_changed(date: Dictionary)
## Reports a geometric sunrise with its civil day and local hour.
signal sunrise(day_offset: int, hour: float)
## Reports a geometric sunset with its civil day and local hour.
signal sunset(day_offset: int, hour: float)
## Reports a midnight crossed during normal runtime advancement.
signal midnight(day_offset: int)
## Reports the first visible return stroke or an obscured cloud flash.
signal lightning_struck(world_position: Vector3, intensity: float)

## Authored cloud-rendering selection. Material Default leaves the actual material's mode untouched.
enum CloudMode {
	## Uses the mode currently authored on the native sky material.
	MATERIAL_DEFAULT = -1,
	## Ray-marches the world-space volume.
	VOLUMETRIC = 0,
	## Uses the stationary packed-lighting dome.
	STATIC = 1,
	## Omits cloud rendering.
	CLEAR = 2,
	## Uses the advected layered cloud field.
	DYNAMIC_2D = 3,
	## Uses the celestial backdrop and suspends terrestrial observer effects.
	SPACE = 4,
}
## Independent sky-color selection for terrestrial cloud modes.
enum ColorMode {
	## Uses the color mode currently authored on the native sky material.
	MATERIAL_DEFAULT = -1,
	## Uses atmosphere scattering lookup tables.
	SKY_ATMOSPHERE = 0,
	## Uses the separate artist-controlled sun and moon color tables.
	SIMPLIFIED_COLOR = 1,
}

const FACTORY_WEATHER = DynamicSkyConfiguration.FACTORY_WEATHER
const WeatherState = preload("res://addons/dynamic_sky/weather/weather_state.gd")
const RadialStormSpawning = preload("res://addons/dynamic_sky/weather/radial_storm_spawning.gd")
const RadialStormScheduler = preload("res://addons/dynamic_sky/weather/radial_storm_scheduler.gd")
const SkyClock = preload("res://addons/dynamic_sky/weather/clock/sky_clock.gd")
const PlanetLighting = preload("res://addons/dynamic_sky/astronomy/planet_lighting.gd")
const CloudDaylightTransport = preload("res://addons/dynamic_sky/rendering/cloud_daylight_transport.gd")
const MaterialWeatherBinding = preload("res://addons/dynamic_sky/surfaces/material_weather_binding.gd")
const MaterialWeatherPreview = preload("res://addons/dynamic_sky/surfaces/material_weather_preview.gd")
const EditorSkyMaterial = preload("res://addons/dynamic_sky/rendering/editor_sky_material.gd")
const LiveWeather = preload("res://addons/dynamic_sky/weather/live_weather.gd")
const DEFAULT_WEATHER_LIBRARY = preload("res://addons/dynamic_sky/presets/weather_library.tres")
const PRECIPITATION_SCENE = preload("res://addons/dynamic_sky/precipitation/precipitation.tscn")
const AIRBORNE_SCENE = preload("res://addons/dynamic_sky/weather/airborne/airborne_weather.tscn")
const WIND_DEBRIS_SCENE = preload("res://addons/dynamic_sky/weather/wind_debris/wind_debris.tscn")
const LIGHTNING_SCENE = preload("res://addons/dynamic_sky/lightning/lightning.tscn")
const GROUP := &"dynamic_sky_worlds"
const CLOUD_OFFSET_PERIOD := 128.0
# The matched clear-weather wind of 0.6 m/s crosses a morph cycle in about 390 seconds.
const WISP_MORPH_DISTANCE_KM := 0.233
const MAX_RADIAL_CLOUD_CELLS := 8
const SOURCE_NIGHT_DUST_FOG_CHROMA := Vector3(1.048197, 0.970968, 1.145661)
const SOURCE_DAY_DUST_FOG_SCALE := Color(0.74605, 0.73285, 0.80466, 1.0)
const NATIVE_HEIGHT_FOG_SETTER := &"environment_set_fog_height_integrated"
const CONFIGURATION_REFERENCES: Array[StringName] = [
	&"astronomy", &"start_weather", &"start_weather_overrides", &"override_start_weather",
	&"climate", &"wind_settings", &"weather_presets", &"exposure_settings",
	&"clock_settings", &"celestial_settings", &"additional_planets", &"cloud_settings", &"look_settings",
	&"rainbow_settings", &"snow_settings", &"airborne_settings", &"wind_fog_settings",
	&"screen_settings", &"wind_shake_settings", &"wind_debris_settings",
	&"weather_audio_settings", &"lightning_settings", &"material_weather_settings",
	&"rain_settings", &"particle_settings", &"cloud_shadow_settings", &"radial_storm_spawning",
]

@export_group("Configuration")
## Reusable Inspector configuration. Its resources travel with this rig into other scenes.
## Empty keeps this root's individually authored values and typed settings resources.
@export var configuration: DynamicSkyConfiguration:
	set(value):
		if configuration == value:
			return
		if configuration != null and configuration.changed.is_connected(_apply_configuration):
			configuration.changed.disconnect(_apply_configuration)
		configuration = value
		if configuration != null:
			configuration.changed.connect(_apply_configuration)
		notify_property_list_changed()
		if is_node_ready():
			_configuration_values.clear()
			_configuration_references.clear()
			_apply_configuration()

@export_group("Clock")
## Time in hours. Without Astronomy or custom clock settings, sunrise is at 6 and sunset at 18.
@export_range(0.0, 24.0, 0.01, "suffix:h") var time_of_day: float = 9.6:
	set(value):
		var hour := fposmod(value, 24.0)
		var authored_change := (
			Engine.is_editor_hint() and is_node_ready()
			and not _advancing_clock and not is_equal_approx(time_of_day, hour)
		)
		time_of_day = hour
		_celestial_changed()
		if authored_change:
			editor_hour_authored.emit(time_of_day)

## Real seconds per full day when the separate day and night schedule is inactive.
@export_range(0.0, 3600.0, 1.0, "or_greater", "suffix:s") var day_length_seconds: float = 0.0

## Optional day and night durations, dawn and dusk, and clock speed.
@export var clock_settings: DynamicSkyClockSettings:
	set(value):
		_watch_resource_change(clock_settings, value, _clock_settings_changed)
		clock_settings = value
		_clock_settings_changed()

## Follows the computer clock in the editor and at runtime. Astronomy selects its UTC offset.
## With no Astronomy resource, the operating system's local time zone is used.
@export var use_system_time: bool = false:
	set(value):
		use_system_time = value
		notify_property_list_changed()
		if is_node_ready():
			if use_system_time:
				_synchronize_system_time()
			_clock.reset(_calendar_day_offset, time_of_day, astronomy)
			set_process(not Engine.is_editor_hint() or use_system_time)

## Tilt of the simple solar path in degrees. Astronomy separately defines geographic latitude.
@export_range(-89.0, 89.0, 0.1, "degrees") var latitude: float = 30.0:
	set(value):
		latitude = clampf(value, -89.0, 89.0)
		_celestial_changed()

## Rotates the solar arc around world up. Zero places north at world negative Z.
@export_range(-180.0, 180.0, 0.1, "degrees") var north_rotation: float = 0.0:
	set(value):
		north_rotation = value
		_celestial_changed()

## Optional civil date and longitude for calculated sun, moon, and star positions.
@export var astronomy: DynamicSkyAstronomy:
	set(value):
		if astronomy != null and astronomy.changed.is_connected(_celestial_changed):
			astronomy.changed.disconnect(_celestial_changed)
		astronomy = value
		if astronomy != null:
			astronomy.changed.connect(_celestial_changed)
		notify_property_list_changed()
		_celestial_changed()

@export_group("Celestial Appearance")
## Art direction for the Sun and Moon disks, their paths, and the Moon phase.
@export var celestial_settings: DynamicSkyCelestialSettings:
	set(value):
		_watch_resource_change(celestial_settings, value, _celestial_changed)
		celestial_settings = value
		_celestial_changed()

## Adds up to four textured celestial disks and four optional lights with independent placement.
@export var additional_planets: Array[DynamicSkyPlanet] = []:
	set(value):
		for planet in additional_planets:
			_watch_resource_change(planet, null, _planets_changed)
		additional_planets = value.duplicate()
		for planet in additional_planets:
			_watch_resource_change(null, planet, _planets_changed)
		_planets_changed()

@export_group("Weather")
## Weather for scene startup and editor preview. Edit the local resource or drop a saved preset here.
@export var start_weather: DynamicSkyWeather:
	set(value):
		_watch_resource_change(start_weather, value, _start_weather_changed)
		start_weather = value
		_start_weather_changed()

## Allows this scene to override selected fields on the starting preset.
@export var override_start_weather: bool = false:
	set(value):
		override_start_weather = value
		if value and start_weather_overrides == null and configuration == null:
			var settings := DynamicSkyStartWeatherOverrides.new()
			settings.initialize_from(start_weather if start_weather != null else FACTORY_WEATHER)
			start_weather_overrides = settings
		notify_property_list_changed()
		_start_weather_changed()

## Selected property values applied on top of Start Weather at startup and in the editor.
@export var start_weather_overrides: DynamicSkyStartWeatherOverrides:
	set(value):
		_watch_resource_change(start_weather_overrides, value, _start_weather_changed)
		start_weather_overrides = value
		_start_weather_changed()

## Weather entries for the demo and runtime menus. An empty array uses the stock library.
@export_storage var weather_presets: Array[DynamicSkyWeather] = DEFAULT_WEATHER_LIBRARY.presets.duplicate():
	set(value):
		weather_presets = DEFAULT_WEATHER_LIBRARY.presets.duplicate() if value.is_empty() else value
		notify_property_list_changed()

@export_group("Camera Weather Exposure")
## Observer effects for volumetric clouds, water surfaces, and nighttime dust exposure.
## Global weather, per-position physics wind, and surface accumulation use the unfiltered state.
@export var exposure_settings: DynamicSkyExposureSettings = preload("res://addons/dynamic_sky/weather/exposure/exposure_settings.tres"):
	set(value):
		exposure_settings = value
		if is_instance_valid(_exposure):
			_exposure.settings = value
		if is_node_ready() and not _weather.current.is_empty():
			_refresh_view_weather()
			_apply_sky()
			_apply_weather_effects(0.0)

@export_group("Climate and Automation")
## Seasonal blending, temperature offsets, and optional automatic weather changes.
@export var climate: DynamicSkyClimate:
	set(value):
		_watch_resource_change(climate, value, _climate_settings_changed)
		climate = value
		_climate_settings_changed()


## Optional schedule for storms that travel across the active camera. Manually placed storms remain independent.
@export var radial_storm_spawning: RadialStormSpawning


@export_group("Sky Rendering")
## Cloud pattern UV displacement per meter of horizontal wind travel.
@export_range(0.0, 0.01, 0.0001, "or_greater") var cloud_drift_scale: float = 0.001

## Cloud shape, layering, lighting, and motion. Unselected shape overrides preserve the Sky material.
@export var cloud_settings: DynamicSkyCloudSettings:
	set(value):
		_watch_resource_change(cloud_settings, value, _cloud_authoring_changed)
		cloud_settings = value
		_cloud_authoring_changed()

## Sky and lighting grading, night brightness, and artistic distance-fog controls.
@export var look_settings: DynamicSkyLookSettings:
	set(value):
		_watch_resource_change(look_settings, value, _redraw_authored_sky)
		look_settings = value
		_redraw_authored_sky()

## Cloud renderer selected by the root. Material Default preserves the actual sky material's setting.
@export var cloud_mode: CloudMode = CloudMode.MATERIAL_DEFAULT:
	set(value):
		cloud_mode = clampi(value, CloudMode.MATERIAL_DEFAULT, CloudMode.SPACE)
		if is_node_ready() and cloud_mode >= 0:
			set_cloud_mode(cloud_mode)

## Sky-color path independent of cloud rendering. Material Default preserves native material authoring.
@export var color_mode: ColorMode = ColorMode.MATERIAL_DEFAULT:
	set(value):
		color_mode = clampi(value, ColorMode.MATERIAL_DEFAULT, ColorMode.SIMPLIFIED_COLOR)
		if is_node_ready() and color_mode >= 0:
			set_color_mode(color_mode)

## Volume sampling quality. Material Default preserves the saved sky material's setting.
@export_enum("Material Default:-1", "Balanced:0", "High:1") var volumetric_quality: int = -1:
	set(value):
		volumetric_quality = clampi(value, -1, 1)
		if is_node_ready():
			_sync_environment_resources()
		if _sky_material != null and volumetric_quality >= 0:
			_set_sky_parameter(&"volumetric_quality", volumetric_quality)

## Directional cloud-shadow projection, resolution, sampling, strength, and refresh controls.
## Empty restores the component's saved standalone values.
@export var cloud_shadow_settings: DynamicSkyCloudShadowSettings:
	set(value):
		_watch_effect_settings(cloud_shadow_settings, value)
		cloud_shadow_settings = value
		_effect_settings_changed()

@export_group("Shared Weather Effects")
@export_subgroup("Wind Simulation")
## Shared gust timing, front spacing, variation limits and optional direction override. Edit wind speed and gustiness on the weather's Wind module.
@export var wind_settings: DynamicSkyWindSettings = preload("res://addons/dynamic_sky/weather/wind/wind_settings.tres")

@export_subgroup("Atmospheric Optics")
## Anti-solar rainbow optics and lingering rain/fog moisture. Disabled in the saved default.
## This resource owns the effect's tuning; the sky material receives its runtime outputs.
@export var rainbow_settings: DynamicSkyRainbowSettings:
	set(value):
		if rainbow_settings != null and rainbow_settings.changed.is_connected(_rainbow_settings_changed):
			rainbow_settings.changed.disconnect(_rainbow_settings_changed)
		rainbow_settings = value
		if rainbow_settings != null:
			rainbow_settings.changed.connect(_rainbow_settings_changed)
		_rainbow_settings_changed()

@export_subgroup("Precipitation")
## Visible near, middle, and distant rain, optics, splashes, and storm spray.
## Its enable switch leaves the weather rain channel, sky, audio, and surface wetness independent.
@export var rain_settings: DynamicSkyRainSettings:
	set(value):
		_watch_effect_settings(rain_settings, value)
		rain_settings = value
		_effect_settings_changed()

## Spawn volume, trajectory cache, wind scale, and flake size for snowfall.
## Empty restores the component's saved standalone settings.
@export var snow_settings: DynamicSkySnowSettings:
	set(value):
		_watch_effect_settings(snow_settings, value)
		snow_settings = value
		_effect_settings_changed()

@export_subgroup("Shared Particle Settings")
## Shared particle visibility and draw-distance limits across precipitation, dust, and wind debris.
@export var particle_settings: DynamicSkyParticleSettings:
	set(value):
		_watch_effect_settings(particle_settings, value)
		particle_settings = value
		_effect_settings_changed()

## Camera used to position precipitation and update its shelter/collision field. Empty follows the active viewport camera.
@export var precipitation_camera: Camera3D:
	set(value):
		precipitation_camera = value
		_effect_settings_changed()

## Enables the camera precipitation heightfield and geometry-clipped snow trajectories.
@export var precipitation_surface_collision: bool = true:
	set(value):
		precipitation_surface_collision = value
		_effect_settings_changed()

## Enables small snow contact effects when precipitation surface collision is enabled.
@export var snow_contact_enabled: bool = true:
	set(value):
		snow_contact_enabled = value
		_effect_settings_changed()


@export_subgroup("Airborne Weather")
## Local rain mist, snow haze, sand density, colors, and shelter probes.
## Empty restores the component's saved standalone settings.
@export var airborne_settings: DynamicSkyAirborneSettings:
	set(value):
		_watch_effect_settings(airborne_settings, value)
		airborne_settings = value
		_effect_settings_changed()

## Selects volumetric or post-process wind fog and owns its density and sampling controls.
## Empty restores the component's saved standalone settings.
@export var wind_fog_settings: DynamicSkyWindFogSettings:
	set(value):
		_watch_effect_settings(wind_fog_settings, value)
		wind_fog_settings = value
		_effect_settings_changed()


@export_subgroup("Screen Weather")
## Camera droplets, frost, heat distortion, and shelter response.
## Empty restores the component's saved standalone settings.
@export var screen_settings: DynamicSkyScreenSettings:
	set(value):
		_watch_effect_settings(screen_settings, value)
		screen_settings = value
		_effect_settings_changed()

## Camera whose lens receives droplets, frost, and heat distortion. Empty follows the active viewport camera.
@export var screen_camera: Camera3D:
	set(value):
		screen_camera = value
		_effect_settings_changed()


@export_subgroup("Wind Effects")
## Wind thresholds, view offsets, frequency, response, and shelter for optional camera shake.
## Empty restores the component's saved standalone settings.
@export var wind_shake_settings: DynamicSkyWindShakeSettings:
	set(value):
		_watch_effect_settings(wind_shake_settings, value)
		wind_shake_settings = value
		_effect_settings_changed()

## Camera receiving optional wind offsets. Empty follows the active viewport camera.
@export var wind_shake_camera: Camera3D:
	set(value):
		wind_shake_camera = value
		_effect_settings_changed()

## Opts into reversible camera offsets from strong wind. Disabled in the saved default.
@export var wind_shake_enabled: bool = false:
	set(value):
		wind_shake_enabled = value
		_effect_settings_changed()


## Enables flying debris and owns wind thresholds, shelter, and surface collision.
## Empty restores the component's saved standalone settings.
@export var wind_debris_settings: DynamicSkyWindDebrisSettings:
	set(value):
		_watch_effect_settings(wind_debris_settings, value)
		wind_debris_settings = value
		_effect_settings_changed()

## Camera followed by flying leaves, needles, and twigs. Empty follows the active viewport camera.
@export var wind_debris_camera: Camera3D:
	set(value):
		wind_debris_camera = value
		_effect_settings_changed()


@export_subgroup("Weather Audio")
## Weather recordings, their mix levels, sound occlusion, and thunder propagation.
## Empty restores the component's saved standalone settings.
@export var weather_audio_settings: DynamicSkyWeatherAudioSettings:
	set(value):
		_watch_effect_settings(weather_audio_settings, value)
		weather_audio_settings = value
		_effect_settings_changed()

## Listener position for rain/wind shelter and thunder propagation. Empty follows the active camera.
@export var audio_listener: Node3D:
	set(value):
		audio_listener = value
		_effect_settings_changed()


@export_subgroup("Lightning Strikes")
## Strike geometry, observer distance, collision, branch, and return-stroke tuning.
## Empty restores the component's saved standalone settings.
@export var lightning_settings: DynamicSkyLightningSettings:
	set(value):
		_watch_effect_settings(lightning_settings, value)
		lightning_settings = value
		_effect_settings_changed()

## Observer used to place distant strikes. Empty follows the active camera.
@export var lightning_observer: Node3D:
	set(value):
		lightning_observer = value
		_effect_settings_changed()

@export_group("Material Weather")
## Applies accumulated wetness, snow, and dust to geometry whose existing shader includes the
## DynamicSky weather hook. Custom shaders are preserved; incompatible shaders are untouched.
@export var material_weather_settings: DynamicSkyMaterialWeatherSettings = preload("res://addons/dynamic_sky/surfaces/material_weather_settings.tres"):
	set(value):
		_watch_effect_settings(material_weather_settings, value)
		material_weather_settings = value
		_effect_settings_changed()

@export_group("Temperature")
## Clear-weather air temperature during the warmest part of the day, in degrees Celsius.
@export_range(-60.0, 60.0, 0.1, "suffix:°C") var day_temperature: float = 18.0

## Clear-weather air temperature at night, in degrees Celsius.
@export_range(-80.0, 60.0, 0.1, "suffix:°C") var night_temperature: float = 7.0

@export_group("Lighting")
## Direct sunlight energy at high elevation in clear conditions.
@export_range(0.0, 8.0, 0.01, "or_greater") var sun_energy: float = 1.25:
	set(value):
		sun_energy = maxf(value, 0.0)
		_apply_sky()

## Direct moonlight energy at high elevation in clear conditions.
@export_range(0.0, 2.0, 0.01, "or_greater") var moon_energy: float = 0.18:
	set(value):
		moon_energy = maxf(value, 0.0)
		_apply_sky()

## Sunlight tint when the sun is high in the sky.
@export var daylight_color: Color = Color(1.0, 0.94, 0.85):
	set(value):
		daylight_color = value
		_apply_sky()

## Authored sRGB tint of the moon directional light. Phase and weather scale its energy separately.
@export var moon_light_color: Color = Color(0.69846177, 0.77201432, 0.93793751):
	set(value):
		moon_light_color = value
		_apply_sky()

## Sunlight tint as the sun passes through the horizon.
@export var sunset_light_color: Color = Color(1.0, 0.48, 0.23):
	set(value):
		sunset_light_color = value
		_apply_sky()

## Distance fog tint at noon.
@export var day_fog_color: Color = Color(0.59, 0.67, 0.76):
	set(value):
		day_fog_color = value
		_apply_sky()

## Distance fog tint at night.
@export var night_fog_color: Color = Color(0.10, 0.15, 0.24):
	set(value):
		night_fog_color = value
		_apply_sky()

## Distance fog tint under a dense daytime cloud layer.
@export var overcast_fog_color: Color = Color(0.48, 0.54, 0.63):
	set(value):
		overcast_fog_color = value
		_apply_sky()

## Distance fog tint in dense airborne dust.
@export var dust_fog_color: Color = Color(0.62, 0.53, 0.43):
	set(value):
		dust_fog_color = value
		_apply_sky()

## Peak directional fill from sheet flashes. Zero also disables lightning glow in the sky.
@export_range(0.0, 5.0, 0.01, "or_greater") var lightning_energy: float = 1.45

## Real seconds for the sheet light and sky glow to decay.
@export_range(0.05, 1.0, 0.01, "suffix:s") var lightning_duration: float = 0.26

@export_group("Height Fog")
## Applies the active weather profile's height falloff and start distance in supported Forward+ builds.
## The active Environment still owns the fog reference height and the authored settings used on opt-out.
@export var drive_height_fog_from_weather: bool = false:
	set(value):
		if drive_height_fog_from_weather == value:
			return
		drive_height_fog_from_weather = value
		if not value:
			_restore_authored_height_fog()
		if is_node_ready():
			_apply_sky()


const EFFECT_RESOURCE_BINDINGS := {
	&"rain_settings": [^"Precipitation/Rain", &"settings"],
	&"cloud_shadow_settings": [^"CloudShadows", &""],
	&"snow_settings": [^"Precipitation/Snowfall", &"settings"],
	&"airborne_settings": [^"AirborneWeather", &""],
	&"wind_fog_settings": [^"AirborneWeather", &"wind_fog_settings"],
	&"screen_settings": [^"ScreenWeather", &"settings"],
	&"wind_shake_settings": [^"WindCameraShake", &"settings"],
	&"wind_debris_settings": [^"WindDebris", &""],
	&"weather_audio_settings": [^"WeatherAudio", &""],
	&"lightning_settings": [^"LightningStrikes", &""],
}
const EFFECT_SCALAR_FIELDS: Array[StringName] = [
	&"precipitation_surface_collision", &"snow_contact_enabled", &"wind_shake_enabled",
]

var _effect_fallbacks: Dictionary = {}
var _applying_effect_authoring: bool = false
var _material_weather := MaterialWeatherBinding.new()
var _weather := WeatherState.new()
var _radial_storm_scheduler := RadialStormScheduler.new()
var _clock := SkyClock.new()
var _advancing_clock: bool = false
## Keep subpixel movement even after the Dynamic 2D pattern has traveled many kilometers.
var _cloud_offset_x := 0.0
var _cloud_offset_z := 0.0
var _cloud_clock_origin: float = 0.0
var _cloud_motion_seconds: float = 0.0
var _wisp_motion := Vector3.ZERO
var _cloud_run_seed: int = randi()
var _cloud_startup_offsets := Vector3.ZERO
var _cloud_authored_parameters: Dictionary[StringName, Variant] = {}
var _planet_parameters: Dictionary = {}
var _planet_lighting := PlanetLighting.new()
var _planet_warnings := PackedStringArray()
var _planet_parameters_dirty := true
var _planets_follow_celestials := false
var _planet_sun_direction := Vector3.ZERO
var _planet_moon_direction := Vector3.ZERO
var _sky_parameter_bases: Dictionary[StringName, Variant] = {}
var _wind_phase: float = 0.0
var _wind_direction_elapsed: float = 0.0
var _rainbow_moisture: float = 0.0
var _flash_remaining: float = 0.0
var _flash_intensity: float = 0.0
var _flash_world_position: Vector3
var _sheet_light_base_color := Color.WHITE
var _lightning_rng := RandomNumberGenerator.new()
var _lightning_budget: float = 0.0
var _climate_rng := RandomNumberGenerator.new()
var _climate_time_remaining: float = 0.0
var _calendar_day_offset: int = 0
var _astronomy_state: Dictionary[StringName, Variant]
var _environment: Environment
var _weather_height_fog_environment: Environment
var _native_sky: Sky
var _native_sky_material: ShaderMaterial
var _sky_material: ShaderMaterial
var _editor_sky_material := EditorSkyMaterial.new()
var _editor_shader_refresh_at: int = 0
var _cloud_projector_active: bool = false
var _configuration_values: Dictionary[StringName, Variant] = {}
var _configuration_references: Dictionary[StringName, Variant] = {}
var _scene_environment: Environment
var _template_environment: Environment
var _template_environment_values: Dictionary = {}
var _template_environment_captured: bool = false
var _has_scene_environment_override: bool = false
var _applying_startup_configuration: bool = false
var _view_weather: Dictionary[StringName, Variant] = {}
var _observer_underwater: bool = false
var _airborne_exposure: float = 1.0
var _thunder_exposure: float = 1.0
var _exposure_camera_id: int = 0
var _wet_on_emerge_pending: bool = false
var _underwater_fog_environment: WeakRef
var _underwater_fog_enabled: bool = false
var _editor_weather_camera: Camera3D
var _editor_weather_position := Vector3.ZERO
var _preview_precipitation
var _preview_airborne: DynamicSkyAirborneWeather
var _preview_wind_debris: DynamicSkyWindDebris
var _preview_lightning: DynamicSkyLightning
var _preview_sheet_light: DirectionalLight3D
var _preview_surfaces: Array[DynamicSkySurface] = []
var _preview_material_weather := MaterialWeatherPreview.new()
var _preview_material_refresh := 0.0
var _resolved_start_weather: DynamicSkyWeather

@onready var _sun: DirectionalLight3D = get_node_or_null("Sun")
@onready var _moon: DirectionalLight3D = get_node_or_null("Moon")
@onready var _lightning: DirectionalLight3D = get_node_or_null("Lightning")
@onready var _strikes: DynamicSkyLightning = get_node_or_null("LightningStrikes")
@onready var _cloud_shadows: DynamicSkyCloudShadows = get_node_or_null("CloudShadows")
@onready var _precipitation = get_node_or_null("Precipitation")
@onready var _audio = get_node_or_null("WeatherAudio")
@onready var _airborne: DynamicSkyAirborneWeather = get_node_or_null("AirborneWeather")
@onready var _wind_debris: DynamicSkyWindDebris = get_node_or_null("WindDebris")
@onready var _screen_weather: DynamicSkyScreenWeather = get_node_or_null("ScreenWeather")
@onready var _modifiers: DynamicSkyModifierStack = get_node_or_null("Modifiers")
@onready var _exposure: DynamicSkyWeatherExposure = get_node_or_null("WeatherExposure")


func _init() -> void:
	start_weather = FACTORY_WEATHER.duplicate(true) as DynamicSkyWeather


func _enter_tree() -> void:
	# Parent enter_tree runs before the internal emitters cache their settings in ready.
	_applying_effect_authoring = true
	if configuration != null:
		for field in EFFECT_RESOURCE_BINDINGS:
			set(field, configuration.get(field))
		for field in EFFECT_SCALAR_FIELDS:
			set(field, configuration.get(field))
	_applying_effect_authoring = false
	_apply_effect_authoring()


func _watch_effect_settings(previous: Resource, next: Resource) -> void:
	_watch_resource_change(previous, next, _effect_settings_changed)


func _watch_resource_change(previous: Resource, next: Resource, callback: Callable) -> void:
	if previous != null and previous.changed.is_connected(callback):
		previous.changed.disconnect(callback)
	if next != null and not next.changed.is_connected(callback):
		next.changed.connect(callback)


func _effect_settings_changed() -> void:
	if not is_inside_tree() or _applying_effect_authoring:
		return
	_apply_effect_authoring()
	if is_node_ready() and not _weather.current.is_empty():
		if Engine.is_editor_hint():
			_preview_material_refresh = 0.0
			_apply_sky()
		_apply_weather_effects(0.0)


func _climate_settings_changed() -> void:
	_climate_time_remaining = 0.0
	_preview_material_refresh = 0.0


func _apply_effect_authoring() -> void:
	for field in EFFECT_RESOURCE_BINDINGS:
		var binding: Array = EFFECT_RESOURCE_BINDINGS[field]
		var component := get_node_or_null(binding[0])
		if component == null:
			continue
		var authored := get(field) as Resource
		_watch_effect_settings(null, authored)
		var property_name: StringName = binding[1]
		if not property_name.is_empty():
			if not _effect_fallbacks.has(field):
				_effect_fallbacks[field] = component.get(property_name)
			var target: Variant = authored if authored != null else _effect_fallbacks[field]
			if component.get(property_name) != target:
				component.set(property_name, target)
		else:
			if authored != null:
				if not _effect_fallbacks.has(field):
					_effect_fallbacks[field] = {}
				var component_changed := false
				for property in authored.get_property_list():
					if not (property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE and property.usage & PROPERTY_USAGE_STORAGE):
						continue
					if not _effect_fallbacks[field].has(property.name):
						_effect_fallbacks[field][property.name] = component.get(property.name)
					if component.get(property.name) != authored.get(property.name):
						component.set(property.name, authored.get(property.name))
						component_changed = true
				if component_changed and field == &"cloud_shadow_settings":
					component.request_refresh()
			elif _effect_fallbacks.has(field):
				for property in _effect_fallbacks[field]:
					component.set(property, _effect_fallbacks[field][property])
	var precipitation := get_node_or_null("Precipitation")
	if precipitation != null:
		precipitation.camera_override = precipitation_camera
		precipitation.surface_collision_enabled = precipitation_surface_collision
		precipitation.enable_snow_contact = snow_contact_enabled
	var screen := get_node_or_null("ScreenWeather")
	if screen != null:
		screen.camera_override = screen_camera
	var shake := get_node_or_null("WindCameraShake")
	if shake != null:
		shake.camera_override = wind_shake_camera
		shake.sky_rig = self
		shake.enabled = wind_shake_enabled
	var debris := get_node_or_null("WindDebris")
	if debris != null:
		debris.camera_override = wind_debris_camera
	var audio := get_node_or_null("WeatherAudio")
	if audio != null:
		audio.listener_override = audio_listener
	var strikes := get_node_or_null("LightningStrikes")
	if strikes != null:
		strikes.observer = lightning_observer
	if is_node_ready():
		_sync_particle_draw_distance()
	_sync_preview_effect_settings()


func _notification(what: int) -> void:
	if what == NOTIFICATION_SCENE_INSTANTIATED and not _template_environment_captured:
		var world_environment := get_node_or_null("WorldEnvironment") as WorldEnvironment
		_template_environment = null if world_environment == null else world_environment.environment
		_template_environment_values = _get_environment_values(_template_environment)
		_template_environment_captured = true


func _get_environment_values(resource: Resource) -> Dictionary:
	# PackedScene can copy local-to-scene overrides into an existing resource in place.
	# Keep value snapshots for the native hierarchy; textures and shaders remain shared references.
	var values: Dictionary = {}
	if resource == null:
		return values
	for property in resource.get_property_list():
		if not (property.usage & PROPERTY_USAGE_STORAGE):
			continue
		var value: Variant = resource.get(property.name)
		if value is Environment or value is Sky or value is ShaderMaterial:
			value = _get_environment_values(value)
		elif value is Array or value is Dictionary:
			value = value.duplicate(true)
		values[property.name] = value
	return values


func _ready() -> void:
	var world_environment := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if world_environment != null:
		_scene_environment = world_environment.environment
		_has_scene_environment_override = (
			_template_environment_captured and (
				_scene_environment != _template_environment
				or _get_environment_values(_scene_environment) != _template_environment_values
			)
		)
	_template_environment = null
	_template_environment_values.clear()
	_applying_startup_configuration = true
	_apply_configuration()
	_applying_startup_configuration = false
	_sync_environment_resources()
	if _sun == null or _moon == null or _lightning == null or _sky_material == null:
		_sky_material = null
		push_warning("DynamicSky needs the children and resources from dynamic_sky.tscn.")
		set_process(false)
		return

	# A local-to-scene material may have been bound before PackedScene copied its saved parameters.
	_apply_authored_render_modes()
	_sheet_light_base_color = _lightning.light_color
	_sync_particle_draw_distance()
	_weather.apply(_starting_profile())
	_cloud_authored_parameters.assign(cloud_settings.get_shader_parameters() if cloud_settings != null else {})
	_refresh_cloud_startup_offsets()
	if not Engine.is_editor_hint():
		_material_weather.bind(self)
	if rainbow_settings != null and not rainbow_settings.changed.is_connected(_rainbow_settings_changed):
		rainbow_settings.changed.connect(_rainbow_settings_changed)
	if _exposure != null:
		_exposure.settings = exposure_settings
	if use_system_time:
		_synchronize_system_time()
	_cloud_clock_origin = _absolute_hour()
	_clock.reset(_calendar_day_offset, time_of_day, astronomy)
	if _modifiers != null:
		_modifiers.changed.connect(_apply_sky)
	if not Engine.is_editor_hint():
		add_to_group(GROUP)
		if _strikes != null:
			_strikes.struck.connect(_on_lightning_struck)
		if _airborne != null:
			_airborne.bind_environment(_environment)
	_refresh_view_weather()
	_apply_sky()
	_apply_weather_effects(0.0)
	set_process(not Engine.is_editor_hint() or use_system_time)
	if not Engine.is_editor_hint():
		LiveWeather.attach(self)


func _exit_tree() -> void:
	if not Engine.is_editor_hint():
		LiveWeather.detach(self)
	_radial_storm_scheduler.stop()
	_planet_lighting.clear()
	_restore_authored_sky_parameters()
	_editor_sky_material.clear()
	_restore_authored_height_fog()
	_material_weather.unbind()
	if Engine.is_editor_hint():
		_preview_material_weather.clear()
	_apply_underwater_fog_mask(false)


func _process(delta: float) -> void:
	if Engine.is_editor_hint():
		if use_system_time:
			_synchronize_system_time()
		return
	if wind_settings != null:
		_wind_phase += delta * wind_settings.phase_speed()
		_wind_direction_elapsed += delta
	var absolute_hour := _absolute_hour()
	var next_absolute_hour := _next_clock_hour(absolute_hour, delta)
	if use_system_time:
		var wall_time := _clock.system_sample(astronomy)
		if not wall_time.is_empty():
			next_absolute_hour = float(wall_time[&"day_offset"]) * 24.0 + float(wall_time[&"hour"])
	var clock_step := maxf(next_absolute_hour - absolute_hour, 0.0)
	_advance_climate(delta, clock_step)
	var completed_profile := _weather.advance(delta)
	if _radial_storm_scheduler.advance(delta, radial_storm_spawning):
		_spawn_scheduled_radial_storm(next_absolute_hour)
	_refresh_view_weather()
	_advance_rainbow(delta)
	_advance_cloud_motion(delta)
	_flash_remaining = maxf(_flash_remaining - delta, 0.0)
	_advance_lightning(delta)

	if clock_step > 0.0 or use_system_time:
		_advancing_clock = true
		_calendar_day_offset = floori(next_absolute_hour / 24.0)
		time_of_day = fposmod(next_absolute_hour, 24.0)
		_advancing_clock = false
		_dispatch_clock_events(_clock.advance(
			_calendar_day_offset, time_of_day, _sun_height_at, use_system_time,
		))
	else:
		_apply_sky()
	_update_cloud_projector(get_viewport().get_camera_3d(), delta)
	_apply_weather_effects(delta)
	if completed_profile != null:
		weather_transition_finished.emit(completed_profile)


func _update_cloud_projector(camera: Camera3D, delta: float) -> void:
	if _cloud_shadows == null:
		return
	var target := _sun
	var sun_can_project := (
		is_instance_valid(_sun) and _sun.light_energy > 0.0
		and _sun.global_basis.z.y > DynamicSkyCloudShadows.MIN_SUN_ELEVATION
	)
	if (
		get_cloud_mode() == CloudMode.DYNAMIC_2D and not sun_can_project
		and is_instance_valid(_moon) and _moon.light_energy > 0.0
	):
		target = _moon
	var projected := _cloud_shadows.apply_sky(target, _sky_material, global_position, camera, delta)
	_cloud_projector_active = projected and target == _sun


func _validate_property(property: Dictionary) -> void:
	if configuration != null and (
		configuration.get_scalar_values().has(property.name)
		or property.name in CONFIGURATION_REFERENCES
	):
		property.usage &= ~PROPERTY_USAGE_EDITOR
	if property.name == &"time_of_day" and use_system_time:
		property.usage &= ~PROPERTY_USAGE_EDITOR
	if property.name == "day_length_seconds" and (use_system_time or _uses_separate_day_night_schedule()):
		property.usage &= ~PROPERTY_USAGE_EDITOR
	if property.name == &"start_weather_overrides" and not override_start_weather:
		property.usage &= ~PROPERTY_USAGE_EDITOR


func _get_configuration_warnings() -> PackedStringArray:
	return _planet_warnings


func _apply_configuration() -> void:
	if configuration == null:
		return
	var authored := configuration.get_scalar_values()
	for field in authored:
		if not _configuration_values.has(field) or _configuration_values[field] != authored[field]:
			set(field, authored[field])
	_configuration_values = authored
	for field in CONFIGURATION_REFERENCES:
		var value: Variant = configuration.get(field)
		if not _configuration_references.has(field) or _configuration_references[field] != value:
			set(field, value.duplicate() if value is Array else value)
			_configuration_references[field] = value.duplicate() if value is Array else value
	var world_environment := get_node_or_null("WorldEnvironment") as WorldEnvironment
	if (
		not _configuration_references.has(&"environment")
		or _configuration_references[&"environment"] != configuration.environment
	):
		var target_environment := configuration.environment
		if target_environment == null:
			target_environment = _scene_environment
		if (
			world_environment != null and target_environment != null
			and (not _applying_startup_configuration or not _has_scene_environment_override)
		):
			world_environment.environment = target_environment
		_configuration_references[&"environment"] = configuration.environment
	_sync_environment_resources()
	_apply_effect_authoring()
	if _sky_material != null and volumetric_quality >= 0:
		_set_sky_parameter(&"volumetric_quality", volumetric_quality)
	if is_node_ready() and not _weather.current.is_empty():
		_refresh_view_weather()
		_apply_sky()
		_apply_weather_effects(0.0)
	notify_property_list_changed()


func _sync_environment_resources() -> void:
	if Engine.is_editor_hint() and not is_inside_tree():
		return
	var world_environment := get_node_or_null("WorldEnvironment") as WorldEnvironment
	var active_environment := null if world_environment == null else world_environment.environment
	var active_sky: Sky = active_environment.sky if active_environment != null else null
	var active_material := active_sky.sky_material as ShaderMaterial if active_sky != null else null
	var preview_needs_rebind := (
		Engine.is_editor_hint() and active_material != null and active_material.shader != null
		and not _editor_sky_material.is_bound_to(active_sky, active_material, self)
	)
	if (
		active_environment == _environment and active_sky == _native_sky
		and active_material == _native_sky_material and not preview_needs_rebind
	):
		return
	if _modifiers != null:
		_modifiers.restore_base()
	_restore_authored_sky_parameters()
	_editor_sky_material.clear()
	_apply_underwater_fog_mask(false)
	if _airborne != null and not Engine.is_editor_hint():
		_airborne.bind_environment(active_environment)
	if active_environment != _environment:
		_restore_authored_height_fog()
		if _exposure != null:
			_exposure.clear_exposure_bias()
	_environment = active_environment
	_native_sky = active_sky
	_native_sky_material = active_material
	_sky_material = _editor_sky_material.bind(active_sky, active_material, self) if Engine.is_editor_hint() else active_material
	_apply_authored_render_modes()


func _apply_authored_render_modes() -> void:
	if _sky_material == null:
		return
	if cloud_mode >= 0:
		_set_sky_parameter(&"cloud_mode", cloud_mode)
	if color_mode >= 0:
		_set_sky_parameter(&"sky_color_mode", color_mode)
	if volumetric_quality >= 0:
		_set_sky_parameter(&"volumetric_quality", volumetric_quality)


func _synchronize_system_time() -> void:
	var sample := _clock.system_sample(astronomy)
	if sample.is_empty():
		return
	_advancing_clock = true
	_calendar_day_offset = sample[&"day_offset"]
	time_of_day = sample[&"hour"]
	_advancing_clock = false


func _absolute_hour() -> float:
	return float(_calendar_day_offset) * 24.0 + time_of_day


func _uses_separate_day_night_schedule() -> bool:
	return (
		astronomy == null and clock_settings != null and clock_settings.enabled
		and not is_zero_approx(fposmod(clock_settings.dusk_hour - clock_settings.dawn_hour, 24.0))
	)


func _clock_speed() -> float:
	return clock_settings.time_speed if clock_settings != null and clock_settings.enabled else 1.0


func _next_clock_hour(current_hour: float, delta: float) -> float:
	if _uses_separate_day_night_schedule():
		return _clock.advance_simulation(current_hour, delta, clock_settings)
	if day_length_seconds > 0.0:
		return current_hour + delta * _clock_speed() * 24.0 / day_length_seconds
	return current_hour


func _sun_height_at(absolute_hour: float) -> float:
	var hour := fposmod(absolute_hour, 24.0)
	var direction: Vector3
	if astronomy != null:
		var sample := astronomy.sample(hour, latitude, north_rotation, floori(absolute_hour / 24.0))
		direction = sample[&"sun_direction"]
	else:
		direction = _simple_sun_direction(hour)
	return _resolve_sun_direction(direction).y


func _dispatch_clock_events(events: Array[Dictionary]) -> void:
	for event in events:
		match event[&"type"]:
			&"hourly":
				civil_hour_changed.emit(roundi(event[&"hour"]), event[&"day_offset"])
			&"date_changed":
				civil_date_changed.emit(event[&"date"])
			&"sunrise":
				sunrise.emit(event[&"day_offset"], event[&"hour"])
			&"sunset":
				sunset.emit(event[&"day_offset"], event[&"hour"])
			&"midnight":
				midnight.emit(event[&"day_offset"])


## Changes the weather immediately or blends from the current state over real seconds.
## A new call during a blend starts from the values currently being displayed.
func set_weather(profile: DynamicSkyWeather, seconds: float = 0.0) -> void:
	if profile == null:
		return
	if seconds > 0.0 and is_node_ready() and not Engine.is_editor_hint():
		if _weather.current.is_empty():
			_weather.apply(_starting_profile())
		_weather.blend_to(profile, seconds)
	else:
		_weather.apply(profile)
		if not is_node_ready():
			start_weather = profile
		else:
			_refresh_view_weather()
			_apply_sky()
			_apply_weather_effects(0.0)
			weather_transition_finished.emit(profile)


## Returns the global weather before spatial overrides, as an independent snapshot.
func get_weather_state() -> Dictionary[StringName, Variant]:
	if _weather.current.is_empty():
		return _starting_profile().sample()
	return _weather.current.duplicate()


## Selects the renderer used for clouds and the space background.
func set_cloud_mode(mode: int) -> void:
	if mode < CloudMode.VOLUMETRIC or mode > CloudMode.SPACE:
		return
	if cloud_mode != mode:
		cloud_mode = mode
		return
	_sync_environment_resources()
	if _sky_material != null and mode >= CloudMode.VOLUMETRIC and mode <= CloudMode.SPACE:
		_set_sky_parameter(&"cloud_mode", mode)
		_apply_sky()
		_apply_weather_effects(0.0)


## Returns the cloud renderer selected on the rig's saved ShaderMaterial.
func get_cloud_mode() -> int:
	_sync_environment_resources()
	if _sky_material != null:
		var mode: Variant = _sky_material.get_shader_parameter(&"cloud_mode")
		if mode != null:
			return int(mode)
	return CloudMode.VOLUMETRIC


## Selects physical atmosphere or the independent artist-controlled sky-color path.
func set_color_mode(mode: int) -> void:
	if mode < ColorMode.SKY_ATMOSPHERE or mode > ColorMode.SIMPLIFIED_COLOR:
		return
	if color_mode != mode:
		color_mode = mode
		return
	_sync_environment_resources()
	if _sky_material != null and mode >= ColorMode.SKY_ATMOSPHERE and mode <= ColorMode.SIMPLIFIED_COLOR:
		_set_sky_parameter(&"sky_color_mode", mode)
		_apply_sky()


## Returns the sky color path selected on the rig's saved ShaderMaterial.
func get_color_mode() -> int:
	_sync_environment_resources()
	if _sky_material != null:
		var mode: Variant = _sky_material.get_shader_parameter(&"sky_color_mode")
		if mode != null:
			return int(mode)
	return ColorMode.SKY_ATMOSPHERE


## Selects half-resolution Balanced or full-resolution High volume rendering.
func set_volumetric_quality(quality: int) -> void:
	if quality >= 0 and quality <= 1:
		volumetric_quality = quality


## Returns whether the active background suspends terrestrial weather effects.
func is_space_mode() -> bool:
	return (
		get_cloud_mode() == CloudMode.SPACE
		or (_sky_material != null and _sky_material.get_shader_parameter(&"celestial_mode") == 1)
	)


## Captures the clock, renderer selections, and global weather in an independent resource.
func capture_state() -> DynamicSkySnapshot:
	var snapshot := DynamicSkySnapshot.new()
	snapshot.time_of_day = time_of_day
	snapshot.day_offset = _calendar_day_offset
	snapshot.day_length_seconds = day_length_seconds
	snapshot.use_system_time = use_system_time
	snapshot.cloud_offset = Vector2(_cloud_offset_x, _cloud_offset_z)
	snapshot.cloud_motion_seconds = _cloud_motion_seconds
	snapshot.wisp_motion = _wisp_motion
	snapshot.cloud_clock_hours = _absolute_hour() - _cloud_clock_origin
	snapshot.cloud_startup_offsets = _cloud_startup_offsets
	snapshot.wind_phase = _wind_phase
	snapshot.wind_direction_elapsed_seconds = _wind_direction_elapsed
	snapshot.rainbow_moisture = _rainbow_moisture
	snapshot.cloud_mode = get_cloud_mode()
	snapshot.color_mode = get_color_mode()
	if _sky_material != null:
		var quality: Variant = _sky_material.get_shader_parameter(&"volumetric_quality")
		if quality != null:
			snapshot.volumetric_quality = int(quality)
	_weather.capture_into(snapshot)
	if snapshot.current_weather == null:
		snapshot.current_weather = _starting_profile().duplicate() as DynamicSkyWeather
	return snapshot


## Restores a snapshot on a running rig. Invalid state leaves the current rig intact.
func restore_state(snapshot: DynamicSkySnapshot) -> bool:
	_sync_environment_resources()
	if snapshot == null or _sky_material == null or not is_node_ready():
		return false
	if (
		not is_finite(snapshot.time_of_day) or not is_finite(snapshot.wind_phase)
		or not is_finite(snapshot.day_length_seconds) or snapshot.day_length_seconds < 0.0
		or not snapshot.cloud_offset.is_finite()
		or not is_finite(snapshot.cloud_motion_seconds) or snapshot.cloud_motion_seconds < 0.0
		or not snapshot.wisp_motion.is_finite()
		or not is_finite(snapshot.cloud_clock_hours) or not snapshot.cloud_startup_offsets.is_finite()
		or not is_finite(snapshot.rainbow_moisture)
		or snapshot.rainbow_moisture < 0.0 or snapshot.rainbow_moisture > 2.0
		or snapshot.cloud_mode < CloudMode.VOLUMETRIC or snapshot.cloud_mode > CloudMode.SPACE
		or snapshot.color_mode < ColorMode.SKY_ATMOSPHERE
		or snapshot.color_mode > ColorMode.SIMPLIFIED_COLOR
		or snapshot.volumetric_quality < 0 or snapshot.volumetric_quality > 1
	):
		return false
	if not _weather.restore_from(snapshot):
		return false

	_calendar_day_offset = snapshot.day_offset
	day_length_seconds = snapshot.day_length_seconds
	use_system_time = snapshot.use_system_time
	_cloud_offset_x = snapshot.cloud_offset.x
	_cloud_offset_z = snapshot.cloud_offset.y
	_cloud_motion_seconds = snapshot.cloud_motion_seconds
	_wisp_motion = snapshot.wisp_motion
	_cloud_clock_origin = float(snapshot.day_offset) * 24.0 + fposmod(snapshot.time_of_day, 24.0) - snapshot.cloud_clock_hours
	_cloud_startup_offsets = snapshot.cloud_startup_offsets
	_wind_phase = snapshot.wind_phase
	_wind_direction_elapsed = snapshot.wind_direction_elapsed_seconds
	if _wind_direction_elapsed < 0.0:
		_wind_direction_elapsed = _wind_phase * wind_settings.gust_period_seconds if wind_settings != null else 0.0
	_rainbow_moisture = snapshot.rainbow_moisture
	_flash_remaining = 0.0
	_lightning_budget = 0.0
	cloud_mode = snapshot.cloud_mode
	color_mode = snapshot.color_mode
	set_volumetric_quality(snapshot.volumetric_quality)
	if _strikes != null and not Engine.is_editor_hint():
		_strikes.clear_flash()
	_refresh_view_weather()
	time_of_day = snapshot.time_of_day
	_apply_weather_effects(0.0)
	return true


## Returns an independent snapshot with the spatial overrides at a point.
func get_weather_at(world_position: Vector3) -> Dictionary[StringName, Variant]:
	if not is_inside_tree() or _weather.current.is_empty():
		return get_weather_state()
	_weather.collect_zones(get_world_3d(), get_tree())
	return _weather.sample_at(world_position, _uses_radial_cloud_field()).duplicate()


## Returns the air temperature in degrees Celsius at the given point.
func get_temperature_at(world_position: Vector3) -> float:
	return _get_clear_temperature() + float(get_weather_at(world_position)[&"temperature_offset"])


## Returns spring, summer, autumn, and winter weights for the current weather calendar.
func get_season_weights() -> Vector4:
	return _season_weights_at(time_of_day) if climate != null else Vector4(0.0, 1.0, 0.0, 0.0)


## Returns world-space wind at a point, including coherent local gusts, in meters per second.
func get_wind_at(world_position: Vector3) -> Vector3:
	if is_space_mode():
		return Vector3.ZERO
	var conditions := _weather.sample_at(world_position)
	if conditions.is_empty():
		conditions = _starting_profile().sample()
	var base_wind: Vector2 = conditions[&"wind"]
	var gustiness: float = conditions[&"gustiness"]
	if wind_settings != null:
		return wind_settings.sample_wind(base_wind, gustiness, world_position, _wind_phase, self, _wind_direction_elapsed)
	return Vector3(base_wind.x, 0.0, base_wind.y)


## Returns the separately scaled directional wind output used by foliage receivers.
func get_directional_wind_at(world_position: Vector3) -> Vector3:
	if wind_settings == null:
		return get_wind_at(world_position)
	if not wind_settings.directional_source_enabled:
		return Vector3.ZERO
	return get_wind_at(world_position) * wind_settings.directional_source_speed_scale


func _get_observer_wind() -> Vector2:
	var camera := _get_weather_camera()
	var point := global_position if camera == null else camera.global_position
	var velocity := get_wind_at(point)
	return Vector2(velocity.x, velocity.z)


func _get_view_wind_sample() -> Vector4:
	if is_space_mode():
		return Vector4(0.0, 0.0, 0.0, 1.0)
	var wind: Vector2 = _view_weather[&"wind"]
	if wind_settings == null:
		return Vector4(wind.x, 0.0, wind.y, 1.0)
	var camera := _get_weather_camera()
	var point := global_position if camera == null else camera.global_position
	return wind_settings.sample_wind_and_gust(wind, _view_weather[&"gustiness"], point, _wind_phase, self, _wind_direction_elapsed)


## Returns the world-space unit direction toward the sun.
func get_sun_direction() -> Vector3:
	return _resolve_sun_direction(_base_sun_direction())


func _base_sun_direction() -> Vector3:
	if astronomy != null:
		_refresh_astronomy_state()
		return _astronomy_state[&"sun_direction"]
	return _simple_sun_direction(time_of_day)


func _simple_sun_direction(hour: float) -> Vector3:
	var hour_angle := (_clock.simple_sun_hour(hour, clock_settings) - 12.0) * TAU / 24.0
	var inclination := deg_to_rad(latitude)
	var noon_component := cos(hour_angle)
	return Vector3(
		-sin(hour_angle),
		noon_component * cos(inclination),
		noon_component * sin(inclination)
	).rotated(Vector3.UP, deg_to_rad(north_rotation))


func _resolve_sun_direction(direction: Vector3) -> Vector3:
	return direction if celestial_settings == null else celestial_settings.resolve_sun_direction(direction)


## Returns the world-space unit direction toward the moon.
func get_moon_direction() -> Vector3:
	var base_moon := -_base_sun_direction()
	if astronomy != null:
		base_moon = _astronomy_state[&"moon_direction"]
	if celestial_settings != null:
		return celestial_settings.resolve_moon_direction(base_moon, get_sun_direction(), latitude, north_rotation, astronomy == null)
	return base_moon


func _get_moon_phase() -> float:
	var phase: float = _astronomy_state.get(&"moon_phase", 0.5)
	return phase if celestial_settings == null else celestial_settings.resolve_moon_phase(phase)


## Returns the number of elapsed civil days since the starting date.
func get_calendar_day_offset() -> int:
	return _calendar_day_offset


## Changes the simulated date relative to the Astronomy resource's starting date.
func set_calendar_day_offset(day_offset: int) -> void:
	_calendar_day_offset = day_offset
	_celestial_changed()


## Requests lightning in the distant cloud deck ahead of the active camera.
func trigger_lightning() -> void:
	if is_space_mode():
		return
	if _preview_lightning != null and is_instance_valid(_editor_weather_camera):
		_preview_lightning.preview_near_observer(_editor_weather_camera)
	elif _strikes != null and not Engine.is_editor_hint():
		_strikes.strike_near_observer()


func _advance_lightning(delta: float, editor_camera: Camera3D = null) -> void:
	var effect := _preview_lightning if Engine.is_editor_hint() else _strikes
	var bolt_rate: float = _view_weather[&"lightning_rate"]
	var sheet_rate: float = _view_weather[&"sheet_lightning_rate"]
	var rate := bolt_rate + sheet_rate
	if rate < 0.05 or effect == null or is_space_mode():
		_lightning_budget = 0.0
		return
	if _lightning_budget == 0.0:
		_lightning_budget = _lightning_rng.randf_range(0.32, 0.55)
	_lightning_budget -= rate * delta / 60.0
	if _lightning_budget <= 0.0 and _flash_remaining == 0.0 and not effect.is_processing():
		var sheet_only := sheet_rate > 0.0 and _lightning_rng.randf() * rate >= bolt_rate
		if editor_camera != null:
			effect.preview_near_observer(editor_camera, sheet_only)
		else:
			effect.strike_near_observer(sheet_only)
		_lightning_budget = _lightning_rng.randf_range(0.56, 1.44)


## Starts a ground strike at a known point, such as an authored lightning rod.
func trigger_lightning_at(world_position: Vector3) -> void:
	if _strikes != null and not Engine.is_editor_hint() and not is_space_mode():
		_strikes.strike_at(world_position)


func _on_lightning_struck(world_position: Vector3, intensity: float) -> void:
	if is_space_mode():
		return
	var effect := _preview_lightning if Engine.is_editor_hint() else _strikes
	if effect == null:
		return
	_flash_remaining = 0.0 if effect.is_processing() else maxf(lightning_duration, 0.05)
	_flash_intensity = intensity
	_flash_world_position = effect.get_flash_position()
	if Engine.is_editor_hint():
		_apply_sky()
		return
	if _exposure != null and _strikes.is_processing():
		_exposure.hold_night_storm_exposure()
	if _audio != null and _thunder_exposure > 0.0:
		_audio.play_thunder(world_position, intensity * _thunder_exposure)
	lightning_struck.emit(world_position, intensity)


func _starting_profile() -> DynamicSkyWeather:
	var base := start_weather if start_weather != null else FACTORY_WEATHER
	if not override_start_weather or start_weather_overrides == null:
		return base
	if _resolved_start_weather == null:
		_resolved_start_weather = start_weather_overrides.resolve(base)
	return _resolved_start_weather


func _start_weather_changed() -> void:
	_resolved_start_weather = null
	if is_node_ready() and Engine.is_editor_hint():
		var profile := _starting_profile()
		_weather.apply(profile)
		_preview_material_refresh = 0.0
		_refresh_view_weather()
		_apply_sky()
		editor_weather_authored.emit(profile)


## Updates the transient visual effects from the 3D editor's observer and the authored weather.
func update_editor_weather_preview(camera: Camera3D, delta: float, scene_root: Node = null) -> void:
	if not Engine.is_editor_hint() or not is_node_ready() or _sky_material == null:
		return
	var observer_changed := _editor_weather_camera != camera or _editor_weather_position != camera.global_position
	_editor_weather_camera = camera
	_editor_weather_position = camera.global_position
	var cloud_motion := cloud_settings != null and cloud_settings.preview_cloud_movement
	if cloud_motion:
		_advance_cloud_motion(delta)
	var was_flashing := _flash_remaining > 0.0 or (_preview_lightning != null and _preview_lightning.is_processing())
	_update_editor_lightning(camera, delta)
	var flashing := _flash_remaining > 0.0 or (_preview_lightning != null and _preview_lightning.is_processing())
	if observer_changed or cloud_motion or was_flashing or flashing or Time.get_ticks_msec() >= _editor_shader_refresh_at:
		_apply_sky()
	_update_cloud_projector(camera, delta)
	var active := not is_space_mode()
	var rain: float = _view_weather[&"rain"] if active else 0.0
	var snow: float = _view_weather[&"snow"] if active else 0.0
	var dust: float = _view_weather[&"dust"] if active else 0.0
	if wind_settings != null:
		_wind_phase += delta * wind_settings.phase_speed()
		_wind_direction_elapsed += delta
	var wind_sample := _get_view_wind_sample()
	var wind := Vector2(wind_sample.x, wind_sample.z)
	var elevation := get_sun_direction().y
	_update_camera_weather_exposure(camera, rain, dust, elevation, delta)
	if _preview_precipitation == null and _precipitation != null and maxf(rain, snow) > 0.0:
		_preview_precipitation = PRECIPITATION_SCENE.instantiate()
		_preview_precipitation.editor_preview = true
		_preview_precipitation.surface_collision_enabled = false
		_preview_precipitation.camera_override = camera
		_sync_preview_effect_settings()
		add_child(_preview_precipitation, false, Node.INTERNAL_MODE_BACK)
	if _preview_precipitation != null:
		_preview_precipitation.camera_override = camera
		_preview_precipitation.set_observer_active(_weather_particles_enabled())
		_preview_precipitation.apply_weather(rain, snow, wind, dust, elevation)
	if _preview_airborne == null and _airborne != null and (maxf(rain, maxf(snow, dust)) > 0.0 or wind.length() > 5.0):
		_preview_airborne = AIRBORNE_SCENE.instantiate() as DynamicSkyAirborneWeather
		_preview_airborne.editor_preview = true
		_sync_preview_effect_settings()
		add_child(_preview_airborne, false, Node.INTERNAL_MODE_BACK)
	if _preview_airborne != null:
		_preview_airborne.bind_environment(_environment)
		_apply_airborne_weather(_preview_airborne, rain, snow, dust, wind, delta, elevation, camera, false)
	_update_editor_wind_debris(camera, wind, delta)
	if scene_root != null:
		_apply_editor_surface_weather(scene_root, delta)


func _update_editor_wind_debris(camera: Camera3D, wind: Vector2, delta: float) -> void:
	if _wind_debris == null or not _wind_debris.enabled or not _weather_particles_enabled():
		_clear_editor_wind_debris()
		return
	if _preview_wind_debris == null:
		if wind.length() <= _wind_debris.start_wind_speed or _airborne_exposure <= 0.0:
			return
		_preview_wind_debris = WIND_DEBRIS_SCENE.instantiate() as DynamicSkyWindDebris
		_preview_wind_debris.editor_preview = true
		_sync_preview_effect_settings()
		add_child(_preview_wind_debris, false, Node.INTERNAL_MODE_BACK)
	_preview_wind_debris.camera_override = camera
	_preview_wind_debris.apply_weather(wind, _view_weather[&"gustiness"], delta, _airborne_exposure)


func _clear_editor_wind_debris() -> void:
	if is_instance_valid(_preview_wind_debris):
		_preview_wind_debris.free()
	_preview_wind_debris = null


func _update_editor_lightning(camera: Camera3D, delta: float) -> void:
	if _strikes == null or not _strikes.preview_flashes or is_space_mode():
		_clear_editor_lightning()
		return
	if _preview_lightning == null:
		_preview_lightning = LIGHTNING_SCENE.instantiate() as DynamicSkyLightning
		_preview_lightning.copy_preview_settings_from(_strikes)
		_preview_lightning.struck.connect(_on_lightning_struck)
		add_child(_preview_lightning, false, Node.INTERNAL_MODE_BACK)
		_preview_sheet_light = _lightning.duplicate(0) as DirectionalLight3D
		_preview_sheet_light.light_energy = 0.0
		add_child(_preview_sheet_light, false, Node.INTERNAL_MODE_BACK)
	_flash_remaining = maxf(_flash_remaining - delta, 0.0)
	_advance_lightning(delta, camera)


func _clear_editor_lightning() -> void:
	if _preview_lightning == null:
		return
	_preview_lightning.free()
	_preview_lightning = null
	_preview_sheet_light.free()
	_preview_sheet_light = null
	_flash_remaining = 0.0
	_lightning_budget = 0.0


## Clears the editor observer and frees its visual effects when the viewport closes or preview is disabled.
func end_editor_weather_preview() -> void:
	if not Engine.is_editor_hint():
		return
	var was_active := is_instance_valid(_editor_weather_camera)
	_editor_weather_camera = null
	if _exposure != null:
		_exposure.clear_observer()
	if _cloud_shadows != null:
		_cloud_shadows.clear_editor_projection()
		_cloud_projector_active = false
	if is_instance_valid(_preview_precipitation):
		_preview_precipitation.free()
	_preview_precipitation = null
	if is_instance_valid(_preview_airborne):
		_preview_airborne.free()
	_preview_airborne = null
	_clear_editor_wind_debris()
	_clear_editor_lightning()
	for surface in _preview_surfaces:
		if is_instance_valid(surface):
			surface.clear_weather_preview()
	_preview_surfaces.clear()
	_preview_material_weather.clear()
	_preview_material_refresh = 0.0
	if was_active and is_inside_tree() and is_node_ready():
		_apply_sky()


func _sync_preview_effect_settings() -> void:
	if _preview_precipitation != null:
		for path in [^"Rain", ^"Snowfall"]:
			var authored_settings: Resource = _precipitation.get_node(path).get(&"settings")
			var preview: Node = _preview_precipitation.get_node(path)
			if preview.get(&"settings") != authored_settings:
				preview.set(&"settings", authored_settings)
	if _preview_airborne != null:
		for property in _airborne.get_script().get_script_property_list():
			if (property.usage & PROPERTY_USAGE_SCRIPT_VARIABLE) and (property.usage & PROPERTY_USAGE_EDITOR):
				_preview_airborne.set(property.name, _airborne.get(property.name))
		_preview_airborne.dust_particle_density_scale = _airborne.dust_particle_density_scale
	if _preview_wind_debris != null and _wind_debris != null:
		_preview_wind_debris.copy_visual_settings_from(_wind_debris)
	if _preview_lightning != null and _strikes != null:
		_preview_lightning.copy_preview_settings_from(_strikes)
	for root in [_preview_precipitation, _preview_airborne, _preview_wind_debris]:
		_apply_particle_draw_distance(root)


func _weather_particles_enabled() -> bool:
	return particle_settings == null or particle_settings.enabled


func _sync_particle_draw_distance() -> void:
	if Engine.is_editor_hint():
		return
	for root in [_precipitation, _airborne, _wind_debris]:
		_apply_particle_draw_distance(root)


func _apply_particle_draw_distance(effect: Node) -> void:
	if effect == null:
		return
	var distance_range := particle_settings.get_distance_range() if particle_settings != null else Vector2.ZERO
	for node in effect.find_children("*", "GPUParticles3D", true, false):
		var particles := node as GPUParticles3D
		particles.set_instance_shader_parameter(&"weather_particle_distance_range", distance_range)


func _apply_editor_surface_weather(scene_root: Node, delta: float) -> void:
	_preview_material_weather.apply_time(time_of_day)
	_preview_material_refresh -= delta
	if _preview_material_refresh > 0.0:
		return
	_preview_material_refresh = 0.5
	var world := get_world_3d()
	var current_surfaces: Array[DynamicSkySurface] = []
	var profile: DynamicSkyWeather = null if is_space_mode() else _starting_profile()
	var temperature := _get_clear_temperature()
	_preview_material_weather.apply(scene_root, world, profile, temperature, material_weather_settings, time_of_day, get_sun_direction().y)
	if profile != null:
		for surface: DynamicSkySurface in get_tree().get_nodes_in_group(DynamicSkySurface.GROUP):
			if scene_root.is_ancestor_of(surface) and surface.get_surface_world() == world:
				surface.preview_weather(profile, temperature)
				current_surfaces.append(surface)
	for surface in _preview_surfaces:
		if is_instance_valid(surface) and surface not in current_surfaces:
			surface.clear_weather_preview()
	_preview_surfaces = current_surfaces


func _get_weather_camera() -> Camera3D:
	return _editor_weather_camera if Engine.is_editor_hint() else get_viewport().get_camera_3d()


func _celestial_changed() -> void:
	_astronomy_state.clear()
	_preview_material_refresh = 0.0
	if not _advancing_clock and _clock != null:
		_clock.reset(_calendar_day_offset, time_of_day, astronomy)
	if is_node_ready():
		_redraw_authored_sky()


func _redraw_authored_sky() -> void:
	if is_node_ready() and not _applying_startup_configuration:
		_apply_sky()


func _clock_settings_changed() -> void:
	if is_node_ready():
		notify_property_list_changed()
	_celestial_changed()


func _cloud_authoring_changed() -> void:
	_cloud_authored_parameters.assign(cloud_settings.get_shader_parameters() if cloud_settings != null else {})
	_refresh_cloud_startup_offsets()
	_redraw_authored_sky()


func _refresh_cloud_startup_offsets() -> void:
	_cloud_startup_offsets = Vector3.ZERO
	if cloud_settings != null:
		_cloud_startup_offsets = cloud_settings.startup_offsets(not Engine.is_editor_hint(), _cloud_run_seed)


func _advance_cloud_motion(delta: float) -> void:
	var motion_delta := delta * _clock_speed()
	var wind := _get_observer_wind()
	if cloud_settings != null:
		wind = cloud_settings.get_motion_wind(wind)
	# Advect the pattern downwind by sampling upstream.
	var cloud_travel := wind * (cloud_drift_scale * motion_delta)
	_cloud_offset_x -= cloud_travel.x
	_cloud_offset_z -= cloud_travel.y
	_cloud_motion_seconds += motion_delta
	if cloud_travel != Vector2.ZERO:
		var upstream_uv := -Vector2(wind.y, wind.x).normalized()
		var phase := fposmod(_wisp_motion.z + cloud_travel.length() / WISP_MORPH_DISTANCE_KM, 1.0)
		_wisp_motion = Vector3(upstream_uv.x, upstream_uv.y, phase)


func _refresh_astronomy_state() -> void:
	if _astronomy_state.is_empty():
		_astronomy_state = astronomy.sample(time_of_day, latitude, north_rotation, _calendar_day_offset)


func _spawn_scheduled_radial_storm(absolute_hour: float) -> void:
	var camera := get_viewport().get_camera_3d()
	var control_point := global_position if camera == null else camera.global_position
	var wind: Vector2 = _weather.current[&"wind"]
	if wind.is_zero_approx():
		wind = Vector2.DOWN
	if wind_settings != null:
		var steady_wind := wind_settings.sample_wind(wind, 0.0, control_point, _wind_phase, self, _wind_direction_elapsed)
		wind = Vector2(steady_wind.x, steady_wind.z)

	var date: Dictionary = {}
	var day := floori(absolute_hour / 24.0)
	if astronomy != null:
		date = astronomy.get_civil_date(day)
	elif use_system_time:
		date = _clock.system_sample().get(&"date", {})
	var season := RadialStormScheduler.get_season(
		radial_storm_spawning, date, fposmod(absolute_hour, 24.0), latitude,
	)
	_radial_storm_scheduler.spawn(self, control_point, wind, season)


func _advance_climate(delta: float, clock_step: float) -> void:
	if climate == null or not climate.automatic_weather_enabled:
		return

	match climate.schedule:
		DynamicSkyClimate.Schedule.REAL_SECONDS:
			if _climate_time_remaining <= 0.0:
				_climate_time_remaining = climate.sample_interval(_climate_rng)
			_climate_time_remaining -= delta
			if _climate_time_remaining > 0.0:
				return
		DynamicSkyClimate.Schedule.SIMULATED_HOUR:
			if floori(time_of_day) == floori(time_of_day + clock_step):
				return
		DynamicSkyClimate.Schedule.SIMULATED_DAY:
			if time_of_day + clock_step < 24.0:
				return

	var profile := climate.sample_weather_blended(_season_weights_at(time_of_day + clock_step), _climate_rng)
	if profile != null:
		set_weather(profile, climate.blend_seconds)


func _season_weights_at(hour: float) -> Vector4:
	var date: Dictionary = {}
	if astronomy != null:
		var day := _calendar_day_offset + floori(hour / 24.0)
		date = astronomy.get_civil_date(day)
	return climate.get_season_weights(date, fposmod(hour, 24.0), latitude)


func _refresh_view_weather() -> void:
	_sync_environment_resources()
	var camera := _get_weather_camera()
	_weather.refresh_view(get_world_3d(), get_tree(), camera, _uses_radial_cloud_field())
	_view_weather = _weather.view
	var was_underwater := _observer_underwater
	_observer_underwater = false
	_airborne_exposure = 0.0 if is_space_mode() else 1.0
	_thunder_exposure = 1.0
	var camera_id := 0 if camera == null else camera.get_instance_id()
	if camera_id != _exposure_camera_id:
		_wet_on_emerge_pending = false
	if _exposure != null and camera != null:
		var base := _get_cloud_layer_value(&"cloud_base_km", 0.60)
		var thickness := _get_cloud_layer_value(&"cloud_thickness_km", 0.70)
		var mode := get_cloud_mode()
		var space := is_space_mode()
		var observer := camera.global_position
		_view_weather = _exposure.filter_view(_weather.view, observer, global_position, base, thickness, mode, space)
		_observer_underwater = not space and _exposure.is_underwater_at(observer)
		_airborne_exposure = _exposure.get_airborne_exposure(observer, global_position, base, thickness, mode, space)
		var suppression := _exposure.get_above_cloud_suppression(observer, global_position, base, thickness, mode, space)
		if exposure_settings != null:
			_thunder_exposure = lerpf(1.0, clampf(exposure_settings.thunder_multiplier, 0.0, 1.0), suppression)
		if _observer_underwater:
			_thunder_exposure = 0.0
			_wet_on_emerge_pending = false
		elif not Engine.is_editor_hint() and camera_id == _exposure_camera_id:
			_wet_on_emerge_pending = _wet_on_emerge_pending or _exposure.should_wet_on_emerge(was_underwater, false)
	_exposure_camera_id = camera_id


func _uses_radial_cloud_field() -> bool:
	return get_cloud_mode() == CloudMode.VOLUMETRIC and not is_space_mode()


func _apply_radial_cloud_field() -> void:
	var storms := _weather.get_radial_storms()
	if not _uses_radial_cloud_field() or storms.is_empty():
		if _sky_material.get_shader_parameter(&"radial_cloud_cell_count") != null:
			_set_sky_parameter(&"radial_cloud_cell_count", 0)
		return

	var cells := PackedVector4Array()
	var values := PackedVector4Array()
	# Reserve the shared renderer slots for the highest-priority valid storms.
	for index in range(storms.size() - 1, -1, -1):
		var storm := storms[index]
		var center := (storm.global_position - global_position) * 0.001
		var coverage := storm.weather.cloud_coverage
		if not center.is_finite() or not is_finite(coverage):
			continue
		cells.append(Vector4(
			center.x, center.z, storm.outer_radius * 0.001, storm.get_full_weather_radius() * 0.001,
		))
		values.append(Vector4(clampf(coverage, 0.0, 1.0), storm.get_effective_alpha(), 0.0, 0.0))
		if cells.size() == MAX_RADIAL_CLOUD_CELLS:
			break

	# Apply in the same low-to-high order as the physical weather sampler.
	cells.reverse()
	values.reverse()
	var count := cells.size()
	cells.resize(MAX_RADIAL_CLOUD_CELLS)
	values.resize(MAX_RADIAL_CLOUD_CELLS)
	_set_sky_parameter(&"radial_cloud_cells", cells)
	_set_sky_parameter(&"radial_cloud_cell_values", values)
	_set_sky_parameter(&"radial_cloud_cell_count", count)


func _get_cloud_layer_value(parameter: StringName, fallback: float) -> float:
	if _sky_material == null:
		return fallback
	var value: Variant = _sky_material.get_shader_parameter(parameter)
	if value == null and _sky_material.shader != null:
		value = RenderingServer.shader_get_parameter_default(_sky_material.shader.get_rid(), parameter)
	return float(value) if value is float or value is int else fallback


func _apply_sky() -> void:
	if Engine.is_editor_hint() and not is_inside_tree():
		return
	_sync_environment_resources()
	if _sky_material == null or _weather.current.is_empty():
		_planet_lighting.clear()
		return
	_refresh_view_weather()
	if _modifiers != null:
		_modifiers.restore_base()
	_refresh_editor_material_parameters()

	var sun_direction := get_sun_direction()
	var moon_direction := get_moon_direction()
	var moon_phase := _get_moon_phase()
	var lunar_illumination := 0.5 * (1.0 - cos(TAU * moon_phase))
	if celestial_settings != null:
		lunar_illumination = celestial_settings.get_moon_light_fraction(lunar_illumination)
	var elevation := sun_direction.y
	var space_mode := is_space_mode()
	var cloud_coverage: float = _view_weather[&"cloud_coverage"]
	_update_planet_parameters(sun_direction, moon_direction)
	var dust: float = 0.0 if space_mode else _view_weather[&"dust"]
	var daylight_dust := _daylight_dust_weight(dust, elevation)
	var moonlit_dust := _moonlit_dust_weight(dust, elevation)
	var active_cloud_mode := get_cloud_mode()
	var dynamic_cloud_lighting := not space_mode and active_cloud_mode == CloudMode.DYNAMIC_2D
	var blocks_light := not space_mode and active_cloud_mode != CloudMode.CLEAR
	var overcast := clampf((cloud_coverage - 0.4) / 0.3, 0.0, 1.0)
	var cloud_attenuation := lerpf(1.0, 0.22, cloud_coverage * cloud_coverage) if blocks_light else 1.0
	if dynamic_cloud_lighting:
		# Dynamic 2D uses a uniform overcast dimmer in addition to its projected shadows.
		var overcast_transmission := lerpf(0.125, 0.175, clampf(elevation / 0.78, 0.0, 1.0))
		cloud_attenuation = lerpf(1.0, overcast_transmission, overcast * overcast)
	var dust_attenuation := pow(1.0 - dust * 0.93, 1.6)
	var planet_weather_lighting := _planet_lighting.apply(self, space_mode, cloud_attenuation, dust_attenuation)
	_apply_authored_sky_parameters(sun_direction, cloud_coverage, planet_weather_lighting)
	var projector_weight := smoothstep(0.035, 0.13, elevation) if _cloud_projector_active else 0.0
	var geometry_transmission := 1.0 - smoothstep(0.675, 0.688, cloud_coverage) if dynamic_cloud_lighting else 1.0
	var sun_cloud_transmission := cloud_attenuation * geometry_transmission if dynamic_cloud_lighting else lerpf(cloud_attenuation, 1.0, projector_weight)
	var wind_fog := _get_effective_wind_fog_settings()
	var source_dust := wind_fog != null and wind_fog.mode == DynamicSkyWindFogSettings.Mode.SOURCE_SNOW_AND_DUST
	# Dust shadows remove a fraction of the incoming beam. Scattering in the fog is resolved separately.
	var direct_dust_transmission := 1.0 - dust if source_dust else dust_attenuation
	var sun_attenuation := direct_dust_transmission * sun_cloud_transmission
	var broken_bank_weight := 0.0
	if (
		dynamic_cloud_lighting and get_color_mode() == ColorMode.SKY_ATMOSPHERE and elevation > 0.0
		and bool(_sky_material.get_shader_parameter(&"dynamic_2d_packed_density"))
	):
		var broken_banks := smoothstep(0.32, 0.50, cloud_coverage) * (1.0 - smoothstep(0.50, 0.69, cloud_coverage))
		var dust_visibility := 1.0 - smoothstep(0.035, 0.27, dust)
		broken_bank_weight = broken_banks * dust_visibility
		# The cloud projector filters the beam after atmospheric extinction along its slant path.
		var air_mass := 1.0 / maxf(elevation, 0.04)
		var beam_transmission := minf(1.0, 1.082 * exp(-0.14 * air_mass))
		sun_attenuation *= lerpf(1.0, beam_transmission, broken_bank_weight)
	var flash := 0.0
	var full_strike := false
	var strike_effect := _preview_lightning if Engine.is_editor_hint() else _strikes
	var flash_scale := 1.0
	var flash_tint := Color.WHITE
	if strike_effect != null:
		flash_scale = strike_effect.get_intensity_scale(elevation, _environment.ambient_light_energy if _environment != null else 0.0)
		flash_tint = strike_effect.effect_tint.srgb_to_linear()
		if space_mode:
			strike_effect.clear_flash()
			_flash_remaining = 0.0
		else:
			full_strike = strike_effect.is_processing()
			if full_strike:
				var cloud_base_m := global_position.y + 1000.0 * _get_cloud_layer_value(&"cloud_base_km", 0.60)
				var cloud_top_m := cloud_base_m + 1000.0 * _get_cloud_layer_value(&"cloud_thickness_km", 0.70)
				strike_effect.set_glow_environment(elevation, cloud_base_m, cloud_top_m, _view_weather[&"wind"], flash_scale)
	if lightning_energy > 0.0 and not space_mode:
		if full_strike:
			flash = strike_effect.get_full_flash_intensity()
		else:
			var fade := clampf(_flash_remaining / maxf(lightning_duration, 0.05), 0.0, 1.0)
			flash = _flash_intensity * pow(fade, 2.4) * flash_scale

	_point_light(_sun, sun_direction)
	_point_light(_moon, moon_direction)
	var lighting_brightness := look_settings.get_lighting_brightness(elevation, cloud_coverage) if look_settings != null else 1.0
	var solar_enabled := celestial_settings == null or celestial_settings.sun_light_enabled
	var lunar_enabled := celestial_settings == null or celestial_settings.moon_light_enabled
	var dust_fog_lighting: DynamicSkyDustFogLighting
	var dust_fog_weight := 0.0
	var dust_fog_color_linear := Color.BLACK
	if (
		source_dust and dust > 0.30 and get_color_mode() == ColorMode.SKY_ATMOSPHERE
		and float(_view_weather[&"fog_density"]) > 0.0
	):
		dust_fog_lighting = wind_fog.dust_fog_lighting
	if dust_fog_lighting != null:
		dust_fog_weight = smoothstep(0.30, 0.70, dust)
		dust_fog_color_linear = dust_fog_lighting.sample_radiance(
			elevation, moon_direction.y, sun_energy if solar_enabled else 0.0,
			moon_energy * lunar_illumination if lunar_enabled else 0.0, dust_fog_color,
		)
	_sun.light_energy = (
		sun_energy * lighting_brightness * smoothstep(-0.01, 0.24, elevation)
		* sun_attenuation
	) if solar_enabled else 0.0
	var solar_color := sunset_light_color.lerp(daylight_color, smoothstep(0.0, 0.36, elevation))
	_sun.light_color = look_settings.get_lighting_color(solar_color) if look_settings != null else solar_color
	_moon.light_color = look_settings.get_lighting_color(moon_light_color) if look_settings != null else moon_light_color
	var night := 1.0 - smoothstep(-0.18, 0.12, elevation)
	var moon_transmission := cloud_attenuation
	if dynamic_cloud_lighting:
		# The directional beam and the fog's lunar radiance have separate transmission paths.
		var overcast_minimum := lerpf(0.125, 0.175, clampf((absf(elevation) - 0.10) / 0.60, 0.0, 1.0))
		var heavy_fog := clampf(2.0 * (float(_view_weather[&"fog_amount"]) - 0.5), 0.0, 1.0)
		moon_transmission = geometry_transmission * lerpf(1.0, overcast_minimum, overcast * overcast) * lerpf(1.0, 0.5 * overcast_minimum, heavy_fog)
	if source_dust or not dynamic_cloud_lighting:
		moon_transmission *= direct_dust_transmission
	_moon.light_energy = (
		moon_energy * lighting_brightness * smoothstep(0.0, 0.33, moon_direction.y)
		* lunar_illumination * night * moon_transmission
	) if lunar_enabled else 0.0
	var night_storm_weight := _night_storm_weight(float(_weather.view[&"rain"]), elevation) if not space_mode else 0.0
	var night_storm := exposure_settings.night_storm if exposure_settings != null else null
	var night_storm_irradiance := 1.0
	if night_storm_weight > 0.0 and night_storm != null:
		_moon.light_energy *= lerpf(1.0, night_storm.moon_irradiance, night_storm_weight)
		night_storm_irradiance = lerpf(1.0, night_storm.sky_irradiance, night_storm_weight)
	_set_sky_parameter(&"night_storm_irradiance", night_storm_irradiance)
	var sheet_light := _preview_sheet_light if Engine.is_editor_hint() else _lightning
	if sheet_light != null and strike_effect != null:
		var sheet_color := _lightning.light_color if Engine.is_editor_hint() else _sheet_light_base_color
		sheet_light.light_color = sheet_color * strike_effect.light_source_tint
		sheet_light.shadow_enabled = strike_effect.sheet_cast_shadows
		sheet_light.light_energy = lightning_energy * flash if not full_strike and strike_effect.light_source_enabled else 0.0

	var horizon_fog_strength := _apply_distance_fog(
		space_mode, cloud_coverage, dust, elevation, daylight_dust, moonlit_dust,
		dust_fog_color_linear, dust_fog_weight, broken_bank_weight,
	)
	_set_sky_parameter(&"sun_direction", sun_direction)
	_set_sky_parameter(&"moon_direction", moon_direction)
	_set_sky_parameter(&"moon_phase", moon_phase)
	_set_sky_parameter(&"star_rotation", _astronomy_state.get(&"star_rotation", Basis.IDENTITY))
	_set_sky_parameter(&"cloud_coverage", cloud_coverage)
	_set_sky_parameter(&"atmospheric_fog_amount", float(_view_weather[&"fog_amount"]))
	var daylight_transport := 0.0
	if not space_mode and get_cloud_mode() == CloudMode.VOLUMETRIC and get_color_mode() == ColorMode.SKY_ATMOSPHERE:
		daylight_transport = float(_view_weather[&"daylight_cloud_transport"]) * smoothstep(0.03, 0.35, elevation)
	_set_sky_parameter(&"daylight_cloud_transport", daylight_transport)
	if daylight_transport > 0.0:
		_set_sky_parameter(&"daylight_cloud_distant_sky", CloudDaylightTransport.sample(elevation))
	_apply_radial_cloud_field()
	var wrap_cloud_offset := active_cloud_mode != CloudMode.DYNAMIC_2D
	var cloud_offset := Vector2(_cloud_offset_x, _cloud_offset_z)
	if wrap_cloud_offset:
		cloud_offset = Vector2(
			fposmod(_cloud_offset_x, CLOUD_OFFSET_PERIOD),
			fposmod(_cloud_offset_z, CLOUD_OFFSET_PERIOD)
		)
	if cloud_settings != null:
		cloud_offset = cloud_settings.cloud_offset_at(
			_cloud_startup_offsets, cloud_offset, _absolute_hour() - _cloud_clock_origin, wrap_cloud_offset
		)
	_set_sky_parameter(&"cloud_offset", cloud_offset)
	if get_cloud_mode() == CloudMode.DYNAMIC_2D:
		_set_sky_parameter(&"dynamic_2d_wisp_motion", _wisp_motion)
	_set_sky_parameter(&"dust_density", dust)
	_set_sky_parameter(&"daylight_dust_scattering_scale", lerpf(1.0, 1.68, daylight_dust))
	_set_sky_parameter(&"lightning_flash", minf(flash, 1.0))
	_set_sky_parameter(&"lightning_effect_tint", Vector3(flash_tint.r, flash_tint.g, flash_tint.b))
	var camera := _get_weather_camera()
	var flash_from_camera := Vector3.ZERO
	var cloud_observer_position := Vector3.ZERO
	if camera != null:
		cloud_observer_position = (camera.global_position - global_position) * 0.001
		if flash > 0.0:
			flash_from_camera = (_flash_world_position - camera.global_position) * 0.001
	_set_sky_parameter(&"cloud_observer_position_km", cloud_observer_position)
	_set_sky_parameter(&"lightning_direction", flash_from_camera.normalized())
	_set_sky_parameter(&"lightning_position_km", flash_from_camera)
	if _modifiers != null:
		_modifiers.apply_outputs(time_of_day, _sky_material, _environment, _sun, _moon, _weather.view_modifier_weights)
	_apply_horizon_fog(horizon_fog_strength)
	var moonlit_sky := maxf(moonlit_dust, 0.0)
	if moonlit_sky > 0.0:
		var radiance := _environment.fog_light_color.srgb_to_linear() * _environment.fog_light_energy
		_set_sky_parameter(&"moonlit_dust_fog_radiance", Vector3(radiance.r, radiance.g, radiance.b))
	_set_sky_parameter(&"moonlit_dust_fog_weight", moonlit_sky)
	_apply_rainbow(camera)
	if Engine.is_editor_hint() and _exposure != null and camera == null:
		_exposure.update_exposure_bias(_environment, dust, elevation, cloud_coverage, float(_view_weather[&"fog_amount"]))


## Refreshes the 3D viewport when the editor changes the underlying Sky Material.
func refresh_editor_sky_authoring() -> void:
	if Engine.is_editor_hint() and is_node_ready():
		_editor_shader_refresh_at = 0
		_apply_sky()


func _refresh_editor_material_parameters() -> void:
	if not Engine.is_editor_hint() or Time.get_ticks_msec() < _editor_shader_refresh_at:
		return
	_editor_shader_refresh_at = Time.get_ticks_msec() + 250
	var changes := _editor_sky_material.refresh()
	for parameter in changes:
		if (parameter == &"cloud_mode" and cloud_mode >= 0) or (parameter == &"sky_color_mode" and color_mode >= 0):
			continue
		if parameter == &"volumetric_quality" and volumetric_quality >= 0:
			continue
		if _sky_parameter_bases.has(parameter):
			_sky_parameter_bases[parameter] = changes[parameter]
		else:
			_set_sky_parameter(parameter, changes[parameter])


func _planets_changed() -> void:
	_planet_parameters_dirty = true
	_planets_follow_celestials = additional_planets.any(func(planet: DynamicSkyPlanet) -> bool:
		return (
			planet != null and planet.placement == DynamicSkyPlanet.Placement.RELATIVE
			and planet.relative_target != DynamicSkyPlanet.RelativeTarget.PLANET
		)
	)
	_redraw_authored_sky()


func _update_planet_parameters(sun_direction: Vector3, moon_direction: Vector3) -> void:
	var anchors_moved := _planets_follow_celestials and (
		_planet_sun_direction != sun_direction or _planet_moon_direction != moon_direction
	)
	if not _planet_parameters_dirty and not anchors_moved:
		return
	var resolved := DynamicSkyPlanet.resolve(additional_planets, sun_direction, moon_direction)
	_planet_parameters_dirty = false
	_planet_sun_direction = sun_direction
	_planet_moon_direction = moon_direction
	_planet_parameters = resolved.parameters
	_planet_lighting.set_sources(resolved.lights)
	if _planet_warnings != resolved.warnings:
		_planet_warnings = resolved.warnings
		if Engine.is_editor_hint() and is_inside_tree():
			update_configuration_warnings()


func _apply_authored_sky_parameters(
	sun_direction: Vector3, coverage: float, planet_weather_lighting: Dictionary[StringName, Variant],
) -> void:
	var parameters := _cloud_authored_parameters.duplicate()
	parameters.merge(_planet_parameters)
	parameters.merge(planet_weather_lighting)
	if cloud_settings != null:
		var clock_hours := _absolute_hour() - _cloud_clock_origin
		var base_phase := _get_authored_sky_number(&"cloud_formation_phase", 0.37)
		var phase := float(parameters.get(&"cloud_formation_phase", base_phase))
		var next_phase := cloud_settings.formation_phase_at(_cloud_startup_offsets, phase, _cloud_motion_seconds, clock_hours)
		if parameters.has(&"cloud_formation_phase") or not is_equal_approx(next_phase, base_phase):
			parameters[&"cloud_formation_phase"] = next_phase
		var base_yaw := _get_authored_sky_number(&"static_cloud_yaw_degrees", 0.0)
		var yaw := float(parameters.get(&"static_cloud_yaw_degrees", base_yaw))
		var next_yaw := cloud_settings.static_yaw_at(yaw, _cloud_motion_seconds, clock_hours)
		if parameters.has(&"static_cloud_yaw_degrees") or not is_equal_approx(next_yaw, base_yaw):
			parameters[&"static_cloud_yaw_degrees"] = next_yaw
	if celestial_settings != null:
		parameters.merge(celestial_settings.get_shader_parameters(sun_direction))
	if look_settings != null:
		parameters.merge(look_settings.get_shader_parameters(coverage))
	for parameter in _sky_parameter_bases.keys():
		if not parameters.has(parameter):
			_set_sky_parameter(parameter, _sky_parameter_bases[parameter])
			_sky_parameter_bases.erase(parameter)
	for parameter in parameters:
		if not _sky_parameter_bases.has(parameter):
			_sky_parameter_bases[parameter] = _sky_material.get_shader_parameter(parameter)
		_set_sky_parameter(parameter, parameters[parameter])


func _get_authored_sky_number(parameter: StringName, fallback: float) -> float:
	var value: Variant = _sky_parameter_bases.get(parameter, _sky_material.get_shader_parameter(parameter))
	return fallback if value == null else float(value)


func _restore_authored_sky_parameters() -> void:
	if _sky_material != null:
		for parameter in _sky_parameter_bases:
			_set_sky_parameter(parameter, _sky_parameter_bases[parameter])
	_sky_parameter_bases.clear()


func _get_effective_wind_fog_settings() -> DynamicSkyWindFogSettings:
	if wind_fog_settings == null and _airborne != null:
		return _airborne.wind_fog_settings
	return wind_fog_settings


func _daylight_dust_weight(dust: float, elevation: float) -> float:
	var fog_settings := _get_effective_wind_fog_settings()
	if (
		fog_settings == null
		or fog_settings.mode != DynamicSkyWindFogSettings.Mode.SOURCE_SNOW_AND_DUST
		or not fog_settings.calibrate_daylight_dust
		or get_color_mode() != ColorMode.SKY_ATMOSPHERE
		or float(_view_weather[&"fog_density"]) <= 0.0
	):
		return 0.0
	return smoothstep(0.30, 0.70, dust) * smoothstep(0.08, 0.32, elevation)


func _moonlit_dust_weight(dust: float, sun_elevation: float) -> float:
	if dust <= 0.30 or sun_elevation >= -0.15 or (celestial_settings != null and not celestial_settings.moon_light_enabled):
		return 0.0
	var fog_settings := _get_effective_wind_fog_settings()
	if (
		fog_settings == null or fog_settings.mode != DynamicSkyWindFogSettings.Mode.SOURCE_SNOW_AND_DUST
		or get_color_mode() != ColorMode.SKY_ATMOSPHERE or float(_view_weather[&"fog_density"]) <= 0.0
	):
		return 0.0
	var moon_elevation := get_moon_direction().y
	var phase := _get_moon_phase()
	var illumination := 0.5 * (1.0 - cos(TAU * phase))
	# Approximate the source's rapid onset above the horizon and slower rise overhead.
	var scatter := sqrt(clampf(moon_elevation, 0.0, 1.0)) * smoothstep(0.0, 0.18, moon_elevation) * illumination
	var response := clampf((scatter - 0.72) / 0.206, -1.0, 1.0)
	var night := 1.0 - smoothstep(-0.38, -0.15, sun_elevation)
	return response * night * smoothstep(0.30, 0.70, dust)


func _apply_distance_fog(
	space_mode: bool, cloud_coverage: float, dust: float, elevation: float, daylight_dust: float, moonlit_dust: float,
	dust_fog_color_linear: Color, dust_fog_weight: float, broken_bank_weight: float,
) -> float:
	var fog_density: float = _view_weather[&"fog_density"]
	_environment.fog_enabled = not space_mode and fog_density > 0.0
	_environment.fog_density = fog_density
	_apply_weather_height_fog()

	var storm := 0.0
	var blizzard := 0.0
	if _environment.fog_enabled:
		var fog_amount: float = _view_weather[&"fog_amount"]
		var heavy_overcast := smoothstep(0.85, 1.0, cloud_coverage) * (1.0 - dust)
		blizzard = smoothstep(0.65, 1.0, fog_amount) * float(_view_weather[&"snow"]) * heavy_overcast
		storm = smoothstep(0.32, 0.65, fog_amount) * float(_view_weather[&"rain"]) * heavy_overcast
		storm *= 1.0 - blizzard

	var daylight := smoothstep(-0.15, 0.27, elevation)
	var overcast := smoothstep(0.55, 1.0, cloud_coverage)
	var fog_daylight := day_fog_color.lerp(overcast_fog_color, overcast)
	var fog_color := night_fog_color.lerp(fog_daylight, daylight)
	var dust_illumination := lerpf(0.16, 1.0, daylight)
	fog_color = fog_color.lerp(dust_fog_color * dust_illumination, dust)
	var fog_settings := _get_effective_wind_fog_settings()
	if fog_settings != null and fog_settings.mode == DynamicSkyWindFogSettings.Mode.SOURCE_SNOW_AND_DUST:
		var night_dust := smoothstep(0.30, 0.70, dust) * (1.0 - daylight)
		if night_dust > 0.0:
			# Use the source night hue and scale the rig's fog luminance by lunar illumination.
			var linear := fog_color.srgb_to_linear()
			var chroma := SOURCE_NIGHT_DUST_FOG_CHROMA * linear.get_luminance()
			chroma *= 1.0 + 0.16 * moonlit_dust
			var night_color := Color(chroma.x, chroma.y, chroma.z, linear.a)
			fog_color = linear.lerp(night_color, night_dust).linear_to_srgb()
	var storm_daylight := smoothstep(-0.08, 0.32, elevation)
	var storm_dimming := storm * storm_daylight
	if storm_dimming > 0.0:
		# Scale the resolved distance fog in linear light, retaining the authored Environment energy.
		var fog_alpha := fog_color.a
		fog_color = (fog_color.srgb_to_linear() * lerpf(1.0, 0.62, storm_dimming)).linear_to_srgb()
		fog_color.a = fog_alpha
	if daylight_dust > 0.0:
		# The reference dust fog is warmer and dimmer at low Sun angles.
		var linear := fog_color.srgb_to_linear()
		var dust_irradiance := lerpf(0.52, 0.60, smoothstep(0.34, 0.71, elevation))
		var daylight_fog := linear * SOURCE_DAY_DUST_FOG_SCALE * dust_irradiance
		fog_color = linear.lerp(daylight_fog, daylight_dust).linear_to_srgb()
	if dust_fog_weight > 0.0:
		var fog_alpha := fog_color.a
		fog_color = fog_color.srgb_to_linear().lerp(dust_fog_color_linear, dust_fog_weight).linear_to_srgb()
		fog_color.a = fog_alpha
	if look_settings != null:
		fog_color = look_settings.adjust_fog_color(fog_color, time_of_day, elevation, cloud_coverage, _view_weather[&"fog_amount"])
	if _environment.fog_enabled and broken_bank_weight > 0.0:
		# The daytime haze under the bank receives less diffuse light. Keep its optical depth.
		var bank_daylight := broken_bank_weight * smoothstep(0.025, 0.20, elevation)
		var fog_alpha := fog_color.a
		fog_color = (fog_color.srgb_to_linear() * lerpf(1.0, 0.18, bank_daylight)).linear_to_srgb()
		fog_color.a = fog_alpha
	_environment.fog_light_color = fog_color

	var weather_veil := (1.0 - exp(-fog_density * 125.0)) * 0.93
	var sky_affect := maxf(weather_veil, dust * 0.91)
	# Keep nighttime sky transmission so the Moon remains visible through dense dust.
	var daytime_veil := dust_fog_weight * smoothstep(-0.12, 0.015, elevation)
	sky_affect = lerpf(sky_affect, 1.0, maxf(daylight_dust, daytime_veil))
	_environment.fog_sky_affect = lerpf(sky_affect, maxf(sky_affect, 0.76), blizzard)
	var aerial_mix := lerpf(0.58, 0.06, smoothstep(0.003, 0.016, fog_density))
	aerial_mix = lerpf(aerial_mix, minf(aerial_mix, 0.28), storm)
	aerial_mix = lerpf(aerial_mix, minf(aerial_mix, 0.12), blizzard)
	_environment.fog_aerial_perspective = (
		(1.0 - dust) * aerial_mix if get_color_mode() == ColorMode.SKY_ATMOSPHERE else 0.0
	)

	var horizon_strength := lerpf(0.83, 0.94, storm_daylight) * storm + 0.90 * blizzard
	horizon_strength = lerpf(horizon_strength, 0.94, daylight_dust)
	if horizon_strength > 0.0:
		var altitude_limits := Vector2(0.13, 0.54).lerp(Vector2(0.19, 0.58), storm_dimming)
		if daylight_dust > 0.0:
			# Bring shallow sky rays toward the same fog radiance as distant surfaces.
			altitude_limits = altitude_limits.lerp(Vector2(-0.025, 0.030), daylight_dust)
		_set_sky_parameter(&"horizon_fog_direction_y_range", altitude_limits)
	return horizon_strength


func _apply_weather_height_fog() -> void:
	if not drive_height_fog_from_weather or _environment.fog_mode != Environment.FOG_MODE_EXPONENTIAL:
		_restore_authored_height_fog()
		return
	if (
		not RenderingServer.has_method(NATIVE_HEIGHT_FOG_SETTER)
		or RenderingServer.get_current_rendering_method() != "forward_plus"
	):
		return

	# The RID override keeps the Environment's authored resource values available for editing and saving.
	RenderingServer.call(
		NATIVE_HEIGHT_FOG_SETTER, _environment.get_rid(), true,
		_view_weather[&"fog_height_falloff"], _view_weather[&"fog_start_distance"]
	)
	_weather_height_fog_environment = _environment


func _restore_authored_height_fog() -> void:
	var previous := _weather_height_fog_environment
	_weather_height_fog_environment = null
	if previous == null:
		return

	RenderingServer.call(
		NATIVE_HEIGHT_FOG_SETTER, previous.get_rid(), previous.get(&"fog_height_integrated"),
		previous.get(&"fog_height_falloff"), previous.get(&"fog_start_distance")
	)


func _apply_horizon_fog(strength: float) -> void:
	var active := strength > 0.0 and _environment.fog_enabled and _environment.fog_density > 0.0
	if active:
		# Match the effective native fog, including any authored modifier outputs.
		var radiance := _environment.fog_light_color.srgb_to_linear() * _environment.fog_light_energy
		radiance /= maxf(_environment.background_energy_multiplier, 0.001)
		_set_sky_parameter(&"horizon_fog_radiance", Vector3(radiance.r, radiance.g, radiance.b))
	_set_sky_parameter(&"horizon_fog_strength", strength if active else 0.0)


func _rainbow_settings_changed() -> void:
	if not is_node_ready():
		return
	if rainbow_settings == null or not rainbow_settings.enabled:
		_rainbow_moisture = 0.0
	_apply_sky()


func _rainbow_target() -> float:
	if rainbow_settings == null or _weather.view.is_empty():
		return 0.0
	return rainbow_settings.weather_target(
		float(_weather.view.get(&"rain", 0.0)), float(_weather.view.get(&"fog_amount", 0.0))
	)


func _advance_rainbow(delta: float) -> void:
	if rainbow_settings == null:
		_rainbow_moisture = 0.0
		return
	_rainbow_moisture = rainbow_settings.advance_strength(_rainbow_moisture, _rainbow_target(), delta)


func _apply_rainbow(camera: Camera3D) -> void:
	if rainbow_settings == null:
		_set_sky_parameter(&"rainbow_enabled", false)
		_set_sky_parameter(&"rainbow_strength", 0.0)
		return
	if Engine.is_editor_hint():
		_rainbow_moisture = _rainbow_target()
	var mode := get_cloud_mode()
	var cloud_visibility := 1.0
	if mode != CloudMode.CLEAR:
		cloud_visibility = rainbow_settings.cloud_transmission(
			float(_weather.view[&"cloud_coverage"]), mode == CloudMode.VOLUMETRIC
		)
	var above_clouds := 0.0
	if _exposure != null and camera != null and not Engine.is_editor_hint():
		above_clouds = _exposure.get_above_cloud_suppression(
			camera.global_position, global_position, _get_cloud_layer_value(&"cloud_base_km", 0.60),
			_get_cloud_layer_value(&"cloud_thickness_km", 0.70), mode, is_space_mode()
		)
	rainbow_settings.apply_to(
		_sky_material, _rainbow_moisture, _sun.light_energy / maxf(sun_energy, 0.0001),
		cloud_visibility, above_clouds, float(_observer_underwater), is_space_mode()
	)


func _night_storm_weight(rain: float, elevation: float) -> float:
	if _exposure == null:
		return 0.0
	return _exposure.get_night_storm_weight(rain, elevation)


func _update_camera_weather_exposure(
	camera: Camera3D, rain: float, dust: float, sun_elevation: float, delta: float,
) -> Vector2:
	if _exposure == null:
		return Vector2.ZERO
	var storm_weight := _night_storm_weight(rain, sun_elevation) if not _observer_underwater else 0.0
	_exposure.update_camera_exposure(
		camera, dust, sun_elevation, storm_weight, delta, _view_weather[&"cloud_coverage"], _view_weather[&"fog_amount"],
	)
	_exposure.update_cloud_interior(
		camera, _sky_material, _environment, global_position,
		not is_space_mode() and not _observer_underwater and get_cloud_mode() == CloudMode.VOLUMETRIC,
	)
	return _exposure.get_night_storm_grade(camera, storm_weight)


func _apply_airborne_weather(
	airborne: DynamicSkyAirborneWeather, rain: float, snow: float, dust: float, wind: Vector2,
	delta: float, sun_elevation: float, camera: Camera3D, collision_enabled: bool,
) -> void:
	var local_dust_scattering := lerpf(1.0, 1.0 / 1.65, _daylight_dust_weight(dust, sun_elevation))
	# The visible lunar glow comes from the distant haze. Keep the nearby dust veil subdued.
	local_dust_scattering *= lerpf(1.0, 0.42, maxf(_moonlit_dust_weight(dust, sun_elevation), 0.0))
	airborne.particles_visible = _weather_particles_enabled()
	airborne.apply_weather(
		rain, snow, dust, wind, delta, sun_elevation, camera, collision_enabled,
		_airborne_exposure, _view_weather[&"fog_amount"], (_view_weather[&"wind"] as Vector2).length(),
		local_dust_scattering,
	)


func _apply_weather_effects(delta: float) -> void:
	if Engine.is_editor_hint() or _weather.current.is_empty():
		return

	var space_mode := is_space_mode()
	var rain: float = 0.0 if space_mode else _view_weather[&"rain"]
	var snow: float = 0.0 if space_mode else _view_weather[&"snow"]
	var dust: float = 0.0 if space_mode else _view_weather[&"dust"]
	var wind_sample := _get_view_wind_sample()
	var wind := Vector2(wind_sample.x, wind_sample.z)
	var sun_elevation := get_sun_direction().y
	if _precipitation != null:
		_precipitation.set_observer_active(not space_mode and not _observer_underwater and _weather_particles_enabled())
		_precipitation.apply_weather(rain, snow, wind, dust, sun_elevation)
	if _audio != null:
		var muffle := _observer_underwater and exposure_settings != null and exposure_settings.force_underwater_audio_occlusion
		_audio.set_underwater(muffle)
		var base_wind: Vector2 = Vector2.ZERO if space_mode else _view_weather[&"wind"]
		var mean_wind := base_wind
		if wind_settings != null:
			var steady_wind := wind_settings.sample_wind(base_wind, 0.0, global_position, _wind_phase, self, _wind_direction_elapsed)
			mean_wind = Vector2(steady_wind.x, steady_wind.z)
		_audio.apply_weather(rain, snow, dust, wind, WeatherState.source_wind_strength(base_wind), wind_sample.w, mean_wind)
	if _airborne != null:
		var effect_camera: Camera3D = _precipitation.get_effect_camera() if _precipitation != null else null
		var collision_enabled: bool = _precipitation != null and _precipitation.surface_collision_enabled
		_apply_airborne_weather(_airborne, rain, snow, dust, wind, delta, sun_elevation, effect_camera, collision_enabled)
	_apply_underwater_fog_mask(_observer_underwater, _airborne != null)
	if space_mode and _environment != null:
		_environment.volumetric_fog_enabled = false
	var night_grade := _update_camera_weather_exposure(get_viewport().get_camera_3d(), rain, dust, sun_elevation, delta)
	if _wind_debris != null:
		var debris_exposure := _airborne_exposure if _weather_particles_enabled() else 0.0
		_wind_debris.apply_weather(wind, _view_weather[&"gustiness"], delta, debris_exposure)
	if _screen_weather != null:
		var temperature := _get_clear_temperature() + float(_view_weather[&"temperature_offset"])
		var screen_active := not space_mode and not (
			_observer_underwater and exposure_settings != null and exposure_settings.suppress_screen_underwater
		)
		if _wet_on_emerge_pending and screen_active:
			_screen_weather.wet_on_emerge()
		_screen_weather.apply_weather(rain, snow, dust, wind, temperature, delta, screen_active, night_grade)
	_wet_on_emerge_pending = false
	var preserve_radial_cloud_coverage := _uses_radial_cloud_field()
	_material_weather.apply(
		_weather, delta, _get_clear_temperature(), material_weather_settings,
		not space_mode, preserve_radial_cloud_coverage, time_of_day, get_sun_direction().y,
	)
	if _precipitation != null and rain_settings != null and rain_settings.contact_normal_strength > 0.0:
		var receivers: Array[MeshInstance3D] = []
		if rain > 0.0 and not _observer_underwater:
			receivers = _material_weather.get_rain_contact_receivers()
		_precipitation.set_rain_contact_receivers(receivers)
	if space_mode:
		return

	var world := get_world_3d()
	var temperature := _get_clear_temperature()
	for surface: DynamicSkySurface in get_tree().get_nodes_in_group(DynamicSkySurface.GROUP):
		if surface.get_surface_world() == world:
			var position := surface.get_surface_position()
			var weather_here := _weather.sample_at(position, preserve_radial_cloud_coverage, true)
			var accumulation := weather_here
			var precipitation: Vector2 = weather_here.get(
				&"surface_precipitation", DynamicSkySurface.USE_AIRBORNE_PRECIPITATION,
			)
			if _material_weather.uses_radial_coating(surface.get_surface_geometry()):
				accumulation = _weather.sample_at(position, preserve_radial_cloud_coverage, true, true)
				precipitation = accumulation.get(
					&"surface_precipitation", Vector2(accumulation[&"rain"], accumulation[&"snow"]),
				)
			surface.apply_weather(
				weather_here[&"rain"], accumulation[&"snow"], accumulation[&"dust"],
				delta, temperature + float(accumulation[&"temperature_offset"]),
				accumulation[&"snow_coverage_limit"], precipitation,
				float(accumulation.get(&"rain_dust_wash", 1.0)),
			)


func _apply_underwater_fog_mask(underwater: bool, fog_updated: bool = false) -> void:
	var previous: Environment = null if _underwater_fog_environment == null else _underwater_fog_environment.get_ref()
	if _underwater_fog_environment != null and (previous == null or not underwater or previous != _environment):
		if previous != null and (previous != _environment or not fog_updated):
			previous.volumetric_fog_enabled = _underwater_fog_enabled
		_underwater_fog_environment = null
	if underwater and _environment != null:
		if _underwater_fog_environment == null:
			_underwater_fog_environment = weakref(_environment)
			_underwater_fog_enabled = (
				_airborne.get_authored_volumetric_fog_enabled() if _airborne != null
				else _environment.volumetric_fog_enabled
			)
		_environment.volumetric_fog_enabled = false


func _get_clear_temperature() -> float:
	var daylight := smoothstep(-0.15, 0.72, get_sun_direction().y)
	var seasonal_offset := climate.get_temperature_offset(get_season_weights()) if climate != null else 0.0
	return lerpf(night_temperature, day_temperature, daylight) + seasonal_offset


func _point_light(light: DirectionalLight3D, direction: Vector3) -> void:
	var up := Vector3.FORWARD if absf(direction.y) > 0.99 else Vector3.UP
	var light_basis := Basis.looking_at(-direction, up)
	if not light.global_basis.is_equal_approx(light_basis):
		light.global_basis = light_basis


func _set_sky_parameter(parameter: StringName, value: Variant) -> void:
	if _sky_material.get_shader_parameter(parameter) != value:
		_sky_material.set_shader_parameter(parameter, value)
