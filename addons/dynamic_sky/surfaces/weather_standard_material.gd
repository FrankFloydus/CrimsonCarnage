@tool
class_name DynamicSkyWeatherMaterialBridge
extends RefCounted
## Prepares a transient deposit shader for native WeatherMaterial3D authoring.

const DEFAULT_CATALOG := preload("res://addons/dynamic_sky/surfaces/deposits/deposit_catalog.tres")
const DEPOSITS_INCLUDE := preload("res://addons/dynamic_sky/surfaces/deposits/weather_deposits.gdshaderinc")
const TIME_STYLE_INCLUDE := preload("res://addons/dynamic_sky/surfaces/material_time_style.gdshaderinc")
const DEPOSIT_FRAGMENT := """
	if (any(notEqual(dynamic_sky_material_style_tint, vec3(1.0)))
			|| any(notEqual(dynamic_sky_material_style_pbr, vec4(0.0, 0.0, 0.0, 1.0)))) {
		dynamic_sky_apply_time_style(ALBEDO, ROUGHNESS, METALLIC, SPECULAR, EMISSION);
	}
	if (dynamic_sky_weather_enabled) {
		vec3 ds_deposit_position = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
		vec4 ds_deposit_weather = dynamic_sky_radial_weather_at(ds_deposit_position, dynamic_sky_weather);
		if (any(greaterThan(ds_deposit_weather.xyz, vec3(0.0)))) {
			vec3 ds_deposit_normal = normalize(mat3(INV_VIEW_MATRIX) * NORMAL);
			%s
			APPLY_DYNAMIC_SKY_DEPOSITS(ds_deposit_position, ds_deposit_normal, ds_deposit_weather);
			%s
		}
	}
"""
# Use the renderer's MikkTSpace decode. The geometric normal still controls deposit slope.
const NORMAL_MAP_INPUT := """
			vec3 ds_base_normal = NORMAL;
			vec2 ds_map_xy = NORMAL_MAP.xy * 2.0 - 1.0;
			float ds_map_z = sqrt(max(0.0, 1.0 - dot(ds_map_xy, ds_map_xy)));
			vec3 ds_native_normal = normalize(mix(
				ds_base_normal, TANGENT * ds_map_xy.x + BINORMAL * ds_map_xy.y + ds_base_normal * ds_map_z, NORMAL_MAP_DEPTH
			));
			NORMAL = ds_native_normal;
"""
# Keep the geometric normal and encode the final shading normal for the renderer's usual normal-map path.
const NORMAL_MAP_OUTPUT := """
			if (all(equal(NORMAL, ds_native_normal))) {
				NORMAL = ds_base_normal;
			} else {
				mat3 ds_base_frame = mat3(TANGENT, BINORMAL, ds_base_normal);
				vec3 ds_deposit_map = vec3(0.0, 0.0, -1.0);
				if (abs(determinant(ds_base_frame)) > 0.00001) {
					ds_deposit_map = normalize(inverse(ds_base_frame) * NORMAL);
				}
				if (ds_deposit_map.z >= 0.0) {
					NORMAL = ds_base_normal;
					NORMAL_MAP = vec3(ds_deposit_map.xy * 0.5 + 0.5, 1.0);
					NORMAL_MAP_DEPTH = 1.0;
				} else {
					NORMAL_MAP_DEPTH = 0.0;
				}
			}
"""
const NATIVE_PARAMETERS := &"_dynamic_sky_native_parameters"

static var _generated_shaders: Dictionary[RID, WeakRef] = {}


## Returns whether this material can be bridged on the running Godot build.
static func is_bridge_supported(source: Material) -> bool:
	return (
		source != null and source.is_class("WeatherMaterial3D")
		and source.has_method(&"get_shader_rid") and source.has_method(&"get_texture_by_name")
		and source.has_method(&"make_weather_shader")
	)


## Returns whether the material has either weather deposits or a time-of-day appearance.
static func needs_render_material(source: Material) -> bool:
	return is_bridge_supported(source) and (
		bool(source.get(&"weather_enabled")) or source.get(&"time_of_day_style") != null
	)


## Creates an unsaved render material. The native authoring resource remains on the mesh.
static func create_render_material(
	source: StandardMaterial3D, catalog: DynamicSkyDepositCatalog = null
) -> ShaderMaterial:
	var render_material := ShaderMaterial.new()
	if not sync_render_material(source, render_material, catalog):
		return null
	render_material.resource_name = source.resource_name
	return render_material


## Refreshes native shader variants, native properties, and deposit inputs without replacing the render material.
static func sync_render_material(
	source: StandardMaterial3D, render_material: ShaderMaterial, catalog: DynamicSkyDepositCatalog = null
) -> bool:
	if render_material == null or not needs_render_material(source):
		return false
	var source_rid := source.get_rid()
	var native_shader: RID = source.call(&"get_shader_rid")
	if not native_shader.is_valid():
		return false
	var shader := _get_generated_shader(source, native_shader)
	if shader == null:
		return false
	if render_material.shader != shader:
		render_material.shader = shader
	if render_material.next_pass != source.next_pass:
		render_material.next_pass = source.next_pass
	if render_material.render_priority != source.render_priority:
		render_material.render_priority = source.render_priority
	for parameter: StringName in shader.get_meta(NATIVE_PARAMETERS):
		var texture := source.call(&"get_texture_by_name", parameter) as Texture2D
		var value: Variant = texture if texture != null else RenderingServer.material_get_param(source_rid, parameter)
		_set_parameter(render_material, parameter, value)

	var weather_enabled := bool(source.get(&"weather_enabled"))
	_set_parameter(render_material, &"dynamic_sky_weather_enabled", weather_enabled)
	if not weather_enabled:
		return true
	if catalog == null:
		catalog = DEFAULT_CATALOG
	var parameters := catalog.get_shader_parameters(
		source.get(&"snow_override") as DynamicSkySurfaceDeposit,
		source.get(&"dust_override") as DynamicSkySurfaceDeposit,
		source.get(&"wet_surface_override") as DynamicSkyWetSurfaceDeposit,
		source.get(&"puddles_override") as DynamicSkyPuddleDeposit
	)
	for parameter in parameters:
		_set_parameter(render_material, parameter, parameters[parameter])
	return true


static func _get_generated_shader(source: StandardMaterial3D, native_shader: RID) -> Shader:
	var cached: WeakRef = _generated_shaders.get(native_shader)
	if cached != null:
		var existing := cached.get_ref() as Shader
		if existing != null:
			return existing
	var code := RenderingServer.shader_get_code(native_shader)
	var map_assignment := RegEx.create_from_string("\\bNORMAL_MAP\\s*=")
	var uses_normal_map := map_assignment.search(code) != null
	var fragment := DEPOSIT_FRAGMENT % ([NORMAL_MAP_INPUT, NORMAL_MAP_OUTPUT] if uses_normal_map else ["", ""])
	var library := '#include "%s"\n#include "%s"' % [DEPOSITS_INCLUDE.resource_path, TIME_STYLE_INCLUDE.resource_path]
	var shader := source.call(&"make_weather_shader", library, fragment) as Shader
	if shader != null:
		var parameter_names: Array[StringName] = []
		for parameter in RenderingServer.get_shader_parameter_list(native_shader):
			if (int(parameter.usage) & PROPERTY_USAGE_GROUP) == 0:
				parameter_names.append(parameter.name)
		shader.set_meta(NATIVE_PARAMETERS, parameter_names)
		for key in _generated_shaders.keys():
			if _generated_shaders[key].get_ref() == null:
				_generated_shaders.erase(key)
		_generated_shaders[native_shader] = weakref(shader)
	return shader


static func _set_parameter(material: ShaderMaterial, parameter: StringName, value: Variant) -> void:
	if material.get_shader_parameter(parameter) != value:
		material.set_shader_parameter(parameter, value)
