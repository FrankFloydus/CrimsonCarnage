extends "../bridge/auto_material_preview.gd"

# Run inside the hidden Qt preview host with a fresh session folder.
# Only the preview IPC files and screenshots are written.
var _failed := false


func _run() -> void:
	super()
	if _timer:
		_exercise.call_deferred()


func _send(request: Dictionary) -> bool:
	request.id = _last_request + 1
	_write("request.json", request)
	_read_request()
	var result: Variant = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("response.json")))
	if not result is Dictionary or result.get("id") != request.id or result.get("ok") != true:
		push_error("Unexpected sample response ", result)
		_failed = true
		return false
	return true


func _capture(label: String) -> void:
	for tick in 8:
		await RenderingServer.frame_post_draw
	var pic := root.get_texture().get_image()
	if not pic or pic.is_empty() or pic.save_png(_directory.path_join(label + ".png")) != OK:
		_failed = true


func _exercise() -> void:
	await _capture("new")
	var example := Profiles.load_profile("res://world/auto_materials/desert.tres")
	if not example:
		quit(2)
		return
	var data := Profiles.fields(example)
	data.name = ""
	if not _send({"action":"preview", "data":data}):
		quit(1)
		return
	for view: String in CAMERAS:
		_send({"action":"reset_camera", "view":view})
		await _capture(view)
	_send({"action":"reset_camera", "view":"slopes"})
	var pose := _camera.transform
	var ground := _terrain_mesh.material_override as ShaderMaterial
	var mesh := _terrain_mesh.mesh
	var rules := ground.get_shader_parameter("terrain_profile_rules") as ImageTexture
	var textures := ground.get_shader_parameter("terrain_profile_albedo") as Texture2DArray
	var samples: Array[int] = []
	for i in 60:
		data.height_blend = i / 59.0
		data.macro_variation = 1.0 - data.height_blend
		var start := Time.get_ticks_usec()
		if not _send({"action":"preview", "data":data}):
			break
		samples.append(Time.get_ticks_usec() - start)
		await RenderingServer.frame_post_draw
		if _terrain_mesh.mesh != mesh or _terrain_mesh.material_override != ground or _camera.transform != pose \
				or ground.get_shader_parameter("terrain_profile_rules") != rules or ground.get_shader_parameter("terrain_profile_albedo") != textures:
			push_error("A slider rebuilt the sample or moved the camera")
			_failed = true
			break
	samples.sort()
	if samples.size() == 60:
		print("Sample updates n=60 p95=", samples[56] * 0.001, " ms")
	# A slot edit can legitimately evict the weak texture cache. Compare
	# the restored layer contents and the rules, not allocation identity.
	var table := rules.get_image().get_data()
	var original: Array[PackedByteArray] = []
	for layer in textures.get_layers():
		original.append(textures.get_layer_data(layer).get_data())
	var rock: String = data.rock
	data.rock = ""
	_send({"action":"preview", "data":data})
	if ground.get_shader_parameter("terrain_profile_albedo") == textures:
		push_error("Removed rock still bound")
		_failed = true
	data.rock = rock
	_send({"action":"preview", "data":data})
	var restored := ground.get_shader_parameter("terrain_profile_albedo") as Texture2DArray
	if restored.get_layers() != original.size() or rules.get_image().get_data() != table:
		push_error("Restored slot failed")
		_failed = true
	for layer in mini(original.size(), restored.get_layers()):
		if original[layer] != restored.get_layer_data(layer).get_data():
			push_error("Restored texture differs")
			_failed = true
	print("AUTO MATERIAL SAMPLE ", "FAIL" if _failed else "PASS")
	if _failed:
		quit(1)
	else:
		_send({"action":"close"})
