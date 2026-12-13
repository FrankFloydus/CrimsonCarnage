extends SceneTree

# Use the project main scene and the same dependency loading policy as main.cpp.
# No edits, saves or changes to the player's spawn point.
func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	var path: String = ProjectSettings.get_setting("application/run/main_scene")
	print("STARTUP init ", Time.get_ticks_msec())
	var scene: PackedScene
	if RenderingServer.get_rendering_device() and ResourceLoader.load_threaded_request(path, "PackedScene", true) == OK:
		scene = ResourceLoader.load_threaded_get(path) as PackedScene
	if not scene:
		scene = load(path) as PackedScene
	print("STARTUP loaded ", Time.get_ticks_msec())
	var level := scene.instantiate() as Node3D
	root.add_child(level)
	current_scene = level
	print("STARTUP tree ", Time.get_ticks_msec())
	await RenderingServer.frame_post_draw
	print("STARTUP first frame ", Time.get_ticks_msec())
	await physics_frame
	await physics_frame
	var checked := 0
	var total := 0
	for world: StreamingWorld in level.find_children("*", "StreamingWorld", true, false):
		var stats := world.get_diagnostics()
		print("STARTUP cached collisions ", stats.get("startup_collision_prebuilds", 0))
		var cells := world.get_node_or_null("LiveCells")
		if not cells:
			continue
		for tile in cells.get_children(true):
			var body := tile.get_node_or_null("TerrainBody") as StaticBody3D
			if not body:
				continue
			total += 1
			var center: Vector3 = tile.to_global(Vector3(0.5, 0, 0.5) * world.get_cell_size())
			var ray := PhysicsRayQueryParameters3D.create(center + Vector3.UP * 1000, center - Vector3.UP * 1000)
			# Walk past props over the cell center without changing their collision layers.
			var ignored: Array[RID] = []
			for attempt in 16:
				ray.exclude = ignored
				var hit := level.get_world_3d().direct_space_state.intersect_ray(ray)
				if hit.is_empty():
					break
				if hit.collider == body:
					checked += 1
					break
				ignored.append(hit.rid)
	print("STARTUP terrain hits ", checked, "/", total)
	if checked == 0:
		push_error("No loaded terrain collider was hit")
	quit(1 if checked == 0 else 0)
