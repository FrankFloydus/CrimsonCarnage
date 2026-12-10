@tool
extends RefCounted
## Computes Blend Neighbor on the selected diamonds of a 30 FPS pose timeline.

const POSE_TRACK_TYPES: Array[Animation.TrackType] = [
	Animation.TYPE_POSITION_3D,
	Animation.TYPE_ROTATION_3D,
	Animation.TYPE_SCALE_3D,
	Animation.TYPE_VALUE,
]


## True when at least one signed blend direction can alter a selected key value.
static func can_blend(clip: Animation, times: PackedFloat64Array) -> bool:
	return not _find_changes(clip, times, -1.0, true).is_empty() \
			or not _find_changes(clip, times, 1.0, true).is_empty()


## Return an independent draft with blended values, or null when there is no change.
static func build(clip: Animation, times: PackedFloat64Array, amount: float) -> Animation:
	var changes := _find_changes(clip, times, amount, false)
	if changes.is_empty():
		return null
	var draft := _copy_at_original_times(clip)
	if draft == null:
		return null
	for key in changes:
		draft.track_set_key_value(key.x, key.y, changes[key])
	return draft


static func _copy_at_original_times(clip: Animation) -> Animation:
	var draft := clip.duplicate(true) as Animation
	# Godot duplicates Animation tracks through their Float32 storage properties.
	# A value-only edit preserves the original in-memory key timestamps.
	for track in clip.get_track_count():
		if clip.track_is_compressed(track):
			continue
		var count := clip.track_get_key_count(track)
		if draft.track_get_key_count(track) != count:
			return null
		for key in count:
			var original := clip.track_get_key_time(track, key)
			if draft.track_get_key_time(track, key) == original:
				continue
			draft.track_set_key_time(track, key, original)
			if draft.track_get_key_count(track) != count or draft.track_get_key_time(track, key) != original:
				return null
	return draft


static func _find_changes(clip: Animation, times: PackedFloat64Array, amount: float,
		first_only: bool) -> Dictionary[Vector2i, Variant]:
	var changes: Dictionary[Vector2i, Variant] = {}
	if clip == null or times.is_empty() or not is_finite(amount) or amount == 0.0 or absf(amount) > 1.0:
		return changes
	var sorted := times.duplicate()
	sorted.sort()
	var direction := -1 if amount < 0.0 else 1
	var strength := absf(amount)
	for track in clip.get_track_count():
		var type := clip.track_get_type(track)
		if type not in POSE_TRACK_TYPES or clip.track_is_compressed(track) or not clip.track_is_enabled(track):
			continue
		if type == Animation.TYPE_VALUE and clip.value_track_get_update_mode(track) == Animation.UPDATE_DISCRETE:
			continue
		var indexes := _selected_indexes(clip, track, sorted)
		if direction > 0:
			indexes.reverse()
		var count := clip.track_get_key_count(track)
		var previous_index := -2
		var neighbor: Variant = null
		var integer_blend := clip.track_get_interpolation_type(track) != Animation.INTERPOLATION_NEAREST
		for index in indexes:
			if index + direction != previous_index:
				# Each contiguous run shares one neighbor in this direction.
				# At a channel boundary, Unreal uses the selected edge value.
				neighbor = clip.track_get_key_value(track, clampi(index + direction, 0, count - 1))
			previous_index = index
			var original: Variant = clip.track_get_key_value(track, index)
			var value: Variant = _blend_value(original, neighbor, strength, integer_blend)
			if value != null and value != original:
				changes[Vector2i(track, index)] = value
				if first_only:
					return changes
	return changes


static func _selected_indexes(clip: Animation, track: int, sorted: PackedFloat64Array) -> PackedInt32Array:
	var indexes := PackedInt32Array()
	for key in clip.track_get_key_count(track):
		var time := clip.track_get_key_time(track, key)
		var at := sorted.bsearch(time)
		if (at < sorted.size() and is_equal_approx(sorted[at], time)) \
				or (at > 0 and is_equal_approx(sorted[at - 1], time)):
			indexes.append(key)
	return indexes


static func _blend_value(original: Variant, neighbor: Variant, strength: float, integer_blend: bool) -> Variant:
	if original == neighbor:
		return null
	if original is float and neighbor is float:
		if strength == 1.0:
			return neighbor if is_finite(neighbor) else null
		var value := lerpf(original, neighbor, strength)
		return value if is_finite(value) else null
	if integer_blend and original is int and neighbor is int:
		return neighbor if strength == 1.0 else roundi(lerpf(original, neighbor, strength))
	if original is Vector3 and neighbor is Vector3:
		if strength == 1.0:
			return neighbor if neighbor.is_finite() else null
		var value := (original as Vector3).lerp(neighbor, strength)
		return value if value.is_finite() else null
	if original is Quaternion and neighbor is Quaternion and original.is_normalized() and neighbor.is_normalized():
		var value := (original as Quaternion).slerp(neighbor, strength)
		return value if value.is_finite() else null
	return null
