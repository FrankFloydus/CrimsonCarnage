extends "region_generation.gd"

# Run with --headless. The normal two-partition fixture owns the level and
# removes it after the GPU and map workers exit. Only captures leave the fixture.
func _worker(step: String, key: String) -> bool:
	if step != "preview":
		return true
	var out := OS.get_environment("DREAD_PROBE_OUTPUT")
	if not out.is_absolute_path() or not DirAccess.dir_exists_absolute(out):
		printerr("Set DREAD_PROBE_OUTPUT to a fresh absolute directory.")
		return false
	var session := ProjectSettings.globalize_path(_map_path.get_base_dir().path_join("preview"))
	if DirAccess.make_dir_absolute(session) != OK:
		return false
	var record := _record()
	record.points = [[-64,-32],[64,-32],[64,32],[-64,32]]
	record.areas = []
	record.textures[0].influences = [{"function":"GetDistanceToRegionBoundary","low":2,"high":25,"descending":true}]
	record.textures[0].distribution = {"mode":"patches","scale":18,"strength":0.55}
	var request := {"id":1,"level":_level_path,"active":true,"unified_regions":[record],"exact":true,
			"inspect":{"region":record.id,"index":0,"objects":false,"term":0,"view":"selected","opacity":0.75,"pin":[-30,15]}}
	if OS.get_environment("DREAD_PROBE_CORNER") == "1":
		record.textures[0].influences = [{"function":"GetDistanceToRegionCorner","args":{"corner":[-64,32]},"low":12,"high":50,"descending":true}]
		# Keep two actual turns outside the playable surface.
		record.points.append_array([[-72,22],[-72,-20]])
		request.inspect.opacity = 1.0
	if OS.get_environment("DREAD_PROBE_DENSE") == "1":
		record.objects_enabled = true
		record.objects = [{"asset":"res://models/vegetation/plants/spinifex_grass/variations/spinifex_grass_compact.tres",
				"radius":0.45,"density":95,"conditions":[{"function":"GetSlope","op":"<=","value":35.0}],
				"distribution":{"mode":"patches","scale":18,"strength":0.5}}]
		request.inspect.objects = true
	var config := FileAccess.open(session.path_join("preview_environment.json"),FileAccess.WRITE)
	config.store_string(JSON.stringify({"cell":{"world_x":-32,"world_z":0},"probe":request}))
	config.close()
	var message := FileAccess.open(session.path_join("request.json"),FileAccess.WRITE)
	message.store_string(JSON.stringify(request))
	message.close()
	var child := OS.create_process(OS.get_executable_path(),["--headless","--path",ProjectSettings.globalize_path("res://"),
			"--script","res://CreationKit/bridge/region_map_worker.gd","--",session,_level_path])
	var status := session.path_join("status.json")
	for attempt in 400:
		if FileAccess.file_exists(status) or not OS.is_process_running(child):
			break
		OS.delay_msec(25)
	var result: Variant = JSON.parse_string(FileAccess.get_file_as_string(status)) if FileAccess.file_exists(status) else null
	var stop := FileAccess.open(session.path_join("stop"),FileAccess.WRITE)
	stop.close()
	for attempt in 100:
		if not OS.is_process_running(child):
			break
		OS.delay_msec(25)
	if OS.is_process_running(child):
		OS.kill(child)
		return false

	if not result is Dictionary or not result.get("exact",false) or result.diagnostics.size() != 2:
		printerr("Standalone map preview failed: ",result)
		return false
	print("Standalone map PASS")
	var output := []
	var code := OS.execute(OS.get_executable_path(),["--path",ProjectSettings.globalize_path("res://"),
			"--resolution","960x540","--rendering-method","forward_plus","--quit-after","1200",
			"--script","res://CreationKit/tests/region_rule_render.gd","--",session,_level_path,"scene"],output,true)
	print("".join(output))
	return code == 0 and not "".join(output).contains("ERROR:") and "".join(output).contains("GPU rule preview PASS")
