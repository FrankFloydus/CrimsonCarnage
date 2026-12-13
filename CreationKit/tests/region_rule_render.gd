extends "../bridge/region_preview.gd"

func _run() -> void:
	super()
	if not _region_draft:
		quit(1)
		return
	_exercise.call_deferred()

func _exercise() -> void:
	var out := OS.get_environment("DREAD_PROBE_OUTPUT")
	var request: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("preview_environment.json"))).probe
	var standalone: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("status.json")))
	var viewport := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(viewport,true)
	for i in 45:
		await process_frame
	print(RenderingServer.get_video_adapter_name()," ",RenderingServer.get_current_rendering_driver_name()," ",root.size)
	# Use the actual command mailbox, including input release during focus changes.
	for action: String in ["visibility","release_input","visibility","release_input"]:
		var id := int(request.id)
		var visible := id > 2
		_write("request.json",{"id":id,"action":action,"visible":visible})
		var acknowledged := false
		for i in 60:
			await process_frame
			var response_path := _directory.path_join("response.json")
			if not FileAccess.file_exists(response_path):
				continue
			var response: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(response_path))
			if response.get("id") == id and response.get("ok",false):
				acknowledged = true
				break
		if not acknowledged or FileAccess.file_exists(_directory.path_join("request.json")) or RenderingServer.is_render_loop_enabled() != visible:
			printerr("Visibility or request consumption failed ",id)
			quit(1)
			return
		request.id += 1
	print("Renderer hide, release input, resume and request consumption PASS")
	var samples := {"frame":[],"cpu":[],"gpu":[]}
	var images := []
	var initial := Performance.get_monitor(Performance.MEMORY_STATIC)
	var pose := _camera.global_transform
	for mode: String in ["selected","combined","result","selected"]:
		request.inspect.view = mode
		var start := Time.get_ticks_usec()
		var seq := int(request.id)
		var command := request.duplicate(true)
		command.action = "region_draft"
		_write("request.json",command)
		var reply := {}
		for frame in 300:
			await process_frame
			var path := _directory.path_join("region_draft_status.json")
			if FileAccess.file_exists(path):
				reply = JSON.parse_string(FileAccess.get_file_as_string(path))
				if reply.get("id") == seq:
					break
		if reply.get("id") != seq or not reply.get("exact",false) or _camera.global_transform != pose:
			printerr("Missing result or camera moved ",reply.get("message",""))
			quit(1)
			return
		var shared: Array = reply.diagnostics.duplicate(true)
		for part: Dictionary in shared:
			if not part.has("guide") or (OS.get_environment("DREAD_PROBE_CORNER") == "1" and part.guide.get("origin",[]) != [-64.0,32.0]):
				printerr("Incorrect or missing live guide")
				quit(1)
				return
			if request.inspect.objects:
				print("attempts / accepted ",[part.cost.attempts,part.cost.instances])
				part.cost.erase("elapsed_us")
			if part.has("probe"):
				if not part.probe.has("manual") or (not request.inspect.objects and not part.probe.has("visible_generated")):
					quit(1)
					return
				part.probe.erase("manual")
				part.probe.erase("visible_generated")
		for part: Dictionary in standalone.diagnostics:
			part.cost.erase("elapsed_us")
		if mode == "selected" and shared != standalone.diagnostics:
			printerr("Map differs from linked preview")
			quit(1)
			return
		print(mode," ready ",(Time.get_ticks_usec()-start)*0.001," ms, ",JSON.stringify(reply).length()," bytes")
		for i in 30:
			var before := Time.get_ticks_usec()
			await process_frame
			samples.frame.append((Time.get_ticks_usec()-before)*0.001)
			samples.cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(viewport))
			samples.gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(viewport))
		await RenderingServer.frame_post_draw
		if mode == "selected" and OS.get_environment("DREAD_PROBE_CORNER") == "1":
			var picked := false
			for screen: Vector2 in _rule_guides._corners:
				var point: Vector2 = _rule_guides._corners[screen]
				if _rule_guides._on_terrain(point) or not Rect2(Vector2.ZERO,root.size).has_point(screen):
					continue
				var click := InputEventMouseButton.new()
				click.shift_pressed = true
				click.button_index = MOUSE_BUTTON_LEFT
				click.pressed = true
				click.position = screen
				_preview_input(click)
				var mailbox := _directory.path_join("region_corner.json")
				if FileAccess.file_exists(mailbox):
					var result: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(mailbox))
					picked = result.id == seq and Vector2(result.x,result.z) == point
				break
			if not picked or _rule_guides._on_terrain(Vector2(100000,100000)) or _rule_guides._parts[0].outline.is_empty():
				printerr("3D Shift-click, outline or terrain bounds failed")
				quit(1)
				return
			print("3D Shift-click and outline PASS")
		var image := root.get_texture().get_image()
		image.convert(Image.FORMAT_RGBA8)
		if image.save_png(out.path_join(mode+".png")) != OK:
			quit(1)
			return
		images.append(image)
		request.id += 1
	for label: String in samples:
		var times: Array = samples[label]
		times.sort()
		print(label," median p95 p99 max ms ",[times[60],times[113],times[118],times[119]])
	var delta := 0.0
	for y in range(0,root.size.y,8):
		for x in range(0,root.size.x,8):
			var difference: Color = images[0].get_pixel(x,y)-images[2].get_pixel(x,y)
			delta += absf(difference.r)+absf(difference.b)
	if delta < 20.0:
		printerr("No visible overlay ",delta)
		quit(1)
		return
	if OS.get_environment("DREAD_PROBE_MATRIX") == "1":
		if not await _matrix(request.duplicate(true),out):
			quit(1)
			return
		request.id += 50
	_region_draft.compare(true)
	_region_draft.compare(false)
	images.clear()
	var max_queue := 0
	for i in 25:
		_region_draft_id = int(request.id)
		request.exact = false
		if request.inspect.objects:
			request.unified_regions[0].objects[0].conditions[0].value = 10.0 + i
		elif OS.get_environment("DREAD_PROBE_CORNER") == "1":
			request.unified_regions[0].textures[0].influences[0].high = 35.0+i
		else:
			request.unified_regions[0].textures[0].distribution.scale = 10.0 + i
		if not _preview_draft(request.duplicate(true),_region_draft_id).ok:
			quit(1)
			return
		request.id += 1
		await process_frame
		max_queue = maxi(max_queue,_region_draft._pending.size())
	print("25 edits, maximum pending jobs ",max_queue)
	if max_queue > 2:
		quit(1)
		return
	request.exact = true
	_region_draft_id = int(request.id)
	var released := Time.get_ticks_usec()
	if not _preview_draft(request.duplicate(true),_region_draft_id).ok:
		quit(1)
		return
	var settled := false
	for i in 300:
		await process_frame
		var final: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("region_draft_status.json")))
		if final.get("id") == request.id and final.get("exact",false):
			settled = true
			break
	if not settled:
		printerr("No final revision after rapid changes")
		quit(1)
		return
	print("Release to exact ms ",(Time.get_ticks_usec()-released)*0.001)
	request.id += 1
	request.active = false
	request.inspect = {}
	_region_draft_id = int(request.id)
	if not _preview_draft(request,_region_draft_id).ok:
		quit(1)
		return
	for i in 60:
		await process_frame
	if not _region_draft._view_cache.is_empty() or not _region_draft._tinted.is_empty() or not _region_draft._diagnostics.is_empty() or _camera.global_transform != pose:
		printerr("Stale diagnostics after closing preview")
		quit(1)
		return
	var peak := Performance.get_monitor(Performance.MEMORY_STATIC_MAX)
	print("Static bytes initial / peak / after burst and off ",[initial,peak,Performance.get_monitor(Performance.MEMORY_STATIC)])
	print("GPU rule preview PASS ",delta)
	quit()

# Exercise the compiled plan, bridge, status transfer and terrain overlay for
# every registered function. The numeric oracle lives in region_condition_guides.
func _matrix(request: Dictionary,out: String) -> bool:
	var grass := "res://models/vegetation/plants/spinifex_grass/variations/spinifex_grass_compact.tres"
	var row: Dictionary = request.unified_regions[0]
	row.objects_enabled = true
	request.inspect.objects = true
	request.inspect.index = 1
	request.inspect.opacity = 1.0
	request.inspect.pin = []
	var expected := 0
	for descriptor: Dictionary in StreamingWorld.region_condition_catalog():
		var fn: String = descriptor.id
		var distance := fn.begins_with("GetDistance")
		var args := {}
		var high := 20.0 if distance else 1.0
		match fn:
			"GetDistanceToRegionCorner": args = {"corner":[-64,32]}
			"GetDistanceToParent": high = 6.0
			"GetDistanceToObject": args = {"source":"ref","radius":14.0}
			"GetLandscapeTextureWeight": args = {"texture":row.textures[0].material}
			"GetNoiseValue": args = {"scale":20}
			"GetSlope": high = 35.0
		for influence in [false,true]:
			if influence and descriptor.type == "bool":
				continue
			var target := {"asset":grass,"density":75.0,"radius":1.0}
			if fn == "GetDistanceToParent":
				target.parent = 0
				target.parent_radius = 6.0
			if influence:
				target.influences = [{"function":fn,"args":args,"low":0.0,"high":high,"descending":true}]
			else:
				target.conditions = [{"function":fn,"args":args,"op":"<=","value":true if descriptor.type == "bool" else high*0.5}]
			row.objects = [{"asset":grass,"rule_id":"ref","density":50.0,"radius":4.0},target]
			request.id += 1
			request.action = "region_draft"
			_write("request.json",request)
			var confirmed := false
			for i in 200:
				await process_frame
				var reply: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("region_draft_status.json")))
				if reply.get("id") != request.id:
					continue
				for part: Dictionary in reply.get("diagnostics",[]):
					if part.get("guide",{}).get("function") == fn:
						confirmed = true
				if not confirmed:
					printerr("No guide ",fn," ",reply.get("message",""))
				break
			if not confirmed:
				printerr("Guide failed ",fn," ",influence," ",FileAccess.get_file_as_string(_directory.path_join("response.json")).left(300))
				return false
			await process_frame
			await RenderingServer.frame_post_draw
			var capture := root.get_texture().get_image()
			if capture.save_png(out.path_join(fn+("-influence" if influence else "-condition")+".png")) != OK:
				return false
			expected += 1
	print("Rendered guide combinations ",expected)
	return expected == 17
