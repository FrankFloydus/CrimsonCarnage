extends "../bridge/material_preview.gd"


func _run() -> void:
	if not _create_stage():
		push_error("Could not start the material preview.")
		quit(1)
		return
	var clean := {"shape": "cube", "data": {"material_type": "Standard", "deposit_kind": 3,
			"fields": [{"key": "albedo_color", "value": [0.2, 0.1, 0.05, 1.0]}]}}
	var applied := _preview(clean)
	if not applied.ok:
		push_error(applied.error)
		quit(1)
		return
	for i in 12:
		await RenderingServer.frame_post_draw
	var original := root.get_texture().get_image().get_pixel(root.size.x / 2, root.size.y / 3)
	clean.data.deposit_kind = 1
	clean.data.deposit_amount = 1.0
	applied = _preview(clean)
	if not applied.ok:
		push_error(applied.error)
		quit(1)
		return
	for i in 12:
		await RenderingServer.frame_post_draw
	var snow := root.get_texture().get_image().get_pixel(root.size.x / 2, root.size.y / 3)
	var state: Variant = _surfaces[0].get_instance_shader_parameter(&"dynamic_sky_weather")
	print("Preview snow state ", state, " clean ", original, " snow ", snow)
	if not (state is Vector4 and state.y == 1.0) or snow.is_equal_approx(original):
		push_error("Preview did not render the requested snow cover.")
		quit(1)
		return
	for mode in ["studio", "weather"]:
		var lighting := _environment.apply({"lighting":mode})
		for frame in 12:
			await RenderingServer.frame_post_draw
		var after := root.get_texture().get_image().get_pixel(root.size.x / 2, root.size.y / 3)
		if not lighting.ok or not _environment.sky.is_inside_tree() or (mode == "weather" and absf(after.get_luminance() - snow.get_luminance()) > 0.035):
			push_error("Lost the material draft after switching lighting: %s vs %s" % [after,snow])
			quit(1)
			return
	clean.data.fields.append({"key": "dread_snow_response", "value": 0.0})
	applied = _preview(clean)
	if not applied.ok:
		push_error(applied.error)
		quit(1)
		return
	for i in 12:
		await RenderingServer.frame_post_draw
	var protected := root.get_texture().get_image().get_pixel(root.size.x / 2, root.size.y / 3)
	if absf(protected.get_luminance() - original.get_luminance()) > 0.025:
		push_error("Zero snow retention must preserve the base surface: %s vs %s" % [protected, original])
		quit(1)
		return
	for kind in ["Water", "Ice", "Custom Surface"]:
		applied = _preview({"shape": "cube", "data": {"material_type": kind}})
		if not applied.ok:
			push_error(applied.error)
			quit(1)
			return
		for i in 4:
			await RenderingServer.frame_post_draw
		if not _display_material is ShaderMaterial or _display_material.shader == null \
				or _display_material.shader.get_shader_uniform_list().is_empty():
			push_error("Material type failed to bind its spatial shader.")
			quit(1)
			return
	var shrub := "res://models/vegetation/plants/shrub/variations/shrub_compact.tres"
	var foliage := "res://materials/vegetation/plants/shrub/shrub_compact_foliage.tres"
	if FileAccess.file_exists(shrub) and FileAccess.file_exists(foliage):
		applied = _preview({"shape": "model", "model": shrub, "path": foliage,
				"revision": FileAccess.get_sha256(foliage), "data": {"material_type": "Foliage"}})
		if not applied.ok or _linked_slots.is_empty() or _linked_slots.size() >= _surfaces.size():
			push_error("A foliage edit must target leaves and preserve the wood.")
			quit(1)
			return
		for surface in _surfaces:
			if not _linked_slots.has(surface) and surface.get_active_material(0) == _display_material:
				push_error("The foliage draft replaced an unrelated surface.")
				quit(1)
				return
		_environment.apply({"lighting":"studio"})
		var frames := []
		for strength in [0.0, 1.0, 10.0]:
			applied = _preview({"shape":"model","model":shrub,"path":foliage,"revision":FileAccess.get_sha256(foliage),
					"data":{"material_type":"Foliage","fields":[{"key":"normal_scale","value":strength}]}})
			if not applied.ok or _display_material.normal_scale != strength:
				push_error("Leaf normal strength was not applied.")
				quit(1)
				return
			for i in 12:
				await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			if "--capture" in OS.get_cmdline_user_args():
				img.save_png("user://leaf_normal_%d.png" % int(strength))
			frames.append(img)
		var changed := 0
		for x in root.size.x:
			for y in root.size.y:
				if absf(frames[0].get_pixel(x,y).get_luminance() - frames[2].get_pixel(x,y).get_luminance()) > 0.035:
					changed += 1
		print("Normal strength 0 to 10 changed pixels ", changed)
		if changed < 100:
			quit(1)
			return
		Engine.time_scale = 0.0
		var map_frames := []
		for gamma in [0.2, 3.8, 0.2]:
			var start := Time.get_ticks_msec()
			applied = _preview({"shape":"model", "model":shrub, "path":foliage, "channel":"roughness",
					"revision":FileAccess.get_sha256(foliage), "thumbnail_slots":["generated_map", "roughness_texture"],
					"data":{"material_type":"Foliage","preview_map":"roughness",
							"fields":[{"key":"foliage_wind", "value":[0.0, 0.0, 0.0, 0.0]}],
							"map_settings":{"roughness":{"gamma":gamma}}}})
			print("Roughness gamma ", gamma, " preview update ms ", Time.get_ticks_msec() - start)
			var map := Image.new()
			if not applied.ok or map.load_png_from_buffer(Marshalls.base64_to_raw(applied.thumbnails.get("generated_map", ""))) != OK:
				push_error("Missing generated map preview.")
				quit(1)
				return
			var thumbnail := Image.new()
			if thumbnail.load_png_from_buffer(Marshalls.base64_to_raw(applied.thumbnails.get("roughness_texture", ""))) != OK:
				push_error("Missing generated roughness thumbnail.")
				quit(1)
				return
			var thumb := thumbnail.get_pixel(thumbnail.get_width() / 2, thumbnail.get_height() / 2)
			if thumb.r != thumb.g or thumb.r != thumb.b:
				push_error("Generated roughness thumbnail exposes packed channels.")
				quit(1)
				return
			var gray := map.get_pixel(map.get_width() / 2, map.get_height() / 2)
			if gray.r != gray.g or gray.r != gray.b:
				push_error("Roughness preview exposes packed channels.")
				quit(1)
				return
			for i in 12:
				await RenderingServer.frame_post_draw
			map_frames.append(root.get_texture().get_image())
		var recovered := 0
		changed = 0
		for y in root.size.y:
			for x in root.size.x:
				var before: float = map_frames[0].get_pixel(x, y).get_luminance()
				if absf(before - map_frames[1].get_pixel(x, y).get_luminance()) > 0.015:
					changed += 1
				if absf(before - map_frames[2].get_pixel(x, y).get_luminance()) > 0.015:
					recovered += 1
		print("Roughness changed pixels ", changed, " drift after restore ", recovered)
		if changed < 100 or recovered > changed / 3:
			push_error("Generated roughness did not render or recover.")
			quit(1)
			return
	print("Material deposit preview and built-in shaders PASS")
	quit()
