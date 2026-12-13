extends SceneTree


func _initialize() -> void:
	_pack.call_deferred()


func _pack() -> void:
	var args := OS.get_cmdline_user_args()
	if args.size() != 2 or not args[0].ends_with(".tscn") or not args[1].ends_with(".scn"):
		printerr("Usage: pack_placement_scene.gd -- input.tscn output.scn")
		quit(2)
		return
	var scene := ResourceLoader.load(args[0], "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if scene == null:
		printerr("Could not load generated placement scene: ", args[0])
		quit(1)
		return
	var error := ResourceSaver.save(scene, args[1], ResourceSaver.FLAG_COMPRESS)
	if error != OK:
		printerr("Could not write packed placement scene: ", error_string(error))
		quit(1)
		return
	quit()
