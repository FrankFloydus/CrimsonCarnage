extends RefCounted

signal status(message: String)

const Catalog := preload("terrain_catalog.gd")
const Generation := preload("region_generation.gd")
const Materials := preload("material_store.gd")
const Unified := preload("unified_region_data.gd")
const Objects := preload("region_object_generation.gd")
const ObjectRenderer := preload("res://scripts/world/region_generated_objects.gd")
const MAX_INTERVALS := 512
const FIELD_BUDGET := 96 * 1024 * 1024
const MASK_BUDGET := 64 * 1024 * 1024

# Keep the string signal for existing consumers. The session bridge also
# forwards these flags so the UI never has to interpret an error string.
var last_status := {}
var map_only := false
var comparing := false
var _inspect := {}
var _exact := false
var _diagnostics := {}
var _pending_diagnostics := {}
# One completed root-object revision, limited to 4 x three 96² R8 fields.
var _view_cache := {}
var _failure_detail := {}
var _worlds := {}
var _tinted := {}
signal tint_changed(world: StreamingWorld, texture: Texture2D, uv: Vector4)
var _stamp_errors := {}
var _previous := {}
var _after_rebind := {}
var _level: String
var _parts: Array[Dictionary] = []
var _terrains := {}
var _legacy := false
var _root: Node
var _renderer: ObjectRenderer
var _object_baseline := {}
var _object_draft := {}
var _baseline := {}
var _draft := {}
var _bound_rows := {}
var _saved_rows := {}
var _fields := {}
var _field_bytes := 0
var _source_masks := {}
var _mask_bytes := 0
var _inputs: Array = []
var _saved_inputs: Variant
var _prepare := false
var _focus := Vector2.ZERO
var _enabled := false
var _version := 0
var _token := Objects.Cancellation.new()
var _height_version := 0
var _ready: Array[Dictionary] = []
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
		if _parts.is_empty():
			_root = root
			if map:
				_renderer = map.get_node_or_null(^"GeneratedObjects") as ObjectRenderer
				_object_baseline = map.get_meta(Unified.GENERATED_OBJECTS, {}).duplicate()
		if map and map.has_meta(Unified.GENERATED):
			if _parts.is_empty():
				_baseline = map.get_meta(Unified.GENERATED).duplicate()
		elif terrain.auto_material_enabled or Catalog.effective_profile(root, terrain) or (map and map.has_meta(&"terrain_auto_regions")):
			# The native empty mask clears generated paint but cannot restore a legacy profile.
			_legacy = true
		var cells := world.get_cell_count()
		largest = maxi(largest, maxi(cells.x, cells.y))
		_worlds[key] = world
		_terrains[key] = terrain
		_parts.append({"key": key, "source": key.path_join("heightfield.res"), "cells": cells,
				"bounds": Rect2(Vector2(world.position.x, world.position.z), Vector2(world.get_world_size())),
				"offset": world.get_meta(&"cell_offset", Vector2i.ZERO)})
	# Use the same sampling pitch on both sides of a partial edge partition.
	for part in _parts:
		var terrain: Terrain = _terrains[part.key]
		var intervals := mini(terrain.paint_resolution, maxi(1, floori(float(MAX_INTERVALS) / largest)))
		part.resolution = part.cells * intervals + Vector2i.ONE
		part.final_resolution = (part.cells * terrain.paint_resolution).min(Vector2i.ONE * Generation.MAX_INTERVALS) + Vector2i.ONE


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
	var next: Dictionary = request.get("inspect",{})
	if not _view_cache.is_empty() and _inputs == request.unified_regions and (_exact or not request.get("exact",false)):
		var selector := next.duplicate()
		var current := _inspect.duplicate()
		for field: String in ["view","opacity"]:
			selector.erase(field)
			current.erase(field)
		if current == selector and next.get("view","") in ["selected","combined","result"]:
			_inspect = next
			_pending_diagnostics = _view_cache.duplicate(true)
			for entry: Dictionary in _pending_diagnostics.values():
				var mask: Image = entry.rasters[next.view]
				entry.report.values = Marshalls.raw_to_base64(mask.get_data())
				entry.tint = null if map_only or next.view == "result" else _colorize(mask,next.get("opacity",0.6))
			_finish("Preview uses the current placements.")
			return {"ok":true}
	_inspect = next
	_exact = request.get("exact",false)
	if _inspect.is_empty():
		_clear_tint()
		_diagnostics = {}
	_inputs = request.unified_regions.duplicate()
	_focus = Vector2(focus.x, focus.z)
	_enabled = true
	_schedule()
	return {"ok": true}


static func _references(values: Variant, references: Dictionary, depth := 0) -> void:
	if not values is Array or depth > 8:
		return
	for entry: Variant in values:
		if not entry is Dictionary:
			continue
		var args: Variant = entry.get("args")
		if args is Dictionary and not str(args.get("region","")).is_empty():
			references[args.region] = true
		if entry.has("items"):
			_references(entry.items,references,depth+1)


static func _project(records: Array) -> Dictionary:
	var inputs := []
	var references := {}
	for record: Variant in records:
		if not record is Dictionary:
			continue
		for channel: String in ["objects","textures"]:
			if not record.get(channel,[]) is Array:
				continue
			for rule: Variant in record.get(channel,[]):
				if rule is Dictionary:
					_references(rule.get("conditions",[]),references)
					_references(rule.get("influences",[]),references)
	var models := {}
	var textures := {}
	for row: Variant in records:
		if not row is Dictionary:
			return {"ok": false, "error": "Invalid region."}
		var paint: bool = row.get("terrain_enabled", false)
		var scatter: bool = row.get("objects_enabled", false)
		if not row.get("enabled",true):
			paint = false
			scatter = false
		if not paint and not scatter and not references.has(row.get("id","")):
			continue
		if paint and (not row.get("textures") is Array or row.textures.is_empty()):
			return {"ok": false, "error": "Choose a Texture Set to preview."}
		if not row.get("areas", []) is Array:
			return {"ok": false, "error": "Invalid region areas."}
		if not Unified._range(row.get("falloff", 0.0), 0.0, Unified.LIMIT):
			return {"ok": false, "error": "Invalid region falloff."}
		var boxes: Array[Rect2] = []
		for polygon: Variant in [row.get("points")] + row.get("areas", []):
			if not polygon is Array or polygon.size() < 3:
				return {"ok": false, "error": "Finish the region boundary to preview it."}
			var box := Rect2()
			for i in polygon.size():
				var p: Variant = polygon[i]
				if not p is Array or p.size() != 2 or not (p[0] is float or p[0] is int) or not (p[1] is float or p[1] is int):
					return {"ok": false, "error": "Invalid region boundary."}
				var point := Vector2(p[0], p[1])
				box = box.expand(point) if i else Rect2(point, Vector2.ZERO)
			boxes.append(box.grow(row.get("falloff", 0.0)))
		# Climate, map tint and label changes never invalidate terrain masks.
		var rules := {"terrain_enabled": paint, "objects_enabled": scatter}
		if references.has(row.get("id","")):
			rules._referenced = true
		if paint:
			rules.textures = row.textures
		if scatter:
			var prepared := Unified.prepare_objects(str(row.get("name", "Region")), row.get("objects"), false, models, textures)
			if not prepared.ok:
				return prepared
			if prepared.rows.is_empty():
				return {"ok": false, "error": "Choose an object to preview."}
			rules.objects = prepared.rows
		for key: String in ["id", "points", "areas", "priority", "falloff", "seed"]:
			if row.has(key):
				rules[key] = row[key]
		inputs.append({"boxes": boxes, "rules": rules})
	# Hold the validated models until the worker has built all batches. Without
	# these references an uncached tree and its textures load twice on first use.
	# Keep every contour and referenced region for cross-area geometry.
	if inputs.any(func(item: Dictionary) -> bool:
		for channel: String in ["objects","textures"]:
			for rule: Dictionary in item.rules.get(channel,[]):
				if rule.has("conditions") or rule.has("influences") or rule.has("distribution"):
					return true
		return false):
		var joint := inputs.any(func(item: Dictionary) -> bool: return Objects.joint([item.rules]))
		for item: Dictionary in inputs:
			item.complete = true
			if joint:
				var margin := Objects.stamp_reach(item.rules)
				for i in item.boxes.size():
					item.boxes[i] = item.boxes[i].grow(margin)
	return {"ok": true, "inputs": inputs, "models": models}


static func _rows_for(inputs: Array, bounds: Rect2) -> Array:
	var rows := []
	if not inputs.is_empty() and inputs[0].get("complete",false):
		# Keep all contours and stable source indices within the affected area.
		for item: Dictionary in inputs:
			for box: Rect2 in item.boxes:
				if box.intersects(bounds,true):
					for source: Dictionary in inputs:
						rows.append(source.rules)
					return rows
		return rows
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
	_view_cache = {}
	_token.cancel()
	_token = Objects.Cancellation.new()
	_after_rebind.clear()
	_pending_diagnostics.clear()
	_failure_detail.clear()
	_version += 1
	_pending.clear()
	_ready.clear()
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
	job.models = proposed.models
	if saved.get("ok", false):
		job.saved_rows = {}
	for item: Dictionary in proposed.inputs:
		var inspect: Dictionary = job.get("inspect",{})
		if inspect.get("region") == item.rules.id:
			item.rules["_inspect_object" if inspect.objects else "_inspect_texture"] = int(inspect.index)
			item.rules._inspect_term = int(inspect.term)
	for part in parts:
		if job.has("saved_rows"):
			job.saved_rows[part.key] = _rows_for(saved.inputs, part.bounds)
		job.rows[part.key] = _rows_for(proposed.inputs, part.bounds)


func _queue_parts(job: Dictionary) -> void:
	# Use Qt's saved rules for the first edit. Untouched partitions keep
	# their full-quality masks, including disconnected areas of one region.
	if job.version == _version and job.has("saved_rows") and is_same(job.saved, _saved_inputs):
		_saved_rows = job.saved_rows
		_bound_rows = _saved_rows.duplicate()
		_saved_inputs = null
	if job.version != _version:
		return
	if job.has("error"):
		_fail(job.error)
		return
	var joint: bool = job.rows.values().any(func(rows: Array) -> bool: return Objects.joint(rows))
	for part in _parts:
		var rows: Array = job.rows[part.key]
		if not joint and (not _exact and _inspect.is_empty() and rows == _bound_rows.get(part.key)) or (rows.is_empty() and not _draft.has(part.key) \
				and not _baseline.has(part.key) and not _object_baseline.has(part.key)):
			continue
		if not joint and _inspect.is_empty() and rows == _saved_rows.get(part.key):
			_remember(part.key)
			_stamp_errors.erase(part.key)
			_draft.erase(part.key)
			_object_draft.erase(part.key)
			_bound_rows[part.key] = rows
			if not _rebind.has(part.key):
				_rebind.append(part.key)
			continue
		_pending.append({"token":_token,"inspect":_inspect,"inputs_for_labels":_inputs,"exact":_exact,"part": part, "rows": rows, "models": job.models, "version": _version, "height_version": _height_version,
				"distance": part.bounds.get_center().distance_squared_to(_focus)})
	_pending.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.distance < b.distance)
	if joint and not _pending.is_empty():
		var group := _pending.filter(func(entry: Dictionary) -> bool: return not entry.rows.is_empty())
		# Clear formerly affected partitions through the normal rollback path.
		_pending = _pending.filter(func(entry: Dictionary) -> bool: return entry.rows.is_empty())
		for part_job in group:
			var key: String = part_job.part.key
			part_job.field = _fields.get(key,{})
			part_job.previous = _bound_rows.get(key)
			part_job.source_masks = _source_masks.get(key,{})
			part_job.paint = _draft.get(key,_baseline.get(key))
			part_job.joint = true
		_pending.append({"group":group,"version":_version})
	if _pending.is_empty():
		_finish("Landscape preview is up to date.")


func _start() -> void:
	if _thread.is_started():
		return
	if not _materials.is_empty():
		_job = {"path": _materials.pop_front()}
	elif _prepare:
		_job = {"version": _version, "inputs": _inputs, "saved": _saved_inputs, "inspect":_inspect}
		_prepare = false
	elif not _pending.is_empty():
		_job = _pending.pop_front()
		if not _job.has("group"):
			var key: String = _job.part.key
			_job.field = _fields.get(key, {})
			_job.previous = _bound_rows.get(key)
			_job.source_masks = _source_masks.get(key, {})
			_job.paint = _draft.get(key, _baseline.get(key))
	else:
		return
	# A dedicated reader keeps synchronous ResourceLoader calls (including
	# CACHE_MODE_IGNORE heights) out of nested WorkerThreadPool loads.
	if _thread.start(_generate.bind(_job, _parts), Thread.PRIORITY_LOW) != OK:
		_job = {}
		_fail("Could not start the landscape preview worker.")


# When only object settings change, reuse the exact paint already on
# screen. Never sample footprints left behind by a previous scatter pass.
static func _paint_inputs(rows: Array) -> Array:
	var copy := []
	for row: Dictionary in rows:
		if row.terrain_enabled or row.get("_referenced",false):
			var texture := row.duplicate()
			texture.erase("_inspect_object")
			if not texture.has("_inspect_texture"):
				texture.erase("_inspect_term")
			texture.erase("objects")
			texture.erase("objects_enabled")
			copy.append(texture)
	return copy


static func _reads_surface(terms: Array) -> bool:
	for item: Dictionary in terms:
		if item.get("enabled",true) and (item.get("function") == "GetLandscapeTextureWeight" or _reads_surface(item.get("items",[]))):
			return true
	return false


static func _uses(rows: Array, channel: String) -> bool:
	for row: Dictionary in rows:
		for rule: Dictionary in row.get("objects", []):
			if rule.enabled and (not rule[channel].is_empty() or (channel == "surface" and (_reads_surface(rule.get("conditions",[])) or _reads_surface(rule.get("influences",[]))))):
				return true
	return false


# No scene objects or files to publish. All input is immutable until the task completes.
static func _generate(job: Dictionary, parts: Array[Dictionary]) -> void:
	if job.has("group"):
		for member: Dictionary in job.group:
			if member.token.cancelled():
				return
			_generate(member,parts)
			if member.has("error"):
				job.error = member.error
				return
		var combined := Objects.generate_joint(job.group)
		if not combined.ok:
			job.error = combined.error
			job.failure = combined.get("failure",{})
			return
		for member: Dictionary in job.group:
			_finish_scatter(member,member.result,member.placed,member.reuse,member.stamp)
			if member.has("error"):
				job.error = member.error
				return
		return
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
	var filtered: bool = job.get("exact",false) or _uses(job.rows, "surface")
	var resolution: Vector2i = part.final_resolution if filtered else part.resolution
	var stamp := _uses(job.rows, "ground")
	var inputs := _paint_inputs(job.rows)
	var same_inputs: bool = job.previous is Array and inputs == _paint_inputs(job.previous)
	var reuse: bool = job.get("inspect",{}).is_empty() and same_inputs and not stamp and not _uses(job.previous, "ground") \
			and not (job.paint and job.paint.has_meta(&"underpaint"))
	var result := {"ok": true, "paths": [], "weights": []}
	if reuse and filtered and job.paint:
		var weights: Array = job.paint.get_meta(&"weights")
		reuse = not weights.is_empty() and weights[0].get_size() == resolution
		if reuse:
			result.paths = _paths(job.paint)
			result.weights = weights
	if not reuse:
		var cached: Dictionary = job.source_masks
		if cached.get("resolution") == resolution and cached.inputs == inputs:
			result = cached.result.duplicate()
		elif job.get("inspect",{}).is_empty() and same_inputs and job.paint and job.paint.has_meta(&"underpaint") \
				and job.paint.get_meta(&"weights")[0].get_size() == resolution:
			# A reopened bake can supply the original channels even before
			# the first draft cache entry, including zero on bare ground.
			var original: Array = job.paint.get_meta(&"underpaint")
			result.paths = _paths(job.paint).slice(0, original.size())
			result.weights = original
			result.uv = job.paint.get_meta(&"uv")
		else:
			result = Generation.surface_masks(job.rows, part, parts, job.field, resolution, {})
			if not result.get("ok", false):
				job.error = result.get("error", "Could not preview the terrain.")
				return
			# The scatter pass replaces its output images. Retain the original
			# R8 images so subsequent stamp edits never accumulate footprints.
			var bytes: int = resolution.x * resolution.y * result.weights.size()
			if result.has("diagnostic"):
				bytes += resolution.x * resolution.y * 4
			if (stamp or filtered or not job.get("inspect",{}).is_empty()) and bytes > 0 and bytes <= MASK_BUDGET:
				job.cache = {"resolution": resolution, "inputs": inputs, "result": result.duplicate(), "bytes": bytes}
	if job.get("joint",false):
		job.result = result
		job.resolution = resolution
		job.reuse = reuse
		job.stamp = stamp
		return
	var placed := Objects.generate(job.rows, part.bounds, job.field, result, resolution,job.get("token"))
	_finish_scatter(job,result,placed,reuse,stamp)


static func _finish_scatter(job: Dictionary,result: Dictionary,placed: Dictionary,reuse: bool,stamp: bool) -> void:
	if placed.has("failure"):
		job.failure = placed.failure
	if not job.get("inspect",{}).is_empty():
		var data: Dictionary = placed.get("diagnostic",{}) if job.inspect.objects else result.get("diagnostic",{})
		if data.has("selected"):
			_diagnostic(job,data)
			if int(job.inspect.get("term",-1)) >= 0:
				_build_guide(job,data)
			if not job.inspect.get("pin",[]).is_empty():
				_probe(job,data,result)
		elif job.inspect.objects:
			job.report = {"reason":data.get("reason","No accepted parent or no samples in this partition")}
	_finish_generation(job, result, placed, reuse, stamp)


static func _finish_generation(job: Dictionary, result: Dictionary, placed: Dictionary, reuse: bool, stamp: bool) -> void:
	if not placed.ok:
		if not stamp or not placed.get("stamp_failed", false) or not placed.get("batches") is Dictionary:
			job.error = placed.error
			return
		# Only the footprint pass failed. The generator left result pristine
		# and the new placements valid. Publication stays strict.
		job.stamp_error = placed.error
	if not placed.batches.is_empty():
		job.objects = Unified.object_resource(placed.batches, placed.get("coatings", {}))
		if not job.objects:
			job.error = "Unable to load generated models."
			return
	if reuse or (stamp and Generation.same_paint(job.paint, result)):
		job.keep_paint = true
		job.data = job.paint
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
	var paint := Generation.paint_resource(materials, result)
	if not paint:
		job.error = "Invalid generated ground texture masks."
		return
	job.data = paint


static func _build_guide(job: Dictionary, data: Dictionary) -> void:
	var plan: Variant = data.get("plan")
	var index := int(job.inspect.index)
	var owner: Dictionary
	for i in job.rows.size():
		if job.rows[i].id == job.inspect.region:
			owner = job.rows[i]
			if not job.inspect.objects:
				plan = StreamingWorld.region_condition_plan(job.rows,i,index,false,job.part.bounds,{},{}).get("plan")
				data.plan = plan
			break
	if not plan:
		return
	var guide: Dictionary = plan.visual_guide(int(job.inspect.term),job.field.heights,job.field.size)
	if guide.is_empty():
		return
	var name: String = guide.function
	var ref: String = guide.reference
	if name in ["GetDistanceToRegionCorner","GetDistanceToRegionBoundary","IsInsideRegion"]:
		for row: Dictionary in job.inputs_for_labels:
			if row.id == (owner.id if ref.is_empty() else ref):
				guide.reference = row.get("name","Region")
				break
	elif name == "GetDistanceToObject":
		for rule: Dictionary in owner.objects:
			if rule.get("rule_id") == ref:
				guide.reference = str(rule.asset).get_file().get_basename()
	elif name == "GetLandscapeTextureWeight":
		guide.reference = ref.get_file().get_basename()
	if name == "GetDistanceToRegionCorner":
		guide.reference += " · Fixed" if guide.has("origin") else " · Nearest"
	if name == "GetDistanceToParent":
		guide.reference = "Immediate parent"
	if name == "GetNoiseValue":
		guide.reference = "Scale %.2f m" % guide.arg
	if name == "GetDistanceToObject":
		guide.reference += " · Search %.2f m" % guide.arg
	var unit: String = guide.unit
	var scale := 100.0 if unit == "%" else 1.0
	var first := "%.2f%s" % [guide.low * scale,unit]
	var last := "%.2f%s" % [guide.high * scale,unit]
	if guide.op == "influence":
		var minimum := roundi((1.0 - float(guide.strength))*100)
		guide.caption = "Start %s (%d%%)  →  End %s (%d%%)" % [first,100 if guide.invert else minimum,last,minimum if guide.invert else 100]
	elif name == "IsInsideRegion":
		guide.caption = "Inside" if bool(guide.low) != bool(guide.invert) else "Outside"
	else:
		guide.caption = ("NOT " if guide.invert else "") + (("Between " + first + " and " + last) if guide.op == "between" else (guide.op + " " + first))
		if guide.get("falloff", 0.0) > 0.0:
			guide.caption += " · %s %.2f%s" % [str(guide.falloff_mode).capitalize(), guide.falloff * scale, unit]
	for key: String in ["samples","refs","outline","start_lines","end_lines"]:
		if guide.has(key):
			guide[key] = "" if guide[key].is_empty() else Marshalls.raw_to_base64(guide[key].to_byte_array())
	job.report.guide = guide


static func _probe(job: Dictionary, data: Dictionary, result: Dictionary) -> void:
	var box: Rect2 = job.part.bounds
	var pin: Array = job.inspect.pin
	var point := Vector2(pin[0],pin[1])
	if not box.has_point(point):
		return
	var candidate := []
	var best := INF
	for mark: Array in data.get("points",[]):
		var distance := point.distance_to(Vector2(mark[0],mark[1]))
		if distance < best:
			best = distance
			candidate = mark
	var parent_distance := -1.0
	var probe := {"x":point.x,"z":point.y}
	if not candidate.is_empty():
		probe.distance = best
		if best <= maxf(0.1,candidate[2]):
			probe.reason = candidate[3]
			point = Vector2(candidate[0],candidate[1])
			if candidate[5] != null:
				parent_distance = point.distance_to(Vector2(candidate[5],candidate[6]))
				probe.parent = parent_distance
			if not job.report.points.has(candidate):
				job.report.points.push_front(candidate)
		else:
			probe.reason = "No candidate here"
	var sampler := Objects.Scatter.new()
	sampler.bounds = box
	sampler.heights = job.field.heights
	var dims: Vector2i = job.field.size
	sampler.padding = 1 if sampler.heights.size() == (dims.x+2)*(dims.y+2) else 0
	sampler.stride = dims.x + 2 * sampler.padding
	sampler.samples_per_metre = Vector2(dims-Vector2i.ONE) / box.size
	var sample := sampler._terrain(point)
	probe.height = sample.x
	probe.slope = sample.y
	var plan: Variant = data.get("plan")
	if not job.inspect.objects:
		for i in job.rows.size():
			var row: Dictionary = job.rows[i]
			if row.get("id") != job.inspect.region:
				continue
			if not plan:
				plan = StreamingWorld.region_condition_plan(job.rows,i,int(job.inspect.index),false,box,{},{}).get("plan")
			var uv := (point - box.position) / box.size
			for channel: String in ["available","transferred","result"]:
				if data.has(channel):
					probe[channel] = sampler._weight(data[channel],uv)
			var material: String = row.textures[int(job.inspect.index)].material
			probe.material = material
			var original: Dictionary = result.get("underpaint",result)
			var before: int = original.paths.find(material)
			probe.before = sampler._weight(original.weights[before],uv) if before >= 0 else 0.0
			var index: int = result.paths.find(material)
			if index >= 0:
				probe.composite = sampler._weight(result.weights[index],uv)
	if plan:
		var details: Dictionary = plan.inspect(point,sample.x,sample.y,parent_distance)
		probe.terms = details.terms
		probe.factor = details.factor
	job.report.probe = probe


static func _diagnostic(job: Dictionary, data: Dictionary) -> void:
	var box: Rect2 = job.part.bounds
	var channel: String = job.inspect.view
	var mask: Image = data[channel].duplicate()
	if mask.get_width() > 384 or mask.get_height() > 384:
		mask.resize(mini(384,mask.get_width()),mini(384,mask.get_height()),Image.INTERPOLATE_BILINEAR)
	var size := mask.get_size()
	var report := {"bounds":[box.position.x,box.position.y,box.size.x,box.size.y],
			"w":size.x,"h":size.y,"values":Marshalls.raw_to_base64(mask.get_data()),
			"cost":data.get("cost",{}),"child":data.get("child",false),"reach":data.get("reach",0.0)}
	var points: Array = data.get("points",[])
	# Cap detailed inspection separately from the result raster.
	report.points = points.slice(0,512)
	report.asset = data.get("asset","")
	report.truncated = points.size() > 512
	job.report = report
	if job.inspect.objects and not report.child:
		job.rasters = {"selected":data.selected,"combined":data.combined,"result":data.result}
	if channel == "result":
		return
	var alpha := float(job.inspect.get("opacity",0.6))
	if not report.child:
		job.tint = _colorize(mask,alpha)
		return
	var tint := Image.create_empty(size.x,size.y,false,Image.FORMAT_RGBA8)
	var low := Color(0.27,0.12,0.57,alpha)
	var high := Color(1.0,0.83,0.12,alpha)
	for mark: Array in points:
		var uv := (Vector2(mark[0],mark[1]) - box.position) / box.size
		tint.set_pixelv(Vector2i(uv * Vector2(size)).min(size-Vector2i.ONE),low.lerp(high,mark[7 if channel=="selected" else 4]))
	job.tint = tint


static func _colorize(mask: Image, alpha: float) -> Image:
	var tint := Image.create_empty(mask.get_width(),mask.get_height(),false,Image.FORMAT_RGBA8)
	var low := Color(0.27,0.12,0.57,alpha)
	var high := Color(1.0,0.83,0.12,alpha)
	for y in mask.get_height():
		for x in mask.get_width():
			tint.set_pixel(x,y,low.lerp(high,mask.get_pixel(x,y).r))
	return tint


func _clear_tint() -> void:
	for key: String in _tinted:
		if is_instance_valid(_worlds[key]):
			tint_changed.emit(_worlds[key],null,Vector4.ZERO)
	if not _tinted.is_empty():
		_tinted.clear()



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


func _report(message: String, ok := true, restored := false, objects_updated := false) -> void:
	var result := {"message": message, "ok": ok, "restored": restored, "objects_updated": objects_updated}
	if not _failure_detail.is_empty():
		result.failure = _failure_detail.duplicate()
	if ok and not _inspect.is_empty():
		result.diagnostics = _diagnostics.values()
		result.exact = _exact
	if not _rebind.is_empty():
		_after_rebind = result
		return
	last_status = result
	status.emit(message)


# Render nearby partitions as they finish. Retain the previous references
# until the whole request succeeds, so a failed neighbor cannot leave a mix
# of two revisions. No images or transforms are copied.
func _remember(key: String) -> void:
	if not _previous.has(key):
		_previous[key] = {"draft": _draft.has(key), "paint": _draft.get(key), "objects": _object_draft.get(key),
				"rows": _bound_rows.get(key), "warning": _stamp_errors.get(key)}


func _fail(message: String) -> void:
	_version += 1
	_prepare = false
	_pending.clear()
	_ready.clear()
	_after_rebind.clear()
	var restored := not _previous.is_empty()
	for key: String in _previous:
		var old: Dictionary = _previous[key]
		if old.draft:
			_draft[key] = old.paint
			_object_draft[key] = old.objects
		else:
			_draft.erase(key)
			_object_draft.erase(key)
		if old.rows is Array:
			_bound_rows[key] = old.rows
		else:
			_bound_rows.erase(key)
		if old.warning is String:
			_stamp_errors[key] = old.warning
		else:
			_stamp_errors.erase(key)
		if not _rebind.has(key):
			_rebind.append(key)
	_previous.clear()
	_report(message, false, restored and _draft.is_empty())


func _finish(message: String) -> void:
	var restored := not _previous.is_empty() and _draft.is_empty()
	if _rebind.is_empty():
		_previous.clear()
	if not _stamp_errors.is_empty():
		var count := _stamp_errors.size()
		var area := "one partition" if count == 1 else "%d partitions" % count
		_report("Preview shows updated objects without ground textures in %s. %s" % [area, _stamp_errors.values()[0]],
				false, false, true)
	else:
		if not _inspect.is_empty():
			# Preserve unedited markers so a later manual undo is reflected on a view change.
			if _view_cache.is_empty() and _pending_diagnostics.size() <= 4 and _pending_diagnostics.values().all(func(e: Dictionary) -> bool: return e.has("rasters")):
				_view_cache = _pending_diagnostics.duplicate(true)
			_diagnostics = {}
			_clear_tint()
			for key: String in _pending_diagnostics:
				var entry: Dictionary = _pending_diagnostics[key]
				var report: Dictionary = entry.report
				if report.has("points") and not report.asset.is_empty():
					var objects := _root.get_node_or_null(^"WorldObjects")
					var edits: Dictionary = _renderer._edits if is_instance_valid(_renderer) and not map_only else (objects.get_meta(ObjectRenderer.EDITS,{}) if objects else {})
					if not edits.is_empty():
						for mark: Array in report.points:
							if mark[3] != "Accepted":
								continue
							var source := ObjectRenderer.source_key(Vector3(mark[0],0,mark[1]))
							var edit: Dictionary = edits.get(ObjectRenderer.edit_id(key,report.asset,source),{})
							if not edit.is_empty():
								mark[3] = "Removed locally" if edit.removed else "Moved locally"
								if report.has("probe") and Vector2(report.probe.x,report.probe.z).distance_to(Vector2(mark[0],mark[1])) <= mark[2]:
									report.probe.reason = mark[3]
				if report.has("probe") and not map_only:
					var pin: Dictionary = report.probe
					var terrain: Terrain = _terrains[key]
					var at: Vector2 = (Vector2(pin.x,pin.z) - entry.bounds.position) / float(terrain.cell_size)
					pin.manual = terrain.kit_manual_coverage_at(at)
					if pin.has("material"):
						var slot := terrain.kit_generated_targets().keys().find(pin.material)
						var weights := terrain.kit_generated_weights_at(at)
						pin.visible_generated = weights[slot] * (1.0-pin.manual) if slot >= 0 and slot < weights.size() else 0.0
				_diagnostics[key] = report
				if not map_only and entry.tint:
					var texture := ImageTexture.create_from_image(entry.tint)
					texture.set_meta(&"rule_diagnostic",true)
					_tinted[key] = texture
					var box: Rect2 = entry.bounds
					tint_changed.emit(_worlds[key],texture,Vector4(1.0/box.size.x,1.0/box.size.y,0,0))
		_pending_diagnostics.clear()
		_report(message, true, restored)


func compare(active: bool) -> void:
	if active == comparing:
		return
	comparing = active
	for key: String in _draft:
		_show(key,_baseline.get(key) if active else _draft[key])
		_show_objects(key,_object_baseline.get(key) if active else _object_draft.get(key))
	for key: String in _tinted:
		var texture: Texture2D = _tinted[key]
		var size := Vector2(_worlds[key].get_world_size())
		tint_changed.emit(_worlds[key],null if active else texture,Vector4(1.0/size.x,1.0/size.y,0,0))


func tick() -> void:
	if comparing:
		return
	if not _rebind.is_empty():
		var key: String = _rebind.pop_front()
		if not _show(key, _draft.get(key, _baseline.get(key))):
			_fail("Could not reload the landscape or Texture Set.")
			return
		_show_objects(key, _object_draft.get(key, _object_baseline.get(key)))
		if _rebind.is_empty() and not _after_rebind.is_empty():
			_previous.clear()
			last_status = _after_rebind
			_after_rebind = {}
			status.emit(last_status.message)
		return
	if not _ready.is_empty():
		var member: Dictionary = _ready.pop_front()
		_cache_field(member)
		_apply_part(member)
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
	if job.has("group"):
		if job.version == _version:
			if job.has("error"):
				_failure_detail = job.get("failure",{})
				_fail(job.error)
			else:
				_ready = job.group
		_start()
		return
	_cache_field(job)
	if job.version == _version:
		_apply_part(job)
	_start()


func _apply_part(job: Dictionary) -> void:
	var key: String = job.part.key
	if not job.has("data") or (not job.get("keep_paint", false) and not _show(key, job.data)):
		_failure_detail = job.get("failure",{})
		_fail(job.get("error", "Could not display the landscape preview."))
		return
	_remember(key)
	if job.has("report"):
		_pending_diagnostics[key] = {"report":job.report,"tint":job.get("tint"),"bounds":job.part.bounds}
		if job.has("rasters"):
			_pending_diagnostics[key].rasters = job.rasters
	if job.has("stamp_error"):
		_stamp_errors[key] = job.stamp_error
	else:
		_stamp_errors.erase(key)
	if job.has("cache"):
		if _source_masks.has(key):
			_mask_bytes -= _source_masks[key].bytes
			_source_masks.erase(key)
		while _mask_bytes + job.cache.bytes > MASK_BUDGET:
			var first: String = _source_masks.keys()[0]
			_mask_bytes -= _source_masks[first].bytes
			_source_masks.erase(first)
		_source_masks[key] = job.cache
		_mask_bytes += job.cache.bytes
	_draft[key] = job.data
	_object_draft[key] = job.get("objects")
	_show_objects(key, _object_draft[key])
	_bound_rows[key] = job.rows
	if _pending.is_empty() and _ready.is_empty():
		if _inputs.any(func(row: Dictionary) -> bool: return row.get("enabled", true) and row.get("objects_enabled", false)):
			var count := 0
			for storage: String in _terrains:
				var data := _object_draft.get(storage, _object_baseline.get(storage)) as Resource
				if data:
					for batch: Array in data.get_meta(&"object_batches").values():
						count += batch.size()
			_finish("Preview: %d generated objects in this world." % count)
		else:
			_finish("Landscape preview updated from saved heights.")


func _show_objects(key: String, data: Resource) -> void:
	if map_only:
		return
	if not is_instance_valid(_renderer):
		if not data or not is_instance_valid(_root):
			return
		var map := _root.get_node_or_null(^"ClimateRegions")
		if not map:
			# A brand new level may not have a saved region map yet.
			map = Node3D.new()
			map.name = &"ClimateRegions"
			_root.add_child(map)
		_renderer = ObjectRenderer.new()
		_renderer.name = &"GeneratedObjects"
		map.add_child(_renderer)
	_renderer.set_partition(key, data)


func _show(key: String, data: Resource) -> bool:
	if map_only:
		return true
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
	var current := _paths(data)
	var paths := _paths(saved)
	if current == paths or paths.size() > Unified.MAX_TEXTURES or current.size() > paths.size():
		return data
	var weights: Array = data.get_meta(&"weights")
	var original: Array = data.get_meta(&"underpaint", [])
	var ordered: Array[Image] = []
	var underpaint: Array[Image] = []
	ordered.resize(paths.size())
	for i in current.size():
		var slot := paths.find(current[i])
		if slot < 0:
			return data
		ordered[slot] = weights[i]
		if i < original.size():
			# A saved slot can move ahead of a used landscape channel.
			# Pad only interior gaps so stamp-only suffixes stay absent.
			if slot >= underpaint.size():
				underpaint.resize(slot + 1)
			underpaint[slot] = original[i]
	var ref: Image = weights[0]
	var empty: Image
	for masks: Array in [ordered, underpaint]:
		for i in masks.size():
			if not masks[i]:
				if not empty:
					empty = Image.create_empty(ref.get_width(), ref.get_height(), ref.has_mipmaps(), ref.get_format())
				masks[i] = empty
	var result := data.duplicate()
	result.set_meta(&"materials", saved.get_meta(&"materials"))
	result.set_meta(&"surface_paths", paths)
	result.set_meta(&"weights", ordered)
	if data.has_meta(&"underpaint"):
		result.set_meta(&"underpaint", underpaint)
	return result


static func _paths(data: Resource) -> PackedStringArray:
	if data.has_meta(&"surface_paths"):
		return data.get_meta(&"surface_paths")
	# Older bakes store only material references.
	var paths := PackedStringArray()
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
	# A material reloaded in memory may have no path or share an override
	# with another slot. Keep the original key and both immutable mask sets.
	var result := data.duplicate()
	result.set_meta(&"materials", materials)
	result.set_meta(&"surface_paths", paths)
	return result


func _cancel() -> void:
	_view_cache = {}
	_token.cancel()
	comparing = false
	_clear_tint()
	_inspect = {}
	_diagnostics = {}
	_pending_diagnostics.clear()
	_failure_detail.clear()
	_previous.clear()
	_stamp_errors.clear()
	_after_rebind.clear()
	_version += 1
	_enabled = false
	_inputs = []
	_saved_inputs = null
	_prepare = false
	_pending.clear()
	_ready.clear()
	_source_masks.clear()
	_mask_bytes = 0
	_bound_rows.clear()
	_saved_rows.clear()


func _restore() -> void:
	var changed := not _draft.is_empty()
	for key: String in _draft:
		if not _rebind.has(key):
			_rebind.append(key)
	_draft.clear()
	_object_draft.clear()
	if changed:
		_report("Saved landscape and objects restored.", true, true)


func published(paths: Dictionary, loaded: Dictionary = {}, objects: Dictionary = {}) -> void:
	_cancel()
	_draft.clear()
	_object_draft.clear()
	_object_baseline = objects.duplicate()
	for key: String in _terrains:
		_show_objects(key, objects.get(key))
	_rebind.clear()
	_baseline.clear()
	_legacy = false
	for key: String in paths:
		var path: String = paths[key]
		_baseline[key] = loaded.get(path) if loaded.has(path) else ResourceLoader.load(path, "Resource", ResourceLoader.CACHE_MODE_IGNORE)


func terrain_saved() -> void:
	_previous.clear()
	_height_version += 1
	_fields.clear()
	_field_bytes = 0
	_source_masks.clear()
	_mask_bytes = 0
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
		_report("Could not load the saved Texture Set.", false)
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
