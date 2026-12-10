@tool
extends PanelContainer

const ClipLibrary = preload("clip_library.gd")
const RigPreview = preload("rig_preview.gd")
const RigOutliner = preload("rig_outliner.gd")
const AuthoringTimeline = preload("authoring_timeline.gd")
const Frames = preload("authoring_frames.gd")
const PoseNeighborBlend = preload("pose_neighbor_blend.gd")
const PoseMirror = preload("pose_mirror.gd")
const GripSocket = preload("res://scripts/player/weapon_grip_socket.gd")
const RIG_PATH := "res://scenes/player/player_arms.tscn"
const LIBRARY_PATH := "res://data/player/arms_animations.tres"
const LIBRARY_NAME := &"arms"
const PREVIEW_ANIMATION := &"active_pose"
const CONTROL_PROPERTIES: Array[StringName] = [&"position", &"rotation", &"scale", &"visible"]
const HAND_CHANNELS: Array[String] = [
	"arm_mode", "grip", "thumb_opposition", "finger_spread", "thumb_curl",
	"index_curl", "middle_curl", "ring_curl", "pinky_curl",
]

## Library operation confirmed by the animation name dialog.
enum ClipAction {
	## Create an empty clip.
	NEW,
	## Update the selected clip's name.
	RENAME,
	## Make an independent copy of the selected clip.
	DUPLICATE,
}

var _document := ClipLibrary.new()
var _pose_clipboard: Animation
var _pose_blend_source: Animation
var _pose_blend_times := PackedFloat64Array()
var _library: AnimationLibrary
var _library_file_hash: String
var _hand_rows: Array[EditorProperty] = []
var _control_rows: Array[EditorProperty] = []
var _auto_key_timer: Timer
var _rig: Node3D
var _player: AnimationPlayer
var _controls: Array[Node3D] = []
var _preview_library := AnimationLibrary.new()
var _selected_controls: Array[Node3D] = []
var _clip_name: StringName
var _clip_action := ClipAction.NEW
var _time: float = 0.0
var _playing := false
var _baseline: Dictionary[NodePath, Variant] = {}
var _channel_tracks: Dictionary[NodePath, Array] = {}
var _drag_start_pose: Dictionary[NodePath, Variant] = {}
var _auto_key_start: Dictionary[NodePath, Variant] = {}
var _pending_keys: Array[Array] = []
var _pending_pose_restore: Dictionary[NodePath, Variant] = {}
var _reference_folder := ""

@onready var _preview: RigPreview = %RigPreview
@onready var _outliner: RigOutliner = %RigOutliner
@onready var _timeline: AuthoringTimeline = %AuthoringTimeline
@onready var _clip_picker: OptionButton = %ClipPicker
@onready var _duration: SpinBox = %Duration
@onready var _time_field: SpinBox = %Time
@onready var _elapsed_time: Label = %ElapsedTime
@onready var _status: Label = %Status
@onready var _reference_picker: FileDialog = %ReferencePicker
@onready var _reference_transport: HBoxContainer = %ReferenceTransport
@onready var _reference_visible: Button = %ReferenceVisible
@onready var _reference_path: Button = %ReferencePath
@onready var _source_camera: Button = %SourceCamera
@onready var _reference_name: Label = %ReferenceName
@onready var _reference_scrubber: HSlider = %ReferenceScrubber
@onready var _reference_time: SpinBox = %ReferenceTime


func _ready() -> void:
	_auto_key_timer = Timer.new()
	_auto_key_timer.one_shot = true
	_auto_key_timer.wait_time = 0.18
	_auto_key_timer.timeout.connect(_flush_auto_key)
	add_child(_auto_key_timer)
	_clip_picker.item_selected.connect(_on_clip_selected)
	_outliner.controls_selected.connect(_preview.set_selected_controls)
	_outliner.bone_selected.connect(_on_bone_selected)
	_preview.controls_selected.connect(_on_controls_selected)
	_preview.pose_edit_started.connect(_on_pose_drag_started)
	_preview.pose_edited.connect(_on_pose_dragged)
	%NewClip.pressed.connect(func() -> void:
		_pending_keys.clear()
		_show_name_dialog(ClipAction.NEW)
	)
	%RenameClip.pressed.connect(_show_name_dialog.bind(ClipAction.RENAME))
	%DuplicateClip.pressed.connect(_show_name_dialog.bind(ClipAction.DUPLICATE))
	%DeleteClip.pressed.connect(_show_delete_dialog)
	%ClipDialog.confirmed.connect(_confirm_name)
	%ClipDialog.canceled.connect(_pending_keys.clear)
	%ClipName.text_submitted.connect(func(_text: String) -> void:
		%ClipDialog.hide()
		_confirm_name()
	)
	%DeleteDialog.confirmed.connect(_delete_selected_clip)
	%SaveLibrary.pressed.connect(save_library)
	%MirrorPose.get_popup().id_pressed.connect(_mirror_pose)
	%ImportReference.pressed.connect(_choose_reference)
	_reference_picker.file_selected.connect(_import_reference)
	_reference_visible.toggled.connect(_set_reference_visible)
	_reference_path.toggled.connect(_preview.set_visual_reference_path_visible)
	_source_camera.toggled.connect(_preview.set_visual_reference_camera)
	_reference_scrubber.value_changed.connect(_seek_reference_frame)
	_reference_time.custom_arrow_step = Frames.STEP
	_reference_time.value_changed.connect(_seek_reference_time)
	%ClearReference.pressed.connect(_clear_reference)
	%Undo.pressed.connect(_undo)
	%Redo.pressed.connect(_redo)
	%Play.pressed.connect(_toggle_play)
	%KeyControl.pressed.connect(_key_selected)
	%KeyPose.pressed.connect(_key_pose)
	%AutoKey.toggled.connect(_on_auto_key_toggled)
	%ResetPose.pressed.connect(_run_hand_action.bind(&"reset_pose"))
	%LeftMakeFist.pressed.connect(_run_hand_action.bind(&"left_make_fist"))
	%RightMakeFist.pressed.connect(_run_hand_action.bind(&"right_make_fist"))
	_duration.value_changed.connect(_change_duration)
	_time_field.value_changed.connect(_scrub_frame)
	_timeline.seek_requested.connect(_scrub)
	_timeline.scrub_started.connect(_begin_scrub)
	_timeline.playback_toggled.connect(_toggle_play)
	_timeline.curve_view_changed.connect(_size_timeline)
	_timeline.status_requested.connect(func(message: String) -> void: _status.text = message)
	_timeline.edit_requested.connect(_on_timeline_edit)
	_timeline.pose_keys_moved.connect(_move_pose_keys)
	_timeline.pose_keys_deleted.connect(_delete_pose_keys)
	_timeline.pose_keys_duplicated.connect(_duplicate_pose_keys)
	_timeline.pose_keys_copied.connect(_copy_pose_keys)
	_timeline.pose_keys_pasted.connect(_paste_pose_keys)
	_timeline.pose_blend_started.connect(_start_pose_blend)
	_timeline.pose_blend_changed.connect(_preview_pose_blend)
	_timeline.pose_blend_ended.connect(_commit_pose_blend)
	_timeline.pose_blend_cancelled.connect(_cancel_pose_blend)
	_timeline.range_edit_requested.connect(_change_playback_range)
	visibility_changed.connect(_on_visibility_changed)
	set_process(false)
	_on_visibility_changed.call_deferred()


func _choose_reference() -> void:
	if not _reference_folder.is_empty():
		_reference_picker.current_dir = _reference_folder
	_reference_picker.current_file = ""
	_reference_picker.popup_centered_clamped(Vector2i(760, 480), 0.85)


func _import_reference(path: String) -> void:
	var error := _preview.load_visual_reference(path)
	if not error.is_empty():
		_status.text = error
		return
	_reference_folder = path.get_base_dir()
	_reference_name.text = _preview.get_visual_reference_name()
	_reference_name.tooltip_text = path
	var duration := _preview.get_visual_reference_duration()
	_reference_scrubber.set_value_no_signal(0.0)
	_reference_time.set_value_no_signal(0.0)
	# Treat float32 lengths just above a whole frame as that same frame.
	_reference_scrubber.max_value = ceili((duration - 0.000001) * Frames.FPS)
	_reference_time.max_value = duration
	_source_camera.set_pressed_no_signal(false)
	_preview.set_visual_reference_camera(false)
	_reference_visible.set_pressed_no_signal(true)
	_set_reference_visible(true)
	_reference_transport.show()
	_status.text = ""


func _set_reference_visible(enabled: bool) -> void:
	if not enabled:
		_source_camera.set_pressed_no_signal(false)
		_preview.set_visual_reference_camera(false)
	_preview.set_visual_reference_visible(enabled)
	_reference_path.disabled = not enabled
	_source_camera.disabled = not enabled


func _seek_reference_frame(frame_value: float) -> void:
	var last_frame := int(_reference_scrubber.max_value)
	var frame := clampi(roundi(frame_value), 0, last_frame)
	var seconds := _preview.get_visual_reference_duration() if frame == last_frame else Frames.to_seconds(frame)
	_preview.seek_visual_reference(seconds)
	_reference_scrubber.set_value_no_signal(frame)
	_reference_time.set_value_no_signal(_preview.get_visual_reference_time())


func _seek_reference_time(seconds: float) -> void:
	var last_frame := int(_reference_scrubber.max_value)
	var whole_frame := clampi(Frames.to_frame(seconds), 0, last_frame - 1)
	var last_time := _preview.get_visual_reference_duration()
	var endpoint_is_closer := absf(seconds - last_time) <= absf(seconds - Frames.to_seconds(whole_frame))
	_seek_reference_frame(last_frame if endpoint_is_closer else whole_frame)


func _clear_reference() -> void:
	_preview.clear_visual_reference()
	_reference_transport.hide()
	_status.text = ""


func _on_visibility_changed() -> void:
	if not is_visible_in_tree():
		_cancel_pose_blend()
		_flush_auto_key()
		_set_playing(false)
	elif not is_instance_valid(_rig):
		_load_workspace()


func _load_workspace() -> void:
	var scene := load(RIG_PATH) as PackedScene
	_library = ResourceLoader.load(LIBRARY_PATH, "AnimationLibrary", ResourceLoader.CACHE_MODE_IGNORE) as AnimationLibrary
	if scene == null or _library == null:
		_status.text = "Could not load PlayerArms or its animation library."
		return
	_library_file_hash = FileAccess.get_sha256(LIBRARY_PATH)
	_rig = _preview.load_rig(scene)
	if _rig == null:
		_status.text = "PlayerArms needs its FPS CameraMount."
		return
	_player = _rig.get_node("AnimationPlayer") as AnimationPlayer
	_player.callback_mode_process = AnimationMixer.ANIMATION_CALLBACK_MODE_PROCESS_MANUAL
	for name in _player.get_animation_library_list():
		_player.remove_animation_library(name)
	_player.add_animation_library(LIBRARY_NAME, _preview_library)
	_document.setup(_library)
	_controls = _preview.get_pose_controls()
	_add_hand_rows("left_", %LeftHandFields, %LeftCurlFields)
	_add_hand_rows("right_", %RightHandFields, %RightCurlFields)
	var labels := PackedStringArray()
	for control in _controls:
		labels.append(_control_label(control))
		for key in _keys_for_control(control):
			var channel := _channel_path(control, key[3])
			_baseline[channel] = key[2]
			_channel_tracks[channel] = [key[0], key[1]]
	_outliner.setup(_rig, _controls, labels)
	%MirrorPose.disabled = false
	_preview.select_control(_rig)
	_refresh_clips(&"", true)
	_status.text = "Create a clip to start posing." if _clip_name.is_empty() else "Animation library loaded."


func _control_label(control: Node3D) -> String:
	if control == _rig:
		return "PlayerArms · Hand Controls"
	return RigOutliner.format_node_name(String(control.name))


func _on_controls_selected(selection: Array[Node3D], active: Node3D) -> void:
	_flush_auto_key()
	_selected_controls = selection.duplicate()
	_outliner.set_selected_controls(selection, active)
	%HandScroll.visible = active == _rig
	%ControlSection.visible = active != null and active != _rig
	_rebuild_control_rows(active)
	_refresh_key_selected()
	_refresh_property_rows()


func _on_bone_selected(index: int) -> void:
	_rebuild_control_rows(null)
	var skeleton := _outliner.skeleton
	var pose := skeleton.get_bone_pose(index)
	var info := Label.new()
	info.text = "Position  %s\nRotation  %s°\nScale  %s" % [
		pose.origin, pose.basis.get_euler() * (180.0 / PI), pose.basis.get_scale(),
	]
	info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	%ControlFields.add_child(info)
	%ControlSection.title = skeleton.get_bone_name(index)
	%ControlSection.show()


func _rebuild_control_rows(control: Node3D) -> void:
	for child in %ControlFields.get_children():
		%ControlFields.remove_child(child)
		child.queue_free()
	_control_rows.clear()
	if control == null or control == _rig:
		return
	%ControlSection.title = _control_label(control)
	for info in control.get_property_list():
		var property := StringName(info.name)
		if property in CONTROL_PROPERTIES and not _property_key(control, property).is_empty():
			var row := _add_property_row(control, info, %ControlFields, String(property).capitalize())
			if row:
				_control_rows.append(row)


func _add_hand_rows(prefix: String, hand_fields: VBoxContainer, curl_fields: VBoxContainer) -> void:
	for info in _rig.get_property_list():
		var property := StringName(info.name)
		var channel := String(property).trim_prefix(prefix)
		if channel == property or channel not in HAND_CHANNELS:
			continue
		var container := curl_fields if channel.ends_with("_curl") else hand_fields
		var row := _add_property_row(_rig, info, container, channel.capitalize())
		if row:
			_hand_rows.append(row)


func _add_property_row(control: Node3D, info: Dictionary, container: VBoxContainer, label: String) -> EditorProperty:
	var row := EditorInspector.instantiate_property_editor(
		control, info.type, info.name, info.hint, info.hint_string, info.usage
	)
	if row == null:
		return null
	container.add_child(row)
	row.set_object_and_property(control, info.name)
	row.set_label(label)
	if label.length() > 14:
		row.name_split_ratio = 0.55
	row.property_changed.connect(_edit_pose_property.bind(control))
	row.property_keyed.connect(func(property: StringName, _advance: bool = false) -> void:
		_flush_auto_key()
		_insert_keys([_property_key(control, property)])
	)
	return row


func _edit_pose_property(property: StringName, value: Variant, _field: StringName, _changing: bool, control: Node3D) -> void:
	_set_playing(false)
	var key := _property_key(control, property)
	var path := _channel_path(control, key[3])
	if not _auto_key_start.is_empty() and not _auto_key_start.has(path):
		_flush_auto_key()
	var previous: Dictionary[NodePath, Variant] = {path: key[2]}
	control.set(property, value)
	if _is_auto_keying():
		if _auto_key_start.is_empty():
			_auto_key_start = previous
		_auto_key_timer.start()
	else:
		var label := "%s %s at %.3f" % [_control_label(control), property, _time]
		_record_pose_edit(label, previous, false, UndoRedo.MERGE_ENDS)


func _run_hand_action(property: StringName) -> void:
	if not is_instance_valid(_rig):
		return
	_set_playing(false)
	_flush_auto_key()
	var previous: Dictionary[NodePath, Variant] = {}
	if property == &"reset_pose":
		for path in _baseline:
			if not String(path).ends_with("_arm_mode") and not String(path).begins_with("WeaponSockets/"):
				previous[path] = _get_channel(path)
				_restore_channel(path)
	else:
		var grip := StringName(String(property).replace("_make_fist", "_grip"))
		var path := _channel_path(_rig, grip)
		previous[path] = _rig.get(grip)
		_rig.set(grip, 1.0)
	_record_pose_edit("Reset Pose" if property == &"reset_pose" else "Make Fist", previous, _is_auto_keying())
	_refresh_property_rows()


func _mirror_pose(direction: int) -> void:
	if not is_instance_valid(_rig):
		return
	_begin_scrub()
	var source_is_left := direction == 0
	var pairs := PoseMirror.build_pose(_rig, _controls, source_is_left)
	if pairs.is_empty():
		_status.text = "The rig has no matching left and right pose controls."
		return
	var values: Dictionary[NodePath, Variant] = {}
	for destination: Node3D in pairs:
		var source: Node3D = pairs[destination].source
		var mirrored: Transform3D = pairs[destination].transform
		for key in _keys_for_control(destination):
			var property: StringName = key[3]
			var path := _channel_path(destination, property)
			match property:
				&"position":
					if not destination.position.is_equal_approx(mirrored.origin):
						values[path] = mirrored.origin
				&"quaternion":
					var rotation := mirrored.basis.get_rotation_quaternion()
					if rotation.dot(destination.quaternion) < 0.0:
						rotation = -rotation
					if not destination.quaternion.is_equal_approx(rotation):
						values[path] = rotation
				&"scale":
					var mirrored_scale := mirrored.basis.get_scale()
					if not destination.scale.is_equal_approx(mirrored_scale):
						values[path] = mirrored_scale
				&"visible":
					if destination.visible != source.visible:
						values[path] = source.visible

	var source_prefix := "left_" if source_is_left else "right_"
	var destination_prefix := "right_" if source_is_left else "left_"
	for channel in HAND_CHANNELS:
		var source_value: Variant = _rig.get(source_prefix + channel)
		var destination_property := StringName(destination_prefix + channel)
		if _rig.get(destination_property) != source_value:
			values[_channel_path(_rig, destination_property)] = source_value

	if values.is_empty():
		_status.text = "The destination already matches the mirrored pose."
		return
	var action := "Mirror Left to Right" if source_is_left else "Mirror Right to Left"
	if _is_auto_keying():
		_key_mirrored_pose(values, action)
		return
	var previous: Dictionary[NodePath, Variant] = {}
	for path in values:
		previous[path] = _get_channel(path)
	_apply_pose(values)
	_record_pose_edit(action, previous, false)
	_status.text = "Mirrored the left pose onto the right." if source_is_left else "Mirrored the right pose onto the left."
	_refresh_property_rows()


func _key_mirrored_pose(values: Dictionary[NodePath, Variant], action: String) -> void:
	# Rebinding the edited clip can otherwise overwrite live, unkeyed posing on either side.
	var previous: Dictionary[NodePath, Variant] = {}
	for path in _channel_tracks:
		previous[path] = _get_channel(path)
	var mirrored := previous.duplicate()
	mirrored.merge(values, true)
	var keys: Array[Array] = []
	for path in values:
		var track: Array = _channel_tracks[path]
		keys.append([track[0], track[1], values[path]])
	var length := _document.get_clip(_clip_name).length
	var frame := Frames.to_frame(Frames.snap_in_clip(_time, length))
	var on_applied := _queue_pose_restore.bind(_clip_name, frame, previous, mirrored)
	_insert_keys(keys, action, on_applied)


func _queue_pose_restore(
	forward: bool, clip: StringName, frame: int,
	previous: Dictionary[NodePath, Variant], mirrored: Dictionary[NodePath, Variant]
) -> void:
	if clip != _clip_name:
		return
	var animation := _document.get_clip(clip)
	if animation and frame == Frames.to_frame(Frames.snap_in_clip(_time, animation.length)):
		_pending_pose_restore = mirrored if forward else previous


func _apply_pending_pose_restore() -> void:
	if _pending_pose_restore.is_empty():
		return
	_apply_pose(_pending_pose_restore)
	_pending_pose_restore = {}
	_refresh_property_rows()
	_preview.refresh_pose_guides()


func _refresh_property_rows() -> void:
	for row in _hand_rows + _control_rows:
		row.set_keying(not _clip_name.is_empty())
		row.update_property()


func _channel_path(control: Node3D, property: StringName) -> NodePath:
	return NodePath("%s:%s" % [_rig.get_path_to(control), property])


func _get_channel(path: NodePath) -> Variant:
	return _rig.get_node(NodePath(path.get_concatenated_names())).get_indexed(NodePath(path.get_concatenated_subnames()))


func _apply_pose(values: Dictionary[NodePath, Variant]) -> void:
	for path in values:
		_rig.get_node(NodePath(path.get_concatenated_names())).set_indexed(NodePath(path.get_concatenated_subnames()), values[path])


func _on_pose_drag_started(_active: Node3D) -> void:
	_set_playing(false)
	_flush_auto_key()
	_drag_start_pose.clear()
	for control in _selected_controls:
		for key in _keys_for_control(control):
			_drag_start_pose[_channel_path(control, key[3])] = key[2]


func _on_pose_dragged(_control: Node3D) -> void:
	_record_pose_edit("Move or Rotate Control", _drag_start_pose, _is_auto_keying())
	_drag_start_pose.clear()
	_refresh_property_rows()


func _is_auto_keying() -> bool:
	return %AutoKey.button_pressed and not _clip_name.is_empty()


func _on_auto_key_toggled(enabled: bool) -> void:
	_flush_auto_key()
	%AutoKey.text = "● Auto Key" if enabled else "○ Auto Key"


func _flush_auto_key() -> void:
	if _auto_key_start.is_empty():
		return
	_auto_key_timer.stop()
	var previous := _auto_key_start
	_auto_key_start = {}
	_record_pose_edit("Edit Control", previous, true)


func _record_pose_edit(label: String, start_pose: Dictionary[NodePath, Variant], auto_key: bool, merge_mode := UndoRedo.MERGE_DISABLE) -> void:
	var previous: Dictionary[NodePath, Variant] = {}
	var current: Dictionary[NodePath, Variant] = {}
	var keys: Array[Array] = []
	for path in start_pose:
		var value: Variant = _get_channel(path)
		if value == start_pose[path]:
			continue
		previous[path] = start_pose[path]
		current[path] = value
		var track := _channel_tracks[path]
		keys.append([track[0], track[1], value])
	if keys.is_empty():
		return
	if not auto_key or not _insert_keys(keys):
		_document.record_pose_change(label, _apply_pose.bind(current), _apply_pose.bind(previous), merge_mode)
		_refresh_history_buttons()
		_preview.refresh_pose_guides()


func _show_name_dialog(action: ClipAction) -> void:
	if _library == null or (action != ClipAction.NEW and _clip_name.is_empty()):
		return
	_flush_auto_key()
	_set_playing(false)
	_clip_action = action
	match action:
		ClipAction.NEW:
			%ClipDialog.title = "New Animation"
			%ClipDialog.ok_button_text = "Create"
			%ClipName.text = ""
		ClipAction.RENAME:
			%ClipDialog.title = "Rename Animation"
			%ClipDialog.ok_button_text = "Rename"
			%ClipName.text = _clip_name
		ClipAction.DUPLICATE:
			%ClipDialog.title = "Duplicate Animation"
			%ClipDialog.ok_button_text = "Duplicate"
			%ClipName.text = String(_clip_name) + "_copy"
	%ClipDialog.popup_centered()
	%ClipName.grab_focus()
	%ClipName.select_all()


func _confirm_name() -> void:
	var name := StringName(%ClipName.text.strip_edges())
	var result: Error
	match _clip_action:
		ClipAction.NEW:
			result = _document.create_clip(name, 1.0)
		ClipAction.RENAME:
			result = _document.rename_clip(_clip_name, name)
		ClipAction.DUPLICATE:
			result = _document.duplicate_clip(_clip_name, name)
	if _check_result(result, "Choose a unique animation name"):
		var first_pose := _clip_action == ClipAction.NEW and not _pending_keys.is_empty()
		_refresh_clips(name, _clip_action != ClipAction.RENAME and not first_pose)
		if first_pose:
			_insert_keys(_pending_keys)
			_pending_keys.clear()


func _show_delete_dialog() -> void:
	if not _clip_name.is_empty():
		_set_playing(false)
		%DeleteDialog.dialog_text = "Delete “%s” from the animation library?" % _clip_name
		%DeleteDialog.popup_centered()


func _delete_selected_clip() -> void:
	if _check_result(_document.delete_clip(_clip_name), "Could not delete the animation"):
		_refresh_clips(&"", true)


func _on_clip_selected(index: int) -> void:
	if index >= 0:
		_flush_auto_key()
		_bind_clip(StringName(_clip_picker.get_item_text(index)), true)


func _refresh_clips(preferred: StringName, reset_preview: bool) -> void:
	var names := _document.clip_names()
	_clip_picker.clear()
	for name in names:
		_clip_picker.add_item(name)
	var index := names.find(String(preferred))
	if index < 0 and not names.is_empty():
		index = 0
	_clip_picker.select(index)
	if names.is_empty():
		_clip_picker.text = "No animation"
	_bind_clip(StringName(names[index]) if index >= 0 else &"", reset_preview)


func _bind_clip(name: StringName, reset_preview: bool) -> void:
	_set_playing(false)
	_pose_blend_source = null
	_pose_blend_times.clear()
	_clip_name = name
	var animation := _document.get_clip(name)
	if reset_preview:
		for path in _baseline:
			_restore_channel(path)
		_time = 0.0
	var preview_animation := _install_preview_animation(animation)
	_preview.set_preview_animation(preview_animation)
	_refresh_controls(animation, reset_preview)


func _install_preview_animation(animation: Animation) -> Animation:
	# Godot shares transform-component caches across clips in the same mixer.
	# Preview only the active clip so absent channels keep their current pose.
	_player.stop(true)
	var preview_animation: Animation
	if animation:
		preview_animation = ClipLibrary.animation_for_preview(animation)
		_preview_library.add_animation(PREVIEW_ANIMATION, preview_animation)
		_player.play(StringName("%s/%s" % [LIBRARY_NAME, PREVIEW_ANIMATION]))
		_player.pause()
		_seek(_time)
	elif _preview_library.has_animation(PREVIEW_ANIMATION):
		_preview_library.remove_animation(PREVIEW_ANIMATION)
	return preview_animation


func _restore_channel(path: NodePath) -> void:
	var node := _rig.get_node_or_null(NodePath(path.get_concatenated_names()))
	if node:
		node.set_indexed(NodePath(path.get_concatenated_subnames()), _baseline[path])


func _refresh_controls(animation: Animation, reset_timeline: bool) -> void:
	var available := animation != null
	var length := animation.length if available else 0.0
	for button: Button in [%RenameClip, %DuplicateClip, %DeleteClip, %Play, %AutoKey]:
		button.disabled = not available
	_refresh_key_selected()
	%KeyPose.disabled = _controls.is_empty()
	_refresh_history_buttons()
	var last_frame := Frames.last_frame(length)
	_duration.editable = available
	_duration.set_value_no_signal(maxi(1, last_frame))
	_time_field.editable = available
	_time_field.set_block_signals(true)
	_time_field.max_value = last_frame
	_update_time_readout()
	_time_field.set_block_signals(false)
	_timeline.set_clip(animation, reset_timeline, _document.get_playback_range(_clip_name))
	_timeline.set_playhead(_time)
	_refresh_property_rows.call_deferred()


func _seek(time: float) -> void:
	var animation := _document.get_clip(_clip_name)
	if animation == null:
		return
	_time = clampf(time, 0.0, animation.length)
	_player.seek(_time, true, true)
	_preview.set_onion_playhead(_time, _playing)
	_refresh_property_rows()
	_timeline.set_playhead(_time)
	_update_time_readout()


func _update_time_readout() -> void:
	_time_field.set_value_no_signal(Frames.to_frame(_time))
	_elapsed_time.text = "%.3f s" % _time


func _scrub_frame(frame: float) -> void:
	_scrub(Frames.to_seconds(roundi(frame)))


func _scrub(time: float) -> void:
	_begin_scrub()
	var animation := _document.get_clip(_clip_name)
	if animation:
		_seek(Frames.snap_in_clip(time, animation.length))


func _begin_scrub() -> void:
	_cancel_pose_blend()
	_flush_auto_key()
	_set_playing(false)


func _size_timeline(show_curves: bool) -> void:
	%AnimationPane.custom_minimum_size.y = 320.0 if show_curves else 216.0


func _toggle_play() -> void:
	_cancel_pose_blend()
	_flush_auto_key()
	var animation := _document.get_clip(_clip_name)
	if animation and not _playing:
		var range := _timeline.playback_range()
		if _time < range.x or _time >= range.y:
			_seek(range.x)
	_set_playing(animation != null and not _playing)


func _set_playing(value: bool) -> void:
	_playing = value
	_preview.set_onion_playhead(_time, value)
	%Play.text = "Pause" if value else "Play"
	set_process(value)


func _process(delta: float) -> void:
	var animation := _document.get_clip(_clip_name)
	if animation == null:
		_set_playing(false)
		return
	var range := _timeline.playback_range()
	var next_time := maxf(_time, range.x) + delta
	if next_time >= range.y:
		if _timeline.is_looping() and range.y > range.x:
			next_time = range.x + fposmod(next_time - range.x, range.y - range.x)
		else:
			_set_playing(false)
			next_time = range.y
	_seek(next_time)


func _change_duration(frame_count: float) -> void:
	_flush_auto_key()
	var animation := _document.get_clip(_clip_name)
	var length := Frames.to_seconds(roundi(frame_count))
	if animation == null or is_equal_approx(animation.length, length):
		return
	var fraction := _time / animation.length
	var result := _document.set_duration(_clip_name, length)
	if result == OK:
		_time = Frames.snap_in_clip(fraction * length, length)
		_bind_clip(_clip_name, false)
	else:
		_duration.set_value_no_signal(Frames.last_frame(animation.length))
		if result == ERR_ALREADY_EXISTS:
			_status.text = "Choose a longer duration to keep keys and notify bounds on distinct frames."
		else:
			_check_result(result, "Could not retime the animation")


func _keys_for_control(control: Node3D) -> Array[Array]:
	var keys: Array[Array] = []
	if control == _rig:
		for side in ["left", "right"]:
			for channel in HAND_CHANNELS:
				keys.append(_property_key(control, StringName(side + "_" + channel)))
	else:
		for property: StringName in [&"position", &"quaternion", &"scale", &"visible"]:
			var key := _property_key(control, property)
			if not key.is_empty():
				keys.append(key)
	return keys


func _property_key(control: Node3D, property: StringName) -> Array:
	var path := _rig.get_path_to(control)
	if control == _rig:
		var field := String(property)
		if field.begins_with("left_") or field.begins_with("right_"):
			var channel := field.substr(field.find("_") + 1)
			if channel in HAND_CHANNELS:
				return [NodePath(".:%s" % field), Animation.TYPE_VALUE, control.get(property), property]
		return []
	match property:
		&"position":
			if _preview.supports_translation(control):
				return [path, Animation.TYPE_POSITION_3D, control.position, property]
		&"rotation", &"rotation_degrees", &"quaternion":
			if _preview.supports_rotation(control):
				return [path, Animation.TYPE_ROTATION_3D, control.quaternion, &"quaternion"]
		&"scale":
			if control is GripSocket:
				return [path, Animation.TYPE_SCALE_3D, control.scale, property]
		&"visible":
			if control is GripSocket:
				return [NodePath("%s:visible" % path), Animation.TYPE_VALUE, control.visible, property]
	return []


func _key_selected() -> void:
	_flush_auto_key()
	var keys: Array[Array] = []
	for control in _selected_controls:
		keys.append_array(_keys_for_control(control))
	_insert_keys(keys)


func _refresh_key_selected() -> void:
	var count := _selected_controls.size()
	%KeyControl.disabled = count == 0
	%KeyControl.text = "Key Selected (%d)" % count if count > 1 else "Key Selected"


func _key_pose() -> void:
	_flush_auto_key()
	var keys: Array[Array] = []
	for control in _controls:
		keys.append_array(_keys_for_control(control))
	_insert_keys(keys)


func _insert_keys(keys: Array[Array], action := "Set Pose Keys", on_applied := Callable()) -> bool:
	if keys.is_empty():
		return false
	if _clip_name.is_empty():
		_pending_keys = keys.duplicate()
		_show_name_dialog(ClipAction.NEW)
		return false
	_set_playing(false)
	var samples: Array[Array] = []
	for key in keys:
		samples.append([key[0], key[1], key[2]])
	if _check_result(_document.insert_keys(_clip_name, _time, samples, action, on_applied), "Could not add pose keys"):
		_time = Frames.snap_in_clip(_time, _document.get_clip(_clip_name).length)
		_bind_clip(_clip_name, false)
		_apply_pending_pose_restore()
		_status.text = "Keyed %d channels at frame %d." % [samples.size(), Frames.to_frame(_time)]
		return true
	return false


func _on_timeline_edit(operation: StringName, args: Dictionary) -> void:
	_begin_scrub()
	var selected_index := _document.edit_timeline_tracks(_clip_name, operation, args)
	if selected_index < 0:
		return
	_bind_clip(_clip_name, false)
	_timeline.select_edit_result(operation, args, selected_index)


func _change_playback_range(start: float, end: float) -> void:
	_begin_scrub()
	var result := _document.set_playback_range(_clip_name, start, end)
	if _check_result(result, "Could not set playback range"):
		_bind_clip(_clip_name, false)


func _move_pose_keys(from: PackedFloat64Array, to: PackedFloat64Array) -> void:
	_begin_scrub()
	if _check_result(_document.move_pose_key_selection(_clip_name, from, to), "Could not move the selected pose keys"):
		_time = Frames.snap_in_clip(to[0], _document.get_clip(_clip_name).length)
		_bind_clip(_clip_name, false)
		_timeline.select_pose_keys(to)
		_status.text = "Moved %d pose diamonds." % to.size() if to.size() > 1 else "Moved pose key."


func _delete_pose_keys(times: PackedFloat64Array) -> void:
	_begin_scrub()
	if _check_result(_document.delete_pose_key_selection(_clip_name, times), "Could not delete the selected pose keys"):
		_bind_clip(_clip_name, false)
		_status.text = "Deleted %d pose diamonds." % times.size() if times.size() > 1 else "Deleted pose key."


func _copy_pose_keys(times: PackedFloat64Array) -> void:
	var snapshot := _document.copy_pose_keys(_clip_name, times)
	if snapshot != null:
		_pose_clipboard = snapshot
		_status.text = "Copied %d pose diamonds." % times.size()


func _paste_pose_keys(time: float) -> void:
	if _pose_clipboard == null:
		_status.text = "Select pose diamonds and press Ctrl+C first."
		return
	_paste_pose_snapshot(_pose_clipboard, time, true)


func _duplicate_pose_keys(from: PackedFloat64Array, to: PackedFloat64Array) -> void:
	if not to.is_empty():
		var snapshot := _document.copy_pose_keys(_clip_name, from)
		if snapshot != null:
			_paste_pose_snapshot(snapshot, to[0], false)


func _paste_pose_snapshot(snapshot: Animation, anchor: float, overwrite: bool) -> void:
	_begin_scrub()
	var action := "paste" if overwrite else "duplicate"
	var result := _document.paste_pose_keys(_clip_name, snapshot, anchor, overwrite)
	if not _check_result(result, "Could not %s the selected pose keys" % action):
		return
	var times := ClipLibrary.paste_pose_key_times(snapshot, anchor)
	_time = times[0]
	_bind_clip(_clip_name, false)
	_timeline.select_pose_keys(times)
	_status.text = "Pasted %d pose diamonds." % times.size() if overwrite else "Duplicated %d pose diamonds." % times.size()


func _start_pose_blend(times: PackedFloat64Array) -> void:
	_begin_scrub()
	_pose_blend_source = _document.get_clip(_clip_name)
	_pose_blend_times = times


func _preview_pose_blend(amount: float) -> void:
	if _pose_blend_source != null:
		var draft := PoseNeighborBlend.build(_pose_blend_source, _pose_blend_times, amount)
		_install_preview_animation(draft if draft else _pose_blend_source)


func _commit_pose_blend(amount: float) -> void:
	if _pose_blend_source == null:
		return
	var result := _document.blend_pose_keys(_clip_name, _pose_blend_times, amount)
	if result == OK:
		_bind_clip(_clip_name, false)
		_status.text = "Blended the selected pose keys."
	else:
		_cancel_pose_blend()
		if result != ERR_SKIP:
			_check_result(result, "Could not blend the selected pose keys")


func _cancel_pose_blend() -> void:
	if _pose_blend_source == null:
		return
	var source := _pose_blend_source
	_pose_blend_source = null
	_pose_blend_times.clear()
	_install_preview_animation(source)


func _undo() -> void:
	_step_history(false)


func _redo() -> void:
	_step_history(true)


func _step_history(forward: bool) -> void:
	_begin_scrub()
	var revision := _document.get_library_revision()
	var changed := _document.redo() if forward else _document.undo()
	if not changed:
		return
	if revision != _document.get_library_revision():
		_refresh_clips(_clip_name, false)
		_apply_pending_pose_restore()
	else:
		_refresh_property_rows()
		_refresh_history_buttons()
		_preview.refresh_pose_guides()


func _refresh_history_buttons() -> void:
	%Undo.disabled = not _document.has_undo()
	%Redo.disabled = not _document.has_redo()


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or not (event is InputEventKey and event.pressed and not event.echo):
		return
	var focus := get_viewport().gui_get_focus_owner()
	if focus is LineEdit or focus is TextEdit or not event.is_command_or_control_pressed():
		return
	if event.keycode == KEY_Z and not event.shift_pressed:
		_undo()
	elif event.keycode == KEY_Y or (event.keycode == KEY_Z and event.shift_pressed):
		_redo()
	else:
		return
	get_viewport().set_input_as_handled()


func has_library_changes() -> bool:
	return _library != null and _document.is_dirty()


func save_library() -> void:
	_flush_auto_key()
	if not has_library_changes():
		return
	if FileAccess.get_sha256(LIBRARY_PATH) != _library_file_hash:
		_status.text = "The animation library changed on disk. The workspace still has your draft."
		return
	if not _check_result(_document.save(LIBRARY_PATH), "Could not save the animation library"):
		return
	_library_file_hash = FileAccess.get_sha256(LIBRARY_PATH)
	_publish_library()
	EditorInterface.get_resource_filesystem().update_file(LIBRARY_PATH)
	_status.text = "Saved the PlayerArms animation library."


func _publish_library() -> void:
	if not ResourceLoader.has_cached(LIBRARY_PATH):
		return
	var live_library := load(LIBRARY_PATH) as AnimationLibrary
	if live_library == null:
		return
	for name in live_library.get_animation_list():
		if not _library.has_animation(name):
			live_library.remove_animation(name)
	for name in _library.get_animation_list():
		live_library.add_animation(name, _library.get_animation(name).duplicate(true))


func _check_result(result: Error, label: String) -> bool:
	if result != OK:
		_status.text = "%s. %s" % [label, error_string(result)]
	return result == OK
