extends RefCounted

# Handles 0..2 are world axes. Handles 3..5 are planes normal to those axes.
const NONE := -1
const CENTER := 6
const AXES := [Vector3.RIGHT, Vector3.UP, Vector3.BACK]
const NAMES := ["X", "Y", "Z"]
const COLORS := [Color("#ff6469"), Color("#75e58d"), Color("#64b0ff")]
const HOT := Color("#ffe28a")
const INK := Color("#101720")
const SIZE := 100.0
const RADIUS := 0.8
const SEGMENTS := 72
const PICK := 7.0

var mode := "move"
var _camera: Camera3D
var _hot := NONE
var _target: Node3D
var _handle := NONE
var _before: Transform3D
var _world: Transform3D
var _to_local: Basis
var _mouse: Vector2
var _cursor: Vector2
var _normal: Vector3
var _view_plane := false
var _anchor: Vector3
var _tangent: Vector2
var _angle := 0.0
var _amount := ""

# Draw and pick share one projection. Pointer motion alone never rebuilds it.
var _view: Transform3D
var _projection: Projection
var _viewport: Vector2
var _pivot: Vector3
var _projected_mode := ""
var _center: Vector2
var _span := 0.0
var _bounds: Rect2
var _ends := PackedVector2Array()
var _labels := PackedVector2Array()
var _planes: Array[PackedVector2Array] = []
var _rings: Array[PackedVector2Array] = []


func _init(camera: Camera3D) -> void:
	_camera = camera


func set_mode(value: String) -> void:
	if value in ["move", "rotate", "scale"] and value != mode and not is_dragging():
		mode = value
		_hot = NONE


func is_dragging() -> bool:
	return is_instance_valid(_target)


func _project(node: Node3D) -> bool:
	if not is_instance_valid(node) or not node.is_inside_tree() or not node.is_visible_in_tree() \
			or not is_instance_valid(_camera) or not _camera.is_inside_tree():
		return false
	var view := _camera.get_camera_transform()
	var pivot := node.global_position
	var size := _camera.get_viewport().get_visible_rect().size
	var depth := (view.origin - pivot).dot(view.basis.z)
	if not pivot.is_finite() or depth <= _camera.near or depth > _camera.far or size.x < 1 or size.y < 1:
		return false
	var projection := _camera.get_camera_projection()
	if _projected_mode == mode and _pivot == pivot and _view == view and _projection == projection and _viewport == size:
		return Rect2(Vector2.ZERO, size).intersects(_bounds)
	_view = view
	_projection = projection
	_viewport = size
	_pivot = pivot
	_projected_mode = mode
	_center = _camera.unproject_position(pivot)
	_bounds = Rect2(_center, Vector2.ZERO)
	_span = 2.0 * SIZE / (size.y * projection.y.y)
	if _camera.projection != Camera3D.PROJECTION_ORTHOGONAL:
		_span = minf(_span, 0.8) * depth
	_ends.clear()
	_labels.clear()
	_planes.clear()
	_rings.clear()
	for i in 3:
		var axis: Vector3 = AXES[i]
		var tip := _camera.unproject_position(pivot + axis * _span)
		_ends.append(tip)
		if mode == "rotate":
			_project_ring(axis)
		else:
			_labels.append(tip + _center.direction_to(tip) * 13.0)
			if mode == "move":
				_planes.append(_project_plane(i))
		_bounds = _bounds.expand(_labels[i])
	_bounds = _bounds.grow(12.0)
	return Rect2(Vector2.ZERO, size).intersects(_bounds)


func _project_plane(i: int) -> PackedVector2Array:
	var a: Vector3 = AXES[(i + 1) % 3] * _span
	var b: Vector3 = AXES[(i + 2) % 3] * _span
	var points := PackedVector2Array()
	for uv: Vector2 in [Vector2(0.18, 0.18), Vector2(0.42, 0.18), Vector2(0.42, 0.42), Vector2(0.18, 0.42)]:
		points.append(_camera.unproject_position(_pivot + a * uv.x + b * uv.y))
		_bounds = _bounds.expand(points[-1])
	# Suppress edge-on planes rather than concealing a usable axis.
	if absf((points[1] - points[0]).cross(points[3] - points[0])) < 90.0:
		points.clear()
	return points


func _project_ring(axis: Vector3) -> void:
	var right := _view.basis.z.cross(axis)
	if right.length_squared() < 0.0001:
		right = _view.basis.y.cross(axis)
	right = right.normalized()
	var front := axis.cross(right)
	var points := PackedVector2Array()
	var label := _center
	var best := -INF
	for step in SEGMENTS + 1:
		var angle := TAU * step / SEGMENTS
		var point := _camera.unproject_position(_pivot + (right * cos(angle) + front * sin(angle)) * (_span * RADIUS))
		points.append(point)
		_bounds = _bounds.expand(point)
		if step % 3 == 0:
			var score := point.distance_to(_center)
			for other in _labels:
				score -= maxf(0.0, 49.0 - point.distance_to(other))
			if score > best:
				best = score
				label = point
	_rings.append(points)
	_labels.append(label + _center.direction_to(label) * 12.0)


func _pick(node: Node3D, cursor: Vector2) -> int:
	if not cursor.is_finite() or not _project(node) or not _bounds.has_point(cursor):
		return NONE
	if mode != "rotate" and cursor.distance_to(_center) <= 10.0:
		return CENTER
	var nearest := NONE
	var distance := PICK
	for i in 3:
		if mode != "rotate" and _center.distance_to(_ends[i]) < 22.0:
			continue
		if cursor.distance_to(_labels[i]) <= 9.0:
			return i
		if mode == "rotate":
			var ring := _rings[i]
			for j in SEGMENTS:
				var point := Geometry2D.get_closest_point_to_segment(cursor, ring[j], ring[j + 1])
				var d := point.distance_to(cursor)
				if d < distance:
					nearest = i
					distance = d
		else:
			var d := Geometry2D.get_closest_point_to_segment(cursor, _center, _ends[i]).distance_to(cursor)
			if d < distance:
				nearest = i
				distance = d
	if mode == "move" and distance > 3.0:
		for i in 3:
			if not _planes[i].is_empty() and Geometry2D.is_point_in_polygon(cursor, _planes[i]):
				return 3 + i
	return nearest


func hover(node: Node3D, cursor: Vector2) -> bool:
	if is_dragging():
		return false
	var previous := _hot
	_hot = _pick(node, cursor)
	return _hot != previous


# Work relative to the original pivot. Subtract the press contact, not the
# pivot, so grabbing an arrow or the far side of a plane never moves the prop.
func _contact(cursor: Vector2) -> Vector3:
	var origin := _camera.project_ray_origin(cursor) - _world.origin
	var direction := _camera.project_ray_normal(cursor)
	var denominator := direction.dot(_normal)
	if absf(denominator) < 0.0001:
		return Vector3.INF
	var distance := -origin.dot(_normal) / denominator
	return origin + direction * distance if distance >= 0.0 else Vector3.INF


func begin(node: Node3D, cursor: Vector2) -> bool:
	if is_dragging():
		return false
	var hit := _pick(node, cursor)
	if hit == NONE:
		return false
	_world = node.global_transform
	_before = node.transform
	if not _world.is_finite() or _world.basis.determinant() == 0.0:
		return false
	var parent := node.get_parent_node_3d()
	_to_local = parent.global_basis.inverse() if parent and not node.top_level else Basis.IDENTITY
	_mouse = cursor
	_cursor = cursor
	_angle = 0.0
	_amount = ""
	_tangent = Vector2.ZERO
	_view_plane = false
	var ray := _camera.project_ray_normal(cursor)
	if mode == "scale":
		_tangent = Vector2(1, -1) if hit == CENTER else _center.direction_to(_ends[hit])
	elif mode == "rotate":
		_normal = AXES[hit]
		# A ring seen edge-on has no stable ray intersection. Pull its near
		# side along the screen tangent instead.
		if absf(ray.dot(_normal)) < 0.1:
			_tangent = -_center.direction_to(_ends[hit]).orthogonal()
		else:
			_anchor = _contact(cursor)
			if not _anchor.is_finite() or _anchor.is_zero_approx():
				return false
	else:
		if hit == CENTER:
			_view_plane = absf(ray.y) < 0.12
			_normal = _view.basis.z if _view_plane else Vector3.UP
		elif hit >= 3:
			_normal = AXES[hit - 3]
		else:
			var axis: Vector3 = AXES[hit]
			_normal = (ray - axis * ray.dot(axis)).normalized()
		_anchor = _contact(cursor)
		if not _anchor.is_finite():
			return false
	_target = node
	_handle = hit
	_hot = hit
	return true


func clear_hover() -> bool:
	var changed := _hot != NONE
	_hot = NONE
	return changed


func update(cursor: Vector2, snap: bool) -> void:
	if not is_dragging() or not cursor.is_finite():
		return
	_cursor = cursor
	var result := _before
	if mode == "move":
		var point := _contact(cursor)
		if not point.is_finite():
			return
		var delta := (point - _anchor).slide(_normal)
		if _handle < 3:
			var axis: Vector3 = AXES[_handle]
			delta = axis * delta.dot(axis)
		if snap:
			if _view_plane:
				var local := _view.basis.transposed() * delta
				delta = _view.basis * Vector3(snappedf(local.x, 0.5), snappedf(local.y, 0.5), 0.0)
			else:
				delta = delta.snapped(Vector3.ONE * 0.5)
		result.origin += _to_local * delta
		_amount = _move_label(delta)
	elif mode == "rotate":
		if _tangent != Vector2.ZERO:
			_angle = (cursor - _mouse).dot(_tangent) / (SIZE * RADIUS)
		else:
			var point := _contact(cursor)
			if not point.is_finite() or point.is_zero_approx():
				return
			_angle += _anchor.signed_angle_to(point, _normal)
			_anchor = point
		var angle := snappedf(_angle, deg_to_rad(15.0)) if snap else _angle
		if not is_zero_approx(wrapf(angle, -PI, PI)):
			result.basis = _to_local * Basis(_normal, angle) * _world.basis
		_amount = "%s  %+.1f°" % [NAMES[_handle], rad_to_deg(angle)]
	else:
		var start := _before.basis.x.length()
		var travel := (cursor - _mouse).dot(_tangent) / SIZE
		var scale := start * pow(2.0, clampf(travel, -20.0, 20.0))
		if snap:
			scale = start + snappedf(scale - start, 0.1)
		scale = clampf(scale, 0.001, 1000.0)
		result.basis = _before.basis.scaled(Vector3.ONE * (scale / start))
		_amount = "Uniform  ×%s" % String.num(scale, 3)
	var extent := result.origin.abs()
	if result.is_finite() and extent[extent.max_axis_index()] <= 1000000.0:
		_target.transform = result


func _move_label(delta: Vector3) -> String:
	var parts := PackedStringArray()
	for i in 3:
		if _handle < 3 and i != _handle:
			continue
		if i == _handle - 3 or (_handle == CENTER and not _view_plane and i == 1):
			continue
		parts.append("%s %+.2f" % [NAMES[i], delta[i]])
	return "  ".join(parts) + " m"


func finish(cancel: bool) -> bool:
	var changed := false
	if is_dragging():
		if cancel:
			_target.transform = _before
		else:
			changed = _target.transform != _before
	_target = null
	_handle = NONE
	_hot = NONE
	_amount = ""
	return changed


func draw(canvas: Node2D, node: Node3D) -> void:
	if not _project(node):
		return
	var active := _handle if is_dragging() else _hot
	if mode == "rotate":
		_draw_rings(canvas, active)
	else:
		if mode == "move":
			for i in 3:
				var face := _planes[i]
				if face.is_empty():
					continue
				var tint: Color = HOT if active == 3 + i else COLORS[i]
				canvas.draw_colored_polygon(face, Color(tint, 0.72 if active == 3 + i else 0.25))
				var outline := face.duplicate()
				outline.append(face[0])
				canvas.draw_polyline(outline, INK, 3.5, true)
				canvas.draw_polyline(outline, tint, 1.5, true)
		for i in 3:
			if _center.distance_to(_ends[i]) >= 22.0:
				_draw_axis(canvas, i, active)
		var center_color := HOT if active == CENTER else Color.WHITE
		if mode == "move":
			canvas.draw_circle(_center, 8, INK, true, -1, true)
			canvas.draw_circle(_center, 6, center_color, true, -1, true)
		else:
			_draw_box(canvas, _center, center_color, 7.0)
	for i in 3:
		if mode == "rotate" or _center.distance_to(_ends[i]) >= 22.0:
			var tint: Color = HOT if active == i else COLORS[i]
			canvas.draw_circle(_labels[i], 9.0, INK, true, -1, true)
			_text(canvas, _labels[i], NAMES[i], tint)
	_draw_hint(canvas)


func _draw_box(canvas: Node2D, point: Vector2, tint: Color, half: float) -> void:
	var box := Rect2(point - Vector2.ONE * half, Vector2.ONE * half * 2.0)
	canvas.draw_rect(box.grow(2.0), INK)
	canvas.draw_rect(box, tint)


func _draw_axis(canvas: Node2D, index: int, active: int) -> void:
	var hit := active == index or (active >= 3 and active < CENTER and active - 3 != index)
	var tint: Color = HOT if hit else COLORS[index]
	var tip := _ends[index]
	var direction := _center.direction_to(tip)
	var end := tip - direction * (10.0 if mode == "move" else 3.0)
	canvas.draw_line(_center, end, INK, 6.0, true)
	canvas.draw_line(_center, end, tint, 3.5 if hit else 2.5, true)
	if mode == "scale":
		_draw_box(canvas, tip, tint, 5.0)
	else:
		var side := direction.orthogonal() * 5.5
		var base := tip - direction * 14.0
		var head := PackedVector2Array([tip, base + side, base - side])
		canvas.draw_colored_polygon(head, tint)
		head.append(tip)
		canvas.draw_polyline(head, INK, 1.5, true)


func _draw_rings(canvas: Node2D, active: int) -> void:
	for i in 3:
		canvas.draw_polyline(_rings[i], Color(INK, 0.83), 5.0, true)
	for i in 3:
		var ring := _rings[i]
		var tint: Color = COLORS[i]
		canvas.draw_polyline(ring.slice(SEGMENTS / 2), Color(tint, 0.54), 1.8, true)
		canvas.draw_polyline(ring.slice(0, SEGMENTS / 2 + 1), tint, 2.8, true)
	if active != NONE:
		canvas.draw_polyline(_rings[active], INK, 6.0, true)
		canvas.draw_polyline(_rings[active], HOT, 3.7, true)
	if is_dragging():
		canvas.draw_dashed_line(_center, _mouse, Color.WHITE, 1.5, 5.0, true, true)
		canvas.draw_line(_center, _cursor, HOT, 2.0, true)
	canvas.draw_circle(_center, 3.5, INK, true, -1, true)
	canvas.draw_circle(_center, 2.0, Color.WHITE, true, -1, true)


func _draw_hint(canvas: Node2D) -> void:
	var text := _amount + "    Esc Cancel" if not _amount.is_empty() else "2 Move    3 Rotate    4 Scale    Ctrl Snap"
	var font := ThemeDB.fallback_font
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	var size := Vector2(width + 24, 25)
	var top := _center.y + (106.0 if mode == "rotate" else 129.0)
	if top + size.y > _viewport.y - 6:
		top = _center.y - (top - _center.y) - size.y
	var pos := Vector2(_center.x - size.x * 0.5, top).clamp(Vector2.ONE * 5, (_viewport - size - Vector2.ONE * 5).max(Vector2.ONE * 5))
	var box := Rect2(pos.round(), size)
	canvas.draw_rect(box, Color(INK, 0.94))
	_text(canvas, box.get_center(), text, Color.WHITE if _amount.is_empty() else HOT)
	if _amount.is_empty():
		var from := text.find(mode.capitalize()) - 2
		var x := box.position.x + 12 + font.get_string_size(text.left(from), HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		var length := font.get_string_size(text.substr(from, mode.length() + 2), HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		canvas.draw_line(Vector2(x, box.end.y - 2), Vector2(x + length, box.end.y - 2), HOT, 2.0)


func _text(canvas: Node2D, point: Vector2, text: String, color: Color) -> void:
	var font := ThemeDB.fallback_font
	var width := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	var baseline := point + Vector2(-width, font.get_ascent(13) - font.get_descent(13)) * 0.5
	canvas.draw_string(font, baseline.round(), text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, color)
