extends "../bridge/region_preview.gd"

# Read-only streaming regression probe. Run in a private desktop against a
# fresh Kit session with preview_environment.json and the Passo Nord level.
# Use {"cell":{"cell_size":125,"world_x":63,"world_z":-63}} and run:
# --script res://CreationKit/tests/lod_preview_probe.gd -- <session> res://scenes/levels/passo_nord.tscn scene
# Headless checks mesh residency too. Only a rendering session writes screenshots.
var _failed := false
var _models: Dictionary[MeshInstance3D, Transform3D] = {}
var _detail_vertices := 0


func _run() -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty() or not FileAccess.file_exists(args[0].path_join("preview_environment.json")):
		printerr("Provide an isolated preview session and cell.")
		quit(2)
		return
	for entry in ["request.json", "ready.json", "landscape.json", "response.json"]:
		if FileAccess.file_exists(args[0].path_join(entry)):
			printerr("Preview session is already in use.")
			quit(2)
			return
	super()
	if not is_instance_valid(_cell_world) or _cell_world.get_world_size() != Vector2i(250, 250):
		quit(3)
		return
	_exercise.call_deferred()


func _state(name: String) -> void:
	var d := _cell_world.get_diagnostics()
	var state := {}
	for key in ["cell", "active_cells", "desired_cells", "loads", "unloads", "terrain_lod_cell_count",
			"terrain_lod_fractional", "terrain_lod_triangles", "terrain_lod_patches_by_level"]:
		state[key] = d.get(key)
	print(name, " eye ", _camera.global_position, " pivot ", _navigation.pivot(), " src ", _preview_sources[0].global_position, " ", state)
	for item in _cell_world.get_node("LiveCells").get_children():
		var tile := item.get_node_or_null("Terrain") as MeshInstance3D
		if tile and tile.mesh:
			print("  ", item.name, " ", tile.global_position, " ", tile.mesh.surface_get_array_len(0), " ", tile.get_aabb())


func _exercise() -> void:
	for i in 240:
		if _cell_world.get_diagnostics().active_cells >= 4:
			break
		await process_frame
	_state("open")
	var detail := _cell_world.get_node_or_null("LiveCells/Cell_1_1/Terrain") as MeshInstance3D
	if not detail or not detail.mesh:
		printerr("No detailed mesh at startup")
		quit(3)
		return
	_detail_vertices = detail.mesh.surface_get_array_len(0)
	for mesh: MeshInstance3D in root.find_children("Model", "MeshInstance3D", true, false):
		_models[mesh] = mesh.global_transform
		print("Prop ", mesh.get_parent().name, " ", mesh.global_transform * mesh.get_aabb())
	# Free-look retains the orbit distance even if its pivot crosses the
	# opposite side of the world. The eye stays in the same cell throughout.
	var forward := Vector3(0.24, -0.16, -1).normalized()
	var eye := Vector3(63, 3.85, 16)
	var distance := (126.3 + eye.z) / -forward.z
	_place_scene_camera(eye + forward * distance, distance, -forward)
	_navigation._rotate(Vector2(48, 0), true)
	await _capture("fly_turn")
	_navigation._rotate(Vector2(-48, 0), true)
	await _capture("fly_front")
	_navigation._translate(_camera.global_basis.z * 3.8)
	await _capture("fly_back")
	_navigation._translate(-_camera.global_basis.z * 3.8)
	await _capture("fly_return")
	print("LOD PREVIEW ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)


func _capture(label: String) -> void:
	_poll()
	for i in 90:
		await physics_frame
		var d := _cell_world.get_diagnostics()
		if i >= 8 and d.desired_cells == d.active_cells:
			break
	_state(label)
	var detail := _cell_world.get_node_or_null("LiveCells/Cell_1_1/Terrain") as MeshInstance3D
	for mesh in _models:
		if not mesh.is_visible_in_tree() or not mesh.global_transform.is_equal_approx(_models[mesh]):
			printerr("Prop changed during free look ", label)
			_failed = true
	if not detail or not detail.mesh or detail.mesh.surface_get_array_len(0) != _detail_vertices:
		printerr("LOST_DETAIL ", label)
		_failed = true
	if DisplayServer.get_name() != "headless":
		for i in 5:
			await RenderingServer.frame_post_draw
		var pic := root.get_texture().get_image()
		if pic.save_png(_directory.path_join(label + ".png")) != OK:
			printerr("Could not save frame ", label)
			_failed = true
