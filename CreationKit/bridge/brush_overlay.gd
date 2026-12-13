extends RefCounted

# Screen-space feedback only. Never resolve a resource or query Terrain from
# draw(): the controller supplies metadata when the palette/layer stack changes.
const HOLD_MS := 150
const FADE_MS := 750
const SCULPT := Color("#ffdb83")
const PAINT := Color("#63e2df")
const REMOVE := Color("#ff9a88")
const TEXT := Color("#f3f6fa")
const MUTED := Color("#bac8d7")
const BACK := Color("#111922ed")
const TITLE := {"region_selection": "Edit Mask", "subtract": "Erase Mask",
		"visibility": "Hide Surface", "restore_visibility": "Show Surface",
		"no_material": "No Material"}

var mode := "compact"
var tool := ""
var paint := false
var tint := SCULPT
var hint := ""
var last_change_ms := 0
var panel_rect := Rect2()
var layer_rect := Rect2()
var material_name := ""
var thumbnail: Texture2D
var layer_name := ""
var navigating := false

var _layer_locked := false
var _material_color := Color.GRAY
var _title := ""
var _strength := 0.0
var _radius := 0.0
var _falloff := 0.0
var _opacity := 0.0
var _background := StyleBoxFlat.new()
var _badge: Node2D
var _layer: Node2D
var _dirty := true
var _last_cursor := Vector2.INF
var _badge_size := Vector2.ZERO
var _screen := Rect2()


func attach(canvas: Node2D) -> void:
	# Keep the draw lists for text, icons and swatches. Moving the brush
	# changes only the badge transform, independent of the terrain outline.
	_layer = Node2D.new()
	_badge = Node2D.new()
	_layer.draw.connect(_draw_layer)
	_badge.draw.connect(_draw_badge)
	for child in [_layer, _badge]:
		child.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
		child.visible = false
		canvas.add_child(child)


func _init() -> void:
	_background.set_corner_radius_all(6)
	_background.set_border_width_all(1)
	_background.shadow_size = 3
	_background.shadow_offset = Vector2(0, 1)


func set_mode(value: String) -> void:
	if value not in ["compact", "full", "minimal", "off"]:
		value = "compact"
	if value != mode:
		mode = value
		reset()


func reset() -> void:
	_dirty = true
	hint = ""
	_opacity = 0.0
	clear_rects()


func clear_rects() -> void:
	panel_rect = Rect2()
	layer_rect = Rect2()


func set_layers(stack: Dictionary) -> void:
	_dirty = true
	layer_name = ""
	_layer_locked = false
	for row: Dictionary in stack.get("layers", []):
		if row.id == stack.active:
			layer_name = row.name
			_layer_locked = row.locked or not row.visible or row.blend == 2
			break


func _effective_tool(key: String, shift: bool) -> String:
	# Match _sample_terrain_brush. In particular Shift does not turn paint
	# smoothing, noise or flattening into a paint eraser.
	if not shift:
		return key
	match key:
		"raise": return "lower"
		"lower": return "raise"
		"paint": return "erase"
		"region_selection": return "subtract"
		"visibility": return "restore_visibility"
	return key


func sync(is_paint: bool, key: String, shift: bool, radius: float, strength: float, falloff: float,
		material: Material, title: String) -> void:
	_dirty = true
	var effective := "no_material" if is_paint and not material else _effective_tool(key, shift)
	var changed := ""
	if not tool.is_empty():
		if not is_equal_approx(radius, _radius):
			changed = "radius"
		elif not is_equal_approx(strength, _strength):
			changed = "strength"
		elif not is_equal_approx(falloff, _falloff):
			changed = "falloff"
		elif mode == "minimal" and (tool != effective or paint != is_paint or (is_paint and material_name != title)):
			changed = "tool"
	tool = effective
	_title = TITLE.get(tool, tool.capitalize())
	paint = is_paint
	tint = PAINT if paint else SCULPT
	if tool in ["lower", "erase", "subtract", "no_material", "visibility"]:
		tint = REMOVE
	_radius = radius
	_strength = strength
	_falloff = falloff
	material_name = title
	thumbnail = material.albedo_texture if material is BaseMaterial3D else null
	_material_color = material.albedo_color if material is BaseMaterial3D else Color.GRAY
	if changed.is_empty() or mode == "off" or navigating:
		return
	# Releasing Shift after a radius wheel step must not replace its meter.
	if changed == "tool" and hint not in ["", "tool"] and Time.get_ticks_msec() - last_change_ms < HOLD_MS:
		return
	hint = changed
	last_change_ms = Time.get_ticks_msec()
	_opacity = 1.0


func tick(in_navigation: bool) -> bool:
	if in_navigation != navigating:
		navigating = in_navigation
		reset()
		return true
	if hint.is_empty():
		return false
	var previous := _opacity
	var age := Time.get_ticks_msec() - last_change_ms
	_opacity = 1.0 - smoothstep(HOLD_MS, HOLD_MS + FADE_MS, age)
	if _opacity <= 0.0:
		hint = ""
	if previous != _opacity:
		_dirty = true
	return false


func display(enabled: bool, cursor: Vector2) -> void:
	if not is_instance_valid(_badge):
		return
	if not enabled or navigating or mode == "off":
		if _badge.visible or _layer.visible:
			_badge.hide()
			_layer.hide()
			clear_rects()
			_dirty = true
		return
	var screen := _badge.get_viewport_rect().grow(-6)
	if not _dirty and _screen == screen and cursor == _last_cursor:
		return
	_last_cursor = cursor
	if _dirty or _screen != screen:
		_dirty = false
		_screen = screen
		_layout(screen)
	var size := _badge_size
	if size.x == 0 or not cursor.is_finite() or not _badge.get_viewport_rect().has_point(cursor):
		_badge.hide()
		panel_rect = Rect2()
		return
	_position(cursor, screen, size)


func _layout(screen: Rect2) -> void:
	_badge_size = Vector2.ZERO
	clear_rects()
	if screen.size.x < 160 or screen.size.y < 48:
		_layer.hide()
		return
	var show_tool := mode != "minimal" or hint == "tool"
	var show_meter := hint in ["radius", "strength", "falloff"]
	var full := mode == "full" and screen.size.y >= (114 if show_meter else 66)
	var height := (66.0 if full else 34.0) if show_tool else 0.0
	if show_meter:
		height += 48 if show_tool else 44
		if height > screen.size.y:
			show_tool = false
			height = 44
	_layer.visible = mode != "minimal" and not layer_name.is_empty() and screen.size.y >= height + 36
	if _layer.visible:
		var label := layer_name + (" (read only)" if _layer_locked else "")
		layer_rect = Rect2(screen.position + Vector2(6, 6), Vector2(minf(_width(label, 12) + 38, minf(screen.size.x - 12, 284)), 26))
		_layer.queue_redraw()
	if not show_tool and not show_meter:
		return
	var swatch := paint and tool != "no_material"
	var width := _width(_title, 14) + 99.0 + (28.0 if swatch else 0.0)
	if full:
		width = maxf(width, maxf(238.0, _width(material_name, 12) + 98.0) if swatch else 238.0)
	if show_meter:
		width = maxf(width, 192)
	width = minf(width, screen.size.x)
	_badge_size = Vector2(width, height)
	_badge.queue_redraw()


func _position(cursor: Vector2, screen: Rect2, size: Vector2) -> void:
	var width := size.x
	var height := size.y
	var at := cursor + Vector2(19, 21)
	if at.x + width > screen.end.x:
		at.x = cursor.x - width - 19
	if at.y + height > screen.end.y:
		at.y = cursor.y - height - 21
	at = at.clamp(screen.position, (screen.end - size).max(screen.position)).round()
	panel_rect = Rect2(at, size)
	if panel_rect.intersects(layer_rect):
		# Keep the cursor label legible on a small viewport near the top left.
		at.y = layer_rect.end.y + 4
		panel_rect.position = at
	_badge.position = at
	_badge.show()


func _draw_badge() -> void:
	var canvas := _badge
	var at := Vector2.ZERO
	var width := _badge_size.x
	var height := _badge_size.y
	var show_meter := hint in ["radius", "strength", "falloff"]
	var show_tool := height > 44 if show_meter else height > 0
	var full := height >= (114 if show_meter else 66)
	var swatch := paint and tool != "no_material"
	if show_tool:
		var alpha := _opacity if mode == "minimal" else 1.0
		_panel(canvas, Rect2(at, Vector2(width, 66 if full else 34)), alpha)
		_icon(canvas, at + Vector2(18, 17), Color(tint, alpha))
		var x := 34.0
		if swatch:
			var thumb := Rect2(at + Vector2(x, 6), Vector2(22, 22))
			canvas.draw_rect(thumb.grow(1), Color(tint, 0.5 * alpha))
			var color := Color(_material_color, alpha)
			if thumbnail:
				canvas.draw_texture_rect(thumbnail, thumb, false, color)
			else:
				canvas.draw_rect(thumb, color)
			x += 28
		_text(canvas, at + Vector2(x, 22), _title, 14, Color(TEXT, alpha), width - x - 53)
		_right(canvas, at + Vector2(width - 10, 22), _percent(_strength), 14, Color(tint, alpha))
		if full:
			_meter(canvas, at + Vector2(11, 33), width - 22, 3, _strength, 1.0)
			_text(canvas, at + Vector2(11, 55), material_name if swatch else ("Paint" if paint else "Sculpt"),
					12, MUTED, width - 94)
			_right(canvas, at + Vector2(width - 11, 55), _meters(), 12, TEXT)
	if show_meter:
		var origin := at + Vector2(0, height - 44)
		_panel(canvas, Rect2(origin, Vector2(width, 44)), _opacity)
		var value := _strength if hint == "strength" else _falloff
		var label := _meters() if hint == "radius" else _percent(value)
		# The radius control doubles every 100 px. Use the same logarithmic
		# scale so changing a small brush visibly moves the bar.
		if hint == "radius":
			value = log(_radius / 0.1) / log(128.0 / 0.1)
		_text(canvas, origin + Vector2(11, 21), hint.capitalize(), 14, Color(TEXT, _opacity))
		_right(canvas, origin + Vector2(width - 11, 21), label, 15, Color(tint, _opacity))
		_meter(canvas, origin + Vector2(11, 29), width - 22, 6, value, _opacity)


func _draw_layer() -> void:
	var canvas := _layer
	var label := layer_name + (" (read only)" if _layer_locked else "")
	var width := layer_rect.size.x
	var at := layer_rect.position
	_panel(canvas, layer_rect, 0.86)
	var ink := REMOVE if _layer_locked else MUTED
	for dy in [0, 4]:
		canvas.draw_polyline(PackedVector2Array([at + Vector2(8, 11 + dy), at + Vector2(15, 15 + dy),
				at + Vector2(22, 11 + dy)]), ink, 1.5, true)
	canvas.draw_polyline(PackedVector2Array([at + Vector2(8, 11), at + Vector2(15, 7), at + Vector2(22, 11)]), ink, 1.5, true)
	_text(canvas, at + Vector2(28, 17), label, 12, ink, width - 36)


func _panel(canvas: Node2D, rect: Rect2, alpha: float) -> void:
	_background.bg_color = Color(BACK, BACK.a * alpha)
	_background.border_color = Color(MUTED, 0.25 * alpha)
	_background.shadow_color = Color(Color.BLACK, 0.28 * alpha)
	canvas.draw_style_box(_background, rect)


func _meter(canvas: Node2D, at: Vector2, width: float, height: int, value: float, alpha: float) -> void:
	canvas.draw_rect(Rect2(at, Vector2(width, height)), Color(MUTED, 0.25 * alpha))
	canvas.draw_rect(Rect2(at, Vector2(roundf(width * value), height)), Color(tint, alpha))


func _meters() -> String:
	return String.num(_radius, 2) + " m"


func _percent(value: float) -> String:
	return str(roundi(value * 100)) + "%"


func _width(label: String, pixels: int) -> float:
	return ceilf(ThemeDB.fallback_font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, pixels).x)


func _right(canvas: Node2D, at: Vector2, label: String, pixels: int, ink: Color) -> void:
	_text(canvas, at - Vector2(_width(label, pixels), 0), label, pixels, ink)


func _text(canvas: Node2D, at: Vector2, label: String, pixels: int, ink: Color, width := -1.0) -> void:
	canvas.draw_string(ThemeDB.fallback_font, at, label, HORIZONTAL_ALIGNMENT_LEFT, width, pixels, ink)


# Local 20 px glyphs keep the shape and weight independent of the UI font.
func _icon(canvas: Node2D, at: Vector2, ink: Color) -> void:
	canvas.draw_set_transform(at)
	match tool:
		"raise", "lower":
			var sign_y := -1 if tool == "raise" else 1
			_stroke(canvas, ink, [Vector2(-6, sign_y * 2), Vector2(0, sign_y * 8), Vector2(6, sign_y * 2)])
			canvas.draw_line(Vector2(0, sign_y * 8), Vector2(0, -sign_y * 4), ink, 2)
			canvas.draw_line(Vector2(-8, -sign_y * 7), Vector2(8, -sign_y * 7), ink, 2)
		"paint":
			_stroke(canvas, ink, [Vector2(-5, 0), Vector2(6, -8), Vector2(8, -6), Vector2(0, 5), Vector2(-5, 0)])
			_stroke(canvas, ink, [Vector2(-5, 1), Vector2(-8, 8), Vector2(-2, 7), Vector2(0, 5)])
		"smooth":
			for dy in [-3, 3]:
				_stroke(canvas, ink, [Vector2(-9, dy), Vector2(-6, dy - 2), Vector2(-3, dy - 2),
						Vector2(3, dy + 2), Vector2(6, dy + 2), Vector2(9, dy)])
		"flatten":
			_stroke(canvas, ink, [Vector2(-9, 6), Vector2(-5, 0), Vector2(5, 0), Vector2(9, 6)])
			canvas.draw_line(Vector2(-8, -5), Vector2(8, -5), ink, 2)
		"ramp":
			_stroke(canvas, ink, [Vector2(-9, 6), Vector2(-6, 6), Vector2(6, -6), Vector2(9, -6)])
			_stroke(canvas, ink, [Vector2(-1, 6), Vector2(6, 6), Vector2(6, -1)])
		"ridge":
			_stroke(canvas, ink, [Vector2(-9, 6), Vector2(-3, -6), Vector2(3, 6)])
			_stroke(canvas, ink, [Vector2(0, 0), Vector2(4, -4), Vector2(9, 6)])
		"erosion":
			_stroke(canvas, ink, [Vector2(-9, 6), Vector2(-4, -5), Vector2(0, 0), Vector2(6, 2)])
			canvas.draw_circle(Vector2(3, 5), 1.4, ink)
			canvas.draw_circle(Vector2(8, 7), 1.4, ink)
			canvas.draw_circle(Vector2(6, -4), 1.4, ink)
		"hydro_erosion":
			_stroke(canvas, ink, [Vector2(-6, 2), Vector2(-5, -1), Vector2(0, -8), Vector2(5, -1), Vector2(6, 2)])
			canvas.draw_arc(Vector2(0, 2), 6, 0, PI, 16, ink, 2, true)
		"noise":
			_stroke(canvas, ink, [Vector2(-9, 1), Vector2(-6, -3), Vector2(-3, 6), Vector2(0, -7),
					Vector2(3, 3), Vector2(6, -2), Vector2(9, 1)])
		"visibility", "restore_visibility":
			_stroke(canvas, ink, [Vector2(-9, 0), Vector2(-4, -4), Vector2(0, -5), Vector2(4, -4),
					Vector2(9, 0), Vector2(4, 4), Vector2(0, 5), Vector2(-4, 4), Vector2(-9, 0)])
			canvas.draw_circle(Vector2.ZERO, 2, ink)
			if tool == "visibility":
				canvas.draw_line(Vector2(-7, 7), Vector2(7, -7), ink, 2, true)
		"region_selection", "subtract":
			for corner in [Vector2(-8, -8), Vector2(8, -8), Vector2(8, 8), Vector2(-8, 8)]:
				_stroke(canvas, ink, [corner * Vector2(0.5, 1), corner, corner * Vector2(1, 0.5)])
			canvas.draw_line(Vector2(-4, 0), Vector2(4, 0), ink, 2)
			if tool == "region_selection":
				canvas.draw_line(Vector2(0, -4), Vector2(0, 4), ink, 2)
		"erase":
			_stroke(canvas, ink, [Vector2(-4, 7), Vector2(-9, 2), Vector2(1, -8), Vector2(8, -1),
					Vector2(0, 7), Vector2(-4, 7), Vector2(9, 7)])
			canvas.draw_line(Vector2(-5, -2), Vector2(2, 5), ink, 2, true)
		"no_material":
			canvas.draw_arc(Vector2.ZERO, 8, 0, TAU, 28, ink, 2, true)
			canvas.draw_line(Vector2(-6, 6), Vector2(6, -6), ink, 2, true)
	canvas.draw_set_transform(Vector2.ZERO)


func _stroke(canvas: Node2D, ink: Color, points: PackedVector2Array) -> void:
	canvas.draw_polyline(points, ink, 2, true)
