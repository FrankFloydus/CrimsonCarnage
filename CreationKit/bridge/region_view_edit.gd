extends RefCounted

const Brush := preload("region_brush.gd")
const Overlay := preload("region_terrain_overlay.gd")
const Store := preload("region_store.gd")
const Props := preload("prop_preview.gd")
const FALLOFF_METRES := [0, 10, 30, 100]
const FALLOFF_NAMES := ["Hard", "Soft", "Wide", "Broad"]
const RADIAL_RADIUS := 118.0
const DEAD_ZONE := 37.0

signal changed(event: Dictionary)
signal redraw

var _camera: Camera3D
var _props: Props
var _overlay: Overlay
var _level: String
var _state := {}
var _selected := {}
var _brush := Brush.new()
var _painting := false
var _erase := false
var _dragging := false
var _picking := false
var _radial_center := Vector2.INF
var _radial_start := Vector2.INF
var _radial_choice := -1
var _radial_scale := 1.0
var _radius := 10.0
var _hover := Vector3.INF
var _cursor := Vector2.INF
var _offset := Vector3.ZERO
var _sequence := 0
var _events: Array[Dictionary] = []
var _pending := false
var _pick_sequence := 0
var _notice := ""
var _notice_until := 0
var _last_update := 0
var _stroke := {}
var _unacked := {}
var _worlds: Array[StreamingWorld]


func _init(level: String, worlds: Array[StreamingWorld], camera: Camera3D, props: Props) -> void:
	_level = level
	_worlds = worlds
	_camera = camera
	_props = props
	_overlay = Overlay.new(worlds)


static func _group(id: String) -> String:
	return id.get_slice("/", 0)


# IDs are physical positions within the region. area_index is stable when
# painting splits or merges contours. Older senders provide one group.
static func _scope(rows: Array, id: String, logical: Variant = null) -> Dictionary:
	var owner := _group(id)
	var group := []
	var position := -1
	for row: Dictionary in rows:
		if _group(row.id) != owner:
			continue
		if position < 0 and (row.id == id if logical == null else int(row.get("area_index", -1)) == logical):
			position = group.size()
		group.append(row)
	if position < 0:
		return {}
	var area := int(group[position].get("area_index", -1))
	var offset := position
	var end := position + 1
	while offset > 0 and int(group[offset - 1].get("area_index", -1)) == area:
		offset -= 1
	while end < group.size() and int(group[end].get("area_index", -1)) == area:
		end += 1
	var polygons := []
	for i in range(offset, end):
		polygons.append(group[i].points)
	return {"owner": owner, "area": area, "offset": offset, "total": group.size(),
			"relative": position - offset, "polygons": polygons}


static func _physical(scope: Dictionary, relative: int) -> String:
	return "%s/%d" % [scope.owner, scope.offset + relative]


static func _replace(rows: Array, scope: Dictionary, polygons: Array) -> Array:
	var result := []
	var position := 0
	var end: int = scope.offset + scope.polygons.size()
	var shift: int = polygons.size() - scope.polygons.size()
	for row: Dictionary in rows:
		if _group(row.id) != scope.owner:
			result.append(row)
			continue
		if position == scope.offset:
			for i in polygons.size():
				var contour := row.duplicate()
				contour.id = _physical(scope, i)
				contour.points = polygons[i]
				result.append(contour)
		elif position < scope.offset or position >= end:
			if position >= end and shift != 0:
				row = row.duplicate()
				row.id = "%s/%d" % [scope.owner, position + shift]
			result.append(row)
		position += 1
	return result


# Keep the latest unacknowledged geometry for each logical area. A delayed
# settings packet must neither undo the next stamp nor steal a newer pick.
func _replay(next: Dictionary, rows: Array, ack: int) -> Array:
	var selection := _scope(rows, next.get("selected", "")) if not _unacked.is_empty() else {}
	for key: String in _unacked.keys():
		var edit: Dictionary = _unacked[key]
		if edit.sequence <= ack:
			_unacked.erase(key)
			continue
		if not next.get("visible", false):
			continue
		var scope := _scope(rows, edit.owner, edit.area)
		if scope.is_empty():
			continue
		rows = _replace(rows, scope, edit.polygons)
		if not selection.is_empty() and selection.owner == edit.owner and selection.area == edit.area:
			selection.relative = edit.relative
	if _pick_sequence > 0 and ack >= _pick_sequence:
		_pick_sequence = 0
	if _pick_sequence > 0 and _painting and next.get("visible", false):
		next.selected = _selected.id
		next.paint = true
	elif not selection.is_empty() and not _unacked.is_empty():
		var scope := _scope(rows, selection.owner, selection.area)
		if not scope.is_empty():
			next.selected = _physical(scope, selection.relative)
	return rows


func configure(request: Dictionary) -> Dictionary:
	if request.get("level") != _level and request.get("visible", false):
		return {"ok": false, "error": "Open a cell from this world before painting regions."}
	var rows: Variant = request.get("records", [])
	var radius := float(request.get("radius", 10.0))
	var opacity := float(request.get("opacity", 0.7))
	var border_width := float(request.get("border_width", 0.75))
	if not is_finite(opacity) or not is_finite(border_width) or border_width < 0:
		return {"ok": false, "error": "Invalid region overlay appearance."}
	if not rows is Array or rows.size() > Store.MAX_REGIONS * Store.Unified.MAX_AREAS \
			or not is_finite(radius) or radius < 0.1 or radius > 128:
		return {"ok": false, "error": "Invalid region list or brush radius."}
	var selected := {}
	var counts := {}
	var groups := {}
	for item: Variant in rows:
		if not item is Dictionary or not item.get("id") is String or not item.get("points") is Array \
				or item.points.size() > Store.MAX_VERTICES or not Store._metres(item.get("falloff", 0)):
			return {"ok": false, "error": "Invalid region preview settings."}
		var owner := _group(item.id)
		var count := int(counts.get(owner, 0))
		var area: Variant = item.get("area_index", -1)
		if count >= Brush.AREA_LIMIT or (item.has("area_index") and (not Store.Unified._integer(area, 0, Brush.AREA_LIMIT - 1)
				or item.id != "%s/%d" % [owner, count])) or (count > 0 and (int(area) < groups[owner]
				or (groups[owner] == -1) != (int(area) == -1))):
			return {"ok": false, "error": "Invalid region outline group."}
		counts[owner] = count + 1
		groups[owner] = int(area)
		for pair: Variant in item.points:
			if not pair is Array or pair.size() != 2 or not Store._metres(pair[0]) or not Store._metres(pair[1]):
				return {"ok": false, "error": "Invalid coordinates on a region boundary."}
	# A user can paint before Qt acknowledges a pick. Replay only local edits
	# not yet seen by that snapshot, including a changed selected area index.
	var ack := int(request.get("ack_sequence", _sequence))
	while not _events.is_empty() and _events.front().sequence <= ack:
		_events.pop_front()
	var next := request.duplicate()
	next.opacity = clampf(opacity, 0.0, 1.0)
	next.borders = bool(request.get("borders", true))
	next.border_width = border_width
	rows = _replay(next, rows, ack)
	next.records = rows
	for item: Dictionary in rows:
		if item.id == next.get("selected"):
			selected = item
			break
	var paint: bool = next.get("visible", false) and next.get("paint", false) and not selected.is_empty() and selected.get("enabled", true)
	# Keep the pointer and any held F gesture through brush setting acknowledgements.
	if not paint or not _painting or _selected.id != selected.id:
		cancel()
		_erase = false
	elif _dragging and _scope(rows, selected.id) != _stroke:
		cancel()
	_state = next
	_selected = selected
	_radius = radius
	_painting = paint
	_refresh()
	redraw.emit()
	return {"ok": true, "paint": _painting}


func painting() -> bool:
	return _painting


func busy() -> bool:
	return _pending or _overlay.busy()


func tick() -> void:
	_overlay.tick()
	if _notice_until and Time.get_ticks_msec() >= _notice_until:
		_notice_until = 0
		_notice = ""
		redraw.emit()
	if _pending and Time.get_ticks_msec() - _last_update >= 40:
		_refresh()


func _refresh() -> void:
	_pending = false
	_last_update = Time.get_ticks_msec()
	var display := _state
	if _dragging:
		display = _state.duplicate()
		display.dragging = true
		var polygons := _brush.polygons()
		display.selected = _physical(_stroke, mini(_stroke.relative, polygons.size() - 1))
		display.records = _replace(_state.records, _stroke, polygons)
	_overlay.refresh(display, _hover if _hover.is_finite() else _camera.global_position)


func _feedback(message: String) -> void:
	_notice = message
	_notice_until = Time.get_ticks_msec() + 3500
	redraw.emit()


func _notify(change: Dictionary) -> void:
	_sequence += 1
	if _pick_sequence and change.get("command", "") != "pick":
		change.pick_sequence = _pick_sequence
	if change.has("error"):
		_feedback(change.error)
	# A pick can precede the first selection. Keep the area id supplied by the hit.
	change.merge({"sequence": _sequence, "level": _level, "id": _selected.get("id", ""), "revision": _state.get("revision", 0)})
	_events.append(change)
	if _events.size() > 16:
		_events.pop_front()
	var packet := change.duplicate()
	packet.events = _events
	changed.emit(packet)


func _hit(screen: Vector2) -> Vector2:
	_hover = _props._terrain_hit(_camera.project_ray_origin(screen), _camera.project_ray_normal(screen), _camera.far)
	if not _hover.is_finite():
		return Vector2.INF
	for world in _worlds:
		var local := world.to_local(_hover) + world.get_origin_offset()
		if Rect2(Vector2.ZERO, Vector2(world.get_world_size())).has_point(Vector2(local.x, local.z)):
			_offset = world.global_basis * world.get_origin_offset()
			return Vector2(_hover.x + _offset.x, _hover.z + _offset.z)
	return Vector2.INF


func cancel() -> void:
	_radial_center = Vector2.INF
	_picking = false
	if _dragging:
		_dragging = false
		_brush.cancel()
		_stroke = {}
		_refresh()
	_hover = Vector3.INF
	_cursor = Vector2.INF
	redraw.emit()


func _finish() -> void:
	_dragging = false
	var result := _brush.finish()
	var stroke := _stroke
	_stroke = {}
	if not result.ok:
		_refresh()
		_notify({"error": result.error})
		return
	if stroke.polygons == result.polygons:
		_refresh()
		_feedback("Nothing here to erase in this area." if _erase else "Already inside this area.")
		return
	var previous: String = _selected.id
	var owner := _group(previous)
	_state.records = _replace(_state.records, stroke, result.polygons)
	_state.selected = _physical(stroke, result.selected)
	for row: Dictionary in _state.records:
		if row.id == _state.selected:
			_selected = row
			break
	_refresh()
	var event := {"id": previous, "selected": _state.selected}
	if stroke.area >= 0:
		# Qt owns neighbouring areas. Do not send them through the JSON
		# round trip when a stroke only changes this logical area.
		event.area_index = stroke.area
		event.area_polygons = result.polygons
	else:
		event.polygons = result.polygons
		if not _state.has("ack_sequence") and stroke.total == 1 and result.polygons.size() == 1:
			event.points = result.points
	_unacked["%s/%d" % [owner, stroke.area]] = {"owner": owner, "area": stroke.area, "sequence": _sequence + 1,
			"polygons": result.polygons, "relative": result.selected}
	_notify(event)
	if result.polygons == [[]]:
		_feedback("Area empty. Paint here or press Ctrl+Z to undo.")
	elif _hover.is_finite():
		var at := Vector2(_hover.x + _offset.x, _hover.z + _offset.z)
		var top := _overlay.pick(at)
		if not _erase and not top.is_empty() and _group(top) != owner:
			_feedback("Another region covers this stroke. Check Priority in Regions.")
		elif _erase and _group(top) == owner and _selected.get("falloff", 0.0) > 0.0:
			_feedback("The edge still fades into this cut. Press F to adjust the transition.")


func _select_area(area: String) -> void:
	for row: Dictionary in _state.records:
		if row.id == area and row.get("enabled", true):
			_selected = row
			_state.selected = area
			_state.paint = true
			_painting = true
			_erase = false
			_notice = ""
			_pick_sequence = _sequence + 1
			_refresh()
			_notify({"command": "pick", "id": area})
			redraw.emit()
			break


func _pick(event: InputEventMouseButton) -> bool:
	if not event.pressed:
		var handled := _picking
		_picking = false
		return handled
	if not event.ctrl_pressed or event.alt_pressed or event.shift_pressed or event.meta_pressed \
			or not _state.get("visible", false) or not _state.get("colors", true) or Input.mouse_mode != Input.MOUSE_MODE_VISIBLE:
		return false
	_picking = true
	if not _dragging:
		var point := _hit(event.position)
		var area := _overlay.pick(point) if point.is_finite() else ""
		if not area.is_empty():
			_select_area(area)
		elif _painting:
			_feedback("No region here. Ctrl+right-click a colored area.")
	# Even an empty patch must not trigger the terrain eyedropper or camera.
	return true


func _begin_radial() -> void:
	var viewport := _camera.get_viewport()
	var view := viewport.get_visible_rect()
	_radial_start = _cursor if _cursor.is_finite() else viewport.get_mouse_position()
	_radial_scale = clampf((minf(view.size.x, view.size.y) - 12) / (RADIAL_RADIUS * 2), 0.1, 1.0)
	var edge := Vector2.ONE * (RADIAL_RADIUS * _radial_scale + 4)
	_radial_center = _radial_start.clamp(view.position + edge, view.end - edge)
	_radial_choice = -1
	redraw.emit()


func _radial_input(event: InputEvent) -> bool:
	if event is InputEventMouseMotion:
		var delta: Vector2 = event.position - _radial_center
		var choice := -1
		if delta.length() >= DEAD_ZONE * _radial_scale and event.position.distance_to(_radial_start) > 3.0:
			choice = posmod(roundi((delta.angle() + PI * 0.5) / (PI * 0.5)), 4)
		if choice != _radial_choice:
			_radial_choice = choice
			redraw.emit()
	if event is InputEventKey:
		if event.keycode == KEY_F and not event.pressed:
			_radial_center = Vector2.INF
			if _radial_choice >= 0:
				_notify({"command": "falloff_%d" % FALLOFF_METRES[_radial_choice]})
			if _cursor.is_finite():
				_hit(_cursor)
			redraw.emit()
		elif event.keycode == KEY_ESCAPE and event.pressed:
			_radial_center = Vector2.INF
			redraw.emit()
		elif not event.pressed:
			return false # Release any movement modifier held before F.
	return true


func handle_input(event: InputEvent, navigating: bool) -> bool:
	if event is InputEventMouse and _painting:
		_cursor = event.position
	if _radial_center.is_finite():
		return _radial_input(event)
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_RIGHT and _pick(event):
		return true
	if not _painting:
		return false
	if event is InputEventKey and event.keycode == KEY_SHIFT and not _dragging:
		_erase = event.pressed
		redraw.emit()
	if event is InputEventKey and event.pressed:
		if event.keycode == KEY_ESCAPE:
			if not event.echo:
				if _dragging:
					cancel()
				else:
					_notify({"command": "stop"})
					_painting = false
					cancel()
			return true
		if event.keycode == KEY_F and not event.ctrl_pressed and not event.shift_pressed and not event.alt_pressed and not event.meta_pressed:
			if not event.echo and not _dragging and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
				_begin_radial()
			return true
		if _dragging and event.keycode == KEY_R:
			return true
		if event.ctrl_pressed and event.keycode in [KEY_Z, KEY_Y]:
			if not event.echo:
				if _dragging:
					cancel()
				else:
					_notify({"command": "undo" if event.keycode == KEY_Z else "redo"})
			return true
		# While the region brush owns input, Ctrl+S belongs to Save Regions.
		if event.ctrl_pressed and event.keycode == KEY_S:
			if not event.echo:
				if _dragging:
					_feedback("Finish the stroke before saving regions.")
				else:
					_notify({"command": "save"})
			return true
		if event.keycode == KEY_H:
			return true
	if event is InputEventMouseMotion:
		if navigating and not _dragging:
			return false
		var point := _hit(event.position)
		if _dragging and point.is_finite():
			_brush.drag(point)
			_pending = true
		else:
			_erase = event.shift_pressed
		redraw.emit()
		return true
	if not event is InputEventMouseButton:
		return false
	if event.button_index in [MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN] and not event.alt_pressed \
			and not event.meta_pressed and (event.ctrl_pressed or event.shift_pressed) and Input.mouse_mode == Input.MOUSE_MODE_VISIBLE:
		if event.pressed and not _dragging:
			var setting := "falloff" if event.ctrl_pressed else "radius"
			_notify({"command": setting + ("_up" if event.button_index == MOUSE_BUTTON_WHEEL_UP else "_down")})
		return true
	if event.button_index != MOUSE_BUTTON_LEFT:
		return _dragging
	if not event.pressed:
		if _dragging:
			var end := _hit(event.position)
			if end.is_finite():
				_brush.drag(end)
			_finish()
	elif not navigating and not _dragging and not event.alt_pressed and not event.ctrl_pressed:
		var start := _hit(event.position)
		if start.is_finite():
			_erase = event.shift_pressed
			_notice = ""
			_stroke = _scope(_state.records, _selected.id)
			var limit: int = Brush.AREA_LIMIT - _stroke.total + _stroke.polygons.size()
			_dragging = _brush.begin_areas(_stroke.polygons, start, _radius, _erase, limit)
			if _dragging:
				_refresh()
			else:
				_notify({"error": _brush.finish().get("error", "Choose a valid position on the terrain.")})
	redraw.emit()
	return true


func _radial_text(canvas: Node2D, at: Vector2, title: String, subtitle: String, ink: Color) -> void:
	var font := ThemeDB.fallback_font
	var size := maxi(9, roundi(14 * _radial_scale))
	for line in [title, subtitle]:
		var shift := -3 if line == title else size
		var width := font.get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
		canvas.draw_string(font, (at + Vector2(-width * 0.5, shift)).round(), line, HORIZONTAL_ALIGNMENT_LEFT, -1, size, ink)


func _draw_radial(canvas: Node2D, falloff: float) -> void:
	var accent := Color("#70e1d6")
	var radius := (RADIAL_RADIUS + DEAD_ZONE) * 0.5 * _radial_scale
	var width := (RADIAL_RADIUS - DEAD_ZONE) * _radial_scale - 2
	canvas.draw_circle(_radial_center, RADIAL_RADIUS * _radial_scale + 2, Color("#11171ef7"), true, -1, true)
	for i in FALLOFF_METRES.size():
		var axis := (i - 1) * PI * 0.5
		var start := axis - PI * 0.25 + 0.012
		var end := axis + PI * 0.25 - 0.012
		var hover := i == _radial_choice
		canvas.draw_arc(_radial_center, radius, start, end, 36, accent if hover else Color("#21303e"), width, true)
		if is_equal_approx(falloff, FALLOFF_METRES[i]):
			canvas.draw_arc(_radial_center, radius + width * 0.5 - 2, start, end, 36, accent, 3, true)
		_radial_text(canvas, _radial_center + Vector2.from_angle(axis) * radius, FALLOFF_NAMES[i],
				"%d m" % FALLOFF_METRES[i], Color("#101820") if hover else Color.WHITE)
	if _radial_choice >= 0:
		_radial_text(canvas, _radial_center, "Release", "F", accent)
	else:
		_radial_text(canvas, _radial_center, "Esc", "Cancel", Color.WHITE)


func draw(canvas: Node2D, ground_height: Callable) -> void:
	if not _painting:
		return
	var tint := Color.from_string(_selected.get("color", ""), Color.SKY_BLUE)
	var falloff := float(_selected.get("falloff", 0.0))
	if _radial_center.is_finite():
		_draw_radial(canvas, falloff)
		return
	var label := "%s   %s   %.1f m   ·   F  Transition %.1f m" % [_selected.get("name", "Region"),
			"Erase" if _erase else "Paint", _radius, falloff]
	var font := ThemeDB.fallback_font
	var width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 24
	canvas.draw_rect(Rect2(12, 12, width, 29), Color("#101720ec"))
	canvas.draw_rect(Rect2(12, 12, 4, 29), tint)
	canvas.draw_string(font, Vector2(24, 32), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color.WHITE)
	if not _notice.is_empty():
		var size := font.get_string_size(_notice, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x + 24
		canvas.draw_rect(Rect2(12, 45, size, 29), Color("#101720ec"))
		canvas.draw_string(font, Vector2(24, 65), _notice, HORIZONTAL_ALIGNMENT_LEFT, -1, 14, Color("#ffda93"))
	if not _hover.is_finite():
		return
	var ring := PackedVector2Array()
	for i in 49:
		var axis := Vector2.from_angle(i * TAU / 48.0)
		var point := _hover + Vector3(axis.x, 0, axis.y) * _radius
		point.y = ground_height.call(point, _hover.y)
		if _camera.is_position_behind(point):
			return
		ring.append(_camera.unproject_position(point))
	canvas.draw_polyline(ring, Color("#12151bca"), 4, true)
	canvas.draw_polyline(ring, Color.SALMON if _erase else tint.lightened(0.35), 2, true)


func shutdown() -> void:
	_overlay.shutdown()
