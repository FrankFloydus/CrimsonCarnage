extends SceneTree

# DreadEngine.exe --headless --path DreadOrigin --script res://CreationKit/tests/region_brush.gd
# Synthetic X/Z outlines only. Never open a world, save or issue a bridge request.
const Brush := preload("../bridge/region_brush.gd")
const Store := preload("../bridge/region_store.gd")
const MapBrush := preload("../bridge/region_map_brush.gd")


class View:
	extends "../bridge/region_view_edit.gd"

	func _hit(screen: Vector2) -> Vector2:
		_hover = Vector3(screen.x, 0, screen.y)
		return screen


const BOX := [[0, 0], [10, 0], [10, 4], [10, 10], [0, 10]]
var _failed := false


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		_failed = true
		push_error(message)


func _valid(result: Dictionary) -> PackedVector2Array:
	var polygon := Store._polygon(result.get("points", []))
	_check(result.ok and not polygon.is_empty(), "Expected a storable outline: " + str(result.get("error", "")))
	return polygon


func _reject(result: Dictionary, text: String) -> void:
	_check(not result.ok and result.get("error", "").contains(text) and not result.has("points"),
			"Expected rejection for " + text + ", got " + str(result))


func _covers(polygons: Array, at: Vector2) -> bool:
	for shape: Array in polygons:
		if not shape.is_empty() and Geometry2D.is_point_in_polygon(at, Store._polygon(shape)):
			return true
	return false


func _mouse(view: View, button: MouseButton, at: Vector2, down: bool, shift := false) -> void:
	var event := InputEventMouseButton.new()
	event.button_index = button
	event.position = at
	event.pressed = down
	event.shift_pressed = shift
	event.ctrl_pressed = button == MOUSE_BUTTON_RIGHT
	_check(view.handle_input(event, false), "Unhandled region mouse input")


func _view() -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	var view := View.new("fixture", [], camera, null)
	var packets := []
	view.changed.connect(func(data: Dictionary) -> void: packets.append(data.duplicate(true)))
	var records := [{"id": "sand/0", "name": "Sand", "points": BOX, "falloff": 0.0, "priority": 1},
			{"id": "ice/0", "name": "Ice", "points": [[16, 0], [24, 0], [24, 10], [16, 10]], "priority": 3}]
	var state := {"level": "fixture", "records": records, "visible": true, "radius": 1.5,
			"revision": 14, "ack_sequence": 0, "paint": false}
	_check(view.configure(state).ok and view._state.opacity == 0.7 and view._state.borders and view._state.border_width == 0.75,
			"Overlay defaults")
	_mouse(view, MOUSE_BUTTON_RIGHT, Vector2(4, 5), true)
	_mouse(view, MOUSE_BUTTON_RIGHT, Vector2(4, 5), false)
	_check(view.painting() and packets.size() == 1 and packets[0].id == "sand/0", "Pick did not immediately start painting")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(20, 5), true)
	_check(view._dragging and packets.size() == 1 and view._state.records.size() == 2, "Live stroke changed committed boundaries")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(20, 5), false)
	_check(packets.size() == 2 and packets[1].id == "sand/0" and packets[1].selected == "sand/1" \
			and packets[1].pick_sequence == 1 and packets[1].polygons.size() == 2, "Missing or malformed immediate stroke")
	_check(view._overlay.pick(Vector2(20, 5)) == "ice/0" and view._notice.contains("Priority"), "Overlap hid the actual region order")
	state.merge({"selected": "sand/0", "paint": true, "revision": 15, "ack_sequence": 1,
			"opacity": 0.3, "borders": false, "border_width": 2.4}, true)
	_check(view.configure(state).ok and view._selected.id == "sand/1" and view._state.records.size() == 3,
			"Pick acknowledgement rolled back an in-flight stroke")
	_check(view._state.opacity == 0.3 and not view._state.borders and view._state.border_width == 2.4, "Overlay settings lost")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(20, 5), true, true)
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(20, 5), false, true)
	_check(packets.size() == 3 and packets[2].id == "sand/1" and packets[2].selected == "sand/0" \
			and packets[2].polygons == [BOX] and packets[2].revision == 15 and not packets[2].has("pick_sequence"),
			"Erase did not retain the other area and selection")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(5, 5), true, true)
	view.cancel()
	_check(packets.size() == 3 and view._state.records == records, "Escape should not commit")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(5, 5), true, true)
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(5, 5), false, true)
	_check(packets.size() == 4 and not _covers(packets[3].polygons, Vector2(5, 5)), "Shift click did not cut the interior")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(30, 5), true)
	for x in range(31, 41):
		var movement := InputEventMouseMotion.new()
		movement.position = Vector2(x, 5)
		view.handle_input(movement, false)
	view._refresh()
	_check(packets.size() == 4 and view._overlay.pick(Vector2(36, 5)).begins_with("sand/"), "Missing live preview of detached drag")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(41, 5), false)
	_check(packets.size() == 5 and _covers(packets[4].polygons, Vector2(40, 5)), "Drag must generate one event")
	var save := InputEventKey.new()
	save.ctrl_pressed = true
	save.keycode = KEY_S
	save.pressed = true
	_check(not view.handle_input(save, false) and packets.size() == 5, "Leave Ctrl+S to the global Save All handler")
	save.echo = true
	_check(not view.handle_input(save, false) and packets.size() == 5, "Repeated shortcut must not publish twice")
	view.shutdown()
	camera.free()


func _logical_areas() -> void:
	var camera := Camera3D.new()
	root.add_child(camera)
	var view := View.new("fixture", [], camera, null)
	var packets := []
	view.changed.connect(func(data: Dictionary) -> void: packets.append(data.duplicate(true)))
	var regions := []
	for i in 3:
		var x := i * 20
		regions.append({"id": "sand/%d" % i, "area_index": float(i), "name": "Dune %d" % i,
				"points": [[x, 0], [x + 10, 0], [x + 10, 10], [x, 10]], "falloff": 0.0})
	var state := {"level": "fixture", "records": regions, "visible": true, "radius": 1.5, "revision": 14,
			"ack_sequence": 0, "paint": true, "selected": "sand/1"}
	_check(view.configure(state).ok, "Grouped overlay")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(25, 5), true)
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(25, 5), false)
	_check(packets.is_empty(), "An interior stamp should not add undo history")
	for x in [65, 75]:
		_mouse(view, MOUSE_BUTTON_LEFT, Vector2(x, 5), true)
		var live: Array = view._overlay._last.records
		_check(view._overlay._last.selected == "sand/1" and view._overlay._last.dragging,
				"Overlay highlighted the wrong logical area")
		_check(live[-1].points == regions[2].points and live[-1].name == "Dune 2" and live[-2].area_index == 1,
				"Live stroke changed an adjacent area or lost its label")
		_mouse(view, MOUSE_BUTTON_LEFT, Vector2(x, 5), false)
	_check(packets.size() == 2 and packets[0].id == "sand/1" and packets[0].selected == "sand/2" \
			and packets[1].id == "sand/2" and packets[1].selected == "sand/3", "Rapid detached stamps lost their physical ID")
	_check(packets[1].area_polygons.size() == 3 and packets[1].area_polygons[0] == regions[1].points \
			and packets[1].area_index == 1 and not packets[1].has("polygons"), "Wire payload must contain only the painted area")
	_check(view._state.records.size() == 5 and view._state.records[0].points == regions[0].points \
			and view._state.records[-1].points == regions[2].points, "The renderer lost a neighbouring area")
	_check(view.configure(state).ok and view._selected.id == "sand/3" and view._selected.area_index == 1,
			"Stale acknowledgement lost the selected area")
	_check(view._overlay.pick(Vector2(45, 5)) == "sand/4", "Other area IDs must move with the new contours")
	_mouse(view, MOUSE_BUTTON_RIGHT, Vector2(45, 5), true)
	_mouse(view, MOUSE_BUTTON_RIGHT, Vector2(45, 5), false)
	_check(view.configure(state).ok and view._selected.id == "sand/4", "Replaying an older stamp stole a newer pick")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(45, 5), true, true)
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(45, 5), false, true)
	_check(packets.size() == 4 and packets[3].id == "sand/4" and packets[3].area_polygons.size() == 2 and packets[3].area_index == 2 \
			and view._selected.area_index == 2, "Interior cut escaped its logical area")
	_check(view.configure(state).ok and view._state.records.size() == 6 and view._selected.area_index == 2,
			"Replay of two logical groups failed")
	state.records = view._state.records.duplicate(true)
	state.selected = view._selected.id
	state.ack_sequence = 4
	_check(view.configure(state).ok, "Grouped acknowledgement")
	_mouse(view, MOUSE_BUTTON_RIGHT, Vector2(65, 5), true)
	_mouse(view, MOUSE_BUTTON_RIGHT, Vector2(65, 5), false)
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(65, 5), true, true)
	_check(view._overlay._last.selected == "sand/1", "Removing a ring highlighted its neighbour during preview")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(65, 5), false, true)
	_check(packets.size() == 6 and packets[5].area_polygons.size() == 2 and packets[5].area_index == 1 \
			and view._state.records.size() == 5 and view._state.records[3].id == "sand/3" \
			and view._state.records[3].area_index == 2 and view._state.records[3].name == "Dune 2",
			"Removing an island did not renumber the remaining contours")
	var many := []
	for i in Brush.AREA_LIMIT:
		var x := i * 20
		many.append({"id": "many/%d" % i, "area_index": i, "name": "Plateau %d" % i,
				"points": [[x, 0], [x + 10, 0], [x + 10, 10], [x, 10]]})
	state.merge({"records": many, "selected": "many/0", "ack_sequence": 6}, true)
	_check(view.configure(state).ok, "Full contour budget")
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(-4, 5), true)
	_mouse(view, MOUSE_BUTTON_LEFT, Vector2(-4, 5), false)
	_check(packets.size() == 7 and packets[6].has("error") and view._state.records == many,
			"A stroke exceeded the global region budget or modified the source")
	view.shutdown()
	camera.free()


func _map_budget() -> void:
	# Two adjacent pieces with opposite winding must keep their exact
	# authored anchors when a brush touches only the shared seam.
	var halves := [[[0, 0], [5, 0], [5, 10], [0, 10]], [[5, 10], [10, 10], [10, 0], [5, 0]]]
	var request := {"polygons": halves, "index": 1, "radius": 1.5, "stroke": [[5, 5]], "erase": false, "limit": 2}
	var brush := Brush.new()
	var result := MapBrush.stroke(request, brush)
	_check(result.ok and result.polygons == halves and result.index == 1, "Painting inside a split area changed its geometry")
	request.stroke = [[40, 4]]
	request.polygons = [BOX]
	request.index = 0
	for limit in [0, 1, 1.1, Brush.AREA_LIMIT + 1]:
		request.limit = limit
		result = MapBrush.stroke(request, brush)
		_check(not result.ok and result.has("error") and not result.has("polygons"), "Invalid map contour budget")
	request.limit = 2
	result = MapBrush.stroke(request, brush)
	_check(result.ok and result.polygons.size() == 2 and result.index == 1, "Rejected request poisoned the next map stroke")


func _many_areas() -> void:
	var brush := Brush.new()
	var shapes := []
	for i in Brush.AREA_LIMIT:
		var ring := []
		for j in 32:
			var p := Vector2.from_angle(j * TAU / 32.0) + Vector2(8 * i, 0)
			ring.append([p.x, p.y])
		shapes.append(ring)
	var started := Time.get_ticks_usec()
	_check(brush.begin_areas(shapes, Vector2(-30, 0), 1.0, false), "Maximum area count")
	_reject(brush.finish(), "areas")
	var warm := Time.get_ticks_usec()
	_check(brush.begin_areas(shapes, Vector2.ZERO, 2.0, true), "Erase island at limit")
	var reduced := brush.finish()
	_check(reduced.ok and reduced.polygons == shapes.slice(1), "Modified an unrelated island or lost precision")
	print("%d areas of 32 vertices, first %.3f ms, warm %.3f ms" % [Brush.AREA_LIMIT, (warm - started) * 0.001,
			(Time.get_ticks_usec() - warm) * 0.001])
	var box := [[0, 0], [100, 0], [100, 100], [0, 100]]
	shapes = [box]
	for y in range(10, 100, 20):
		_check(brush.begin_areas(shapes, Vector2(50, y), 3.0, true), "Interior at %d" % y)
		brush.drag(Vector2(30, y))
		var result := brush.finish()
		_check(result.ok, "Repeated cuts should be editable: " + str(result.get("error", "")))
		if not result.ok:
			return
		shapes = result.polygons
	for y in range(10, 100, 20):
		_check(not _covers(shapes, Vector2(40, y)) and _covers(shapes, Vector2(40, y + 6)), "Overlapping cut lost its interior")


func _mixed_strokes() -> void:
	# A former overlap-then-merge path created microscopic cracks at
	# non-axis-aligned intersections. Check deterministic overlapping strokes.
	var rng := RandomNumberGenerator.new()
	rng.seed = 7331
	var brush := Brush.new()
	var shapes := [[[0, 0], [100, 0], [100, 100], [0, 100]]]
	for i in 100:
		var start := Vector2(rng.randf_range(-10, 110), rng.randf_range(-10, 110))
		var end := start + Vector2(rng.randf_range(-23, 23), rng.randf_range(-23, 23))
		var radius := rng.randf_range(1.0, 8.0)
		var erase := i % 2 == 0
		_check(brush.begin_areas(shapes, start, radius, erase), "Mixed stroke %d" % i)
		brush.drag(end)
		var result := brush.finish()
		_check(result.ok, "Mixed stroke %d failed: %s" % [i, result.get("error", "")])
		if not result.ok:
			return
		shapes = result.polygons
		for point in [start, end, start.lerp(end, 0.5)]:
			var covered := false
			for shape: Array in shapes:
				var ring := PackedVector2Array()
				for pair: Array in shape:
					ring.append(Vector2(pair[0], pair[1]))
				if ring.size() >= 3 and Geometry2D.is_point_in_polygon(point, ring):
					covered = true
					break
			_check(covered != erase, "Wrong coverage for mixed stroke %d at %s" % [i, point])


func _run() -> void:
	var edge := MapBrush.stroke({"polygons":[[]],"index":0,"stroke":[[9,9]],"radius":4.0,"erase":false,"bounds":[-10,-10,20,20]})
	_check(edge.ok and edge.polygons[0].has([10.0,10.0]),"Brush must integrate the terrain corner")
	if edge.ok:
		for pair: Array in edge.polygons[0]:
			_check(pair[0] <= 10 and pair[1] <= 10,"Brush exceeded terrain bounds")
	var brush := Brush.new()
	_check(brush.begin([], Vector2.ZERO, 3.0, false), "Empty region")
	var first := brush.outline()
	_check(Geometry2D.is_point_in_polygon(Vector2(2.9, 0), first), "Live stamp missing")
	brush.drag(Vector2(5000, 0))
	var long_stroke := brush.outline()
	_check(long_stroke != first and long_stroke.size() < 45, "Long segment did not stay compact")
	for x in range(0, 5000, 17):
		_check(Geometry2D.is_point_in_polygon(Vector2(x, 2.8), long_stroke), "Gap in interpolated segment")
	_check(not Geometry2D.is_point_in_polygon(Vector2(2350, 3.1), long_stroke), "Incorrect capsule radius")
	_valid(brush.finish())
	_check(brush.outline().is_empty(), "Committed outline remained active")

	var source := BOX.duplicate(true)
	_check(brush.begin(source, Vector2(-4, 5), 1.5, false), "Disconnected start")
	brush.drag(Vector2(1, 5))
	var added := brush.finish()
	_valid(added)
	for point in source:
		_check(added.get("points", []).has(point), "Lost an unrelated original vertex " + str(point))
	_check(source == BOX, "Mutated source")
	_check(brush.begin(source, Vector2(5, 5), 1.5, false), "Interior paint")
	_check(brush.finish().get("points", []) == source, "No-op reordered or dropped an anchor")
	_check(brush.begin(source, Vector2(5, 5), 1.5, true), "Interior erase")
	brush.drag(Vector2(-3, 5))
	var cut := _valid(brush.finish())
	_check(not Geometry2D.is_point_in_polygon(Vector2(3, 5), cut) and Geometry2D.is_point_in_polygon(Vector2(8, 5), cut), "Cut missed border")
	brush.begin(source, Vector2(8, 4), 2.0, false)
	_check(brush.finish().get("points", []) == source, "A tangent stroke dropped a control point")
	brush.begin(source, Vector2(5, 5), 1.5, true)
	var cutout := brush.finish()
	_check(cutout.ok and cutout.polygons.size() == 2 and not _covers(cutout.polygons, Vector2(5, 5)), "Interior cut not represented")
	_check(_covers(cutout.polygons, Vector2(5, 2)) and _covers(cutout.polygons, Vector2(5, 9)), "Cut opened a seam to the boundary")
	_check(brush.begin_areas(cutout.polygons, Vector2(5, 5), 1.6, false), "Refill")
	var refilled := brush.finish()
	_check(refilled.ok and refilled.polygons.size() == 1 and _covers(refilled.polygons, Vector2(5, 5)), "Refilling cut did not merge areas")
	brush.begin(source, Vector2(-3, 5), 1.5, true)
	brush.drag(Vector2(13, 5))
	var halves := brush.finish()
	_check(halves.ok and halves.polygons.size() == 2 and not _covers(halves.polygons, Vector2(4, 5)), "Edge-to-edge cut did not split")
	brush.begin(source, Vector2(5, 5), 20.0, true)
	var empty := brush.finish()
	_check(empty.ok and empty.polygons == [[]], "Erase entire region")
	_check(brush.begin_areas(empty.polygons, Vector2(77, 77), 2.0, false), "Paint into empty region")
	_check(_covers(brush.finish().polygons, Vector2(77, 77)), "Repaint after erase")
	brush.begin(source, Vector2(20, 20), 2.0, false)
	var detached := brush.finish()
	_check(detached.ok and detached.polygons.size() == 2 and detached.selected == 1 and detached.polygons[0] == BOX, "Detached stamp")
	var map := MapBrush.stroke({"polygons": [BOX], "index": 0, "radius": 2.0, "stroke": [[20, 20]], "erase": false})
	_check(map.ok and map.polygons == detached.polygons and map.index == 1, "Map and viewport disagree")
	var bridge := MapBrush.stroke({"polygons": map.polygons, "index": 1, "radius": 2.0, "stroke": [[20, 20], [5, 5]], "erase": false})
	_check(bridge.ok and bridge.polygons.size() == 1 and _covers(bridge.polygons, Vector2(13, 13)), "Bridging did not merge disconnected areas")
	brush.begin([], Vector2.ZERO, 1.0, false)
	for at in [Vector2(8, 0), Vector2(8, 8), Vector2(0, 8), Vector2.ZERO]:
		brush.drag(at)
	var loop := brush.finish()
	_check(loop.ok and not _covers(loop.polygons, Vector2(4, 4)) and _covers(loop.polygons, Vector2(4, 0)), "Closed stroke filled its center")
	brush.begin(source, Vector2.ZERO, 1.5, false)
	brush.cancel()
	_check(brush.outline().is_empty() and not brush.finish().ok and source == BOX, "Cancel changed the source")
	_check(not brush.begin([], Vector2.ZERO, 2.0, true), "Erase empty")
	_check(not brush.begin([], Vector2.ZERO, NAN, false), "NaN radius")
	_check(not brush.begin([[0, 0], [5, 5], [0, 5], [5, 0]], Vector2.ZERO, 1.0, false), "Crossed source")
	brush.begin(source, Vector2.ZERO, 2.0, false)
	brush.drag(Vector2(INF, 2))
	_reject(brush.finish(), "coordinates")

	# Clipper normalizes winding, removes collinear anchors and rounds its own
	# output. Unaffected authored control points must survive all three.
	var clockwise := [[-0.123456, 0.02], [-0.123456, 4], [-0.123456, 10], [10, 10], [10, 0.02]]
	brush.begin(clockwise, Vector2(10, 5), 1.0, false)
	var precise := brush.finish()
	_valid(precise)
	for p in clockwise:
		_check(precise.get("points", []).has(p), "Rounded or lost authored anchor")
	brush.begin(clockwise, Vector2(-4, 5), 1.0, true)
	_check(brush.finish().get("points", []) == clockwise, "Missed eraser changed outline")
	# A loop is valid if subsequent sweeps fill its entire interior.
	brush.begin([], Vector2.ZERO, 2.0, false)
	for at in [Vector2(6, 0), Vector2(6, 6), Vector2(0, 6), Vector2.ZERO, Vector2(3, 3)]:
		brush.drag(at)
	_valid(brush.finish())
	# Avoid replacing hundreds of original control points to fit a new stamp.
	var dense: Array = []
	for i in Store.MAX_VERTICES:
		var q := Vector2.from_angle(i * TAU / Store.MAX_VERTICES) * 100.0
		dense.append([q.x, q.y])
	var bounded_start := Time.get_ticks_usec()
	_check(brush.begin(dense, Vector2(100, 0), 0.35, false), "Expected valid 512-point region")
	var bounded_release := Time.get_ticks_usec()
	var bounded := brush.finish()
	_check(not bounded.ok and not bounded.has("points"), "Removed unrelated anchors at vertex limit")
	print("512-vertex start %.3f ms, release %.3f ms" % [
			(bounded_release - bounded_start) * 0.001, (Time.get_ticks_usec() - bounded_release) * 0.001])

	# Dense motion should simplify only the new curve and retain coverage.
	var start := Time.get_ticks_usec()
	brush.begin([], Vector2.ZERO, 2.0, false)
	for i in range(1, 4501):
		brush.drag(Vector2(i * 0.1, 5.0 * sin(i * 0.014)))
	var live_count := brush.outline().size()
	var release := Time.get_ticks_usec()
	var result := brush.finish()
	var done := Time.get_ticks_usec()
	var wave := _valid(result)
	_check(wave.size() <= Store.MAX_VERTICES, "Exceeded vertex budget")
	for i in range(0, 4501, 30):
		_check(Geometry2D.is_point_in_polygon(Vector2(i * 0.1, 5.0 * sin(i * 0.014)), wave), "Gap after simplification")
	print("4500 moves %.3f ms, release %.3f ms, vertices %d -> %d" % [
			(release - start) * 0.001, (done - release) * 0.001, live_count, wave.size()])
	_view()
	_logical_areas()
	_map_budget()
	_many_areas()
	_mixed_strokes()
	print("REGION BRUSH ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)
