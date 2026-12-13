extends RefCounted
## Resolves the local sky and its linear lighting inputs for water effects and reflection updates.


static func resolve_sky(context: Node3D, explicit: DynamicSky, cached: DynamicSky) -> DynamicSky:
	if not is_instance_valid(context) or not context.is_inside_tree():
		return null
	var sky := SkyWindSourceNative.resolve(
		context, explicit if is_instance_valid(explicit) else null, cached if is_instance_valid(cached) else null,
	) as DynamicSky
	if sky != null or is_instance_valid(explicit) or not Engine.is_editor_hint():
		return sky
	var root := EditorInterface.get_edited_scene_root()
	if root == null or (root != context and not root.is_ancestor_of(context)):
		return null
	var world := context.get_world_3d()
	if root is DynamicSky and _in_world(root, world):
		return root as DynamicSky
	for node in root.find_children("*", "SkyRigNative", true, false):
		if node is DynamicSky and _in_world(node, world):
			return node as DynamicSky
	return null


static func observer_camera(context: Node3D) -> Camera3D:
	var world := context.get_world_3d()
	if Engine.is_editor_hint():
		var editor_viewport := EditorInterface.get_editor_viewport_3d()
		if editor_viewport != null:
			var editor_camera := editor_viewport.get_camera_3d()
			if editor_camera != null and _in_world(editor_camera, world):
				return editor_camera
	var camera := context.get_viewport().get_camera_3d()
	return camera if camera != null and _in_world(camera, world) else null


static func sample_lighting(
	sky: DynamicSky, camera: Camera3D, weather: Dictionary,
) -> Dictionary[StringName, Variant]:
	var sun := sky.get_node_or_null(^"Sun") as DirectionalLight3D
	var moon := sky.get_node_or_null(^"Moon") as DirectionalLight3D
	var sun_radiance := _light_radiance(sun)
	var moon_radiance := _light_radiance(moon)
	var key := sun if sun_radiance.get_luminance() >= moon_radiance.get_luminance() else moon
	var key_radiance := sun_radiance if key == sun else moon_radiance
	var key_direction := key.global_basis.z.normalized() if key != null and key_radiance.get_luminance() > 0.0 else Vector3.ZERO
	var environment := _active_environment(sky, camera)
	var elevation := sky.get_sun_direction().y
	var daylight := smoothstep(-0.15, 0.27, elevation)
	var clear_sky := sky.get_cloud_mode() == DynamicSky.CloudMode.CLEAR
	var space := sky.is_space_mode()
	var cloud_coverage := 0.0 if clear_sky or space else clampf(float(weather.get(&"cloud_coverage", 0.0)), 0.0, 1.0)
	var overcast := smoothstep(0.42, 0.97, cloud_coverage)
	var dust := 0.0 if space else clampf(float(weather.get(&"dust", 0.0)), 0.0, 1.0)
	var fog := 0.0 if space else clampf(float(weather.get(&"fog_amount", 0.0)), 0.0, 1.0)

	# The renderer owns the real sky reflection. The three colors below track sky
	# changes for the reflection probe cache and approximate sky fill for unshaded FX.
	var horizon_color := sky.night_fog_color.lerp(sky.day_fog_color, daylight) if environment == null else environment.fog_light_color
	var horizon := horizon_color.srgb_to_linear()
	var zenith := horizon.lerp(horizon * Color(0.72, 0.88, 1.15), daylight * (1.0 - overcast) * (1.0 - dust))
	var look := sky.look_settings
	if look != null:
		var clear_night := (1.0 - daylight) * (1.0 - smoothstep(0.28, 0.78, cloud_coverage)) * (1.0 - dust)
		var glow := clear_night * look.night_sky_glow * look.night_sky_glow_lighting
		horizon += look.night_sky_horizon.srgb_to_linear() * glow
		zenith += look.night_sky_zenith.srgb_to_linear() * glow
	var sky_energy := lerpf(0.035, 0.72, daylight) * lerpf(1.0, 0.55, overcast) * lerpf(1.0, 0.72, fog)
	if look != null:
		sky_energy *= look.skylight_energy * look.get_lighting_brightness(elevation, cloud_coverage)
	if space:
		sky_energy = 0.0
	var sky_fill := (horizon + zenith) * (0.5 * sky_energy)
	var ambient := _ambient_radiance(environment, sky_fill)
	var background_energy := 1.0 if environment == null else environment.background_energy_multiplier
	var lower := sky_fill * 0.42
	if look != null and look.override_lower_hemisphere:
		lower = look.lower_hemisphere_color.srgb_to_linear() * look.skylight_energy

	var sheet := sky.get_node_or_null(^"Lightning") as DirectionalLight3D
	var strike := sky.get_node_or_null(^"LightningStrikes/ImpactLight") as DirectionalLight3D
	var flash := _light_radiance(sheet) + _light_radiance(strike)
	var effect_light := ambient + (sun_radiance + moon_radiance + flash) * 0.60
	return {
		&"key_direction": key_direction,
		&"key_radiance": key_radiance,
		&"effect_light": effect_light,
		&"water_tint": _dust_tint(sky.dust_fog_color, dust),
		&"reflection_top": zenith * (sky_energy * background_energy),
		&"reflection_horizon": horizon * (sky_energy * background_energy),
		&"reflection_lower": lower * background_energy,
	}


static func _in_world(node: Node3D, world: World3D) -> bool:
	return node.is_inside_tree() and node.get_world_3d() == world


static func _active_environment(sky: DynamicSky, camera: Camera3D) -> Environment:
	var world := sky.get_world_3d()
	if is_instance_valid(camera) and _in_world(camera, world) and camera.environment != null:
		return camera.environment
	var rig_environment := sky.get_node_or_null(^"WorldEnvironment") as WorldEnvironment
	if rig_environment != null and rig_environment.environment != null:
		return rig_environment.environment
	return world.environment if world.environment != null else world.fallback_environment


static func _ambient_radiance(environment: Environment, sky_fill: Color) -> Color:
	if environment == null:
		return sky_fill
	var authored := environment.ambient_light_color.srgb_to_linear() * environment.ambient_light_energy
	match environment.ambient_light_source:
		Environment.AMBIENT_SOURCE_DISABLED:
			return Color.BLACK
		Environment.AMBIENT_SOURCE_COLOR:
			return authored
		Environment.AMBIENT_SOURCE_SKY:
			return authored.lerp(sky_fill * environment.background_energy_multiplier, environment.ambient_light_sky_contribution)
	match environment.background_mode:
		Environment.BG_SKY:
			return authored.lerp(sky_fill * environment.background_energy_multiplier, environment.ambient_light_sky_contribution)
		Environment.BG_COLOR:
			return environment.background_color.srgb_to_linear() * environment.background_energy_multiplier
		Environment.BG_CLEAR_COLOR:
			return RenderingServer.get_default_clear_color().srgb_to_linear() * environment.background_energy_multiplier
	return Color.BLACK


static func _light_radiance(light: DirectionalLight3D) -> Color:
	if not is_instance_valid(light) or not light.is_visible_in_tree() or light.light_energy <= 0.0:
		return Color.BLACK
	return light.light_color.srgb_to_linear() * light.light_energy


static func _dust_tint(color: Color, dust: float) -> Color:
	var scattering := color.srgb_to_linear()
	var peak := maxf(scattering.r, maxf(scattering.g, scattering.b))
	if peak <= 0.001:
		return Color.WHITE
	var hue := Color(scattering.r / peak, scattering.g / peak, scattering.b / peak, 1.0)
	return Color.WHITE.lerp(hue, 0.20 * smoothstep(0.12, 0.86, dust))
