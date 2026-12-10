@tool
extends RefCounted
## Previews the shared weather shader hook on geometry in the edited scene.

const MaterialBinding = preload("res://addons/dynamic_sky/surfaces/material_weather_binding.gd")
const StandardWeatherSlots = preload("res://addons/dynamic_sky/surfaces/standard_weather_slots.gd")
const PARAMETER_PROPERTY := &"instance_shader_parameters/dynamic_sky_weather"

var _previous_values: Dictionary[int, Vector4]
var _preview_value := Vector4.ZERO
var _snow_shader_defaults: Dictionary[Shader, PackedStringArray]
var _snow_textures: Dictionary[StringName, Texture2D]
var _standard_slots := StandardWeatherSlots.new()


func apply(
	scene_root: Node, world: World3D, profile: DynamicSkyWeather, base_temperature: float,
	settings: DynamicSkyMaterialWeatherSettings, hour: float = 12.0, sun_elevation: float = 0.0,
) -> void:
	if scene_root == null:
		clear()
		return
	var state := Vector4.ZERO
	if profile != null and settings != null and settings.enabled:
		var rate_multipliers := settings.sample_rate_multipliers(sun_elevation, profile.cloud_coverage, profile.wind.length())
		state = DynamicSkySurface.preview_weather_state(profile, base_temperature, settings, rate_multipliers)
	var preview_weather := state != Vector4.ZERO
	var geometries := scene_root.find_children("*", "GeometryInstance3D", true, false)
	if scene_root is GeometryInstance3D:
		geometries.append(scene_root)
	var compatible_shaders: Dictionary[Shader, Dictionary] = {}
	var next_values: Dictionary[int, Vector4]
	var visited: Dictionary[int, bool]
	var catalog := settings.get_deposit_catalog() if settings != null else null
	for geometry: GeometryInstance3D in geometries:
		if geometry.get_world_3d() != world:
			continue
		var id := geometry.get_instance_id()
		visited[id] = true
		_standard_slots.refresh(geometry, catalog, preview_weather, hour)
		if not preview_weather or not DynamicSkySurface.can_preview_weather_parameter(geometry, PARAMETER_PROPERTY):
			continue
		if not _collect_weather_shaders(geometry, compatible_shaders):
			continue
		var current: Vector4 = geometry.get_instance_shader_parameter(MaterialBinding.PARAMETER)
		if _previous_values.has(id) and current == _preview_value:
			next_values[id] = _previous_values[id]
		elif current != state:
			next_values[id] = current
		if current != state:
			RenderingServer.instance_geometry_set_shader_parameter(geometry.get_instance(), MaterialBinding.PARAMETER, state)
	for id in _previous_values:
		if not next_values.has(id):
			_restore_geometry(id)
	_previous_values = next_values
	_preview_value = state
	_standard_slots.prune(visited)
	if state.y <= 0.0:
		_clear_snow_defaults()
		return
	for shader in _snow_shader_defaults.keys():
		if not compatible_shaders.has(shader) or compatible_shaders[shader].is_empty():
			_clear_shader_defaults(shader)
	for shader in compatible_shaders:
		_bind_snow_defaults(shader, compatible_shaders[shader])


func clear() -> void:
	for id in _previous_values:
		_restore_geometry(id)
	_previous_values.clear()
	_clear_snow_defaults()
	_standard_slots.clear()


func apply_time(hour: float) -> void:
	_standard_slots.apply_time(hour)


func _restore_geometry(id: int) -> void:
	var geometry := instance_from_id(id) as GeometryInstance3D
	if not DynamicSkySurface.can_preview_weather_parameter(geometry, PARAMETER_PROPERTY, true):
		return
	if geometry.get_instance_shader_parameter(MaterialBinding.PARAMETER) == _preview_value:
		RenderingServer.instance_geometry_set_shader_parameter(
			geometry.get_instance(), MaterialBinding.PARAMETER, _previous_values[id],
		)


func _collect_weather_shaders(geometry: GeometryInstance3D, compatible: Dictionary[Shader, Dictionary]) -> bool:
	var uses_weather := false
	for material in MaterialBinding.get_materials(geometry):
		var shader := (material as ShaderMaterial).shader if material is ShaderMaterial else null
		if shader == null or material.get_shader_parameter(MaterialBinding.MARKER) == false:
			continue
		if not compatible.has(shader):
			var uniforms := {}
			for property in shader.get_shader_uniform_list():
				uniforms[property.name] = true
			compatible[shader] = uniforms if uniforms.has(MaterialBinding.MARKER) else {}
		uses_weather = uses_weather or not compatible[shader].is_empty()
	return uses_weather


func _bind_snow_defaults(shader: Shader, uniforms: Dictionary) -> void:
	if not uniforms.has(MaterialBinding.MARKER):
		return
	var injected := _snow_shader_defaults.get(shader, PackedStringArray()) as PackedStringArray
	var shader_rid := shader.get_rid()
	for name: StringName in MaterialBinding.DEFAULT_TEXTURES:
		if not uniforms.has(name) or RenderingServer.shader_get_default_texture_parameter(shader_rid, name).is_valid():
			continue
		if not _snow_textures.has(name):
			_snow_textures[name] = load(MaterialBinding.DEFAULT_TEXTURES[name])
		RenderingServer.shader_set_default_texture_parameter(shader_rid, name, _snow_textures[name].get_rid())
		if not injected.has(name):
			injected.append(name)
	if not injected.is_empty():
		_snow_shader_defaults[shader] = injected


func _clear_snow_defaults() -> void:
	for shader in _snow_shader_defaults.keys():
		_clear_shader_defaults(shader)


func _clear_shader_defaults(shader: Shader) -> void:
	var shader_rid := shader.get_rid()
	for name in _snow_shader_defaults[shader]:
		if (
			shader.get_default_texture_parameter(name) == null
			and RenderingServer.shader_get_default_texture_parameter(shader_rid, name) == _snow_textures[name].get_rid()
		):
			RenderingServer.shader_set_default_texture_parameter(shader_rid, name, RID())
	_snow_shader_defaults.erase(shader)
