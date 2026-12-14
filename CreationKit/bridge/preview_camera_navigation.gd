extends Node

signal pose_changed

const MOVE_KEYS := [KEY_W, KEY_A, KEY_S, KEY_D, KEY_Q, KEY_E, KEY_SHIFT, KEY_ALT]
const LOOK_SENSITIVITY := 0.006
const PITCH_LIMIT := PI * 0.5 - 0.001
const ZOOM_STEP := 1.14

var _camera: Camera3D
var _window: Window
var _pivot := Vector3.ZERO
var _distance := 1.0
var _extent := 1.0
var _yaw := 0.0
var _pitch := 0.0
var _far := 100.0
var _near := 0.05
var _speed_multiplier := 1.0
var _keys: Dictionary = {}
var _right_held := false
var _fly_toggle := false
var _captured := false
var _previous_mouse_mode := Input.MOUSE_MODE_VISIBLE
var _landscape := Rect2()
var _surface: Callable
var _retarget := false
var _zoom_until := 0


func attach(camera: Camera3D, window: Window) -> void:
	_camera = camera
	_window = window
	_window.focus_exited.connect(cancel_input)
	set_process(false)


func adopt_view(point: Vector3, extent: float) -> void:
	if not is_instance_valid(_camera):
		return
	_pivot = point
	_distance = maxf(_camera.global_position.distance_to(_pivot), 0.0001)
	_extent = maxf(extent, 0.01)
	_near = _camera.near
	_far = _camera.far
	_speed_multiplier = 1.0
	_read_orientation()
	_retarget = false
	if _surface.is_valid():
		_place_orbit()


func _read_orientation() -> void:
	var back := _camera.global_basis.z.normalized()
	_pitch = clampf(asin(clampf(back.y, -1.0, 1.0)), -PITCH_LIMIT, PITCH_LIMIT)
	if absf(back.x) + absf(back.z) > 0.00001:
		_yaw = atan2(back.x, back.z)


func pivot() -> Vector3:
	return _pivot


func streaming_focus() -> Vector3:
	# A free-look pivot is just the old orbit distance projected along the
	# view ray. Keep detail at the eye until we acquire a real orbit target.
	return _camera.global_position if _retarget else _pivot


# Only the world editor supplies these limits. Asset previews orbit freely.
func set_landscape(area: Rect2, surface: Callable) -> void:
	_landscape = area.grow(-minf(1.0, minf(area.size.x, area.size.y) * 0.01))
	_surface = surface


func _safe_eye(eye: Vector3) -> Vector3:
	if _surface.is_valid():
		eye.x = clampf(eye.x, _landscape.position.x, _landscape.end.x)
		eye.z = clampf(eye.z, _landscape.position.y, _landscape.end.y)
		eye.y = maxf(eye.y, float(_surface.call(eye, -INF)) + 0.6)
	return eye


func keep_above_ground() -> void:
	var eye := _camera.global_position
	var safe := _safe_eye(eye)
	if not safe.is_equal_approx(eye):
		_pivot += safe - eye
		_camera.global_position = safe
		pose_changed.emit()


func _anchor_orbit() -> void:
	# After looking around, the old orbit distance can put the pivot deep
	# underground. Find the first surface along the new viewing direction.
	if not _retarget:
		return
	_retarget = false
	if not _surface.is_valid():
		return
	var eye := _camera.global_position
	var forward := -_camera.global_basis.z
	var previous := 0.0
	for i in range(1, 161):
		var distance := 0.25 * i * (1.0 + 0.12 * i)
		var point := eye + forward * distance
		if not _landscape.has_point(Vector2(point.x, point.z)):
			break
		if point.y <= float(_surface.call(point, -INF)):
			for j in 10:
				var mid := (previous + distance) * 0.5
				var p := eye + forward * mid
				if p.y > float(_surface.call(p, -INF)):
					previous = mid
				else:
					distance = mid
			_distance = distance
			_pivot = eye + forward * distance
			return
		previous = distance
	# A sky-facing look has no terrain hit. Keep the orbit centre in bounds.
	_pivot = _safe_eye(_pivot)
	_distance = maxf(eye.distance_to(_pivot), 0.1)


func shift_origin(delta: Vector3) -> void:
	if is_instance_valid(_camera):
		_landscape.position += Vector2(delta.x, delta.z)
		_pivot += delta
		_camera.global_position += delta
		pose_changed.emit()


func is_navigating() -> bool:
	return _is_flying() or Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE) \
			or _keys.has(KEY_W) or _keys.has(KEY_A) or _keys.has(KEY_S) or _keys.has(KEY_D) \
			or _keys.has(KEY_Q) or _keys.has(KEY_E) or Time.get_ticks_msec() < _zoom_until


func cancel_input() -> void:
	_zoom_until = 0
	_right_held = false
	_fly_toggle = false
	_keys.clear()
	set_process(false)
	_update_capture()


# These native preview windows own keyboard focus instead of Qt. Consume
# repeats too, so holding Ctrl+S never starts moving the camera backwards.
static func forward_project_save(event: InputEvent, publish: Callable) -> bool:
	if event is InputEventKey and event.pressed and event.ctrl_pressed and event.keycode == KEY_S \
			and not event.shift_pressed and not event.alt_pressed and not event.meta_pressed:
		if not event.echo:
			publish.call("save_shortcut.json", {"sequence": Time.get_ticks_usec()})
		return true
	return false


func handle_input(event: InputEvent) -> bool:
	if not is_instance_valid(_camera):
		return false
	if event is InputEventKey:
		return _key_input(event)
	if event is InputEventMouseButton:
		return _mouse_button(event)
	if event is InputEventMouseMotion:
		return _mouse_motion(event)
	return false


func _key_input(event: InputEventKey) -> bool:
	var key := event.physical_keycode if event.physical_keycode != KEY_NONE else event.keycode
	if key == KEY_ESCAPE and event.pressed and _is_flying():
		cancel_input()
		return true
	if key == KEY_F and event.shift_pressed and event.pressed and not event.echo:
		_fly_toggle = not _fly_toggle
		_update_capture()
		return true
	if key not in MOVE_KEYS:
		return false
	if event.pressed:
		_keys[key] = true
	else:
		_keys.erase(key)
	set_process(not _keys.is_empty())
	return key != KEY_SHIFT and key != KEY_ALT


func _mouse_button(event: InputEventMouseButton) -> bool:
	match event.button_index:
		MOUSE_BUTTON_RIGHT:
			if event.pressed and event.shift_pressed and not is_navigating():
				return false
			_right_held = event.pressed
			_update_capture()
			return true
		MOUSE_BUTTON_WHEEL_UP, MOUSE_BUTTON_WHEEL_DOWN:
			if event.pressed:
				var ticks := event.factor if event.factor > 0.0 else 1.0
				var step := ticks if event.button_index == MOUSE_BUTTON_WHEEL_UP else -ticks
				if _is_flying():
					_speed_multiplier = clampf(_speed_multiplier * pow(ZOOM_STEP, step), 0.01, 1000.0)
				else:
					_zoom_until = Time.get_ticks_msec() + 160
					_zoom(pow(ZOOM_STEP, -step))
			return true
	return false


func _mouse_motion(event: InputEventMouseMotion) -> bool:
	if _is_flying():
		_rotate(event.relative, true)
		return true
	if not event.button_mask & MOUSE_BUTTON_MASK_MIDDLE:
		return false
	if event.shift_pressed:
		var viewport_height := maxf(float(_window.size.y), 1.0)
		var metres_per_pixel := 2.0 * _distance * tan(deg_to_rad(_camera.fov) * 0.5) / viewport_height
		var basis := _camera.global_basis
		_translate((basis.y * event.relative.y - basis.x * event.relative.x) * metres_per_pixel)
	elif event.ctrl_pressed:
		_zoom(pow(ZOOM_STEP, event.relative.y / 12.0))
	else:
		_rotate(event.relative, false)
	return true


func _process(delta: float) -> void:
	if not is_instance_valid(_camera):
		cancel_input()
		return
	var lateral := int(_keys.has(KEY_D)) - int(_keys.has(KEY_A))
	var forward := int(_keys.has(KEY_W)) - int(_keys.has(KEY_S))
	var vertical := int(_keys.has(KEY_E)) - int(_keys.has(KEY_Q))
	var basis := _camera.global_basis
	var direction := basis.x * lateral - basis.z * forward + Vector3.UP * vertical
	if not direction.is_zero_approx():
		var speed := maxf(_extent, _distance) * 0.55 * _speed_multiplier
		if _keys.has(KEY_SHIFT):
			speed *= 3.0
		if _keys.has(KEY_ALT):
			speed *= 0.25
		_translate(direction.normalized() * speed * delta)


func _is_flying() -> bool:
	return _right_held or _fly_toggle


func _update_capture() -> void:
	var capture := _is_flying()
	if capture == _captured:
		return
	if capture:
		_previous_mouse_mode = Input.mouse_mode
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = _previous_mouse_mode
	_captured = capture


func _rotate(relative: Vector2, around_eye: bool) -> void:
	if not around_eye:
		_anchor_orbit()
	elif _surface.is_valid():
		# Free look starts at the actual angle, including any edge adjustment.
		_read_orientation()
	var eye := _camera.global_position
	_yaw = wrapf(_yaw - relative.x * LOOK_SENSITIVITY, -PI, PI)
	var minimum := 0.0 if _surface.is_valid() and not around_eye else -PITCH_LIMIT
	_pitch = clampf(_pitch + relative.y * LOOK_SENSITIVITY, minimum, PITCH_LIMIT)
	if around_eye:
		var basis := _basis()
		_pivot = eye - basis.z * _distance
		_retarget = true
		_camera.global_transform = Transform3D(basis, eye)
	else:
		_place_orbit()
	pose_changed.emit()


func _place_orbit() -> void:
	var basis := _basis()
	var eye := _pivot + basis.z * _distance
	if _surface.is_valid():
		# Tilt up at the map edge instead of orbiting out over the void.
		# Preserve the requested pitch so it comes back on the next azimuth.
		var offset := eye - _pivot
		var room := 1.0
		for i in 2:
			var axis := i * 2
			if absf(offset[axis]) > 0.0001:
				var edge := _landscape.end[i] if offset[axis] > 0.0 else _landscape.position[i]
				room = minf(room, maxf(0.0, (edge - _pivot[axis]) / offset[axis]))
		if room < 1.0:
			eye = _pivot + offset * room
			eye.y = _pivot.y + sqrt(maxf(0.0, _distance * _distance - Vector2(offset.x, offset.z).length_squared() * room * room))
		eye = _safe_eye(eye)
		var axis_up := Vector3.UP if absf(eye.direction_to(_pivot).y) < 0.99999 else Vector3(-sin(_yaw), 0.0, -cos(_yaw))
		if not eye.is_equal_approx(_pivot):
			basis = Basis.looking_at(_pivot - eye, axis_up)
	_camera.global_transform = Transform3D(basis, eye)


func _basis() -> Basis:
	return Basis.from_euler(Vector3(-_pitch, _yaw, 0.0))


func _translate(offset: Vector3) -> void:
	var eye := _camera.global_position + offset
	if not eye.is_finite() or not (_pivot + offset).is_finite():
		return
	eye = _safe_eye(eye)
	_pivot += eye - _camera.global_position
	_retarget = true
	_camera.global_position = eye
	pose_changed.emit()


func _zoom(factor: float) -> void:
	_anchor_orbit()
	var distance := _distance * factor
	var basis := _basis()
	var eye := _pivot + basis.z * distance
	# Stop only when the position exceeds camera precision or loses its direction.
	if not is_finite(distance) or distance <= 0.0 or not eye.is_finite() or eye == _pivot:
		return
	_distance = distance
	_camera.far = maxf(_far, distance + _extent * 4.0)
	_camera.near = minf(_near, maxf(distance * 0.015, 0.00001))
	_place_orbit()
	pose_changed.emit()


func _exit_tree() -> void:
	cancel_input()
