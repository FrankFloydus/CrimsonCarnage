extends "res://CreationKit/tests/terrain_paint_blend_preview.gd"

# Run --headless --path DreadOrigin --script res://CreationKit/tests/terrain_paint_strength.gd
# -- res://scenes/levels/<world>.tscn. Reuse the unsaved four-cell fixture.


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if Engine.is_editor_hint() or DisplayServer.get_name() != "headless" or args.size() != 1 \
			or not args[0].begins_with("res://scenes/levels/") or not args[0].ends_with(".tscn"):
		quit(2)
		return
	var before := FileAccess.get_sha256(args[0])
	var ok := await _open(args[0], before)
	if ok:
		_terrain.paint_target_blend_modes = {A: 0}
		ok = _check_strength() and _check_shift_and_exclusive()
		_terrain.sculpt_command(&"discard")
		await _flush()
		ok = _terrain.sculpt_command(&"close").ok and ok
	ok = ok and before == FileAccess.get_sha256(args[0])
	print("Terrain paint strength ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _stroke(strength: float, expected: int, events: int, sweep := false,
		erase := false, opacity := 1.0, options := {}) -> bool:
	# Both paths start and end at the same grid points. Only motion density varies.
	var half_span := 16.0 * _world.cell_size / PITCH if sweep else 0.0
	for i in events:
		var offset := lerpf(-half_span, half_span, float(i) / maxi(1, events - 1))
		if not _terrain.paint_sample(_origin + Vector3.RIGHT * offset, Vector3.DOWN, RADIUS,
				strength, erase, 0.1 / events, i == 0, A, 0.5, opacity, &"paint", options):
			printerr("Rejected event ", i, " at strength ", strength)
			if i > 0:
				_terrain.sculpt_command(&"cancel")
			return false
	var state := _terrain.sculpt_command(&"end")
	var actual := _weight(A)
	print("Strength ", strength, " events ", events, " sweep ", sweep, " erase ", erase,
			" opacity ", opacity, " options ", options, " weight ", actual, " expected ", expected)
	return state.ok and state.dirty_cells == 4 and actual == expected


func _check_strength() -> bool:
	for strength: float in [0.1, 0.5, 1.0]:
		var expected := roundi(strength * 255)
		if not _stroke(strength, expected, 1) or not _terrain.sculpt_command(&"undo").ok:
			return false
		if not _stroke(strength, expected, 2, true):
			return false
		var sparse := _terrain.get_paint_weights()
		if not _terrain.sculpt_command(&"undo").ok or not _stroke(strength, expected, 33, true):
			return false
		if sparse != _terrain.get_paint_weights():
			printerr("Motion density changed the painted footprint at strength ", strength)
			return false
		if not _terrain.sculpt_command(&"discard").ok:
			return false

	# A fresh press builds on the previous stroke, even with no pointer displacement.
	if not _stroke(0.1, 26, 16) or not _stroke(0.1, 52, 16) or not _stroke(0.1, 26, 16, false, true):
		return false
	if not _terrain.sculpt_command(&"undo").ok or _weight(A) != 52:
		return false
	if not _terrain.sculpt_command(&"redo").ok or _weight(A) != 26:
		return false
	return _terrain.sculpt_command(&"discard").ok \
			and _stroke(0.5, 55, 16, false, false, 1.0, {"gamma": 2.2}) \
			and _terrain.sculpt_command(&"discard").ok \
			and _stroke(0.5, 102, 16, false, false, 0.4) \
			and _terrain.sculpt_command(&"discard").ok \
			and _stroke(0.5, 102, 16, false, false, 1.0, {"target_weight": 0.8})


func _check_shift_and_exclusive() -> bool:
	if not _terrain.sculpt_command(&"discard").ok:
		return false
	# Shift can change direction within one gesture. Keep one undo entry.
	var before := _terrain.get_paint_weights()
	for i in 12:
		if not _terrain.paint_sample(_origin, Vector3.DOWN, RADIUS, 0.5 if i < 4 else 0.1,
				i >= 4 and i < 8, 0.01, i == 0, A, 0.5, 1.0, &"paint"):
			return false
		if _weight(A) != (102 if i >= 4 and i < 8 else 128):
			printerr("Unexpected Shift weight ", i, " ", _weight(A))
			return false
	if not _terrain.sculpt_command(&"end").ok or not _terrain.sculpt_command(&"undo").ok or _terrain.get_paint_weights() != before:
		return false

	# A second material in the same group loses only what the first gains.
	_terrain.paint_target_blend_modes = {A: 2, B: 2}
	for key: StringName in [A, B]:
		_terrain.set_paint_target_blend_group(key, &"brush_test")
	if not _terrain.paint_sample(_origin, Vector3.DOWN, RADIUS, 1.0, false, 0.01, true, B) or not _terrain.sculpt_command(&"end").ok:
		return false
	if not _stroke(0.1, 26, 16, false, false, 1.0, {"exclusive_mode": 2}) or _weight(B) != 229:
		printerr("Unexpected exclusive peer weight ", _weight(B))
		return false
	if not _stroke(0.5, 51, 16, false, false, 0.2, {"exclusive_mode": 2}) or _weight(B) != 204:
		printerr("Unexpected capped peer weight ", _weight(B))
		return false
	print("Shift reversal, atomic undo and exclusive peers PASS")
	return true
