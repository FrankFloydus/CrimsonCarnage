extends "auto_material_round_trip.gd"

# --headless --path DreadOrigin --script res://CreationKit/tests/region_generation.gd
# Append -- many to verify 300/512 regions and 128 disconnected areas in fresh processes.
# Reuse the cross-partition brush, undo/redo and bake exercise. This fixture uses
# only plain Texture Sets and does not depend on tutorial images or profiles.
const CLIMATE_PATH := PRESETS + "temperate_climate.tres"
const WEATHER_PATH := PRESETS + "snow.tres"
const FOOTPRINT := [[-20, -16], [20, -16], [20, 16], [-20, 16]]
const ISLAND := [[40, -24], [52, -24], [52, -12], [40, -12]]
const MOVED_ISLAND := [[40, 12], [52, 12], [52, 24], [40, 24]]

var _sand: String
var _snow: String
var _storage_root: String
var _kit := false
var _reject_publication := false
var _map_commits := 0


func _test() -> void:
	var args := OS.get_cmdline_user_args()
	if Engine.is_editor_hint() or DisplayServer.get_name() != "headless":
		quit(2)
		return
	var key := "region_gen_" + Crypto.new().generate_random_bytes(12).hex_encode()
	var many := args.size() == 1 and args[0] == "many"
	if not args.is_empty() and not many:
		if args.size() != 2 or args[0] not in ["paint", "generate", "verify", "preview", "many_reopen"] \
				or not RegEx.create_from_string("^region_gen_[a-f0-9]{24}$").search(args[1]):
			quit(2)
			return
		key = args[1]
	_level_path = "res://scenes/levels/" + key + ".tscn"
	_map_path = "res://world/" + key + "/regions.tscn"
	_storage_root = "res://data/landscape/" + key
	_snapshot = _map_path.get_base_dir().path_join(".paint")
	_sand = "res://materials/" + key + "_sand.tres"
	_snow = "res://materials/" + key + "_snow.tres"
	_gravel = "res://materials/" + key + "_gravel.tres"
	var ok := false
	var phase := "round trip" if args.is_empty() else args[0]
	match phase:
		"round trip", "many":
			ok = _fixture(key, many)
		"many_reopen":
			ok = _reopen_many()
		"generate":
			ok = _generate_and_replace()
		_:
			_kit = phase == "preview"
			ok = await _game(phase != "paint")
	print("Region generation ", phase, " ", "PASS" if ok else "FAIL")
	quit(0 if ok else 1)


func _worker(step: String, key: String) -> bool:
	var output: Array = []
	var status := OS.execute(OS.get_executable_path(), [
		"--headless", "--path", ProjectSettings.globalize_path("res://"),
		"--quit-after", "300", "--script", get_script().resource_path, "--", step, key,
	], output, true)
	var transcript := "".join(output)
	print(transcript)
	return status == 0 and transcript.contains("Region generation " + step + " PASS")


func _commit(source: String, target: String, revision: String) -> String:
	if target == _map_path:
		_map_commits += 1
		if _reject_publication:
			return "Simulated failure at the region map commit."
	return super(source, target, revision)


func _fixture(key: String, many := false) -> bool:
	var project := FileAccess.get_sha256("res://project.godot")
	var palette := {_sand: Color.SANDY_BROWN, _snow: Color.ALICE_BLUE, _gravel: Color.SLATE_GRAY}
	var folder := _sand.get_base_dir()
	var own_folder := not DirAccess.dir_exists_absolute(folder)
	if own_folder and DirAccess.make_dir_absolute(folder) != OK:
		return false
	var created: Array[String] = []
	for path: String in palette:
		var surface := StandardMaterial3D.new()
		surface.albedo_color = palette[path]
		surface.resource_name = path.get_file().get_basename().trim_prefix(key + "_").capitalize()
		if FileAccess.file_exists(path) or ResourceSaver.save(surface, path) != OK:
			break
		created.append(path)
	var ok := false
	if created.size() == palette.size():
		var store := WorldspaceStore.new()
		var world := store.create({
			"id": key, "name": "Region generation", "origin_x": -64, "origin_z": -32,
			"cell_size": 64, "region_size": 1, "cells_x": 2, "cells_z": 1,
			"sculpt_resolution": 63, "paint_resolution": PITCH, "material": _sand, "materials": [_gravel],
		}, _publish_level)
		if world.ok:
			# The owner handles cleanup even when a child process fails midway.
			if many:
				ok = _publish_many(key)
			else:
				ok = _worker("paint", key) and _worker("generate", key) and _worker("preview", key) and _worker("verify", key)
			for subscene: String in ["", _map_path]:
				var event := Publication.DIRECTORY.path_join((_level_path + "\n" + subscene).sha256_text() + ".event")
				if FileAccess.file_exists(event) and DirAccess.remove_absolute(event) != OK:
					ok = false
			if DirAccess.remove_absolute(_level_path) != OK:
				ok = false
			# The world folder includes generated/*.res and the brush snapshot.
			for tree: String in [_storage_root, _map_path.get_base_dir()]:
				WorldspaceStore._remove_created_tree(tree)
				if DirAccess.dir_exists_absolute(tree):
					printerr("Cleanup failed ", tree)
					ok = false
		else:
			printerr(world)
	for path in created:
		if DirAccess.remove_absolute(path) != OK:
			ok = false
	if own_folder and DirAccess.remove_absolute(folder) != OK:
		ok = false
	return ok and project == FileAccess.get_sha256("res://project.godot")


# Distribute small non-overlapping areas across both 64 m partitions. Each
# area owns a weather zone. Reusing the two materials isolates region count
# from the separate memory cost of unique texture masks per partition.
func _many_records(count: int) -> Array[Dictionary]:
	var regions: Array[Dictionary] = []
	for i in count:
		var record := _record()
		var x := 4 * (i % 32) - 64
		var z := 4 * (i >> 5) - 32
		record.id = "zone_%d" % i
		record.name = "Zone %d" % i
		record.areas = []
		record.points = [[x, z], [x + 4, z], [x + 4, z + 4], [x, z + 4]]
		record.falloff = 0.0
		record.textures[0].material = _snow if i % 2 == 0 else _gravel
		regions.append(record)
	return regions


func _publish_many(key: String) -> bool:
	for count in [300, 512]:
		var draft := _many_records(count)
		var request := {"action": "region_publish", "level": _level_path,
				"revision": FileAccess.get_sha256(_map_path), "unified_regions": draft}
		var start := Time.get_ticks_msec()
		var saved := _dispatch(JSON.parse_string(JSON.stringify(request)))
		print("Publish ", count, " regions in ", Time.get_ticks_msec() - start, " ms")
		if not saved.ok or saved.get("max_regions") != 512 or saved.unified_regions.size() != count \
				or saved.generated_paths.size() != 2 or not saved.get("generated", false):
			printerr(saved.get("error", "Unexpected number of published regions or masks"))
			return false
		if not _worker("many_reopen", key):
			return false
	var revision := FileAccess.get_sha256(_map_path)
	var overflow := _dispatch({"action": "region_publish", "level": _level_path,
			"revision": revision, "unified_regions": _many_records(513)})
	if overflow.ok or not overflow.error.contains("512") or FileAccess.get_sha256(_map_path) != revision:
		printerr("Publishing above the limit must leave the region map unchanged")
		return false
	return _publish_islands(key)


func _publish_islands(key: String) -> bool:
	var draft := _record()
	draft.areas = []
	draft.falloff = 0.0
	for i in 128:
		var x := 8 * (i % 16) - 63
		var z := 8 * (i >> 4) - 31
		var area := [[x, z], [x + 4, z], [x + 4, z + 4], [x, z + 4]]
		if i == 0:
			draft.points = area
		else:
			draft.areas.append(area)
	var request := {"action": "save", "level": _level_path,
			"revision": FileAccess.get_sha256(_map_path), "unified_regions": [draft]}
	for action: String in ["save", "region_publish"]:
		request.action = action
		if action == "region_publish":
			draft.area_groups = [1, 126, 1]
		var saved := _dispatch(JSON.parse_string(JSON.stringify(request)))
		if not saved.ok or saved.get("max_areas") != 128 or saved.unified_regions[0].areas.size() != 127:
			printerr(saved.get("error", "Expected 128 areas including the primary boundary"))
			return false
		request.revision = saved.revision
	draft.areas.append(FOOTPRINT)
	var overflow := _dispatch(request)
	if overflow.ok or not overflow.error.contains("128") or FileAccess.get_sha256(_map_path) != request.revision:
		printerr("An excess area changed the saved region")
		return false
	draft.areas.pop_back()
	for i in 16:
		draft.textures.append(draft.textures[0].duplicate())
	overflow = _dispatch(request)
	if overflow.ok or not overflow.error.contains("16 Texture Sets") or FileAccess.get_sha256(_map_path) != request.revision:
		printerr("A region still permits only 16 texture rules")
		return false
	return _worker("many_reopen", key)


func _reopen_many() -> bool:
	var start := Time.get_ticks_msec()
	var saved := _request("read")
	if not saved.ok or saved.get("max_regions") != 512 or saved.unified_regions.size() not in [1, 300, 512]:
		printerr(saved.get("error", "Could not reload the large region map"))
		return false
	var count: int = saved.unified_regions.size()
	var label := "128 areas" if count == 1 else "%d regions" % count
	print("Reopen ", label, " in ", Time.get_ticks_msec() - start, " ms")
	start = Time.get_ticks_msec()
	var generated := _request("region_generate", saved.revision)
	print("Regenerate ", label, " in ", Time.get_ticks_msec() - start, " ms")
	if not generated.ok or generated.get("max_regions") != 512 or generated.generated_paths != saved.generated_paths \
			or not Unified.same(generated.unified_regions, saved.unified_regions):
		printerr(generated.get("error", "Regeneration changed the saved regions or their mask hashes"))
		return false
	if count == 1:
		if saved.unified_regions[0].areas.size() != 127 or saved.unified_regions[0].get("area_groups") != [1, 126, 1]:
			return false
		for side in 2:
			var path: String = generated.generated_paths.get(_storage_root.path_join("region_%d_0" % side), "")
			var data := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
			if not data or data.get_meta("weights", []).size() != 1:
				return false
			var mask: Image = data.get_meta("weights")[0]
			for i in 64:
				var x := 16 * (i % 8) + 6
				var z := 16 * (i >> 3) + 6
				if mask.get_pixel(x, z).r8 != 255 or mask.get_pixel(x + 8, z).r8 != 0:
					printerr("Disconnected paint was lost or filled a gap")
					return false
		print("128 disconnected areas retained across both terrain partitions.")
		return true
	for side in 2:
		var path: String = generated.generated_paths.get(_storage_root.path_join("region_%d_0" % side), "")
		var data := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		if not data or data.get_meta("materials", []).size() != 2 or data.get_meta("weights", []).size() != 2:
			return false
		for i in count:
			if ((i >> 4) % 2) != side:
				continue
			var x := 8 * (i % 16) + 4
			var z := 8 * (i >> 5) + 4
			for rule in 2:
				var mask: Image = data.get_meta("weights")[rule]
				var material: BaseMaterial3D = data.get_meta("materials")[rule]
				var expected := 255 if material.resource_path == (_snow if i % 2 == 0 else _gravel) else 0
				if mask.get_pixel(x, z).r8 != expected:
					printerr("Incorrect generated texture in region ", i)
					return false
	return true


func _record() -> Dictionary:
	return {
		"id": "pass", "name": "Snow pass", "color": "#4593be", "enabled": true,
		"points": FOOTPRINT, "areas": [ISLAND], "priority": 2, "falloff": 10.0,
		"climate_enabled": true, "climate": CLIMATE_PATH, "weather": WEATHER_PATH,
		"min_height": -50.0, "max_height": 100.0, "terrain_enabled": true, "seed": 273,
		"textures": [{"material": _snow, "parent": -1, "density": 100.0, "clustering": 0.0,
				"slope_min": 0.0, "slope_max": 90.0, "height_min": -50.0, "height_max": 100.0,
				"slope_falloff": 4.0, "height_falloff": 8.25}],
	}


func _request(action: String, revision := "", move_island := false) -> Dictionary:
	var request := {"action": action, "level": _level_path, "revision": revision}
	if action in ["save", "region_publish"]:
		request.unified_regions = [_record()]
		if move_island:
			request.unified_regions[0].areas = [MOVED_ISLAND]
	# Exercise the exact wire types from Qt, including numeric parent and seed.
	return _dispatch(JSON.parse_string(JSON.stringify(request)))


func _projection(map: Node, island: Array) -> bool:
	var records: Array = map.get_meta(&"_creation_kit_regions", [])
	if records.size() != 1 or map.get_child_count() != 2 or map.has_meta(AUTO_REGIONS):
		return false
	var row: Dictionary = records[0]
	if row.id != "pass" or row.seed != 273 or row.textures.size() != 1 or row.areas.size() != 1 \
			or row.textures[0].get("slope_falloff") != 4.0 or row.textures[0].get("height_falloff") != 8.25 \
			or row.points != _polygon(FOOTPRINT) or row.areas[0] != _polygon(island) \
			or not row.textures[0].material is BaseMaterial3D or row.textures[0].material.resource_path != _snow:
		return false
	for index in 2:
		var zone := map.get_child(index) as DynamicSkyWeatherZone
		if not zone or zone.get_meta(&"_creation_kit_region_owner", "") != row.id \
				or zone.get_meta(&"_creation_kit_region_area", -1) != index \
				or not zone.climate or zone.climate.resource_path != CLIMATE_PATH \
				or not zone.weather or zone.weather.resource_path != WEATHER_PATH \
				or zone.spline_height_range != Vector2(-50, 100) or zone.priority != 2 or zone.falloff != 10.0:
			return false
		var path := zone.spline_path as Path3D
		var footprint := _polygon(FOOTPRINT if index == 0 else island)
		if not path or not path.curve or not path.curve.closed or path.curve.point_count != footprint.size():
			return false
		for i in footprint.size():
			var point := path.curve.get_point_position(i)
			if Vector2(point.x, point.z) != footprint[i]:
				return false
	return true


func _generate_and_replace() -> bool:
	var initial := _request("read")
	if not initial.ok or not initial.texture_sets.any(func(item: Dictionary) -> bool: return item.path == _snow):
		printerr(initial.get("error", "Missing plain Texture Set in the region catalogue"))
		return false
	var saved := _request("save", initial.revision)
	if not saved.ok or saved.revision == initial.revision or not saved.generated_paths.is_empty():
		printerr("Save should write only the region source and weather projections: ", saved.get("error", ""))
		return false
	var scene := ResourceLoader.load(_map_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var map := scene.instantiate()
	var projected := _projection(map, ISLAND)
	map.free()
	if not projected:
		printerr("One region must produce two matching weather zones and retain its plain Texture Set")
		return false
	for action: String in ["save", "region_generate", "region_publish"]:
		if _request(action, initial.revision).ok or FileAccess.get_sha256(_map_path) != saved.revision:
			printerr("A stale revision changed the map during ", action)
			return false
	var original := []
	for run in 2:
		var result := _request("region_generate", saved.revision)
		if not result.ok or not result.get("generated", false) or result.generated_paths.size() != 2:
			printerr("Failed generation ", run + 1, ": ", result.get("error", "missing resources"))
			return false
		saved = _request("read")
		if not saved.ok or saved.revision != result.revision or saved.generated_paths != result.generated_paths \
				or saved.unified_regions.size() != 1 or saved.unified_regions[0].textures[0].material != _snow:
			printerr("Saved generation did not reopen")
			return false
		for column in 2:
			var cell := TerrainCatalog.layers(_level_path, Vector2i(column, 0))
			if not cell.get("ok", false) or not cell.layers.any(func(entry: Dictionary) -> bool:
					return entry.kind == "generated" and entry.path == _snow and entry.x == column):
				printerr("Cell View did not report the generated surface at column ", column, " ", cell)
				return false
		var bytes := _coverage(saved.generated_paths)
		if bytes.size() != 2 or (run == 1 and bytes != original):
			printerr("Invalid or non-repeatable generated masks")
			return false
		original = bytes
		print("Generation ", run + 1, " ", result.get("stats", ""))
	# Save changes the weather footprint immediately, but the old paint stays
	# published until generation replaces only the eastern partition.
	var moved := _request("save", saved.revision, true)
	if not moved.ok or moved.generated_paths != saved.generated_paths or _coverage(moved.generated_paths) != original:
		printerr("Saving an outline changed published paint before generation")
		return false
	var updated := _request("region_generate", moved.revision)
	var west := _storage_root.path_join("region_0_0")
	var east := _storage_root.path_join("region_1_0")
	if not updated.ok or updated.generated_paths.get(west) != saved.generated_paths[west] \
			or updated.generated_paths.get(east) == saved.generated_paths[east] \
			or FileAccess.file_exists(saved.generated_paths[east]) or _coverage(updated.generated_paths, true).size() != 2:
		printerr("Regenerating the island must preserve the western mask and retire the old eastern mask")
		return false
	print("Generation 3 moved the island, retained the western mask and replaced only the eastern mask.")
	return _exercise_publication(updated, original)


func _exercise_publication(saved: Dictionary, original: Array) -> bool:
	var folder := _map_path.get_base_dir().path_join("generated")
	var files := DirAccess.get_files_at(folder)
	var event := Publication.DIRECTORY.path_join((_level_path + "\n" + _map_path).sha256_text() + ".event")
	var marker := FileAccess.get_sha256(event)
	var before := _map_commits
	var draft := _record()
	var request := {"action": "region_publish", "level": _level_path, "revision": saved.revision}
	if _dispatch(request).ok:
		printerr("Publishing without an explicit draft must fail")
		return false
	request.unified_regions = [draft]
	request.action = "region_generate"
	if _dispatch(request).ok:
		printerr("Saved-only generation accepted an unsaved draft")
		return false
	request.action = "region_publish"
	draft.points = []
	if _dispatch(request).ok:
		printerr("Publishing a broken boundary must fail before rasterization")
		return false
	draft.points = FOOTPRINT
	draft.textures[0].slope_min = 91
	if _dispatch(request).ok or _map_commits != before or DirAccess.get_files_at(folder) != files:
		printerr("An invalid draft reached publication or created masks")
		return false
	draft.textures[0].slope_min = 0.0
	for key: String in ["slope_falloff", "height_falloff"]:
		var width: float = draft.textures[0][key]
		for invalid: Variant in [-0.01, INF, NAN, null, "4"]:
			draft.textures[0][key] = invalid
			if _dispatch(request).ok or _map_commits != before or DirAccess.get_files_at(folder) != files:
				printerr("Invalid ", key, " reached publication: ", invalid)
				return false
		draft.textures[0][key] = width
	for key: String in ["slope_falloff_mode", "height_falloff_mode", "edge_softness"]:
		draft.textures[0][key] = 10.1 if key == "edge_softness" else "ambiguous"
		if _dispatch(request).ok or _map_commits != before or DirAccess.get_files_at(folder) != files:
			printerr("Invalid ", key, " reached publication.")
			return false
		draft.textures[0].erase(key)
	_reject_publication = true
	var conflict := _dispatch(request)
	_reject_publication = false
	if conflict.ok or _map_commits != before + 1 or FileAccess.get_sha256(_map_path) != saved.revision \
			or DirAccess.get_files_at(folder) != files or FileAccess.get_sha256(event) != marker \
			or _coverage(saved.generated_paths, true).size() != 2:
		printerr("A failed map commit changed the saved revision, paint or notifications")
		return false
	var result := _request("region_publish", saved.revision)
	if not result.ok or _map_commits != before + 2 or not result.get("generated", false) \
			or result.get("stats", "").is_empty() or not result.has("texture_sets") \
			or FileAccess.get_sha256(event) == marker or result.revision == saved.revision \
			or _coverage(result.generated_paths) != original:
		printerr("Draft and paint must publish in one commit: ", result.get("error", "inconsistent state"))
		return false
	var reopened := _request("read")
	if not reopened.ok or reopened.revision != result.revision or reopened.generated_paths != result.generated_paths \
			or not Unified.same(reopened.unified_regions, result.unified_regions) \
			or _polygon(reopened.unified_regions[0].areas[0]) != _polygon(ISLAND):
		printerr("The combined publication did not reopen")
		return false
	request.revision = result.revision
	draft.textures[0].material = _gravel
	var replaced := _dispatch(JSON.parse_string(JSON.stringify(request)))
	if not replaced.ok or _map_commits != before + 3 or replaced.generated_paths.size() != 2 \
			or replaced.unified_regions[0].textures[0].material != _gravel:
		printerr("Replacing a Texture Set did not publish its new rule")
		return false
	for storage: String in replaced.generated_paths:
		var data := ResourceLoader.load(replaced.generated_paths[storage], "", ResourceLoader.CACHE_MODE_IGNORE)
		var materials: Array = data.get_meta(&"materials", []) if data else []
		if materials.size() != 1 or materials[0].resource_path != _gravel or FileAccess.file_exists(result.generated_paths[storage]):
			printerr("The new material was missing from the generated surface at ", storage)
			return false
	var updated := _request("region_publish", replaced.revision, true)
	if not updated.ok or _map_commits != before + 4 or updated.generated_paths != saved.generated_paths \
			or _coverage(updated.generated_paths, true).size() != 2 or DirAccess.get_files_at(folder) != files:
		printerr("Reapplying the island did not restore just the expected masks")
		return false
	print("Region publication rejected invalid drafts, rolled back a failed commit and replaced both generated materials.")
	return _exercise_groups(updated)


func _exercise_groups(saved: Dictionary) -> bool:
	var draft: Dictionary = saved.unified_regions[0].duplicate(true)
	if draft.has("area_groups"):
		printerr("Legacy boundaries must remain separate by default")
		return false
	var request := {"action": "save", "level": _level_path, "revision": saved.revision, "unified_regions": [draft]}
	draft.area_groups = [1, 1]
	var separate := _dispatch(JSON.parse_string(JSON.stringify(request)))
	if not separate.ok or separate.unified_regions[0].has("area_groups"):
		printerr("Separate outlines should retain the original record format")
		return false
	request.revision = separate.revision
	request.action = "region_publish"
	var commits := _map_commits
	for invalid: Variant in [null, 2, {}, [], [1], [3], [1, 1, 1], [0, 2], [-1, 3], [1.5, 0.5], ["2"], [true, 1], [[2]]]:
		draft.area_groups = invalid
		if _dispatch(request).ok or _map_commits != commits or FileAccess.get_sha256(_map_path) != separate.revision:
			printerr("An invalid area grouping reached publication: ", invalid)
			return false
	draft.area_groups = [2]
	var current := separate
	for action: String in ["save", "rename_cell", "region_publish", "region_generate", "read"]:
		var next := {"action": action, "level": _level_path, "revision": current.revision}
		if action in ["save", "region_publish"]:
			next.unified_regions = [draft]
		elif action == "rename_cell":
			next.merge({"x": 0, "z": 0, "name": "West Pass"})
		current = _dispatch(JSON.parse_string(JSON.stringify(next)))
		if not current.ok or current.unified_regions[0].get("area_groups") != [2] \
				or current.generated_paths != saved.generated_paths \
				or (action != "save" and current.cell_names != [{"x": 0, "z": 0, "name": "West Pass"}]):
			printerr("Grouped islands, texture masks or named cells changed during ", action, ": ", current.get("error", ""))
			return false
	print("Area groups survived save, rename, publication and regeneration. Invalid group counts were rejected.")
	return _exercise_falloff(current)


func _exercise_falloff(saved: Dictionary) -> bool:
	var row: Dictionary = saved.unified_regions[0].duplicate(true)
	var child: Dictionary = row.textures[0].duplicate()
	child.merge({"parent": 0, "material": _gravel, "height_min": 0.0, "height_falloff": 4.0}, true)
	child.merge({"slope_falloff_mode": "outside", "height_falloff_mode": "centered", "edge_softness": 0.75,
			"conditions": [{"function": "GetTerrainHeight", "args": {}, "op": "<=", "value": 2.0,
					"falloff": 0.5, "falloff_mode": "inside", "enabled": true, "not": false}]}, true)
	row.textures.append(child)
	var request := {"action": "region_publish", "level": _level_path, "revision": saved.revision, "unified_regions": [row]}
	var result := _dispatch(request)
	var reopened := _request("read")
	if not result.ok or not reopened.ok or reopened.revision != result.revision \
			or not Unified.same(reopened.unified_regions, [row]):
		printerr("Texture falloff did not survive publication and reopen.")
		return false
	for index in 2:
		var storage := _storage_root.path_join("region_%d_0" % index)
		var data := ResourceLoader.load(reopened.generated_paths[storage], "", ResourceLoader.CACHE_MODE_IGNORE)
		var weights: Array = data.get_meta(&"weights", [])
		var seam := PITCH if index == 0 else 0
		if weights.size() != 2 or weights[0].get_pixel(seam, PITCH >> 1).r8 != 127 \
				or weights[1].get_pixel(seam, PITCH >> 1).r8 != 128:
			printerr("Falloff failed to split the available weight at the seam in ", storage)
			return false
	request.revision = reopened.revision
	request.unified_regions = saved.unified_regions
	var restored := _dispatch(request)
	return restored.ok and restored.generated_paths == saved.generated_paths


func _coverage(paths: Dictionary, moved := false) -> Array:
	var images: Array[Image] = []
	for index in 2:
		var storage := _storage_root.path_join("region_%d_0" % index)
		var path: String = paths.get(storage, "")
		if path.get_base_dir() != _map_path.get_base_dir().path_join("generated") or path.get_extension() != "res":
			return []
		var data := ResourceLoader.load(path, "", ResourceLoader.CACHE_MODE_IGNORE)
		if not data:
			return []
		var layers: Array = data.get_meta(&"materials", [])
		var masks: Array = data.get_meta(&"weights", [])
		var uv: Vector4 = data.get_meta(&"uv", Vector4.ZERO)
		if layers.size() != 1 or masks.size() != 1 or not layers[0] is BaseMaterial3D \
				or layers[0].resource_path != _snow or not uv.is_equal_approx(Vector4(2, 2, 0.5, 0.5) / (PITCH + 1)):
			return []
		var mask := masks[0] as Image
		if not mask or mask.get_format() != Image.FORMAT_R8 or mask.get_size() != Vector2i.ONE * (PITCH + 1):
			return []
		images.append(mask)
		# Both sides are solid at the seam, taper out over 10 m, and are clear beyond.
		for distance: int in [0, 15, 25, 32]:
			var x := PITCH - 2 * distance if index == 0 else 2 * distance
			var value := mask.get_pixel(x, PITCH >> 1).r8
			var expected := 255 if distance <= 20 else (128 if distance == 25 else 0)
			if absi(value - expected) > 1:
				printerr("Wrong coverage at ", distance, " m from seam: ", value, " expected ", expected)
				return []
	for z in PITCH + 1:
		if images[0].get_pixel(PITCH, z).r8 != images[1].get_pixel(0, z).r8:
			printerr("Generated seam mismatch at ", z)
			return []
	var row := 100 if moved else 28
	if images[1].get_pixel(92, row).r8 != 255 or images[0].get_pixel(36, row).r8 != 0 \
			or images[1].get_pixel(92, PITCH - row).r8 != 0:
		printerr("The additional island should cover only the right partition")
		return []
	return [images[0].get_data(), images[1].get_data()]


func _game(verify: bool) -> bool:
	if _kit:
		var packed := ResourceLoader.load(_level_path, "PackedScene") as PackedScene
		var level := packed.instantiate()
		for world in TerrainCatalog._partitions(level):
			world.set_meta(&"creation_kit_preview", true)
		root.add_child(level)
		current_scene = level
	else:
		if change_scene_to_file(_level_path) != OK:
			return false
		await scene_changed
	current_scene.get_node("Player").set_physics_process(false)
	var worlds := TerrainCatalog._partitions(current_scene)
	worlds.sort_custom(func(a: StreamingWorld, b: StreamingWorld) -> bool: return a.position.x < b.position.x)
	if worlds.size() != 2:
		return false
	for tick in 90:
		await physics_frame
		if tick >= 5 and worlds.all(func(world: StreamingWorld) -> bool: return world.get_diagnostics().active_cells == 1):
			break
	var terrains: Array[Terrain] = [TerrainCatalog._terrain(worlds[0]), TerrainCatalog._terrain(worlds[1])]
	if not verify:
		return _paint(worlds[0], terrains)
	var map := current_scene.get_node("ClimateRegions")
	var generated: Dictionary = map.get_meta(&"terrain_generated_paint", {})
	var file := FileAccess.open(_snapshot, FileAccess.READ)
	if not file or generated.size() != 2 or not _projection(map, MOVED_ISLAND) \
			or map.get_meta(Unified.RECORDS)[0].get("area_groups") != [2]:
		return false
	var expected: Array = file.get_var()
	for index in 2:
		var terrain := terrains[index]
		var data := generated.get(terrain.storage_path) as Resource
		if not data or terrain.get_paint_target_material(TARGET) != load(_gravel) \
				or not _live_paint(worlds[index], data, expected[index]):
			printerr("Missing generated or manual paint on ", terrain.storage_path)
			return false
		if not terrain.open_sculpt_session(current_scene, FileAccess.get_sha256(_level_path)).ok:
			return false
	return _masks(terrains) == expected


func _live_paint(world: StreamingWorld, data: Resource, manual: PackedByteArray) -> bool:
	var cells := world.get_node_or_null("LiveCells")
	if not cells or cells.get_child_count() != 1:
		return false
	var tile := cells.get_child(0).get_node_or_null("Terrain") as MeshInstance3D
	var shader := tile.get_active_material(0) as ShaderMaterial if tile else null
	if not shader or shader.get_shader_parameter("terrain_generated_count") != 1:
		return false
	if _kit:
		var terrain := TerrainCatalog._terrain(world)
		if not terrain.call("preview_generated_paint", null) or shader.get_shader_parameter("terrain_generated_count") != 0 \
				or not terrain.call("preview_generated_paint", data) or shader.get_shader_parameter("terrain_generated_count") != 1:
			printerr("Live generated paint did not detach and rebind on ", world.name)
			return false
	if shader.get_shader_parameter("terrain_profile_count") != 0 \
			or shader.get_shader_parameter("terrain_region_count") != 0 \
			or shader.get_shader_parameter("terrain_auto_enabled") or not shader.get_shader_parameter("fine_paint_enabled"):
		return false
	var weights := shader.get_shader_parameter("terrain_region_weights") as Texture2DArray
	var uv: Vector4 = shader.get_shader_parameter("terrain_region_uv")
	if not weights or weights.get_layers() != 1 or weights.get_format() != Image.FORMAT_R8 \
			or weights.get_width() != PITCH + 1 or weights.get_height() != PITCH + 1 \
			or not uv.is_equal_approx(data.get_meta(&"uv")):
		return false
	# Headless rendering cannot always read back array textures. The external
	# resource and the baked mesh still expose both masks on the CPU.
	var image := weights.get_layer_data(0)
	if image and image.get_data() != data.get_meta(&"weights")[0].get_data():
		return false
	var fine := tile.mesh.get_meta(&"terrain_fine_paint_mask", null) as Image
	if not fine or fine.get_size() != Vector2i.ONE * (PITCH + 3):
		return false
	var crop := fine.get_region(Rect2i(1, 1, PITCH + 1, PITCH + 1))
	crop.convert(Image.FORMAT_R8)
	return crop.get_data() == manual
