extends SceneTree

const Overlay := preload("../bridge/region_terrain_overlay.gd")

var _failed := false


func _check(condition: bool, message: String) -> void:
	if not condition:
		_failed = true
		printerr(message)


func _initialize() -> void:
	_run.call_deferred()


func _sample(overlay: Overlay, state: Dictionary) -> Image:
	overlay.refresh(state, Vector3.ZERO)
	# Keep the worker's result so this test can inspect the CPU image with
	# the headless rendering driver as well as a real RenderingDevice.
	var output: Dictionary = overlay._active.result
	while overlay.busy():
		await process_frame
		overlay.tick()
	return output.image


func _pixel(image: Image, x: int, y: int) -> Color:
	return image.get_pixel(roundi(x * (image.get_width() - 1) / 32.0), roundi(y * (image.get_height() - 1) / 32.0))


func _run() -> void:
	var world := StreamingWorld.new()
	world.world_size = Vector2i(32, 32)
	var overlay := Overlay.new([world])
	var state := {"visible": true, "selected": "blue/0", "records": [
			{"id": "blue/0", "color": "#0000ff", "points": [[2, 2], [16, 2], [16, 30], [2, 30]]},
			{"id": "blue/1", "color": "#0000ff", "points": [[16, 2], [30, 2], [30, 30], [16, 30]]},
			{"id": "red/0", "color": "#ff0000", "points": [[8, 8], [24, 8], [24, 24], [8, 24]], "priority": 1}]}
	var original := await _sample(overlay, state)
	_check(is_equal_approx(_pixel(original, 20, 12).r, 1.0), "Expected red on top")
	_check(absf(_pixel(original, 20, 12).a - 0.7) < 0.005, "Unexpected default opacity")
	_check(_pixel(original, 16, 5) == _pixel(original, 14, 5), "Internal line between areas of the same region")
	_check(_pixel(original, 8, 12).g > 0.5, "Missing default border")
	state.radius = 80.0
	overlay.refresh(state, Vector3.ZERO)
	_check(not overlay.busy(), "A radius change scheduled a new image")

	state.dragging = true
	var dragging := await _sample(overlay, state)
	_check(_pixel(dragging, 12, 12).b == 1.0 and _pixel(dragging, 20, 12).b == 1.0, "Drag did not reveal the whole group")
	_check(overlay.pick(Vector2(20, 12)) == "red/0", "Display order leaked into picking")
	state.dragging = false
	state.borders = false
	var plain := await _sample(overlay, state)
	_check(_pixel(plain, 8, 12).g == 0.0 and _pixel(plain, 20, 12).r == 1.0, "Border or drag override persisted")

	state.borders = true
	state.opacity = 0.0
	state.border_width = 4.0
	var lines := await _sample(overlay, state)
	_check(_pixel(lines, 9, 12).a > 0.9 and _pixel(lines, 20, 12).a == 0.0, "Expected wide borders without fill")
	_check(_pixel(lines, 16, 5).a == 0.0, "Shared edge was not suppressed")
	state.borders = false
	_check(await _sample(overlay, state) == null, "Zero opacity and no border should clear the GPU texture")
	_check(overlay.pick(Vector2(20, 12)) == "red/0", "Transparent regions must remain pickable")
	# Physical polygons 0 and 1 are parts of one logical area, 2 is another
	# area of the same region. JSON also transports indices as floats.
	state.records[0].area_index = 0.0
	state.records[0].points = [[2, 2], [12, 2], [12, 30], [2, 30]]
	state.records[1].id = "blue/2"
	state.records[1].area_index = 1
	state.records[2].area_index = 0
	state.records.insert(1, {"id": "blue/1", "area_index": 0, "color": "#0000ff",
			"points": [[12, 2], [16, 2], [16, 30], [12, 30]]})
	state.merge({"dragging": true, "selected": "blue/1", "borders": true, "border_width": 0.75, "opacity": 0.7}, true)
	var scoped := await _sample(overlay, state)
	_check(_pixel(scoped, 10, 12).b == 1.0 and _pixel(scoped, 14, 12).b == 1.0, "Not all parts of the selected area are visible")
	_check(_pixel(scoped, 20, 12).r == 1.0, "A different area inherited the temporary priority")
	_check(_pixel(scoped, 12, 5) == _pixel(scoped, 10, 5), "Internal line between parts of a logical area")
	_check(_pixel(scoped, 16, 5).g > 0.5, "Missing border between separate areas")
	_check(overlay.pick(Vector2(14, 5)) == "blue/1" and overlay.pick(Vector2(20, 5)) == "blue/2", "Lost the physical ID when picking")
	_check(overlay.pick(Vector2(14, 12)) == "red/0", "Display priority leaked into area picking")
	state.selected = "blue/0"
	overlay.refresh(state, Vector3.ZERO)
	_check(not overlay.busy(), "Selecting another part of the same area caused an upload")
	state.selected = "blue/2"
	var switched := await _sample(overlay, state)
	_check(_pixel(switched, 10, 12).r == 1.0 and _pixel(switched, 20, 12).b == 1.0, "Changing the selected area retained stale colours")
	state.dragging = false
	var released := await _sample(overlay, state)
	_check(_pixel(released, 20, 12).r == 1.0, "Drag priority persisted after release")
	_check(_pixel(released, 30, 5).r > _pixel(released, 2, 5).r, "The selected border highlighted a different area")
	overlay.shutdown()
	world.free()
	print("Region overlay style ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)
