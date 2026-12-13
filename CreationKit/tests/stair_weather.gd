extends SceneTree


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var level := Node3D.new()
	var stair := preload("res://models/environment/caves/rock_hugging_stair.tscn").instantiate()
	level.add_child(stair)
	var stone := stair.get_node("DressedStone") as MeshInstance3D
	var camera := Camera3D.new()
	level.add_child(camera)
	camera.look_at_from_position(Vector3(5, 6, 8), Vector3(0, -1.5, 0))
	var sky := preload("res://addons/dynamic_sky/dynamic_sky.tscn").instantiate() as DynamicSky
	sky.day_length_seconds = 0.0
	sky.time_of_day = 12.0
	sky.material_weather_settings.simulate_material_changes = false
	sky.start_weather = preload("res://addons/dynamic_sky/presets/clear.tres")
	level.add_child(sky)
	root.add_child(level)
	var mat := stone.get_active_material(0) as ShaderMaterial
	print("Stair shader ", mat.shader.resource_path if mat else stone.get_active_material(0))
	var ok := true
	for preset in ["clear", "sandstorm", "blizzard", "clear"]:
		sky.set_weather(load("res://addons/dynamic_sky/presets/%s.tres" % preset))
		for i in 16:
			await RenderingServer.frame_post_draw
		var state: Variant = stone.get_instance_shader_parameter(&"dynamic_sky_weather")
		print("Stair ", preset, " ", state)
		if "--capture" in OS.get_cmdline_user_args():
			root.get_texture().get_image().save_png(OS.get_environment("TEMP").path_join("stair_%s.png" % preset))
		if state is not Vector4:
			ok = false
		elif preset == "clear":
			ok = ok and state.y == 0.0 and state.z == 0.0
		elif preset == "sandstorm":
			ok = ok and state.z > 0.0 and state.y == 0.0
		else:
			ok = ok and state.y > 0.0 and state.z == 0.0
	level.free()
	print("Stair weather ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)
