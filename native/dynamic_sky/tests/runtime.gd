extends SceneTree

const SKY_SCENE = preload("res://addons/dynamic_sky/dynamic_sky.tscn")
const CLEAR = preload("res://addons/dynamic_sky/presets/clear.tres")
const RAIN = preload("res://addons/dynamic_sky/presets/rain.tres")
const SNOW = preload("res://addons/dynamic_sky/presets/snow.tres")
const SANDSTORM = preload("res://addons/dynamic_sky/presets/sandstorm.tres")
const ROME = preload("res://addons/dynamic_sky/astronomy/rome_summer_solstice.tres")

var _failures := 0
var _completed := false


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var astronomical_rig := SKY_SCENE.instantiate() as DynamicSky
	astronomical_rig.astronomy = ROME
	var ephemeris := ROME.sample(astronomical_rig.time_of_day, astronomical_rig.latitude, astronomical_rig.north_rotation)
	_check(is_equal_approx(astronomical_rig._get_moon_phase(), ephemeris[&"moon_phase"]),
		"The Moon phase comes from Astronomy before any Sun direction query.")
	astronomical_rig.free()

	var rig := SKY_SCENE.instantiate() as DynamicSky
	_check(rig is SkyRigNative, "The existing packed scene must instantiate a native rig.")
	if rig == null:
		quit(1)
		return
	root.add_child(rig)
	rig.time_of_day = 12.0
	var scheduled_start := rig.time_of_day
	await process_frame
	await process_frame
	_check(rig.clock_settings.enabled and rig.time_of_day > scheduled_start,
		"The stock rig must advance with its separate day and night schedule.")
	rig.clock_settings.enabled = false
	rig.time_of_day = 12.0
	rig.day_length_seconds = 24.0
	rig.set_weather(CLEAR)
	var rainy := RAIN.duplicate() as DynamicSkyWeather
	rainy.sky_modifier = DynamicSkyModifier.new()
	rig.weather_transition_finished.connect(
		func(profile: DynamicSkyWeather) -> void:
			_completed = profile == rainy,
	)
	rig.set_weather(rainy, 1.0)
	for _frame in range(31):
		await process_frame
	var midpoint := float(rig.get_weather_state()[&"rain"])
	_check(midpoint > CLEAR.rain and midpoint < rainy.rain, "The native process must advance weather.")
	_check(rig.time_of_day > 12.3, "The native process must advance the simulated clock.")
	var snapshot := rig.capture_state()
	_check(snapshot.current_weather != null, "A transition snapshot must carry the current profile.")
	_check(snapshot.current_modifier_weights.has(rainy.sky_modifier), "The snapshot must keep typed modifier weights.")
	_check(snapshot.transition_to != null and snapshot.transition_to.sky_modifier == rainy.sky_modifier,
		"The transition endpoint must retain its authored modifier.")
	for _frame in range(35):
		await process_frame
	_check(_completed, "The native transition must emit the original profile.")
	_check(is_equal_approx(rig.get_weather_state()[&"rain"], rainy.rain), "The blend must reach its endpoint.")
	_check(rig.restore_state(snapshot), "The existing snapshot resource must restore a native transition.")
	_check(is_equal_approx(rig.get_weather_state()[&"rain"], midpoint), "Restore must recover the interpolated channels.")

	var zone := DynamicSkyWeatherZone.new()
	var shape := SphereShape3D.new()
	shape.radius = 2.0
	zone.region = shape
	zone.falloff = 3.0
	zone.position = Vector3(12.0, 0.0, 0.0)
	zone.weather = CLEAR
	root.add_child(zone)
	_check(is_equal_approx(rig.get_weather_at(zone.position)[&"rain"], CLEAR.rain),
		"The native sampler must resolve a weather zone at its center.")
	_check(is_equal_approx(rig.get_weather_at(Vector3.ZERO)[&"rain"], midpoint),
		"The zone must have no influence beyond its falloff.")
	zone.free()
	_check(is_equal_approx(rig.get_weather_at(Vector3(12.0, 0.0, 0.0))[&"rain"], midpoint),
		"The sampler must drop a removed zone.")

	var camera := Camera3D.new()
	camera.position = Vector3(0.0, 3.0, 8.0)
	root.add_child(camera)
	camera.make_current()
	rig.day_length_seconds = 0.0
	rig.time_of_day = 12.0
	rig.set_cloud_mode(DynamicSky.CloudMode.DYNAMIC_2D)
	rig.set_weather(RAIN)
	for _frame in range(10):
		await physics_frame
	var emitter := rig.get_node("Precipitation/Rain") as GPUParticles3D
	_check(emitter is SkyRainNative and emitter.emitting, "Rain must use the native emitter with an active camera.")
	var field := rig.get_node("Precipitation/CollisionField") as GPUParticlesCollisionHeightField3D
	_check(field.visible, "Rain with a camera must activate the native effect collision field.")
	_check(rig.get_cloud_mode() == DynamicSky.CloudMode.DYNAMIC_2D, "The selected cloud mode must survive native weather updates.")

	rig.set_weather(SNOW)
	for _frame in range(10):
		await physics_frame
	var snowfall := rig.get_node("Precipitation/Snowfall")
	var flakes := snowfall.get_node("SnowParticles") as GPUParticles3D
	_check(snowfall is SkySnowfallNative and flakes.emitting and not emitter.emitting,
		"The native emitters must switch from rain to snow.")
	_check((flakes.process_material as ShaderMaterial).get_shader_parameter(&"path_cache") is ImageTexture,
		"The native snow trajectory texture must be bound to the emitter.")

	rig.set_weather(SANDSTORM)
	for _frame in range(10):
		await physics_frame
	var air := rig.get_node("AirborneWeather") as DynamicSkyAirborneWeather
	var dust := air.get_node("SourceDustParticles/DustCards") as GPUParticles3D
	_check(air is SkyAirborneNative and dust.emitting, "The native airborne system must activate the source dust field.")
	_check(int((dust.process_material as ShaderMaterial).get_shader_parameter(&"path_count")) > 0,
		"The source dust field must populate finite trajectories.")
	rig.set_cloud_mode(DynamicSky.CloudMode.SPACE)
	await physics_frame
	_check(not dust.emitting and not flakes.emitting and not field.visible,
		"Space mode must suspend terrestrial precipitation, dust and surface collision.")

	rig.set_cloud_mode(DynamicSky.CloudMode.VOLUMETRIC)
	rig.set_weather(CLEAR)
	var weather_option := DynamicSkyWeatherProbability.new()
	weather_option.weather = SNOW
	var automatic_climate := DynamicSkyClimate.new()
	automatic_climate.schedule = DynamicSkyClimate.Schedule.SIMULATED_HOUR
	automatic_climate.blend_seconds = 0.0
	automatic_climate.probabilities = [weather_option]
	rig.climate = automatic_climate
	rig.day_length_seconds = 24.0
	rig.time_of_day = 11.98
	var completed_weather: Array[DynamicSkyWeather] = []
	rig.weather_transition_finished.connect(func(profile: DynamicSkyWeather) -> void: completed_weather.append(profile))
	for _frame in range(10):
		await process_frame
	_check(completed_weather == [SNOW] and is_equal_approx(rig.get_weather_state()[&"snow"], SNOW.snow),
		"A zero-duration automatic weather change must apply at the hour boundary and complete once.")
	_check(flakes.emitting and not emitter.emitting,
		"The same automatic climate update must reach observer precipitation.")

	var environment := (rig.get_node("WorldEnvironment") as WorldEnvironment).environment
	environment.sky = null
	rig.set_weather(RAIN)
	_check(is_equal_approx(rig.get("_view_weather")[&"rain"], RAIN.rain),
		"A manual weather change refreshes the observer even without a sky material.")

	rig.free()
	camera.free()
	print("Dynamic Sky native integration finished with %d failure(s)." % _failures)
	quit(1 if _failures else 0)


func _check(passed: bool, message: String) -> void:
	if not passed:
		_failures += 1
		push_error(message)
