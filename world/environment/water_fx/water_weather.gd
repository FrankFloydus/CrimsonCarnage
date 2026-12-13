@tool
extends Node3D
## Connects the parent water surface or effect scene to Dynamic Sky in the same World3D.

const Lighting = preload("res://world/environment/water_fx/water_weather_lighting.gd")
const EFFECT_SHADERS := [
	&"water_sheet.gdshader",
	&"opaque_body.gdshader",
	&"immersed_tail.gdshader",
	&"whitewater_foam.gdshader",
	&"receiving_pool_foam.gdshader",
	&"pool_rapids.gdshader",
	&"skirt_runout.gdshader",
	&"churn_vapor.gdshader",
	&"skirt_vapor.gdshader",
	&"impact_vapor_fill.gdshader",
	&"impact_film_bursts.gdshader",
	&"impact_rebound_droplets_draw_material.gdshader",
	&"local_splash_short.gdshader",
	&"short_splash.gdshader",
]
const NATIVE_EFFECT_SHADER := &"Crimson Water Weather Effect"
const UPDATE_INTERVAL := 0.1

## Uses local weather for illumination, reflections, wind chop and rain ripples.
@export var enabled := true
## Use a specific sky rig in this World3D. Empty finds the active rig automatically.
@export var sky_rig: DynamicSky
## Terrain, river, or waterfall to drive. Empty uses the parent node.
@export var water: Node3D

var _sky: DynamicSky
var _target: Node3D
var _elapsed := UPDATE_INTERVAL
var _weather_applied := false


func _process(delta: float) -> void:
	_elapsed += delta
	if _elapsed < UPDATE_INTERVAL:
		return
	_elapsed = 0.0
	var target := water if is_instance_valid(water) else get_parent_node_3d()
	if target != null and (not target.is_inside_tree() or target.get_world_3d() != get_world_3d()):
		target = null
	if target is Terrain and not target.get_water_enabled():
		target = null
	var sky := Lighting.resolve_sky(self, sky_rig, _sky) if enabled and target != null else null
	if _target != target or sky == null:
		_clear_weather()
	_target = target
	_sky = sky
	if _target == null or _sky == null:
		return

	var sample_point := _target.global_position
	var camera := Lighting.observer_camera(self)
	if _target is Terrain and camera != null:
		var surface_point := _target.to_local(camera.global_position)
		surface_point.y = _target.get_water_level()
		sample_point = _target.to_global(surface_point)
	elif _target is River:
		var reference := camera.global_position if camera != null else sample_point
		sample_point = _target.sample_course(reference).get(&"position", sample_point)
	elif _target is Path3D and _target.curve != null and camera != null:
		sample_point = _target.to_global(_target.curve.get_closest_point(_target.to_local(camera.global_position)))
	var state := _sky.get_weather_at(sample_point)
	var rain := clampf(float(state.get(&"rain", 0.0)), 0.0, 1.0)
	var wind := _sky.get_wind_at(sample_point)
	var lighting := Lighting.sample_lighting(_sky, camera, state)
	_apply_weather(_target, rain, wind, lighting)
	_weather_applied = true


func _exit_tree() -> void:
	_clear_weather()


func _clear_weather() -> void:
	if _weather_applied and is_instance_valid(_target):
		_apply_weather(_target, 0.0, Vector3.ZERO, {})
	_weather_applied = false


func _apply_weather(target: Node3D, rain: float, wind: Vector3, lighting: Dictionary) -> void:
	var active := not lighting.is_empty()
	var direction: Vector3 = lighting.get(&"key_direction", Vector3.ZERO)
	var radiance: Color = lighting.get(&"key_radiance", Color.BLACK)
	var tint: Color = lighting.get(&"water_tint", Color.WHITE)
	if target is Terrain:
		target.set_water_weather_rain(rain)
		target.set_water_weather_tint(tint)
		target.set_water_solar_light(direction, radiance)
		target.set_water_reflection_key(direction, radiance)
		target.set_water_reflection_sky(
			lighting.get(&"reflection_top", Color.BLACK), lighting.get(&"reflection_horizon", Color.BLACK),
			lighting.get(&"reflection_lower", Color.BLACK),
		)
		if target.has_method(&"set_water_weather_wind"):
			target.call(&"set_water_weather_wind", wind)
		return
	var river := target as River
	if river == null and target.has_method(&"get_river_surface"):
		river = target.call(&"get_river_surface") as River
	if river != null:
		if not active and river.has_method(&"clear_surface_weather_override"):
			river.call(&"clear_surface_weather_override")
		else:
			river.set_surface_weather(tint, rain, direction, radiance)
			if river.has_method(&"set_surface_weather_wind"):
				river.call(&"set_surface_weather_wind", wind)
	var effect: Color = lighting.get(&"effect_light", Color.WHITE)
	var light := Vector3(effect.r, effect.g, effect.b).clamp(Vector3.ZERO, Vector3(2.0, 2.0, 2.0))
	_apply_effect_weather(target, rain if active else -1.0, wind, direction, _rgb(radiance), _rgb(tint), light)


func _effect_shader(surface: GeometryInstance3D) -> Shader:
	var material := surface.material_override as ShaderMaterial
	if material != null:
		return material.shader
	var particles := surface as GPUParticles3D
	if particles != null:
		for i in particles.draw_passes:
			var mesh := particles.get_draw_pass_mesh(i)
			if mesh != null and mesh.get_surface_count() > 0:
				material = mesh.surface_get_material(0) as ShaderMaterial
				if material != null:
					return material.shader
	return null


func _apply_effect_weather(target: Node, rain: float, wind: Vector3, direction: Vector3, radiance: Vector3, tint: Vector3, light: Vector3) -> void:
	if target is GeometryInstance3D:
		var shader := _effect_shader(target)
		if shader != null:
			var shader_name := StringName(shader.resource_path.get_file())
			if shader_name == &"river_surface.gdshader":
				_set_effect_parameter(target, &"water_weather_rain", rain)
				_set_effect_parameter(target, &"water_weather_sun", direction)
				_set_effect_parameter(target, &"water_weather_sun_radiance", radiance)
				_set_effect_parameter(target, &"water_weather_local_tint", tint)
				_set_effect_parameter(target, &"water_weather_local_wind", wind)
			elif shader_name in EFFECT_SHADERS or shader.resource_name == NATIVE_EFFECT_SHADER:
				_set_effect_parameter(target, &"crimson_water_effect_light", light)
	for child in target.get_children(true):
		_apply_effect_weather(child, rain, wind, direction, radiance, tint, light)


func _set_effect_parameter(surface: GeometryInstance3D, parameter: StringName, value: Variant) -> void:
	# Live weather values belong to the render instance, outside PackedScene storage.
	RenderingServer.instance_geometry_set_shader_parameter(surface.get_instance(), parameter, value)


func _rgb(color: Color) -> Vector3:
	return Vector3(color.r, color.g, color.b)
