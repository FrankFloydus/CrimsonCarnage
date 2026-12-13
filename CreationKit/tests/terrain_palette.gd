extends SceneTree

# Use terrain_round_trip.gd -- create under --editor, then this script with
# -- edit, -- verify, -- named and -- verify_named in separate game processes.
# End with the fixture's cleanup.
const Fixture := preload("terrain_round_trip.gd")
const Preview := preload("../bridge/terrain_preview.gd")
const SAND := Fixture.SAND
const METAL := "res://materials/prototype/playground_weather_metal.tres"
const OLD := &"layer_1"
const NEW := &"layer_2"

var _terrain: Terrain
var _world: StreamingWorld
var _preview: Preview
var _camera: Camera3D


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	var mode := args[0] if args.size() == 1 else ""
	var ok := false
	var marker := FileAccess.open(Fixture.MARKER, FileAccess.READ)
	if not Engine.is_editor_hint() and marker and marker.get_line() == Fixture.SCENE:
		var expected := {}
		if mode in ["verify", "named", "verify_named"] and marker.get_position() < marker.get_length():
			expected = marker.get_var()
		var fresh := marker.get_position() == marker.get_length() and expected.is_empty()
		marker.close()
		if (mode == "edit" and fresh) or expected.has("mask"):
			if await _open():
				match mode:
					"edit":
						ok = _edit()
					"verify":
						ok = _verify(expected)
					"named":
						ok = _named()
					"verify_named":
						ok = _verify_named()
	print("Terrain palette %s %s" % [mode, "PASS" if ok else "FAIL"])
	quit(0 if ok else 1)


func _open() -> bool:
	if change_scene_to_file(Fixture.SCENE) != OK:
		return false
	await scene_changed
	for tick in 5:
		await physics_frame
	_world = current_scene.get_node("Terrain") as StreamingWorld
	_terrain = _world.get_node("Terrain") as Terrain
	if _terrain.storage_path != Fixture.STORE or _terrain.owner != current_scene or _world.get_diagnostics().active_cells != 2:
		return false
	current_scene.get_node("Player").set_physics_process(false)
	_camera = Camera3D.new()
	_camera.physics_interpolation_mode = Node.PHYSICS_INTERPOLATION_MODE_OFF
	root.add_child(_camera)
	_camera.look_at_from_position(Vector3(0, 40, 0), Vector3.ZERO, Vector3.FORWARD)
	_camera.make_current()
	await process_frame
	_preview = Preview.new(current_scene, FileAccess.get_sha256(Fixture.SCENE), _camera)
	return _preview.select(_world, Vector2i.ZERO).ok and _command("brush")


func _command(command: String, fields := {}, accepted := true) -> bool:
	var request := fields.duplicate()
	request["command"] = command
	var result := _preview.sculpt(request)
	if result.ok != accepted:
		printerr("Unexpected command result ", request, " ", result)
		return false
	return true


func _palette() -> Dictionary:
	return _preview.landscape_state().palette


func _mask(key: StringName) -> PackedByteArray:
	return _terrain.get_paint_target_image(key).get_data()


func _paint(key: StringName) -> bool:
	if not _command("brush", {"target": str(key), "paint_latched": true, "radius": 6.0, "strength": 1.0}):
		return false
	var before := _mask(key)
	var mouse := InputEventMouseButton.new()
	mouse.button_index = MOUSE_BUTTON_LEFT
	mouse.position = _camera.unproject_position(Vector3.ZERO)
	mouse.pressed = true
	if not _preview.handle_input(mouse):
		return false
	mouse.pressed = false
	return _preview.handle_input(mouse) and _mask(key) != before


func _identities() -> Dictionary:
	var file := FileAccess.open(Fixture.SCENE, FileAccess.READ)
	var ids := {"scene_uid": file.get_line().get_slice('uid="', 1).get_slice('"', 0)}
	for path in [SAND, METAL, Fixture.MATERIAL, Fixture.METAL, Fixture.STORE + "/foliage.res"]:
		ids[path] = FileAccess.get_sha256(path)
	for name in Fixture.FILES:
		ids[name] = Fixture.BINARY_HEADER.uid(Fixture.STORE.path_join(name))
	return ids


func _published() -> Dictionary:
	var hashes := {Fixture.SCENE: FileAccess.get_sha256(Fixture.SCENE)}
	for name in Fixture.FILES:
		hashes[name] = FileAccess.get_sha256(Fixture.STORE.path_join(name))
	return hashes


func _history() -> bool:
	var before := _terrain.get_paint_weights()
	var start := _palette()
	var original := _mask(OLD)
	if not original.has(255) or not _command("palette", {"op": "remove", "key": "base"}, false):
		return false
	if not _command("palette", {"op": "add", "material": Fixture.METAL}, false) \
			or not _command("palette", {"op": "move", "key": str(OLD), "index": 0.5}, false) \
			or not _command("palette", {"op": "auto", "mud": METAL, "slope_start": 75, "slope_end": 10}, false):
		return false
	if _palette() != start or _preview.sculpt({"command": "status"}).dirty:
		return false
	if not _command("palette", {"op": "replace", "key": str(OLD), "material": SAND}) or _mask(OLD) != original:
		return false
	if not _command("layers", {"op": "create", "name": "Palette test"}) or not _paint(OLD):
		return false
	var layered := _terrain.get_paint_weights()
	if not _command("palette", {"op": "remove", "key": str(OLD)}) or _mask(OLD).count(0) != original.size():
		printerr("Removing a target left coverage in the layer stack.")
		return false
	if not _command("undo") or _terrain.get_paint_weights() != layered \
			or _terrain.get_paint_target_material(OLD).resource_path != SAND:
		return false
	if not _command("redo") or _mask(OLD).count(0) != original.size() or not _command("undo"):
		return false
	if not _command("palette", {"op": "settings", "key": str(OLD), "hardness": 0.6}) \
			or _preview.sculpt({"command": "status"}).can_redo or not _command("discard"):
		return false
	var clean := _preview.sculpt({"command": "status"})
	print("Palette replacement, layered deletion, undo, redo and branched discard ", clean)
	return not clean.dirty and not clean.can_undo and not clean.can_redo \
			and _terrain.get_paint_weights() == before and _palette() == start


func _conflict(hashes: Dictionary) -> bool:
	# The ownership marker and the loaded revision identify this disposable file.
	if FileAccess.get_sha256(Fixture.SCENE) != hashes[Fixture.SCENE]:
		return false
	var scene := FileAccess.open(Fixture.SCENE, FileAccess.READ_WRITE)
	var size := scene.get_length()
	scene.seek_end()
	scene.store_line("\n; Simulated external scene edit")
	scene.close()
	var altered := FileAccess.get_sha256(Fixture.SCENE)
	var rejected := _preview.sculpt({"command": "save"})
	if altered == hashes[Fixture.SCENE] or altered != FileAccess.get_sha256(Fixture.SCENE):
		return false
	scene = FileAccess.open(Fixture.SCENE, FileAccess.READ_WRITE)
	var restored := scene.resize(size) == OK
	scene.close()
	print("Scene revision conflict ", rejected.error)
	return restored and not rejected.ok and rejected.dirty and rejected.can_undo and _published() == hashes


func _edit() -> bool:
	var hashes := _published()
	var ids := _identities()
	var heights := _terrain.get_heights()
	if not _history() or _published() != hashes:
		return false
	if not _command("palette", {"op": "add", "material": SAND}) or not _paint(NEW):
		return false
	var expected := _mask(NEW)
	if not _command("palette", {"op": "replace", "key": str(NEW), "material": METAL}) or _mask(NEW) != expected:
		return false
	if not _command("palette", {"op": "remove", "key": str(OLD)}) or _mask(NEW) != expected:
		return false
	if not _command("palette", {"op": "move", "key": str(NEW), "index": 0}) \
			or not _command("palette", {"op": "settings", "key": str(NEW), "blend_mode": 2, "group": "Stone", "hardness": 0.625}):
		return false
	if not _command("palette", {"op": "auto", "enabled": true, "rock": SAND, "mud": Fixture.METAL,
			"slope_start": 19.5, "slope_end": 61.0, "pattern_scale": 73.5, "ground_cover_amount": 0.25}):
		return false
	if not _conflict(hashes) or _mask(NEW) != expected or _terrain.get_heights() != heights:
		return false
	var saved := _preview.sculpt({"command": "save"})
	print("Saved palette ", saved)
	if not saved.ok or saved.dirty or saved.baked_cells != 2 or _terrain.has_unsaved_changes() \
			or FileAccess.get_sha256(Fixture.SCENE) == hashes[Fixture.SCENE] or _identities() != ids:
		return false
	# After publishing, undo/redo must reference the new revision. Publish
	# a palette-only change twice and check no mesh or mask was rebaked.
	var published := _palette()
	var tile_digests := _published()
	if not _command("undo") or _palette().auto.enabled or not _command("redo") or _palette() != published:
		return false
	if _preview.sculpt({"command": "status"}).dirty:
		return false
	for hardness in [0.5, 0.625]:
		if not _command("palette", {"op": "settings", "key": str(NEW), "hardness": hardness}):
			return false
		var metadata := _preview.sculpt({"command": "save"})
		if not metadata.ok or metadata.dirty or metadata.baked_cells != 0 or _mask(NEW) != expected:
			printerr("Palette-only save failed ", metadata)
			return false
		for name in Fixture.FILES:
			if name.ends_with(".scn") and FileAccess.get_sha256(Fixture.STORE.path_join(name)) != tile_digests[name]:
				return false
	var marker := FileAccess.open(Fixture.MARKER, FileAccess.READ_WRITE)
	marker.seek_end()
	marker.store_var({"mask": expected, "ids": ids, "palette": _palette(), "heights": heights})
	marker.close()
	return true


func _verify(expected: Dictionary) -> bool:
	var palette := _palette()
	if _identities() != expected.ids or _terrain.get_heights() != expected.heights or palette != expected.palette:
		printerr("Palette, resource identity or height changed during publication ", palette)
		return false
	if palette.targets.size() != 2 or palette.targets[0].key != NEW or palette.targets[1].key != "base" \
			or palette.targets[0].material != METAL or palette.targets[0].group != "Stone" \
			or palette.targets[0].blend_mode != 2 or palette.targets[0].hardness != 0.625:
		return false
	if not palette.auto.enabled or palette.auto.rock != SAND or palette.auto.mud != Fixture.METAL \
			or palette.auto.slope_start != 19.5 or palette.auto.slope_end != 61.0 or palette.auto.pattern_scale != 73.5:
		return false
	if _mask(OLD).count(0) != expected.mask.size() or _mask(NEW) != expected.mask \
			or _terrain.get_foliage_instance_count(0) != 1 or _terrain.get_paint_target_material(OLD) != null:
		return false
	var material := load(METAL) as BaseMaterial3D
	for tile: Node3D in _world.get_node("LiveCells").get_children():
		var surface := tile.get_node("Terrain") as MeshInstance3D
		var shader := surface.get_active_material(0) as ShaderMaterial
		if not shader or not shader.get_shader_parameter("fine_paint_enabled") \
				or not shader.get_shader_parameter("terrain_auto_enabled") or not shader.get_shader_parameter("auto_rock_enabled"):
			return false
		var pbr: Vector4 = shader.get_shader_parameter("paint_layer_2_pbr")
		if not is_equal_approx(pbr.x, material.roughness) or not is_equal_approx(pbr.y, material.metallic):
			return false
		var mask := surface.mesh.get_meta("terrain_fine_paint_mask") as Image
		var offset := 0 if tile.global_position.x + _world.get_origin_offset().x < 0 else Fixture.SEGMENTS
		for z in Fixture.SIDE:
			for x in Fixture.SIDE:
				var pixel := mask.get_pixel(x + 1, z + 1)
				if pixel.r8 != 0 or pixel.g8 != expected.mask[z * (Fixture.SEGMENTS * 2 + 1) + offset + x]:
					printerr("Baked palette mask mismatch ", tile.name, " ", Vector2i(x, z), " ", pixel)
					return false
	print("Reopened palette with two live cells, matching masks, shaders, automatic rules and unchanged identities.")
	return true


# Adding targets after a deletion must not reuse the deleted slot. Exercise
# the first named material beyond the legacy three RGB channels.
func _named() -> bool:
	if not _command("palette", {"op": "add", "material": SAND}) \
			or not _command("palette", {"op": "add", "material": "res://world/materials/forest_leaves.tres"}) \
			or not _command("palette", {"op": "move", "key": "layer_4", "index": 0}):
		return false
	if _preview.landscape_state().targets[0].key != "layer_4" or not _paint(&"layer_4"):
		return false
	var painted := _mask(&"layer_4")
	if not _command("undo") or painted == _mask(&"layer_4") or not _command("redo") or painted != _mask(&"layer_4"):
		return false
	return _command("save") and _verify_named()


func _verify_named() -> bool:
	var material := _terrain.get_paint_target_material(&"layer_4")
	var data := _mask(&"layer_4")
	return material != null and material.resource_path == "res://world/materials/forest_leaves.tres" \
			and _preview.landscape_state().targets[0].key == "layer_4" and data.count(0) < data.size() \
			and _terrain.get_paint_target_material(OLD) == null
