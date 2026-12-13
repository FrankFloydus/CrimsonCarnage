extends "region_draft_preview.gd"

const PALM := "res://models/vegetation/trees/coconut_palm/variations/coconut_palm_tall_crown.tres"


func _visible(world: StreamingWorld) -> bool:
	var tile := world.get_node("LiveCells").get_child(0)
	var group := tile.get_node_or_null("GeneratedObjects")
	return group and not group.find_children("*", "MultiMeshInstance3D", true, false).is_empty()


func _check_fallback(worlds: Array[StreamingWorld], west: String, east: String, row: Dictionary) -> bool:
	# Inject a failed footprint pass, independent of the current rasterizer's
	# work limit. Exercise real source masks, placements and renderer updates.
	var clean: Dictionary = _preview._source_masks[west].result
	var original: Image = clean.weights[0]
	var stamped: Resource = _preview._draft[west]
	var objects: Resource = _preview._object_draft[west]
	var moved: Dictionary = objects.get_meta(&"object_batches").duplicate(true)
	var pose: Transform3D = moved[PALM][0]
	pose.origin.x -= 0.125
	moved[PALM][0] = pose
	var rows: Array = _preview._bound_rows[west].duplicate(true)
	rows[0].objects[0].ground_radius = 64.0
	var job := {"part": {"key": west}, "rows": rows, "paint": stamped}
	Draft._finish_generation(job, clean, {"ok": false, "error": "Synthetic stamp error.",
			"stamp_failed": true, "batches": moved}, false, true)
	if not job.has("data") or not job.data or job.data.has_meta(&"underpaint") \
			or job.data.get_meta(&"weights")[0] != original or job.data.get_meta(&"weights").size() != 1:
		printerr("A failed footprint pass must use the unstamped landscape.")
		return false
	# A fatal error on a second partition must also undo partial presentation
	# on the first, without switching the entire world to the published bake.
	var neighbor := {"part": {"key": east}, "error": "Synthetic placement error."}
	_preview._pending.append(neighbor)
	_preview._apply_part(job)
	_preview._apply_part(_preview._pending.pop_front())
	if not await _settle() or _preview.last_status.ok or _preview.last_status.restored \
			or _preview.last_status.objects_updated or _preview._draft[west] != stamped \
			or _preview._renderer._partitions[west].data != objects or _preview._source_masks[west].result.weights[0] != original:
		printerr("A failed neighboring partition lost the last working preview or its source cache.")
		return false
	_preview._apply_part(job)
	var shown: Resource = _preview._renderer._partitions[west].data
	if _preview.last_status.ok or _preview.last_status.restored or not _preview.last_status.objects_updated \
			or not _messages.back().contains("Synthetic stamp error.") or not _visible(worlds[0]) \
			or _shader(worlds[0]).get_shader_parameter("terrain_generated_count") != 1 \
			or shown.get_meta(&"object_batches")[PALM][0] != pose:
		printerr("Failed to display the new object positions with the clean landscape.")
		return false
	var invalid := row.duplicate(true)
	invalid.objects[0].density = 101.0
	if not _apply([invalid]) or not await _settle() or _preview.last_status.ok or _preview.last_status.restored \
			or _preview.last_status.objects_updated or _preview._draft[west] != job.data \
			or _preview._renderer._partitions[west].data != shown or _preview._source_masks[west].result.weights[0] != original:
		printerr("An invalid draft replaced the last working preview or its source cache.")
		return false
	if not _apply([row]) or not await _settle() or not _preview.last_status.ok or _preview.last_status.objects_updated \
			or _preview._source_masks[west].result.weights[0] != original \
			or _shader(worlds[0]).get_shader_parameter("terrain_generated_count") != 2:
		printerr("A valid follow-up edit did not recover the stamped preview.")
		return false
	return true


func _exercise(worlds: Array[StreamingWorld], terrains: Array[Terrain]) -> bool:
	var west := terrains[0].storage_path
	var east := terrains[1].storage_path
	var saved := _record()
	saved.areas = [MOVED_ISLAND]
	var row := saved.duplicate(true)
	row.objects_enabled = true
	row.objects = [{"asset": PALM, "radius": 2.0, "density": 100.0, "surface": _snow}]
	var original: Texture2DArray = _shader(worlds[0]).get_shader_parameter("terrain_region_weights")
	if not _apply([row], true, [saved]) or not await _settle() or not worlds.all(_visible):
		printerr("No live objects over the saved terrain.")
		return false
	if original != _shader(worlds[0]).get_shader_parameter("terrain_region_weights"):
		printerr("Object-only edits should not replace the landscape masks.")
		return false
	var baseline := _preview._object_draft.duplicate()
	var rules := row.duplicate(true)
	rules.objects[0].conditions = [{"function":"GetSlope","op":"<=","value":90.0}]
	rules.objects[0].distribution = {"mode":"patches","scale":18,"strength":0.5}
	var probe := {"level":_level_path,"active":true,"unified_regions":[rules],"exact":true,
			"inspect":{"region":rules.id,"objects":true,"index":0,"term":0,"view":"selected"}}
	for objects in [true,false]:
		probe.inspect.objects = objects
		var start := Time.get_ticks_msec()
		if not _preview.configure(probe,Vector3.ZERO).ok or not await _settle() or not _preview.last_status.ok or not _preview.last_status.get("exact",false) or _preview.last_status.diagnostics.size() != 2:
			printerr("Missing diagnostic: ",_preview.last_status.get("message",""))
			return false
		print("Full quality probe objects=",objects," ",Time.get_ticks_msec()-start," ms")
	if not _apply([row]) or not await _settle():
		return false
	for key: String in [west, east]:
		if not Unified.valid_object_resource(baseline[key]):
			return false
	# A filter with no coverage should remove every instance and tell the author.
	row.objects[0].surface = _sand
	if not _apply([row]) or not await _settle() or worlds.any(_visible) or not _messages.back().contains("0 generated objects"):
		return false
	row.objects[0].surface = ""
	row.objects[0].ground = _gravel
	if not _apply([row]) or not await _settle() or not worlds.all(_visible):
		return false
	if _shader(worlds[0]).get_shader_parameter("terrain_generated_count") != 2:
		return false
	var stamped: Texture2DArray = _shader(worlds[0]).get_shader_parameter("terrain_region_weights")
	var before := _preview._source_masks[west].result.weights[0] as Image
	row.objects.append({"asset": PALM, "parent": 0, "radius": 1.5, "density": 40.0})
	if not _apply([row]) or not await _settle():
		return false
	if _preview._source_masks[west].result.weights[0] != before or _shader(worlds[0]).get_shader_parameter("terrain_region_weights") != stamped:
		printerr("An unstamped child invalidated the parent's source or uploaded textures.")
		return false
	if not await _check_fallback(worlds, west, east, row):
		return false
	row.objects.pop_back()
	row.terrain_enabled = false
	row.objects[0].ground = ""
	if not _apply([row]) or not await _settle() or not worlds.all(_visible):
		return false
	if _shader(worlds[0]).get_shader_parameter("terrain_generated_count") != 0:
		return false
	if not _apply([], false) or not await _settle() or worlds.any(_visible) or _preview._mask_bytes != 0 \
			or not _preview.last_status.ok or not _preview.last_status.restored:
		return false
	# Simulate a save while an obsolete request is still in flight.
	if not _apply([row]):
		return false
	var map := current_scene.get_node("ClimateRegions")
	var paths := Unified.generated_paths(_level_path, map.get_meta(Unified.GENERATED))
	_preview.published(paths.paths, {}, baseline)
	if not await _settle() or not worlds.all(_visible):
		return false
	if not _apply([]) or not await _settle() or worlds.any(_visible):
		return false
	if not _apply([], false) or not await _settle() or not worlds.all(_visible):
		return false
	for key: String in [west, east]:
		if _preview._renderer._partitions[key].data != baseline[key]:
			return false
	_preview.published(paths.paths)
	if worlds.any(_visible):
		return false
	print("Object preview: filters, mask reuse, footprints, stamp fallback, failed neighbor rollback, object-only regions, save, supersession, discard PASS")
	return true
