@tool
class_name DynamicSkySurface
extends Node
## Accumulates water, snow, and dust on a weather-responsive mesh.

## Emitted when this surface's settled snow fraction changes.
signal snow_coverage_changed(coverage: float)

const GROUP := &"dynamic_sky_surfaces"
const USE_AIRBORNE_PRECIPITATION := Vector2(-1.0, -1.0)
const SURFACE_PARAMETER := &"weather_surface"
const SURFACE_PARAMETER_PROPERTY := &"instance_shader_parameters/weather_surface"
const PREVIEW_SECONDS := 30

## Mesh using a weather-responsive shader. Empty uses the GeometryInstance3D parent.
@export var geometry: GeometryInstance3D:
	set(value):
		geometry = value
		if is_node_ready():
			if Engine.is_editor_hint():
				clear_weather_preview()
			elif is_instance_valid(_surface):
				_surface.set_instance_shader_parameter(SURFACE_PARAMETER, Vector4.ZERO)
			_surface = _get_surface()
		update_configuration_warnings()

## Fraction of precipitation that reaches this surface. Use zero beneath a solid roof.
@export_range(0.0, 1.0, 0.01) var exposure: float = 1.0

@export_group("Response Times")
## Real seconds for full-strength rain to saturate a dry surface.
@export_range(0.1, 600.0, 0.1, "or_greater", "suffix:s") var wetting_seconds: float = 12.0

## Real seconds for a saturated surface to dry in clear conditions.
@export_range(0.1, 1200.0, 0.1, "or_greater", "suffix:s") var drying_seconds: float = 65.0

## How much temperature changes the drying rate. Zero uses Drying Seconds at every temperature.
@export_range(0.0, 1.0, 0.01) var drying_temperature_influence: float = 1.0

## Real seconds for full-strength snowfall to cover the surface.
@export_range(0.1, 600.0, 0.1, "or_greater", "suffix:s") var snow_seconds: float = 22.0

## Real seconds for a full cover of snow to melt at 8°C with no rain.
@export_range(0.1, 1200.0, 0.1, "or_greater", "suffix:s") var thaw_seconds: float = 120.0

## Real seconds for full-strength dust to coat the surface.
@export_range(0.1, 600.0, 0.1, "or_greater", "suffix:s") var dust_seconds: float = 19.0

## Real seconds for full-strength rain to remove a heavy dust coating.
@export_range(0.1, 1200.0, 0.1, "or_greater", "suffix:s") var wash_seconds: float = 16.0

## Seconds to clear a full dust coating after rain and airborne dust stop. Zero disables dry clearing.
@export_range(0.0, 1200.0, 0.1, "or_greater", "suffix:s") var clear_dust_seconds: float = 0.0

@export_group("Editor Preview")
## Simulated seconds of the selected weather shown in the 3D editor. Zero shows the initial coatings.
@export_range(0, 300, 1, "suffix:s") var preview_seconds: int = PREVIEW_SECONDS

## Starting coverage for the editor preview. X is wetness, Y is snow, and Z is dust, each from zero to one.
@export var preview_starting_coating: Vector3 = Vector3.ZERO

var _wetness: float = 0.0
var _snow_cover: float = 0.0:
	set(value):
		if value != _snow_cover:
			_snow_cover = value
			snow_coverage_changed.emit(value)
var _dust_cover: float = 0.0
var _surface: GeometryInstance3D
var _preview_previous_value: Variant
var _preview_value: Vector4


func _ready() -> void:
	_surface = _get_surface()
	add_to_group(GROUP)


func _exit_tree() -> void:
	clear_weather_preview()


func _get_configuration_warnings() -> PackedStringArray:
	if _get_surface() == null:
		return PackedStringArray(["Assign a geometry target or add this node under a MeshInstance3D."])
	return PackedStringArray()


## Advances the surface state by real seconds and updates its per-instance shader uniform.
func apply_weather(
	rain: float, snow: float, dust: float, delta: float, temperature: float = 0.0,
	snow_coverage_limit: float = 1.0, surface_precipitation: Vector2 = USE_AIRBORNE_PRECIPITATION,
	rain_dust_wash: float = 1.0,
) -> void:
	var state := calculate_weather_state(
		get_accumulation(), rain, snow, dust, delta, temperature, self, snow_coverage_limit, surface_precipitation,
		rain_dust_wash,
	)
	_wetness = state.x
	_snow_cover = state.y
	_dust_cover = state.z
	if is_instance_valid(_surface) and _surface.get_instance_shader_parameter(SURFACE_PARAMETER) != state:
		_surface.set_instance_shader_parameter(SURFACE_PARAMETER, state)


## Shared accumulation for explicit surface components and root-managed custom shaders.
## Response supplies the exposure and response-time properties documented on this component.
## Surface precipitation can supply separate wetting and settling rates for local weather overrides.
## The optional rate multipliers adjust evaporation (X) and dry dust clearing (Y).
static func calculate_weather_state(
	accumulation: Vector3, rain: float, snow: float, dust: float, delta: float,
	temperature: float, response: Object, snow_coverage_limit: float = 1.0,
	surface_precipitation: Vector2 = USE_AIRBORNE_PRECIPITATION,
	rain_dust_wash: float = 1.0, rate_multipliers: Vector2 = Vector2.ONE,
) -> Vector4:
	var exposure_value := float(response.get(&"exposure"))
	var rain_here := clampf(rain * exposure_value, 0.0, 1.0)
	var accumulation_precipitation := Vector2(rain, snow) if surface_precipitation.x < 0.0 else surface_precipitation
	var wetting_rain := clampf(accumulation_precipitation.x * exposure_value, 0.0, 1.0)
	var snow_here := clampf(accumulation_precipitation.y * exposure_value, 0.0, 1.0)
	var dust_here := clampf(dust * exposure_value, 0.0, 1.0)
	var wetness := accumulation.x
	var snow_cover := accumulation.y
	var dust_cover := accumulation.z
	var previous_snow := snow_cover
	var settles := 1.0 - smoothstep(0.5, 5.0, temperature)
	var snow_gain := snow_here * settles * delta / maxf(float(response.get(&"snow_seconds")), 0.1)
	snow_gain = minf(snow_gain, maxf(snow_coverage_limit - snow_cover, 0.0))
	var thaw_strength := clampf(temperature / 8.0, 0.0, 4.0) + 3.0 * wetting_rain
	var snow_loss := thaw_strength / maxf(float(response.get(&"thaw_seconds")), 0.1)
	snow_cover = clampf(snow_cover + snow_gain - snow_loss * delta, 0.0, 1.0)

	var melted_snow := maxf(previous_snow - snow_cover, 0.0)
	if wetting_rain > 0.0:
		wetness = move_toward(wetness, 1.0, wetting_rain * delta / maxf(float(response.get(&"wetting_seconds")), 0.1))
	else:
		var temperature_evaporation := lerpf(0.36, 1.82, smoothstep(-8.0, 38.0, temperature))
		var influence: Variant = response.get(&"drying_temperature_influence")
		var influence_weight := 1.0 if influence == null else clampf(float(influence), 0.0, 1.0)
		var evaporation := lerpf(1.0, temperature_evaporation, influence_weight)
		var drying_rate := evaporation * rate_multipliers.x / maxf(float(response.get(&"drying_seconds")), 0.1)
		wetness = move_toward(wetness, 0.0, delta * drying_rate)
	wetness = minf(wetness + melted_snow, 1.0)

	var dust_gain := dust_here / maxf(float(response.get(&"dust_seconds")), 0.1)
	var dust_loss := wetting_rain * rain_dust_wash / maxf(float(response.get(&"wash_seconds")), 0.1)
	if dust_here <= 0.0 and wetting_rain <= 0.0:
		var clear_seconds: Variant = response.get(&"clear_dust_seconds")
		if clear_seconds != null and float(clear_seconds) > 0.0:
			dust_loss = rate_multipliers.y / maxf(float(clear_seconds), 0.1)
	dust_cover = clampf(dust_cover + delta * (dust_gain - dust_loss), 0.0, 1.0)
	return Vector4(wetness, snow_cover, dust_cover, rain_here)


## Samples an authored period and starting coating without changing runtime accumulation.
static func preview_weather_state(
	profile: DynamicSkyWeather, base_temperature: float, response: Object, rate_multipliers: Vector2 = Vector2.ONE,
) -> Vector4:
	var coating: Variant = response.get(&"preview_starting_coating")
	var initial := (coating as Vector3).clamp(Vector3.ZERO, Vector3.ONE) if coating is Vector3 else Vector3.ZERO
	var rain_here := clampf(profile.rain * float(response.get(&"exposure")), 0.0, 1.0)
	var state := Vector4(initial.x, initial.y, initial.z, rain_here)
	var temperature := base_temperature + profile.temperature_offset
	var duration: Variant = response.get(&"preview_seconds")
	var seconds := PREVIEW_SECONDS if duration == null else clampi(int(duration), 0, 300)
	for _second in seconds:
		state = calculate_weather_state(
			Vector3(state.x, state.y, state.z), profile.rain, profile.snow, profile.dust, 1.0,
			temperature, response, profile.snow_coverage_limit, USE_AIRBORNE_PRECIPITATION, profile.rain_dust_wash,
			rate_multipliers,
		)
	return state


## Displays the profile's material response in the 3D editor.
func preview_weather(profile: DynamicSkyWeather, base_temperature: float) -> void:
	if profile == null:
		clear_weather_preview()
		return
	_preview_surface_state(_get_preview_weather_state(profile, base_temperature))


## Restores the instance uniform that was active before the editor preview.
func clear_weather_preview() -> void:
	if (
		_preview_previous_value != null and can_preview_weather_parameter(_surface, SURFACE_PARAMETER_PROPERTY, true)
		and _surface.get_instance_shader_parameter(SURFACE_PARAMETER) == _preview_value
	):
		RenderingServer.instance_geometry_set_shader_parameter(
			_surface.get_instance(), SURFACE_PARAMETER, _preview_previous_value,
		)
	_preview_previous_value = null


func _get_preview_weather_state(profile: DynamicSkyWeather, base_temperature: float) -> Vector4:
	return preview_weather_state(profile, base_temperature, self)


func _preview_surface_state(state: Vector4) -> void:
	if not Engine.is_editor_hint():
		return
	if not can_preview_weather_parameter(_surface, SURFACE_PARAMETER_PROPERTY):
		clear_weather_preview()
		return
	var current: Variant = _surface.get_instance_shader_parameter(SURFACE_PARAMETER)
	if current == state:
		return
	if _preview_previous_value == null or current != _preview_value:
		_preview_previous_value = current
	_preview_value = state
	RenderingServer.instance_geometry_set_shader_parameter(_surface.get_instance(), SURFACE_PARAMETER, state)


## Allows temporary renderer overrides while protecting instance properties stored by the editor.
static func can_preview_weather_parameter(
	geometry: GeometryInstance3D, property_path: StringName, restoring: bool = false,
) -> bool:
	if not is_instance_valid(geometry):
		return false
	for property in geometry.get_property_list():
		if property.name == property_path:
			# Stored overrides are read from the renderer during scene serialization.
			return property.type == TYPE_VECTOR4 and (property.usage & PROPERTY_USAGE_STORAGE) == 0
	# The renderer retains the value when a material swap removes its declaration.
	return restoring


## Returns water, snow, and dust coverage as independent fractions.
func get_accumulation() -> Vector3:
	return Vector3(_wetness, _snow_cover, _dust_cover)


## Returns the geometry this accumulation component writes to.
func get_surface_geometry() -> GeometryInstance3D:
	return _surface


func get_surface_world() -> World3D:
	if is_instance_valid(_surface) and _surface.is_inside_tree():
		return _surface.get_world_3d()
	return null


func get_surface_position() -> Vector3:
	return _surface.global_position


func _get_surface() -> GeometryInstance3D:
	if geometry != null:
		return geometry
	return get_parent() as GeometryInstance3D
