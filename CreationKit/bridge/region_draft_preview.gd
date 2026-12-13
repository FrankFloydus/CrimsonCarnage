extends RefCounted

signal status(message: String)

const Catalog := preload("terrain_catalog.gd")
const Generation := preload("region_generation.gd")
const Materials := preload("material_store.gd")
const Unified := preload("unified_region_data.gd")
const MAX_INTERVALS := 512
const FIELD_BUDGET := 96 * 1024 * 1024

var _level: String
var _parts: Array[Dictionary] = []
var _terrains := {}
var _legacy := false
var _baseline := {}
var _draft := {}
var _bound_rows := {}
var _saved_rows := {}
var _fields := {}
var _field_bytes := 0
var _inputs: Array = []
var _saved_inputs: Variant
var _prepare := false
var _focus := Vector2.ZERO
var _enabled := false
var _version := 0
var _height_version := 0
var _pending: Array[Dictionary] = []
var _job := {}
var _thread := Thread.new()
var _materials: Array[String] = []
var _overrides := {}
var _rebind: Array = []


func _init(level: String, worlds: Array[StreamingWorld]) -> void:
	_level = level
	var owner := "res://data/landscape/%s/" % level.get_file().get_basename()
	var largest := 1
	for world in worlds:
		var terrain := Catalog._terrain(world)
		if not terrain or not terrain.storage_path.begins_with(owner):
			continue
		var key := terrain.storage_path
		var root := world.get_parent()
		var map := root.get_node_or_null(^"ClimateRegions")
		if map and map.has_meta(Unified.GENERATED):
			if _parts.is_empty():
				_baseline = map.get_meta(Unified.GENERATED).duplicate()
		elif terrain.auto_material_enabled or Catalog.effective_profile(root, terrain) or (map and map.has_meta(&"terrain_auto_regions")):
			# The native empty mask clears generated paint but cannot restore a legacy profile.
			_legacy = true
		var cells := world.get_cell_count()
		largest = maxi(largest, maxi(cells.x, cells.y))
		_terrains[key] = terrain
		_parts.append({"key": key, "source": key.path_join("heightfield.res"), "cells": cells,
				"bounds": Rect2(Vector2(world.position.x, world.position.z), Vector2(world.get_world_size())),
				"offset": world.get_meta(&"cell_offset", Vector2i.ZERO)})
	# Use the same sampling pitch on both sides of a partial edge partition.
	for part in _parts:
		var terrain: Terrain = _terrains[part.key]
		var intervals := mini(terrain.paint_resolution, maxi(1, floori(float(MAX_INTERVALS) / largest)))
		part.resolution = part.cells * intervals + Vector2i.ONE


func configure(request: Dictionary, focus: Vector3) -> Dictionary:
	if request.get("level") != _level or not request.get("active") is bool:
		return {"ok": false, "error": "Open the matching world in the 3D Render Window."}
	if not request.active:
		_cancel()
		_restore()
		return {"ok": true}
	if _parts.is_empty() or _legacy:
		return {"ok": false, "error": "Generate the landscape once before previewing rules in this world."}
	if not request.get("unified_regions") is Array:
		return {"ok": false, "error": "Missing landscape texture rules."}
	# RegionPreview replaces entire rows for deltas. Snapshot only the
	# outer array here, keeping the immutable row dictionaries shared.
	if not _enabled and request.get("saved_regions") is Array:
		_saved_inputs = request.saved_regions.duplicate()
	_inputs = request.unified_regions.duplicate()
	_focus = Vector2(focus.x, focus.z)
	_enabled = true
	_schedule()
	return {"ok": true}


static func _project(records: Array) -> Dictionary:
	var inputs := []
	for row: Variant in records:
		if not row is Dictionary:
			return {"ok": false, "error": "Invalid region."}
		if not row.get("enabled", true) or not row.get("terrain_enabled", false):
			continue
		if not row.get("textures") is Array or row.textures.is_empty() or not row.get("areas", []) is Array:
			return {"ok": false, "error": "Choose a Texture Set to preview."}
		if not Unified._range(row.get("falloff", 0.0), 0.0, Unified.LIMIT):
			return {"ok": false, "error": "Invalid region falloff."}
		var boxes: Array[Rect2] = []
		for polygon: Variant in [row.get("points")] + row.get("areas", []):
			if not polygon is Array or polygon.size() < 3:
				return {"ok": false, "error": "Finish the region boundary to preview its textures."}
			var box := Rect2()
			for i in polygon.size():
				var p: Variant = polygon[i]
				if not p is Array or p.size() != 2 or not (p[0] is float or p[0] is int) or not (p[1] is float or p[1] is int):
					return {"ok": false, "error": "Invalid region boundary."}
				var point := Vector2(p[0], p[1])
				box = box.expand(point) if i else Rect2(point, Vector2.ZERO)
			boxes.append(box.grow(row.get("falloff", 0.0)))
		# Climate, map tint and label changes never invalidate terrain masks.
		var rules := {}
		for key: String in ["id", "points", "areas", "priority", "falloff", "textures", "seed"]:
			if row.has(key):
				rules[key] = row[key]
		inputs.append({"boxes": boxes, "rules": rules})
	return {"ok": true, "inputs": inputs}


static func _rows_for(inputs: Array, bounds: Rect2) -> Array:
	var rows := []
	for item: Dictionary in inputs:
		var polygons := []
		for i in item.boxes.size():
			if item.boxes[i].intersects(bounds, true):
				polygons.append(item.rules.points if i == 0 else item.rules.areas[i - 1])
		if not polygons.is_empty():
			var row: Dictionary = item.rules.duplicate()
			row.points = polygons.pop_front()
			row.areas = polygons
			rows.append(row)
	return rows


func _schedule() -> void:
	_version += 1
	_pending.clear()
	_prepare = true
	_start()


# Projecting hundreds of polygons onto all streaming partitions is CPU work
# too. Keep this stage off the frame thread, including the first comparison.
static func _prepare_rows(job: Dictionary, parts: Array[Dictionary]) -> void:
	var proposed := _project(job.inputs)
	if not proposed.ok:
		job.error = proposed.error
		return
	var saved := _project(job.saved) if job.saved is Array else {}
	job.rows = {}
	if saved.get("ok", false):
		job.saved_rows = {}
	for part in parts:
		if job.has("saved_rows"):
			job.saved_rows[part.key] = _rows_for(saved.inputs, part.bounds)
		job.rows[part.key] = _rows_for(proposed.inputs, part.bounds)


func _queue_parts(job: Dictionary) -> void:
	# Use Qt's saved rules for the first edit. Untouched partitions keep
	# their full-quality masks, including disconnected areas of one region.
	if job.has("saved_rows") and is_same(job.saved, _saved_inputs):
		_saved_rows = job.saved_rows
		_bound_rows = _saved_rows.duplicate()
		_saved_inputs = null
	if job.version != _version:
		return
	if job.has("error"):
		status.emit(job.error)
		return
	for part in _parts:
		var rows: Array = job.rows[part.key]
		if rows == _bound_rows.get(part.key) or (rows.is_empty() and not _draft.has(part.key) and not _baseline.has(part.key)):
			continue
		if rows == _saved_rows.get(part.key):
			_draft.erase(part.key)
			_bound_rows[part.key] = rows
			if not _rebind.has(part.key):
				_rebind.append(part.key)
			continue
		_pending.append({"part": part, "rows": rows, "version": _version, "height_version": _height_version,
				"distance": part.bounds.get_center().distance_squared_to(_focus)})
	_pending.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.distance < b.distance)
	if _pending.is_empty():
		status.emit("Landscape preview is up to date.")


func _start() -> void:
	if _thread.is_started():
		return
	if not _materials.is_empty():
		_job = {"path": _materials.pop_front()}
	elif _prepare:
		_job = {"version": _version, "inputs": _inputs, "saved": _saved_inputs}
		_prepare = false
	elif not _pending.is_empty():
		_job = _pending.pop_front()
		_job.field = _fields.get(_job.part.key, {})
	else:
		return
	# A dedicated reader keeps synchronous ResourceLoader calls (including
	# CACHE_MODE_IGNORE heights) out of nested WorkerThreadPool loads.
	if _thread.start(_generate.bind(_job, _parts), Thread.PRIORITY_LOW) != OK:
		_job = {}
		_cancel()
		_restore()
		status.emit("Could not start the landscape preview worker.")


# No scene objects or files to publish. All input is immutable until the task completes.
static func _generate(job: Dictionary, parts: Array[Dictionary]) -> void:
	if job.has("inputs"):
		_prepare_rows(job, parts)
		return
	if job.has("path"):
		job.surface = Materials._load_material(job.path) as BaseMaterial3D
		return
	if job.rows.is_empty():
		job.data = null
		return
	var part: Dictionary = job.part
	if job.field.is_empty():
		job.field = Generation._padded(part, parts, {})
		if job.field.is_empty():
			job.error = "Unable to read saved terrain heights."
			return
	var result := StreamingWorld.generate_region_textures(job.rows, part.bounds, job.field.heights, job.field.size, part.resolution)
	if not result.get("ok", false):
		job.error = result.get("error", "Could not preview the terrain.")
		return
	if result.weights.is_empty():
		job.data = null
		return
	var materials: Array[BaseMaterial3D] = []
	for path: String in result.paths:
		if not Materials._material_path(path) or not ClassDB.is_parent_class(ResourceLoader.get_resource_type(path), &"BaseMaterial3D"):
			job.error = "Invalid Texture Set: " + path.get_file()
			return
		var surface := ResourceLoader.load(path, "BaseMaterial3D") as BaseMaterial3D
		if not surface:
			job.error = "Cannot load Texture Set: " + path.get_file()
			return
		materials.append(surface)
	job.data = _paint(materials, result.weights, result.uv)


static func _paint(materials: Array, weights: Array, uv: Vector4) -> Resource:
	var data := Resource.new()
	data.set_meta(&"materials", materials)
	data.set_meta(&"weights", weights)
	data.set_meta(&"uv", uv)
	return data


func _cache_field(job: Dictionary) -> void:
	var field: Dictionary = job.field
	if job.height_version != _height_version or field.is_empty():
		return
	var key: String = job.part.key
	var bytes: int = field.heights.size() * 4
	if bytes > FIELD_BUDGET:
		return
	if _fields.erase(key):
		_field_bytes -= bytes
	while _field_bytes + bytes > FIELD_BUDGET:
		var first: String = _fields.keys()[0]
		_field_bytes -= _fields[first].heights.size() * 4
		_fields.erase(first)
	_fields[key] = field
	_field_bytes += bytes


func tick() -> void:
	if not _rebind.is_empty():
		var key: String = _rebind.pop_front()
		if not _show(key, _draft.get(key, _baseline.get(key))):
			status.emit("Could not restore the saved landscape or Texture Set.")
		return
	if not _thread.is_started() or _thread.is_alive():
		return
	_thread.wait_to_finish()
	var job := _job
	_job = {}
	if job.has("inputs"):
		_queue_parts(job)
		_start()
		return
	if job.has("path"):
		_refresh(job.path, job.get("surface"))
		_start()
		return
	_cache_field(job)
	if job.version == _version:
		var key: String = job.part.key
		if not job.has("data") or not _show(key, job.data):
			_cancel()
			_restore()
			status.emit(job.get("error", "Could not display the landscape preview."))
			return
		_draft[key] = job.data
		_bound_rows[key] = job.rows
		if _pending.is_empty():
			status.emit("Landscape preview updated from saved heights.")
	_start()


func _show(key: String, data: Resource) -> bool:
	var terrain := _terrains.get(key) as Terrain
	if not is_instance_valid(terrain):
		return false
	var saved := _baseline.get(key) as Resource
	if data and saved and data != saved:
		data = _reuse_palette(data, saved)
	return terrain.preview_generated_paint(with_material_updates(data))


# The renderer caches texture arrays by ordered palette. If a slider makes
# a layer disappear, retain its slot with zero coverage instead of uploading
# every surface again. Never inflate large palettes or reorder new sets.
static func _reuse_palette(data: Resource, saved: Resource) -> Resource:
	var current: Array = data.get_meta(&"materials")
	var known: Array = saved.get_meta(&"materials")
	if current == known or known.size() > Unified.MAX_TEXTURES or current.size() > known.size():
		return data
	var weights: Array = data.get_meta(&"weights")
	var paths := _paths(saved)
	var ordered: Array[Image] = []
	ordered.resize(known.size())
	for i in current.size():
		var slot := paths.find(current[i].resource_path)
		if slot < 0:
			return data
		ordered[slot] = weights[i]
	var ref: Image = weights[0]
	var empty: Image
	for i in ordered.size():
		if not ordered[i]:
			if not empty:
				empty = Image.create_empty(ref.get_width(), ref.get_height(), ref.has_mipmaps(), ref.get_format())
			ordered[i] = empty
	var result := _paint(known, ordered, data.get_meta(&"uv"))
	result.set_meta(&"_draft_paths", paths)
	return result


static func _paths(data: Resource) -> Array:
	if data.has_meta(&"_draft_paths"):
		return data.get_meta(&"_draft_paths")
	var paths := []
	for material: BaseMaterial3D in data.get_meta(&"materials"):
		paths.append(material.resource_path)
	return paths


func with_material_updates(data: Resource) -> Resource:
	if not data or _overrides.is_empty():
		return data
	var paths := _paths(data)
	var materials: Array = data.get_meta(&"materials").duplicate()
	var changed := false
	for i in materials.size():
		if _overrides.has(paths[i]) and _overrides[paths[i]] != materials[i]:
			materials[i] = _overrides[paths[i]]
			changed = true
	if not changed:
		return data
	var result := _paint(materials, data.get_meta(&"weights"), data.get_meta(&"uv"))
	result.set_meta(&"_draft_paths", paths)
	return result


func _cancel() -> void:
	_version += 1
	_enabled = false
	_inputs = []
	_saved_inputs = null
	_prepare = false
	_pending.clear()
	_bound_rows.clear()
	_saved_rows.clear()


func _restore() -> void:
	for key: String in _draft:
		if not _rebind.has(key):
			_rebind.append(key)
	_draft.clear()


func published(paths: Dictionary, loaded: Dictionary = {}) -> void:
	_cancel()
	_draft.clear()
	_rebind.clear()
	_baseline.clear()
	_legacy = false
	for key: String in paths:
		var path: String = paths[key]
		_baseline[key] = loaded.get(path) if loaded.has(path) else ResourceLoader.load(path, "Resource", ResourceLoader.CACHE_MODE_IGNORE)


func terrain_saved() -> void:
	_height_version += 1
	_fields.clear()
	_field_bytes = 0
	_bound_rows.clear()
	_saved_rows.clear()
	_saved_inputs = null
	if _enabled:
		_schedule()


func material_saved(path: String) -> void:
	if Materials._material_path(path) and not _materials.has(path):
		_materials.append(path)
		_start()


func _refresh(path: String, fresh: BaseMaterial3D) -> void:
	if not fresh:
		status.emit("Could not load the saved Texture Set.")
		return
	_overrides[path] = fresh
	for key: String in _terrains:
		var data := _draft.get(key, _baseline.get(key)) as Resource
		if data and _paths(data).has(path) and not _rebind.has(key):
			_rebind.append(key)


func shutdown() -> void:
	_cancel()
	_rebind.clear()
	_materials.clear()
	if _thread.is_started():
		_thread.wait_to_finish()
	_job = {}
