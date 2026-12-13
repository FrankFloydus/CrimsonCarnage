extends "smooth_preview_probe.gd"

# Launch the real D3D12 preview in a fresh session with preview_environment.json and
# Frontiera as for smooth_preview_probe.gd. Only request/response files and captures
# go into the session. "saved" reloads the original SHA, it never publishes a draft.
# AUTO_MATERIAL_PROBE_BASELINE=1 exercises the old shader without the draft protocol.
const PROFILES := preload("../bridge/auto_material_store.gd")
const PROFILE := "res://world/auto_materials/desert.tres"
const CONTROLS := ["transition_breakup", "macro_variation", "height_blend"]
const TEXTURES := ["terrain_profile_rules", "terrain_profile_albedo", "terrain_profile_surface"]
const STEPS := 90

var _revision := ""
var _baseline := false
var _source_rules: Image
var _draft := {}
var _original_ids := {}


func _frame_hill() -> bool:
	# Find the actual summit instead of assuming where a saved mountain is.
	var size := _cell_world.get_world_size()
	var corner := _cell_world.to_global(-_cell_world.get_origin_offset())
	var summit := Vector3(0, -INF, 0)
	for z in 100:
		for x in 100:
			var p := corner + Vector3((x + 0.5) * size.x * 0.01, 0, (z + 0.5) * size.y * 0.01)
			p.y = _ground_height(p, -INF)
			if p.y > summit.y:
				summit = p
	if not summit.is_finite():
		return false
	var coarse := summit
	for z in range(-10, 11):
		for x in range(-10, 11):
			var p := coarse + Vector3(x, 0, z) * 0.2
			p.y = _ground_height(p, -INF)
			if p.y > summit.y:
				summit = p
	var centre := summit
	centre.x = clampf(centre.x, corner.x + 14, corner.x + size.x - 14)
	centre.z = clampf(centre.z, corner.z + 10, corner.z + size.y - 10)
	centre.y = _ground_height(centre, summit.y)
	var heights: Array[float] = []
	for z in range(-10, 11):
		for x in range(-14, 15):
			heights.append(_ground_height(centre + Vector3(x, 0, z), centre.y))
	heights.sort()
	# Keep the same sand/rock boundary and metre scale throughout every pair.
	# Suppress slope so even Height Blend has a wide strip of mixed coverage.
	var low := heights[heights.size() / 5]
	var high := heights[heights.size() * 4 / 5]
	var middle := (low + high) * 0.5
	var half_width := clampf((high - low) * 0.63, 1.5, 6.0)
	_draft.merge({"slope_start": 89.0, "slope_end": 90.0, "elevation_enabled": true,
			"elevation_start": middle - half_width, "elevation_end": middle + half_width,
			"pattern_scale": 10.0, "transition_breakup": 0.0, "macro_variation": 0.0, "height_blend": 0.0}, true)
	print("Summit ", summit, " target ", centre, " elevation band ", _draft.elevation_start, "..", _draft.elevation_end)
	_place_scene_camera(centre, 23.0, Vector3.UP)
	return true


func _bindings() -> Dictionary:
	var ids := _grid_state()
	for item in _cell_world.find_children("Terrain", "MeshInstance3D", true, false):
		var tile := item as MeshInstance3D
		var path := str(tile.get_path())
		if not ids.has(path):
			continue
		var mat := tile.get_active_material(0) as ShaderMaterial
		if not mat:
			return {}
		for key: String in TEXTURES:
			var tex := mat.get_shader_parameter(key) as Texture
			if not tex:
				return {}
			ids[path + "/" + key] = tex.get_rid().get_id()
	return ids


func _rules() -> ImageTexture:
	for item in _cell_world.find_children("Terrain", "MeshInstance3D", true, false):
		var tile := item as MeshInstance3D
		if tile.mesh and tile.mesh.get_surface_count():
			var mat := tile.get_active_material(0) as ShaderMaterial
			if mat and mat.get_shader_parameter("terrain_profile_rules") is ImageTexture:
				return mat.get_shader_parameter("terrain_profile_rules") as ImageTexture
	return null


func _request(mode: String, data: Dictionary = {}) -> bool:
	if _baseline:
		# Pre-preview engine only. Preserve all slot indices and unrelated texels.
		var table := _source_rules.duplicate() as Image
		if mode == "draft":
			for row in table.get_height():
				table.set_pixel(0, row, Color(data.slope_start, data.slope_end, data.pattern_scale, data.transition_breakup))
				table.set_pixel(1, row, Color(data.elevation_start, data.elevation_end, 1.0, data.ground_cover_amount))
				var macro := table.get_pixel(5, row)
				macro.a = data.macro_variation
				table.set_pixel(5, row, macro)
				var blend := table.get_pixel(7, row)
				blend.b = data.height_blend
				table.set_pixel(7, row, blend)
		_rules().update(table)
		return true
	var id := _last_request + 1
	var payload := {"id": id, "action": "auto_material", "mode": mode, "path": PROFILE, "revision": _revision}
	if mode == "draft":
		payload.data = data
	_write("request.json", payload)
	_poll()
	var response: Variant = JSON.parse_string(FileAccess.get_file_as_string(_directory.path_join("response.json")))
	if not response is Dictionary or int(response.get("id", -1)) != id or not response.get("ok", false) \
			or not response.get("applied", false):
		_check(false, "Preview failed for %s: %s" % [mode, response])
		return false
	return true


func _picture(label: String = "") -> Image:
	for tick in 5:
		await RenderingServer.frame_post_draw
	var pic := root.get_texture().get_image()
	if pic == null or pic.is_empty():
		_check(false, "Missing D3D12 capture")
		return null
	if not label.is_empty():
		_check(pic.save_png(_directory.path_join(label + ".png")) == OK, "Could not write " + label)
	pic.convert(Image.FORMAT_RGBA8)
	await process_frame
	return pic


func _difference(a: Image, b: Image) -> float:
	# Count pixels with at least two 8-bit levels of change in any RGB channel.
	# Sample every third pixel on both axes at native resolution, ignoring alpha.
	var first := a.get_data()
	var second := b.get_data()
	var changed := 0
	var count := 0
	for y in range(0, a.get_height(), 3):
		for x in range(0, a.get_width(), 3):
			var i := 4 * (y * a.get_width() + x)
			if absi(first[i] - second[i]) >= 2 or absi(first[i + 1] - second[i + 1]) >= 2 \
					or absi(first[i + 2] - second[i + 2]) >= 2:
				changed += 1
			count += 1
	return changed * 100.0 / count


func _clean() -> bool:
	var terrain := _cell_world.get_node("Terrain") as Terrain
	var state := terrain.sculpt_command(&"status")
	var history := _history.status()
	return state.ok and not state.dirty and not state.active and state.history_cursor == 0 \
			and not history.dirty and not history.can_undo and not history.can_redo and _stroke_cursor == 0


func _endpoints() -> void:
	for key: String in CONTROLS:
		var data := _draft.duplicate()
		if not _request("draft", data):
			return
		var off := await _picture(key + "_0")
		var repeat := await _picture()
		data[key] = 1.0
		if not _request("draft", data):
			return
		var full := await _picture(key + "_1")
		if not off or not repeat or not full:
			return
		var noise := _difference(off, repeat)
		var changed := _difference(repeat, full)
		print("%s 0->1 changed=%.4f%% identical_frame=%.4f%%" % [key, changed, noise])
		if not _baseline:
			_check(changed > noise * 2.0 + 0.05, "No visible response to " + key)
		_check(_clean(), "Draft altered terrain or history")
		_check(_bindings() == _original_ids, "Mesh or profile textures replaced by " + key)


func _report(label: String, timings: Array[float]) -> void:
	timings.sort()
	print("%s n=%d p50=%.3f ms p95=%.3f ms max=%.3f ms" % [label, timings.size(),
			timings[ceili(timings.size() * 0.5) - 1], timings[ceili(timings.size() * 0.95) - 1], timings[-1]])


func _stress() -> void:
	var cpu: Array[float] = []
	var frame: Array[float] = []
	var gpu: Array[float] = []
	var data := _draft.duplicate()
	for i in STEPS:
		data[CONTROLS[i % CONTROLS.size()]] = (i + 1.0) / STEPS
		var start := Time.get_ticks_usec()
		if not _request("draft", data):
			return
		var applied := Time.get_ticks_usec()
		await RenderingServer.frame_post_draw
		await process_frame
		cpu.append((applied - start) * 0.001)
		frame.append((Time.get_ticks_usec() - start) * 0.001)
		gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(_view))
		if _bindings() != _original_ids or not _clean():
			_check(false, "Unexpected terrain, mesh or texture changes on update %d" % (i + 1))
			return
	_report("Request including JSON and response", cpu)
	_report("Request to next frame", frame)
	_report("Viewport GPU", gpu)
	print("Stable mesh and profile RIDs across ", STEPS, " updates")


func _exercise() -> void:
	for tick in 45:
		await process_frame
	_baseline = OS.get_environment("AUTO_MATERIAL_PROBE_BASELINE") == "1"
	var driver := RenderingServer.get_current_rendering_driver_name()
	print("Auto Material preview ", driver, " ", root.size, " baseline=", _baseline)
	var profile := PROFILES.load_profile(PROFILE)
	if not profile or not profile.rock_material or not _authoring.prepare_session().ok:
		printerr("Expected Frontiera with a saved Desert profile and editable terrain.")
		quit(2)
		return
	_revision = FileAccess.get_sha256(PROFILE)
	_draft = PROFILES.fields(profile)
	_draft.name = profile.resource_name
	_overlay.hide()
	_cell_world.set_show_cell_grid(false)
	if not _frame_hill():
		printerr("No usable sampled terrain")
		quit(2)
		return
	for tick in 35:
		await process_frame
	# Keep sky, wind, shadows and temporal jitter from masquerading as shader edits.
	if _sky:
		_sky.process_mode = Node.PROCESS_MODE_DISABLED
	root.use_taa = false
	Engine.time_scale = 0.0
	_original_ids = _bindings()
	var rules := _rules()
	if rules == null or _original_ids.is_empty() or not _clean():
		printerr("Missing terrain bindings or dirty initial state ", _original_ids)
		quit(2)
		return
	_source_rules = rules.get_image()
	var regions := _cell_world.get_parent().get_node_or_null("ClimateRegions")
	var areas: Array = regions.get_meta("terrain_auto_regions", []) if regions else []
	if _source_rules == null or _source_rules.get_height() < 1 or not regions \
			or regions.get_meta("terrain_auto_default", null) != profile \
			or not areas.all(func(area: Dictionary) -> bool: return area.profile == profile):
		printerr("Expected Frontiera with Desert as its sole profile.")
		quit(2)
		return
	print("Profile rows ", _source_rules.get_height(), " mesh and texture bindings ", _original_ids.size())
	var original := await _picture()
	var control := await _picture()
	if not original or not control:
		quit(2)
		return
	var noise := _difference(original, control)
	await _endpoints()
	if not _baseline:
		await _stress()
	for mode: String in ["restore", "saved"]:
		if mode == "saved" and (_baseline or not _request("draft", _draft)):
			break
		if not _request(mode):
			break
		var restored := await _picture()
		if not restored:
			break
		var diff := _difference(control, restored)
		print("%s changed=%.4f%% identical_frame=%.4f%%" % [mode, diff, noise])
		_check(diff <= noise * 2.0 + 0.1, "Unexpected rendered result after " + mode)
		_check(_rules().get_image().get_data() == _source_rules.get_data(), "Wrong rules after " + mode)
		_check(_clean(), "Unexpected history after " + mode)
	_check(_revision == FileAccess.get_sha256(PROFILE), "Profile changed on disk")
	print("AUTO MATERIAL PREVIEW ", "FAIL" if _failed else "PASS")
	quit(1 if _failed else 0)
