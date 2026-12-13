extends "smooth_preview_probe.gd"

# Run the real GPU preview in a fresh session with preview_environment.json
# {"cell":{"world_x":-60,"world_z":-60}}. All requests are drafts. No saves.
const RegionStore := preload("../bridge/region_store.gd")
const LEVEL := "res://scenes/levels/frontiera.tscn"
const REGIONS := "res://world/frontiera/regions.tscn"
const SANDSTONE := "res://materials/desert_red_sandstone.tres"
const AREA := "72950487-7fa6-4b9d-9433-8257b4240361/1"
const EDGE := Vector3(-60, 0, -60)

var _points := [[-82, -78], [-60, -78], [-60, -42], [-82, -42]]
var _revision := 0
var _sequence := 0
var _objects := {}


func _message(name: String) -> Dictionary:
	var path := _directory.path_join(name)
	if FileAccess.file_exists(path):
		var data: Variant = JSON.parse_string(FileAccess.get_file_as_string(path))
		if data is Dictionary:
			return data
	return {}


func _settle() -> void:
	var idle := 0
	for tick in 200:
		await process_frame
		idle = 0 if _region_edit.busy() else idle + 1
		if idle == 10:
			return
	_check(false, "Region overlay did not settle in 200 frames")


func _show(falloff: float, visible := true, colors := true, paint := false, selected := AREA, extra := []) -> bool:
	_revision += 1
	var id := _last_request + 1
	var record := {"id": AREA, "name": "Probe", "points": _points, "priority": 1,
			"falloff": falloff, "enabled": true, "color": "#00ff60"}
	_write("request.json", {"id": id, "action": "region_overlay", "level": LEVEL,
			"records": [record] + extra, "automatic": false, "selected": selected,
			"visible": visible, "colors": colors, "paint": paint, "preview_materials": false,
			"revision": _revision, "radius": 3.0})
	_poll()
	var response := _message("response.json")
	if int(response.get("id", -1)) != id or not response.get("ok", false):
		_check(false, "Region preview request failed: " + str(response))
		return false
	await _settle()
	return not _region_edit.busy()


func _picture(label: String) -> Image:
	await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	if not image or image.is_empty():
		_check(false, "No GPU capture for " + label)
		return null
	var format := image.get_format()
	var linear := format in [Image.FORMAT_RGBAH, Image.FORMAT_RGBH]
	if linear:
		image.linear_to_srgb()
	image.convert(Image.FORMAT_RGBA8)
	_check(image.save_png(_directory.path_join(label + ".png")) == OK, "Could not save " + label)
	print(label, " readback format=", format, " linear_to_srgb=", linear)
	await process_frame
	return image


func _screen(dx: float, dz: float) -> Vector2:
	var world := EDGE + Vector3(dx, 0, dz)
	world.y = _ground_height(world, 0.0)
	return _camera.unproject_position(world)


func _green_gain(image: Image, clean: Image, distance: float) -> float:
	# Project a strip parallel to the actual edge. Positive distances are outside.
	var total := 0.0
	for step in range(-32, 33):
		var pixel := Vector2i(_screen(distance, step * 0.25))
		if not Rect2i(Vector2i.ZERO, image.get_size()).has_point(pixel):
			_check(false, "Region sample outside the viewport")
			return 0.0
		var delta := image.get_pixelv(pixel) - clean.get_pixelv(pixel)
		total += delta.g - delta.r
	return total / 65.0


func _change(image: Image, clean: Image) -> float:
	var total := 0.0
	var samples := 0
	for y in range(0, clean.get_height(), 5):
		for x in range(0, clean.get_width(), 5):
			var delta := image.get_pixel(x, y) - clean.get_pixel(x, y)
			total += absf(delta.r) + absf(delta.g) + absf(delta.b)
			samples += 1
	return total / (samples * 3.0)


func _compare() -> void:
	var clean := await _picture("clean")
	if not clean or not await _show(0.0):
		return
	var hard := await _picture("visible_0m")
	if not hard or not await _show(15.0):
		return
	var soft := await _picture("visible_15m")
	if not soft:
		return
	var inside := _green_gain(hard, clean, -4.0)
	var outside := _green_gain(hard, clean, 2.0)
	var near := _green_gain(soft, clean, 2.0)
	var middle := _green_gain(soft, clean, 7.5)
	var far := _green_gain(soft, clean, 13.0)
	var beyond := _green_gain(soft, clean, 18.0)
	print("Green gain at 0 m inside/outside ", [inside, outside], " at 15 m 2/7.5/13/18 m ", [near, middle, far, beyond])
	_check(inside > 0.05 and absf(outside) < 0.02, "Hard edge is missing or leaks")
	_check(near > middle + 0.01 and middle > far + 0.01 and absf(beyond) < 0.02,
			"Expected a decreasing green gradient outside the boundary")
	for label: String in ["colors_off", "hidden"]:
		if not await _show(15.0, label != "hidden", label != "colors_off"):
			return
		var restored := await _picture(label)
		if not restored:
			return
		var diff := _change(restored, clean)
		print(label, " mean RGB difference ", diff)
		_check(diff < 0.005 and absf(_green_gain(restored, clean, -4.0)) < 0.02, "Residual overlay " + label)


func _generate(falloff: float) -> bool:
	var terrain := _cell_world.get_node("Terrain") as Terrain
	var records := [{"id": "rock", "points": _points, "falloff": falloff, "terrain_enabled": true,
			"textures": [{"material": SANDSTONE, "density": 100, "parent": -1}]}]
	var bounds := Rect2(Vector2(_cell_world.position.x, _cell_world.position.z), Vector2(_cell_world.get_world_size()))
	var result: Dictionary = ClassDB.class_call_static("StreamingWorld", "generate_region_textures", records,
			bounds, PackedFloat32Array([0, 0, 0, 0]), Vector2i(2, 2), Vector2i(501, 501))
	if not result.get("ok", false) or result.weights.size() != 1 or result.paths[0] != SANDSTONE:
		_check(false, result.get("error", "Expected one generated Texture Set"))
		return false
	var generated := Resource.new()
	generated.set_meta("materials", [load(SANDSTONE)])
	generated.set_meta("weights", result.weights)
	generated.set_meta("uv", result.uv)
	if not _valid_generated(generated) or not terrain.call("preview_generated_paint", generated):
		_check(false, "Cannot display a generated layer in the live render window")
		return false
	await _settle()
	return true


func _refresh_request(paths: Dictionary) -> Dictionary:
	var id := _last_request + 1
	_write("request.json", {"id": id, "action": "region_generated", "level": LEVEL, "generated_paths": paths})
	_poll()
	var response := _message("response.json")
	_check(int(response.get("id", -1)) == id, "Generated refresh returned an outdated response")
	return response


func _materials() -> void:
	# Compare the actual ground with the same base before and after generation.
	# Frontiera may still have a legacy default profile when this test starts.
	_check(_refresh_request({}).get("ok", false), "Cannot clear the old generation")
	await _settle()
	var base := await _picture("base")
	if not await _generate(0.0):
		return
	var hard := await _picture("materials_0m")
	if not await _generate(15.0):
		return
	var soft := await _picture("materials_15m")
	var near := absf(_green_gain(soft, hard, 2.0))
	var middle := absf(_green_gain(soft, hard, 7.5))
	var beyond := absf(_green_gain(soft, hard, 18.0))
	print("Generated sandstone delta 2/7.5/18m ", [near, middle, beyond])
	_check(near > middle and middle > 0.01 and beyond < 0.01, "Unexpected material gradient")
	_check(absf(_green_gain(hard, base, -4.0)) > 0.04, "No generated sandstone on the base")
	var terrain := _cell_world.get_node("Terrain") as Terrain
	var invalid := {terrain.storage_path: "res://world/frontiera/generated/../../bad.res"}
	_check(not _refresh_request(invalid).get("ok", true), "Accepted a generated path outside the world")
	await _show(0.0, true, true, false)
	await _show(0.0, false)
	var restored := await _picture("restored_commit")
	var error := _change(restored, soft)
	print("Generated paint after hiding overlay, mean RGB difference ", error)
	_check(error < 0.005, "Lost generated paint after hiding a draft")
	_check(_refresh_request({}).get("ok", false), "Could not clear generated paint")
	await _settle()
	var cleared := await _picture("cleared")
	error = _change(cleared, base)
	print("Generated paint after clearing, mean RGB difference from base ", error)
	_check(error < 0.005, "Missing generated entry did not restore the world base")


func _event() -> Dictionary:
	var packet := _message("region_stroke.json")
	var sequence := int(packet.get("sequence", -1))
	var events: Array = packet.get("events", [])
	if sequence <= _sequence or packet.get("id") != AREA or packet.get("level") != LEVEL \
			or int(packet.get("revision", -1)) != _revision or events.is_empty():
		_check(false, "Missing, stale or misdirected region event: " + str(packet))
		return {}
	_sequence = sequence
	return packet


func _key(code: Key, pressed := true, ctrl := false) -> void:
	var event := InputEventKey.new()
	event.keycode = code
	event.pressed = pressed
	event.ctrl_pressed = ctrl
	_preview_input(event)


func _gestures() -> void:
	_key(KEY_R)
	_key(KEY_R, false)
	var toggle := _message("region_open.json")
	_check(toggle.get("command") == "toggle" and int(toggle.get("sequence", -1)) == 1, "R did not request Show Regions")
	var lower := {"id": "behind/0", "priority": -1, "color": "#0000ff", "falloff": 0.0,
			"points": [[-90, -90], [-35, -90], [-35, -35], [-90, -35]]}
	if not await _show(15.0, true, true, false, "", [lower]):
		return
	_check(_region_edit._overlay.pick(Vector2(-58, -60)) == AREA, "Nearest area not dominant through the fade")
	_check(_region_edit._overlay.pick(Vector2(-47, -60)) == "behind/0", "Weaker fade hid a stronger underlying area")
	_check(_region_edit._overlay.pick(Vector2(50, 50)) == "", "Empty space selected an area")
	var pick := InputEventMouseButton.new()
	pick.ctrl_pressed = true
	pick.button_index = MOUSE_BUTTON_RIGHT
	pick.position = _screen(-2.0, 0.0)
	pick.pressed = true
	_preview_input(pick)
	pick.pressed = false
	pick.ctrl_pressed = false
	_preview_input(pick)
	_check(_event().get("command") == "pick" and not _navigation.is_navigating(), "Ctrl+RMB should pick without flying")
	if not await _show(15.0, true, true, true):
		return
	for ctrl in [true, false]:
		var wheel := InputEventMouseButton.new()
		wheel.button_index = MOUSE_BUTTON_WHEEL_UP if ctrl else MOUSE_BUTTON_WHEEL_DOWN
		wheel.ctrl_pressed = ctrl
		wheel.shift_pressed = not ctrl
		wheel.pressed = true
		_preview_input(wheel)
		wheel.pressed = false
		_preview_input(wheel)
		var expected := "falloff_up" if ctrl else "radius_down"
		_check(_event().get("command") == expected and not _navigation.is_navigating(), "Wheel failed " + expected)
	var cursor := InputEventMouseMotion.new()
	cursor.position = _screen(0, 0)
	_preview_input(cursor)
	for i in 4:
		_key(KEY_F)
		var move := InputEventMouseMotion.new()
		move.position = _region_edit._radial_center + Vector2.from_angle((i - 1) * PI * 0.5) * 70
		_preview_input(move)
		if i == 2:
			await _picture("falloff_radial")
		_key(KEY_F, false)
		var expected := "falloff_%d" % [0, 10, 30, 100][i]
		_check(_event().get("command") == expected, "F selector failed " + expected)
	for cancel in [false, true]:
		_key(KEY_F)
		var move := InputEventMouseMotion.new()
		move.position = _region_edit._radial_center + Vector2(70 if cancel else 5, 0)
		_preview_input(move)
		if cancel:
			_key(KEY_ESCAPE)
		_key(KEY_F, false)
		_check(_region_edit.painting() and _region_edit._sequence == _sequence, "Esc or dead zone committed a selection")
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_LEFT
	button.pressed = true
	button.position = _screen(0, 0)
	var before: Array = _region_edit._selected.points.duplicate(true)
	_preview_input(button)
	_check(_region_edit._dragging, "No stroke to cancel")
	_key(KEY_ESCAPE)
	button.pressed = false
	_preview_input(button)
	_check(_region_edit.painting(), "Esc left painting while a stroke was still active")
	_check(_region_edit._selected.points == before, "Esc did not restore the precise pre-stroke polygon")
	_check(_region_edit._sequence == _sequence, "Esc published an unfinished stroke")
	_key(KEY_ESCAPE)
	_check(_event().get("command") == "stop" and not _region_edit.painting() and _region_edit._overlay.pick(Vector2(-62, -60)) == AREA,
			"Esc should exit painting without hiding the overlay")
	print("Checked R, Ctrl+RMB, priority + falloff, both wheels, four F choices, dead zone and Esc")


func _stroke(erase: bool) -> void:
	if not await _show(15.0, true, true, true):
		return
	# Cross the eastern edge at two separated points so erasing preserves the addition.
	var z := 5.0 if erase else -5.0
	var button := InputEventMouseButton.new()
	button.button_index = MOUSE_BUTTON_LEFT
	button.pressed = true
	button.shift_pressed = erase
	button.button_mask = MOUSE_BUTTON_MASK_LEFT
	button.position = _screen(0.0, z)
	_preview_input(button)
	var move := InputEventMouseMotion.new()
	move.button_mask = MOUSE_BUTTON_MASK_LEFT
	move.shift_pressed = erase
	move.position = _screen(-1.5 if erase else 1.5, z)
	move.relative = move.position - button.position
	_preview_input(move)
	await process_frame
	button.position = move.position
	button.pressed = false
	button.button_mask = 0
	_preview_input(button)
	await _settle()
	var packet := _event()
	var polygon := RegionStore._polygon(packet.get("points", []))
	if polygon.is_empty():
		_check(false, "No valid region after stroke")
		return
	_check(Geometry2D.is_point_in_polygon(Vector2(-56.5, -65), polygon), "Left drag failed to extend region")
	_check(Geometry2D.is_point_in_polygon(Vector2(-63.5, -55), polygon) != erase, "Unexpected Shift+left cut")
	_points = packet.points
	print("Region stroke ", _sequence, " erase=", erase, " vertices=", polygon.size())


func _clean() -> bool:
	var terrain := _cell_world.get_node("Terrain") as Terrain
	var state := terrain.sculpt_command(&"status")
	var history := _history.status()
	return state.ok and not state.dirty and not state.active and state.history_cursor == 0 \
			and not history.dirty and not history.can_undo and not history.can_redo and _stroke_cursor == 0 \
			and _props.snapshot() == _objects and not _props.status().objects_dirty and not _props.is_dragging() \
			and _history_sequence == 0 and not FileAccess.file_exists(_directory.path_join("history_shortcut.json"))


func _exercise() -> void:
	for tick in 45:
		await process_frame
	if OS.get_cmdline_user_args()[1] != LEVEL or not FileAccess.file_exists(SANDSTONE) \
			or not _authoring.prepare_session().ok or FileAccess.file_exists(_directory.path_join("region_stroke.json")):
		printerr("Expected a fresh Frontiera session with Desert and editable terrain.")
		quit(2)
		return
	var revision := FileAccess.get_sha256(REGIONS)
	_objects = _props.snapshot()
	_cell_world.set_show_cell_grid(false)
	_place_scene_camera(Vector3(EDGE.x, _ground_height(EDGE, 0.0), EDGE.z), 52.0, Vector3.UP)
	root.use_taa = false
	for tick in 35:
		await process_frame
	if _sky:
		_sky.process_mode = Node.PROCESS_MODE_DISABLED
	Engine.time_scale = 0.0
	print("Region overlay ", RenderingServer.get_current_rendering_driver_name(), " ", root.size)
	_check(_clean(), "Unexpected initial terrain or prop state")
	await _settle()
	await _compare()
	await _materials()
	await _gestures()
	for erase in [false, true]:
		await _stroke(erase)
		_check(_clean(), "Region stroke changed terrain or objects")
	if await _show(15.0, true, true, true):
		await _picture("painted")
		_key(KEY_Z, true, true)
		_check(_event().get("command") == "undo", "Ctrl+Z did not reach region history")
		_key(KEY_Y, true, true)
		_check(_event().get("command") == "redo", "Ctrl+Y did not reach region history")
		await _show(15.0, false)
	_check(_clean(), "Region undo leaked into sculpt or prop history")
	_check(not revision.is_empty() and FileAccess.get_sha256(REGIONS) == revision, "Saved regions changed")
	print("REGION OVERLAY ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)
