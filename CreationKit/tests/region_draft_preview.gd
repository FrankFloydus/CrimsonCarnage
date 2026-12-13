extends "region_generation.gd"

# Inherit the disposable two-partition world, manual stroke crossing the edge,
# generation and final game reopen. Only extend the isolated preview process.
const Draft := preload("../bridge/region_draft_preview.gd")

var _preview: Draft
var _messages: Array[String] = []


func _game(verify: bool) -> bool:
	if not await super(verify):
		return false
	if not _kit:
		return true
	var worlds := TerrainCatalog._partitions(current_scene)
	worlds.sort_custom(func(a: StreamingWorld, b: StreamingWorld) -> bool: return a.position.x < b.position.x)
	var terrains: Array[Terrain] = [TerrainCatalog._terrain(worlds[0]), TerrainCatalog._terrain(worlds[1])]
	var manual := _masks(terrains)
	var hashes := _hashes(terrains)
	_preview = Draft.new(_level_path, worlds)
	_preview.status.connect(func(message: String) -> void: _messages.append(message))
	var valid := await _exercise(worlds, terrains)
	_preview.shutdown()
	if _hashes(terrains) != hashes or manual != _masks(terrains):
		printerr("Live region preview modified the published scene, terrain or manual paint.")
		return false
	if not valid:
		printerr("Draft check failed. Status: ", _messages)
		return false
	print("Region draft: superseded jobs, live bindings, refresh, restore and manual paint PASS")
	return true


func _hashes(terrains: Array[Terrain]) -> Dictionary:
	var paths := [_map_path, _level_path]
	var folder := _map_path.get_base_dir().path_join("generated")
	for file in DirAccess.get_files_at(folder):
		paths.append(folder.path_join(file))
	for terrain in terrains:
		paths.append(terrain.storage_path.path_join("heightfield.res"))
	var hashes := {}
	for path: String in paths:
		hashes[path] = FileAccess.get_sha256(path)
	return hashes


func _apply(records: Array, active := true, saved: Variant = null) -> bool:
	var request := {"level": _level_path, "active": active, "unified_regions": records}
	if saved is Array:
		request.saved_regions = saved
	return _preview.configure(JSON.parse_string(JSON.stringify(request)), Vector3(40, 0, 0)).ok


func _settle() -> bool:
	for frame in 300:
		_preview.tick()
		if not _preview._thread.is_started() and _preview._pending.is_empty() and _preview._ready.is_empty() and _preview._rebind.is_empty():
			return true
		await process_frame
	printerr("The draft worker did not settle.")
	return false


func _shader(world: StreamingWorld) -> ShaderMaterial:
	var cell := world.get_node("LiveCells").get_child(0)
	return cell.get_node("Terrain").get_active_material(0) as ShaderMaterial


func _exercise(worlds: Array[StreamingWorld], terrains: Array[Terrain]) -> bool:
	var west := terrains[0].storage_path
	var east := terrains[1].storage_path
	var left := _shader(worlds[0])
	var right := _shader(worlds[1])
	var row := _record()
	var saved := _record()
	saved.areas = [MOVED_ISLAND]
	# Only the island in the east differs, although both partitions have paint.
	var untouched: Texture2DArray = left.get_shader_parameter("terrain_region_weights")
	if not _apply([row], true, [saved]) or not await _settle() or _preview._draft.keys() != [east]:
		printerr("The first edit should upload only the changed partition.")
		return false
	if left.get_shader_parameter("terrain_region_weights") != untouched:
		return false
	row.areas = [MOVED_ISLAND]
	if not _apply([row]) or not await _settle() or not _preview._draft.is_empty():
		printerr("Backtracking should restore the original bake.")
		return false
	row.textures[0].height_min = 0.0
	for width: float in [0.0, 4.0, 0.0]:
		row.textures[0].height_falloff = width
		if not _apply([row]) or not await _settle() or _preview._draft.size() != 2:
			return false
		for key: String in [west, east]:
			var mask: Image = _preview._draft[key].get_meta("weights")[0]
			var seam := PITCH if key == west else 0
			if mask.get_pixel(seam, PITCH >> 1).r8 != (128 if width else 255):
				printerr("Changing only height falloff left a stale draft on ", key)
				return false
	row.textures[0].height_falloff = 1.0
	row.textures[0].edge_softness = 0.75
	for mode in ["outside", "centered"]:
		row.textures[0].height_falloff_mode = mode
		if not _apply([row]) or not await _settle() or _preview._draft.size() != 2:
			return false
		for key: String in [west, east]:
			var mask: Image = _preview._draft[key].get_meta("weights")[0]
			var seam := PITCH if key == west else 0
			if mask.get_pixel(seam, PITCH >> 1).r8 != (128 if mode == "centered" else 255):
				printerr("Changing mode left a stale draft on ", key)
				return false
	row.textures = _record().textures
	row.seed = 51
	# Change the draft in the same frame as the first request.
	if not _apply([row]):
		return false
	row.textures[0].material = _gravel
	if not _apply([row]) or not await _settle() or _preview._draft.size() != 2:
		return false
	var baseline: Dictionary = current_scene.get_node("ClimateRegions").get_meta(Unified.GENERATED)
	for key: String in [west, east]:
		var data := _preview._draft[key] as Resource
		if not data or data.get_meta("materials")[0].resource_path != _gravel:
			return false
		if data.get_meta("weights")[0].get_data() != baseline[key].get_meta("weights")[0].get_data():
			printerr("The preview grid diverged from the matching full-resolution bake.")
			return false
	var child: Dictionary = row.textures[0].duplicate()
	child.parent = 0
	child.material = _sand
	child.density = 50.0
	child.clustering = 15.0
	row.textures.append(child)
	if not _apply([row]) or not await _settle():
		return false
	for part: Dictionary in _preview._parts:
		var field: Dictionary = _preview._fields[part.key]
		var expected := StreamingWorld.generate_region_textures([row], part.bounds, field.heights, field.size, part.resolution)
		var actual: Array = _preview._draft[part.key].get_meta("weights")
		if not expected.ok or expected.weights.size() != 2 or actual.size() != expected.weights.size():
			printerr("Missing the seeded child layer on ", part.key)
			return false
		for i in actual.size():
			if actual[i].get_data() != expected.weights[i].get_data():
				printerr("The region ID or seed diverged from native generation.")
				return false
	row.textures.pop_back()
	if not _apply([row]) or not await _settle():
		return false
	var first := left.get_shader_parameter("terrain_region_weights") as Texture2DArray
	row.name = "Cosmetic edit"
	if not _apply([row]) or not await _settle() or left.get_shader_parameter("terrain_region_weights") != first:
		return false
	_preview.material_saved(_gravel)
	if not await _settle() or left.get_shader_parameter("terrain_region_weights") == first:
		return false
	var updated := _preview.with_material_updates(_preview._draft[west])
	if updated == _preview._draft[west] or _preview.with_material_updates(updated) != updated:
		printerr("A saved Texture Set was not refreshed independently of manual paint.")
		return false
	var second := left.get_shader_parameter("terrain_region_weights") as Texture2DArray
	_preview.terrain_saved()
	if not await _settle() or left.get_shader_parameter("terrain_region_weights") == second:
		return false
	# Moving all coverage east must clear the old western mask.
	row.points = ISLAND
	if not _apply([row]) or not await _settle():
		return false
	if left.get_shader_parameter("terrain_generated_count") != 0 or right.get_shader_parameter("terrain_generated_count") != 1:
		return false
	if not _apply([], false) or not await _settle() or left.get_shader_parameter("terrain_generated_count") != 1:
		return false
	if _preview.configure({"level": "other", "active": false}, Vector3.ZERO).ok:
		return false
	# Publication wins over the queued draft even after a worker finishes.
	if not _apply([row]):
		return false
	for terrain in terrains:
		if not terrain.preview_generated_paint(null):
			return false
	_preview.published({})
	if not await _settle() or right.get_shader_parameter("terrain_generated_count") != 0:
		return false
	if not _apply([row]) or not await _settle() or right.get_shader_parameter("terrain_generated_count") != 1:
		return false
	return _apply([], false) and await _settle() and right.get_shader_parameter("terrain_generated_count") == 0
