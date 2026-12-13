extends RefCounted

# Boundary tints are independent of live landscape drafts and saved masks.
# Turning off this overlay leaves the material preview visible.
var _worlds: Array[StreamingWorld]
var _textures := {}
var _uv := {}
var _diagnostics := {}


func tint(world: StreamingWorld, texture: Texture2D, uv: Vector4) -> void:
	if texture:
		_diagnostics[world] = texture
		world.set_kit_region_overlay(texture,uv)
	elif _diagnostics.erase(world):
		world.set_kit_region_overlay(_textures.get(world),_uv.get(world,Vector4.ZERO))

var _pick_rows: Array[Dictionary] = []
var _tokens: Array[TerrainAutoMaterial] = []
var _work: Array[Dictionary] = []
var _active := {}
var _task := -1
var _version := 0
var _color_keys := {}
var _last := {}


func _init(worlds: Array[StreamingWorld]) -> void:
	_worlds = worlds


func _clear_color(world: StreamingWorld) -> void:
	_color_keys.erase(world)
	_uv.erase(world)
	if _textures.erase(world) and not _diagnostics.has(world):
		world.call("set_kit_region_overlay", null, Vector4.ZERO)


# Picking addresses physical polygons. Colour, strokes and shared edges
# belong to a logical area, or to the whole region for older snapshots.
static func _area_group(record: Dictionary) -> String:
	var region := str(record.id).get_slice("/", 0)
	var index: Variant = record.get("area_index")
	if index is int or index is float:
		return "%s/%d" % [region, int(index)]
	return region


static func _selected_group(records: Array, selected: String) -> String:
	if selected.is_empty():
		return ""
	for record: Dictionary in records:
		if record.id == selected:
			return _area_group(record)
	return selected.get_slice("/", 0)


func refresh(state: Dictionary, focus: Vector3) -> void:
	# A change of brush size or revision alone should cost no GPU upload.
	var colors: bool = state.get("visible", false) and state.get("colors", true)
	var desired := {}
	if colors:
		var records: Array = state.get("records", [])
		desired = {"records": records, "selected": _selected_group(records, state.get("selected", "")),
				"opacity": clampf(state.get("opacity", 0.7), 0.0, 1.0), "dragging": state.get("dragging", false),
				"border_width": clampf(state.get("border_width", 0.75), 0.1, 10.0) if state.get("borders", true) else 0.0}
	if _last == desired:
		return
	_last = desired.duplicate(true)
	_version += 1
	_work.clear()
	_pick_rows.clear()
	if not colors:
		_tokens.clear()
		for world in _worlds:
			_clear_color(world)
		return
	var rows: Array[Dictionary] = []
	for record: Dictionary in desired.records:
		if not record.get("enabled", true) or record.points.size() < 3:
			continue
		var points := PackedVector2Array()
		for point: Array in record.points:
			points.append(Vector2(point[0], point[1]))
		var box := Rect2(points[0], Vector2.ZERO)
		for point in points:
			box = box.expand(point)
		var fade := maxf(0.0, record.get("falloff", 0.0))
		var tint := Color.from_string(record.get("color", ""), Color.SKY_BLUE)
		tint.a = desired.opacity
		var group := _area_group(record)
		var selected: bool = not group.is_empty() and group == desired.selected
		# The CPU rasterizer needs one distinct handle per polygon. Reuse
		# empty handles across strokes. No material asset is loaded or assigned.
		if rows.size() == _tokens.size():
			_tokens.append(TerrainAutoMaterial.new())
		rows.append({"polygon": points, "bounds": box.grow(fade), "profile": _tokens[rows.size()], "color": tint,
				"falloff": fade, "priority": int(record.get("priority", 0)), "id": record.id, "order": rows.size(),
				"group": group, "selected": selected, "border_width": desired.border_width})
	# Match the native mask's front-to-back order without changing its input.
	_pick_rows.assign(rows)
	_pick_rows.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return a.priority > b.priority if a.priority != b.priority else a.order > b.order)
	# Raise only the temporary colour of the selected area's polygons.
	# Pick and release always use the authored priorities, even mid-stroke.
	if desired.dragging:
		for i in rows.size():
			if rows[i].selected:
				rows[i] = rows[i].duplicate()
				rows[i].priority = 2147483647
	for world in _worlds:
		var bounds := Rect2(Vector2(world.position.x, world.position.z), Vector2(world.get_world_size()))
		# Include the casing just outside this partition. The renderer samples
		# one metre or less per texel up to 1024 intervals on either axis.
		var pitch := maxf(1.0, bounds.size[bounds.size.max_axis_index()] / 1024.0)
		var search := bounds.grow(desired.border_width * 0.5 + 1.25 * pitch) if desired.border_width > 0 else bounds
		var nearby := []
		var color_key := [bounds, desired.border_width]
		for row in rows:
			if not search.intersects(row.bounds, true):
				continue
			nearby.append(row)
			# Only upload partitions affected by a boundary, colour or priority change.
			color_key.append([row.polygon, row.falloff, row.priority, row.color, row.group, row.selected])
		if nearby.is_empty():
			_clear_color(world)
		elif _color_keys.get(world, []) != color_key:
			_work.append({"version": _version, "world": world, "bounds": bounds, "rows": nearby, "color_key": color_key,
					"distance": bounds.get_center().distance_squared_to(Vector2(focus.x, focus.z))})
	_work.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.distance < b.distance)
	tick()


# Sample the editable geometry, even when the previous image is still on the GPU.
# Quantize the remaining coverage identically to CrimsonRegionScanline::contribution.
func pick(point: Vector2) -> String:
	var remaining := 255
	var strongest := 0
	var selected := ""
	for row in _pick_rows:
		var bounds: Rect2 = row.bounds
		if point.x < bounds.position.x or point.x > bounds.end.x or point.y < bounds.position.y or point.y > bounds.end.y:
			continue
		var polygon: PackedVector2Array = row.polygon
		var contribution := remaining
		if not Geometry2D.is_point_in_polygon(point, polygon):
			var fade: float = row.falloff
			if fade <= 0.0:
				continue
			var distance_sq := fade * fade
			for i in polygon.size():
				var closest := Geometry2D.get_closest_point_to_segment(point, polygon[i - 1], polygon[i])
				distance_sq = minf(distance_sq, point.distance_squared_to(closest))
			contribution = roundi(remaining * (1.0 - smoothstep(0.0, fade, sqrt(distance_sq))))
		if contribution > strongest:
			strongest = contribution
			selected = row.id
		remaining -= contribution
		if remaining <= strongest:
			break
	return selected


static func _rasterize(rows: Array, bounds: Rect2, output: Dictionary) -> void:
	# At one sample per metre the default 75 cm stroke breaks into dots on
	# diagonals. Sample small partitions more finely, limiting total temporary
	# R8 coverage to 16 MiB when increasing detail. Leave picking in metres.
	var width: float = rows[0].border_width
	var scale := 1
	if width > 0.0:
		var budget := sqrt(16777216.0 / (bounds.get_area() * rows.size()))
		scale = clampi(floori(minf(budget, minf(10.0 / width, 1024.0 / maxf(bounds.size.x, bounds.size.y)))), 1, 4)
	if scale > 1:
		var scaled := Transform2D.IDENTITY.scaled(Vector2.ONE * scale)
		rows = rows.duplicate()
		for i in rows.size():
			var row: Dictionary = rows[i].duplicate()
			row.polygon = scaled * row.polygon
			row.falloff *= scale
			row.border_width *= scale
			rows[i] = row
		bounds = scaled * bounds
	var result := StreamingWorld.rasterize_kit_regions(rows, bounds)
	output.image = result.image
	output.uv = result.uv * Vector4(scale, scale, 1, 1)


func busy() -> bool:
	return _task >= 0 or not _work.is_empty()


func tick() -> void:
	if _task >= 0:
		if not WorkerThreadPool.is_task_completed(_task):
			return
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
		if _active.version == _version:
			_publish(_active)
		_active = {}
	if not _work.is_empty():
		_active = _work.pop_front()
		_active.result = {}
		_task = WorkerThreadPool.add_task(_rasterize.bind(_active.rows, _active.bounds, _active.result), false, "Kit region coverage")


func _publish(job: Dictionary) -> void:
	var world := job.world as StreamingWorld
	if not is_instance_valid(world):
		return
	var result: Dictionary = job.result
	var image := result.get("image") as Image
	if image == null or image.is_empty():
		_clear_color(world)
	else:
		var texture := _textures.get(world) as ImageTexture
		if texture and texture.get_size() == Vector2(image.get_size()):
			texture.update(image)
		else:
			texture = ImageTexture.create_from_image(image)
			_textures[world] = texture
		_uv[world] = result.uv
		if not _diagnostics.has(world):
			world.call("set_kit_region_overlay", texture, result.uv)
	_color_keys[world] = job.color_key


func shutdown() -> void:
	_work.clear()
	if _task >= 0:
		WorkerThreadPool.wait_for_task_completion(_task)
		_task = -1
	_active = {}
