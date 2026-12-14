extends "../bridge/generator_preview.gd"

const MODEL := "res://models/vegetation/plants/shrub/variations/shrub_compact_atlas.tres"


func _run() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	if not _create_preview():
		quit(1)
		return
	var asset := _inspect_asset("vegetation", MODEL, true)
	if not asset.ok or _material_state.slots.size() != 1:
		printerr(asset)
		quit(1)
		return
	var row: Dictionary = _material_state.slots[0]
	var recipe: Dictionary = JSON.parse_string(FileAccess.get_file_as_string("res://data/creation_kit/material_recipes/Foliage Temperate.json"))
	recipe.stack.mesh_stack = true
	var request := {"slot": row.id, "path": MODEL, "revision": _material_state.revision, "view": "lit",
			"stack": recipe.stack, "base_draft": {"path": row.material_path,
			"data": {"material_type": "Foliage", "map_settings": recipe.map_settings}}}
	request.simulate = false
	_camera.fov = 20.0
	var images := []
	for value in [0.0, 1.0, 0.0]:
		request.weather = [0.0, value, 0.0]
		var result := _stack_preview(request)
		if not result.ok:
			printerr(result)
			quit(1)
			return
		for i in 12:
			await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		images.append(frame)
		if "--capture" in OS.get_cmdline_user_args():
			frame.save_png(ProjectSettings.globalize_path("res://../.codex/logs/atlas-%d.png" % images.size()))
	var changed := 0
	for y in root.size.y:
		for x in root.size.x:
			if images[1].get_pixel(x,y).get_luminance() - maxf(images[0].get_pixel(x,y).get_luminance(), images[2].get_pixel(x,y).get_luminance()) > 0.2:
				changed += 1
	print("Single surface, generated base, recipe and weather preview pixels changed ", changed)
	quit(0 if changed > 100 else 1)
