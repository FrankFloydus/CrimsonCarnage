@tool
extends RefCounted
## Applies authored planet lights to the scene and supplies their radiance to weather shaders.

var _sources: Array[Dictionary] = []
var _lights: Array[DirectionalLight3D] = []
var _weather_parameters: Dictionary[StringName, Variant] = {}
var _last_attenuation := Vector3.ZERO
var _dirty := true


func set_sources(sources: Array[Dictionary]) -> void:
	_sources = sources
	_dirty = true


func apply(
	rig: Node3D, space_mode: bool, cloud_attenuation: float, dust_attenuation: float,
) -> Dictionary[StringName, Variant]:
	var attenuation := Vector3(float(space_mode), cloud_attenuation, dust_attenuation)
	if not _dirty and attenuation == _last_attenuation:
		return _weather_parameters
	_dirty = false
	_last_attenuation = attenuation
	_sync_lights(rig)
	_weather_parameters.clear()
	if _sources.is_empty():
		return _weather_parameters

	var directions := PackedVector4Array()
	var colors := PackedVector4Array()
	for index in _sources.size():
		var source := _sources[index]
		var planet: DynamicSkyPlanet = source.planet
		var direction: Vector3 = source.direction
		var light := _lights[index]
		var up := Vector3.FORWARD if absf(direction.y) > 0.99 else Vector3.UP
		var light_basis := Basis.looking_at(-direction, up)
		if not light.global_basis.is_equal_approx(light_basis):
			light.global_basis = light_basis

		var horizon := 1.0 if space_mode else smoothstep(0.0, 0.24, direction.y)
		var incident_energy := planet.light_energy * horizon * dust_attenuation
		var weather_weight := 0.0 if space_mode else planet.weather_lighting
		light.light_color = planet.light_color
		light.light_energy = incident_energy * cloud_attenuation
		light.shadow_enabled = planet.light_shadows_enabled
		light.light_volumetric_fog_energy = weather_weight
		light.visible = light.light_energy > 0.0
		if weather_weight <= 0.0 or incident_energy <= 0.0:
			continue

		# Cloud cover dims the surface. The cloud itself still receives the incident light.
		var radiance := planet.light_color.srgb_to_linear() * (incident_energy * weather_weight)
		directions.append(Vector4(direction.x, direction.y, direction.z, 0.0))
		colors.append(Vector4(radiance.r, radiance.g, radiance.b, 0.0))

	if not directions.is_empty():
		_weather_parameters[&"planet_weather_light_count"] = directions.size()
		directions.resize(DynamicSkyPlanet.MAX_LIGHT_SOURCES)
		colors.resize(DynamicSkyPlanet.MAX_LIGHT_SOURCES)
		_weather_parameters[&"planet_weather_light_directions"] = directions
		_weather_parameters[&"planet_weather_light_colors"] = colors
	return _weather_parameters


func clear() -> void:
	while not _lights.is_empty():
		_retire_light(_lights.pop_back())
	_weather_parameters.clear()
	_dirty = true


func _sync_lights(rig: Node3D) -> void:
	while _lights.size() > _sources.size():
		_retire_light(_lights.pop_back())
	while _lights.size() < _sources.size():
		var light := DirectionalLight3D.new()
		light.name = "PlanetLight%d" % (_lights.size() + 1)
		light.sky_mode = DirectionalLight3D.SKY_MODE_LIGHT_ONLY
		light.top_level = true
		light.hide()
		rig.add_child(light, false, Node.INTERNAL_MODE_BACK)
		_lights.append(light)


func _retire_light(light: DirectionalLight3D) -> void:
	light.hide()
	light.name = "Retired" + String(light.name)
	light.queue_free()
