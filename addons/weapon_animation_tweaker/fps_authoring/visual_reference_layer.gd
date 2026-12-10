@tool
extends RefCounted
## Keeps a Viewer reference pose and camera separate from the authored animation.

const Loader = preload("visual_reference_loader.gd")
const Frames = preload("authoring_frames.gd")
const PreviewOverlays = preload("../preview_overlays.gd")
const VISIBILITY_LAYER := 1 << 17
const SOURCE_LAYER := 1 << 16
const RIGHT_PATH_COLOR := Color(1.0, 0.55, 0.82)
const LEFT_PATH_COLOR := Color(0.72, 0.65, 1.0)
const CAMERA_PATH_COLOR := Color(0.56, 1.0, 0.63)

var clip_name: String
var duration: float
var time: float

var _root: Node3D
var _mount: Node3D
var _player: AnimationPlayer
var _editable_camera: Camera3D
var _source_camera: Camera3D
var _source_root: Node3D
var _source_mount: Node3D
var _source_player: AnimationPlayer
var _paths: Node3D
var _source_paths: Node3D
var _camera_path: Node3D
var _camera_socket: MeshInstance3D
var _path_playheads: Dictionary[String, MeshInstance3D] = {}
var _source_path_playheads: Dictionary[String, MeshInstance3D] = {}
var _times := PackedFloat64Array()
var _camera_samples: Array[Transform3D] = []
var _socket_tracks: Dictionary
var _weapon_socket: String
var _first_camera_to_scene := Transform3D.IDENTITY
var _weapon_to_socket := Transform3D.IDENTITY
var _camera_pose := Transform3D.IDENTITY
var _materials: Dictionary[MeshInstance3D, Material] = {}
var _ghost_material: StandardMaterial3D
var _source_view := false
var _show_paths := true


## Load a bundle before replacing any active reference.
func load_reference(path: String, stage: SubViewport, editable_camera: Camera3D, pose_layer: int) -> String:
	var bundle := Loader.load_bundle(path)
	if bundle.has("error"):
		return bundle.error
	clear()
	clip_name = bundle.name
	duration = bundle.duration
	_times = bundle.times
	_camera_samples = bundle.camera_samples
	_socket_tracks = bundle.socket_tracks
	_weapon_socket = bundle.weapon_socket
	_first_camera_to_scene = bundle.first_camera_to_scene
	_weapon_to_socket = bundle.weapon_to_socket
	_player = bundle.player
	_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	_player.playback_auto_capture = false
	_editable_camera = editable_camera

	_root = Node3D.new()
	_root.name = "VisualReference"
	_root.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	bundle.arms.name = "ReferenceArms"
	_root.add_child(bundle.arms)
	_mount = Node3D.new()
	_mount.name = "SourceWeaponSocket"
	_root.add_child(_mount)
	bundle.weapon.name = "ReferenceWeapon"
	_mount.add_child(bundle.weapon)
	_create_ghost_material()
	for mesh: MeshInstance3D in _root.find_children("*", "MeshInstance3D", true, false):
		_materials[mesh] = mesh.material_override
		mesh.material_override = _ghost_material
		mesh.layers = VISIBILITY_LAYER
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_build_socket_paths()
	stage.add_child(_root)
	_build_camera_path(stage, pose_layer)

	_source_camera = Camera3D.new()
	_source_camera.name = "ReferenceSourceCamera"
	_source_camera.cull_mask = SOURCE_LAYER
	_source_camera.fov = editable_camera.fov
	_source_camera.keep_aspect = editable_camera.keep_aspect
	_source_camera.near = editable_camera.near
	_source_camera.far = editable_camera.far
	editable_camera.get_viewport().add_child(_source_camera)
	_player.play(bundle.animation, 0.0)
	seek(0.0)
	return ""


## Remove the temporary rig and restore the normal FPS pane.
func clear() -> void:
	if not is_instance_valid(_root):
		return
	_editable_camera.make_current()
	_root.hide()
	_root.get_parent().remove_child(_root)
	_root.queue_free()
	_camera_path.get_parent().remove_child(_camera_path)
	_camera_path.queue_free()
	if is_instance_valid(_source_root):
		_source_root.get_parent().remove_child(_source_root)
		_source_root.queue_free()
	_source_camera.get_parent().remove_child(_source_camera)
	_source_camera.queue_free()
	_root = null
	_mount = null
	_player = null
	_source_camera = null
	_source_root = null
	_source_mount = null
	_source_player = null
	_paths = null
	_source_paths = null
	_camera_path = null
	_camera_socket = null
	_path_playheads.clear()
	_source_path_playheads.clear()
	_editable_camera = null
	_materials.clear()
	_camera_samples = []
	_socket_tracks.clear()
	_times.clear()
	clip_name = ""
	duration = 0.0
	time = 0.0
	_source_view = false


## Toggle the reference while keeping the independent playhead.
func set_visible(enabled: bool) -> void:
	if not is_instance_valid(_root):
		return
	if not enabled:
		set_source_camera(false)
	_root.visible = enabled
	_camera_path.visible = enabled and _show_paths
	if enabled:
		synchronize_alignment()


## Toggle the reference trails and camera guide without changing either playhead.
func set_path_visible(enabled: bool) -> void:
	_show_paths = enabled
	if is_instance_valid(_paths):
		_paths.visible = enabled
	if is_instance_valid(_source_paths):
		_source_paths.visible = enabled
	if is_instance_valid(_camera_path):
		_camera_path.visible = enabled and _root.visible


## Switch only the FPS pane to the textured source camera view.
func set_source_camera(enabled: bool) -> void:
	if not is_instance_valid(_root) or _source_view == enabled or (enabled and not _root.visible):
		return
	_source_view = enabled
	if enabled:
		if not is_instance_valid(_source_root):
			_create_source_rig()
		_seek_source()
		_source_root.show()
		_source_camera.make_current()
	else:
		_source_root.hide()
		_editable_camera.make_current()


## Match the Source Camera lens and its direction guide to the FPS preview setting.
func set_preview_fov(degrees: float) -> void:
	if is_instance_valid(_source_camera):
		_source_camera.fov = degrees
		_camera_socket.mesh = _camera_guide_mesh(degrees)


## Sample the imported animation and the original camera-local weapon attachment.
func seek(seconds: float) -> void:
	if not is_instance_valid(_root) or not is_finite(seconds):
		return
	time = clampf(seconds, 0.0, duration)
	var right := mini(_times.bsearch(time), _times.size() - 1)
	var left := maxi(right - 1, 0)
	var weight := 0.0
	if left != right:
		weight = clampf((time - _times[left]) / (_times[right] - _times[left]), 0.0, 1.0)
	var motion := _camera_samples[left].interpolate_with(_camera_samples[right], weight)
	_camera_pose = _first_camera_to_scene * motion
	_camera_socket.transform = _camera_pose
	for side: String in _socket_tracks:
		var track: Array[Transform3D] = _socket_tracks[side]
		var socket := _camera_pose * track[left].interpolate_with(track[right], weight)
		_path_playheads[side].position = socket.origin
		if side == _weapon_socket:
			_mount.transform = socket * _weapon_to_socket
	_player.seek(time, true, true)
	synchronize_alignment()
	if _source_view:
		_seek_source()


## Keep the overlay registered to the current FPS camera during PlayerArms playback.
func synchronize_alignment() -> void:
	if not is_instance_valid(_root) or not _root.visible:
		return
	var alignment := _editable_camera.global_transform * _camera_pose.affine_inverse()
	if _root.global_transform != alignment:
		_root.global_transform = alignment
	# Anchor the guide at the opening source camera so the recovered motion stays visible.
	var camera_anchor := _editable_camera.global_transform * _first_camera_to_scene.affine_inverse()
	if _camera_path.global_transform != camera_anchor:
		_camera_path.global_transform = camera_anchor


## Give Source Camera its own textured copy on first use so the comparison stays visible in Pose.
func _create_source_rig() -> void:
	_source_root = _root.duplicate(0) as Node3D
	_source_root.name = "VisualReferenceSource"
	_source_root.transform = _first_camera_to_scene.affine_inverse()
	_source_root.hide()
	_source_mount = _source_root.get_node(_root.get_path_to(_mount)) as Node3D
	_source_player = _source_root.get_node(_root.get_path_to(_player)) as AnimationPlayer
	for mesh in _materials:
		var source_mesh := _source_root.get_node(_root.get_path_to(mesh)) as MeshInstance3D
		source_mesh.material_override = _materials[mesh]
		source_mesh.layers = SOURCE_LAYER
	_source_paths = _source_root.get_node(_root.get_path_to(_paths)) as Node3D
	for mesh: MeshInstance3D in _source_paths.find_children("*", "MeshInstance3D", true, false):
		mesh.layers = SOURCE_LAYER
	for side in _path_playheads:
		_source_path_playheads[side] = _source_root.get_node(_root.get_path_to(_path_playheads[side]))
	_root.get_parent().add_child(_source_root)
	_source_player.play(_player.current_animation, 0.0)


func _seek_source() -> void:
	_source_mount.transform = _mount.transform
	for side in _path_playheads:
		_source_path_playheads[side].position = _path_playheads[side].position
	_source_camera.global_transform = _source_root.global_transform * _camera_pose
	_source_player.seek(time, true, true)


func _build_socket_paths() -> void:
	_paths = Node3D.new()
	_paths.name = "ReferenceSocketPaths"
	_paths.visible = _show_paths
	_root.add_child(_paths)
	var playhead_mesh := PreviewOverlays.make_socket_path(
		PackedVector3Array(), PackedVector3Array([Vector3.ZERO]), Color.WHITE, 9.0
	)
	for side: String in _socket_tracks:
		var points := PackedVector3Array()
		points.resize(_times.size())
		var track: Array[Transform3D] = _socket_tracks[side]
		for index in _times.size():
			points[index] = (_first_camera_to_scene * _camera_samples[index] * track[index]).origin
		var color := RIGHT_PATH_COLOR if side == "right" else LEFT_PATH_COLOR
		var path := _add_path_mesh(
			_paths, side.capitalize() + "SocketPath",
			PreviewOverlays.make_socket_path(points, _timing_points(points), color)
		)
		_path_playheads[side] = _add_path_mesh(path, "Playhead", playhead_mesh)


func _build_camera_path(stage: SubViewport, pose_layer: int) -> void:
	_camera_path = Node3D.new()
	_camera_path.name = "ReferenceCameraPath"
	_camera_path.visible = _show_paths
	_camera_path.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	var points := PackedVector3Array()
	points.resize(_times.size())
	for index in _times.size():
		points[index] = (_first_camera_to_scene * _camera_samples[index]).origin
	_add_path_mesh(
		_camera_path, "CameraTrajectory",
		PreviewOverlays.make_socket_path(points, _timing_points(points), CAMERA_PATH_COLOR), pose_layer
	)
	_camera_socket = _add_path_mesh(
		_camera_path, "CameraSocket", _camera_guide_mesh(_editable_camera.fov), pose_layer
	)
	stage.add_child(_camera_path)


static func _camera_guide_mesh(degrees: float) -> Mesh:
	var vertical_slope := tan(deg_to_rad(degrees) * 0.5)
	var horizontal_slope := vertical_slope * 16.0 / 9.0
	# Fit the guide to the Pose view at wide angles while preserving its opening angle.
	var depth := minf(0.18, 0.32 / horizontal_slope)
	var height := vertical_slope * depth
	var width := horizontal_slope * depth
	var top_left := Vector3(-width, height, -depth)
	var top_right := Vector3(width, height, -depth)
	var bottom_left := Vector3(-width, -height, -depth)
	var bottom_right := Vector3(width, -height, -depth)
	var frustum := PackedVector3Array([
		Vector3.ZERO, top_left, top_right, Vector3.ZERO, bottom_right, top_right,
		bottom_right, bottom_left, Vector3.ZERO, top_left, bottom_left,
	])
	return PreviewOverlays.make_socket_path(
		frustum, PackedVector3Array([Vector3.ZERO]), CAMERA_PATH_COLOR, 8.0
	)


## Use equal time steps on an exported polyline so the dot spacing shows speed.
func _timing_points(points: PackedVector3Array) -> PackedVector3Array:
	var dots := PackedVector3Array([points[0]])
	for frame in range(1, Frames.last_frame(duration) + 1):
		var seconds := Frames.to_seconds(frame)
		if seconds >= duration - 0.000001:
			break
		var right := _times.bsearch(seconds)
		var left := right - 1
		var weight := (seconds - _times[left]) / (_times[right] - _times[left])
		dots.append(points[left].lerp(points[right], weight))
	dots.append(points[-1])
	return dots


func _add_path_mesh(
	parent: Node3D, node_name: String, path_mesh: Mesh, mesh_layer := VISIBILITY_LAYER
) -> MeshInstance3D:
	var instance := MeshInstance3D.new()
	instance.name = node_name
	instance.mesh = path_mesh
	instance.layers = mesh_layer
	instance.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	instance.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	parent.add_child(instance)
	return instance


func _create_ghost_material() -> void:
	if _ghost_material != null:
		return
	_ghost_material = StandardMaterial3D.new()
	_ghost_material.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_ghost_material.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_ghost_material.albedo_color = Color(0.67, 0.47, 0.96, 0.42)
