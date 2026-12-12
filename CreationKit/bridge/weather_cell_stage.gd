extends RefCounted

const CELL_SCENE_ROOT := "res://scenes/levels/"


static func create(level_path: String, cell: Vector2i) -> Dictionary:
	if not _is_scene_path(level_path):
		return {"error": "Choose an authored cell from the project."}
	var packed := ResourceLoader.load(level_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var instance := packed.instantiate() if packed != null else null
	if not instance is Node3D:
		if instance != null:
			instance.free()
		return {"error": "The selected level could not be opened."}
	var level := instance as Node3D
	var world := level as StreamingWorld
	if world == null:
		var worlds := level.find_children("*", "StreamingWorld", true, false)
		world = worlds[0] as StreamingWorld if worlds.size() == 1 else null
	var sky := level as DynamicSky
	if sky == null:
		var skies := level.find_children("*", "DynamicSky", true, false)
		sky = skies[0] as DynamicSky if skies.size() == 1 else null
	if world == null or sky == null:
		level.free()
		return {"error": "This level requires one streaming world and a Dynamic Sky rig."}
	var terrain: Terrain
	for child: Node in world.get_children():
		if child is Terrain and child.get_cell_size() == world.cell_size:
			terrain = child
			break
	var count := world.get_cell_count()
	if terrain == null or not Rect2i(Vector2i.ZERO, count).has_point(cell) or not terrain.has_terrain_component(cell) \
			or not FileAccess.file_exists(terrain.get_cell_scene_path(cell)):
		level.free()
		return {"error": "The selected cell has no baked terrain to preview."}
	var world_pose := _authored_pose(world)
	var terrain_pose := _authored_pose(terrain)
	var source := world.get_node_or_null(world.streaming_source) as Node3D
	var authored_camera := _find_camera(source if source != null else level)
	var camera := Camera3D.new()
	var player_pose := Transform3D.IDENTITY
	if authored_camera != null:
		camera.attributes = authored_camera.attributes
		camera.environment = authored_camera.environment
		camera.compositor = authored_camera.compositor
		camera.fov = authored_camera.fov
		camera.near = authored_camera.near
		camera.far = authored_camera.far
		camera.keep_aspect = authored_camera.keep_aspect
		camera.cull_mask = authored_camera.cull_mask
		player_pose = _authored_pose(authored_camera)
	var local_point := (Vector2(cell) + Vector2(0.5, 0.63)) * world.cell_size
	var player_local := world_pose.affine_inverse() * player_pose.origin
	var player_cell := Vector2i((Vector2(player_local.x, player_local.z) / world.cell_size).floor())
	if authored_camera != null and player_cell == cell:
		local_point = Vector2(player_local.x, player_local.z)
	var point := world_pose * Vector3(local_point.x, 0.0, local_point.y)
	var terrain_local := terrain_pose.affine_inverse() * point
	var height := _baked_height(terrain, Vector2(terrain_local.x, terrain_local.z))
	point = terrain_pose * Vector3(terrain_local.x, height, terrain_local.z)
	_remove_gameplay(level, sky)
	var marker := Marker3D.new()
	marker.name = "WeatherPreviewStreamingSource"
	marker.position = world_pose.affine_inverse() * point
	world.add_child(marker)
	world.streaming_source = NodePath(marker.name)
	world.show_cell_grid = false
	world.show_cell_coordinates = false
	world.show_runtime_debug = false
	# Keep the game camera's projection and exposure. Use a fixed observer for preview input.
	var view := Transform3D(player_pose.basis.orthonormalized(), point + Vector3.UP * 1.62)
	camera.transform = _authored_pose(level).affine_inverse() * view
	level.add_child(camera)
	return {"stage": level, "sky": sky, "camera": camera, "view": camera.transform}


static func _is_scene_path(path: String) -> bool:
	if not path.begins_with(CELL_SCENE_ROOT) or path.simplify_path() != path or path.get_extension() != "tscn":
		return false
	var directory := DirAccess.open("res://")
	if directory == null:
		return false
	var child_path := ""
	for part in path.trim_prefix("res://").split("/"):
		if part.is_empty() or part.begins_with(".") or part.ends_with(".") or part.ends_with(" ") or part != part.validate_filename():
			return false
		child_path = child_path.path_join(part)
		if directory.is_link(child_path):
			return false
	return FileAccess.file_exists(path)


static func _authored_pose(node: Node3D) -> Transform3D:
	var result := Transform3D.IDENTITY
	while node != null:
		result = node.transform * result
		if node.is_set_as_top_level():
			break
		node = node.get_parent() as Node3D
	return result


static func _find_camera(source: Node) -> Camera3D:
	if source is Camera3D:
		return source
	var first: Camera3D
	for node: Camera3D in source.find_children("*", "Camera3D", true, false):
		if node.current:
			return node
		if first == null:
			first = node
	return first


static func _baked_height(terrain: Terrain, local: Vector2) -> float:
	var path := terrain.storage_path.path_join("heightfield.res")
	var field := load(path) as Image if ResourceLoader.exists(path, "Image") else null
	if field == null or field.is_empty():
		return 0.0
	var end := Vector2(field.get_width() - 1, field.get_height() - 1)
	var terrain_size := Vector2(terrain.get_cell_count()) * terrain.cell_size
	var texel := (local / terrain_size * end).clamp(Vector2.ZERO, end)
	var lower := Vector2i(texel.floor())
	var upper := Vector2i(texel.ceil())
	var across := lerpf(field.get_pixel(lower.x, lower.y).r, field.get_pixel(upper.x, lower.y).r, texel.x - lower.x)
	var below := lerpf(field.get_pixel(lower.x, upper.y).r, field.get_pixel(upper.x, upper.y).r, texel.x - lower.x)
	return lerpf(across, below, texel.y - lower.y)


static func _remove_gameplay(node: Node, sky: DynamicSky) -> void:
	for child: Node in node.get_children():
		if child == sky:
			continue
		if child is CharacterBody3D or child is Camera3D or (child is CanvasLayer and child.name != &"ScreenEffects"):
			child.free()
		elif child is DynamicSkyWeatherZone:
			child.enabled = false
		else:
			_remove_gameplay(child, sky)
