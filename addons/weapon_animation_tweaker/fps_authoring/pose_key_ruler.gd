@tool
extends "res://addons/weapon_animation_tweaker/timeline.gd"
## Adds direct pose-key editing to the shared time ruler.

signal pose_keys_moved(from_times: PackedFloat64Array, to_times: PackedFloat64Array)
signal pose_keys_deleted(times: PackedFloat64Array)
signal pose_keys_duplicated(from_times: PackedFloat64Array, to_times: PackedFloat64Array)
signal pose_keys_copied(times: PackedFloat64Array)
signal pose_keys_pasted(time: float)
signal pose_key_selection_changed(times: PackedFloat64Array)

const Frames = preload("authoring_frames.gd")
const DRAG_THRESHOLD := 4.0
const DIAMOND_RADIUS := 6.0
const MIN_MINOR_TICK_SPACING := 6.0
const FRAME_PRECISION := 0.000001

enum PointerTool { NONE, DUPLICATE, BOX }

var _selected_times := PackedFloat64Array()
var _selection_anchor := NAN
var _pressed_time := NAN
var _pending_times := PackedFloat64Array()
var _press_x := 0.0
var _moving_pose := false
var _replace_on_release := false
var _box_selecting := false
var _box_x := 0.0
var _pointer_tool := PointerTool.NONE
var _last_mouse_x := NAN
var _duplicate_sources := PackedFloat64Array()


func _ready() -> void:
	super._ready()
	set_process_input(false)


func set_key_times(times: PackedFloat64Array) -> void:
	super.set_key_times(times)
	var anchor := _selection_anchor
	select_pose_keys(_selected_times)
	if anchor in _selected_times:
		_selection_anchor = anchor
	if not is_nan(_pressed_time) and not _selected_times.has(_pressed_time):
		_reset_pose_pointer()


## Select saved pose diamonds. The first time is the anchor for subsequent range selection.
func select_pose_keys(times: PackedFloat64Array) -> void:
	var selected := PackedFloat64Array()
	var anchor := NAN
	for time in times:
		var key_time := _matching_key_time(time)
		if is_nan(key_time) or selected.has(key_time):
			continue
		if selected.is_empty():
			anchor = key_time
		selected.append(key_time)
	selected.sort()
	_set_pose_selection(selected, anchor)


## Return the selected pose timestamps in timeline order.
func get_selected_pose_keys() -> PackedFloat64Array:
	return _selected_times.duplicate()


func _set_pose_selection(times: PackedFloat64Array, anchor: float) -> void:
	var changed := times != _selected_times
	_selected_times = times
	_selection_anchor = anchor
	queue_redraw()
	if changed:
		pose_key_selection_changed.emit(get_selected_pose_keys())


func _matching_key_time(time: float) -> float:
	var index := _key_times.bsearch(time)
	if index < _key_times.size() and is_equal_approx(_key_times[index], time):
		return _key_times[index]
	if index > 0 and is_equal_approx(_key_times[index - 1], time):
		return _key_times[index - 1]
	return NAN


func clear_pose_selection() -> void:
	_set_pointer_tool(PointerTool.NONE)
	select_pose_keys(PackedFloat64Array())
	_reset_pose_pointer()


func _cancel_pointer() -> void:
	super._cancel_pointer()
	_set_pointer_tool(PointerTool.NONE)
	_reset_pose_pointer()


func _reset_pose_pointer() -> void:
	_pressed_time = NAN
	_pending_times.clear()
	_moving_pose = false
	_replace_on_release = false
	_box_selecting = false
	queue_redraw()


func delete_selected_pose() -> bool:
	if not editable or _selected_times.is_empty():
		return false
	pose_keys_deleted.emit(_selected_times.duplicate())
	return true


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouse:
		_last_mouse_x = event.position.x
	if event is InputEventKey and _handle_pose_shortcut(event):
		accept_event()
		return
	if event is InputEventKey and event.keycode == KEY_DELETE and not (
		event.ctrl_pressed or event.alt_pressed or event.meta_pressed or event.shift_pressed
	):
		if event.pressed and not event.echo and is_nan(_pressed_time) and not _box_selecting:
			delete_selected_pose()
		accept_event()
		return
	if event is InputEventMouseButton and editable and event.button_index == MOUSE_BUTTON_LEFT:
		if _handle_pose_pointer(event):
			accept_event()
			return
		_forward_scrub(event)
		return
	if event is InputEventMouseMotion and not is_nan(_pressed_time):
		_update_pose_drag(event)
		accept_event()
		return
	if event is InputEventMouseMotion and _box_selecting:
		_box_x = _clamp_key_band_x(event.position.x)
		queue_redraw()
		accept_event()
		return
	if event is InputEventMouseMotion and _dragging:
		_forward_scrub(event)
		return
	super._gui_input(event)


func _handle_pose_shortcut(event: InputEventKey) -> bool:
	if not editable or not event.pressed or event.echo or event.alt_pressed:
		return false
	if not is_nan(_pressed_time) or _box_selecting or _dragging or _panning:
		return false
	var command := event.ctrl_pressed or event.meta_pressed
	match event.keycode:
		KEY_D:
			if not command and event.shift_pressed and not _selected_times.is_empty():
				_start_duplicate()
				return true
		KEY_C:
			if command and not event.shift_pressed and not _selected_times.is_empty():
				pose_keys_copied.emit(get_selected_pose_keys())
				return true
		KEY_V:
			if command and not event.shift_pressed:
				pose_keys_pasted.emit(value)
				return true
		KEY_B:
			if not command and not event.shift_pressed:
				_set_pointer_tool(PointerTool.BOX)
				return true
	return false


func _set_pointer_tool(tool: PointerTool) -> void:
	if _pointer_tool == tool:
		return
	_pointer_tool = tool
	set_process_input(tool != PointerTool.NONE)
	match tool:
		PointerTool.DUPLICATE:
			mouse_default_cursor_shape = CURSOR_MOVE
		PointerTool.BOX:
			mouse_default_cursor_shape = CURSOR_CROSS
		_:
			mouse_default_cursor_shape = CURSOR_ARROW
			_duplicate_sources.clear()
			_reset_pose_pointer()


func _start_duplicate() -> void:
	drag_started.emit()
	if _selected_times.is_empty():
		drag_ended.emit(false)
		return
	_duplicate_sources = get_selected_pose_keys()
	_press_x = _last_mouse_x if is_finite(_last_mouse_x) else get_local_mouse_position().x
	_set_pointer_tool(PointerTool.DUPLICATE)
	_update_duplicate(_press_x)


func _update_duplicate(x: float) -> void:
	var direction := -1.0 if is_layout_rtl() else 1.0
	var offset := Frames.to_frame(direction * (x - _press_x) * _window_span() / _pixel_span())
	var minimum := -Frames.to_frame(_duplicate_sources[0])
	var maximum := Frames.last_frame(max_value) - Frames.to_frame(_duplicate_sources[-1])
	_pending_times.clear()
	if minimum <= maximum:
		offset = clampi(offset, minimum, maximum)
		for time in _duplicate_sources:
			_pending_times.append(Frames.to_seconds(Frames.to_frame(time) + offset))
	queue_redraw()


func _finish_duplicate(commit: bool) -> void:
	var sources := _duplicate_sources.duplicate()
	var targets := _pending_times.duplicate()
	_set_pointer_tool(PointerTool.NONE)
	var placed := commit and not targets.is_empty()
	if placed:
		pose_keys_duplicated.emit(sources, targets)
	drag_ended.emit(placed)


func _input(event: InputEvent) -> void:
	if _pointer_tool == PointerTool.NONE:
		return
	if event is InputEventMouse:
		var position: Vector2 = get_global_transform_with_canvas().affine_inverse() * event.position
		_last_mouse_x = position.x
		if event is InputEventMouseMotion:
			if _pointer_tool == PointerTool.DUPLICATE:
				_update_duplicate(position.x)
			elif _box_selecting:
				_box_x = _clamp_key_band_x(position.x)
				queue_redraw()
		elif event is InputEventMouseButton:
			_modal_mouse_button(event, position)
	elif event is InputEventKey:
		if event.pressed and not event.echo and event.keycode == KEY_ESCAPE:
			if _pointer_tool == PointerTool.DUPLICATE:
				_finish_duplicate(false)
			else:
				_set_pointer_tool(PointerTool.NONE)
	else:
		return
	get_viewport().set_input_as_handled()


func _modal_mouse_button(event: InputEventMouseButton, position: Vector2) -> void:
	if event.button_index == MOUSE_BUTTON_RIGHT and event.pressed:
		if _pointer_tool == PointerTool.DUPLICATE:
			_finish_duplicate(false)
		else:
			_set_pointer_tool(PointerTool.NONE)
		return
	if event.button_index != MOUSE_BUTTON_LEFT:
		return
	if _pointer_tool == PointerTool.DUPLICATE and event.pressed:
		_update_duplicate(position.x)
		_finish_duplicate(true)
	elif _pointer_tool == PointerTool.BOX:
		if event.pressed:
			if not Rect2(Vector2.ZERO, size).has_point(position):
				_set_pointer_tool(PointerTool.NONE)
				return
			_box_selecting = true
			_press_x = _clamp_key_band_x(position.x)
			_box_x = _press_x
		elif _box_selecting:
			_finish_box_selection(position.x, event.ctrl_pressed or event.meta_pressed, event.shift_pressed)
			_set_pointer_tool(PointerTool.NONE)


func _handle_pose_pointer(event: InputEventMouseButton) -> bool:
	if not event.pressed:
		if not is_nan(_pressed_time):
			_finish_pose_drag()
			return true
		if _box_selecting:
			_finish_box_selection(event.position.x, event.ctrl_pressed or event.meta_pressed, event.shift_pressed)
			return true
		return false
	var key_time := _pose_key_at(event.position)
	if not is_nan(key_time):
		_press_pose_key(key_time, event)
		return true
	if event.position.y >= _key_band_top() and is_equal_approx(_clamp_key_band_x(event.position.x), event.position.x):
		grab_focus()
		_box_selecting = true
		_press_x = event.position.x
		_box_x = _press_x
		return true
	return false


func _press_pose_key(time: float, event: InputEventMouseButton) -> void:
	grab_focus()
	var toggle := event.ctrl_pressed or event.meta_pressed
	_replace_on_release = not (toggle or event.shift_pressed) and _selected_times.has(time)
	if event.shift_pressed:
		var anchor := _selection_anchor if not is_nan(_selection_anchor) else time
		var selection := _selected_times.duplicate()
		selection.append_array(_keys_in_range(anchor, time))
		select_pose_keys(selection)
		_selection_anchor = anchor
	elif toggle:
		var selection := get_selected_pose_keys()
		var index := selection.find(time)
		if index >= 0:
			selection.remove_at(index)
			var anchor := _selection_anchor
			if anchor == time:
				anchor = selection[-1] if not selection.is_empty() else NAN
			_set_pose_selection(selection, anchor)
			return
		selection.append(time)
		selection.sort()
		_set_pose_selection(selection, time)
	elif not _replace_on_release:
		select_pose_keys(PackedFloat64Array([time]))
	else:
		_selection_anchor = time
	_pressed_time = time
	_press_x = event.position.x
	drag_started.emit()
	value = _snap_edit_time(time)
	queue_redraw()


func _update_pose_drag(event: InputEventMouseMotion) -> void:
	var displacement := event.position.x - _press_x
	if absf(displacement) >= DRAG_THRESHOLD:
		_moving_pose = true
	if not _moving_pose:
		return
	var anchor_frame := Frames.to_frame(_pressed_time)
	var target := _time_on_frame(x_at_time(_pressed_time) + displacement, not event.shift_pressed)
	var minimum := -Frames.to_frame(_selected_times[0])
	var maximum := Frames.last_frame(max_value) - Frames.to_frame(_selected_times[-1])
	_pending_times.clear()
	if minimum <= maximum:
		var offset := clampi(Frames.to_frame(target) - anchor_frame, minimum, maximum)
		for time in _dragged_sources():
			_pending_times.append(Frames.to_seconds(Frames.to_frame(time) + offset))
	queue_redraw()


func _dragged_sources() -> PackedFloat64Array:
	var times := PackedFloat64Array([_pressed_time])
	for time in _selected_times:
		if time != _pressed_time:
			times.append(time)
	return times


func _finish_pose_drag() -> void:
	var anchor := _pressed_time
	var sources := _dragged_sources()
	var destinations := _pending_times.duplicate()
	var changed := false
	for index in destinations.size():
		if not is_equal_approx(sources[index], destinations[index]):
			changed = true
			break
	var replace := _replace_on_release and not _moving_pose
	_reset_pose_pointer()
	if changed:
		pose_keys_moved.emit(sources, destinations)
	elif replace:
		select_pose_keys(PackedFloat64Array([anchor]))
	drag_ended.emit(changed)


func _finish_box_selection(x: float, toggle: bool, extend: bool) -> void:
	var end_x := _clamp_key_band_x(x)
	if absf(end_x - _press_x) >= DRAG_THRESHOLD:
		var start := time_at_x(_press_x)
		var end := time_at_x(end_x)
		var times := get_selected_pose_keys() if toggle or extend else PackedFloat64Array()
		for time in _keys_in_range(start, end):
			if toggle and times.has(time):
				times.remove_at(times.find(time))
			else:
				times.append(time)
		select_pose_keys(times)
	elif not toggle and not extend:
		scrub_track_at(end_x, true)
	_reset_pose_pointer()


func _keys_in_range(start: float, end: float) -> PackedFloat64Array:
	var first := _key_times.bsearch(minf(start, end) - FRAME_PRECISION)
	var after := _key_times.bsearch(maxf(start, end) + FRAME_PRECISION, false)
	return _key_times.slice(first, after)


func _key_band_top() -> float:
	return float(get_theme_default_font_size()) + 12.0


func _clamp_key_band_x(x: float) -> float:
	return clampf(x, _leading_space + INSET, _leading_space + INSET + _pixel_span())


func _forward_scrub(event: InputEventMouse) -> void:
	# Shift targets nearby authored keys. The normal scrub still lands on a frame.
	var scrub_event := event.duplicate() as InputEventMouse
	scrub_event.ctrl_pressed = not event.shift_pressed
	super._gui_input(scrub_event)


func _scrub(x: float, free: bool) -> void:
	value = _time_on_frame(x, free)


func _time_on_frame(x: float, free: bool) -> float:
	var time := time_at_x(x)
	if not free:
		var visible := visible_time_range()
		var nearest := _nearest_key(time, visible.x, visible.y)
		if absf(x_at_time(nearest) - x) <= DIAMOND_RADIUS * 2.0:
			time = nearest
	return _snap_edit_time(time)


func _snap_edit_time(time: float) -> float:
	return Frames.snap_in_clip(time, max_value)


func _move_with_key(direction: int, _free: bool) -> void:
	value = _snap_edit_time(Frames.to_seconds(Frames.to_frame(value) + direction))
	_keep_playhead_visible()


func step_keyframe(direction: int) -> void:
	if direction == 0:
		return
	var frame := Frames.to_frame(value)
	var index := _key_times.bsearch(value) - int(direction < 0)
	while index >= 0 and index < _key_times.size():
		var time := _snap_edit_time(_key_times[index])
		if (Frames.to_frame(time) - frame) * direction > 0:
			value = time
			break
		index += direction
	_keep_playhead_visible()


func major_tick_step() -> float:
	var font := get_theme_default_font()
	var last_frame := str(Frames.to_frame(max_value))
	var width := font.get_string_size(last_frame, HORIZONTAL_ALIGNMENT_LEFT, -1, get_theme_default_font_size()).x
	var frames_per_pixel := _window_span() * Frames.FPS / _pixel_span()
	var minimum := maxf(36.0, width + 14.0) * frames_per_pixel
	return Frames.to_seconds(_major_step_frames(minimum))


func _major_step_frames(minimum: float) -> int:
	for interval: int in [1, 2, 5, 10, 15, Frames.FPS]:
		if interval >= minimum:
			return interval
	return roundi(_ruler_step(minimum / Frames.FPS)) * Frames.FPS


func _update_readout() -> void:
	if not is_instance_valid(_time_readout):
		return
	var reading := "Frame — / —"
	if editable:
		reading = "Frame %d / %d" % [Frames.to_frame(value), Frames.last_frame(max_value)]
	if _time_readout.text != reading:
		_time_readout.text = reading


func _pose_key_at(point: Vector2) -> float:
	if absf(point.y - _pose_key_y()) > DIAMOND_RADIUS or _key_times.is_empty():
		return NAN
	var span := visible_time_range()
	var time := _nearest_key(time_at_x(point.x), span.x, span.y)
	if _key_times.has(time) and absf(point.x - x_at_time(time)) <= DIAMOND_RADIUS:
		return time
	return NAN


func _pose_key_y() -> float:
	return (_key_band_top() + size.y) * 0.5


func _draw() -> void:
	super._draw()
	var color := _timeline_color(&"selected_key", Color.WHITE)
	if _box_selecting and absf(_box_x - _press_x) >= DRAG_THRESHOLD:
		var left := minf(_box_x, _press_x)
		var area := Rect2(left, _key_band_top(), absf(_box_x - _press_x), size.y - _key_band_top() - 1.0)
		draw_rect(area, Color(color, 0.15))
		draw_rect(area, Color(color, 0.72), false)
	if _pointer_tool == PointerTool.DUPLICATE:
		_draw_pose_diamonds(_selected_times, Color(color, 0.45))
	var times := _pending_times if not _pending_times.is_empty() else _selected_times
	_draw_pose_diamonds(times, color)


func _draw_pose_diamonds(times: PackedFloat64Array, color: Color) -> void:
	var span := visible_time_range()
	for time in times:
		if time < span.x or time > span.y:
			continue
		var center := Vector2(x_at_time(time), _pose_key_y())
		var corners := PackedVector2Array([
			center + Vector2.UP * DIAMOND_RADIUS,
			center + Vector2.RIGHT * DIAMOND_RADIUS,
			center + Vector2.DOWN * DIAMOND_RADIUS,
			center + Vector2.LEFT * DIAMOND_RADIUS,
		])
		draw_colored_polygon(corners, color)


func _draw_ruler(font: Font, font_size: int, color: Color, span: float, axis_y: float) -> void:
	var major_step := Frames.to_frame(major_tick_step())
	var pixels_per_frame := _pixel_span() * Frames.STEP / span
	var minor_step := major_step
	for subdivision: int in [major_step, 5, 3, 2]:
		if major_step % subdivision == 0 and pixels_per_frame * (float(major_step) / subdivision) >= MIN_MINOR_TICK_SPACING:
			minor_step = roundi(float(major_step) / subdivision)
			break
	var first := ceili((_window_start * Frames.FPS - FRAME_PRECISION) / minor_step) * minor_step
	var last := floori((_window_start + span) * Frames.FPS + FRAME_PRECISION)
	var major_color := _timeline_color(&"tick_major", Color(color, color.a * 0.43))
	var minor_color := _timeline_color(&"tick_minor", Color(color, color.a * 0.22))
	var rtl := is_layout_rtl()
	var right := size.x - _trailing_space
	var label_left := _leading_space + 5.0
	var label_boundary := right if rtl else _leading_space
	draw_line(Vector2(_leading_space + INSET, axis_y), Vector2(right - INSET, axis_y), major_color)
	for frame in range(first, last + 1, minor_step):
		var x := roundf(_x_at(Frames.to_seconds(frame), span)) + 0.5
		if frame % major_step != 0:
			draw_line(Vector2(x, axis_y - 3.0), Vector2(x, axis_y), minor_color)
			continue
		draw_line(Vector2(x, axis_y - 6.0), Vector2(x, axis_y), major_color)
		var label := str(frame)
		var width := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
		var text_x := clampf(x - width * 0.5, label_left, maxf(label_left, right - width - 5.0))
		if (rtl and text_x + width > label_boundary) or (not rtl and text_x < label_boundary):
			continue
		draw_string(font, Vector2(text_x, axis_y - 8.0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)
		label_boundary = text_x - 6.0 if rtl else text_x + width + 6.0


func _draw_loop_region(color: Color, span: float, axis_y: float) -> void:
	var window_end := _window_start + span
	var start := maxf(_loop_start, _window_start)
	var end := minf(_loop_end, window_end)
	if end <= start:
		return
	var start_x := _x_at(start, span)
	var end_x := _x_at(end, span)
	var bottom := size.y - 2.0
	draw_rect(Rect2(minf(start_x, end_x), axis_y, absf(end_x - start_x), bottom - axis_y), Color(color, 0.09))
	if start == _loop_start:
		draw_line(Vector2(start_x, axis_y), Vector2(start_x, bottom), _timeline_color(&"range_start", color), 2.0)
	if end == _loop_end:
		draw_line(Vector2(end_x, axis_y), Vector2(end_x, bottom), _timeline_color(&"range_end", color), 2.0)
