extends RefCounted

# Headless authoring from saved rules or a validated region_publish draft.
# Only the map publication changes which immutable resources the game loads.
const Catalog := preload("terrain_catalog.gd")
const Materials := preload("material_store.gd")
const Unified := preload("unified_region_data.gd")
const ObjectGeneration := preload("region_object_generation.gd")
const MAX_INTERVALS := 4096


static func _failure(message: String, created: Array = []) -> Dictionary:
	# The map owner checks for concurrent publication before retiring any files.
	return {"ok": false, "error": message, "created": created}


static func _height(source: String, revisions: Dictionary) -> Image:
	if not Materials._project_path(source) or not FileAccess.file_exists(source):
		return null
	var sha := FileAccess.get_sha256(source)
	if sha.is_empty() or revisions.get(source, sha) != sha:
		return null
	revisions[source] = sha
	var image := ResourceLoader.load(source, "Image", ResourceLoader.CACHE_MODE_IGNORE) as Image
	if not image or image.get_format() != Image.FORMAT_RF or image.get_width() < 2 or image.get_height() < 2:
		return null
	return image


# Samples on a partition seam need the interior neighbour on both sides for
# the gradient. Outside the whole world, extrapolate the last slope.
static func _padded(part: Dictionary, parts: Array[Dictionary], revisions: Dictionary) -> Dictionary:
	var source := _height(part.source, revisions)
	if not source:
		return {}
	var n := source.get_size()
	var image := Image.create_empty(n.x + 2, n.y + 2, false, Image.FORMAT_RF)
	image.blit_rect(source, Rect2i(Vector2i.ZERO, n), Vector2i.ONE)
	for direction in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
		var horizontal: bool = direction.x != 0
		var axis := 0 if horizontal else 1
		var other := 1 - axis
		var forward: bool = direction[axis] > 0
		var dest := Vector2i.ONE
		dest[axis] = n[axis] + 1 if forward else 0
		var found := false
		for candidate in parts:
			if candidate == part or candidate.offset[other] != part.offset[other]:
				continue
			var edge: int = part.offset[axis] + (part.cells[axis] if forward else 0)
			if candidate.offset[axis] + (0 if forward else candidate.cells[axis]) != edge:
				continue
			var adjacent := _height(candidate.source, revisions)
			if not adjacent or adjacent.get_size()[other] != n[other]:
				return {}
			var origin := Vector2i.ZERO
			origin[axis] = 1 if forward else adjacent.get_size()[axis] - 2
			var strip := n
			strip[axis] = 1
			image.blit_rect(adjacent, Rect2i(origin, strip), dest)
			found = true
			break
		if not found:
			var pixel := Vector2i.ZERO
			pixel[axis] = n[axis] - 1 if forward else 0
			for i in n[other]:
				pixel[other] = i
				dest[other] = i + 1
				var h := 2.0 * source.get_pixelv(pixel).r - source.get_pixelv(pixel - direction).r
				image.set_pixelv(dest, Color(h, 0, 0))
	return {"size": n, "heights": image.get_data().to_float32_array()}


# Object placement and guide sampling keep their one-sample gradient border.
# Only texture rules with spatial smoothing need heights further across seams.
static func surface_masks(rows: Array, part: Dictionary, parts: Array[Dictionary], field: Dictionary,
		resolution: Vector2i, revisions: Dictionary) -> Dictionary:
	var radius := 0.0
	for row: Dictionary in rows:
		if not row.get("enabled", true) or not row.get("terrain_enabled", true):
			continue
		for rule: Dictionary in row.get("textures", []):
			var value: Variant = rule.get("edge_softness", 0.0)
			if not Unified._range(value, 0.0, 10.0):
				return _failure("Edge Softness must be between 0 and 10 metres.")
			radius = maxf(radius, value)
	if radius == 0.0:
		return StreamingWorld.generate_region_textures(rows, part.bounds, field.heights, field.size, resolution)
	var size: Vector2i = field.size
	var rate := Vector2(size - Vector2i.ONE) / Vector2(part.bounds.size)
	var border := 1 + ceili(radius * maxf(rate.x, rate.y))
	var extended := _extend_heights(part, parts, field, border, revisions)
	if extended.is_empty():
		return _failure("Could not read consistent neighbouring heights for Edge Softness.")
	return StreamingWorld.generate_region_textures(rows, part.bounds, extended, size, resolution, border)


static func _extend_heights(part: Dictionary, parts: Array[Dictionary], field: Dictionary, border: int,
		revisions: Dictionary) -> PackedFloat32Array:
	var size: Vector2i = field.size
	var step := (size - Vector2i.ONE) / Vector2i(part.cells)
	var margin := Vector2i.ONE * border
	var target := Rect2i(Vector2i.ZERO, size + 2 * margin)
	var image := Image.create_empty(target.size.x, target.size.y, false, Image.FORMAT_RF)
	var source := Image.create_from_data(size.x + 2, size.y + 2, false, Image.FORMAT_RF, field.heights.to_byte_array())
	var filled := Rect2i(margin, size)
	image.blit_rect(source, Rect2i(Vector2i.ONE, size), margin)
	# Offset in source samples, not partition indices. This includes diagonal
	# neighbours and short final partitions without duplicating seam vertices.
	for other in parts:
		if other.offset == part.offset:
			continue
		var origin := margin + (Vector2i(other.offset) - Vector2i(part.offset)) * step
		var extent := Vector2i(other.cells) * step + Vector2i.ONE
		var overlap := target.intersection(Rect2i(origin, extent))
		if not overlap.has_area():
			continue
		var adjacent := _height(other.source, revisions)
		if not adjacent or adjacent.get_size() != extent:
			return PackedFloat32Array()
		image.blit_rect(adjacent, Rect2i(overlap.position - origin, overlap.size), overlap.position)
		filled = filled.merge(overlap)
	# Extend the nearest world edge. Preserve the one-sided derivatives used
	# for the original grid, including when other rules have zero softness.
	for axis in 2:
		for side in [-1, 1]:
			var edge := filled.position if side < 0 else filled.end - Vector2i.ONE
			var width: int = edge[axis] if side < 0 else target.end[axis] - edge[axis] - 1
			if width == 0:
				continue
			var strip := filled
			strip.position[axis] = edge[axis]
			strip.size[axis] = 1
			var line := image.get_region(strip)
			var direction := Vector2i.ZERO
			direction[axis] = side
			for i in strip.size[1 - axis]:
				var pixel := Vector2i.ZERO
				pixel[1 - axis] = i
				var at := strip.position + pixel
				line.set_pixelv(pixel, Color(2.0 * image.get_pixelv(at).r - image.get_pixelv(at - direction).r, 0, 0))
			for i in range(1, width + 1):
				image.blit_rect(line, Rect2i(Vector2i.ZERO, strip.size), strip.position + i * direction)
		filled.position[axis] = 0
		filled.size[axis] = target.size[axis]
	return image.get_data().to_float32_array()


static func _store(file: String, data: Resource, created: Array[String]) -> bool:
	if not Materials._project_path(file):
		return false
	if FileAccess.file_exists(file):
		return true
	var folder := file.get_base_dir()
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		return false
	var stage := folder.path_join("stage_" + Crypto.new().generate_random_bytes(12).hex_encode() + ".res")
	if ResourceSaver.save(data, stage, ResourceSaver.FLAG_COMPRESS) != OK or DirAccess.rename_absolute(stage, file) != OK:
		DirAccess.remove_absolute(stage)
		return false
	created.append(file)
	return true


# Keep object-only partitions independent: terrain_generated_paint requires
# at least one mask, and changing a placement must not invalidate that mask.
static func _publish_objects(folder: String, batches: Dictionary, created: Array[String], coatings := {}) -> Resource:
	var data := Unified.object_resource(batches, coatings)
	if not data:
		return null
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	var keys := batches.keys()
	keys.sort()
	for path: String in keys:
		hash.update(var_to_bytes(path))
		hash.update(var_to_bytes(batches[path]))
		if coatings.has(path):
			hash.update(JSON.stringify(coatings[path], "", true, true).to_utf8_buffer())
	var file := folder.path_join("object_" + hash.finish().hex_encode() + ".res")
	if not _store(file, data, created):
		return null
	var saved := ResourceLoader.load(file, "Resource", ResourceLoader.CACHE_MODE_IGNORE)
	if not Unified.valid_object_resource(saved) or saved.get_meta(&"object_batches") != batches \
			or not Unified.same(saved.get_meta(&"object_coatings", {}), coatings):
		return null
	return ResourceLoader.load(file, "Resource")


# The final palette starts with the original landscape. Ground footprints
# can append channels but never change which surface a source image belongs to.
static func paint_resource(materials: Array, result: Dictionary) -> Resource:
	var paths := PackedStringArray(result.paths)
	var weights: Array = result.weights
	if weights.is_empty() or weights.size() != paths.size() or paths.size() != materials.size():
		return null
	var data := Resource.new()
	data.set_meta(&"materials", materials)
	data.set_meta(&"surface_paths", paths)
	data.set_meta(&"uv", result.uv)
	data.set_meta(&"weights", weights)
	if result.has("underpaint"):
		var original: Dictionary = result.underpaint
		var masks: Array = original.weights
		if masks.size() > paths.size() or PackedStringArray(original.paths) != paths.slice(0, masks.size()):
			return null
		for i in masks.size():
			var mask := masks[i] as Image
			if not mask or mask.get_format() != Image.FORMAT_R8 or mask.get_size() != weights[i].get_size():
				return null
		# Empty means a stamp over bare ground. Absent means no stamp.
		data.set_meta(&"underpaint", masks)
	return data


static func _same_masks(actual: Variant, expected: Array) -> bool:
	if not actual is Array or actual.size() != expected.size():
		return false
	for i in expected.size():
		if not actual[i] is Image:
			return false
		var image: Image = actual[i]
		if image.get_format() != Image.FORMAT_R8 or image.get_size() != expected[i].get_size() \
				or image.has_mipmaps() != expected[i].has_mipmaps() \
				or (image != expected[i] and image.get_data() != expected[i].get_data()):
			return false
	return true


# Verify both published files and preview cache hits. Matching final masks
# alone cannot prove that erasing a footprint would reveal the same terrain.
static func same_paint(data: Resource, result: Dictionary) -> bool:
	if not data or data.get_meta(&"uv", Vector4.ZERO) != result.uv \
			or data.has_meta(&"underpaint") != result.has("underpaint"):
		return false
	var paths: Variant = data.get_meta(&"surface_paths", PackedStringArray())
	if not paths is PackedStringArray or paths != PackedStringArray(result.paths):
		return false
	if result.has("underpaint") and not _same_masks(data.get_meta(&"underpaint"), result.underpaint.weights):
		return false
	return _same_masks(data.get_meta(&"weights", []), result.weights)


static func _publish_texture_set(folder: String, result: Dictionary, created: Array[String]) -> Resource:
	var materials: Array[BaseMaterial3D] = []
	for path: String in result.paths:
		if not Materials._material_path(path):
			return null
		var material := ResourceLoader.load(path, "Material") as BaseMaterial3D
		if not material or material.resource_path != path:
			return null
		materials.append(material)
	var resource := paint_resource(materials, result)
	if not resource:
		return null
	var hash := HashingContext.new()
	hash.start(HashingContext.HASH_SHA256)
	# Version the immutable file so adding metadata never rewrites an old bake.
	var original: Array = resource.get_meta(&"underpaint", [])
	hash.update(var_to_bytes(["paint-v2", resource.get_meta(&"surface_paths"), result.uv,
			original.size() if resource.has_meta(&"underpaint") else -1]))
	for masks: Array in [result.weights, original]:
		for image: Image in masks:
			hash.update(var_to_bytes(image.get_size()))
			hash.update(image.get_data())
	var file := folder.path_join("paint_" + hash.finish().hex_encode() + ".res")
	if not _store(file, resource, created):
		return null
	var saved := ResourceLoader.load(file, "Resource", ResourceLoader.CACHE_MODE_IGNORE)
	if not saved or saved.get_script() or saved.get_class() != "Resource" or not same_paint(saved, result):
		return null
	# CACHE_MODE_IGNORE doesn't keep a path. A path is required when the
	# resource is linked externally from regions.tscn.
	var refs: Variant = saved.get_meta(&"materials", [])
	if not refs is Array or refs.size() != materials.size():
		return null
	for i in materials.size():
		if not refs[i] is BaseMaterial3D or refs[i].resource_path != materials[i].resource_path:
			return null
	return ResourceLoader.load(file, "Resource")


static func generate(level: String, records: Array) -> Dictionary:
	if not ClassDB.class_has_method("StreamingWorld", "generate_region_textures"):
		return _failure("Install the editor with Region Generation support.")
	if not Catalog.valid_level(level) or not Materials._project_path(level):
		return _failure("Choose a saved worldspace.")
	var revisions := {level: FileAccess.get_sha256(level)}
	var scene := ResourceLoader.load(level, "PackedScene", ResourceLoader.CACHE_MODE_IGNORE) as PackedScene
	var root := scene.instantiate() if scene else null
	if not root:
		return _failure("Cannot open the saved terrain.")
	var parts: Array[Dictionary] = []
	var key := level.get_file().get_basename()
	for world in Catalog._partitions(root):
		var terrain := Catalog._terrain(world)
		if not terrain or not terrain.storage_path.begins_with("res://data/landscape/" + key + "/"):
			root.free()
			return _failure("A terrain partition has no owned storage.")
		var cells := world.get_cell_count()
		var intervals := (cells * terrain.paint_resolution).min(Vector2i.ONE * MAX_INTERVALS)
		parts.append({"bounds": Rect2(Vector2(world.position.x, world.position.z), Vector2(world.get_world_size())),
				"offset": world.get_meta("cell_offset", Vector2i.ZERO), "cells": cells, "storage": terrain.storage_path,
				"source": terrain.storage_path.path_join("heightfield.res"), "resolution": intervals + Vector2i.ONE})
	root.free()
	if parts.is_empty():
		return _failure("No saved streaming terrain in this world.")
	var folder := "res://world/".path_join(key).path_join("generated")
	var created: Array[String] = []
	var paint := {}
	var objects := {}
	var count := 0
	var instances := 0
	var touched := 0
	var joint := ObjectGeneration.joint(records)
	var footprints: Array[Rect2] = []
	var object_footprints: Array[Rect2] = []
	for record: Dictionary in records:
		var scatter: bool = record.get("objects_enabled", false)
		if not record.get("enabled", true) or (not record.get("terrain_enabled", false) and not scatter):
			continue
		var margin := ObjectGeneration.stamp_reach(record) if joint else 0.0
		for polygon: Array in [record.points] + record.get("areas", []):
			var box := Rect2(Vector2(polygon[0][0], polygon[0][1]), Vector2.ZERO)
			for point: Array in polygon:
				box = box.expand(Vector2(point[0], point[1]))
			var area := box.grow(record.falloff + margin)
			footprints.append(area)
			if scatter:
				object_footprints.append(area)
	var jobs := []
	for part in parts:
		if footprints.any(func(box: Rect2) -> bool: return box.intersects(part.bounds, true)):
			jobs.append({"part":part,"rows":records,"resolution":part.resolution})
	if joint:
		for job: Dictionary in jobs:
			var issue := _surface(job, parts, revisions)
			if not issue.is_empty():
				return _failure(issue,created)
		var combined := ObjectGeneration.generate_joint(jobs)
		if not combined.ok:
			return _failure(combined.error,created).merged({"failure":combined.get("failure",{})})
	for job: Dictionary in jobs:
		var part: Dictionary = job.part
		if not joint:
			var issue := _surface(job, parts, revisions)
			if not issue.is_empty():
				return _failure(issue,created)
		var result: Dictionary = job.result
		# Ground stamps are applied to the generated masks before hashing them.
		if joint or object_footprints.any(func(box: Rect2) -> bool: return box.intersects(part.bounds, true)):
			var placed: Dictionary = job.placed if joint else ObjectGeneration.generate(records, part.bounds, job.field, result, part.resolution)
			if not placed.ok:
				return _failure(placed.error, created).merged({"failure":placed.get("failure",{})})
			if not placed.batches.is_empty():
				var resource := _publish_objects(folder, placed.batches, created, placed.coatings)
				if not resource:
					return _failure("Could not save and verify generated objects at " + part.storage, created)
				objects[part.storage] = resource
				for path: String in placed.batches:
					instances += placed.batches[path].size()
		if not result.weights.is_empty():
			var generated := _publish_texture_set(folder, result, created)
			if not generated:
				return _failure("Could not save and verify generated landscape textures at " + part.storage, created)
			paint[part.storage] = generated
			count += result.weights.size()
		job.clear()
		if paint.has(part.storage) or objects.has(part.storage):
			touched += 1
	for path: String in revisions:
		if revisions[path] != FileAccess.get_sha256(path):
			return _failure("The saved terrain changed while generating. Generate again.", created)
	var stats := "Generated %d texture masks across %d partitions." % [count, touched]
	if not object_footprints.is_empty():
		stats = "Generated %d texture masks and %d objects across %d partitions." % [count, instances, touched]
	return {"ok": true, "paint": paint, "objects": objects, "created": created, "stats": stats}


static func _surface(job: Dictionary, parts: Array[Dictionary], revisions: Dictionary) -> String:
	var part: Dictionary = job.part
	var field := _padded(part,parts,revisions)
	if field.is_empty():
		return "Could not read consistent saved heights at " + part.storage
	job.field = field
	job.result = surface_masks(job.rows, part, parts, field, part.resolution, revisions)
	return "" if job.result.get("ok",false) else job.result.get("error","Region generation failed.")
