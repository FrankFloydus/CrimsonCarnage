extends "../bridge/generator_preview.gd"

func _run() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	_kind = "model"
	if not _create_preview():
		quit(1)
		return
	var asset := "res://models/environment/mountains/horn_1.tscn"
	if not FileAccess.file_exists(asset):
		asset = "res://models/environment/mountains/mountain_horn_1.tscn"
	_environment.apply({"time_minutes":897})
	var opened := _inspect_asset(_kind,asset,true)
	if not opened.ok:
		push_error(opened.error)
		quit(1)
		return
	var request := {"slot":".:0","path":asset,"revision":_material_state.revision,"layer":0,
			"stack":{"resolution":256,"mode":"masks","layers":[{"material":"res://materials/coatings/snow.tres",
			"height_min":0.55,"slope":65.0,"activation":"permanent"}]}}
	if not _stack_preview(request).ok:
		quit(1)
		return
	var camera := _camera.transform
	var frames := []
	var valid := true
	var model := _model
	for lighting in ["weather","studio","weather","studio","weather"]:
		var result := _environment.apply({"lighting":lighting,"time_minutes":897,"studio_azimuth":34,"studio_elevation":23})
		for i in 16:
			await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		valid = valid and result.ok and model == _model and _model.is_visible_in_tree() and _camera.transform == camera
		valid = valid and (_camera.environment != null) == (lighting == "studio") and _environment.sky.is_inside_tree()
		if "--capture" in OS.get_cmdline_user_args():
			img.save_png("user://light_cycle_%d.png" % frames.size())
		frames.append(img)
	# Compare the central region including the snow line, allowing for temporal noise.
	for i in [1,2,4]:
		var difference := 0.0
		var samples := 0
		for x in range(root.size.x * 2 / 5,root.size.x * 3 / 5,2):
			for y in range(root.size.y * 2 / 5,root.size.y * 3 / 5,2):
				difference += absf(frames[0].get_pixel(x,y).get_luminance() - frames[i].get_pixel(x,y).get_luminance())
				samples += 1
		difference /= samples
		print("Lighting change ",i," mean difference ",difference)
		valid = valid and (difference > 0.05 if i == 1 else difference < 0.035)
	_environment.cleanup()
	print("Model lighting cycle ", "PASS" if valid else "FAIL")
	quit(0 if valid else 1)
