@tool
extends MeshInstance3D
## Draws the selected grip socket's movement through the active clip.

const ClipLibrary = preload("clip_library.gd")
const Frames = preload("authoring_frames.gd")
const GripSocket = preload("res://scripts/player/weapon_grip_socket.gd")
const PreviewOverlays = preload("../preview_overlays.gd")
const PATH_LAYER := 1 << 19
const MAX_SAMPLES := 241
const SAMPLE_CLIP := &"socket_path_sample"

var _scene: PackedScene
var _live_rig: Node3D
var _controls: Array[Node3D] = []
var _clip: Animation
var _socket: Node3D
var _rebuild_queued := false
var _sampler: Node3D
var _player: AnimationPlayer
var _skeleton: Skeleton3D
var _library: AnimationLibrary
var _followers: Array[RemoteTransform3D] = []


func _ready() -> void:
	layers = PATH_LAYER
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	gi_mode = GeometryInstance3D.GI_MODE_DISABLED


## Supply the live rig and its editable controls to initialize a private sampler.
func configure(rig_scene: PackedScene, live_rig: Node3D, controls: Array[Node3D]) -> void:
	if is_instance_valid(_sampler):
		remove_child(_sampler)
		_sampler.queue_free()
	_sampler = null
	_scene = rig_scene
	_live_rig = live_rig
	_controls = controls.duplicate()
	set_source(null, null)


## Show the chosen socket's path, or clear the overlay when there is no source.
func set_source(clip: Animation, socket: Node3D) -> void:
	_clip = clip
	_socket = socket
	if _clip == null or not is_instance_valid(_socket):
		mesh = null
		return
	if not _rebuild_queued:
		_rebuild_queued = true
		_rebuild.call_deferred()


func _rebuild() -> void:
	_rebuild_queued = false
	if not is_inside_tree() or _clip == null or not is_instance_valid(_live_rig) \
			or not is_instance_valid(_socket) or not _live_rig.is_ancestor_of(_socket) \
			or not (_socket is GripSocket) or not _prepare_sampler():
		mesh = null
		return
	var sample_socket := _sampler.get_node_or_null(_live_rig.get_path_to(_socket)) as Node3D
	if sample_socket == null:
		mesh = null
		return
	_copy_live_pose()
	var key_points := PackedVector3Array()
	var points := _sample_positions(sample_socket, key_points)
	var color := PreviewOverlays.LEFT_COLOR if String(_socket.name).ends_with("_L") else PreviewOverlays.RIGHT_COLOR
	mesh = PreviewOverlays.make_socket_path(points, key_points, color) if not points.is_empty() else null


func _prepare_sampler() -> bool:
	if is_instance_valid(_sampler):
		return true
	if _scene == null:
		return false
	var instance := _scene.instantiate()
	var rig := instance as Node3D
	var player := instance.get_node_or_null(^"AnimationPlayer") as AnimationPlayer
	var skeleton := instance.find_child("Skeleton3D", true, false) as Skeleton3D
	if rig == null or player == null or skeleton == null:
		instance.free()
		return false
	rig.name = &"SocketPathSampler"
	rig.hide()
	# The IK modifier reads interpolated transforms. Sample exact poses here.
	rig.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	skeleton.modifier_callback_mode_process = Skeleton3D.MODIFIER_CALLBACK_MODE_PROCESS_MANUAL
	player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for library_name in player.get_animation_library_list():
		player.remove_animation_library(library_name)
	_library = AnimationLibrary.new()
	player.add_animation_library(&"", _library)
	_followers.assign(rig.find_children("*", "RemoteTransform3D", true, false))
	add_child(rig, false, Node.INTERNAL_MODE_BACK)
	_sampler = rig
	_player = player
	_skeleton = skeleton
	return true


func _copy_live_pose() -> void:
	_player.stop(true)
	_sampler.global_transform = _live_rig.global_transform
	for control in _controls:
		if not is_instance_valid(control) or control == _live_rig:
			continue
		var copy := _sampler.get_node_or_null(_live_rig.get_path_to(control)) as Node3D
		if copy != null:
			copy.transform = control.transform
	for property in [&"left_arm_mode", &"right_arm_mode"]:
		_sampler.set(property, _live_rig.get(property))


func _sample_positions(socket: Node3D, key_points: PackedVector3Array) -> PackedVector3Array:
	_library.add_animation(SAMPLE_CLIP, ClipLibrary.animation_for_preview(_clip))
	_player.play(SAMPLE_CLIP)
	_player.pause()
	var key_times := _path_key_times()
	var sample_times := key_times.duplicate()
	var points := PackedVector3Array()
	var last_frame := Frames.last_frame(_clip.length)
	var stride := maxi(1, ceili(float(last_frame) / (MAX_SAMPLES - 2)))
	for frame in range(0, last_frame + 1, stride):
		var time := Frames.to_seconds(frame)
		var next_key := key_times.bsearch(time)
		if (next_key < key_times.size() and is_equal_approx(time, key_times[next_key])) \
				or (next_key > 0 and is_equal_approx(time, key_times[next_key - 1])):
			continue
		sample_times.append(time)
	sample_times.sort()
	var key_index := 0
	for time in sample_times:
		var point := _sample_position(socket, time)
		var is_key := key_index < key_times.size() and time == key_times[key_index]
		if is_key:
			key_index += 1
		if point.is_finite():
			points.append(point)
			if is_key:
				key_points.append(point)
	return points


func _path_key_times() -> PackedFloat64Array:
	# Keep the exact timeline keys on the trail even when regular samples are sparse.
	var times := PackedFloat64Array([0.0])
	for time in ClipLibrary.get_pose_key_times(_clip):
		if time > 0.0 and time < _clip.length \
				and not is_equal_approx(time, 0.0) and not is_equal_approx(time, _clip.length):
			times.append(time)
	times.append(_clip.length)
	return times


func _sample_position(socket: Node3D, seconds: float) -> Vector3:
	_player.seek(seconds, true, true)
	for follower in _followers:
		follower.force_update_transform()
	# Flush this hidden skeleton's manual update before reading the socket's bone attachment.
	_skeleton.advance(0.0)
	_skeleton.notification(Skeleton3D.NOTIFICATION_UPDATE_SKELETON)
	return to_local(socket.global_position)
