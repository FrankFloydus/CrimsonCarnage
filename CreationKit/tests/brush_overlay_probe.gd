extends "../bridge/region_preview.gd"

# Use the installed editor executable in game mode with a renderer and a fresh,
# absolute session directory. This probe sends no strokes or publication commands.
var _probe_level: String
const TARGET := "layer_1"

var _hud: Variant
var _last_panel := Rect2i()
var _failed := false
var _center: Vector2
var _record: FileAccess
var _scene_hash: String


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() not in [2, 3] or args[1].get_base_dir() != "res://scenes/levels" or not args[1].ends_with(".tscn") or not FileAccess.file_exists(args[1]) or (args.size() == 3 and args[2] != "scene") \
			or not args[0].is_absolute_path() or not DirAccess.dir_exists_absolute(args[0]):
		printerr("Usage: brush_overlay_probe.gd -- <empty absolute session directory> res://scenes/levels/<world>.tscn scene")
		quit(2)
		return
	for path in DirAccess.get_files_at(args[0]):
		if path != "preview_environment.json":
			printerr("Use a fresh session directory. Found ", path)
			quit(2)
			return
	if Engine.is_editor_hint() or DisplayServer.get_name() == "headless":
		printerr("Use game mode with a render window.")
		quit(2)
		return
	_probe_level = args[1]
	_scene_hash = FileAccess.get_sha256(_probe_level)
	super()
	if not is_instance_valid(_authoring) or not is_instance_valid(_camera):
		quit(3)
		return
	# Keep physical mouse movement out of the screenshots. Synthetic events
	# still go through the same authoring and camera handlers as the Kit.
	root.window_input.disconnect(_preview_input)
	root.mouse_exited.disconnect(_authoring.cancel_stroke)
	_record = FileAccess.open(_directory.path_join("overlay.txt"), FileAccess.WRITE)
	if not _record or not _focus_scene_cell(Vector2(-62.5, -62.5)).ok:
		printerr("Cannot open the VeyrTest probe cell.")
		quit(3)
		return
	_place_scene_camera(_navigation.pivot(), 48.0, Vector3(0, 0.8, 0.6))
	_exercise.call_deferred()


func _poll() -> void:
	# A test process must never consume requests from the interactive editor.
	_navigation.keep_above_ground()
	_update_streaming_focus()


func _check(ok: bool, label: String) -> void:
	_record.store_line(("PASS " if ok else "FAIL ") + label)
	_record.flush()
	if not ok:
		_failed = true
		push_error(label)


func _move(point: Vector2, shift := false) -> void:
	var motion := InputEventMouseMotion.new()
	motion.position = point
	motion.shift_pressed = shift
	_preview_input(motion)


func _key(code: Key, down: bool) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = down
	event.shift_pressed = code == KEY_SHIFT and down
	_preview_input(event)


func _wheel(strength: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = _center
	event.button_index = MOUSE_BUTTON_WHEEL_UP
	event.factor = 1.0
	event.shift_pressed = not strength
	event.ctrl_pressed = strength
	event.pressed = true
	_preview_input(event)
	event.pressed = false
	_preview_input(event)


func _navigate(start: bool) -> void:
	var event := InputEventMouseButton.new()
	event.position = _center
	event.button_index = MOUSE_BUTTON_RIGHT
	event.pressed = start
	_preview_input(event)


func _frame() -> Image:
	await process_frame
	await RenderingServer.frame_post_draw
	return root.get_texture().get_image()


func _save(image: Image, label: String, area: Rect2i) -> void:
	var bounds := Rect2i(Vector2i.ZERO, image.get_size())
	var crop := area.intersection(bounds)
	_check(crop.has_area() and image.get_region(crop).save_png(_directory.path_join(label + ".png")) == OK,
			"Screenshot " + label)


func _differences(image: Image, other: Image, area: Rect2i) -> int:
	# Count substantial pixel changes, ignoring the small temporal dither
	# of the live world behind the translucent overlay.
	if other == null or other.get_size() != image.get_size():
		return 0
	var region := area.intersection(Rect2i(Vector2i.ZERO, image.get_size()))
	var changed := 0
	for y in range(region.position.y, region.end.y):
		for x in range(region.position.x, region.end.x):
			var delta := image.get_pixel(x, y) - other.get_pixel(x, y)
			if maxf(absf(delta.r), maxf(absf(delta.g), absf(delta.b))) > 0.14:
				changed += 1
	return changed


func _capture(label: String, visible: bool, reference: Image = null) -> Image:
	var pic := await _frame()
	var panel: Rect2 = _hud.panel_rect
	var layer: Rect2 = _hud.layer_rect
	var viewport := Rect2(Vector2.ZERO, Vector2(pic.get_size()))
	_record.store_line("%s mode=%s paint=%s tool=%s hint=%s panel=%s layer=%s material=%s" % [
			label, _hud.mode, _hud.paint, _hud.tool, _hud.hint, panel, layer, _hud.material_name])
	_check(panel.has_area() == visible, label + " panel visibility")
	_check(not layer.has_area() or (visible and viewport.encloses(layer)), label + " layer bounds")
	if panel.has_area():
		_check(viewport.encloses(panel), label + " panel within render view")
		_last_panel = Rect2i(panel.grow(10.0))
		if reference != null:
			var count := _differences(pic, reference, Rect2i(panel))
			_check(count > 10, "%s has %d changed pixels vs. hidden" % [label, count])
		if layer.has_area() and not panel.encloses(layer):
			_save(pic, label + "_layer", Rect2i(layer.grow(6.0)))
	var crop := _last_panel if _last_panel.has_area() else Rect2i(Vector2i(_center) - Vector2i(220, 110), Vector2i(440, 220))
	_save(pic, label, crop)
	if label in ["02_compact", "08_tab_paint", "11_edge", "12_navigation", "13_radial"]:
		_save(pic, label + "_view", Rect2i(Vector2i.ZERO, pic.get_size()))
	return pic


func _mode(mode: String) -> void:
	_authoring.set_overlay_mode(mode)
	_move(_center)
	_check(_hud.mode == mode, "Selected " + mode)


func _transient(strength: bool, label: String) -> void:
	var field := "strength" if strength else "radius"
	var initial: float = _authoring.landscape_state()[field]
	_wheel(strength)
	var shot := await _capture(label, true)
	var current: float = _authoring.landscape_state()[field]
	_check(current > initial and _hud.hint == field, "%s adjustment %.2f to %.2f" % [field, initial, current])
	# Do not move the cursor or request another draw. The normal preview
	# frame callback must clear the hint even with the mouse stationary.
	await create_timer(1.10).timeout
	var gone := await _capture(label + "_expired", false)
	var count := _differences(shot, gone, _last_panel)
	_check(count > 10, "%s transient cleared from %d pixels" % [field, count])


func _exercise() -> void:
	for tick in 16:
		await RenderingServer.frame_post_draw
	_center = root.get_visible_rect().get_center()
	var result := _authoring.sculpt({"command": "brush", "enabled": true, "height_tool": "raise",
			"paint_tool": "paint", "radius": 8.0, "strength": 0.3, "falloff": 0.5,
			"paint_latched": false, "show_radius": true, "target": TARGET})
	if not result.ok:
		_check(false, "VeyrTest brush setup failed " + str(result))
		quit(4)
		return
	_hud = _authoring.get(&"_overlay")
	if _hud == null:
		_check(false, "Missing brush overlay")
		quit(5)
		return
	_mode("off")
	var background := await _capture("01_off", false)
	_mode("compact")
	await _capture("02_compact", true, background)
	_check(not _hud.paint and _hud.tool == "raise", "Sculpt uses Raise")
	var compact: Rect2 = _hud.panel_rect
	_mode("full")
	await _capture("03_full", true, background)
	_check(_hud.panel_rect.size.y > compact.size.y, "Full adds details beyond Compact")
	_key(KEY_SHIFT, true)
	_move(_center, true)
	await _capture("04_shift_lower", true, background)
	_check(_hud.tool == "lower", "Shift inverts Raise to Lower")
	var shift_started: int = _hud.last_change_ms
	_move(_center + Vector2.RIGHT, true)
	await _frame()
	_check(_hud.last_change_ms == shift_started, "Shift motion does not restart the transient")
	_key(KEY_SHIFT, false)
	_move(_center)
	_mode("minimal")
	await create_timer(1.10).timeout
	await _capture("05_minimal_idle", false)
	await _transient(false, "06_minimal_radius")
	await _transient(true, "07_minimal_strength")
	_mode("full")
	_key(KEY_TAB, true)
	await _capture("08_tab_paint", true, background)
	_check(_authoring.landscape_state().paint_temporary and _hud.paint and _hud.tool == "paint",
			"Tab hold uses Paint")
	_check(_hud.thumbnail is Texture2D and _hud.thumbnail.get_width() > 0 and not _hud.material_name.is_empty(),
			"Selected layer has a material name and image")
	await create_timer(0.35).timeout
	_key(KEY_TAB, false)
	await _capture("09_tab_released", true, background)
	_check(not _authoring.landscape_state().paint_active and not _hud.paint, "Releasing held Tab restores Sculpt")
	_key(KEY_TAB, true)
	_key(KEY_TAB, false)
	_key(KEY_SHIFT, true)
	_move(_center, true)
	await _capture("10_shift_erase", true, background)
	_check(_authoring.landscape_state().paint_latched and _hud.paint and _hud.tool == "erase",
			"Tap Tab latches Paint and Shift previews Erase")
	_key(KEY_SHIFT, false)
	_move(root.get_visible_rect().end - Vector2(3, 3))
	await _capture("11_edge", true, background)
	_check(_hud.tool == "paint", "Releasing Shift restores Paint at viewport edge")
	_move(_center)
	await _frame()
	_last_panel = Rect2i(_hud.panel_rect.grow(10.0))
	_navigate(true)
	await _capture("12_navigation", false)
	_check(Input.mouse_mode == Input.MOUSE_MODE_CAPTURED, "Right-drag belongs to camera navigation")
	_navigate(false)
	_move(_center)
	await _frame()
	_check(_hud.panel_rect.has_area(), "Brush returns after navigation")
	_key(KEY_V, true)
	await _capture("13_radial", false)
	_key(KEY_V, false)
	_mode("compact")
	await _capture("14_compact_paint", true, background)
	_check(_hud.paint and _hud.thumbnail is Texture2D, "Compact paint thumbnail")
	_mode("minimal")
	_key(KEY_SHIFT, true)
	_move(_center, true)
	await _capture("15_minimal_tool", true, background)
	_check(_hud.hint == "tool" and _hud.thumbnail is Texture2D, "Minimal tool change with thumbnail")
	_key(KEY_SHIFT, false)
	_mode("off")
	_wheel(true)
	await _capture("16_off_adjustment", false)
	_mode("minimal")
	var step := InputEventKey.new()
	step.keycode = KEY_BRACKETRIGHT
	step.pressed = true
	step.shift_pressed = true
	step.ctrl_pressed = true
	_preview_input(step)
	await _capture("17_falloff", true)
	_check(_hud.hint == "falloff" and is_equal_approx(_authoring.landscape_state().falloff, 0.55),
			"Ctrl+Shift+bracket shows falloff")
	_mode("compact")
	_check(_authoring.sculpt({"command": "brush", "show_radius": false}).ok, "Hide outline")
	_move(_center)
	await _capture("18_without_outline", true, background)
	_check(_authoring.sculpt({"command": "brush", "enabled": false}).ok, "Turn off Landscape")
	await _capture("19_landscape_off", false)
	_finish_probe()


func _finish_probe() -> void:
	_release_input()
	var final := _authoring.sculpt({"command": "status"})
	_check(final.ok and not final.dirty and not final.active and not final.can_undo,
			"Brush feedback left the terrain session clean")
	_check(FileAccess.get_sha256(_probe_level) == _scene_hash, "Level scene unchanged")
	var result := "Brush overlay " + ("FAIL" if _failed else "PASS")
	_record.store_line(result)
	_record.close()
	print(result, " — ", _directory)
	quit(1 if _failed else 0)
