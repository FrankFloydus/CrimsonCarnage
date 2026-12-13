@tool
extends SceneTree

# Run in the game process immediately after terrain_round_trip.gd -- create.
# All edits are temporary. The following baseline run must still see flat tiles.
const Fixture := preload("terrain_round_trip.gd")
const LAYER := &"layer_1"
const STRIDE := Fixture.SEGMENTS * 2 + 1
const X := 64
const Z := 64
const CENTER := Z * STRIDE + X
const SEAM := Z * STRIDE + Fixture.SEGMENTS
const STEP := float(Fixture.SIZE) / Fixture.SEGMENTS
const RADIUS := 12.0 * STEP

var _terrain: Variant
var _center: Vector3
var _flat: PackedFloat32Array
var _weights: Dictionary


func _initialize() -> void:
	_run.call_deferred()


func _hashes() -> Dictionary:
	var hashes := {}
	for path in Fixture.LEVEL_FILES:
		hashes[path] = FileAccess.get_sha256(path)
	for file in Fixture.FILES:
		hashes[file] = FileAccess.get_sha256(Fixture.STORE.path_join(file))
	return hashes


func _run() -> void:
	var marker := FileAccess.open(Fixture.MARKER, FileAccess.READ)
	if Engine.is_editor_hint() or not marker or marker.get_line() != Fixture.SCENE:
		printerr("Run terrain_round_trip.gd create first, then run this test without --editor.")
		quit(1)
		return
	marker.close()
	var hashes := _hashes()
	if change_scene_to_file(Fixture.SCENE) != OK:
		quit(1)
		return
	await scene_changed
	for tick in 5:
		await physics_frame
	var world := current_scene.get_node("Terrain") as StreamingWorld
	_terrain = world.get_node("Terrain")
	_center = Fixture.OFFSET + Vector3(X * STEP, 40, Z * STEP) - world.get_origin_offset()
	var status: Dictionary = _terrain.open_sculpt_session(current_scene, hashes[Fixture.SCENE])
	if not status.ok or status.dirty or _terrain.storage_path != Fixture.STORE:
		printerr("Opening fixture failed ", status)
		quit(1)
		return
	_flat = _terrain.get_heights()
	_weights = _terrain.get_paint_weights()
	var ok := _flat.size() == STRIDE * Fixture.SIDE and is_zero_approx(_flat[CENTER])
	for test in [_profiles, _components, _flatten, _paint, _allow_list]:
		if not ok or not test.call():
			printerr("Failed ", test.get_method(), " ", _terrain.sculpt_command(&"status"))
			ok = false
			break
		print("Passed ", test.get_method())
	var cleared := _reset()
	var closed: Dictionary = _terrain.sculpt_command(&"close")
	ok = ok and cleared and closed.ok and hashes == _hashes()
	print("Terrain brush options ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _reset() -> bool:
	var status: Dictionary = _terrain.sculpt_command(&"discard")
	return status.ok and not status.active and not status.dirty and not status.can_undo \
			and _terrain.get_heights() == _flat and _terrain.get_paint_weights() == _weights


func _stamp(options: Dictionary, at: Vector3) -> PackedFloat32Array:
	if not _terrain.sculpt_sample(at, Vector3.DOWN, RADIUS, 1.0, false, 0.1, true, 1.0, &"raise", options):
		return PackedFloat32Array()
	var ended: Dictionary = _terrain.sculpt_command(&"end")
	var heights: PackedFloat32Array = _terrain.get_heights()
	if not ended.ok or not ended.can_undo or not _reset():
		printerr("No undoable stamp or discard mismatch ", options, " ", ended)
		return PackedFloat32Array()
	return heights


func _profiles() -> bool:
	var edge := PackedFloat32Array()
	for curve in 4:
		var result := _stamp({"falloff_curve": curve}, _center)
		if result.is_empty():
			return false
		edge.append(result[CENTER + 9])
	# At 75% radius, tip < smooth < linear < spherical.
	print("Falloff probes at 75% ", edge)
	if not (edge[3] < edge[0] and edge[0] < edge[1] and edge[1] < edge[2]):
		return false
	# Two complementary channels make a flipped or ignored mask observable.
	var image := Image.create_empty(32, 32, false, Image.FORMAT_RGBA8)
	image.fill(Color.RED)
	image.fill_rect(Rect2i(16, 0, 16, 32), Color.GREEN)
	var mask := ImageTexture.create_from_image(image)
	var options := {"shape": 1, "texture": mask, "texture_channel": 0, "auto_rotate": false}
	var red := _stamp(options, _center)
	options.texture_channel = 1
	var green := _stamp(options, _center)
	options.rotation_degrees = 180.0
	var rotated := _stamp(options, _center)
	if red.is_empty() or green.is_empty() or rotated.is_empty():
		return false
	if red[CENTER - 4] <= 0 or red[CENTER + 4] != 0 or green[CENTER + 4] <= 0 \
			or green[CENTER - 4] != 0 or rotated[CENTER - 4] <= 0 or rotated[CENTER + 4] != 0:
		return false
	var auto_stamp := _stamp({"shape": 1}, _center)
	if auto_stamp.is_empty() or auto_stamp[CENTER] <= 0:
		return false
	options = {"shape": 2, "texture": mask, "pattern_world_space": true,
			"origin_x": _center.x, "origin_z": _center.z, "pattern_world_repeat_m": 8.0 * STEP}
	var tiled := _stamp(options, _center)
	if tiled.is_empty() or tiled[CENTER + 2] <= 0 or tiled[CENTER + 6] != 0 or tiled[CENTER - 6] <= 0:
		return false
	return not _terrain.sculpt_sample(_center, Vector3.DOWN, RADIUS, 1.0, false, 0.1, true, 1.0,
			&"raise", {"shape": 1, "texture": "missing/invalid-brush.png"})


func _components() -> bool:
	var single := _stamp({"shape": 3, "component_size": 1, "component_include_border": false}, _center)
	var seam_ray := _center + Vector3.RIGHT * ((Fixture.SEGMENTS - X) * STEP)
	var pair := _stamp({"shape": 3, "component_size": 2}, seam_ray)
	if single.is_empty() or pair.is_empty():
		return false
	return single[SEAM - 1] > 0 and single[SEAM] == 0 and single[SEAM + 1] == 0 \
			and pair[CENTER] > 0 and pair[SEAM] > 0 and pair[SEAM + X] > 0


func _flatten() -> bool:
	var levels := PackedFloat32Array()
	for options in [
		{"direction": 4, "terrace_interval": 0.75, "target_height": 2.6},
		{"direction": 3, "terrace_interval": 2.0, "terrace_smoothness": 0.25},
	]:
		if not _terrain.sculpt_sample(_center, Vector3.DOWN, RADIUS, 1.0, false, 0.1, true, 0.5, &"flatten", options):
			return false
		if not _terrain.sculpt_command(&"end").ok:
			return false
		levels.append(_terrain.get_heights()[CENTER])
	print("Interval and terrace heights (m) ", levels)
	if absf(levels[0] - 2.25) > 0.02 or absf(levels[1] - 2.0) > 0.02:
		return false
	var before: PackedFloat32Array = _terrain.get_heights()
	for offset: int in [7, 11]:
		var ray := _center + Vector3.RIGHT * (offset * STEP)
		if not _terrain.sculpt_sample(ray, Vector3.DOWN, RADIUS, 0.7, false, 0.1, offset == 7, 0.5,
				&"flatten", {"match_slope": true, "pick_each_apply": true}):
			return false
	return _terrain.get_heights() != before and _terrain.sculpt_command(&"cancel").ok \
			and _terrain.get_heights() == before and _reset()


func _paint_dab(options: Dictionary) -> bool:
	return _terrain.paint_sample(_center, Vector3.DOWN, RADIUS, 0.5, false, 0.1, true, LAYER, 0.5, 1.0, &"paint", options)


func _paint() -> bool:
	var weights := PackedInt32Array()
	for gamma in [1.0, 2.0]:
		if not _paint_dab({"gamma": gamma, "exclusive_mode": 3}):
			return false
		var ended: Dictionary = _terrain.sculpt_command(&"end")
		var image: Image = _terrain.get_paint_target_image(LAYER)
		weights.append(image.get_pixel(X, Z).r8)
		if not ended.ok or not ended.can_undo or not _reset():
			return false
	print("Paint at half strength with gamma 1 and 2 ", weights)
	return absi(weights[0] - 128) <= 1 and absi(weights[1] - 64) <= 1


func _allow_list() -> bool:
	# A permission change writes metadata alone and must survive Undo and Redo.
	var restricted := {"restriction": 3}
	if _paint_dab(restricted) or not _paint_dab({"restriction": 3, "allow_list_action": 1}):
		return false
	var added: Dictionary = _terrain.sculpt_command(&"end")
	if not added.ok or not added.dirty or not _terrain.is_paint_component_allowed(LAYER, Vector2i.ZERO) \
			or _terrain.is_paint_component_allowed(LAYER, Vector2i.RIGHT):
		return false
	if not _terrain.sculpt_command(&"undo").ok or _terrain.get_paint_weights() != _weights:
		return false
	if not _terrain.sculpt_command(&"redo").ok or not _paint_dab(restricted):
		return false
	if not _terrain.sculpt_command(&"end").ok or _terrain.get_paint_target_image(LAYER).get_pixel(X, Z).r8 == 0:
		return false
	if not _paint_dab({"restriction": 3, "allow_list_action": -1}):
		return false
	return _terrain.sculpt_command(&"end").ok and not _terrain.is_paint_component_allowed(LAYER, Vector2i.ZERO) \
			and _terrain.get_paint_target_image(LAYER).get_pixel(X, Z).r8 == 0 and _reset()
