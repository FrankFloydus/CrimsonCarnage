extends "../bridge/generator_preview.gd"

const LEAVES := "res://models/vegetation/plants/shrub/variations/shrub_compact.tres"
const SHRUB := "res://models/vegetation/plants/leafless_low_scrub/variations/leafless_low_scrub_compact.tres"
const ROCK := "res://models/environment/mountains/mountain_horn_1.tscn"
const STAIRS := "res://models/environment/caves/rock_hugging_stair.tscn"
const GRASS := "res://models/vegetation/plants/spinifex_grass/variations/spinifex_grass_compact.tres"

# Control the actual instance deposit without changing illumination during pixel comparisons.
var _test_deposit := Vector4.ZERO


func _set_test_deposit() -> void:
	var surfaces := _model.find_children("*", "GeometryInstance3D", true, false)
	if _model is GeometryInstance3D:
		surfaces.append(_model)
	for surface in surfaces:
		for property in surface.get_property_list():
			if property.name in [&"dynamic_sky_weather", &"instance_shader_parameters/dynamic_sky_weather"]:
				surface.set_instance_shader_parameter(&"dynamic_sky_weather", _test_deposit)
				break


func _check_dust_preview(request: Dictionary) -> bool:
	var draft := request.duplicate(true)
	draft.stack.layers[0].material = "res://materials/coatings/dust.tres"
	draft.stack.layers[0].activation = "dust"
	draft.weather = [0.0, 0.0, 1.0]
	var frames := []
	for live in [true, false, true]:
		draft.simulate = live
		if not _stack_preview(draft).ok:
			return false
		for i in 12:
			await RenderingServer.frame_post_draw
		frames.append(root.get_texture().get_image())
	var changed := 0
	for x in range(0, root.size.x, 2):
		for y in range(0, root.size.y, 2):
			var base: Color = frames[0].get_pixel(x, y)
			if absf(frames[1].get_pixel(x, y).r - base.r) > 0.04 and absf(frames[2].get_pixel(x, y).r - base.r) < 0.02:
				changed += 1
	print("Dust visible in Clear only with Simulate off: ", changed)
	return changed > 125


func _check_accumulation(request: Dictionary) -> bool:
	var samples := []
	for preset in ["clear", "sandstorm", "clear", "clear", "sandstorm", "rain", "clear", "clear", "blizzard", "clear"]:
		if not _environment.apply({"weather":"res://addons/dynamic_sky/presets/%s.tres" % preset}).ok:
			return false
		await create_timer(2.4 if samples.size() in [3, 7, 9] else (0.25 if samples.size() in [2, 6] else 0.95)).timeout
		var state: Variant = _model.get_instance_shader_parameter(&"dynamic_sky_weather")
		print("Live accumulation ", preset, " ", state)
		if not state is Vector4:
			return false
		samples.append(state)
		if samples.size() == 3:
			var edit := request.duplicate(true)
			edit.stack.layers[0].slope = 63.0
			if not _stack_preview(edit).ok:
				return false
			for i in 12:
				await RenderingServer.frame_post_draw
			var kept: Variant = _model.get_instance_shader_parameter(&"dynamic_sky_weather")
			print("After editing the mask ", kept)
			if not kept is Vector4 or kept.z <= 0.0 or kept.z > state.z:
				return false
	return (samples[0].z == 0.0 and samples[1].z > 0.0 and samples[1].z < 1.0
			and samples[1].z > samples[2].z and samples[3].z == 0.0
			and samples[4].z > samples[5].z and samples[5].x > samples[6].x
			and samples[6].x > 0.0 and samples[6].w == 0.0 and samples[7].x == 0.0
			and samples[8].y > 0.0 and samples[9].y == 0.0)


func _check_leaves() -> bool:
	var asset := _inspect_asset("vegetation", LEAVES, true)
	if not asset.ok:
		return false
	var slot := ""
	for row in _material_state.slots:
		if row.node == "Wood and stems":
			slot = row.id
	if slot.is_empty():
		print(_material_state.slots)
		return false
	var layer := {"material":"res://materials/coatings/wet.tres", "projection":"auto",
			"activation":"wetness", "noise":0.15, "slope":90.0}
	var request := {"slot":slot, "path":LEAVES, "revision":_material_state.revision, "view":"lit",
			"layer":0, "stack":{"mesh_stack":true,"resolution":256, "mode":"masks", "layers":[layer]}}
	_camera.fov = 10.0
	if "--retro" in OS.get_cmdline_user_args():
		var post := ColorRect.new()
		post.material = load("res://materials/effects/post_processing.tres")
		root.add_child(post)
		post.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
		print("Retro pixel size ", post.material.get_shader_parameter("pixel_size"))
	var frames := []
	for live in [true, false, true]:
		request.simulate = live
		request.weather = [1.0,0.0,0.0]
		var result := _stack_preview(request)
		if result.ok:
			var leaves: Material = _model.get_node("Foliage").get_active_material(0)
			var wood: Material = _model.get_node("Wood and stems").get_active_material(0)
			if not leaves.get_meta("_dread_stack_inputs",{}).get("ms_leaf_film",false) or wood.get_meta("_dread_stack_inputs",{}).get("ms_leaf_film",false):
				push_error("Auto should route the leaf film only to the Foliage slot.")
				return false
		if not result.ok:
			push_error(result.error)
			return false
		for i in 12:
			await RenderingServer.frame_post_draw
		var img := root.get_texture().get_image()
		if "--capture" in OS.get_cmdline_user_args():
			img.save_png("user://wet_leaves_%d.png" % frames.size())
		frames.append(img)
	var changed := 0
	var strong := 0
	var highlights := 0
	for x in root.size.x:
		for y in root.size.y:
			var start: float = frames[0].get_pixel(x,y).get_luminance()
			var drop: float = start - frames[1].get_pixel(x,y).get_luminance()
			if absf(frames[2].get_pixel(x,y).get_luminance() - start) < 0.02:
				changed += int(drop > 0.02)
				strong += int(drop > 0.08)
				highlights += int(drop < -0.05)
	print("Leaf pixels darkened: ", changed, " strong: ", strong, " highlights: ", highlights)
	return changed > 500 and strong > changed * 0.5


func _run() -> void:
	if "--wet" in OS.get_cmdline_user_args():
		var film := load("res://materials/coatings/wet.tres") as BaseMaterial3D
		if not film or film.albedo_texture or film.normal_texture or film.roughness_texture:
			push_error("Wet must be a texture-free film.")
			quit(1)
			return
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	if not _create_preview():
		quit(1)
		return
	if "--leaves" in OS.get_cmdline_user_args():
		quit(0 if await _check_leaves() else 1)
		return
	for path in [SHRUB, STAIRS, ROCK, GRASS]:
		var vegetation: bool = path in [SHRUB,GRASS]
		var result := _inspect_asset("vegetation" if vegetation else "model", path, true)
		if not result.ok:
			push_error(result.error)
			quit(1)
			return
		var row: Dictionary = _material_state.slots[0]
		var request := {"slot":row.id, "path":path, "revision":_material_state.revision, "view":"lit",
				"layer":0, "brush":{"tool":"paint","radius":0.04,"strength":1,"falloff":0.5},
				"stack":{"resolution":256,"mode":"runtime" if path == ROCK else "masks","layers":[
				{"material":"res://materials/coatings/snow.tres","projection":"foliage" if vegetation else "geometric",
				"activation":"snow","slope":85.0}]}}
		if vegetation:
			request.stack.layers[0].noise = 0.25
		if path == ROCK:
			request.stack.layers[0].merge({"height_min":0.55, "height_falloff":0.16, "noise":0.25, "slope":65.0}, true)
		var wet := "--wet" in OS.get_cmdline_user_args()
		if wet:
			request.stack.layers[0].material = "res://materials/coatings/wet.tres"
			request.stack.layers[0].activation = "wetness"
		if "--recipe" in OS.get_cmdline_user_args():
			request.stack = JSON.parse_string(FileAccess.get_file_as_string("res://data/creation_kit/material_recipes/Alpine Rock.json")).stack
			request.stack.resolution = 256
			request.layer = 4
			request.operation = 1
			request.stack.layers[4].operations = [{"blend":"max", "slope":85.0, "noise":0.2}]
		var frames := []
		request.weather = [1.0,0.0,0.0] if wet else [0.0,1.0,0.0]
		request.simulate = true
		if wet and path == ROCK and not await _check_dust_preview(request):
			push_error("Dust authoring in Clear failed.")
			quit(1)
			return
		result = _stack_preview(request)
		if not result.ok:
			push_error(result.error)
			quit(1)
			return
		if wet and path == ROCK and not await _check_accumulation(request):
			push_error("Expected fast dust clearing, rain wash, drying and snow melt.")
			quit(1)
			return
		RenderingServer.frame_pre_draw.connect(_set_test_deposit)
		for level in [0.0,1.0,0.0]:
			_test_deposit = Vector4(level,0,0,0) if wet else Vector4(0,level,0,0)
			for i in 12:
				await RenderingServer.frame_post_draw
			var img := root.get_texture().get_image()
			if "--capture" in OS.get_cmdline_user_args():
				img.save_png("user://stack_%s_%d.png" % [path.get_file().get_basename(),frames.size()])
			frames.append(img)
		RenderingServer.frame_pre_draw.disconnect(_set_test_deposit)
		if path == ROCK and not _paint_probe():
			push_error("A viewport stroke did not reach the edited surface.")
			quit(1)
			return
		var changed := 0
		var reverted := 0
		for x in range(0,root.size.x,2):
			for y in range(0,root.size.y,2):
				var start: float = frames[0].get_pixel(x,y).get_luminance()
				var change: float = frames[1].get_pixel(x,y).get_luminance() - start
				if (change < -0.02 if wet else change > 0.045):
					changed += 1
					if absf(frames[2].get_pixel(x,y).get_luminance() - start) < 0.045:
						reverted += 1
		print("Stack pixels ",path, " changed ",changed," reverted ",reverted)
		if changed < 125 or reverted < 90:
			push_error("Stack weather preview did not change.")
			quit(1)
			return
	var folder := "res://models/stack_render_%d" % OS.get_process_id()
	if DirAccess.make_dir_absolute(folder) != OK:
		quit(1)
		return
	var persisted := await _saved_layer(folder)
	if not _published.is_empty():
		preload("mesh_layer_save.gd").cleanup(_published, folder)
	for file in DirAccess.get_files_at(folder):
		DirAccess.remove_absolute(folder.path_join(file))
	DirAccess.remove_absolute(folder)
	if not persisted:
		push_error("A saved permanent PBR coating was not rendered after reopen.")
		quit(1)
		return
	print("Layer rendering PASS")
	quit()


func _paint_probe() -> bool:
	var middle := root.get_visible_rect().get_center()
	for x in range(-4,5):
		for y in range(-4,5):
			var pixel := middle + Vector2(x,y) * 12.0
			if _brush.hit(pixel).is_empty():
				continue
			var result := {}
			var receive := func(_file, payload): result.merge(payload)
			var button := InputEventMouseButton.new()
			button.button_index = MOUSE_BUTTON_LEFT
			button.position = pixel
			button.pressed = true
			_brush.input(button, receive)
			button.pressed = false
			_brush.input(button, receive)
			if "--recipe" in OS.get_cmdline_user_args() and (result.get("operation") != 1 or result.get("live", true)):
				return false
			return result.has("strokes") and not result.strokes[0].points.is_empty()
	return false


var _published: Dictionary


func _saved_layer(folder: String) -> bool:
	var path := folder.path_join("coated.tres")
	if ResourceSaver.save(ResourceLoader.load(SHRUB,"",ResourceLoader.CACHE_MODE_IGNORE_DEEP),path) != OK:
		return false
	var store := MATERIAL_SLOTS.new(func(stage, target, revision):
		if target != path or FileAccess.get_sha256(target) != revision:
			return "Wrong fixture."
		return "" if DirAccess.rename_absolute(stage,target) == OK else "Save failed.")
	var initial := store.read(path)
	if not initial.ok or not _inspect_asset("model",path,true).ok:
		return false
	for i in 12:
		await RenderingServer.frame_post_draw
	var original := root.get_texture().get_image()
	var stack := {"mode":"material", "resolution":256, "layers":[
			{"name":"Snow", "material":"res://materials/coatings/snow.tres", "projection":"foliage", "activation":"permanent"}]}
	var saved := store.save_stack({"path":path, "slot":initial.slots[0].id, "revision":initial.revision, "stack":stack})
	if saved.ok:
		_published = saved.slots[0]
	if not saved.ok or not _inspect_asset("model",path,true).ok:
		print(saved.get("error","Failed to reopen."))
		return false
	for i in 12:
		await RenderingServer.frame_post_draw
	var image := root.get_texture().get_image()
	var changed := 0
	for x in range(0, image.get_width(),2):
		for y in range(0, image.get_height(),2):
			if image.get_pixel(x,y).get_luminance() - original.get_pixel(x,y).get_luminance() > 0.06:
				changed += 1
	print("Reopened permanent layer brighter pixels: ",changed)
	return changed > 200
