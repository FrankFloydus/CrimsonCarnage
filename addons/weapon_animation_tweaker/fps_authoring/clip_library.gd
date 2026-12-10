@tool
extends RefCounted
## Edits a Godot animation library with undoable clip and key operations.

signal changed

const AnimationTweaks = preload("res://addons/weapon_animation_tweaker/animation_tweaks.gd")
const ClipTracks = preload("res://addons/weapon_animation_tweaker/clip_tracks.gd")
const RichCurve = preload("res://addons/weapon_animation_tweaker/rich_float_curve.gd")
const Frames = preload("authoring_frames.gd")
const PoseNeighborBlend = preload("pose_neighbor_blend.gd")
const PLAYBACK_RANGE_METADATA := &"weapon_tweaker_playback_range"
const POSE_TRACK_TYPES: Array[Animation.TrackType] = [
	Animation.TYPE_POSITION_3D, Animation.TYPE_ROTATION_3D, Animation.TYPE_SCALE_3D,
	Animation.TYPE_VALUE,
]

var _library: AnimationLibrary
var _history := UndoRedo.new()
var _library_revision := LibraryRevision.new()
var _latest_revision: int
var _saved_revision: int


func setup(library: AnimationLibrary) -> void:
	if library == _library:
		return
	_history.clear_history()
	_library = library
	_latest_revision += 1
	_library_revision.value = _latest_revision
	mark_saved()
	changed.emit()


func clip_names() -> PackedStringArray:
	var names := PackedStringArray()
	if _library != null:
		for name in _library.get_animation_list():
			if name != &"RESET":
				names.append(String(name))
	return names


func get_clip(name: StringName) -> Animation:
	if _library == null or not _library.has_animation(name):
		return null
	return _library.get_animation(name)


func create_clip(name: StringName, duration: float) -> Error:
	var validation := _validate_new_name(name)
	if validation != OK:
		return validation
	if not _is_valid_duration(duration):
		return ERR_INVALID_PARAMETER
	var clip := Animation.new()
	clip.length = maxf(Frames.STEP, Frames.snap(duration))
	clip.step = Frames.STEP
	_edit("Create Animation", _library.add_animation.bind(name, clip), _library.remove_animation.bind(name))
	return OK


func rename_clip(from: StringName, to: StringName) -> Error:
	if get_clip(from) == null or from == &"RESET":
		return ERR_DOES_NOT_EXIST
	if from == to:
		return OK
	var validation := _validate_new_name(to)
	if validation != OK:
		return validation
	_edit("Rename Animation", _library.rename_animation.bind(from, to), _library.rename_animation.bind(to, from))
	return OK


func duplicate_clip(source: StringName, destination: StringName) -> Error:
	var clip := get_clip(source)
	if clip == null or source == &"RESET":
		return ERR_DOES_NOT_EXIST
	var validation := _validate_new_name(destination)
	if validation != OK:
		return validation
	var copy := clip.duplicate(true) as Animation
	_edit("Duplicate Animation", _library.add_animation.bind(destination, copy), _library.remove_animation.bind(destination))
	return OK


func delete_clip(name: StringName) -> Error:
	var clip := get_clip(name)
	if clip == null or name == &"RESET":
		return ERR_DOES_NOT_EXIST
	_edit("Delete Animation", _library.remove_animation.bind(name), _library.add_animation.bind(name, clip))
	return OK


func set_duration(name: StringName, duration: float) -> Error:
	var clip := get_clip(name)
	if clip == null or name == &"RESET":
		return ERR_DOES_NOT_EXIST
	if not _is_valid_duration(duration):
		return ERR_INVALID_PARAMETER
	duration = maxf(Frames.STEP, Frames.snap(duration))
	if is_equal_approx(clip.length, duration):
		return OK
	var draft := AnimationTweaks.apply(clip, [], 0.0, 1.0, 1.0, 1.0, 0.0, duration)
	if draft == null:
		return ERR_UNAVAILABLE
	if not _snap_pose_keys(draft):
		return ERR_ALREADY_EXISTS
	draft.step = Frames.STEP
	var ratio := draft.length / clip.length
	if clip.has_meta(ClipTracks.METADATA_KEY):
		var tracks := get_timeline_tracks(name)
		if not tracks.is_valid(clip.length) or not tracks.retime(ratio):
			return ERR_INVALID_DATA
		if not _snap_timeline_tracks(tracks, draft.length):
			return ERR_ALREADY_EXISTS
		tracks.write_to(draft)
	if clip.has_meta(PLAYBACK_RANGE_METADATA):
		var region := playback_range_for(clip)
		var last := Frames.last_frame(draft.length)
		var start := clampi(Frames.to_frame(region.x * ratio), 0, last - 1)
		var end := clampi(Frames.to_frame(region.y * ratio), start + 1, last)
		_write_playback_range(draft, Vector2(Frames.to_seconds(start), Frames.to_seconds(end)))
	_replace("Retime Animation", name, clip, draft)
	return OK


## Return an independent snapshot of markers, notify lanes, and float curves.
func get_timeline_tracks(name: StringName) -> ClipTracks:
	return ClipTracks.read_from(get_clip(name)).copy()


## Apply one edit from the track timeline and return the affected row or key index.
## Returns -1 when the edit was unchanged or could not be applied.
func edit_timeline_tracks(name: StringName, operation: StringName, args: Dictionary) -> int:
	var clip := get_clip(name)
	if clip == null or name == &"RESET":
		return -1
	var tracks := get_timeline_tracks(name)
	var index := tracks.apply_edit(operation, _snap_track_edit(operation, args, clip.length), clip.length)
	if index < 0 or not tracks.is_valid(clip.length):
		return -1
	var draft := clip.duplicate(true) as Animation
	tracks.write_to(draft)
	_replace("Edit Animation Tracks", name, clip, draft)
	return index


## Return the editor playback bounds in clip seconds.
func get_playback_range(name: StringName) -> Vector2:
	return playback_range_for(get_clip(name))


## Read the custom editor loop range, or the whole clip when no range was saved.
static func playback_range_for(clip: Animation) -> Vector2:
	if clip == null:
		return Vector2.ZERO
	var full_range := Vector2(0.0, clip.length)
	var stored: Variant = clip.get_meta(PLAYBACK_RANGE_METADATA, full_range)
	if stored is Vector2 and _is_valid_playback_range(stored, full_range.y):
		return stored
	return full_range


## Edit the playback bounds independently of the clip's actual duration.
func set_playback_range(name: StringName, start: float, end: float) -> Error:
	var clip := get_clip(name)
	if clip == null or name == &"RESET":
		return ERR_DOES_NOT_EXIST
	var duration := Vector2(0.0, clip.length).y
	if not _is_valid_playback_range(Vector2(start, end), duration):
		return ERR_INVALID_PARAMETER
	var region := Vector2(Frames.snap_in_clip(start, clip.length), Frames.snap_in_clip(end, clip.length))
	if not _is_valid_playback_range(region, duration):
		return ERR_INVALID_PARAMETER
	if region == playback_range_for(clip):
		return OK
	var draft := clip.duplicate(true) as Animation
	_write_playback_range(draft, region)
	_replace("Set Playback Range", name, clip, draft)
	return OK


## Return sorted unique times for the pose keys displayed on the ruler.
static func get_pose_key_times(clip: Animation) -> PackedFloat64Array:
	var times := PackedFloat64Array()
	if clip != null:
		for track in clip.get_track_count():
			if clip.track_get_type(track) in POSE_TRACK_TYPES:
				for key in clip.track_get_key_count(track):
					times.append(clip.track_get_key_time(track, key))
	times.sort()
	var unique := PackedFloat64Array()
	for time in times:
		if unique.is_empty() or not is_equal_approx(unique[-1], time):
			unique.append(time)
	return unique


## Empty 3D tracks participate in Godot's mixer and can write default transforms.
## Strip them from old clips for preview while leaving the saved resource intact.
static func animation_for_preview(clip: Animation) -> Animation:
	var clean := clip
	for track in range(clip.get_track_count() - 1, -1, -1):
		if clip.track_get_type(track) in POSE_TRACK_TYPES and clip.track_get_key_count(track) == 0:
			if clean == clip:
				clean = clip.duplicate(true) as Animation
			clean.remove_track(track)
	return clean


## Move all pose keys at the source timestamp in one edit.
## A destination collision on any affected track rejects the entire move.
func move_pose_keys(name: StringName, from_time: float, to_time: float) -> Error:
	return move_pose_key_selection(name, PackedFloat64Array([from_time]), PackedFloat64Array([to_time]))


## Delete all pose keys at the timestamp in one edit.
func delete_pose_keys(name: StringName, time: float) -> Error:
	return delete_pose_key_selection(name, PackedFloat64Array([time]))


## Move the selected poses together, with destinations on the 30 FPS grid.
func move_pose_key_selection(name: StringName, sources: PackedFloat64Array, destinations: PackedFloat64Array) -> Error:
	if sources.size() != destinations.size():
		return ERR_INVALID_PARAMETER
	return _edit_pose_key_selection(name, sources, destinations)


## Delete the selected poses together, removing tracks that lose their last key.
func delete_pose_key_selection(name: StringName, times: PackedFloat64Array) -> Error:
	return _edit_pose_key_selection(name, times, PackedFloat64Array())


## Blend selected pose key values toward their unselected neighbors in one edit.
func blend_pose_keys(name: StringName, times: PackedFloat64Array, amount: float) -> Error:
	var clip := get_clip(name)
	if clip == null or name == &"RESET":
		return ERR_DOES_NOT_EXIST
	var draft := PoseNeighborBlend.build(clip, times, amount)
	if draft == null:
		return ERR_SKIP
	_replace("Blend Neighbor Pose Keys", name, clip, draft)
	return OK


## Copy selected pose diamonds and their channel settings into a detached animation.
func copy_pose_keys(name: StringName, times: PackedFloat64Array) -> Animation:
	var clip := get_clip(name)
	if clip == null or name == &"RESET" or times.is_empty():
		return null
	var available := get_pose_key_times(clip)
	var selected: Dictionary[int, bool] = {}
	for time in times:
		if not _is_pose_key_time(time, clip.length):
			return null
		var index := _find_pose_time(available, time)
		if index < 0:
			return null
		selected[index] = true

	var clipboard := Animation.new()
	clipboard.length = clip.length
	clipboard.step = clip.step
	for track in clip.get_track_count():
		if clip.track_get_type(track) not in POSE_TRACK_TYPES:
			continue
		var destination := -1
		for key in clip.track_get_key_count(track):
			var time := clip.track_get_key_time(track, key)
			if not selected.has(_find_pose_time(available, time)):
				continue
			if destination < 0:
				destination = _copy_pose_track_settings(clip, track, clipboard)
			if _copy_pose_key(clip, track, key, clipboard, destination, time) < 0:
				return null
	return clipboard if clipboard.get_track_count() > 0 else null


## Return the aligned paste positions, starting with the earliest selected pose.
static func paste_pose_key_times(clipboard: Animation, target_anchor: float) -> PackedFloat64Array:
	var result := PackedFloat64Array()
	if not is_finite(target_anchor) or target_anchor < 0.0:
		return result
	var times := get_pose_key_times(clipboard)
	if times.is_empty():
		return result
	var source_frame := Frames.to_frame(times[0])
	var target_frame := Frames.to_frame(target_anchor)
	var previous := -1
	for time in times:
		var frame := target_frame + Frames.to_frame(time) - source_frame
		if frame <= previous:
			return PackedFloat64Array()
		previous = frame
		result.append(Frames.to_seconds(frame))
	return result


## Paste the selection in one undo step. Regular paste can replace matching
## keys and extend the clip. Duplicate placement requires free pose frames.
func paste_pose_keys(name: StringName, clipboard: Animation, target_anchor: float, overwrite := false) -> Error:
	var clip := get_clip(name)
	if clip == null or name == &"RESET":
		return ERR_DOES_NOT_EXIST
	if clipboard == null or not _is_pose_key_time(target_anchor, clip.length):
		return ERR_INVALID_PARAMETER
	var placements := paste_pose_key_times(clipboard, target_anchor)
	if placements.is_empty():
		return ERR_INVALID_PARAMETER
	if not overwrite:
		if not _is_pose_key_time(placements[-1], clip.length):
			return ERR_INVALID_PARAMETER
		var occupied := get_pose_key_times(clip)
		for placement in placements:
			if _find_pose_time(occupied, placement) >= 0:
				return ERR_ALREADY_EXISTS

	var draft := clip.duplicate(true) as Animation
	draft.length = maxf(clip.length, placements[-1])
	draft.step = Frames.STEP
	var times := get_pose_key_times(clipboard)
	for track in clipboard.get_track_count():
		var type := clipboard.track_get_type(track)
		if type not in POSE_TRACK_TYPES:
			continue
		var destination := draft.find_track(clipboard.track_get_path(track), type)
		if destination < 0:
			destination = _copy_pose_track_settings(clipboard, track, draft)
		elif draft.track_is_compressed(destination):
			return ERR_UNAVAILABLE
		for key in clipboard.track_get_key_count(track):
			var position := _find_pose_time(times, clipboard.track_get_key_time(track, key))
			var time := placements[position]
			var existing := draft.track_find_key(destination, time, Animation.FIND_MODE_APPROX)
			if existing >= 0:
				if not overwrite:
					return ERR_ALREADY_EXISTS
				draft.track_remove_key(destination, existing)
			var key_count := draft.track_get_key_count(destination)
			if _copy_pose_key(clipboard, track, key, draft, destination, time) < 0:
				return ERR_CANT_CREATE
			if draft.track_get_key_count(destination) != key_count + 1:
				return ERR_ALREADY_EXISTS
	_replace("Paste Pose Keys" if overwrite else "Duplicate Pose Keys", name, clip, draft)
	return OK


## Each entry is [NodePath, Animation.TrackType, value]. A batch edits one undo step.
func insert_keys(
	name: StringName, time: float, keys: Array[Array], action := "Set Pose Keys", on_applied := Callable()
) -> Error:
	var clip := get_clip(name)
	if clip == null or name == &"RESET":
		return ERR_DOES_NOT_EXIST
	if not is_finite(time) or keys.is_empty():
		return ERR_INVALID_PARAMETER
	var draft := clip.duplicate(true) as Animation
	draft.step = Frames.STEP
	var seconds := Frames.snap_in_clip(time, clip.length)
	for key in keys:
		if key.size() != 3 or key[0] is not NodePath or key[1] is not int:
			return ERR_INVALID_PARAMETER
		var path: NodePath = key[0]
		var type: int = key[1]
		var value: Variant = key[2]
		var error := _insert_key(draft, path, type, seconds, value)
		if error != OK:
			return error
	_replace(action, name, clip, draft, on_applied)
	return OK


func move_key(name: StringName, track_idx: int, key_idx: int, new_time: float) -> Error:
	var clip := get_clip(name)
	if clip == null or name == &"RESET":
		return ERR_DOES_NOT_EXIST
	if not _has_key(clip, track_idx, key_idx) or not is_finite(new_time):
		return ERR_INVALID_PARAMETER
	if clip.track_is_compressed(track_idx):
		return ERR_UNAVAILABLE
	var seconds := Frames.snap_in_clip(new_time, clip.length)
	if is_equal_approx(clip.track_get_key_time(track_idx, key_idx), seconds):
		return OK
	if clip.track_find_key(track_idx, seconds, Animation.FIND_MODE_APPROX) >= 0:
		return ERR_ALREADY_EXISTS
	var draft := clip.duplicate(true) as Animation
	draft.step = Frames.STEP
	draft.track_set_key_time(track_idx, key_idx, seconds)
	if draft.track_get_key_count(track_idx) != clip.track_get_key_count(track_idx):
		return ERR_ALREADY_EXISTS
	_replace("Move Animation Key", name, clip, draft)
	return OK


func delete_key(name: StringName, track_idx: int, key_idx: int) -> Error:
	var clip := get_clip(name)
	if clip == null or name == &"RESET":
		return ERR_DOES_NOT_EXIST
	if not _has_key(clip, track_idx, key_idx):
		return ERR_INVALID_PARAMETER
	if clip.track_is_compressed(track_idx):
		return ERR_UNAVAILABLE
	var draft := clip.duplicate(true) as Animation
	_remove_key(draft, track_idx, key_idx)
	_replace("Delete Animation Key", name, clip, draft)
	return OK


## Records a pose change that the preview has already applied.
func record_pose_change(action: String, forward: Callable, backward: Callable,
		merge_mode: UndoRedo.MergeMode = UndoRedo.MERGE_DISABLE) -> void:
	_edit(action, forward, backward, false, merge_mode)


## Identifies the current library state independently of transient pose history.
func get_library_revision() -> int:
	return _library_revision.value


func has_undo() -> bool:
	return _history.has_undo()


func has_redo() -> bool:
	return _history.has_redo()


func undo() -> bool:
	if not _history.undo():
		return false
	changed.emit()
	return true


func redo() -> bool:
	if not _history.redo():
		return false
	changed.emit()
	return true


func mark_saved() -> void:
	_saved_revision = get_library_revision()


func is_dirty() -> bool:
	return _library != null and get_library_revision() != _saved_revision


func save(path: String = "") -> Error:
	if _library == null:
		return ERR_UNCONFIGURED
	var destination := path if not path.is_empty() else _library.resource_path
	if destination.is_empty():
		return ERR_INVALID_PARAMETER
	var error := ResourceSaver.save(_library, destination)
	if error == OK:
		mark_saved()
	return error


func _notification(what: int) -> void:
	if what == NOTIFICATION_PREDELETE:
		_history.free()


func _validate_new_name(name: StringName) -> Error:
	if _library == null:
		return ERR_UNCONFIGURED
	var label := String(name)
	if name == &"RESET" or label.is_empty() or label.strip_edges() != label \
			or label.replace_chars("/:,[\n\r\t", "_".unicode_at(0)) != label:
		return ERR_INVALID_PARAMETER
	if _library.has_animation(name):
		return ERR_ALREADY_EXISTS
	return OK


func _is_valid_duration(duration: float) -> bool:
	return is_finite(duration) and duration >= AnimationTweaks.MIN_DURATION


func _has_key(clip: Animation, track: int, key: int) -> bool:
	return track >= 0 and track < clip.get_track_count() and key >= 0 and key < clip.track_get_key_count(track)


static func _write_playback_range(clip: Animation, region: Vector2) -> void:
	if region == Vector2(0.0, clip.length):
		clip.remove_meta(PLAYBACK_RANGE_METADATA)
	else:
		clip.set_meta(PLAYBACK_RANGE_METADATA, region)


static func _is_valid_playback_range(region: Vector2, duration: float) -> bool:
	return region.is_finite() and region.x >= 0.0 and region.x < region.y and region.y <= duration


func _edit_pose_key_selection(name: StringName, sources: PackedFloat64Array, destinations: PackedFloat64Array) -> Error:
	var clip := get_clip(name)
	if clip == null or name == &"RESET":
		return ERR_DOES_NOT_EXIST
	if sources.is_empty():
		return ERR_INVALID_PARAMETER
	var moving := not destinations.is_empty()
	var times := get_pose_key_times(clip)
	var selected: Dictionary[int, float] = {}
	var moves := false
	for index in sources.size():
		if not _is_pose_key_time(sources[index], clip.length):
			return ERR_INVALID_PARAMETER
		var pose := _find_pose_time(times, sources[index])
		if pose < 0:
			return ERR_DOES_NOT_EXIST
		if selected.has(pose):
			return ERR_INVALID_PARAMETER
		var target := times[pose]
		if moving:
			if not _is_pose_key_time(destinations[index], clip.length):
				return ERR_INVALID_PARAMETER
			target = Frames.snap_in_clip(destinations[index], clip.length)
			moves = moves or not is_equal_approx(times[pose], target)
		selected[pose] = target
	if moving and not moves:
		return OK
	if moving and _pose_targets_conflict(times, selected):
		return ERR_ALREADY_EXISTS

	var draft := clip.duplicate(true) as Animation
	if moving:
		draft.step = Frames.STEP
	# Removing an emptied track must not change the indexes of earlier tracks.
	for track in range(clip.get_track_count() - 1, -1, -1):
		if clip.track_get_type(track) not in POSE_TRACK_TYPES:
			continue
		var keys: Dictionary[int, float] = {}
		var key_count := clip.track_get_key_count(track)
		for key in range(key_count - 1, -1, -1):
			var pose := _find_pose_time(times, clip.track_get_key_time(track, key))
			if selected.has(pose):
				keys[key] = selected[pose]
		if keys.is_empty():
			continue
		if clip.track_is_compressed(track):
			return ERR_UNAVAILABLE
		if not moving and keys.size() == key_count:
			draft.remove_track(track)
			continue
		# Vacate all selected times before inserting any move destinations.
		for key in keys:
			draft.track_remove_key(track, key)
		if moving:
			for key in keys:
				var value: Variant = clip.track_get_key_value(track, key)
				var transition := clip.track_get_key_transition(track, key)
				if draft.track_insert_key(track, keys[key], value, transition) < 0:
					return ERR_UNAVAILABLE
			if draft.track_get_key_count(track) != key_count:
				return ERR_ALREADY_EXISTS
	_replace("Move Pose Keys" if moving else "Delete Pose Keys", name, clip, draft)
	return OK


static func _is_pose_key_time(time: float, duration: float) -> bool:
	return is_finite(time) and time >= 0.0 and (time <= duration or is_equal_approx(time, duration))


static func _find_pose_time(times: PackedFloat64Array, time: float) -> int:
	var index := times.bsearch(time)
	# Match the earliest approximate key, as in get_pose_key_times().
	if index > 0 and is_equal_approx(times[index - 1], time):
		return index - 1
	if index < times.size() and is_equal_approx(times[index], time):
		return index
	return -1


static func _pose_targets_conflict(times: PackedFloat64Array, selected: Dictionary[int, float]) -> bool:
	var occupied := PackedFloat64Array()
	for pose in times.size():
		if not selected.has(pose):
			occupied.append(times[pose])
	var frames: Dictionary[int, bool] = {}
	for destination in selected.values():
		var frame := Frames.to_frame(destination)
		if frames.has(frame) or _find_pose_time(occupied, destination) >= 0:
			return true
		frames[frame] = true
	return false


static func _copy_pose_track_settings(source: Animation, track: int, destination: Animation) -> int:
	var type := source.track_get_type(track)
	var index := destination.add_track(type)
	destination.track_set_path(index, source.track_get_path(track))
	destination.track_set_imported(index, source.track_is_imported(track))
	destination.track_set_enabled(index, source.track_is_enabled(track))
	destination.track_set_interpolation_type(index, source.track_get_interpolation_type(track))
	destination.track_set_interpolation_loop_wrap(index, source.track_get_interpolation_loop_wrap(track))
	if type == Animation.TYPE_VALUE:
		destination.value_track_set_update_mode(index, source.value_track_get_update_mode(track))
	return index


static func _copy_pose_key(source: Animation, track: int, key: int, destination: Animation,
		index: int, time: float) -> int:
	var value: Variant = source.track_get_key_value(track, key)
	if value is Array or value is Dictionary:
		value = value.duplicate(true)
	return destination.track_insert_key(index, time, value, source.track_get_key_transition(track, key))


static func _remove_key(clip: Animation, track: int, key: int) -> void:
	if clip.track_get_type(track) in POSE_TRACK_TYPES and clip.track_get_key_count(track) == 1:
		clip.remove_track(track)
	else:
		clip.track_remove_key(track, key)


static func _snap_pose_keys(clip: Animation) -> bool:
	for track in clip.get_track_count():
		if clip.track_get_type(track) not in POSE_TRACK_TYPES:
			continue
		var frame := -1
		var key_count := clip.track_get_key_count(track)
		for key in key_count:
			var time := clip.track_get_key_time(track, key)
			var snapped := Frames.snap_in_clip(time, clip.length)
			var next_frame := Frames.to_frame(snapped)
			if next_frame <= frame:
				return false
			frame = next_frame
			clip.track_set_key_time(track, key, snapped)
			if clip.track_get_key_count(track) != key_count:
				return false
	return true


static func _snap_timeline_tracks(tracks: ClipTracks, duration: float) -> bool:
	for marker in tracks.markers:
		marker.time = Frames.snap_in_clip(marker.time, duration)
	for lane in tracks.notify_tracks:
		for notify: Dictionary in lane.notifies:
			notify.time = Frames.snap_in_clip(notify.time, duration)
			if notify.end_time >= 0.0:
				notify.end_time = Frames.snap_in_clip(notify.end_time, duration)
	for lane in tracks.curve_tracks:
		var curve := lane.get("curve") as RichCurve
		if curve == null:
			return false
		for key in curve.keys:
			key.phase = Frames.snap_in_clip(key.phase * duration, duration) / duration
	return tracks.is_valid(duration)


static func _snap_track_edit(operation: StringName, args: Dictionary, duration: float) -> Dictionary:
	var edit := args.duplicate()
	if operation in [&"add_marker", &"set_marker", &"add_notify", &"set_notify"]:
		for field in ["time", "end_time"]:
			var time: Variant = edit.get(field)
			if (time is int or time is float) and time >= 0.0 and (time <= duration or is_equal_approx(time, duration)):
				edit[field] = Frames.snap_in_clip(float(time), duration)
	elif operation in [&"add_curve_key", &"set_curve_key"]:
		var phase: Variant = edit.get("phase")
		if (phase is int or phase is float) and is_finite(float(phase)) and phase >= 0.0 and phase <= 1.0:
			edit.phase = Frames.snap_in_clip(float(phase) * duration, duration) / duration
	return edit


func _insert_key(clip: Animation, path: NodePath, type: int, seconds: float, value: Variant) -> Error:
	if path.is_empty():
		return ERR_INVALID_PARAMETER
	match type:
		Animation.TYPE_POSITION_3D, Animation.TYPE_SCALE_3D:
			if value is not Vector3 or not value.is_finite():
				return ERR_INVALID_PARAMETER
		Animation.TYPE_ROTATION_3D:
			if value is not Quaternion or not value.is_finite() or not value.is_normalized():
				return ERR_INVALID_PARAMETER
		Animation.TYPE_VALUE:
			if path.get_subname_count() == 0 or value == null or (value is float and not is_finite(value)):
				return ERR_INVALID_PARAMETER
		_:
			return ERR_INVALID_PARAMETER
	var track := clip.find_track(path, type)
	if track >= 0 and (clip.track_is_compressed(track) or not clip.track_is_enabled(track)):
		return ERR_UNAVAILABLE
	if track == -1:
		track = clip.add_track(type)
		clip.track_set_path(track, path)
	if type == Animation.TYPE_VALUE and (value is int or value is bool):
		clip.value_track_set_update_mode(track, Animation.UPDATE_CONTINUOUS)
		clip.track_set_interpolation_type(track, Animation.INTERPOLATION_NEAREST)
	var existing := clip.track_find_key(track, seconds, Animation.FIND_MODE_APPROX)
	if existing >= 0:
		# Setting the value preserves the original time and easing transition.
		clip.track_set_key_value(track, existing, value)
	elif clip.track_insert_key(track, seconds, value) < 0:
		return ERR_CANT_CREATE
	return OK


func _replace(
	action: String, name: StringName, previous: Animation, draft: Animation, on_applied := Callable()
) -> void:
	_edit(action, _library.add_animation.bind(name, draft), _library.add_animation.bind(name, previous),
		true, UndoRedo.MERGE_DISABLE, on_applied)


func _edit(action: String, forward: Callable, backward: Callable, edits_library: bool = true,
		merge_mode: UndoRedo.MergeMode = UndoRedo.MERGE_DISABLE, on_applied := Callable()) -> void:
	# Reversing pose undo operations also keeps native merges isolated from library actions.
	_history.create_action(action, merge_mode, not edits_library)
	_history.add_do_method(forward)
	_history.add_undo_method(backward)
	if on_applied.is_valid():
		_history.add_do_method(on_applied.bind(true))
		_history.add_undo_method(on_applied.bind(false))
	if edits_library:
		_latest_revision += 1
		_history.add_do_property(_library_revision, &"value", _latest_revision)
		_history.add_undo_property(_library_revision, &"value", get_library_revision())
	_history.commit_action(edits_library)
	changed.emit()


# UndoRedo keeps RefCounted targets alive. A separate property target avoids retaining this helper.
class LibraryRevision extends RefCounted:
	var value: int
