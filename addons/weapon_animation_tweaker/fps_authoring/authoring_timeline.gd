@tool
extends VBoxContainer
## Displays the playhead, pose keys and authored event or curve lanes for a clip.

signal seek_requested(time: float)
signal scrub_started
signal status_requested(message: String)
signal edit_requested(operation: StringName, args: Dictionary)
signal playback_toggled
signal curve_view_changed(enabled: bool)
signal pose_keys_moved(from_times: PackedFloat64Array, to_times: PackedFloat64Array)
signal pose_keys_deleted(times: PackedFloat64Array)
signal pose_keys_duplicated(from_times: PackedFloat64Array, to_times: PackedFloat64Array)
signal pose_keys_copied(times: PackedFloat64Array)
signal pose_keys_pasted(time: float)
signal pose_blend_started(times: PackedFloat64Array)
signal pose_blend_changed(amount: float)
signal pose_blend_ended(amount: float)
signal pose_blend_cancelled
signal range_edit_requested(start: float, end: float)

const ClipLibrary = preload("clip_library.gd")
const ClipTracks = preload("../clip_tracks.gd")
const Frames = preload("authoring_frames.gd")
const PoseNeighborBlend = preload("pose_neighbor_blend.gd")
const Ruler = preload("pose_key_ruler.gd")
const TrackTimeline = preload("../track_timeline.gd")
const TrackCanvas = preload("../track_timeline_canvas.gd")

## Chooses how the active clip is previewed.
enum PlaybackMode {
	## Stop after one playback through the full clip.
	ONCE,
	## Keep repeating the entire clip.
	LOOP_CLIP,
	## Keep repeating the authored In and Out range.
	LOOP_RANGE,
}

var _animation: Animation
var _mode := PlaybackMode.LOOP_CLIP
var _range := Vector2.ZERO
var _playhead := 0.0
var _syncing := false
var _curves_only := false

@onready var _ruler: Ruler = %Ruler
@onready var _tracks: TrackTimeline = %TrackTimeline
@onready var _canvas: TrackCanvas = %TrackCanvas
@onready var _loop_start: SpinBox = %LoopStart
@onready var _loop_end: SpinBox = %LoopEnd
@onready var _playback_mode: OptionButton = %PlaybackMode


func _ready() -> void:
	_tracks.bind_ruler(_ruler)
	_tracks.set_edit_frame_rate(Frames.FPS)
	_tracks.edit_requested.connect(edit_requested.emit)
	_tracks.status_requested.connect(status_requested.emit)
	_tracks.seek_requested.connect(_emit_seek)
	_ruler.value_changed.connect(_emit_seek)
	_ruler.drag_started.connect(scrub_started.emit)
	_ruler.pose_keys_moved.connect(pose_keys_moved.emit)
	_ruler.pose_keys_deleted.connect(pose_keys_deleted.emit)
	_ruler.pose_keys_duplicated.connect(pose_keys_duplicated.emit)
	_ruler.pose_keys_copied.connect(pose_keys_copied.emit)
	_ruler.pose_keys_pasted.connect(pose_keys_pasted.emit)
	_ruler.pose_key_selection_changed.connect(_update_pose_blend)
	_tracks.pose_blend_started.connect(func() -> void:
		pose_blend_started.emit(_ruler.get_selected_pose_keys())
	)
	_tracks.pose_blend_changed.connect(pose_blend_changed.emit)
	_tracks.pose_blend_ended.connect(pose_blend_ended.emit)
	_tracks.pose_blend_cancelled.connect(pose_blend_cancelled.emit)
	_playback_mode.add_item("Play Once", PlaybackMode.ONCE)
	_playback_mode.add_item("Loop Clip", PlaybackMode.LOOP_CLIP)
	_playback_mode.add_item("Loop Range", PlaybackMode.LOOP_RANGE)
	_playback_mode.select(PlaybackMode.LOOP_CLIP)
	_playback_mode.item_selected.connect(_on_playback_mode)
	_loop_start.value_changed.connect(_set_range_endpoint.bind(true))
	_loop_end.value_changed.connect(_set_range_endpoint.bind(false))
	%SetLoopStart.pressed.connect(_set_range_endpoint_here.bind(true))
	%SetLoopEnd.pressed.connect(_set_range_endpoint_here.bind(false))
	%ZoomIn.pressed.connect(_ruler.zoom_in)
	%ZoomOut.pressed.connect(_ruler.zoom_out)
	%FitTimeline.pressed.connect(_fit)
	%PreviousKey.pressed.connect(_ruler.step_keyframe.bind(-1))
	%NextKey.pressed.connect(_ruler.step_keyframe.bind(1))
	%ShowTimeline.pressed.connect(_show_curves.bind(false))
	%ShowCurves.pressed.connect(_show_curves.bind(true))
	%AddCurve.pressed.connect(_tracks.add_curve_track)
	set_clip(null)


## Set the source clip, including its saved In and Out range.
func set_clip(animation: Animation, reset_view := false, saved_range := Vector2.ZERO) -> void:
	_animation = animation
	var duration := animation.length if animation else 0.0
	_range = saved_range if saved_range.y > saved_range.x else ClipLibrary.playback_range_for(animation)
	_syncing = true
	_ruler.editable = animation != null
	_ruler.max_value = duration
	_ruler.set_key_times(ClipLibrary.get_pose_key_times(animation))
	if reset_view:
		_ruler.clear_pose_selection()
		_tracks.select_track(false, -1)
		_ruler.fit()
	_syncing = false
	_refresh_tracks()
	_refresh_range()
	_update_pose_blend(_ruler.get_selected_pose_keys())
	for button: BaseButton in [
		_playback_mode, %ZoomIn, %ZoomOut, %FitTimeline, %PreviousKey, %NextKey, %ShowTimeline, %ShowCurves,
	]:
		button.disabled = animation == null


## Reflect playback or a scrub initiated from another workspace control.
func set_playhead(time: float) -> void:
	_playhead = time
	_ruler.set_value_no_signal(time)
	_tracks.set_playhead(time)


## Highlight the moved pose keys after the clip transaction succeeds.
func select_pose_keys(times: PackedFloat64Array) -> void:
	_ruler.select_pose_keys(times)


func _update_pose_blend(times: PackedFloat64Array) -> void:
	_tracks.set_pose_blend_available(PoseNeighborBlend.can_blend(_animation, times))


## Return the playback interval in clip seconds.
func playback_range() -> Vector2:
	if _animation == null:
		return Vector2.ZERO
	return _range if _mode == PlaybackMode.LOOP_RANGE else Vector2(0.0, _animation.length)


func is_looping() -> bool:
	return _mode != PlaybackMode.ONCE


## Restore the relevant selection after a committed marker, notify or curve edit.
func select_edit_result(operation: StringName, args: Dictionary, index: int) -> void:
	match operation:
		&"add_marker", &"set_marker":
			_tracks.select_marker(index)
		&"remove_marker":
			_tracks.select_marker(-1)
		&"add_notify_track":
			_show_curves(false)
			_tracks.select_track(false, index)
		&"add_curve_track", &"add_curve_preset":
			_show_curves(true)
			_tracks.select_track(true, index)
			_canvas.set_curve_expanded(index, true)
		&"add_notify", &"set_notify":
			_tracks.select_track(false, int(args.track), index)
		&"add_curve_key", &"set_curve_key":
			_tracks.select_track(true, int(args.track), index)
		&"remove_track":
			_tracks.select_track(false, -1)


func _on_playback_mode(index: int) -> void:
	_mode = _playback_mode.get_item_id(index) as PlaybackMode
	_refresh_range()


func _refresh_range() -> void:
	%Region.visible = _animation != null and _mode == PlaybackMode.LOOP_RANGE
	var last_frame := _last_frame()
	var region := _range_frames(last_frame)
	_syncing = true
	_loop_start.max_value = maxi(0, region.y - 1)
	_loop_end.min_value = 0
	_loop_end.max_value = last_frame
	_loop_end.min_value = mini(last_frame, region.x + 1)
	_loop_start.set_value_no_signal(region.x)
	_loop_end.set_value_no_signal(region.y)
	_loop_start.editable = last_frame > 0
	_loop_end.editable = last_frame > 0
	%SetLoopStart.disabled = last_frame == 0
	%SetLoopEnd.disabled = last_frame == 0
	_syncing = false
	if %Region.visible:
		_ruler.set_loop_region(_range.x, _range.y)
	else:
		_ruler.clear_loop_region()


func _set_range_endpoint_here(is_start: bool) -> void:
	_set_range_endpoint(clampi(Frames.to_frame(_playhead), 0, _last_frame()), is_start)
	_ruler.grab_focus()


func _set_range_endpoint(frame: float, is_start: bool) -> void:
	if _syncing or _animation == null or not is_finite(frame):
		return
	var last_frame := _last_frame()
	var region := _range_frames(last_frame)
	if is_start:
		region.x = roundi(frame)
	else:
		region.y = roundi(frame)
	if region.x < 0 or region.y > last_frame or region.y <= region.x:
		status_requested.emit("Playback In must be at least one frame before Out.")
		_refresh_range()
		return
	var start := Frames.to_seconds(region.x)
	var end := Frames.to_seconds(region.y)
	if not is_equal_approx(start, _range.x) or not is_equal_approx(end, _range.y):
		range_edit_requested.emit(start, end)


func _last_frame() -> int:
	return Frames.last_frame(_animation.length) if _animation else 0


func _range_frames(last_frame: int) -> Vector2i:
	var start := clampi(Frames.to_frame(_range.x), 0, maxi(last_frame - 1, 0))
	var end := clampi(Frames.to_frame(_range.y), mini(start + 1, last_frame), last_frame)
	return Vector2i(start, end)


func _fit() -> void:
	_ruler.fit()
	_tracks.fit_value_axes()


func _emit_seek(time: float) -> void:
	if not _syncing:
		seek_requested.emit(time)


func _show_curves(enabled: bool) -> void:
	if _curves_only != enabled:
		_curves_only = enabled
		_tracks.select_track(enabled, -1)
		_refresh_tracks()
		if enabled and _animation and not ClipTracks.read_from(_animation).curve_tracks.is_empty():
			_canvas.set_curve_expanded(0, true)
		curve_view_changed.emit(enabled)
	%ShowTimeline.set_pressed_no_signal(not enabled)
	%ShowCurves.set_pressed_no_signal(enabled)


func _refresh_tracks() -> void:
	var duration := _animation.length if _animation else 0.0
	var tracks := ClipTracks.read_from(_animation) if _animation else null
	if tracks and _curves_only:
		tracks = tracks.copy()
		tracks.markers.clear()
		tracks.notify_tracks.clear()
	_tracks.set_clip(tracks, duration)
	_tracks.set_playhead(_playhead)
	%TrackDetails.visible = tracks != null and not tracks.is_empty()
	%AddClipMarker.visible = not _curves_only
	%AddCurve.visible = _curves_only


func _unhandled_key_input(event: InputEvent) -> void:
	if not is_visible_in_tree() or _animation == null or not (event is InputEventKey and event.pressed):
		return
	if event.alt_pressed or event.ctrl_pressed or event.meta_pressed or event.shift_pressed:
		return
	var focused := get_viewport().gui_get_focus_owner()
	if focused is LineEdit or focused is TextEdit:
		return
	match event.keycode:
		KEY_DELETE:
			if not _tracks.handle_delete_key(focused, event.echo):
				return
		KEY_M:
			if event.echo:
				return
			_show_curves(false)
			_tracks.add_marker_at_playhead()
		KEY_SPACE:
			if event.echo or focused is BaseButton or focused is SpinBox:
				return
			playback_toggled.emit()
		KEY_COMMA, KEY_PERIOD:
			_ruler.step_keyframe(-1 if event.keycode == KEY_COMMA else 1)
		KEY_F:
			if focused != _ruler and focused != _canvas:
				return
			_fit()
		_:
			return
	get_viewport().set_input_as_handled()
