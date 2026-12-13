extends SceneTree

# Exercise a shared partition frame, then a legacy origin shift and ordinary play.
func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	for mode in ["partition", "decoration", "legacy", "ordinary"]:
		var scene := Node3D.new()
		scene.scene_file_path = "res://play_spawn_fixture.tscn"
		root.add_child(scene)
		current_scene = scene
		var player := CharacterBody3D.new()
		player.name = "Player"
		player.position = Vector3(3, 5, 2)
		scene.add_child(player)
		var world := StreamingWorld.new()
		world.name = "Partition"
		world.set_world_size(Vector2i(250, 250))
		world.set_streaming_source(NodePath("../Player"))
		world.position.x = 250
		if mode in ["partition", "decoration"]:
			world.set_meta("cell_offset", Vector2i(2, 0))
		var platform := StaticBody3D.new()
		platform.position = Vector3(156, 7.5, 48)
		var collision := CollisionShape3D.new()
		collision.shape = BoxShape3D.new()
		platform.add_child(collision)
		world.add_child(platform)
		if mode == "ordinary":
			OS.unset_environment("CRIMSON_PLAY_FROM_CELL")
		else:
			# Passo Nord: the rendered triangle was 0.998 m above the walkable floor.
			var picked_height := 8.998114 if mode == "decoration" else 8.0
			OS.set_environment("CRIMSON_PLAY_FROM_CELL", JSON.stringify({
				"scene": scene.scene_file_path, "world": "Partition", "kit": true,
				"x": 1, "z": 0, "position": [156, picked_height, 48], "surface": "mesh", "yaw": 1.25,
			}))
		scene.add_child(world)
		await physics_frame
		await physics_frame
		var expected := Vector3(406, 8.15, 48) if mode != "ordinary" else Vector3(3, 5, 2)
		var offset := world.get_origin_offset()
		if not (player.global_position + offset).is_equal_approx(expected) \
				or not is_equal_approx(player.rotation.y, 0.0 if mode == "ordinary" else 1.25) \
				or (mode == "legacy") != (offset.x == 125):
			printerr(mode, " unexpected pose ", player.global_transform, " offset ", offset)
			quit(1)
			return
		scene.free()
		await process_frame
	print("Mesh support, decorative mesh above floor, partition frame, shifted origin, yaw and ordinary spawn PASS")
	quit()
