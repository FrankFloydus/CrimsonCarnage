extends "region_draft_preview.gd"

const PALM := "res://models/vegetation/trees/coconut_palm/variations/coconut_palm_tall_crown.tres"


func _visible(world: StreamingWorld) -> bool:
	var tile := world.get_node("LiveCells").get_child(0)
	var group := tile.get_node_or_null("GeneratedObjects")
	return group and not group.find_children("*", "MultiMeshInstance3D", true, false).is_empty()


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
	row.objects.pop_back()
	row.terrain_enabled = false
	row.objects[0].ground = ""
	if not _apply([row]) or not await _settle() or not worlds.all(_visible):
		return false
	if _shader(worlds[0]).get_shader_parameter("terrain_generated_count") != 0:
		return false
	if not _apply([], false) or not await _settle() or worlds.any(_visible) or _preview._mask_bytes != 0:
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
	print("Object preview: filters, mask reuse, footprints, object-only regions, save, supersession, discard PASS")
	return true
