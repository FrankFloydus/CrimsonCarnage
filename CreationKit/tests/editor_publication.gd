@tool
extends Node

# Opt-in from region_objects_round_trip.gd. Only the parent owns the fixture.
const Publication := preload("res://addons/creation_kit_sync/publication.gd")
const WORKER := "res://CreationKit/tests/region_objects_round_trip.gd"


func _ready() -> void:
	if scene_file_path.is_empty() or not Engine.is_editor_hint() or DisplayServer.get_name() != "headless":
		return
	var args := OS.get_cmdline_user_args()
	if OS.get_environment("DREAD_TEST_EDITOR_PUBLICATION") != "1" or args.size() != 1 \
			or not RegEx.create_from_string("^region_gen_[a-f0-9]{24}$").search(args[0]):
		return
	# Keep the test alive across editor tab switches, outside any edited scene.
	var runner := get_script().new() as Node
	get_tree().root.add_child.call_deferred(runner)
	runner.run_test.call_deferred(args[0])


func run_test(key: String) -> void:
	var level := "res://scenes/levels/" + key + ".tscn"
	var folder := "res://world/" + key
	var filesystem := EditorInterface.get_resource_filesystem()
	for i in 1000:
		await get_tree().process_frame
		if i >= 20 and not filesystem.is_scanning():
			break
	if not FileAccess.file_exists(folder.path_join(".paint")) or not FileAccess.file_exists(level):
		get_tree().quit(2)
		return
	if EditorInterface.get_edited_scene_root().scene_file_path == "res://CreationKit/tests/editor_publication.tscn":
		EditorInterface.close_scene()
	await get_tree().create_timer(0.7).timeout
	EditorInterface.open_scene_from_path(level)
	# Detail cells stream only in the 3D workspace. A previous Script tab
	# otherwise leaves just TerrainOverview, which owns no object batches.
	EditorInterface.set_main_screen_editor("3D")
	await get_tree().create_timer(1.0).timeout
	var ok := await _world(key, level, folder)
	var current := EditorInterface.get_edited_scene_root()
	if current and current.scene_file_path == level:
		if ok:
			var id := current.get_instance_id()
			EditorInterface.mark_scene_as_unsaved()
			Publication.notify_saved(level, folder.path_join("regions.tscn"))
			await get_tree().create_timer(1.0).timeout
			ok = EditorInterface.get_edited_scene_root().get_instance_id() == id and EditorInterface.get_unsaved_scenes().has(level)
			print("Editor retained local scene changes: ", ok)
		if EditorInterface.get_edited_scene_root().scene_file_path == level:
			ok = EditorInterface.close_scene() == OK and ok
			await get_tree().create_timer(0.6).timeout
			ok = not EditorInterface.get_open_scenes().has(level) and ok
	if ok:
		ok = await _assets(folder)
	print("Editor publication ", "PASS" if ok else "FAIL")
	get_tree().quit(0 if ok else 1)


func _world(key: String, level: String, folder: String) -> bool:
	var original := EditorInterface.get_edited_scene_root()
	if not original or original.scene_file_path != level or original.has_node("ClimateRegions/GeneratedObjects"):
		return false
	var previous := original.get_instance_id()
	var output: Array = []
	var status := OS.execute(OS.get_executable_path(), [
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--log-file", ProjectSettings.globalize_path(folder.path_join(".publisher.log")),
		"--quit-after", "300", "--script", WORKER, "--", "generate", key,
	], output, true)
	print("".join(output))
	if status != 0:
		return false
	var observed := "no replacement"
	for i in 50:
		await get_tree().create_timer(0.15).timeout
		var root := EditorInterface.get_edited_scene_root()
		observed = "root=%s previous=%s dirty=%s" % [root, previous, EditorInterface.get_unsaved_scenes()]
		if not root or root.scene_file_path != level or root.get_instance_id() == previous:
			continue
		if not root.has_node("ClimateRegions/GeneratedObjects") or not root.has_node("WorldObjects/ManualRock"):
			printerr("Updated scene is missing generated or manually placed objects.")
			return false
		var live := 0
		var expected := 0
		var batches: Dictionary = root.get_node("ClimateRegions").get_meta("terrain_generated_objects")
		for data: Resource in batches.values():
			if EditorInterface.get_resource_filesystem().get_file_type(data.resource_path).is_empty():
				printerr("Missing generated file in FileSystem: ", data.resource_path)
				return false
			expected += data.get_meta("object_batches")[folder.path_join("models/palm.tres")].size()
		for terrain: Terrain in root.find_children("*", "Terrain", true, false):
			for tile in terrain.get_children(true):
				var group := tile.get_node_or_null("GeneratedObjects")
				if not group:
					continue
				for part in group.get_children():
					if part.owner or part is StaticBody3D:
						return false
					if part is MultiMeshInstance3D and part.multimesh.mesh is CylinderMesh and part.is_visible_in_tree():
						live += part.multimesh.instance_count
		observed += " palms=%d/%d" % [live, expected]
		if i == 49:
			var renderer := root.get_node("ClimateRegions/GeneratedObjects")
			print("Region renderer ", renderer, " ready ", renderer.is_node_ready(), " script ", renderer.get_script(), " partitions ", renderer.get("_partitions"))
			for t: Terrain in root.find_children("*", "Terrain", true, false):
				print("Preview tiles ", t, " ", t.get_children(true))
				for tile in t.get_children(true):
					var group := tile.get_node_or_null("GeneratedObjects")
					if group:
						print("Tile ", tile, " has ", group.get_children(), " visible ", group.is_visible_in_tree())
		if expected > 0 and live == expected:
			print("Editor reloaded ", live, " palms from ", batches.size(), " partitions, retaining the manual rock.")
			return not EditorInterface.get_unsaved_scenes().has(level)
	printerr("Timed out waiting for generated objects in the editor. ", observed)
	return false


func _material(path: String, color: Color) -> void:
	var material := StandardMaterial3D.new()
	material.albedo_color = color
	if ResourceSaver.save(material, path) == OK:
		Publication.notify_assets([path])


func _assets(folder: String) -> bool:
	var fs := EditorInterface.get_resource_filesystem()
	var path := folder.path_join("sync_probe.tres")
	var png := folder.path_join("sync_probe.png")
	_material(path, Color.RED)
	await get_tree().create_timer(1.0).timeout
	var cached := load(path) as StandardMaterial3D
	if not cached or fs.get_file_type(path).is_empty() or cached.albedo_color != Color.RED:
		return false
	_material(path, Color.BLUE)
	await get_tree().create_timer(1.0).timeout
	if cached.albedo_color != Color.BLUE:
		return false
	EditorInterface.set_object_edited(cached, true)
	_material(path, Color.GREEN)
	var image := Image.create_empty(8, 8, false, Image.FORMAT_RGBA8)
	image.fill(Color.TEAL)
	if image.save_png(png) != OK:
		return false
	Publication.notify_assets([png], true)
	await get_tree().create_timer(1.5).timeout
	if cached.albedo_color != Color.BLUE or fs.get_file_type(png).is_empty() or not FileAccess.file_exists(png + ".import"):
		return false
	EditorInterface.set_object_edited(cached, false)
	# Repeating the same notification should not reimport a valid PNG.
	Publication.notify_assets([png], true)
	await get_tree().create_timer(1.0).timeout
	if cached.albedo_color != Color.GREEN:
		return false
	var texture := load(png) as Texture2D
	if not texture or texture.get_width() != 8:
		return false
	if Image.create_empty(16, 8, false, Image.FORMAT_RGBA8).save_png(png) != OK:
		return false
	Publication.notify_assets([png], true)
	await get_tree().create_timer(1.5).timeout
	if texture.get_width() != 16:
		printerr("Exported image stayed stale in the editor.")
		return false
	texture = null
	cached = null
	if DirAccess.remove_absolute(path) != OK or DirAccess.remove_absolute(png) != OK:
		return false
	Publication.notify_assets([path, png])
	await get_tree().create_timer(1.0).timeout
	print("Editor refreshed a cached material, preserved a local edit, imported an image and resumed.")
	return fs.get_file_type(path).is_empty() and fs.get_file_type(png).is_empty()
