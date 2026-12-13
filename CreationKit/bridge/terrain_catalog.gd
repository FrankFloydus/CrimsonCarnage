extends RefCounted

const MaterialStore := preload("material_store.gd")
const LEVELS_FOLDER := "res://scenes/levels"
const MAX_EXPORTED_CELLS := 16_384


static func valid_level(path: String) -> bool:
	return (path.get_base_dir() == LEVELS_FOLDER and path.get_extension() == "tscn"
			and MaterialStore._project_path(path) and FileAccess.file_exists(path))


static func levels() -> Array[Dictionary]:
	var result: Array[Dictionary] = []
	if not DirAccess.dir_exists_absolute(LEVELS_FOLDER):
		return result
	for file: String in DirAccess.get_files_at(LEVELS_FOLDER):
		var path := LEVELS_FOLDER.path_join(file)
		if not valid_level(path):
			continue
		# Discover native level candidates without loading every scene and texture
		# at startup. The actual grid and assignments always come from native nodes.
		var source := FileAccess.get_file_as_string(path)
		if source.contains('type="StreamingWorld"') and source.contains('type="Terrain"'):
			var title := file.get_basename().capitalize()
			var key := "metadata/worldspace_name = "
			var start := source.find("\n" + key)
			if start >= 0:
				var stored: Variant = JSON.parse_string(source.substr(start + 1 + key.length()).get_slice("\n", 0).strip_edges())
				if stored is String:
					title = stored
			result.append({"path": path, "name": title, "managed": start >= 0})
	return result


static func revision(level: String, terrain: Terrain) -> String:
	var source := terrain.storage_path.path_join("heightfield.res")
	if not valid_level(level) or not MaterialStore._project_path(source):
		return ""
	var heights := FileAccess.get_sha256(source)
	var scene := FileAccess.get_sha256(level)
	return "" if scene.is_empty() or heights.is_empty() else (scene + heights).sha256_text()


static func grid(level_path: String, include_map := true) -> Dictionary:
	var scene := ResourceLoader.load(level_path, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	if scene == null:
		return {}
	# Keep the world off-tree so reading Cell View cannot trigger streaming or run the level.
	var level := scene.instantiate()
	if level == null:
		return {}
	var worlds := _partitions(level)
	var cells := []
	var origin := Vector2.ZERO
	var extent := Vector2i.ZERO
	var step := 0
	var seen := {}
	for world: StreamingWorld in worlds:
		var offset := Vector2i(world.get_meta(&"cell_offset", Vector2i.ZERO))
		var layout := _grid_for_world(world)
		if not layout.has("authored_cells"):
			level.free()
			return {}
		var corner := Vector2(layout.origin[0], layout.origin[1]) - Vector2(offset * world.cell_size)
		if step == 0:
			origin = corner
			step = world.cell_size
		if step != world.cell_size or not corner.is_equal_approx(origin):
			level.free()
			return {}
		extent = extent.max(offset * step + world.world_size)
		for pair: Array in layout.authored_cells:
			var at := offset + Vector2i(pair[0], pair[1])
			if seen.has(at) or cells.size() >= MAX_EXPORTED_CELLS:
				level.free()
				return {}
			seen[at] = true
			cells.append([at.x, at.y])
	var result := {}
	if step > 0:
		result = {"origin": [origin.x, origin.y], "extent": [extent.x, extent.y],
				"cell_size": step, "authored_cells": cells, "partitions": worlds.size(),
				"region_size": int(level.get_meta(&"region_size", 0))}
		if include_map:
			result["map_png"] = _relief(worlds, Vector2i((Vector2(extent) / step).ceil()))
	level.free()
	return result


static func _partitions(level: Node) -> Array[StreamingWorld]:
	var result: Array[StreamingWorld] = []
	if level is StreamingWorld:
		result.append(level)
	else:
		for world: StreamingWorld in level.find_children("*", "StreamingWorld", true, false):
			if level.has_meta(&"worldspace_name") and not world.has_meta(&"cell_offset"):
				continue
			result.append(world)
	if result.size() > 1 and not level.has_meta(&"worldspace_name"):
		result.clear()
	return result


static func _relief(worlds: Array[StreamingWorld], cells: Vector2i) -> String:
	# The authoring source is authoritative. Downsample one partition at a time,
	# then shade the combined grid so that relief lighting crosses region edges.
	var side := maxi(cells.x, cells.y)
	if side < 1:
		return ""
	var scale := clampi(768 / side, 1, 96)
	var size := cells * scale
	var heights := Image.create_empty(size.x, size.y, false, Image.FORMAT_RF)
	for world in worlds:
		var terrain := _terrain(world)
		if terrain == null:
			continue
		var path := terrain.storage_path.path_join("heightfield.res")
		if not MaterialStore._project_path(path) or not FileAccess.file_exists(path):
			continue
		var source := ResourceLoader.load(path, "Image", ResourceLoader.CACHE_MODE_IGNORE) as Image
		if source == null:
			continue
		var area := world.get_cell_count() * scale
		source.resize(area.x, area.y, Image.INTERPOLATE_BILINEAR)
		heights.blit_rect(source, Rect2i(Vector2i.ZERO, area), Vector2i(world.get_meta(&"cell_offset", Vector2i.ZERO)) * scale)
	var data := heights.get_data().to_float32_array()
	var low := INF
	var high := -INF
	for value: float in data:
		low = minf(low, value)
		high = maxf(high, value)
	var pixels := Image.create_empty(size.x, size.y, false, Image.FORMAT_RGB8)
	var pitch := float(worlds[0].cell_size) / scale
	var first := _terrain(worlds[0])
	var water := first != null and first.water_enabled
	for y in size.y:
		for x in size.x:
			var at := x + y * size.x
			var h := data[at]
			var gradient := (h * 2.0 - data[maxi(x - 1, 0) + y * size.x] - data[x + maxi(y - 1, 0) * size.x]) / pitch
			var land := Color("#86986a").lerp(Color("#e1ceac"), (h - low) / maxf(high - low, 1.0))
			var tint := Color("#557e91") if h < 0 and water else land
			pixels.set_pixel(x, y, tint * clampf(1.0 + gradient * 0.6, 0.48, 1.4))
	return Marshalls.raw_to_base64(pixels.save_png_to_buffer())


static func _grid_for_world(world: StreamingWorld, include_cells := true) -> Dictionary:
	var pose := Transform3D.IDENTITY
	var ancestor: Node3D = world
	while ancestor != null:
		pose = ancestor.transform * pose
		if ancestor.is_set_as_top_level():
			break
		ancestor = ancestor.get_parent() as Node3D
	if not pose.is_finite() or not pose.basis.is_equal_approx(Basis.IDENTITY):
		return {}
	var result := {
		"origin": [pose.origin.x, pose.origin.z],
		"extent": [world.world_size.x, world.world_size.y],
		"cell_size": world.cell_size,
	}
	var world_cells := world.get_cell_count()
	if include_cells and world_cells.x * world_cells.y <= MAX_EXPORTED_CELLS:
		result["authored_cells"] = _authored_cells(world, world_cells)
	return result


static func _authored_cells(world: StreamingWorld, world_cells: Vector2i) -> Array:
	var terrain := _terrain(world)
	var authored_placeholders: Dictionary = {}
	var placeholder_root := world.get_node_or_null("TerrainCells")
	if placeholder_root != null:
		for child: Node in placeholder_root.get_children():
			var coordinate: Variant = child.get_meta("streaming_cell", null)
			if coordinate is Vector2i and child.get_scene_instance_load_placeholder():
				authored_placeholders[coordinate] = true
	var cells: Array = []
	for z in world_cells.y:
		for x in world_cells.x:
			var cell := Vector2i(x, z)
			var baked := terrain != null and terrain.has_terrain_component(cell) and FileAccess.file_exists(terrain.get_cell_scene_path(cell))
			if baked or authored_placeholders.has(cell) or world.has_test_cell(cell):
				cells.append([x, z])
	return cells


static func _terrain(world: StreamingWorld) -> Terrain:
	# The streamer uses the first direct Terrain, even if a later child matches.
	for child: Node in world.get_children():
		if child is Terrain:
			return child if child.get_cell_size() == world.cell_size else null
	return null


# A selected cell and the reverse usage report read exactly the same assignments.
# The report opens each referring scene once, regardless of the number of cells.
static func layers(level: String, cell: Vector2i, material_path := "") -> Dictionary:
	var before := FileAccess.get_sha256(level)
	var scene := ResourceLoader.load(level, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var root := scene.instantiate() if scene != null else null
	if root == null:
		return {"ok": false, "error": "Could not open %s." % level}
	var result := _read_layers(level, root, cell, material_path)
	root.free()
	if FileAccess.get_sha256(level) != before:
		return {"ok": false, "error": "%s changed while reading its terrain. Refresh the level." % level}
	return result


static func _read_layers(level: String, root: Node, cell: Vector2i, material_path: String) -> Dictionary:
	var combined: Array[Dictionary] = []
	for world: StreamingWorld in _partitions(root):
		var offset := Vector2i(world.get_meta(&"cell_offset", Vector2i.ZERO))
		if material_path.is_empty() and not Rect2i(offset, world.get_cell_count()).has_point(cell):
			continue
		var part := _partition_layers(level, root, world, offset, cell - offset, material_path)
		if not part.ok or material_path.is_empty():
			return part
		combined.append_array(part.layers)
		# Used By can hydrate every region. Release each detached partition's
		# source after collecting the rows instead of retaining a full world.
		if root.has_meta(&"worldspace_name") and world.get_parent() == root:
			world.free()
	if material_path.is_empty():
		return {"ok": false, "error": "Choose a cell in a saved terrain grid."}
	return {"ok": true, "layers": combined}


static func _partition_layers(level: String, root: Node, world: StreamingWorld, offset: Vector2i, cell: Vector2i, material_path: String) -> Dictionary:
	var terrain := _terrain(world)
	var single := material_path.is_empty()
	var layout := _grid_for_world(world, not single) if world != null else {}
	if terrain == null or layout.is_empty() or (not single and not layout.has("authored_cells")):
		return {"ok": false, "error": "%s needs one streaming grid with a direct Terrain." % level}
	var cells: Array = layout.get("authored_cells", [])
	if single:
		if not Rect2i(Vector2i.ZERO, world.get_cell_count()).has_point(cell) or not terrain.has_terrain_component(cell) or not FileAccess.file_exists(terrain.get_cell_scene_path(cell)):
			return {"ok": false, "error": "The selected cell does not exist in this level."}
		cells = [[cell.x, cell.y]]
	var token := revision(level, terrain)
	if token.is_empty():
		return {"ok": false, "error": "Cannot read the terrain source for %s." % level}
	var assignments := _assignments(terrain, effective_profile(root, terrain))
	var generated := _generated_channels(root, terrain, assignments)
	if not material_path.is_empty():
		assignments = assignments.filter(func(row: Dictionary) -> bool: return row.path == material_path)
	# Avoid loading height and paint data when only base or rule assignments are needed.
	if assignments.any(func(row: Dictionary) -> bool: return row.kind == "palette"):
		if not terrain.has_method("hydrate_terrain_source") or not terrain.has_method("is_paint_target_used_in_cell"):
			return {"ok": false, "error": "This Dread Engine build cannot read paint coverage by cell."}
		if terrain.call("hydrate_terrain_source") != OK:
			return {"ok": false, "error": "Cannot load terrain weights from %s." % terrain.storage_path}
	var rows: Array[Dictionary] = []
	var context := {
		"level": level, "level_name": str(root.get_meta(&"worldspace_name", level.get_file().get_basename().capitalize())),
		"world": String(root.get_path_to(world)), "terrain": String(root.get_path_to(terrain)),
		"cell_size": world.cell_size, "revision": token,
	}
	for pair: Array in cells:
		var at := Vector2i(pair[0], pair[1])
		if not terrain.has_terrain_component(at):
			continue
		for assignment: Dictionary in assignments:
			var row := assignment.duplicate()
			if row.kind == "generated" and not _covers_cell(generated[row.target], world.get_cell_count(), at):
				continue
			if row.kind == "palette":
				if terrain.call("is_paint_target_used_in_cell", row.target, at):
					row.kind = "painted"
				elif not material_path.is_empty():
					continue
			row.merge(context)
			row["x"] = at.x + offset.x
			row["z"] = at.y + offset.y
			row["center_x"] = floori(layout.origin[0] + (at.x + 0.5) * world.cell_size)
			row["center_z"] = floori(layout.origin[1] + (at.y + 0.5) * world.cell_size)
			rows.append(row)
	if revision(level, terrain) != token:
		return {"ok": false, "error": "%s changed while reading terrain layers. Refresh the level." % terrain.storage_path}
	return {"ok": true, "layers": rows, "revision": token}


# The catalogue reads detached scenes. Resolve the world assignment without
# waiting for a runtime streaming or region update.
static func effective_profile(root: Node, terrain: Terrain) -> TerrainAutoMaterial:
	if terrain.auto_terrain_material != null:
		return terrain.auto_terrain_material
	var regions := root.get_node_or_null(^"ClimateRegions")
	if regions != null and regions.has_meta(&"terrain_auto_default"):
		return regions.get_meta(&"terrain_auto_default") as TerrainAutoMaterial
	return null


static func _assignments(terrain: Terrain, profile: TerrainAutoMaterial) -> Array[Dictionary]:
	var rows: Array[Dictionary] = []
	if profile != null and profile.base_material != null:
		_append(rows, "base", "base", profile.base_material, false)
	else:
		_append(rows, "base", "base", terrain.get_paint_target_material("base"), profile == null)
	# Match configure_ground_material and the shader's rule enablement conditions.
	# Automatic assignments are not evidence of painted coverage.
	if profile != null or terrain.auto_material_enabled:
		_append(rows, "auto_rock", "automatic", profile.rock_material if profile else terrain.auto_rock_material, false)
		var shore := profile.shore_height if profile else terrain.auto_shore_height
		if terrain.water_enabled and shore > 0.0:
			_append(rows, "auto_mud", "automatic", profile.mud_material if profile else terrain.auto_mud_material, false)
		var cover := profile.ground_cover_amount if profile else terrain.auto_ground_cover_amount
		if cover > 0.0:
			_append(rows, "auto_cover", "automatic", profile.ground_cover_material if profile else terrain.auto_ground_cover_material, false)
	if profile != null:
		var details: Dictionary = profile.details
		_append(rows, "auto_soil", "automatic", profile.soil_material, false)
		if details.get("scree_amount", 0.0) > 0.0:
			_append(rows, "auto_scree", "automatic", profile.scree_material, false)
		if details.get("rock_b_amount", 0.0) > 0.0:
			_append(rows, "auto_rock_b", "automatic", profile.rock_b_material, false)
		if details.get("snow_cover", 0.0) > 0.0:
			_append(rows, "auto_snow", "automatic", profile.snow_material, false)
	for key: String in terrain.get_visible_paint_target_keys():
		if key != "base" and key not in terrain.deleted_paint_target_keys:
			_append(rows, key, "palette", terrain.get_paint_target_material(key), true)
	return rows


static func _append(rows: Array[Dictionary], target: String, kind: String, asset: Material, paint: bool) -> void:
	if asset == null:
		return
	var path := asset.resource_path
	var title := asset.resource_name.strip_edges()
	if title.is_empty():
		title = path.get_file().get_basename().capitalize() if not path.is_empty() else target.capitalize()
	rows.append({"kind": kind, "target": target, "path": path, "name": title,
			"editable": paint and asset is BaseMaterial3D and MaterialStore._material_path(path)})


static func _generated_channels(root: Node, terrain: Terrain, rows: Array[Dictionary]) -> Dictionary:
	var channels := {}
	var regions := root.get_node_or_null(^"ClimateRegions")
	if not regions or not regions.has_meta("terrain_generated_paint"):
		return channels
	var baked: Dictionary = regions.get_meta("terrain_generated_paint")
	var data := baked.get(terrain.storage_path) as Resource
	if not data:
		return channels
	var weights: Array = data.get_meta("weights", [])
	var surfaces: Array = data.get_meta("materials", [])
	for index in mini(weights.size(), surfaces.size()):
		if not weights[index] is Image or not surfaces[index] is BaseMaterial3D:
			continue
		var target := "generated_%d" % index
		_append(rows, target, "generated", surfaces[index], false)
		channels[target] = weights[index]
	return channels


static func _covers_cell(mask: Image, cells: Vector2i, cell: Vector2i) -> bool:
	# The outermost pixel is a shared endpoint. Count zeros in native code over the
	# selected tile so the catalog never walks millions of samples in script.
	var pitch := Vector2(mask.get_size() - Vector2i.ONE) / Vector2(cells)
	var start := Vector2i((Vector2(cell) * pitch).floor())
	var last := Vector2i((Vector2(cell + Vector2i.ONE) * pitch).ceil())
	var bytes := mask.get_region(Rect2i(start, last - start + Vector2i.ONE)).get_data()
	return bytes.count(0) < bytes.size()


static func material_owners(path: String, owners: Array[String]) -> Dictionary:
	var rows: Array[Dictionary] = []
	var uses_profile := false
	for owner in owners:
		if owner.get_extension() in ["res", "tres"] and ResourceLoader.get_resource_type(owner) == "TerrainAutoMaterial":
			uses_profile = true
			break
	for entry in levels():
		var area_folder := "res://world/".path_join(entry.path.get_file().get_basename())
		if entry.path not in owners and not uses_profile and not owners.any(func(owner: String) -> bool:
				return owner == area_folder.path_join("regions.tscn") or owner.begins_with(area_folder.path_join("generated/"))):
			continue
		var report := layers(entry.path, Vector2i.ZERO, path)
		if not report.ok:
			return report
		rows.append_array(report.layers)
	return {"ok": true, "layers": rows}
