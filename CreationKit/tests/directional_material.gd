extends SceneTree

const Finish := preload("res://scripts/world/directional_material.gd")
const Models := preload("res://scripts/world/region_generated_objects.gd")
const POWDER := "res://world/materials/landscape/snow_and_frozen_marsh/powder_snow/powder_snow.tres"

var failed := false


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		failed = true
		push_error(message)


func _run() -> void:
	var surface := StandardMaterial3D.new()
	surface.albedo_color = Color(0.01, 0.9, 0.01)
	surface.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_GREEN
	var settings := {"texture_set": surface, "profile": "snow", "coverage": 1.0, "variation": 0.0}
	var original := WeatherMaterial3D.new()
	original.albedo_color = Color(0.9, 0.01, 0.01)
	var mesh := BoxMesh.new()
	mesh.material = original
	var preset := Finish.generate({"texture_set": POWDER})
	_check(preset != null and preset.normal_texture != null and preset.albedo_texture != null, "Missing Material maps")
	_check(load("res://world/materials/mountains/snow_profiles/rock_snow.tres") is SnowProjection, "Legacy projection failed")
	for profile in Finish.PROFILES:
		var variant := Finish.generate({"profile": profile, "texture_set": surface}, 1)
		_check(is_equal_approx(variant.coverage, 0.65) and variant.direction.is_normalized(), "Invalid profile " + profile)
	var saved_path := "user://directional_probe_%s.tres" % OS.get_process_id()
	var stored := Finish.generate(settings)
	_check(ResourceSaver.save(stored, saved_path) == OK, "Could not save projection")
	var loaded := ResourceLoader.load(saved_path, "", ResourceLoader.CACHE_MODE_IGNORE) as DirectionalMaterial
	_check(loaded != null and loaded.albedo_color.is_equal_approx(surface.albedo_color)
			and loaded.get_meta(&"_directional_roughness_channel", -1) == 1, "Projection did not round-trip")
	DirAccess.remove_absolute(ProjectSettings.globalize_path(saved_path))
	var model := Models.Model.new(mesh, [settings, 2])
	var coated: Mesh = model.parts[0].mesh
	var material := coated.surface_get_material(0) as WeatherMaterial3D
	_check(material != null and material.authored_snow_projection is DirectionalMaterial and material.weather_enabled, "Coating missing")
	_check(mesh.material == original and original.authored_snow_projection == null, "Source mutated")
	var sky := (load("res://addons/dynamic_sky/dynamic_sky.tscn") as PackedScene).instantiate() as DynamicSky
	_check(sky.material_weather_settings.enabled and sky.material_weather_settings.maximum_wetness == 1.0, "Wetness disabled in shared settings")
	if not "--render" in OS.get_cmdline_user_args():
		sky.free()
	else:
		var camera := Camera3D.new()
		camera.projection = Camera3D.PROJECTION_ORTHOGONAL
		camera.keep_aspect = Camera3D.KEEP_WIDTH
		camera.size = 3.0
		camera.position = Vector3(0, 4, 0)
		camera.rotation.x = -PI / 2
		root.add_child(camera)
		var level := Node3D.new()
		root.add_child(level)
		sky.time_of_day = 12.0
		var weather := "rain" if "--rain" in OS.get_cmdline_user_args() else "blizzard"
		if "--dust" in OS.get_cmdline_user_args():
			weather = "sandstorm"
		var channel := {"rain": "rain", "blizzard": "snow", "sandstorm": "dust"}
		var component := {"rain": 3, "blizzard": 1, "sandstorm": 2}
		sky.start_weather = load("res://addons/dynamic_sky/presets/%s.tres" % weather)
		sky.material_weather_settings.startup_coating_mode = 0
		level.add_child(sky)
		for index in 2:
			var batch := MultiMeshInstance3D.new()
			batch.set_meta(&"_crimson_directional_batch", true)
			batch.multimesh = MultiMesh.new()
			batch.multimesh.transform_format = MultiMesh.TRANSFORM_3D
			batch.multimesh.mesh = coated if index == 0 else mesh
			batch.multimesh.instance_count = 1
			batch.multimesh.set_instance_transform(0, Transform3D(Basis.IDENTITY, Vector3(-0.75 + index * 1.5, 0, 0)))
			level.add_child(batch)
		for frame in 24:
			await RenderingServer.frame_post_draw
		var view: Dictionary = sky.get("_view_weather")
		print("Weather ", weather, " rain=", view.get("rain"), " snow=", view.get("snow"))
		_check(float(view.get(channel[weather], 0.0)) > 0.0, "Test weather inactive")
		if weather == "rain":
			var drops := sky.get_node("Precipitation/Rain") as GPUParticles3D
			var contacts := sky.get_node("Precipitation/RainSplashes") as GPUParticles3D
			var field := sky.get_node("Precipitation/CollisionField") as GPUParticlesCollisionHeightField3D
			print("Contact field ", field.visible, " target ", drops.sub_emitter, " active ", contacts.visible, " ratio ", contacts.amount_ratio)
			_check(field.visible and drops.emitting and drops.get_node_or_null(drops.sub_emitter) == contacts
					and contacts.visible and contacts.amount_ratio > 0 and contacts.draw_pass_1 != null, "Rain impact path inactive")
		for node in level.get_children():
			if node is MultiMeshInstance3D:
				var state: Variant = node.get_instance_shader_parameter(&"dynamic_sky_weather")
				_check(state is Vector4 and state[component[weather]] > 0 and (weather != "rain" or state.x > 0.0),
						"Unexpected coating under %s: %s" % [weather, state])
		var image := root.get_texture().get_image()
		var left := image.get_pixel(image.get_width() / 4, image.get_height() / 2)
		var right := image.get_pixel(image.get_width() * 3 / 4, image.get_height() / 2)
		print("Projected and base pixels ", left, " ", right)
		_check(left.g > left.r and right.r > right.g, "Expected green coating and red uncoated surface")
		var preview := preload("../bridge/world_weather_preview.gd").new()
		preview.prepare(level, sky, {})
		_check(preview.apply({"weather_effects": false}).ok, "Could not disable weather")
		for frame in 4:
			await RenderingServer.frame_post_draw
		image = root.get_texture().get_image()
		left = image.get_pixel(image.get_width() / 4, image.get_height() / 2)
		right = image.get_pixel(image.get_width() * 3 / 4, image.get_height() / 2)
		_check(left.g > left.r and right.r > right.g, "Disabling weather removed the permanent projection")
		level.free()
		camera.free()
	if not failed:
		print("Directional material PASS")
	quit(1 if failed else 0)
