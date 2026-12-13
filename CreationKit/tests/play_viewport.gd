extends "../bridge/region_preview.gd"

# Use the same private session and opening cell as lod_preview_probe.gd.
func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or FileAccess.file_exists(args[0].path_join("ready.json")):
		quit(2)
		return
	super()
	if not is_instance_valid(_cell_world):
		quit(3)
		return
	_exercise.call_deferred()


func _click(drag: bool, ctrl: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = root.get_visible_rect().get_center()
	event.button_index = MOUSE_BUTTON_RIGHT
	event.button_mask = MOUSE_BUTTON_MASK_RIGHT
	event.ctrl_pressed = ctrl
	event.pressed = true
	_preview_input(event)
	if drag:
		var motion := InputEventMouseMotion.new()
		motion.relative = Vector2(32, 0)
		motion.position = event.position + motion.relative
		motion.button_mask = MOUSE_BUTTON_MASK_RIGHT
		_preview_input(motion)
	var release := event.duplicate() as InputEventMouseButton
	release.pressed = false
	release.button_mask = 0
	_preview_input(release)


func _exercise() -> void:
	for frame in 30:
		await process_frame
	var pose := _camera.global_transform
	_click(false, false)
	if _play_sequence != 1 or pose != _camera.global_transform:
		printerr("Short click failed or moved camera")
		quit(4)
		return
	_click(false, true)
	_click(true, false)
	if _play_sequence != 1 or pose == _camera.global_transform:
		printerr("Navigation or modified click failed")
		quit(5)
		return
	var before := _camera.global_transform
	for visible in [true, false, true]:
		var request := {"id": _last_request + 1, "action": "visibility", "visible": visible}
		_write("request.json", request)
		_poll()
		if RenderingServer.is_render_loop_enabled() != visible:
			quit(6)
			return
		await create_timer(3.0).timeout
		if before != _camera.global_transform:
			quit(7)
			return
		print("Render enabled ", visible, " frames ", Engine.get_frames_drawn())
	print("Play viewport PASS")
	quit()
