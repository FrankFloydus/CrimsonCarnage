@tool
extends DynamicSkySurface
## Applies the DemoMap's independently authored material state to a comparison surface.

var _use_source_state := false
var _airborne_rain: float = 0.0


## Sets the source material's wetness, snow cover, and dust cover.
func set_source_state(state: Vector3) -> void:
	_use_source_state = true
	_wetness = state.x
	_snow_cover = state.y
	_dust_cover = state.z
	_update_source_uniform()


## Resumes normal surface simulation for weather without a source material state.
func clear_source_state() -> void:
	_use_source_state = false


func apply_weather(
	rain: float, snow: float, dust: float, delta: float, temperature: float = 0.0,
	snow_coverage_limit: float = 1.0, surface_precipitation: Vector2 = USE_AIRBORNE_PRECIPITATION,
	rain_dust_wash: float = 1.0,
) -> void:
	_airborne_rain = clampf(rain * exposure, 0.0, 1.0)
	if _use_source_state:
		_update_source_uniform()
	else:
		super(rain, snow, dust, delta, temperature, snow_coverage_limit, surface_precipitation, rain_dust_wash)


func _update_source_uniform() -> void:
	var state := Vector4(_wetness, _snow_cover, _dust_cover, _airborne_rain)
	if is_instance_valid(_surface) and _surface.get_instance_shader_parameter(SURFACE_PARAMETER) != state:
		_surface.set_instance_shader_parameter(SURFACE_PARAMETER, state)


func _get_preview_weather_state(profile: DynamicSkyWeather, base_temperature: float) -> Vector4:
	var source_state: Variant = profile.get_meta(&"source_material_state", Vector3.INF)
	if source_state is Vector3 and source_state.is_finite():
		var coverage: Vector3 = source_state.clamp(Vector3.ZERO, Vector3.ONE)
		return Vector4(coverage.x, coverage.y, coverage.z, clampf(profile.rain * exposure, 0.0, 1.0))
	return super(profile, base_temperature)
