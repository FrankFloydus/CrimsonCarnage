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
	if not _inspect_asset(_kind,asset,true).ok:
		quit(1)
		return
	var request := {"slot":".:0","path":asset,"revision":_material_state.revision,"layer":0,
			"view":"mask","brush":{"tool":"paint","radius":0.04,"strength":0.85,"falloff":0.5},
			"stack":{"resolution":256,"mode":"masks","layers":[{"material":"res://materials/coatings/snow.tres",
			"coverage":0.0,"activation":"permanent"}]}}
	if not _stack_preview(request).ok:
		quit(1)
		return
	for i in 12:
		await RenderingServer.frame_post_draw
	var clean := root.get_texture().get_image()
	var timings := []
	var origin := root.get_visible_rect().get_center()
	for i in 9:
		var button := InputEventMouseButton.new()
		button.button_index = MOUSE_BUTTON_LEFT
		button.position = origin + Vector2(-14,i*2)
		button.pressed = true
		var message := {}
		var receive := func(_file,payload): message.merge(payload)
		var start := Time.get_ticks_usec()
		_brush.input(button,receive)
		for j in 14:
			var move := InputEventMouseMotion.new()
			move.button_mask = MOUSE_BUTTON_MASK_LEFT
			move.position = button.position + Vector2(j*2,0)
			_brush.input(move,receive)
		button.pressed = false
		_brush.input(button,receive)
		if not message.has("strokes"):
			push_error("Missing stroke")
			quit(1)
			return
		request.stack.layers[0].strokes = message.strokes
		if not message.get("live",false) and not _stack_preview(request).ok:
			quit(1)
			return
		await RenderingServer.frame_post_draw
		if i > 0:
			timings.append((Time.get_ticks_usec()-start)*0.001)
	timings.sort()
	print("Stroke to frame ms ",timings," median ",(timings[3]+timings[4])/2," p95 ",timings.back())
	for i in 3:
		await RenderingServer.frame_post_draw
	var painted := root.get_texture().get_image()
	var changed := 0
	for x in range(400,560):
		for y in range(200,340):
			if painted.get_pixel(x,y).get_luminance() - clean.get_pixel(x,y).get_luminance() > 0.1:
				changed += 1
	print("Live paint pixels ", changed)
	if changed < 50 or not _controls(origin):
		quit(1)
		return
	var actual: PackedByteArray = _brush._painter.pixels.duplicate()
	var replay := _stack_preview(JSON.parse_string(JSON.stringify(request)))
	if not replay.ok or actual != _brush._painter.pixels:
		push_error(replay.get("error","Stroke replay differs from live painting."))
		quit(1)
		return
	print("Live paint and alpha replay PASS")
	quit()


func _controls(origin: Vector2) -> bool:
	var state := {}
	var receive := func(file,payload): state[file] = payload
	var wheel := InputEventMouseButton.new()
	wheel.button_index = MOUSE_BUTTON_WHEEL_UP
	wheel.pressed = true
	for modifiers in [[true,false],[false,true],[true,true]]:
		wheel.shift_pressed = modifiers[0]
		wheel.ctrl_pressed = modifiers[1]
		if not _brush.input(wheel,receive):
			return false
	var settings: Dictionary = state["brush_input.json"].brush.duplicate()
	if not is_equal_approx(settings.radius,0.05) or not is_equal_approx(settings.strength,0.9) or not is_equal_approx(settings.falloff,0.55):
		return false
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_LEFT
	button.shift_pressed = true
	button.position = origin
	for alpha in ["sponge","powder","bristles","lichen"]:
		settings.alpha = alpha
		settings.tool = "erase" if alpha == "powder" else "paint"
		_brush.configure(settings)
		button.pressed = true
		_brush.input(button,receive)
		button.pressed = false
		_brush.input(button,receive)
		var stroke: Dictionary = state["stack_paint.json"].strokes.back()
		if stroke.alpha != alpha or stroke.tool == settings.tool:
			return false
	return true
