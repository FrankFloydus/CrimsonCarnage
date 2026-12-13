extends RefCounted

# The native Terrain keeps the stroke data and the published revision.
# This list only orders those strokes alongside placements and preview-only prop changes.
var _authoring: RefCounted
var _props: RefCounted
var _entries: Array[Dictionary] = []
var _cursor := 0
var _pending_cursor := -1
var _state := {"dirty": false, "active": false, "enabled": false}


func _init(authoring: RefCounted, props: RefCounted) -> void:
	_authoring = authoring
	_props = props


func record_stroke() -> void:
	if not is_applying():
		_record({"stroke": true})


func record_transform(id: String, before: Transform3D, after: Transform3D) -> void:
	if not is_applying() and before != after:
		_record({"placement": id, "before": before, "after": after})


func record_group(before: Dictionary, after: Dictionary) -> void:
	if not is_applying() and before != after:
		_record({"group": true, "before": before, "after": after})


func record_props(before_snapshot: Dictionary) -> bool:
	if is_applying():
		return false
	var after: Dictionary = _props.call("snapshot")
	if before_snapshot == after:
		return false
	_record({"before": before_snapshot.duplicate(true), "after": after.duplicate(true)})
	return true


func _record(entry: Dictionary) -> void:
	_entries.resize(_cursor)
	_entries.append(entry)
	_cursor += 1


func clear() -> void:
	# Discarding terrain leaves the visibility and lock settings in effect.
	var kept: Array[Dictionary] = []
	var applied := 0
	for index in _entries.size():
		if _entries[index].has("stroke"):
			continue
		kept.append(_entries[index])
		if index < _cursor:
			applied += 1
	_entries = kept
	_cursor = applied


func is_applying() -> bool:
	return _pending_cursor >= 0


func apply(command: String) -> Dictionary:
	if is_applying() or _state.get("active", false):
		return _status_error("Finish the current edit before changing history.")
	if command not in ["undo", "redo"]:
		return _status_error("Unknown history command.")
	var undo := command == "undo"
	var index := _cursor - 1 if undo else _cursor
	if index < 0 or index >= _entries.size():
		return _status_error("Nothing to undo." if undo else "Nothing to redo.")
	var entry := _entries[index]
	_pending_cursor = _cursor + (-1 if undo else 1)
	if entry.has("stroke"):
		var result: Dictionary = _authoring.call("sculpt", {"command": command})
		if result.get("ok", false):
			_cursor = _pending_cursor
		_pending_cursor = -1
		return decorate(result)
	var snapshot: Variant = entry.before if undo else entry.after
	var reason: Variant
	if entry.has("group"):
		reason = _props.call("restore_group", snapshot)
	elif entry.has("placement"):
		reason = _props.call("restore_transform", entry.placement, snapshot)
	else:
		reason = _props.call("restore", snapshot.duplicate(true))
	if reason is String and not reason.is_empty():
		_pending_cursor = -1
		return _status_error(reason)
	_cursor = _pending_cursor
	_pending_cursor = -1
	return status()


func status() -> Dictionary:
	return _status_error("")


func _status_error(message: String) -> Dictionary:
	var result := _state.duplicate()
	result["ok"] = message.is_empty()
	result["error"] = message
	return _with_buttons(result, _cursor)


func decorate(state: Dictionary) -> Dictionary:
	if not state.has("dirty"):
		return state
	_state = state.duplicate()
	# The native command emits status synchronously, before apply() returns.
	var accepted: bool = is_applying() and state.get("ok", false)
	return _with_buttons(state.duplicate(), _pending_cursor if accepted else _cursor)


func _with_buttons(result: Dictionary, position: int) -> Dictionary:
	var idle: bool = not result.get("active", false)
	result["can_undo"] = idle and position > 0
	result["can_redo"] = idle and position < _entries.size()
	return result
