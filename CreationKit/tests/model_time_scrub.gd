extends "../bridge/generator_preview.gd"

func _run() -> void:
	if not _create_preview():
		quit(1)
		return
	var initial := _environment.apply({"time_minutes":720,"manual_sun":true})
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_RIGHT
	button.pressed = true
	button.shift_pressed = true
	var motion := InputEventMouseMotion.new()
	motion.button_mask = MOUSE_BUTTON_MASK_RIGHT
	motion.relative = Vector2(360,0)
	motion.shift_pressed = true
	# Shift pressed during flight may not grab the right button.
	var valid: bool = initial.ok and not _environment.handle_input(button,true)
	valid = valid and not _environment.handle_input(motion,true) and _environment.time_minutes() == 720
	_preview_input(button)
	_preview_input(motion)
	for frame in 6:
		await RenderingServer.frame_post_draw
	var night := _environment.lighting_snapshot()
	print("Night ",night)
	valid = valid and night.time_minutes == 0 and not night.manual_sun and _lighting_input_dirty
	motion.shift_pressed = false
	_preview_input(motion)
	for frame in 6:
		await RenderingServer.frame_post_draw
	var day := _environment.lighting_snapshot()
	print("Noon ",day)
	valid = valid and day.time_minutes == 720 and day.sun_elevation > night.sun_elevation + 5.0
	button.pressed = false
	_preview_input(button)
	valid = valid and not _environment.handle_input(motion) and not _navigation.is_navigating()
	_environment.apply({"lighting":"studio","time_minutes":720})
	button.pressed = true
	_preview_input(button)
	var previous := _environment.lighting_snapshot()
	motion.relative = Vector2(80,0)
	_preview_input(motion)
	valid = valid and previous != _environment.lighting_snapshot() and _environment.time_minutes() == 720
	print("Time scrub ", "PASS" if valid else "FAIL")
	quit(0 if valid else 1)
