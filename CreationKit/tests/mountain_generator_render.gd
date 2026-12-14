extends "mesh_layer_render.gd"

func _run() -> void:
	root.content_scale_mode = Window.CONTENT_SCALE_MODE_DISABLED
	_kind = "mountain"
	_presets = MountainGenerator.get_presets()
	_catalog = _mountain_catalog()
	if not _create_preview():
		quit(1)
		return
	var options := {"preset":"horn","resolution":32,"seed":1}
	var layers := {"slot":".:0", "view":"lit","layer":0,
			"brush":{"tool":"paint","alpha":"sponge","radius":0.04,"strength":1,"falloff":0.5},
			"stack":{"mesh_stack":true,"resolution":256,"mode":"masks","layers":[
			{"name":"Snow","material":"res://materials/coatings/snow.tres","projection":"auto",
			"activation":"permanent","height_min":0.55,"height_falloff":0.16,"noise":0.25,"slope":65.0},
			{"name":"Dust","material":"res://materials/coatings/dust.tres","activation":"dust"}]}}
	var frames := []
	var storm := layers.duplicate(true)
	storm.weather = [0.0,0.0,1.0]
	storm.brush.tool = "off"
	var slopes := {"stack":{"resolution":256,"mode":"masks","layers":[
			{"material":"res://materials/coatings/snow.tres","projection":"geometric",
			"activation":"permanent","slope":42.0,"softness":18.0,"noise":0.35}]}}
	var patina := slopes.duplicate(true)
	patina.stack.layers[0].patina = 0.25
	var runtime := patina.duplicate(true)
	runtime.stack.mode = "runtime"
	var runtime_bare := slopes.duplicate(true)
	runtime_bare.stack.mode = "runtime"
	# A deliberately reversed recipe exercises previously saved assets.
	var moss := {"weather":[0,0,0],"stack":{"resolution":256,"mode":"masks","layers":[
			{"material":"res://materials/coatings/snow.tres","activation":"snow","slope":85.0},
			{"material":"res://materials/coatings/moss.tres","activation":"permanent","slope":180.0}]}}
	var covered := moss.duplicate(true)
	covered.weather = [0,1,0]
	var reordered := covered.duplicate(true)
	reordered.stack.layers.reverse()
	for draft in [{},layers,storm,{},slopes,patina,runtime_bare,runtime,moss,covered,reordered]:
		var result := _generate(options,draft)
		if not result.ok or _mountain_base(_model).authored_snow_projection != null:
			push_error(str(result))
			quit(1)
			return
		var amounts: Array = draft.get("weather", [0,0,0])
		_test_deposit = Vector4(amounts[0],amounts[1],amounts[2],0)
		RenderingServer.frame_pre_draw.connect(_set_test_deposit)
		for i in 12:
			await RenderingServer.frame_post_draw
		RenderingServer.frame_pre_draw.disconnect(_set_test_deposit)
		var img := root.get_texture().get_image()
		if "--capture" in OS.get_cmdline_user_args():
			img.save_png("user://mountain_generator_%d.png" % frames.size())
		frames.append(img)
		if frames.size() == 2 and not _roundtrip(layers):
			quit(1)
			return
	var changed := 0
	var reverted := 0
	var dusty := 0
	var film := [0,0]
	var moss_change := 0
	var different_order := 0
	for x in range(0,root.size.x,2):
		for y in range(0,root.size.y,2):
			if frames[9].get_pixel(x,y).get_luminance() - frames[8].get_pixel(x,y).get_luminance() > 0.1:
				moss_change += 1
			if absf(frames[10].get_pixel(x,y).get_luminance() - frames[9].get_pixel(x,y).get_luminance()) > 0.06:
				different_order += 1
			for mode in 2:
				var first := 4 + mode * 2
				if frames[first+1].get_pixel(x,y).get_luminance() - frames[first].get_pixel(x,y).get_luminance() > 0.035:
					film[mode] += 1
			var base: float = frames[0].get_pixel(x,y).get_luminance()
			if frames[1].get_pixel(x,y).get_luminance() - base > 0.06:
				changed += 1
			if absf(frames[2].get_pixel(x,y).get_luminance() - frames[1].get_pixel(x,y).get_luminance()) > 0.06:
				dusty += 1
			if absf(frames[3].get_pixel(x,y).get_luminance() - base) > 0.06:
				reverted += 1
	print("Mountain pixels brighter / residual: ",changed," / ",reverted)
	print("Changed with dust: ",dusty)
	print("Patina brighter pixels (mask, runtime): ",film)
	print("Snow over moss / differences after swapping: ",moss_change," / ",different_order)
	if moss_change < 500 or different_order > 150:
		quit(1)
		return
	if changed < 200 or reverted > 150 or dusty < 200 or film.min() < 200:
		quit(1)
		return
	print("Mountain generator layers PASS")
	quit(0)


func _roundtrip(layers: Dictionary) -> bool:
	if not _brush or not _paint_probe():
		push_error("Brush missed the generated mountain.")
		return false
	# Generator previews use an isolated request. Apply the stroke like the Qt receiver.
	layers.stack.layers[0].strokes = _brush._request.stack.layers[0].strokes
	if layers.stack.layers[0].strokes.back().alpha != "sponge":
		return false
	var export_result := _export_mountain(layers)
	if not export_result.ok:
		push_error(export_result.error)
		return false
	for file in export_result.files:
		DirAccess.remove_absolute(export_result.folder.path_join(file))
	DirAccess.remove_absolute(export_result.folder)
	print("Exported ",export_result.files)
	var valid: bool = export_result.files.size() == 4
	for ext in ["tscn","res"]:
		var path := "res://models/environment/mountains/test_layers_%d.%s" % [OS.get_process_id(),ext]
		var stage := STAGING.path_join(path.get_file())
		var published: Array[String] = []
		if FileAccess.file_exists(path) or FileAccess.file_exists(stage):
			return false
		var status := _save_mountain(stage,path,published,layers)
		if status == OK:
			status = _publish(stage,path)
		if status == OK:
			var entry := MATERIAL_SLOTS.open(path)
			if entry.ok:
				root.add_child(entry.model)
				var row: Dictionary = MATERIAL_SLOTS.rows(entry)[0]
				var uv2: bool = entry.model.mesh.surface_get_arrays(0)[Mesh.ARRAY_TEX_UV2] != null
				print(ext," UV2 ",uv2," layers ",row.stack.get("layers",[]).size()," ",row.material_path)
				valid = valid and published.has(row.layer_material) and row.masks.size() == layers.stack.layers.size()
				for mask in row.masks:
					valid = valid and published.has(mask) and FileAccess.file_exists(mask)
				valid = valid and uv2 and row.mesh_stack == JSON.parse_string(JSON.stringify(layers.stack)) and row.stack_editable
				entry.model.free()
				var store := MATERIAL_SLOTS.new(func(temp, target, revision):
					if target != path or FileAccess.get_sha256(target) != revision:
						return "Wrong fixture."
					return "" if DirAccess.rename_absolute(temp,target) == OK else "Replace failed.")
				var restored := store.save_stack({"path":path,"revision":entry.revision,"slot":row.id,
						"stack":{"mesh_stack":true,"mode":"masks","resolution":256,"layers":[]}})
				if not restored.ok or not restored.slots[0].stack.is_empty() or restored.slots[0].material_path != row.material_path:
					push_error(restored.get("error","Failed to restore bedrock."))
					valid = false
			else:
				push_error(entry.error)
				valid = false
			DirAccess.remove_absolute(path)
		else:
			push_error(error_string(status) + _mountain_error)
			valid = false
		if FileAccess.file_exists(stage):
			DirAccess.remove_absolute(stage)
		for material in published:
			DirAccess.remove_absolute(material)
			if material.contains("/generated/mesh_layers/"):
				DirAccess.remove_absolute(material.get_base_dir())
	return valid
