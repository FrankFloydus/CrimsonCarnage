@tool
extends HSplitContainer
## Presents one live arms rig through an orbit camera and its authored FPS camera mount.

signal control_selected(node: Node3D)
signal controls_selected(controls: Array[Node3D], active: Node3D)
signal pose_edit_started(node: Node3D)
signal pose_edited(node: Node3D)

const FingerControl = preload("res://scripts/player/arm_finger_control.gd")
const GripSocket = preload("res://scripts/player/weapon_grip_socket.gd")
const TransformGizmo = preload("../sword_gizmo.gd")
const SocketMotionPath = preload("socket_motion_path.gd")
const OnionSkinControls = preload("onion_skin_controls.gd")
const RigOnionSkin = preload("rig_onion_skin.gd")
const VisualReferenceLayer = preload("visual_reference_layer.gd")
const _CAMERA_MOUNT := ^"Controls/Spine/Pelvis/Spine01/Spine02/Spine03/Spine04/Spine05/Head/CameraMount"
const _CONTROL_LAYER := 1 << 19
const _FPS_GUIDE_LAYER := 1 << 18
const _MOVE := 0
const _ROTATE := 1
const _HIDE := 2
const _MARQUEE_THRESHOLD := 4.0
const _MARQUEE_COLOR := Color(0.41, 0.72, 1.0)
const _HAND_TARGETS := [&"HandTarget_L", &"HandTarget_R"]
const _ELBOW_TARGETS := [&"ElbowTarget_L", &"ElbowTarget_R"]

var rig: Node3D

var _mount: Node3D
var _selected: Node3D
var _selection: Array[Node3D] = []
var _hovered: Node3D
var _marquee_start := Vector2.INF
var _marquee_current := Vector2.ZERO
var _marquee_add := false
var _marquee_toggle := false
var _dragged: Node3D
var _drag_start: Dictionary[Node3D, Transform3D] = {}
var _drag_axes := Basis.IDENTITY
var _drag_changed := false
var _mode := _ROTATE
var _preview_clip: Animation
var _onion_playhead := 0.0
var _onion_playing := false
var _onion_refresh_queued := false
var _visual_reference := VisualReferenceLayer.new()
var _controls: Array[Node3D] = []
var _projected: Array[Node3D] = []
var _pick_meshes: Dictionary[MeshInstance3D, Node3D] = {}
var _authored_materials: Dictionary[MeshInstance3D, Material] = {}
var _selected_materials: Dictionary[Material, Material] = {}
var _hover_materials: Dictionary[Material, Material] = {}

@onready var _pose_frame: Control = %PoseFrame
@onready var _pose_viewport: SubViewport = %PoseViewport
@onready var _fps_viewport: SubViewport = %FpsViewport
@onready var _pose_camera: Camera3D = %PoseCamera
@onready var _fps_camera: Camera3D = %FpsCamera
@onready var _fps_fov: SpinBox = %FPSFov
@onready var _pose_overlay: Control = %PoseOverlay
@onready var _transform_overlay: TransformGizmo = %TransformOverlay
@onready var _transform_mode := get_node_or_null(^"%TransformMode") as OptionButton
@onready var _transform_space: Button = %TransformSpace
@onready var _socket_path_toggle: Button = %SocketPathToggle
@onready var _fps_socket_path_toggle: Button = %FpsSocketPathToggle
@onready var _socket_path: SocketMotionPath = %SocketMotionPath
@onready var _onion_tools: OnionSkinControls = %OnionTools
@onready var _onion_skin: RigOnionSkin = %RigOnionSkin


func _ready() -> void:
	# The authored pose viewport owns the isolated stage, including its environment and lights.
	_fps_viewport.own_world_3d = false
	_fps_viewport.world_3d = _pose_viewport.find_world_3d()
	_pose_camera.make_current()
	_fps_camera.make_current()
	_fps_fov.set_value_no_signal(_fps_camera.fov)
	_fps_fov.value_changed.connect(_set_fps_fov)
	_pose_camera.cull_mask = (_pose_camera.cull_mask | _CONTROL_LAYER | VisualReferenceLayer.VISIBILITY_LAYER) & ~(
			_FPS_GUIDE_LAYER | VisualReferenceLayer.SOURCE_LAYER)
	_fps_camera.cull_mask = (_fps_camera.cull_mask & ~_CONTROL_LAYER) | (
			_FPS_GUIDE_LAYER | VisualReferenceLayer.VISIBILITY_LAYER)
	_fps_camera.cull_mask &= ~VisualReferenceLayer.SOURCE_LAYER
	_pose_overlay.set_show_joint_guides(false)
	_pose_overlay.draw.connect(_draw_marquee)
	_pose_frame.gui_input.connect(_pick_handle_mesh)
	_pose_frame.mouse_exited.connect(_hover_control.bind(null))
	_transform_overlay.drag_started.connect(_begin_pose_drag)
	_transform_overlay.drag_ended.connect(_end_pose_drag)
	_transform_overlay.move_dragged.connect(_move_control)
	_transform_overlay.rotate_dragged.connect(_rotate_control)
	if _transform_mode != null:
		_transform_mode.item_selected.connect(_select_transform_mode)
	_transform_space.toggled.connect(_set_world_space)
	_set_world_space(_transform_space.button_pressed)
	_socket_path_toggle.toggled.connect(_on_socket_path_toggled)
	_fps_socket_path_toggle.toggled.connect(_on_socket_path_toggled)
	_onion_tools.settings_changed.connect(_queue_onion_refresh)
	var frame_button := get_node_or_null(^"%FrameControl") as Button
	if frame_button != null:
		frame_button.pressed.connect(frame_selection)
	visibility_changed.connect(_update_preview_activity)
	_update_preview_activity()


## Replace the disposable preview instance with a single fresh rig for both cameras.
func load_rig(scene: PackedScene) -> Node3D:
	if scene == null:
		return null
	var instance := scene.instantiate()
	var new_rig := instance as Node3D
	if new_rig == null or not new_rig.has_node(_CAMERA_MOUNT):
		instance.free()
		return null

	select_control(null)
	if is_instance_valid(rig):
		_pose_viewport.remove_child(rig)
		rig.queue_free()
	rig = new_rig
	_pose_viewport.add_child(rig)
	_mount = rig.get_node(_CAMERA_MOUNT) as Node3D
	_configure_handles()
	_socket_path.configure(scene, rig, _controls)
	_onion_skin.configure(scene, rig, _controls)
	_update_fps_camera()
	var focal_point := _mount.global_position - Vector3.UP * 0.36
	_pose_camera.global_position = focal_point + Vector3(1.05, 0.5, 1.55)
	_pose_camera.look_at(focal_point)
	_update_projected_controls()
	_update_preview_activity()
	frame_selection.call_deferred()
	return rig


## Return the rig and its authored posing handles in scene order.
func get_pose_controls() -> Array[Node3D]:
	return _controls.duplicate()


func get_selected_control() -> Node3D:
	return _selected if is_instance_valid(_selected) else null


## Return the selected controls with the active control last.
func get_selected_controls() -> Array[Node3D]:
	return _selection.duplicate()


## Replace viewport selection with a single control.
func select_control(node: Node3D) -> void:
	var controls: Array[Node3D] = []
	if node != null:
		if node not in _controls:
			return
		controls.append(node)
	set_selected_controls(controls, node)


## Synchronize the active control and group with the Outliner.
func set_selected_controls(controls: Array[Node3D], active: Node3D = null) -> void:
	var selection: Array[Node3D] = []
	for control in controls:
		if control in _controls and control not in selection:
			selection.append(control)
	if active in selection:
		selection.erase(active)
		selection.append(active)
	else:
		active = selection.back() if not selection.is_empty() else null
	if _selection == selection and _selected == active:
		return
	var active_changed := _selected != active
	_selection = selection
	_selected = active
	_pose_overlay.set_selected(_projected.find(active))
	if active_changed:
		_mode = _MOVE if supports_translation(active) and (
			not supports_rotation(active) or active.name in _HAND_TARGETS
		) else _ROTATE
	set_transform_mode(_mode)
	_update_handle_materials()
	controls_selected.emit(get_selected_controls(), active)
	if active_changed:
		refresh_socket_path()
		control_selected.emit(active)


## Update the preview guides when the workspace binds a new animation.
func set_preview_animation(clip: Animation) -> void:
	_preview_clip = clip
	refresh_pose_guides()


## Load a separate imported animation into FPS Preview.
func load_visual_reference(path: String) -> String:
	return _visual_reference.load_reference(path, _pose_viewport, _fps_camera, _CONTROL_LAYER)


func set_visual_reference_visible(enabled: bool) -> void:
	_visual_reference.set_visible(enabled)


func set_visual_reference_path_visible(enabled: bool) -> void:
	_visual_reference.set_path_visible(enabled)


func set_visual_reference_camera(enabled: bool) -> void:
	_visual_reference.set_source_camera(enabled)


func seek_visual_reference(time: float) -> void:
	_visual_reference.seek(time)


func clear_visual_reference() -> void:
	_visual_reference.clear()


func get_visual_reference_duration() -> float:
	return _visual_reference.duration


func get_visual_reference_name() -> String:
	return _visual_reference.clip_name


func get_visual_reference_time() -> float:
	return _visual_reference.time


## Update the onion layers around the current playhead and suppress them while playing.
func set_onion_playhead(time: float, playing: bool) -> void:
	var changed := time != _onion_playhead or playing != _onion_playing
	_onion_playhead = time
	_onion_playing = playing
	if changed and _onion_tools.is_enabled():
		_queue_onion_refresh()


## Refresh derived overlays after editing or undoing the current pose.
func refresh_pose_guides() -> void:
	refresh_socket_path()
	_queue_onion_refresh()


## Refresh the active socket's path and show it only in the requested previews.
func refresh_socket_path(rebuild := true) -> void:
	var available := _preview_clip != null and _selected is GripSocket
	_socket_path_toggle.disabled = not available
	_fps_socket_path_toggle.disabled = not available
	var was_visible := _socket_path.layers != 0
	var layers := 0
	if available and is_visible_in_tree():
		if _socket_path_toggle.button_pressed:
			layers |= _CONTROL_LAYER
		if _fps_socket_path_toggle.button_pressed:
			layers |= _FPS_GUIDE_LAYER
	_socket_path.layers = layers
	if layers == 0:
		_socket_path.set_source(null, null)
	elif rebuild or not was_visible:
		_socket_path.set_source(_preview_clip, _selected)


func _on_socket_path_toggled(_enabled: bool) -> void:
	refresh_socket_path(false)


func _queue_onion_refresh() -> void:
	if not _onion_refresh_queued:
		_onion_refresh_queued = true
		_refresh_onion.call_deferred()


func _refresh_onion() -> void:
	_onion_refresh_queued = false
	var available := _preview_clip != null and is_instance_valid(rig) and is_visible_in_tree()
	_onion_tools.set_available(available)
	if not available or _onion_playing or not _onion_tools.is_enabled():
		_onion_skin.clear()
		return
	var times := PackedFloat64Array()
	var colors := PackedColorArray()
	_onion_tools.append_samples(_preview_clip, _onion_playhead, times, colors)
	_onion_skin.show_samples(_preview_clip, times, colors, _onion_tools.hide_unchanged)


## True if the rig consumes translation on this controller.
func supports_translation(control: Node3D) -> bool:
	return control != null and (
		control is GripSocket or control.name in _HAND_TARGETS or control.name in _ELBOW_TARGETS
		or control.name in [&"Pelvis", &"Head", &"CameraMount"]
	)


## True if the rig consumes rotation on this controller.
func supports_rotation(control: Node3D) -> bool:
	return control != null and control != rig and control.name not in _ELBOW_TARGETS


## Choose Move (0) or Rotate (1) and keep the pose toolbar in sync.
func set_transform_mode(mode: int) -> void:
	if mode != _MOVE and mode != _ROTATE:
		return
	_mode = mode
	var control := _get_gizmo_control()
	_transform_overlay.configure(_pose_camera, control.get_parent_node_3d() if control else null, control)
	_transform_overlay.set_mode(mode if control else _HIDE)
	if _transform_mode != null:
		_transform_mode.select(_transform_mode.get_item_index(mode))


func _set_world_space(enabled: bool) -> void:
	var space := TransformGizmo.CoordinateSpace.WORLD if enabled else TransformGizmo.CoordinateSpace.LOCAL
	_transform_overlay.set_coordinate_space(space)
	_transform_space.text = "World (T)" if enabled else "Local (T)"


func frame_selection() -> void:
	if is_instance_valid(rig):
		_pose_overlay.frame_target()


func _process(_delta: float) -> void:
	_update_fps_camera()
	_update_projected_controls()


func _unhandled_key_input(event: InputEvent) -> void:
	# The pose overlay processes input directly while fly navigation owns the keyboard.
	if not get_window().visible or _pose_overlay.is_processing_input():
		return
	if not (event is InputEventKey and event.pressed and not event.echo):
		return
	if event.alt_pressed or event.ctrl_pressed or event.meta_pressed or event.shift_pressed:
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit:
		return
	match event.keycode:
		KEY_W:
			set_transform_mode(_MOVE)
		KEY_R:
			set_transform_mode(_ROTATE)
		KEY_T:
			_transform_space.button_pressed = not _transform_space.button_pressed
		_:
			return
	get_viewport().set_input_as_handled()


func _update_preview_activity() -> void:
	var active := is_instance_valid(rig) and is_visible_in_tree()
	set_process(active)
	set_process_unhandled_key_input(active)
	_pose_overlay.set_active(active)
	if not active:
		_cancel_marquee()
		_hover_control(null)
	var update_mode := SubViewport.UPDATE_WHEN_VISIBLE if active else SubViewport.UPDATE_DISABLED
	_pose_viewport.render_target_update_mode = update_mode
	_fps_viewport.render_target_update_mode = update_mode
	refresh_pose_guides()


func _update_fps_camera() -> void:
	if is_instance_valid(_mount):
		_fps_camera.global_transform = _mount.global_transform.orthonormalized()
	_visual_reference.synchronize_alignment()


func _set_fps_fov(degrees: float) -> void:
	if not is_finite(degrees):
		_fps_fov.set_value_no_signal(_fps_camera.fov)
		return
	_fps_camera.fov = degrees
	_visual_reference.set_preview_fov(degrees)


func _configure_handles() -> void:
	_controls.clear()
	_pick_meshes.clear()
	_authored_materials.clear()
	_selected_materials.clear()
	_hover_materials.clear()
	_hovered = null
	_controls.append(rig)
	var handles := rig.get_node(^"Controls") as Node3D
	handles.show()
	for child in handles.find_children("*", "Node3D", true, false):
		if child is VisualInstance3D:
			child.layers = _CONTROL_LAYER
		if child is FingerControl or child.has_meta(&"_rest_pose") or child == _mount:
			_controls.append(child)
	for child in rig.find_children("*", "Marker3D", true, false):
		if child is GripSocket:
			if child.preset:
				child.preset = child.preset.duplicate()
			_controls.append(child)
	for control in _controls:
		var shape := control as MeshInstance3D
		if shape == null:
			shape = control.get_node_or_null(^"ControlShape") as MeshInstance3D
		if shape != null:
			_pick_meshes[shape] = control
			_authored_materials[shape] = shape.material_override


func _update_handle_materials() -> void:
	for shape in _pick_meshes:
		var material := _authored_materials[shape]
		var control := _pick_meshes[shape]
		var selected := control in _selection
		if not material is BaseMaterial3D or (not selected and control != _hovered):
			shape.material_override = material
			continue
		var highlights := _selected_materials if selected else _hover_materials
		if not highlights.has(material):
			var highlight := material.duplicate() as BaseMaterial3D
			highlight.albedo_color = highlight.albedo_color.lightened(0.46 if selected else 0.24)
			highlights[material] = highlight
		shape.material_override = highlights[material]


func _hover_control(control: Node3D) -> void:
	if control != _hovered:
		_hovered = control
		_update_handle_materials()


func _update_projected_controls() -> void:
	var shown: Array[Node3D] = []
	for control in _controls:
		if control != rig and control.is_visible_in_tree():
			shown.append(control)
	if shown == _projected:
		return
	_projected = shown
	_pose_overlay.configure(_pose_camera, _projected, PackedInt32Array())
	_pose_overlay.set_selected(_projected.find(_selected))
	set_transform_mode(_mode)


func _select_transform_mode(index: int) -> void:
	set_transform_mode(_transform_mode.get_item_id(index))


func _pick_handle_mesh(event: InputEvent) -> void:
	if not is_instance_valid(rig):
		return
	if event is InputEventMouseMotion:
		if _marquee_start.is_finite():
			if event.button_mask & MOUSE_BUTTON_MASK_LEFT:
				_marquee_current = event.position.clamp(Vector2.ZERO, _pose_frame.size)
				_pose_overlay.queue_redraw()
				_pose_frame.accept_event()
			else:
				_cancel_marquee()
		elif not event.alt_pressed and event.button_mask == 0:
			_hover_control(_handle_at(event.position))
		return
	if not event is InputEventMouseButton or event.button_index != MOUSE_BUTTON_LEFT:
		return
	if not event.pressed:
		if _marquee_start.is_finite():
			var box := Rect2(_marquee_start, event.position.clamp(Vector2.ZERO, _pose_frame.size) - _marquee_start).abs()
			if minf(box.size.x, box.size.y) >= _MARQUEE_THRESHOLD:
				_apply_viewport_selection(_handles_inside(box), _marquee_add, _marquee_toggle)
			else:
				_apply_viewport_selection([], _marquee_add, _marquee_toggle)
			_cancel_marquee()
			_pose_frame.accept_event()
		return
	if event.alt_pressed:
		return
	var hit := _handle_at(event.position)
	if hit == null:
		_marquee_start = event.position
		_marquee_current = event.position
		_marquee_add = event.shift_pressed
		_marquee_toggle = event.is_command_or_control_pressed()
		_hover_control(null)
	else:
		_apply_viewport_selection([hit], event.shift_pressed, event.is_command_or_control_pressed())
	_pose_frame.accept_event()


func _apply_viewport_selection(hits: Array[Node3D], add: bool, toggle: bool) -> void:
	var selection: Array[Node3D] = []
	if add or toggle:
		selection.assign(_selection)
	var active := _selected
	for hit in hits:
		if not add and toggle and hit in selection:
			selection.erase(hit)
		elif hit not in selection:
			selection.append(hit)
			active = hit
	set_selected_controls(selection, active)


func _cancel_marquee() -> void:
	_marquee_start = Vector2.INF
	_pose_overlay.queue_redraw()


func _draw_marquee() -> void:
	if not _marquee_start.is_finite():
		return
	var box := Rect2(_marquee_start, _marquee_current - _marquee_start).abs()
	if minf(box.size.x, box.size.y) < _MARQUEE_THRESHOLD:
		return
	_pose_overlay.draw_rect(box, Color(_MARQUEE_COLOR, 0.12))
	_pose_overlay.draw_rect(box, _MARQUEE_COLOR, false, 1.0)


func _handles_inside(box: Rect2) -> Array[Node3D]:
	var boxes: Array[Node3D] = []
	var minimum := _to_viewport_point(box.position)
	var maximum := _to_viewport_point(box.end)
	var corners := PackedVector2Array([
		minimum, Vector2(maximum.x, minimum.y), maximum, Vector2(minimum.x, maximum.y),
	])
	var near := PackedVector3Array()
	var far := PackedVector3Array()
	for corner in corners:
		near.append(_pose_camera.project_position(corner, _pose_camera.near))
		far.append(_pose_camera.project_position(corner, _pose_camera.far))
	var center := (near[0] + near[2] + far[0] + far[2]) * 0.25
	var planes: Array[Plane] = [Plane(near[0], near[1], near[2]), Plane(far[0], far[1], far[2])]
	for i in 4:
		planes.append(Plane(near[i], near[(i + 1) % 4], far[i]))
	for i in planes.size():
		if planes[i].is_point_over(center):
			planes[i] = -planes[i]
	for shape in _pick_meshes:
		if shape.is_visible_in_tree() and shape.mesh != null and _shape_intersects_frustum(shape, planes):
			boxes.append(_pick_meshes[shape])
	return boxes


func _shape_intersects_frustum(shape: MeshInstance3D, planes: Array[Plane]) -> bool:
	var to_local := shape.global_transform.affine_inverse()
	var bounds := shape.get_aabb()
	var center := bounds.get_center()
	var half_size := bounds.size * 0.5
	var clipping_planes: Array[Plane] = []
	for plane in planes:
		var local_plane := to_local * plane
		var distance := local_plane.distance_to(center)
		var extent := local_plane.normal.abs().dot(half_size)
		if distance > extent:
			return false
		if distance > -extent:
			clipping_planes.append(local_plane)
	if clipping_planes.is_empty():
		return true

	# Bounds alone would select a cuff when the marquee is wholly inside its opening.
	var faces := shape.mesh.get_faces()
	for i in range(0, faces.size(), 3):
		var polygon := PackedVector3Array([faces[i], faces[i + 1], faces[i + 2]])
		for plane in clipping_planes:
			polygon = Geometry3D.clip_polygon(polygon, plane)
			if polygon.is_empty():
				break
		if not polygon.is_empty():
			return true
	return false


func _to_viewport_point(point: Vector2) -> Vector2:
	return point * _pose_viewport.get_visible_rect().size / _pose_frame.size.max(Vector2.ONE)


func _handle_at(point: Vector2) -> Node3D:
	if not Rect2(Vector2.ZERO, _pose_frame.size).has_point(point):
		return null
	var view_position := _to_viewport_point(point)
	var origin := _pose_camera.project_position(view_position, _pose_camera.near)
	var end := _pose_camera.project_position(view_position, _pose_camera.far)
	var nearest := INF
	var selection: Node3D
	for mesh in _pick_meshes:
		if not mesh.is_visible_in_tree() or mesh.mesh == null:
			continue
		var triangles := mesh.mesh.generate_triangle_mesh()
		if triangles == null:
			continue
		var to_local := mesh.global_transform.affine_inverse()
		var hit := triangles.intersect_segment(to_local * origin, to_local * end)
		if not hit.is_empty():
			var distance := origin.distance_squared_to(mesh.global_transform * (hit.position as Vector3))
			if distance < nearest:
				nearest = distance
				selection = _pick_meshes[mesh]
	return selection


func _supports_transform(control: Node3D) -> bool:
	return supports_translation(control) if _mode == _MOVE else supports_rotation(control)


func _get_gizmo_control() -> Node3D:
	for index in range(_selection.size() - 1, -1, -1):
		var control := _selection[index]
		if _supports_transform(control) and control.is_visible_in_tree() and control.get_parent_node_3d():
			return control
	return null


func _inherits_group_transform(control: Node3D) -> bool:
	if control.top_level:
		return false
	var parent := control.get_parent_node_3d()
	while parent:
		if parent in _selection and _supports_transform(parent):
			return true
		if parent.top_level:
			break
		parent = parent.get_parent_node_3d()
	return false


func _begin_pose_drag() -> void:
	var gizmo_control := _get_gizmo_control()
	if gizmo_control == null:
		return
	_drag_start.clear()
	for control in _selection:
		if _supports_transform(control) and not _inherits_group_transform(control):
			_drag_start[control] = control.global_transform
	if _drag_start.is_empty():
		return
	_dragged = _selected
	_drag_changed = false
	_drag_axes = _transform_overlay.get_drag_basis()
	pose_edit_started.emit(_dragged)


func _end_pose_drag() -> void:
	var node := _dragged
	_dragged = null
	_drag_start.clear()
	if is_instance_valid(node) and _drag_changed:
		pose_edited.emit(node)


func _move_control(axis: int, amount: float) -> void:
	_drag_changed = not is_zero_approx(amount)
	var offset := _drag_axes[axis] * amount
	for control in _drag_start:
		control.global_position = _drag_start[control].origin + offset


func _rotate_control(axis: int, degrees: float) -> void:
	_drag_changed = not is_zero_approx(degrees)
	var rotation := Basis(_drag_axes[axis].normalized(), deg_to_rad(degrees))
	# Each independent joint rotates in place. A selected descendant inherits
	# the same rotation through its local hierarchy, so apply it only once.
	for control in _drag_start:
		control.global_basis = rotation * _drag_start[control].basis
