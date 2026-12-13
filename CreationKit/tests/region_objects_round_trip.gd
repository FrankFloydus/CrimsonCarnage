extends "region_generation.gd"

# --headless --path DreadOrigin --script res://CreationKit/tests/region_objects_round_trip.gd
# The base fixture owns the disposable world and launches one process per step.
# Paint leaves a manual brush stroke and a manually placed copy of the same rock.
# Generate publishes both channels, then objects alone. Preview boots the real
# level, regenerates and clears it. Verify boots it again after removal.
const Draft := preload("../bridge/region_draft_preview.gd")
const Models := preload("../bridge/published_models.gd")
const Placements := preload("../bridge/world_object_store.gd")
const MANUAL := Transform3D(Basis.IDENTITY, Vector3(-5, 0, 3))
const OBJECTS := &"terrain_generated_objects"
const TRUNK := Transform3D(Basis.IDENTITY, Vector3.UP)
const TRUNK_COLLIDER := Transform3D(Basis.IDENTITY, Vector3(0, 1.075, 0))

var _rock: String
var _pebble: String
var _palm: String
var _manual_hash: String


func _model_root() -> String:
	# Override the model catalogue for this process only, never project.godot.
	var folder := _map_path.get_base_dir().path_join("models")
	ProjectSettings.set_setting(Models.MODEL_ROOT_SETTING, folder)
	_rock = folder.path_join("rock.tscn")
	_pebble = folder.path_join("pebble.tres")
	_palm = folder.path_join("palm.tres")
	return folder


func _embedded_palm() -> bool:
	# A published tree stores the entire scene inside its FoliageType .tres.
	# Both the region rules and the generated batches refer to this same asset.
	var tree := Node3D.new()
	tree.name = "Embedded Palm"
	var trunk := MeshInstance3D.new()
	trunk.name = "Trunk"
	trunk.mesh = CylinderMesh.new()
	trunk.transform = TRUNK
	tree.add_child(trunk)
	trunk.owner = tree
	var scene := PackedScene.new()
	var packed := scene.pack(tree)
	tree.free()
	if packed != OK:
		return false
	var palm := FoliageType.new()
	palm.source = scene
	palm.collision_radius = 0.32
	palm.collision_height = 2.15
	return ResourceSaver.save(palm, _palm) == OK


func _manual_fixture() -> bool:
	if DirAccess.make_dir_absolute(_model_root()) != OK or not _embedded_palm():
		return false
	var rock := MeshInstance3D.new()
	rock.name = "Rock"
	rock.mesh = BoxMesh.new()
	rock.mesh.material = StandardMaterial3D.new()
	var body := StaticBody3D.new()
	rock.add_child(body)
	body.owner = rock
	var shape := CollisionShape3D.new()
	shape.shape = BoxShape3D.new()
	body.add_child(shape)
	shape.owner = rock
	var scene := PackedScene.new()
	var packed := scene.pack(rock)
	rock.free()
	if packed != OK or ResourceSaver.save(scene, _rock) != OK or ResourceSaver.save(SphereMesh.new(), _pebble) != OK:
		return false
	var level := (load(_level_path) as PackedScene).instantiate() as Node3D
	var objects := Placements.new(level)
	var error := objects.save({"ManualRock": {"asset": _rock, "transform": MANUAL}})
	level.free()
	if not error.is_empty():
		printerr(error)
	return error.is_empty()


func _worker(step: String, key: String) -> bool:
	var path := _map_path.get_base_dir().path_join("world_objects.tscn")
	if step == "paint":
		var ok := _manual_fixture()
		var marker := Publication.DIRECTORY.path_join((_level_path + "\n" + path).sha256_text() + ".event")
		if FileAccess.file_exists(marker) and DirAccess.remove_absolute(marker) != OK:
			return false
		_manual_hash = FileAccess.get_sha256(path)
		if not ok or _manual_hash.is_empty():
			return false
	# Keep child logs in the disposable fixture, away from the user's game log.
	var log := ProjectSettings.globalize_path(_map_path.get_base_dir().path_join("." + step + ".log"))
	var output: Array = []
	var args := PackedStringArray(["--headless", "--path", ProjectSettings.globalize_path("res://"), "--log-file", log])
	if step == "generate" and OS.get_environment("DREAD_TEST_EDITOR_PUBLICATION") == "1":
		# Use the actual editor main loop. The editor runs generation in a
		# separate worker while this fixture's original level is open.
		args.append_array(["--editor", "--quit-after", "2400", "res://CreationKit/tests/editor_publication.tscn", "--", key])
	else:
		args.append_array(["--quit-after", "300", "--script", get_script().resource_path, "--", step, key])
	var status := OS.execute(OS.get_executable_path(), args, output, true)
	var transcript := "".join(output)
	print(transcript)
	var passed := status == 0 and transcript.contains("Region generation " + step + " PASS") \
			and not transcript.contains("ERROR:")
	if step == "generate" and OS.get_environment("DREAD_TEST_EDITOR_PUBLICATION") == "1":
		passed = passed and transcript.contains("Editor publication PASS")
	if FileAccess.get_sha256(path) != _manual_hash:
		printerr("Changed manual placements during ", step)
		return false
	return passed


func _draft(textured: bool) -> Dictionary:
	var record := _record()
	record.points = [[-56.0, -24.0], [56.0, -24.0], [56.0, 24.0], [-56.0, 24.0]]
	record.areas = []
	record.falloff = 0.0
	record.objects_enabled = true
	var rock := {
		"asset": _rock, "parent": -1, "surface": _snow if textured else "",
		"ground": _gravel if textured else "", "ground_radius": 1.0,
		"radius": 4.0, "parent_radius": 6.0, "density": 70.0, "clustering": 0.0,
		"slope_min": 0.0, "slope_max": 90.0, "height_min": -1000000.0, "height_max": 1000000.0,
		"align": false, "yaw": 180.0, "scale_variance": 15.0, "sink": 0.0,
		"sink_variance": 0.0, "enabled": true,
	}
	var pebble := rock.merged({"asset": _pebble, "parent": 0, "radius": 1.0, "ground": ""}, true)
	var palm := rock.merged({"asset": _palm, "radius": 2.0, "ground": ""}, true)
	rock.directional_material = {"texture_set": _snow, "profile": "snow", "coverage": 0.75, "variation": 0.0}
	rock.rule_id = "rock"
	rock.conditions = [{"group":"any","not":true,"items":[{"function":"GetSlope","op":">","value":89.0},{"function":"GetTerrainHeight","op":">","value":200.0,"falloff":0.5,"falloff_mode":"inside"}]}]
	rock.conditions.append({"function":"GetDistanceToRegionCorner","args":{"corner":[-56.0,-24.0]},"op":"<=","value":140.0})
	palm.influences = [{"function":"GetDistanceToRegionCorner","args":{"corner":[56.0,24.0]},"low":0.0,"high":100.0,"descending":true,"strength":0.05}]
	pebble.conditions = [{"function":"GetDistanceToParent","op":"<=","value":6.0}]
	pebble.influences = [{"function":"GetDistanceToObject","args":{"source":"rock","radius":12.0},"low":2.0,"high":10.0,"descending":true,"strength":0.5}]
	palm.distribution = {"mode":"patches","scale":18.0,"strength":0.45,"irregularity":0.5}
	if textured:
		rock.conditions.append({"function":"GetLandscapeTextureWeight","args":{"texture":_snow},"op":">","value":0.0})
		record.textures[0].conditions = [{"function":"GetSlope","op":"<=","value":90.0,"falloff":4.0,"falloff_mode":"outside"}]
	record.objects = [rock, pebble, palm]
	if not textured:
		record.seed += 1
		record.terrain_enabled = false
		record.textures = []
		record.climate_enabled = false
	return record


func _write_regions(revision: String, rows: Array, action := "region_publish") -> Dictionary:
	var request := {"action": action, "level": _level_path, "revision": revision, "unified_regions": rows}
	return _dispatch(JSON.parse_string(JSON.stringify(request)))


func _batches(paths: Dictionary) -> Dictionary:
	var result := {}
	for side in 2:
		var storage := _storage_root.path_join("region_%d_0" % side)
		var path: String = paths.get(storage, "")
		if path.get_base_dir() != _map_path.get_base_dir().path_join("generated") or not FileAccess.file_exists(path):
			return {}
		var data := ResourceLoader.load(path, "Resource", ResourceLoader.CACHE_MODE_IGNORE)
		if not data:
			return {}
		var batches: Dictionary = data.get_meta(&"object_batches", {})
		var assets: Dictionary = data.get_meta(&"object_assets", {})
		var coatings: Dictionary = data.get_meta(&"object_coatings", {})
		if coatings.keys() != [_rock] or coatings[_rock].size() != 1 or coatings[_rock][0].start != 0 \
				or coatings[_rock][0].count != batches[_rock].size() or coatings[_rock][0].settings.texture_set != _snow:
			printerr("Directional finish was dropped or assigned to another rule.")
			return {}
		var bounds := Rect2(-64 + side * 64, -32, 64, 64)
		for asset: String in [_rock, _pebble, _palm]:
			if not assets.get(asset) is Resource or assets[asset].resource_path != asset or batches.get(asset, []).is_empty():
				return {}
			for pose: Transform3D in batches[asset]:
				if not pose.is_finite() or not bounds.has_point(Vector2(pose.origin.x, pose.origin.z)) \
						or absf(pose.origin.x) > 56 or absf(pose.origin.z) > 24:
					return {}
		var palm := assets[_palm] as FoliageType
		if not palm or not palm.source is PackedScene or not palm.source.is_built_in():
			printerr("The foliage batch lost its embedded scene.")
			return {}
		result[storage] = batches
	var parents := []
	for batches: Dictionary in result.values():
		parents.append_array(batches[_rock])
	for batches: Dictionary in result.values():
		for child: Transform3D in batches[_pebble]:
			if not parents.any(func(parent: Transform3D) -> bool:
					return Vector2(parent.origin.x,parent.origin.z).distance_to(Vector2(child.origin.x,child.origin.z)) <= 6.0001):
				printerr("A generated pebble lies outside every parent's radius.")
				return {}
	return result


func _mixed_coverage(mixed: Dictionary) -> bool:
	var batches := _batches(mixed.generated_object_paths)
	if batches.size() != 2 or mixed.generated_paths.size() != 2:
		return false
	for side in 2:
		var storage := _storage_root.path_join("region_%d_0" % side)
		var paint := ResourceLoader.load(mixed.generated_paths[storage], "Resource", ResourceLoader.CACHE_MODE_IGNORE)
		var materials: Array = paint.get_meta(&"materials", [])
		var weights: Array = paint.get_meta(&"weights", [])
		var origin := Vector2(-64 + 64 * side, -32)
		if materials.size() != 2 or weights.size() != 2:
			return false
		for i in 2:
			if materials[i].resource_path not in [_snow, _gravel]:
				return false
			var mask: Image = weights[i]
			if mask.get_pixel(64, 64).r8 == 0 and materials[i].resource_path == _snow:
				return false
			if materials[i].resource_path == _gravel:
				for rock: Transform3D in batches[storage][_rock]:
					var pixel := ((Vector2(rock.origin.x, rock.origin.z) - origin) * (PITCH / 64.0)).round()
					# Footprints intentionally fade to zero on the shared seam.
					# Check the nearest writable texel, including for rocks < 0.25 m away.
					pixel.x = clampf(pixel.x, 1, PITCH - 1)
					if mask.get_pixelv(Vector2i(pixel)).r8 == 0:
						printerr("No generated ground texture beneath a rock at ", rock.origin)
						return false
	return true


func _compare_draft(rows: Array, published: Dictionary) -> bool:
	var scene := (load(_level_path) as PackedScene).instantiate()
	var worlds := TerrainCatalog._partitions(scene)
	worlds.reverse()
	var session := Draft.new(_level_path,worlds)
	session.map_only = true
	var proposed := Draft._project(rows)
	var group := []
	if proposed.ok:
		for part in session._parts:
			group.append({"token":session._token,"joint":true,"rows":Draft._rows_for(proposed.inputs,part.bounds),
				"part":part,"field":{},"previous":null,"source_masks":{},"paint":null,"exact":true})
	var job := {"group":group}
	Draft._generate(job,session._parts)
	var ok := not job.has("error") and group.size() == 2
	if ok:
		for member: Dictionary in group:
			var key: String = member.part.key
			var masks := ResourceLoader.load(published.generated_paths[key],"Resource",ResourceLoader.CACHE_MODE_IGNORE)
			var objects := ResourceLoader.load(published.generated_object_paths[key],"Resource",ResourceLoader.CACHE_MODE_IGNORE)
			if not RegionGeneration.same_paint(masks,member.result) or objects.get_meta("object_batches") != member.placed.batches \
					or not Unified.same(objects.get_meta("object_coatings"), member.placed.coatings):
				ok = false
				break
	session.shutdown()
	scene.free()
	if ok:
		print("Full Quality PASS: identical R8, underpaint and transforms with reversed partition order")
	else:
		printerr(job.get("error","Full Quality draft differs from publication"))
	return ok


func _generate_and_replace() -> bool:
	_model_root()
	var initial := _request("read")
	if not initial.ok or initial.get("object_assets", []).size() != 3:
		printerr(initial.get("error", "Expected three temporary models in the region catalogue."))
		return false
	var draft := _draft(true)
	var invalid := draft.duplicate(true)
	invalid.objects[0].directional_material.texture_set = _rock
	if _write_regions(initial.revision, [invalid], "save").ok:
		printerr("Accepted a model as a directional Texture Set.")
		return false
	var saved := _write_regions(initial.revision, [draft], "save")
	if not saved.ok or saved.get("generated_object_paths") != {} or not Unified.same(saved.unified_regions, [draft]):
		printerr(saved.get("error", "A source-only save lost the object rules or generated instances."))
		return false
	var mixed := _write_regions(saved.revision, [draft])
	if not mixed.ok or not _mixed_coverage(mixed):
		printerr(mixed.get("error", "Expected both generated paint and objects in both partitions."))
		return false
	if not _compare_draft(saved.unified_regions,mixed):
		return false
	print("Both partitions contain objects on snow with a ground texture beneath each rock.")
	var folder := _map_path.get_base_dir().path_join("generated")
	var original := DirAccess.get_files_at(folder)
	var objects_only := _draft(false)
	var restyled := objects_only.duplicate(true)
	restyled.objects[0].directional_material.variation = 0.2
	var styled := _write_regions(mixed.revision, [restyled])
	if not styled.ok:
		printerr(styled.get("error", "Could not publish directional variation."))
		return false
	var styled_batches := _batches(styled.generated_object_paths)
	original = DirAccess.get_files_at(folder)
	var before := _map_commits
	_reject_publication = true
	var failed := _write_regions(styled.revision, [objects_only])
	_reject_publication = false
	if failed.ok or _map_commits != before + 1 or FileAccess.get_sha256(_map_path) != styled.revision \
			or DirAccess.get_files_at(folder) != original:
		printerr("A failed region commit changed the map or leaked generated files. ", failed.get("error", ""))
		return false
	var published := _write_regions(styled.revision, [objects_only])
	if not published.ok or not published.generated_paths.is_empty() or not Unified.same(published.unified_regions, [objects_only]):
		printerr(published.get("error", "Could not publish objects independently from landscape textures."))
		return false
	var batches := _batches(published.generated_object_paths)
	if batches != styled_batches or published.generated_object_paths == styled.generated_object_paths:
		printerr("Changing only the directional material moved objects or reused stale finishes.")
		return false
	if batches.size() != 2 or DirAccess.get_files_at(folder).size() != 2:
		printerr("Old masks or batches survived replacement, or a partition lost its objects.")
		return false
	var file := FileAccess.open(_snapshot + "_objects", FileAccess.WRITE)
	return file != null and file.store_var({"paths": published.generated_object_paths, "batches": batches})


func _same_pose(actual: Transform3D, expected: Transform3D) -> bool:
	return actual.basis.is_equal_approx(expected.basis) and actual.origin.distance_to(expected.origin) < 0.0001


func _live_cell(world: StreamingWorld, expected: Dictionary) -> bool:
	var cells := world.get_node_or_null(^"LiveCells")
	if not cells or cells.get_child_count() != 1:
		return false
	var group := cells.get_child(0).get_node_or_null(^"GeneratedObjects")
	if expected.is_empty():
		return group == null
	if not group:
		return false
	var counts := {}
	var physical: Array[Transform3D] = []
	var trunks: Array[Transform3D] = []
	for child in group.get_children():
		if child is MultiMeshInstance3D:
			var batch: MultiMesh = child.multimesh
			if not batch or not batch.mesh or not child.is_visible_in_tree():
				return false
			var asset := _rock if batch.mesh is BoxMesh else batch.mesh.resource_path
			if batch.mesh is CylinderMesh:
				asset = _palm
			if child.has_meta(&"_crimson_directional_batch") != (asset == _rock):
				printerr("Wrong directional batch after streaming.")
				return false
			if batch.use_custom_data != (asset == _palm):
				return false
			var stride := 16 if batch.use_custom_data else 12
			# Headless retains the full packed upload, but get_instance_transform
			# always returns identity on the dummy rendering server.
			var data := batch.buffer
			if data.size() != batch.instance_count * stride or batch.instance_count != expected.get(asset, []).size():
				return false
			for i in batch.instance_count:
				var j := i * stride
				var pose := Transform3D(Vector3(data[j], data[j + 4], data[j + 8]),
						Vector3(data[j + 1], data[j + 5], data[j + 9]),
						Vector3(data[j + 2], data[j + 6], data[j + 10]),
						Vector3(data[j + 3], data[j + 7], data[j + 11]))
				var placed: Transform3D = expected[asset][i]
				if asset == _palm:
					placed *= TRUNK
				if not _same_pose(child.global_transform * pose, placed):
					printerr("Live model moved relative to its generated pose: ", asset, " #", i)
					return false
			counts[asset] = counts.get(asset, 0) + batch.instance_count
		elif child is StaticBody3D:
			for id in child.get_shape_owners():
				var transform: Transform3D = child.global_transform * child.shape_owner_get_transform(id)
				if child.shape_owner_get_shape(id, 0) is CapsuleShape3D:
					trunks.append(transform)
				else:
					physical.append(transform)
	if counts != {_rock: expected[_rock].size(), _pebble: expected[_pebble].size(), _palm: expected[_palm].size()} \
			or physical.size() != counts[_rock] or trunks.size() != counts[_palm]:
		printerr("Live batches ", counts, " expected ", expected[_palm].size(), " palms, trunk colliders ", trunks.size())
		return false
	for i in trunks.size():
		if not _same_pose(trunks[i], expected[_palm][i] * TRUNK_COLLIDER):
			printerr("A palm collider moved relative to its generated pose: ", trunks[i])
			return false
	for i in physical.size():
		if not _same_pose(physical[i], expected[_rock][i]):
			printerr("A live collision moved relative to its generated pose: ", physical[i], " vs ", expected[_rock][i])
			return false
	print("Live ", world.name, " rocks ", counts[_rock], ", pebbles ", counts[_pebble], ", palms ", counts[_palm])
	return true


func _game(verify: bool) -> bool:
	_model_root()
	if not verify:
		return await super._game(false)
	var file := FileAccess.open(_snapshot + "_objects", FileAccess.READ)
	if not file:
		return false
	var snapshot: Dictionary = file.get_var()
	# A scene can survive after the outer FoliageType is released. Reopening
	# the level must reuse that subresource without appending another root.
	var embedded: PackedScene
	if _kit:
		var palm := load(_palm) as FoliageType
		if not palm:
			return false
		embedded = palm.source as PackedScene
		palm = null
		if not embedded or embedded.get_state().get_node_count() != 2 or ResourceLoader.has_cached(_palm):
			printerr("Expected only the embedded palm scene to remain cached.")
			return false
	var saved := _request("read")
	if not saved.ok:
		printerr(saved.error)
		return false
	if _kit:
		if not Unified.same(saved.unified_regions, [_draft(false)]) or saved.generated_object_paths != snapshot.paths:
			printerr("Object-only rules or published references changed after restart.")
			return false
		var generated := _request("region_generate", saved.revision)
		if not generated.ok or generated.generated_object_paths != snapshot.paths or _batches(snapshot.paths) != snapshot.batches:
			printerr(generated.get("error", "Regeneration changed the content hashes or placement matrices."))
			return false
		saved = generated
	elif not saved.unified_regions.is_empty() or not saved.generated_object_paths.is_empty():
		printerr("Removed regions or batches returned on restart.")
		return false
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
	var manual := current_scene.get_node_or_null(^"WorldObjects/ManualRock") as Node3D
	if not manual or Placements.asset_path(manual) != _rock or not manual.global_transform.is_equal_approx(MANUAL):
		printerr("The manual copy of the rock was lost or moved.")
		return false
	var map := current_scene.get_node(^"ClimateRegions")
	var assets: Dictionary = map.get_meta(OBJECTS, {})
	if map.has_node(^"GeneratedObjects") != _kit or assets.size() != saved.generated_object_paths.size():
		return false
	if _kit:
		if embedded.get_state().get_node_count() != 2:
			printerr("Reloading the embedded palm scene appended duplicate nodes: ", embedded.get_state().get_node_count())
			return false
		var renderer := map.get_node(^"GeneratedObjects")
		var weather := preload("../bridge/world_weather_preview.gd").new()
		weather._map = map
		weather._level = current_scene
		if not weather._reload_regions().is_empty() or renderer != map.get_node(^"GeneratedObjects"):
			printerr("Refreshing weather must leave the generated object renderer intact.")
			return false
	var terrains: Array[Terrain] = []
	for world in worlds:
		var terrain := TerrainCatalog._terrain(world)
		terrains.append(terrain)
		var storage := terrain.storage_path
		if _kit and (not assets.has(storage) or assets[storage].resource_path != snapshot.paths[storage] \
				or assets[storage].get_meta(&"object_batches", {}) != snapshot.batches[storage]):
			return false
		if _kit:
			var models: Dictionary = assets[storage].get_meta(&"object_assets", {})
			var saved_palm := models.get(_palm) as FoliageType
			if not saved_palm or saved_palm.source != embedded:
				printerr("The reopened partition did not reuse the embedded palm scene.")
				return false
		if not _live_cell(world, snapshot.batches[storage] if _kit else {}):
			printerr("Unexpected live generated instances in ", storage)
			return false
		if not terrain.open_sculpt_session(current_scene, FileAccess.get_sha256(_level_path)).ok:
			return false
	var paint := FileAccess.open(_snapshot, FileAccess.READ)
	if not paint or _masks(terrains) != paint.get_var():
		printerr("The saved cross-partition manual paint changed.")
		return false
	if _kit:
		var cleared := _write_regions(saved.revision, [])
		if not cleared.ok or not cleared.generated_object_paths.is_empty():
			printerr(cleared.get("error", "Could not clear the generated regions."))
			return false
	for path: String in snapshot.paths.values():
		if FileAccess.file_exists(path):
			printerr("A removed region left an unreferenced batch on disk.")
			return false
	return true
