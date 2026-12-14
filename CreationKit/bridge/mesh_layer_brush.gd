extends RefCounted

# A detached triangle BVH avoids generating or registering collision in Jolt.
var _triangles := TriangleMesh.new()
var _node: MeshInstance3D
var _settings: Dictionary
var _cursor: MeshInstance3D
var _drawing := false
var _points := []
var _radius: float
var _camera: Camera3D
var _last: Vector3
var _request: Dictionary
const Painter := preload("mesh_mask_painter.gd")
var _painter: Painter
var _texture: ImageTexture
var _highlight: StandardMaterial3D
var _operation := {}
var _pending := []
var _dirty := false
var _extent: float
var _start_pixels: PackedByteArray
var _bank_channel: int
var _operation_index: int
var _recompose := false
var _composited_pixels := PackedByteArray()
var _show_composite := false


func setup(node: MeshInstance3D, surface: int, camera: Camera3D, request: Dictionary, baked: Dictionary, compiled: Material) -> void:
	_node = node
	_camera = camera
	_request = request
	_settings = request.brush.duplicate()
	_extent = baked.paint_surface.size
	var group := int(request.layer)
	_bank_channel = group % 4
	var layer: Dictionary = request.stack.layers[group]
	var operations: Array = layer.get("operations", [])
	_operation_index = clampi(int(request.get("operation", 0)), 0, operations.size())
	var mask_key := "ms_masks2" if group >= 4 else "ms_masks"
	_texture = compiled.get_shader_parameter(mask_key) if compiled is ShaderMaterial else compiled.get_meta("_dread_stack_inputs").get(mask_key)
	var mask: Image = baked.masks2 if group >= 4 else baked.masks
	var pixels := mask.get_data()
	var operation_pixels: PackedByteArray = baked.paint_surface.get("operation_pixels", PackedByteArray())
	_recompose = not operations.is_empty()
	if _recompose and not operation_pixels.is_empty():
		_composited_pixels = pixels.duplicate()
		var gutter: PackedInt32Array = baked.paint_surface.gutter
		for pixel in operation_pixels.size():
			var source := gutter[pixel]
			if source >= 0:
				pixels[pixel * 4 + _bank_channel] = operation_pixels[source]
	_painter = Painter.new(baked.paint_surface.positions, _extent, mask.get_width(), pixels, baked.paint_surface.gutter)
	var arrays := node.mesh.surface_get_arrays(surface)
	var points: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var faces := PackedVector3Array()
	if arrays[Mesh.ARRAY_INDEX] != null:
		for i in arrays[Mesh.ARRAY_INDEX]:
			faces.append(points[i])
	else:
		faces = points
	_triangles.create_from_faces(faces)
	_radius = maxf(0.00001, _extent * _settings.radius)
	_cursor = MeshInstance3D.new()
	_cursor.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ring := ImmediateMesh.new()
	var highlight := StandardMaterial3D.new()
	_highlight = highlight
	highlight.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	highlight.no_depth_test = true
	highlight.albedo_color = Color.ORANGE_RED if _settings.tool == "erase" else Color.AQUA
	ring.surface_begin(Mesh.PRIMITIVE_LINE_STRIP, highlight)
	for i in 49:
		var angle := TAU * float(i) / 48.0
		ring.surface_add_vertex(Vector3(cos(angle), sin(angle), 0.0))
	ring.surface_end()
	_cursor.mesh = ring
	_cursor.hide()
	node.add_child(_cursor)


func cancel() -> void:
	if _drawing and _painter and _start_pixels.size():
		_painter.pixels = _start_pixels
		_show_composite = not _composited_pixels.is_empty()
		_queue_upload()
	_pending = []
	_drawing = false
	_points = []
	if is_instance_valid(_cursor):
		_cursor.hide()


func hit(pixel: Vector2) -> Dictionary:
	var inverse := _node.global_transform.affine_inverse()
	return _triangles.intersect_ray(inverse * _camera.project_ray_origin(pixel),
			(inverse.basis * _camera.project_ray_normal(pixel)).normalized())


func _queue_upload() -> void:
	if not _dirty:
		_dirty = true
		_upload.call_deferred()


func _upload() -> void:
	_dirty = false
	if is_instance_valid(_node) and _texture:
		var size := _texture.get_width()
		var pixels := _composited_pixels if _show_composite else _painter.pixels
		_texture.update(Image.create_from_data(size, size, false, Image.FORMAT_RGBA8, pixels))


func _segment() -> void:
	if not _points.is_empty():
		_operation.points = _points
		_pending.append(_operation)
	_points = []


func configure(settings: Dictionary) -> void:
	if settings == _settings:
		return
	_segment()
	_settings = settings.duplicate()
	_radius = maxf(0.00001,_extent * _settings.radius)
	_cursor.scale = Vector3.ONE * _radius


func _modify(event: InputEvent, publish: Callable) -> bool:
	var steps := 0.0
	if event is InputEventMouseButton and event.button_index in [MOUSE_BUTTON_WHEEL_UP,MOUSE_BUTTON_WHEEL_DOWN]:
		if not (event.ctrl_pressed or event.shift_pressed):
			return false
		if not event.pressed:
			return true
		steps = (1 if event.button_index == MOUSE_BUTTON_WHEEL_UP else -1) * (event.factor if event.factor > 0 else 1.0)
	elif event is InputEventKey and event.keycode in [KEY_BRACKETLEFT,KEY_BRACKETRIGHT]:
		if not event.pressed:
			return true
		steps = 1 if event.keycode == KEY_BRACKETRIGHT else -1
	else:
		return false
	var key := ("falloff" if event.shift_pressed else "strength") if event.ctrl_pressed else "radius"
	var changed := _settings.duplicate()
	changed[key] = clampf(snappedf(_settings[key] + steps * (0.01 if key == "radius" else 0.05),0.01),0.0 if key == "falloff" else 0.01,1.0)
	configure(changed)
	publish.call("brush_input.json",{"sequence":Time.get_ticks_usec(),"brush":_settings})
	return true


func _stamp(point: Vector3) -> void:
	_points.append([point.x,point.y,point.z])
	_painter.stamp(point)
	_queue_upload()


func input(event: InputEvent, publish: Callable) -> bool:
	if not is_instance_valid(_node):
		return false
	if _modify(event,publish):
		return true
	if not event is InputEventMouse:
		return false
	if event is InputEventMouseButton and event.button_index != MOUSE_BUTTON_LEFT:
		return false
	if event is InputEventMouseButton and not event.pressed:
		if not _drawing:
			return false
		_segment()
		if not _pending.is_empty():
			var layer: Dictionary = _request.stack.layers[int(_request.layer)]
			var target: Dictionary = layer if _operation_index == 0 else layer.operations[_operation_index - 1]
			var strokes: Array = target.get("strokes", []).duplicate()
			if _request.stack.get("mesh_stack", false):
				for stroke in _pending:
					stroke.slot = _request.slot
			strokes.append_array(_pending)
			target.strokes = strokes
			publish.call("stack_paint.json", {"sequence": Time.get_ticks_usec(), "slot": _request.slot,
					"layer": _request.layer, "operation": _operation_index, "strokes": strokes, "live": not _recompose})
		_pending = []
		_start_pixels = PackedByteArray()
		_drawing = false
		return true
	if event is InputEventMouseButton:
		_drawing = true
		_show_composite = false
		_start_pixels = _painter.pixels.duplicate()
		_points = []
	var result := hit(event.position)
	_cursor.visible = not result.is_empty()
	if result.is_empty():
		return _drawing
	var point: Vector3 = result.position
	var direction: Vector3 = result.normal
	var axis := Vector3.RIGHT if absf(direction.y) > 0.95 else Vector3.UP
	var basis := Basis.looking_at(direction, axis)
	_cursor.transform = Transform3D(basis.scaled(Vector3.ONE * _radius), point)
	var tool: String = _settings.tool
	if event.shift_pressed:
		tool = "paint" if tool == "erase" else "erase"
	_highlight.albedo_color = Color.ORANGE_RED if tool == "erase" else Color.AQUA
	if not _drawing:
		return false
	if not _points.is_empty() and _operation.tool != tool:
		_segment()
	if _points.is_empty():
		_operation = _settings.duplicate()
		_operation.tool = tool
		if not _operation.get("alpha","").is_empty():
			_operation.axes = [[basis.x.x,basis.x.y,basis.x.z],[basis.y.x,basis.y.y,basis.y.z]]
		if not _painter.begin(_bank_channel, _operation):
			cancel()
			return true
	var spacing := 0.36 if not _settings.get("alpha","").is_empty() else 0.12
	if _points.is_empty() or point.distance_to(_last) > _radius * spacing:
		if not _points.is_empty() and _last.distance_to(point) < _radius * 5:
			var steps := ceili(_last.distance_to(point) / (_radius * maxf(0.25,spacing)))
			for j in range(1,steps):
				_stamp(_last.lerp(point,float(j)/steps))
		_stamp(point)
		_last = point
	return true
